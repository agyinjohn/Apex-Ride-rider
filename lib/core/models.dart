import 'package:google_maps_flutter/google_maps_flutter.dart';

String cedis(num? pesewas) {
  final p = (pesewas ?? 0).round();
  final sign = p < 0 ? '-' : '';
  final a = p.abs();
  return '${sign}GH₵${a % 100 == 0 ? (a ~/ 100).toString() : (a / 100).toStringAsFixed(2)}';
}

String minutes(num seconds) => '${(seconds / 60).ceil()} min';
String km(num metres) => '${(metres / 1000).toStringAsFixed(1)} km';

class Place {
  const Place(this.address, this.lat, this.lng);
  final String address;
  final double lat, lng;
  LatLng get latLng => LatLng(lat, lng);

  factory Place.fromJson(Map<String, dynamic> j) =>
      Place(j['address'] as String, (j['lat'] as num).toDouble(), (j['lng'] as num).toDouble());
}

/// A trip offered to this driver. Expires after [expiresInS] seconds.
class Offer {
  Offer.fromJson(Map<String, dynamic> j)
      : tripId = j['tripId'],
        expiresInS = j['expiresInS'],
        category = j['category'],
        serviceType = j['serviceType'],
        paymentMethod = j['paymentMethod'],
        fare = j['fare'],
        pickup = Place.fromJson(Map<String, dynamic>.from(j['pickup'])),
        dropoff = Place.fromJson(Map<String, dynamic>.from(j['dropoff'])),
        tripDistanceM = j['tripDistanceM'],
        toPickupM = j['toPickupM'],
        toPickupEtaS = j['toPickupEtaS'],
        passengerRating = (j['passengerRating'] as num?)?.toDouble(),
        receivedAt = DateTime.now();

  final String tripId, category, serviceType, paymentMethod;
  final int expiresInS, fare, tripDistanceM, toPickupM, toPickupEtaS;
  final Place pickup, dropoff;
  final double? passengerRating;
  final DateTime receivedAt;
}

class DriverTrip {
  DriverTrip.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        code = j['code'],
        status = j['status'],
        serviceType = j['serviceType'],
        paymentMethod = j['paymentMethod'],
        fare = j['fare'] ?? 0,
        commission = j['commission'],
        pickup = Place.fromJson(Map<String, dynamic>.from(j['pickup'])),
        dropoff = Place.fromJson(Map<String, dynamic>.from(j['dropoff'])),
        stops = ((j['stops'] as List?) ?? []).map((s) => Place.fromJson(Map<String, dynamic>.from(s))).toList(),
        polyline = j['polyline'],
        passengerName = (j['passenger'] as Map?)?['name'] ?? 'Passenger',
        passengerRating = ((j['passenger'] as Map?)?['rating'] as num?)?.toDouble();

  final String id, code, status, serviceType, paymentMethod;
  final int fare;
  final int? commission;
  final Place pickup, dropoff;
  final List<Place> stops;
  final String? polyline;
  final String passengerName;
  final double? passengerRating;

  bool get isActive => const ['DRIVER_ASSIGNED', 'DRIVER_ARRIVED', 'IN_PROGRESS'].contains(status);

  /// Where the driver should be heading next.
  Place get nextTarget => status == 'IN_PROGRESS' ? (stops.isNotEmpty ? stops.first : dropoff) : pickup;
}
