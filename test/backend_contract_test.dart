// Runs the driver app's API client and parsers against a real Apex Ride backend.
// Skipped unless APEX_API_URL is set, e.g.:
//   APEX_API_URL=http://localhost:3000 flutter test test/backend_contract_test.dart
// The backend must run with NODE_ENV=development (OTP codes are returned in responses).
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:apex_ride_driver/core/api.dart';
import 'package:apex_ride_driver/core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

final apiUrl = Platform.environment['APEX_API_URL'];
const driverPhone = '+233200000002'; // seeded, verified ECONOMY driver
const osu = {'address': 'Oxford Street, Osu', 'lat': 5.5560, 'lng': -0.1822};
const nearbyStop = {'address': 'Danquah Circle', 'lat': 5.5568, 'lng': -0.1822}; // ~90 m from Osu
const accraMall = {'address': 'Accra Mall', 'lat': 5.6214, 'lng': -0.1737};

Future<ApiClient> signIn(String phone, String app) async {
  final api = ApiClient(baseUrl: apiUrl);
  final otp = await api.post('/auth/otp/request', {'phone': phone});
  final res = await api.post('/auth/otp/verify', {'phone': phone, 'code': otp['devCode'], 'app': app});
  api.token = res['token'] as String;
  return api;
}

void main() {
  test('driver completes a multi-stop trip end to end', () async {
    final driver = await signIn(driverPhone, 'driver');
    final passenger = await signIn('+23324${1000000 + Random().nextInt(8000000)}', 'passenger');
    await passenger.patch('/me', {'name': 'Contract Test'});

    final profile = Map<String, dynamic>.from(await driver.get('/drivers/me'));
    expect(profile['canGoOnline'], isTrue, reason: 'blockers: ${profile['blockers']}');

    final offers = StreamController<Offer>.broadcast();
    final updates = StreamController<DriverTrip>.broadcast();
    final socket = io.io(apiUrl, io.OptionBuilder().setTransports(['websocket']).setAuth({'token': driver.token}).build());
    socket.on('trip:offer', (d) => offers.add(Offer.fromJson(Map<String, dynamic>.from(d as Map))));
    socket.on('trip:updated', (d) => updates.add(DriverTrip.fromJson(Map<String, dynamic>.from(d as Map))));
    final connected = Completer<void>();
    socket.onConnect((_) => connected.isCompleted ? null : connected.complete());
    await connected.future.timeout(const Duration(seconds: 10));

    await driver.post('/drivers/me/online', {'lat': osu['lat'], 'lng': osu['lng']});
    final heartbeat = Timer.periodic(const Duration(seconds: 3), (_) {
      socket.emit('driver:location', {'lat': osu['lat'], 'lng': osu['lng'], 'heading': 0});
    });

    try {
      final quotes = await passenger.post('/quotes', {'pickup': osu, 'dropoff': accraMall, 'stops': [nearbyStop]});
      final eco = (quotes['options'] as List).firstWhere((o) => o['category'] == 'ECONOMY');
      final offerFuture = offers.stream.first.timeout(const Duration(seconds: 30));
      final requested = await passenger.post('/trips', {'quoteId': eco['quoteId'], 'paymentMethod': 'CASH'});

      final offer = await offerFuture;
      expect(offer.tripId, requested['id']);
      expect(offer.fare, eco['total']);
      expect(offer.stops.single.address, 'Danquah Circle');
      expect(offer.passengerName, 'Contract');
      expect(offer.tripDurationS, greaterThan(0));

      var trip = DriverTrip.fromJson(Map<String, dynamic>.from(await driver.post('/trips/${offer.tripId}/accept')));
      expect(trip.status, 'DRIVER_ASSIGNED');
      expect(trip.nextTarget.address, osu['address']);
      expect(decodePolyline(trip.polyline!).length, greaterThanOrEqualTo(2));

      trip = DriverTrip.fromJson(Map<String, dynamic>.from(await driver.post('/trips/${trip.id}/arrive')));
      expect(trip.status, 'DRIVER_ARRIVED');

      await expectLater(driver.post('/trips/${trip.id}/start', {'pin': '99999'}), throwsA(isA<ApiException>()));
      final pin = (await passenger.get('/trips/${trip.id}'))['pickupPin'] as String;
      trip = DriverTrip.fromJson(Map<String, dynamic>.from(await driver.post('/trips/${trip.id}/start', {'pin': pin})));
      expect(trip.status, 'IN_PROGRESS');
      expect(trip.nextStop?.seq, 1);

      trip = DriverTrip.fromJson(Map<String, dynamic>.from(await driver.post('/trips/${trip.id}/stops/1/arrive')));
      expect(trip.nextStop, isNull);
      expect(trip.nextTarget.address, accraMall['address']);

      trip = DriverTrip.fromJson(Map<String, dynamic>.from(await driver.post('/trips/${trip.id}/complete')));
      expect(trip.status, 'COMPLETED');
      expect(trip.earnings, trip.fare - trip.commission!);

      final earnings = Map<String, dynamic>.from(await driver.get('/drivers/me/earnings'));
      expect(earnings['today']['trips'], greaterThanOrEqualTo(1));
      expect(earnings['last7Days']['net'], greaterThanOrEqualTo(earnings['today']['net'] as num));
      final history = await driver.get('/trips', query: {'limit': '5'});
      expect((history['items'] as List).first['id'], trip.id);

      // Passenger cancels the next trip after the driver accepts: the driver hears who cancelled.
      final q2 = await passenger.post('/quotes', {'pickup': osu, 'dropoff': accraMall});
      final eco2 = (q2['options'] as List).firstWhere((o) => o['category'] == 'ECONOMY');
      final offer2Future = offers.stream.first.timeout(const Duration(seconds: 30));
      await passenger.post('/trips', {'quoteId': eco2['quoteId'], 'paymentMethod': 'CASH'});
      final offer2 = await offer2Future;
      await driver.post('/trips/${offer2.tripId}/accept');
      final cancelled = updates.stream.firstWhere((t) => t.id == offer2.tripId && t.status == 'CANCELLED');
      await passenger.post('/trips/${offer2.tripId}/cancel', {'reason': 'Changed plans'});
      expect((await cancelled.timeout(const Duration(seconds: 10))).cancelMessage, 'The passenger cancelled this trip.');
    } finally {
      heartbeat.cancel();
      await driver.post('/drivers/me/offline').catchError((_) => null);
      socket.dispose();
      await offers.close();
      await updates.close();
    }
  }, skip: apiUrl == null ? 'Set APEX_API_URL to run against a backend' : false, timeout: const Timeout(Duration(minutes: 2)));

  test('an expired or forged session is reported so the app can sign out', () async {
    final api = ApiClient(baseUrl: apiUrl)..token = 'not-a-real-token';
    ApiException? ended;
    api.onSessionEnded = (e) => ended = e;
    await expectLater(api.get('/me'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
    expect(ended?.status, 401);
  }, skip: apiUrl == null ? 'Set APEX_API_URL to run against a backend' : false);
}
