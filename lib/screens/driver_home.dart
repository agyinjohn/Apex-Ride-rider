import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/push.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'active_trip_screen.dart';
import 'documents_screen.dart';
import 'earnings_screen.dart';
import 'pay_fees_sheet.dart';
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
  bool _follow = true; // keep the map on the driver until they pan it
  LatLng? _lastCentered;
  Map<String, dynamic>? _today;
  StreamSubscription<Map<String, dynamic>>? _pushTaps;

  @override
  void initState() {
    super.initState();
    _loadEarnings();
    // A document review notification opens the documents list.
    _pushTaps = Push.instance.opened.listen((data) {
      if (data['type'] == 'documents' && mounted) _openDocuments();
    });
  }

  @override
  void dispose() {
    _pushTaps?.cancel();
    super.dispose();
  }

  Future<void> _loadEarnings() async {
    try {
      final res = await context.read<DriverState>().api.get('/drivers/me/earnings');
      if (mounted) setState(() => _today = Map<String, dynamic>.from(res['today']));
    } catch (_) {}
  }

  /// Reacts to state changes: shows a new offer once and opens the trip screen once.
  void _react(DriverState s) {
    final notice = s.takeNotice();
    if (notice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showInfo(context, notice);
      });
    }
    final offer = s.offer;
    if (offer != null && offer.tripId != _shownOfferId && offer.secondsLeft > 1) {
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
    if (pos != null && _follow && pos != _lastCentered) {
      _lastCentered = pos;
      WidgetsBinding.instance.addPostFrameCallback((_) => _map?.animateCamera(CameraUpdate.newLatLng(pos)));
    }
  }

  Future<void> _openDocuments() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const DocumentsScreen()));
    if (mounted) context.read<DriverState>().refreshProfile().catchError((_) {});
  }

  Future<void> _openProfile() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileScreen()));
    if (mounted) context.read<DriverState>().refreshProfile().catchError((_) {});
  }

  Future<void> _openEarnings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const EarningsScreen()));
    _loadEarnings();
  }

  Future<void> _payFees() async {
    if (await showPayFeesSheet(context) == true && mounted) {
      showInfo(context, 'Payment received. Thank you!');
      _loadEarnings();
    }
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

  List<Widget> _blockedPanel(DriverState s, List<String> blockers) {
    final (title, body, button, onPressed) = switch (blockers.first) {
      'ADD_VEHICLE' => ('Add your vehicle to start driving', 'We need your vehicle details and licence.', 'Add vehicle', _openProfile),
      'COMMISSION_OWED' => (
          'Pay your Apex fees to drive',
          'You owe ${cedis(s.feesOwed)} from cash trips. '
              'The limit is ${cedis(s.profile?['maxDebt'] as num?)}.',
          'Pay now',
          _payFees,
        ),
      'ADD_DOCUMENTS' => (
          'Upload your documents',
          'Your licence, Ghana Card, vehicle papers and a photo. You can drive once they are approved.',
          'Upload documents',
          _openDocuments,
        ),
      _ => ('Your documents are being checked', 'We will notify you when you can go online.', 'See documents', _openDocuments),
    };
    return [
      Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text(body, style: TextStyle(color: Colors.grey.shade600)),
      if (blockers.length > 1 && !(blockers.length == 2 && blockers.first == 'ADD_DOCUMENTS' && blockers.contains('AWAITING_VERIFICATION'))) ...[
        const SizedBox(height: 8),
        for (final b in blockers.skip(1).where((b) => !(b == 'AWAITING_VERIFICATION' && blockers.contains('ADD_DOCUMENTS'))))
          Row(children: [
            const Icon(Icons.radio_button_unchecked, size: 16),
            const SizedBox(width: 6),
            Expanded(child: Text(blockerMessage(b))),
          ]),
      ],
      const SizedBox(height: 12),
      FilledButton(onPressed: onPressed, child: Text(button)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<DriverState>();
    _react(s);
    final blockers = s.hardBlockers;
    final blocked = blockers.isNotEmpty && !s.online;

    return Scaffold(
      body: Stack(children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(target: s.position ?? const LatLng(5.5600, -0.2050), zoom: 15),
          myLocationEnabled: s.online,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          onMapCreated: (c) => _map = c,
          onCameraMoveStarted: () => _follow = false,
        ),
        if (s.online && !s.connected)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(top: 64),
              child: Center(
                child: Material(
                  color: Brand.ink,
                  borderRadius: BorderRadius.circular(20),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                      SizedBox(width: 10),
                      Text('Reconnecting…', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              IconButton.filledTonal(
                icon: const Icon(Icons.person_outline),
                onPressed: _openProfile,
              ),
              const Spacer(),
              Material(
                elevation: 3,
                borderRadius: BorderRadius.circular(24),
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: _openEarnings,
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
                  _follow = true;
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
                  if (blocked)
                    ..._blockedPanel(s, blockers)
                  else if (s.offersPaused) ...[
                    const Text('Trips are paused', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('You owe ${cedis(s.feesOwed)} in Apex fees from cash trips, over the '
                        '${cedis(s.profile?['maxDebt'] as num?)} limit. Pay to start getting trips again.',
                        style: TextStyle(color: Colors.grey.shade600)),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _payFees, child: const Text('Pay now')),
                    const SizedBox(height: 8),
                    OutlinedButton(onPressed: s.busy ? null : () => _toggle(s), child: const Text('Go offline')),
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
