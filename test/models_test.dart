import 'package:apex_ride_driver/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> tripJson({String status = 'IN_PROGRESS', List<Map<String, dynamic>> stops = const []}) => {
      'id': 't1',
      'code': 'ABC123',
      'status': status,
      'serviceType': 'RIDE',
      'paymentMethod': 'CASH',
      'fare': 3600,
      'commission': 720,
      'pickup': {'address': 'Osu', 'lat': 5.556, 'lng': -0.1822},
      'dropoff': {'address': 'Accra Mall', 'lat': 5.6214, 'lng': -0.1737},
      'stops': stops,
      'passenger': {'name': 'Ama', 'rating': 4.8},
    };

void main() {
  test('formats cedis from pesewas', () {
    expect(cedis(3600), 'GH₵36');
    expect(cedis(3650), 'GH₵36.50');
    expect(cedis(-1250), '-GH₵12.50');
    expect(cedis(null), 'GH₵0');
  });

  test('decodes the polyline format the backend encodes', () {
    // Produced by encodePolyline() in the backend for Osu -> Accra Mall -> Makola.
    final pts = decodePolyline('_d|`@vqb@wwKct@j`MvyE');
    expect(pts.length, 3);
    expect(pts[0].latitude, closeTo(5.556, 1e-5));
    expect(pts[1].longitude, closeTo(-0.1737, 1e-5));
    expect(pts[2].latitude, closeTo(5.5495, 1e-5));
    expect(decodePolyline('_d|'), isEmpty); // truncated input never throws
  });

  test('parses an offer, with and without the newer fields', () {
    final base = {
      'tripId': 't1', 'expiresInS': 15, 'category': 'ECONOMY', 'serviceType': 'RIDE', 'paymentMethod': 'CASH',
      'fare': 3600, 'pickup': {'address': 'Osu', 'lat': 5.556, 'lng': -0.1822},
      'dropoff': {'address': 'Accra Mall', 'lat': 5.6214, 'lng': -0.1737},
      'tripDistanceM': 9899, 'toPickupM': 120, 'toPickupEtaS': 60, 'passengerRating': null,
    };
    final old = Offer.fromJson(base);
    expect(old.stops, isEmpty);
    expect(old.passengerName, isNull);
    expect(old.secondsLeft, inInclusiveRange(14, 15));

    final full = Offer.fromJson({
      ...base,
      'stops': [{'address': 'Makola', 'lat': 5.5495, 'lng': -0.2087}],
      'tripDurationS': 1620,
      'passengerName': 'Ama',
      'passengerRating': 4.9,
    });
    expect(full.stops.single.address, 'Makola');
    expect(full.tripDurationS, 1620);
    expect(full.passengerRating, 4.9);
  });

  test('next target goes pickup, then each unreached stop, then drop-off', () {
    expect(DriverTrip.fromJson(tripJson(status: 'DRIVER_ASSIGNED')).nextTarget.address, 'Osu');
    final stops = [
      {'seq': 1, 'address': 'Stop A', 'lat': 5.56, 'lng': -0.19, 'reachedAt': '2026-12-06T10:00:00Z'},
      {'seq': 2, 'address': 'Stop B', 'lat': 5.57, 'lng': -0.19, 'reachedAt': null},
    ];
    final t = DriverTrip.fromJson(tripJson(stops: stops));
    expect(t.nextStop?.seq, 2);
    expect(t.nextTarget.address, 'Stop B');
    final allDone = DriverTrip.fromJson(tripJson(stops: [
      {...stops[0]},
      {...stops[1], 'reachedAt': '2026-12-06T10:05:00Z'},
    ]));
    expect(allDone.nextStop, isNull);
    expect(allDone.nextTarget.address, 'Accra Mall');
    expect(allDone.earnings, 2880);
  });

  test('a partial or cancelled trip payload does not crash parsing', () {
    final t = DriverTrip.fromJson({'id': 't1', 'status': 'CANCELLED', 'cancelReason': 'driver_unreachable'});
    expect(t.isActive, isFalse);
    expect(t.cancelMessage, contains('lost contact'));
    expect(DriverTrip.fromJson({...tripJson(status: 'CANCELLED'), 'cancelledBy': 'PASSENGER'}).cancelMessage,
        'The passenger cancelled this trip.');
    expect(DriverTrip.fromJson({...tripJson(status: 'CANCELLED'), 'cancelledBy': 'ADMIN', 'cancelReason': 'Phone died'}).cancelMessage,
        contains('Phone died'));
  });

  test('delivery recipient details are parsed; rides have none', () {
    final t = DriverTrip.fromJson({
      ...tripJson(), 'serviceType': 'DELIVERY',
      'delivery': {'recipientName': 'Esi Mensah', 'recipientPhone': '+233244000111', 'note': 'Call at the gate'},
    });
    expect(t.recipientName, 'Esi Mensah');
    expect(t.recipientPhone, '+233244000111');
    expect(t.deliveryNote, 'Call at the gate');
    expect(DriverTrip.fromJson(tripJson()).recipientName, isNull);
  });

  test('no-show and cancellation fee messages', () {
    final ns = DriverTrip.fromJson({...tripJson(status: 'CANCELLED'), 'cancelledBy': 'DRIVER', 'cancelReason': 'no_show', 'cancellationFee': 500});
    expect(ns.cancelMessage, 'You reported a no-show. You get the GH₵5 fee, less Apex\'s commission.');
    final late = DriverTrip.fromJson({...tripJson(status: 'CANCELLED'), 'cancelledBy': 'PASSENGER', 'cancellationFee': 500});
    expect(late.cancelMessage, startsWith('The passenger cancelled this trip. You get the GH₵5 fee'));
    final waiting = DriverTrip.fromJson({...tripJson(status: 'DRIVER_ARRIVED'), 'noShowAt': '2026-12-06T10:05:00Z'});
    expect(waiting.noShowAt!.toUtc(), DateTime.utc(2026, 12, 6, 10, 5));
  });

  test('blocker codes have readable messages', () {
    for (final code in ['ADD_VEHICLE', 'ADD_LICENSE', 'AWAITING_VERIFICATION', 'COMMISSION_OWED']) {
      expect(blockerMessage(code), isNot(code));
    }
  });
}
