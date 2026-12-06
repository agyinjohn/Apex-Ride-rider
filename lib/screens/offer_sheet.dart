import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

Future<void> showOfferSheet(BuildContext context) => showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      builder: (_) => const _OfferSheet(),
    );

/// New trip request with a countdown. Closes itself when the offer expires.
class _OfferSheet extends StatefulWidget {
  const _OfferSheet();

  @override
  State<_OfferSheet> createState() => _OfferSheetState();
}

class _OfferSheetState extends State<_OfferSheet> {
  Timer? _timer;
  int _left = 15;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    final o = context.read<DriverState>().offer;
    if (o != null) _left = o.secondsLeft;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final current = context.read<DriverState>().offer;
      setState(() => _left = current?.secondsLeft ?? 0);
      if (_left <= 0) _close();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _close() {
    _timer?.cancel();
    if (mounted && Navigator.canPop(context)) Navigator.pop(context);
  }

  Future<void> _accept() async {
    if (_working) return;
    setState(() => _working = true);
    final state = context.read<DriverState>();
    final messenger = ScaffoldMessenger.of(context);
    _close();
    try {
      await state.accept();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _decline() async {
    final state = context.read<DriverState>();
    _close();
    await state.decline();
  }

  @override
  Widget build(BuildContext context) {
    final o = context.watch<DriverState>().offer;
    if (o == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _close());
      return const SizedBox(height: 200);
    }
    final pay = switch (o.paymentMethod) { 'CASH' => 'Cash', 'MOMO' => 'Mobile Money', _ => 'Wallet' };
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            IconTile(categoryIcon(o.category)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(o.serviceType == 'DELIVERY' ? 'New delivery' : 'New trip', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                Text([
                  if (o.passengerName != null) o.passengerName!,
                  if (o.passengerRating != null) '★ ${o.passengerRating!.toStringAsFixed(1)}',
                  pay,
                ].join('  •  ')),
              ]),
            ),
            SizedBox(
              width: 52,
              height: 52,
              child: Stack(alignment: Alignment.center, children: [
                CircularProgressIndicator(value: (_left / o.expiresInS).clamp(0, 1), color: Brand.accent, strokeWidth: 5),
                Text('$_left', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          Text(cedis(o.fare), style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800)),
          Text(
            [
              '${km(o.tripDistanceM)} trip',
              if (o.tripDurationS != null) 'about ${minutes(o.tripDurationS!)}',
              if (o.paymentMethod == 'CASH') 'collect cash',
            ].join('  •  '),
            style: TextStyle(color: Colors.grey.shade600),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.trip_origin, color: Brand.success),
            title: Text(o.pickup.address, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text('${minutes(o.toPickupEtaS)} away  •  ${km(o.toPickupM)}'),
          ),
          for (final stop in o.stops)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.more_vert),
              title: Text('Stop: ${stop.address}', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.location_on),
            title: Text(o.dropoff.address, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: _working ? null : _decline,
                child: const Text('Decline'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: FilledButton(onPressed: _working ? null : _accept, child: const Text('Accept'))),
          ]),
        ]),
      ),
    );
  }
}
