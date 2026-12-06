import 'package:google_maps_flutter/google_maps_flutter.dart';

String cedis(num? pesewas) {
  final p = (pesewas ?? 0).round();
  final sign = p < 0 ? '-' : '';
  final a = p.abs();
  return '${sign}GH₵${a % 100 == 0 ? (a ~/ 100).toString() : (a / 100).toStringAsFixed(2)}';
}

String minutes(num seconds) => '${(seconds / 60).ceil()} min';
String km(num metres) => '${(metres / 1000).toStringAsFixed(1)} km';

int _int(Object? v, [int fallback = 0]) => v is num ? v.round() : fallback;
double? _double(Object? v) => v is num ? v.toDouble() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};

class Place {
  const Place(this.address, this.lat, this.lng);
  final String address;
  final double lat, lng;
  LatLng get latLng => LatLng(lat, lng);

  factory Place.fromJson(Map<String, dynamic> j) =>
      Place((j['address'] as String?) ?? '', _double(j['lat']) ?? 0, _double(j['lng']) ?? 0);
}

/// An extra stop on the way to the drop-off. [reached] once the driver marks it.
class Stop extends Place {
  const Stop(super.address, super.lat, super.lng, {required this.seq, this.reached = false});
  final int seq;
  final bool reached;

  factory Stop.fromJson(Map<String, dynamic> j, int index) => Stop(
        (j['address'] as String?) ?? '',
        _double(j['lat']) ?? 0,
        _double(j['lng']) ?? 0,
        seq: _int(j['seq'], index + 1),
        reached: j['reachedAt'] != null,
      );
}

/// A trip offered to this driver. Expires after [expiresInS] seconds.
class Offer {
  Offer.fromJson(Map<String, dynamic> j)
      : tripId = j['tripId'] as String,
        expiresInS = _int(j['expiresInS'], 15),
        category = (j['category'] as String?) ?? 'ECONOMY',
        serviceType = (j['serviceType'] as String?) ?? 'RIDE',
        paymentMethod = (j['paymentMethod'] as String?) ?? 'CASH',
        fare = _int(j['fare']),
        pickup = Place.fromJson(_map(j['pickup'])),
        dropoff = Place.fromJson(_map(j['dropoff'])),
        stops = [for (final s in (j['stops'] as List?) ?? const []) Place.fromJson(_map(s))],
        tripDistanceM = _int(j['tripDistanceM']),
        tripDurationS = j['tripDurationS'] is num ? _int(j['tripDurationS']) : null,
        toPickupM = _int(j['toPickupM']),
        toPickupEtaS = _int(j['toPickupEtaS'], 60),
        passengerName = j['passengerName'] as String?,
        passengerRating = _double(j['passengerRating']),
        receivedAt = DateTime.now();

  final String tripId, category, serviceType, paymentMethod;
  final int expiresInS, fare, tripDistanceM, toPickupM, toPickupEtaS;
  final int? tripDurationS;
  final Place pickup, dropoff;
  final List<Place> stops;
  final String? passengerName;
  final double? passengerRating;
  final DateTime receivedAt;

  int get secondsLeft => expiresInS - DateTime.now().difference(receivedAt).inSeconds;
}

class DriverTrip {
  DriverTrip.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        code = (j['code'] as String?) ?? '',
        status = (j['status'] as String?) ?? 'CANCELLED',
        serviceType = (j['serviceType'] as String?) ?? 'RIDE',
        paymentMethod = (j['paymentMethod'] as String?) ?? 'CASH',
        fare = _int(j['fare']),
        commission = j['commission'] is num ? _int(j['commission']) : null,
        pickup = Place.fromJson(_map(j['pickup'])),
        dropoff = Place.fromJson(_map(j['dropoff'])),
        stops = [
          for (final (i, s) in ((j['stops'] as List?) ?? const []).indexed) Stop.fromJson(_map(s), i),
        ],
        polyline = j['polyline'] as String?,
        passengerName = (_map(j['passenger'])['name'] as String?) ?? 'Passenger',
        passengerRating = _double(_map(j['passenger'])['rating']),
        cancelledBy = j['cancelledBy'] as String?,
        cancelReason = j['cancelReason'] as String?,
        cancellationFee = _int(j['cancellationFee']),
        noShowAt = DateTime.tryParse((j['noShowAt'] as String?) ?? '')?.toLocal(),
        recipientName = _map(j['delivery'])['recipientName'] as String?,
        recipientPhone = _map(j['delivery'])['recipientPhone'] as String?,
        deliveryNote = _map(j['delivery'])['note'] as String?;

  final String id, code, status, serviceType, paymentMethod;
  final int fare;
  final int? commission;
  final Place pickup, dropoff;
  final List<Stop> stops;
  final String? polyline;
  final String passengerName;
  final double? passengerRating;
  final String? cancelledBy, cancelReason;

  /// Fee the passenger paid for cancelling late or not showing up; the driver gets it less commission.
  final int cancellationFee;

  /// While waiting at the pickup: when a no-show can be reported.
  final DateTime? noShowAt;

  /// Deliveries: who receives the parcel. The number is only sent while the trip is active.
  final String? recipientName, recipientPhone, deliveryNote;

  bool get isActive => const ['DRIVER_ASSIGNED', 'DRIVER_ARRIVED', 'IN_PROGRESS'].contains(status);
  bool get isDelivery => serviceType == 'DELIVERY';
  int get earnings => fare - (commission ?? 0);

  /// The first stop not yet reached, while the trip is in progress.
  Stop? get nextStop {
    if (status != 'IN_PROGRESS') return null;
    for (final s in stops) {
      if (!s.reached) return s;
    }
    return null;
  }

  /// Where the driver should be heading next: pickup, then each stop, then drop-off.
  Place get nextTarget => status == 'IN_PROGRESS' ? (nextStop ?? dropoff) : pickup;

  /// Why the trip ended, in words for the driver.
  String get cancelMessage {
    final fee = cancellationFee > 0 ? ' You get the ${cedis(cancellationFee)} fee, less Apex\'s commission.' : '';
    if (cancelReason == 'no_show') return 'You reported a no-show.$fee';
    if (cancelReason == 'driver_unreachable') {
      return 'We lost contact with your phone for a few minutes, so the trip went to another driver.';
    }
    return switch (cancelledBy) {
      'PASSENGER' => '${isDelivery ? 'The sender cancelled this delivery.' : 'The passenger cancelled this trip.'}$fee',
      'ADMIN' => 'Apex support ended this trip${cancelReason != null ? ': $cancelReason' : '.'}',
      _ => 'This trip is no longer assigned to you.',
    };
  }
}

/// Decodes a Google encoded polyline into points.
List<LatLng> decodePolyline(String encoded) {
  final points = <LatLng>[];
  var index = 0, lat = 0, lng = 0;
  while (index < encoded.length) {
    for (var i = 0; i < 2; i++) {
      var shift = 0, result = 0, b = 0;
      do {
        if (index >= encoded.length) return points;
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      // Arithmetic, not `~`: on the web `~` is unsigned 32-bit and would turn west into east.
      final delta = (result & 1) != 0 ? -((result >> 1) + 1) : (result >> 1);
      if (i == 0) {
        lat += delta;
      } else {
        lng += delta;
      }
    }
    points.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return points;
}

/// Reasons the server gives for a driver not being able to go online.
String blockerMessage(String code) => switch (code) {
      'ADD_VEHICLE' => 'Add your vehicle',
      'ADD_LICENSE' => "Add your driver's licence number",
      'ADD_DOCUMENTS' => 'Upload your documents',
      'AWAITING_VERIFICATION' => 'Apex is checking your documents',
      'COMMISSION_OWED' => 'Pay the Apex fees you owe from cash trips',
      _ => code,
    };

/// One in-trip chat message. [mine] is true for messages this driver sent.
class ChatMessage {
  ChatMessage.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        tripId = j['tripId'] as String,
        body = (j['body'] as String?) ?? '',
        mine = j['mine'] == true,
        readAt = DateTime.tryParse((j['readAt'] as String?) ?? ''),
        createdAt = DateTime.tryParse((j['createdAt'] as String?) ?? '')?.toLocal() ?? DateTime.now();

  final String id, tripId, body;
  final bool mine;
  DateTime? readAt;
  final DateTime createdAt;
}
