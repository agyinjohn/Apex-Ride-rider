import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

/// Today's trips and net earnings, plus the wallet: a negative balance is commission
/// owed to Apex from cash trips.
class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key});

  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> {
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await context.read<DriverState>().api.get('/drivers/me/earnings');
      if (mounted) setState(() => _data = Map<String, dynamic>.from(res));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Earnings')),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                Text('Today', style: TextStyle(color: Colors.grey.shade600)),
                Text(cedis(d['today']['net']), style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Row(children: [
                  _stat('Trips', '${d['today']['trips']}'),
                  _stat('Fares', cedis(d['today']['gross'])),
                  _stat('Apex fee', cedis(d['today']['commission'])),
                ]),
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: surfaceMuted(context), borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    const Icon(Icons.account_balance_wallet_outlined),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text((d['wallet']['balance'] as num) < 0 ? 'You owe Apex (cash trip fees)' : 'Wallet balance',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    Text(cedis(d['wallet']['balance'] as num), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ]),
                ),
                const SizedBox(height: 16),
                const Text('Recent activity', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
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

  Widget _stat(String label, String value) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text(label, style: TextStyle(color: Colors.grey.shade600)),
        ]),
      );
}
