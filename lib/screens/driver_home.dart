import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'active_trip_screen.dart';
import 'earnings_screen.dart';
import 'offer_sheet.dart';
import 'profile_screen.dart';

/// Map with the online switch. Offers pop up over it; an accepted trip opens the trip screen.
class DriverHome extends StatefulWidget {
  const DriverHome({super.key});

  @override
  State<DriverHome> createState() => _DriverHomeState();
}

class _DriverHomeState extends State<DriverHome> {
  GoogleMapController? _map;
  String? _shownOfferId;
  bool _tripOpen = false;
  Map<String, dynamic>? _today;

  @override
  void initState() {
    super.initState();
    _loadEarnings();
  }

  Future<void> _loadEarnings() async {
    try {
      final res = await context.read<DriverState>().api.get('/drivers/me/earnings');
      if (mounted) setState(() => _today = Map<String, dynamic>.from(res['today']));
    } catch (_) {}
  }

  /// Reacts to state changes: shows a new offer once and opens the trip screen once.
  void _react(DriverState s) {
    final offer = s.offer;
    if (offer != null && offer.tripId != _shownOfferId) {
      _shownOfferId = offer.tripId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showOfferSheet(context);
      });
    }
    if (s.trip?.isActive == true && !_tripOpen) {
      _tripOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const ActiveTripScreen()));
        _tripOpen = false;
        _loadEarnings();
      });
    }
    final pos = s.position;
    if (pos != null) WidgetsBinding.instance.addPostFrameCallback((_) => _map?.animateCamera(CameraUpdate.newLatLng(pos)));
  }

  Future<void> _toggle(DriverState s) async {
    try {
      if (s.online) {
        await s.goOffline();
      } else {
        await s.goOnline();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<DriverState>();
    _react(s);
    final blocked = !s.hasVehicle || !s.verified;

    return Scaffold(
      body: Stack(children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(target: s.position ?? const LatLng(5.5600, -0.2050), zoom: 15),
          myLocationEnabled: s.online,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          onMapCreated: (c) => _map = c,
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              IconButton.filledTonal(
                icon: const Icon(Icons.person_outline),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileScreen())),
              ),
              const Spacer(),
              Material(
                elevation: 3,
                borderRadius: BorderRadius.circular(24),
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EarningsScreen())),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    child: Text(
                      _today == null ? 'Earnings' : '${cedis(_today!['net'])} today',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                ),
              ),
              const Spacer(),
              IconButton.filledTonal(
                icon: const Icon(Icons.my_location),
                onPressed: () {
                  if (s.position != null) _map?.animateCamera(CameraUpdate.newLatLngZoom(s.position!, 16));
                },
              ),
            ]),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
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
                  if (blocked) ...[
                    Text(!s.hasVehicle ? 'Add your vehicle to start driving' : 'Your documents are being reviewed',
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(!s.hasVehicle ? 'We need your car details and licence.' : 'You can go online once Apex verifies your account.',
                        style: TextStyle(color: Colors.grey.shade600)),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileScreen()));
                        if (context.mounted) context.read<DriverState>().refreshProfile();
                      },
                      child: Text(!s.hasVehicle ? 'Add vehicle' : 'Check status'),
                    ),
                  ] else ...[
                    Text(s.online ? "You're online" : "You're offline", style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(s.online ? 'Looking for trips near you…' : 'Go online to start receiving trips.',
                        style: TextStyle(color: Colors.grey.shade600)),
                    if (s.online) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator(color: Brand.accent)),
                    const SizedBox(height: 16),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: s.online ? Brand.ink : Brand.accent),
                      onPressed: s.busy ? null : () => _toggle(s),
                      child: s.busy
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : Text(s.online ? 'Go offline' : 'Go online'),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
