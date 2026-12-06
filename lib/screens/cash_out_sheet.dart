import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

/// Cash out earnings to the driver's Mobile Money wallet. Returns true if money was sent.
Future<bool?> showCashOutSheet(BuildContext context) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const CashOutSheet(),
    );

const momoNetworks = {'MTN': 'MTN MoMo', 'TELECEL': 'Telecel Cash', 'AIRTELTIGO': 'AirtelTigo Money'};

enum _Stage { loading, account, amount, done }

class CashOutSheet extends StatefulWidget {
  const CashOutSheet({super.key});

  @override
  State<CashOutSheet> createState() => _CashOutSheetState();
}

class _CashOutSheetState extends State<CashOutSheet> {
  _Stage _stage = _Stage.loading;
  Map<String, dynamic>? _data;
  bool _busy = false;
  String? _error;
  bool _all = true;
  final _amount = TextEditingController();
  String _network = 'MTN';
  final _number = TextEditingController();
  final _name = TextEditingController();

  DriverState get _s => context.read<DriverState>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    _number.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _s.payoutOverview();
      if (!mounted) return;
      setState(() {
        _data = d;
        _stage = d['account'] == null ? _Stage.account : _Stage.amount;
        _prefill();
      });
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    }
  }

  void _prefill() {
    final a = _data?['account'] as Map?;
    if (a != null) {
      _network = a['network'] as String;
      _number.text = (a['number'] as String).replaceFirst('+233', '0');
      _name.text = (a['name'] as String?) ?? '';
    } else if (_name.text.isEmpty) {
      _name.text = (_s.me?['name'] as String?) ?? '';
      _number.text = ((_s.me?['phone'] as String?) ?? '').replaceFirst('+233', '0');
    }
  }

  int get _available => ((_data?['available'] as num?) ?? 0).round();
  int get _minimum => ((_data?['minimum'] as num?) ?? 1000).round();

  (int?, String?) _chosen() {
    if (_all) return (_available, null);
    final v = double.tryParse(_amount.text.trim().replaceAll(',', ''));
    if (v == null) return (null, 'Enter an amount');
    final p = (v * 100).round();
    if (p < _minimum) return (null, 'The smallest cash-out is ${cedis(_minimum)}');
    if (p > _available) return (null, 'You can cash out up to ${cedis(_available)}');
    return (p, null);
  }

  Future<void> _saveAccount() async {
    if (_name.text.trim().length < 2) return setState(() => _error = 'Enter the name on the MoMo wallet');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = await _s.setPayoutAccount(_network, _number.text.trim(), _name.text.trim());
      if (mounted) {
        setState(() {
          _data = d;
          _stage = _Stage.amount;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final (amount, problem) = _chosen();
    if (amount == null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = await _s.requestPayout(amount);
      if (mounted) {
        setState(() {
          _data = d;
          _stage = _Stage.done;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _message(Object e) => e is ApiException ? e.message : 'Something went wrong. Please try again.';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SheetHandle(),
            const SizedBox(height: 12),
            ...switch (_stage) {
              _Stage.loading => [
                  if (_error == null) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
                ],
              _Stage.account => _accountForm(),
              _Stage.amount => _amountForm(),
              _Stage.done => _doneView(),
            },
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Colors.red.shade700)),
              ),
          ]),
        ),
      ),
    );
  }

  List<Widget> _accountForm() => [
        const Text('Where should we send your money?', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('A Mobile Money wallet in your name.', style: TextStyle(color: Colors.grey.shade600)),
        const SizedBox(height: 16),
        Wrap(spacing: 8, children: [
          for (final e in momoNetworks.entries)
            ChoiceChip(
              label: Text(e.value),
              selected: _network == e.key,
              onSelected: (_) => setState(() => _network = e.key),
            ),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: _number,
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
          decoration: const InputDecoration(labelText: 'MoMo number', hintText: '024 123 4567', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name on the wallet', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _saveAccount, child: Text(_busy ? 'Saving…' : 'Save')),
        if (_data?['account'] != null)
          TextButton(onPressed: () => setState(() => _stage = _Stage.amount), child: const Text('Cancel')),
      ];

  List<Widget> _amountForm() {
    final a = Map<String, dynamic>.from(_data!['account'] as Map);
    final number = a['number'] as String;
    final canSend = _available >= _minimum;
    final chosen = _chosen().$1;
    return [
      const Text('Cash out', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('Earnings from Wallet and MoMo trips. Cash you collected is already yours.',
          style: TextStyle(color: Colors.grey.shade600)),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: surfaceMuted(context), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Expanded(child: Text('Available', style: TextStyle(fontWeight: FontWeight.w600))),
          Text(cedis(_available), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        ]),
      ),
      if (!canSend) ...[
        const SizedBox(height: 12),
        Text('You can cash out once you have ${cedis(_minimum)} or more.', style: TextStyle(color: Colors.grey.shade700)),
      ] else ...[
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [ButtonSegment(value: true, label: Text('All of it')), ButtonSegment(value: false, label: Text('Some of it'))],
          selected: {_all},
          onSelectionChanged: (v) => setState(() => _all = v.first),
        ),
        if (!_all) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            decoration: const InputDecoration(prefixText: 'GH₵ ', labelText: 'Amount', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ],
      const SizedBox(height: 16),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const IconTile(Icons.phone_iphone, size: 44),
        title: Text('${momoNetworks[a['network']]} · ${number.replaceFirst('+233', '0')}'),
        subtitle: Text((a['name'] as String?) ?? ''),
        trailing: TextButton(onPressed: () => setState(() => _stage = _Stage.account), child: const Text('Change')),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: _busy || !canSend ? null : _send,
        child: _busy
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : Text(chosen == null ? 'Send to MoMo' : 'Send ${cedis(chosen)} to MoMo'),
      ),
    ];
  }

  List<Widget> _doneView() {
    final latest = Map<String, dynamic>.from(((_data?['payouts'] as List?) ?? const []).first as Map);
    final paid = latest['status'] == 'PAID';
    return [
      Icon(paid ? Icons.check_circle : Icons.schedule, size: 56, color: paid ? Brand.success : Brand.accent),
      const SizedBox(height: 12),
      Text(paid ? '${cedis(latest['amount'] as num)} sent' : '${cedis(latest['amount'] as num)} is on its way',
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text(
        paid
            ? 'It should be in your MoMo wallet within a few minutes.'
            : 'MoMo transfers can take a few minutes. We will notify you when it arrives. If it fails, the money comes back to your balance.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.grey.shade600),
      ),
      const SizedBox(height: 20),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Done')),
    ];
  }
}
