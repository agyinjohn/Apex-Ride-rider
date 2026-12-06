import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api.dart';
import 'config.dart';
import 'models.dart';

/// Everything the driver app needs in one place: auth, online status, GPS streaming,
/// incoming offers and the active trip.
class DriverState extends ChangeNotifier {
  final api = ApiClient();
  final _storage = const FlutterSecureStorage();

  Map<String, dynamic>? me;
  Map<String, dynamic>? profile; // driver profile with vehicle
  bool ready = false;
  bool online = false;
  bool busy = false;
  LatLng? position;
  double heading = 0;
  Offer? offer;
  DriverTrip? trip;

  io.Socket? _socket;
  StreamSubscription<Position>? _gps;
  Timer? _heartbeat;

  bool get signedIn => api.token != null && me != null;
  bool get verified => profile?['verified'] == true;
  bool get hasVehicle => profile?['vehicle'] != null;

  // ---------- auth ----------

  Future<void> load() async {
    final token = await _storage.read(key: 'token');
    if (token != null) {
      api.token = token;
      try {
        await _afterSignIn(token);
      } on ApiException catch (e) {
        if (e.status == 401 || e.status == 403) await logout(notify: false);
      }
    }
    ready = true;
    notifyListeners();
  }

  Future<String?> requestOtp(String phone) async => (await api.post('/auth/otp/request', {'phone': phone}))['devCode'] as String?;

  Future<void> verifyOtp(String phone, String code) async {
    final res = await api.post('/auth/otp/verify', {'phone': phone, 'code': code, 'app': 'driver'});
    final token = res['token'] as String;
    api.token = token;
    await _storage.write(key: 'token', value: token);
    await _afterSignIn(token);
    notifyListeners();
  }

  Future<void> _afterSignIn(String token) async {
    me = await api.get('/me');
    await refreshProfile();
    _connect(token);
    final active = await api.get('/trips/active');
    if (active != null) {
      trip = DriverTrip.fromJson(Map<String, dynamic>.from(active));
      await goOnline(); // a driver with a trip in progress must keep sending location
    }
  }

  Future<void> refreshProfile() async {
    profile = Map<String, dynamic>.from(await api.get('/drivers/me'));
    online = profile?['status'] != 'OFFLINE';
    notifyListeners();
  }

  Future<void> logout({bool notify = true}) async {
    if (online) await goOffline().catchError((_) {});
    _socket?.dispose();
    _socket = null;
    api.token = null;
    me = null;
    profile = null;
    await _storage.delete(key: 'token');
    if (notify) notifyListeners();
  }

  // ---------- socket ----------

  void _connect(String token) {
    _socket?.dispose();
    final s = io.io(
      AppConfig.apiUrl,
      io.OptionBuilder().setTransports(['websocket']).setAuth({'token': token}).enableReconnection().disableAutoConnect().build(),
    );
    s.on('trip:offer', (d) {
      offer = Offer.fromJson(Map<String, dynamic>.from(d as Map));
      notifyListeners();
    });
    s.on('trip:offer_expired', (d) {
      if (offer?.tripId == (d as Map)['tripId']) {
        offer = null;
        notifyListeners();
      }
    });
    s.on('trip:updated', (d) {
      final t = DriverTrip.fromJson(Map<String, dynamic>.from(d as Map));
      if (trip?.id == t.id || t.isActive) {
        trip = t;
        notifyListeners();
      }
    });
    s.connect();
    _socket = s;
  }

  // ---------- online / GPS ----------

  Future<bool> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    return p == LocationPermission.always || p == LocationPermission.whileInUse;
  }

  Future<void> goOnline() async {
    if (!await _ensurePermission()) throw ApiException(0, 'Turn on location to go online');
    busy = true;
    notifyListeners();
    try {
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      position = LatLng(pos.latitude, pos.longitude);
      await api.post('/drivers/me/online', {'lat': pos.latitude, 'lng': pos.longitude});
      online = true;
      _startStreaming();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> goOffline() async {
    busy = true;
    notifyListeners();
    try {
      await api.post('/drivers/me/offline');
      online = false;
      _stopStreaming();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Sends a position on every 10 m of movement, plus a heartbeat every 4 s when parked,
  /// so the server knows the driver is still there.
  void _startStreaming() {
    _stopStreaming();
    _gps = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10),
    ).listen((p) {
      position = LatLng(p.latitude, p.longitude);
      heading = p.heading;
      _send();
      notifyListeners();
    });
    _heartbeat = Timer.periodic(const Duration(seconds: 4), (_) => _send());
  }

  void _stopStreaming() {
    _gps?.cancel();
    _heartbeat?.cancel();
    _gps = null;
    _heartbeat = null;
  }

  void _send() {
    final p = position;
    if (p == null) return;
    final payload = {'lat': p.latitude, 'lng': p.longitude, 'heading': heading};
    if (_socket?.connected == true) {
      _socket!.emit('driver:location', payload);
    } else {
      api.post('/drivers/me/location', payload).catchError((_) => null); // REST fallback
    }
  }

  // ---------- offers and trip ----------

  Future<void> accept() async {
    final o = offer;
    if (o == null) return;
    offer = null;
    notifyListeners();
    final res = await api.post('/trips/${o.tripId}/accept');
    trip = DriverTrip.fromJson(Map<String, dynamic>.from(res));
    notifyListeners();
  }

  Future<void> decline() async {
    final o = offer;
    offer = null;
    notifyListeners();
    if (o != null) await api.post('/trips/${o.tripId}/decline').catchError((_) => null);
  }

  Future<void> tripAction(String action, [Map<String, dynamic>? body]) async {
    final t = trip;
    if (t == null) return;
    final res = await api.post('/trips/${t.id}/$action', body);
    final updated = DriverTrip.fromJson(Map<String, dynamic>.from(res));
    trip = updated;
    notifyListeners();
  }

  Future<void> cancelTrip() async {
    final t = trip;
    if (t == null) return;
    await api.post('/trips/${t.id}/cancel', {'reason': 'Driver cancelled'});
    trip = null;
    notifyListeners();
  }

  void clearFinishedTrip() {
    trip = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _stopStreaming();
    _socket?.dispose();
    super.dispose();
  }
}
