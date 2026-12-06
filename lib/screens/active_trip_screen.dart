import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/call_sheet.dart';
import '../widgets/common.dart';
import 'chat_screen.dart';

/// Drive to pickup, confirm arrival, start with the passenger's PIN, call at each stop, complete.
class ActiveTripScreen extends StatefulWidget {
  const ActiveTripScreen({super.key});

  @override
  State<ActiveTripScreen> createState() => _ActiveTripScreenState();
}

class _ActiveTripScreenState extends State<ActiveTripScreen> {
  GoogleMapController? _map;
  bool _working = false;
  DriverTrip? _completed;
  String? _fittedFor; // status + target the camera was last fitted to
  Timer? _tick; // redraws the no-show countdown while waiting at the pickup

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && context.read<DriverState>().trip?.status == 'DRIVER_ARRIVED') setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _noShow(DriverState s, DriverTrip t) async {
    final who = t.isDelivery ? 'sender' : 'passenger';
    final ok = await confirm(context, 'Report a no-show?',
        'Only if the $who is not at the pickup and you could not reach them. The trip ends, they pay the no-show fee, and you get it less Apex\'s commission.',
        yes: 'Report no-show', no: 'Keep waiting');
    if (!ok) return;
    await _run(() => s.tripAction('no-show'));
  }

  /// While waiting at the pickup: a countdown, then the option to report a no-show.
  Widget _noShowRow(DriverState s, DriverTrip t) {
    final at = t.noShowAt;
    if (at == null) return const SizedBox.shrink();
    final left = at.difference(DateTime.now());
    if (left > Duration.zero) {
      final mm = left.inMinutes, ss = (left.inSeconds % 60).toString().padLeft(2, '0');
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('Not here? You can report a no-show in $mm:$ss', style: TextStyle(color: Colors.grey.shade600)),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: _working ? null : () => _noShow(s, t),
        icon: const Icon(Icons.person_off_outlined),
        label: Text('${t.isDelivery ? 'Sender' : 'Passenger'} not here? Report no-show'),
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _start(DriverState s) async {
    final delivery = s.trip?.isDelivery == true;
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => _PinDialog(
        title: delivery ? 'Sender PIN' : 'Passenger PIN',
        message: delivery
            ? 'Ask the sender for the 4-digit PIN in their app when you collect the parcel.'
            : 'Ask the passenger for the 4-digit PIN in their app.',
        action: 'Start',
      ),
    );
    if (pin == null) return;
    await _run(() => s.tripAction('start', {'pin': pin}));
  }

  Future<void> _complete(DriverState s, DriverTrip t) async {
    final pos = s.position;
    final away = pos == null
        ? null
        : Geolocator.distanceBetween(pos.latitude, pos.longitude, t.dropoff.lat, t.dropoff.lng);
    final far = away != null && away > 1000;
    final ok = await confirm(
      context,
      far ? 'You are ${km(away)} from the drop-off' : (t.isDelivery ? 'Complete delivery?' : 'Complete trip?'),
      far
          ? 'Only end early if the ${t.isDelivery ? 'sender' : 'passenger'} asked you to. Trips ended away from the drop-off are reviewed by Apex.'
          : 'Only complete at the drop-off point.',
      yes: 'Complete',
      no: 'Not yet',
    );
    if (!ok || !mounted) return;
    String? code;
    if (t.isDelivery) {
      code = await showDialog<String>(
        context: context,
        builder: (_) => _PinDialog(
          title: 'Drop-off code',
          message: 'Ask ${t.recipientName ?? 'the recipient'} for the 4-digit code Apex texted them. Hand over the parcel only when it matches.',
          action: 'Complete',
        ),
      );
      if (code == null) return;
    }
    await _run(() async {
      await s.tripAction('complete', code == null ? null : {'pin': code});
      HapticFeedback.mediumImpact();
      setState(() => _completed = s.trip);
    });
  }

  Future<void> _cancel(DriverState s) async {
    final ok = await confirm(context, 'Cancel this trip?',
        'The ${s.trip?.isDelivery == true ? 'sender' : 'passenger'} will be matched with another driver. Frequent cancellations affect your account.',
        yes: 'Cancel trip', no: 'Keep trip');
    if (!ok) return;
    await _run(() async {
      await s.cancelTrip();
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> _navigate(DriverTrip t) async {
    final target = t.nextTarget;
    // Remaining stops become waypoints, so turn-by-turn covers the whole remaining route.
    final waypoints = t.status == 'IN_PROGRESS'
        ? t.stops.where((x) => !x.reached && x != target).map((x) => '${x.lat},${x.lng}').join('|')
        : '';
    final uri = Uri.parse('https://www.google.com/maps/dir/?api=1'
        '&destination=${target.lat},${target.lng}&travelmode=driving'
        '${waypoints.isNotEmpty ? '&waypoints=${Uri.encodeComponent(waypoints)}' : ''}');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      showInfo(context, 'Could not open maps');
    }
  }

  Future<void> _call(DriverState s) async {
    try {
      final t = s.trip!;
      final res = await s.api.post('/trips/${t.id}/call');
      if (!mounted) return;
      await showCallSheet(context,
          name: t.passengerName,
          number: res['proxyNumber'] as String?,
          code: res['code'] as String?,
          onChat: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(trip: t))));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _sos(DriverState s) async {
    final ok = await confirm(context, 'Send an emergency alert?',
        'Apex safety will be alerted with your location. If you are in danger, call 112 or 191.',
        yes: 'Send alert', no: 'Cancel');
    if (!ok) return;
    try {
      final pos = s.position;
      final res = await s.api.post('/trips/${s.trip!.id}/sos', {
        if (pos != null) 'lat': pos.latitude,
        if (pos != null) 'lng': pos.longitude,
      });
      if (mounted) showInfo(context, (res['message'] as String?) ?? 'Alert sent');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Fits the camera to the driver and the next target, once per leg of the trip.
  void _fit(DriverState s, {bool force = false}) {
    final t = s.trip;
    if (t == null || _map == null) return;
    final key = '${t.status}:${t.nextTarget.lat},${t.nextTarget.lng}';
    if (!force && key == _fittedFor) return;
    _fittedFor = key;
    final pts = [t.nextTarget.latLng, if (s.position != null) s.position!];
    var minLat = pts.first.latitude, maxLat = minLat, minLng = pts.first.longitude, maxLng = minLng;
    for (final p in pts) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    _map!.animateCamera(CameraUpdate.newLatLngBounds(
      LatLngBounds(southwest: LatLng(minLat - 0.002, minLng - 0.002), northeast: LatLng(maxLat + 0.002, maxLng + 0.002)),
      60,
    ));
  }

  Set<Marker> _markers(DriverTrip t) => {
        if (t.status != 'IN_PROGRESS')
          Marker(
            markerId: const MarkerId('pickup'),
            position: t.pickup.latLng,
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
            infoWindow: InfoWindow(title: 'Pickup', snippet: t.pickup.address),
          ),
        for (final stop in t.stops)
          Marker(
            markerId: MarkerId('stop${stop.seq}'),
            position: stop.latLng,
            alpha: stop.reached ? 0.4 : 1,
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
            infoWindow: InfoWindow(title: 'Stop ${stop.seq}${stop.reached ? ' (done)' : ''}', snippet: stop.address),
          ),
        Marker(
          markerId: const MarkerId('dropoff'),
          position: t.dropoff.latLng,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: InfoWindow(title: 'Drop-off', snippet: t.dropoff.address),
        ),
      };

  Set<Polyline> _route(DriverTrip t) {
    final pts = t.polyline == null ? const <LatLng>[] : decodePolyline(t.polyline!);
    if (pts.length < 2) return const {};
    return {Polyline(polylineId: const PolylineId('route'), points: pts, width: 5, color: Brand.accent)};
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<DriverState>();
    final done = _completed;
    if (done != null) return _summary(s, done);

    final t = s.trip;
    if (t == null || !t.isActive) return _ended(s, t);

    WidgetsBinding.instance.addPostFrameCallback((_) => _fit(s));
    final target = t.nextTarget;
    final stop = t.nextStop;
    final who = t.isDelivery ? 'parcel from ${t.passengerName}' : t.passengerName;
    final (title, action, onAction) = switch (t.status) {
      'DRIVER_ASSIGNED' => ('Pick up $who', 'I have arrived', () => _run(() => s.tripAction('arrive'))),
      'DRIVER_ARRIVED' => (
          t.isDelivery ? 'Collect the parcel' : 'Waiting for ${t.passengerName}',
          t.isDelivery ? 'Parcel collected' : 'Start trip',
          () => _start(s),
        ),
      _ when stop != null => (
          'Stop ${stop.seq} of ${t.stops.length}',
          'Arrived at stop',
          () => _run(() => s.reachStop(stop)),
        ),
      _ => (
          t.isDelivery ? 'Deliver to ${t.recipientName ?? 'the recipient'}' : 'Drop off ${t.passengerName}',
          t.isDelivery ? 'Complete delivery' : 'Complete trip',
          () => _complete(s, t),
        ),
    };
    final targetLabel = switch (t.status) {
      'IN_PROGRESS' when stop != null => 'Stop',
      'IN_PROGRESS' => 'Drop-off',
      _ => 'Pickup',
    };

    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Stack(children: [
          GoogleMap(
            initialCameraPosition: CameraPosition(target: s.position ?? target.latLng, zoom: 15),
            myLocationEnabled: true,
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            markers: _markers(t),
            polylines: _route(t),
            padding: const EdgeInsets.only(bottom: 320, top: 40),
            onMapCreated: (c) {
              _map = c;
              Future.delayed(const Duration(milliseconds: 300), () => _fit(s, force: true));
            },
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Material(
                  elevation: 3,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Text('Trip ${t.code}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
                const Spacer(),
                IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: Colors.red.shade700),
                  tooltip: 'Emergency',
                  onPressed: () => _sos(s),
                  icon: const Icon(Icons.sos, color: Colors.white),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(onPressed: () => _fit(s, force: true), icon: const Icon(Icons.center_focus_strong)),
              ]),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                boxShadow: const [BoxShadow(blurRadius: 16, color: Colors.black26)],
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (!s.connected)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('Reconnecting… your location is still being sent.',
                            style: TextStyle(color: Colors.orange.shade800, fontWeight: FontWeight.w600)),
                      ),
                    Row(children: [
                      Expanded(child: Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
                      if (t.passengerRating != null) Text('★ ${t.passengerRating!.toStringAsFixed(1)}'),
                    ]),
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        targetLabel == 'Pickup' ? Icons.trip_origin : (targetLabel == 'Stop' ? Icons.more_vert : Icons.location_on),
                        color: targetLabel == 'Pickup' ? Brand.success : null,
                      ),
                      title: Text(target.address, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text('$targetLabel  •  ${t.paymentMethod == 'CASH' ? 'Collect cash' : 'Paid in app'}  •  ${cedis(t.fare)}'),
                      trailing: IconButton.filledTonal(onPressed: () => _navigate(t), icon: const Icon(Icons.navigation_outlined)),
                    ),
                    if (t.status == 'IN_PROGRESS' && stop != null)
                      Text('Then: ${t.dropoff.address}', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.grey.shade600)),
                    if (t.status == 'DRIVER_ARRIVED') ...[
                      Text('Ask for the 4-digit PIN shown in their app before you start.', style: TextStyle(color: Colors.grey.shade600)),
                      _noShowRow(s, t),
                    ],
                    if (t.isDelivery && t.recipientName != null) _recipientCard(t),
                    const SizedBox(height: 8),
                    Row(children: [
                      IconButton.filledTonal(onPressed: () => _call(s), icon: const Icon(Icons.call), tooltip: 'Call'),
                      const SizedBox(width: 4),
                      Badge(
                        isLabelVisible: s.chatUnread > 0,
                        label: Text('${s.chatUnread}'),
                        child: IconButton.filledTonal(
                          tooltip: 'Message ${t.isDelivery ? 'sender' : 'passenger'}',
                          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(trip: t))),
                          icon: const Icon(Icons.chat_bubble_outline_rounded),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          onPressed: _working ? null : onAction,
                          child: _working
                              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Text(action),
                        ),
                      ),
                    ]),
                    if (t.status != 'IN_PROGRESS')
                      TextButton(onPressed: _working ? null : () => _cancel(s), child: const Text('Cancel trip'))
                    else
                      const SizedBox(height: 8),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  /// Who gets the parcel, what it is, and a direct line to them.
  Widget _recipientCard(DriverTrip t) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(color: Colors.grey.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.inventory_2_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('For ${t.recipientName}', style: const TextStyle(fontWeight: FontWeight.w700)),
              if ((t.deliveryNote ?? '').isNotEmpty)
                Text(t.deliveryNote!, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.grey.shade700)),
            ]),
          ),
          if (t.recipientPhone != null)
            IconButton(
              tooltip: 'Call ${t.recipientName}',
              onPressed: () => launchUrl(Uri.parse('tel:${t.recipientPhone}')),
              icon: const Icon(Icons.call_outlined),
            ),
        ]),
      );

  /// The trip ended without being completed here: cancelled by the passenger, support,
  /// or reassigned because the phone lost contact.
  Widget _ended(DriverState s, DriverTrip? t) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Icon(Icons.cancel_outlined, size: 64),
              const SizedBox(height: 12),
              const Text('Trip cancelled', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(t?.cancelMessage ?? 'This trip is no longer assigned to you.', textAlign: TextAlign.center),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () {
                  s.clearFinishedTrip();
                  Navigator.pop(context);
                },
                child: const Text('Back to map'),
              ),
            ]),
          ),
        ),
      );

  Widget _summary(DriverState s, DriverTrip t) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Spacer(),
            const Icon(Icons.check_circle, color: Brand.success, size: 72),
            const SizedBox(height: 12),
            Text(t.isDelivery ? 'Delivery completed' : 'Trip completed',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 24),
            if (t.paymentMethod == 'CASH') ...[
              Text(t.isDelivery ? 'Collect from the sender' : 'Collect from passenger', textAlign: TextAlign.center),
              Text(cedis(t.fare), textAlign: TextAlign.center, style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800)),
            ] else
              const Text('Paid in the app. No cash to collect.', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text('Fare ${cedis(t.fare)}  •  Apex fee ${cedis(t.commission)}  •  You earn ${cedis(t.earnings)}', textAlign: TextAlign.center),
            const Spacer(),
            FilledButton(
              onPressed: () async {
                await _rate(s, t);
                s.clearFinishedTrip();
                if (mounted) Navigator.pop(context);
              },
              child: Text('Rate ${t.isDelivery ? 'sender' : 'passenger'} and continue'),
            ),
            TextButton(
              onPressed: () {
                s.clearFinishedTrip();
                Navigator.pop(context);
              },
              child: const Text('Skip rating'),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _rate(DriverState s, DriverTrip t) async {
    final stars = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(title: Text('Rate ${t.passengerName}'), children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 1; i <= 5; i++)
            IconButton(onPressed: () => Navigator.pop(c, i), icon: const Icon(Icons.star_rounded, color: Brand.accent, size: 36)),
        ]),
      ]),
    );
    if (stars != null) await s.api.post('/trips/${t.id}/rate', {'stars': stars}).catchError((_) => null);
  }
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.title, required this.message, required this.action});
  final String title, message, action;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_ctrl.text.length == 4) Navigator.pop(context, _ctrl.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(widget.message),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            autofocus: true,
            maxLength: 4,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(fontSize: 28, letterSpacing: 10, fontWeight: FontWeight.w800),
            decoration: const InputDecoration(counterText: ''),
            onSubmitted: (_) => _submit(),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: _submit, child: Text(widget.action)),
        ],
      );
}
