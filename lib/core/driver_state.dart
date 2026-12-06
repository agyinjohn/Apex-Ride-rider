import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api.dart';
import 'config.dart';
import 'models.dart';
import 'push.dart';

/// Everything the driver app needs in one place: auth, online status, GPS streaming,
/// incoming offers and the active trip.
class DriverState extends ChangeNotifier {
  DriverState() {
    api.onSessionEnded = (e) => _endSession(e.message);
    // Opened from a notification, or brought back to the front: catch up on offers and trips.
    _pushTaps = Push.instance.opened.listen((_) => _sync());
    _lifecycle = AppLifecycleListener(onResume: _sync);
  }

  final api = ApiClient();
  final _storage = const FlutterSecureStorage();

  Map<String, dynamic>? me;
  Map<String, dynamic>? profile; // driver profile with vehicle, wallet and blockers
  bool ready = false;
  bool online = false;
  bool busy = false;
  bool connected = false;
  LatLng? position;
  double heading = 0;
  Offer? offer;
  DriverTrip? trip;

  /// A one-off message for the UI (e.g. "You were taken offline"). Read with [takeNotice].
  String? _notice;

  /// Why the driver was signed out, shown on the sign-in screen.
  String? signedOutReason;

  io.Socket? _socket;

  final _chat = StreamController<Map<String, dynamic>>.broadcast();
  final _chatReads = StreamController<Map<String, dynamic>>.broadcast();

  /// Chat messages on the current trip, from either side.
  Stream<Map<String, dynamic>> get chatMessages => _chat.stream;

  /// The passenger read messages: `{tripId, ids}`.
  Stream<Map<String, dynamic>> get chatReads => _chatReads.stream;

  /// Passenger messages on the current trip not yet seen.
  int chatUnread = 0;

  /// The trip whose chat is on screen; its messages do not count as unread.
  String? chatOpenFor;
  StreamSubscription<Position>? _gps;
  Timer? _heartbeat;
  bool _endingSession = false;
  StreamSubscription<Map<String, dynamic>>? _pushTaps;
  AppLifecycleListener? _lifecycle;

  bool get signedIn => api.token != null && me != null;
  bool get verified => profile?['verified'] == true;
  bool get hasVehicle => profile?['vehicle'] != null;
  bool get streaming => _gps != null;

  /// What stops the driver going online, as codes from the server (see [blockerMessage]).
  List<String> get blockers => [for (final b in (profile?['blockers'] as List?) ?? const []) b as String];

  /// Blockers that actually prevent going online (a missing licence number is only a reminder).
  List<String> get hardBlockers => blockers.where((b) => b != 'ADD_LICENSE').toList();

  String? takeNotice() {
    final n = _notice;
    _notice = null;
    return n;
  }

  void _notify(String message) {
    _notice = message;
    notifyListeners();
  }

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
    signedOutReason = null;
    await _storage.write(key: 'token', value: token);
    try {
      await _afterSignIn(token);
    } catch (_) {
      await logout(notify: false);
      rethrow;
    }
    notifyListeners();
  }

  Future<void> _afterSignIn(String token) async {
    me = Map<String, dynamic>.from(await api.get('/me'));
    await refreshProfile();
    _connect(token);
    final active = await api.get('/trips/active');
    if (active != null) trip = DriverTrip.fromJson(Map<String, dynamic>.from(active));
    await _resume();
    unawaited(Push.instance.register(api));
  }

  /// After an app restart: if the server still has the driver online or on a trip,
  /// pick up GPS streaming again, so they keep getting offers and the passenger keeps seeing them.
  Future<void> _resume() async {
    try {
      if (trip?.isActive == true) {
        await _startWithCurrentPosition(); // no /online call: a trip in progress must never be blocked
        online = true;
      } else if (profile?['status'] == 'ONLINE') {
        await goOnline();
      }
    } on ApiException catch (e) {
      // The server refused (e.g. fees owed): say why, and make sure it has us offline too.
      online = false;
      _notice = e.message;
      if (e.status >= 400 && e.status < 500) await api.post('/drivers/me/offline').catchError((_) => null);
      await refreshProfile().catchError((_) {});
    } catch (_) {
      online = false;
      _notice = 'Turn on location to keep receiving trips';
    }
    notifyListeners();
  }

  /// Online, but dispatch skips this driver until the fees owed are paid.
  bool get offersPaused => online && trip?.isActive != true && blockers.contains('COMMISSION_OWED');

  Future<void> refreshProfile() async {
    profile = Map<String, dynamic>.from(await api.get('/drivers/me'));
    final serverOnline = profile?['status'] != 'OFFLINE';
    if (!serverOnline && trip?.isActive != true) {
      if (online && streaming) _notice = 'You are offline';
      _stopStreaming();
      online = false;
    } else {
      online = serverOnline;
    }
    notifyListeners();
  }

  Future<void> logout({bool notify = true, bool sessionValid = true}) async {
    if (sessionValid) {
      if (online && trip?.isActive != true) await goOffline().catchError((_) {});
      await Push.instance.unregister(api);
    }
    _stopStreaming();
    _socket?.dispose();
    _socket = null;
    connected = false;
    api.token = null;
    me = null;
    profile = null;
    trip = null;
    offer = null;
    online = false;
    position = null;
    await _storage.delete(key: 'token');
    if (notify) notifyListeners();
  }

  /// The server refused our token (expired or account suspended): sign out once, with a reason.
  Future<void> _endSession(String message) async {
    if (_endingSession || api.token == null) return;
    _endingSession = true;
    try {
      signedOutReason = message.toLowerCase().contains('suspended')
          ? message
          : 'Your session has ended. Please sign in again.';
      await logout(notify: false, sessionValid: false);
      notifyListeners();
    } finally {
      _endingSession = false;
    }
  }

  // ---------- socket ----------

  void _connect(String token) {
    _socket?.dispose();
    final s = io.io(
      AppConfig.apiUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuth({'token': token})
          .enableReconnection()
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(10000)
          .disableAutoConnect()
          .build(),
    );
    s.onConnect((_) {
      connected = true;
      notifyListeners();
      _sync(); // catch up on anything missed while disconnected
    });
    s.onDisconnect((reason) {
      connected = false;
      notifyListeners();
      // The server closed the connection itself (token expired or account suspended).
      // Check the session over HTTP: a refusal signs the driver out; otherwise reconnect.
      if (reason == 'io server disconnect' && api.token != null) {
        api.get('/me').then((_) => s.connect(), onError: (_) {});
      }
    });
    s.on('trip:offer', (d) {
      if (trip?.isActive == true || d is! Map) return;
      try {
        offer = Offer.fromJson(Map<String, dynamic>.from(d));
      } catch (e) {
        debugPrint('Bad offer payload: $e');
        return;
      }
      HapticFeedback.vibrate();
      SystemSound.play(SystemSoundType.alert);
      notifyListeners();
    });
    s.on('trip:offer_expired', (d) {
      if (d is Map && offer?.tripId == d['tripId']) {
        offer = null;
        notifyListeners();
      }
    });
    // A fee payment was confirmed (the pay sheet says thank you; this updates the balance anywhere).
    s.on('wallet:updated', (_) => refreshProfile().catchError((_) {}));
    s.on('trip:message', (d) {
      if (d is! Map) return;
      final m = Map<String, dynamic>.from(d);
      _chat.add(m);
      if (m['mine'] != true && m['tripId'] == trip?.id && chatOpenFor != trip?.id) {
        chatUnread++;
        HapticFeedback.lightImpact();
        notifyListeners();
      }
    });
    s.on('trip:messages_read', (d) {
      if (d is Map) _chatReads.add(Map<String, dynamic>.from(d));
    });
    s.on('trip:updated', (d) {
      if (d is! Map) return;
      try {
        _applyTrip(DriverTrip.fromJson(Map<String, dynamic>.from(d)));
      } catch (e) {
        debugPrint('Bad trip payload: $e');
      }
    });
    s.connect();
    _socket = s;
  }

  void _applyTrip(DriverTrip t) {
    if (trip?.id == t.id || t.isActive) {
      final isNew = trip?.id != t.id;
      trip = t;
      if (isNew) {
        chatUnread = 0;
        if (t.isActive) _loadChatUnread(t.id);
      }
      if (!t.isActive && offer?.tripId == t.id) offer = null;
      notifyListeners();
    }
  }

  Future<void> _loadChatUnread(String tripId) async {
    try {
      final list = await api.get('/trips/$tripId/messages') as List;
      if (trip?.id != tripId || chatOpenFor == tripId) return;
      chatUnread = list.where((m) => m['mine'] != true && m['readAt'] == null).length;
      notifyListeners();
    } catch (_) {}
  }

  /// Re-reads the active trip and profile from the server.
  Future<void> _sync() async {
    if (api.token == null) return;
    try {
      final active = await api.get('/trips/active');
      if (active != null) {
        _applyTrip(DriverTrip.fromJson(Map<String, dynamic>.from(active)));
      } else if (trip?.isActive == true) {
        // Our trip ended while we were disconnected: show what happened to it.
        _applyTrip(DriverTrip.fromJson(Map<String, dynamic>.from(await api.get('/trips/${trip!.id}'))));
      }
      await refreshProfile();
      await _fetchPendingOffer();
    } catch (_) {
      // Next reconnect or user action will try again.
    }
  }

  /// An offer sent while the app was in the background (its notification may have opened the app).
  Future<void> _fetchPendingOffer() async {
    if (trip?.isActive == true || offer != null || !online) return;
    final res = await api.get('/drivers/me/offer');
    final o = res is Map ? res['offer'] : null;
    if (o is Map && offer == null && trip?.isActive != true) {
      offer = Offer.fromJson(Map<String, dynamic>.from(o));
      notifyListeners();
    }
  }

  // ---------- paying Apex fees ----------

  /// Commission owed from cash trips, in pesewas (0 if nothing is owed).
  int get feesOwed {
    final balance = ((profile?['walletBalance'] as num?) ?? 0).round();
    return balance < 0 ? -balance : 0;
  }

  /// Starts a payment of [amount] pesewas. Returns the reference and, when Paystack is set up,
  /// the checkout page to open (MoMo or card).
  Future<({String reference, String? checkoutUrl})> startFeePayment(int amount) async {
    final res = Map<String, dynamic>.from(await api.post('/wallet/topup', {'amount': amount}));
    return (reference: res['reference'] as String, checkoutUrl: res['checkoutUrl'] as String?);
  }

  /// PENDING, SUCCESS or FAILED. The server checks with Paystack while it is pending.
  Future<String> paymentStatus(String reference) async {
    final res = Map<String, dynamic>.from(await api.get('/payments/$reference'));
    final status = res['status'] as String;
    if (status == 'SUCCESS') await refreshProfile();
    return status;
  }

  // ---------- cash-outs ----------

  /// Available balance, MoMo account on file, minimum and recent cash-outs.
  Future<Map<String, dynamic>> payoutOverview() async => Map<String, dynamic>.from(await api.get('/drivers/me/payouts'));

  Future<Map<String, dynamic>> setPayoutAccount(String network, String number, String name) async =>
      Map<String, dynamic>.from(await api.put('/drivers/me/payout-account', {'network': network, 'number': number, 'name': name}));

  /// Sends [amount] pesewas to the driver's MoMo. Returns the updated overview; the newest
  /// cash-out is PAID, or PENDING while Paystack finishes it.
  Future<Map<String, dynamic>> requestPayout(int amount) async {
    final res = Map<String, dynamic>.from(await api.post('/drivers/me/payouts', {'amount': amount}));
    await refreshProfile();
    return res;
  }

  /// Development builds without Paystack: marks the payment as paid.
  Future<void> simulatePayment(String reference) async {
    await api.post('/payments/dev/confirm/$reference');
    await refreshProfile();
  }

  // ---------- online / GPS ----------

  Future<void> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw ApiException(0, 'Turn on location services to go online');
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.deniedForever) {
      throw ApiException(0, 'Location is blocked for Apex Driver. Allow it in your phone settings.');
    }
    if (p != LocationPermission.always && p != LocationPermission.whileInUse) {
      throw ApiException(0, 'Allow location access to go online');
    }
  }

  Future<Position> _currentPosition() async {
    await _ensurePermission();
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)),
      );
    } on TimeoutException {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) return last;
      throw ApiException(0, 'Could not get your location. Move to an open area and try again.');
    }
  }

  Future<void> _startWithCurrentPosition() async {
    final pos = await _currentPosition();
    position = LatLng(pos.latitude, pos.longitude);
    _startStreaming();
  }

  Future<void> goOnline() async {
    busy = true;
    notifyListeners();
    try {
      final pos = await _currentPosition();
      position = LatLng(pos.latitude, pos.longitude);
      await api.post('/drivers/me/online', {'lat': pos.latitude, 'lng': pos.longitude});
      online = true;
      _startStreaming();
      await refreshProfile().catchError((_) {});
    } on ApiException catch (e) {
      // The server explains why (verification, fees owed...); refresh so the home screen shows it.
      if (e.status == 400) await refreshProfile().catchError((_) {});
      rethrow;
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
      offer = null;
      _stopStreaming();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Location settings that keep updates coming with the screen off: a foreground service
  /// with a notification on Android, background location updates on iOS.
  LocationSettings _streamSettings() {
    if (kIsWeb) return const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10);
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => AndroidSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 10,
          intervalDuration: const Duration(seconds: 4),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: 'Apex Driver is online',
            notificationText: 'Sharing your location so you can receive trips',
            enableWakeLock: true,
            setOngoing: true,
          ),
        ),
      TargetPlatform.iOS => AppleSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 10,
          activityType: ActivityType.automotiveNavigation,
          pauseLocationUpdatesAutomatically: false,
          allowBackgroundLocationUpdates: true,
          showBackgroundLocationIndicator: true,
        ),
      _ => const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10),
    };
  }

  /// Sends a position on every 10 m of movement, plus a heartbeat every 4 s when parked,
  /// so the server knows the driver is still there.
  void _startStreaming() {
    _stopStreaming();
    _gps = Geolocator.getPositionStream(locationSettings: _streamSettings()).listen(
      (p) {
        position = LatLng(p.latitude, p.longitude);
        if (p.heading >= 0) heading = p.heading;
        _send();
        notifyListeners();
      },
      onError: (Object e) => _notify('Location stopped. Check that location is on.'),
    );
    _heartbeat = Timer.periodic(const Duration(seconds: 4), (_) => _send());
    _send();
  }

  void _stopStreaming() {
    _gps?.cancel();
    _heartbeat?.cancel();
    _gps = null;
    _heartbeat = null;
  }

  void _send() {
    final p = position;
    if (p == null || api.token == null) return;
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
    try {
      final res = await api.post('/trips/${o.tripId}/accept');
      trip = DriverTrip.fromJson(Map<String, dynamic>.from(res));
      notifyListeners();
    } on ApiException {
      await refreshProfile().catchError((_) {});
      rethrow;
    }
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
    trip = DriverTrip.fromJson(Map<String, dynamic>.from(res));
    notifyListeners();
  }

  /// Marks the next extra stop as reached (checked against GPS on the server).
  Future<void> reachStop(Stop stop) => tripAction('stops/${stop.seq}/arrive');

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
    refreshProfile().catchError((_) {});
  }

  @override
  void dispose() {
    _pushTaps?.cancel();
    _lifecycle?.dispose();
    _stopStreaming();
    _socket?.dispose();
    _chat.close();
    _chatReads.close();
    super.dispose();
  }
}
