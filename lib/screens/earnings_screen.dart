import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'cash_out_sheet.dart';
import 'pay_fees_sheet.dart';

/// Today's and this week's earnings, recent trips, and the wallet: a negative balance is
/// commission owed to Apex from cash trips.
class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key});

  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> {
  Map<String, dynamic>? _data;
  List<Map<String, dynamic>> _trips = const [];
  bool _week = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<DriverState>().api;
    try {
      final res = await api.get('/drivers/me/earnings');
      final trips = await api.get('/trips', query: {'limit': '20'});
      if (!mounted) return;
      setState(() {
        _data = Map<String, dynamic>.from(res);
        _trips = [for (final t in (trips['items'] as List)) Map<String, dynamic>.from(t)];
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final s = context.watch<DriverState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Earnings')),
      body: d == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center),
                      TextButton(onPressed: _load, child: const Text('Try again')),
                    ]),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Today')),
                    ButtonSegment(value: true, label: Text('Last 7 days')),
                  ],
                  selected: {_week},
                  onSelectionChanged: (v) => setState(() => _week = v.first),
                ),
                const SizedBox(height: 16),
                ..._summary(Map<String, dynamic>.from((_week ? d['last7Days'] : d['today']) ?? d['today'])),
                const SizedBox(height: 24),
                _wallet(context, s, Map<String, dynamic>.from(d['wallet'])),
                const SizedBox(height: 24),
                const Text('Recent trips', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                if (_trips.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('No trips yet.', style: TextStyle(color: Colors.grey.shade600)),
                  ),
                for (final t in _trips) _tripTile(t),
                const SizedBox(height: 16),
                const Text('Wallet activity', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                for (final e in (d['wallet']['entries'] as List))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e['description'] as String),
                    subtitle: Text(DateFormat('d MMM, HH:mm').format(DateTime.parse(e['at'] as String).toLocal())),
                    trailing: Text(cedis(e['amount'] as num),
                        style: TextStyle(fontWeight: FontWeight.w700, color: (e['amount'] as num) > 0 ? Brand.success : null)),
                  ),
              ]),
            ),
    );
  }

  List<Widget> _summary(Map<String, dynamic> p) => [
        Text(_week ? 'Last 7 days' : 'Today', style: TextStyle(color: Colors.grey.shade600)),
        Text(cedis(p['net'] as num?), style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Row(children: [
          _stat('Trips', '${p['trips'] ?? 0}'),
          _stat('Fares', cedis(p['gross'] as num?)),
          _stat('Apex fee', cedis(p['commission'] as num?)),
        ]),
      ];

  Widget _wallet(BuildContext context, DriverState s, Map<String, dynamic> w) {
    final balance = (w['balance'] as num?) ?? 0;
    final limit = (s.profile?['maxDebt'] as num?) ?? 0;
    final owes = balance < 0;
    final blocked = s.blockers.contains('COMMISSION_OWED');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: blocked ? Colors.red.shade50 : surfaceMuted(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.account_balance_wallet_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Text(owes ? 'You owe Apex (fees from cash trips)' : 'Wallet balance',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          Text(cedis(owes ? -balance : balance), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        ]),
        if (owes && limit > 0) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: (-balance / limit).clamp(0, 1).toDouble(),
            color: blocked ? Colors.red : Brand.accent,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 6),
          Text(
            blocked
                ? 'You have reached the ${cedis(limit)} limit. Pay your fees to go online again.'
                : 'You can owe up to ${cedis(limit)} before trips pause.',
            style: TextStyle(color: Colors.grey.shade700),
          ),
        ],
        if (owes) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () async {
              if (await showPayFeesSheet(context) == true && mounted) {
                showInfo(this.context, 'Payment received. Thank you!');
                _load();
              }
            },
            icon: const Icon(Icons.payments_outlined),
            label: const Text('Pay fees'),
          ),
        ],
        if (balance > 0) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () async {
              if (await showCashOutSheet(context) == true && mounted) _load();
            },
            icon: const Icon(Icons.north_east),
            label: const Text('Cash out to MoMo'),
          ),
        ],
      ]),
    );
  }

  Widget _tripTile(Map<String, dynamic> t) {
    final status = t['status'] as String;
    final when = DateTime.tryParse((t['requestedAt'] as String?) ?? '')?.toLocal();
    final label = switch (status) {
      'COMPLETED' => cedis(t['fare'] as num?),
      'CANCELLED' => 'Cancelled',
      _ => status.replaceAll('_', ' ').toLowerCase(),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: IconTile(t['serviceType'] == 'DELIVERY' ? Icons.local_shipping_outlined : Icons.directions_car_filled, size: 40),
      title: Text((t['dropoffAddress'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(when == null ? '' : DateFormat('d MMM, HH:mm').format(when)),
      trailing: Text(label,
          style: TextStyle(fontWeight: FontWeight.w700, color: status == 'COMPLETED' ? null : Colors.grey.shade600)),
    );
  }

  Widget _stat(String label, String value) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text(label, style: TextStyle(color: Colors.grey.shade600)),
        ]),
      );
}
