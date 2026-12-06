import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

/// Drive to pickup, confirm arrival, start with the passenger's PIN, complete.
class ActiveTripScreen extends StatefulWidget {
  const ActiveTripScreen({super.key});

  @override
  State<ActiveTripScreen> createState() => _ActiveTripScreenState();
}

class _ActiveTripScreenState extends State<ActiveTripScreen> {
  GoogleMapController? _map;
  bool _working = false;
  DriverTrip? _completed;

  Future<void> _run(Future<void> Function() action) async {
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
    final pin = await showDialog<String>(context: context, builder: (_) => const _PinDialog());
    if (pin == null) return;
    await _run(() => s.tripAction('start', {'pin': pin}));
  }

  Future<void> _complete(DriverState s) async {
    final ok = await confirm(context, 'Complete trip?', 'Only complete the trip at the drop-off point.', yes: 'Complete');
    if (!ok) return;
    await _run(() async {
      await s.tripAction('complete');
      setState(() => _completed = s.trip);
    });
  }

  Future<void> _cancel(DriverState s) async {
    final ok = await confirm(context, 'Cancel this trip?', 'The passenger will be matched with another driver. Frequent cancellations affect your account.',
        yes: 'Cancel trip', no: 'Keep trip');
    if (!ok) return;
    await _run(() async {
      await s.cancelTrip();
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> _navigate(Place target) async {
    final uri = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=${target.lat},${target.lng}&travelmode=driving');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _call(DriverState s) async {
    try {
      final res = await s.api.post('/trips/${s.trip!.id}/call');
      final number = res['proxyNumber'] as String?;
      if (number == null) {
        if (mounted) showInfo(context, 'Calling is not set up yet on this server');
        return;
      }
      await launchUrl(Uri.parse('tel:$number'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _fit(DriverState s) {
    final t = s.trip;
    if (t == null || _map == null) return;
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

  @override
  Widget build(BuildContext context) {
    final s = context.watch<DriverState>();
    final done = _completed;
    if (done != null) return _summary(s, done);

    final t = s.trip;
    if (t == null || !t.isActive) {
      // Trip was cancelled by the passenger.
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Icon(Icons.cancel_outlined, size: 64),
              const SizedBox(height: 12),
              const Text('Trip cancelled', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              const Text('The passenger cancelled this trip.', textAlign: TextAlign.center),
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
    }

    final target = t.nextTarget;
    final (title, action, onAction) = switch (t.status) {
      'DRIVER_ASSIGNED' => ('Pick up ${t.passengerName}', 'I have arrived', () => _run(() => s.tripAction('arrive'))),
      'DRIVER_ARRIVED' => ('Waiting for ${t.passengerName}', 'Start trip', () => _start(s)),
      _ => ('Drop off ${t.passengerName}', 'Complete trip', () => _complete(s)),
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
            markers: {
              Marker(
                markerId: const MarkerId('target'),
                position: target.latLng,
                icon: BitmapDescriptor.defaultMarkerWithHue(t.status == 'IN_PROGRESS' ? BitmapDescriptor.hueRed : BitmapDescriptor.hueGreen),
                infoWindow: InfoWindow(title: t.status == 'IN_PROGRESS' ? 'Drop-off' : 'Pickup', snippet: target.address),
              ),
            },
            padding: const EdgeInsets.only(bottom: 300, top: 40),
            onMapCreated: (c) {
              _map = c;
              Future.delayed(const Duration(milliseconds: 300), () => _fit(s));
            },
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
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(child: Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
                      if (t.passengerRating != null) Text('★ ${t.passengerRating!.toStringAsFixed(1)}'),
                    ]),
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(t.status == 'IN_PROGRESS' ? Icons.location_on : Icons.trip_origin,
                          color: t.status == 'IN_PROGRESS' ? null : Brand.success),
                      title: Text(target.address, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${t.paymentMethod == 'CASH' ? 'Collect cash' : 'Paid in app'}  •  ${cedis(t.fare)}'),
                      trailing: IconButton.filledTonal(onPressed: () => _navigate(target), icon: const Icon(Icons.navigation_outlined)),
                    ),
                    if (t.stops.isNotEmpty && t.status == 'IN_PROGRESS')
                      Text('${t.stops.length} stop(s) on the way', style: TextStyle(color: Colors.grey.shade600)),
                    const SizedBox(height: 8),
                    Row(children: [
                      IconButton.filledTonal(onPressed: () => _call(s), icon: const Icon(Icons.call)),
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
                      TextButton(onPressed: _working ? null : () => _cancel(s), child: const Text('Cancel trip')),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _summary(DriverState s, DriverTrip t) {
    final net = t.fare - (t.commission ?? 0);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Spacer(),
            const Icon(Icons.check_circle, color: Brand.success, size: 72),
            const SizedBox(height: 12),
            const Text('Trip completed', textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 24),
            if (t.paymentMethod == 'CASH') ...[
              const Text('Collect from passenger', textAlign: TextAlign.center),
              Text(cedis(t.fare), textAlign: TextAlign.center, style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800)),
            ] else
              const Text('Paid in the app. No cash to collect.', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text('Fare ${cedis(t.fare)}  •  Apex fee ${cedis(t.commission)}  •  You earn ${cedis(net)}', textAlign: TextAlign.center),
            const Spacer(),
            FilledButton(
              onPressed: () async {
                await _rate(s, t);
                s.clearFinishedTrip();
                if (mounted) Navigator.pop(context);
              },
              child: const Text('Rate passenger and continue'),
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
  const _PinDialog();

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _ctrl = TextEditingController();

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Passenger PIN'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Ask the passenger for the 4-digit PIN in their app.'),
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
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              if (_ctrl.text.length == 4) Navigator.pop(context, _ctrl.text);
            },
            child: const Text('Start'),
          ),
        ],
      );
}
