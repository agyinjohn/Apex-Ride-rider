import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

/// Lets the driver pay the Apex fees they owe from cash trips, by MoMo or card (Paystack).
/// Returns true once the payment is confirmed.
Future<bool?> showPayFeesSheet(BuildContext context) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      builder: (_) => const PayFeesSheet(),
    );

enum _Stage { choose, waiting, simulate }

class PayFeesSheet extends StatefulWidget {
  const PayFeesSheet({super.key});

  @override
  State<PayFeesSheet> createState() => _PayFeesSheetState();
}

class _PayFeesSheetState extends State<PayFeesSheet> {
  final _amount = TextEditingController();
  bool _payAll = true;
  bool _busy = false;
  _Stage _stage = _Stage.choose;
  String? _reference;
  String? _checkoutUrl;
  String? _status;
  Timer? _poll;
  String? _error; // shown in the sheet: a snackbar would be hidden behind it

  @override
  void dispose() {
    _poll?.cancel();
    _amount.dispose();
    super.dispose();
  }

  /// Pesewas to pay, or null with a message if the typed amount is not valid.
  (int?, String?) _chosen(int owed) {
    if (_payAll) return (owed, null);
    final cedisValue = double.tryParse(_amount.text.trim().replaceAll(',', ''));
    if (cedisValue == null) return (null, 'Enter an amount');
    final p = (cedisValue * 100).round();
    if (p < 100) return (null, 'The smallest payment is GH₵1');
    if (p > owed) return (null, 'You owe ${cedis(owed)}');
    return (p, null);
  }

  Future<void> _start(DriverState s) async {
    final (amount, problem) = _chosen(s.feesOwed);
    if (amount == null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await s.startFeePayment(amount);
      _reference = r.reference;
      _checkoutUrl = r.checkoutUrl;
      if (r.checkoutUrl == null) {
        setState(() => _stage = _Stage.simulate);
      } else {
        setState(() => _stage = _Stage.waiting);
        await _openCheckout();
        _poll = Timer.periodic(const Duration(seconds: 4), (_) => _check(s, quiet: true));
      }
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openCheckout() async {
    final url = _checkoutUrl;
    if (url == null) return;
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView) && mounted) {
      setState(() => _error = 'Could not open the payment page');
    }
  }

  Future<void> _check(DriverState s, {bool quiet = false}) async {
    final ref = _reference;
    if (ref == null) return;
    if (!quiet) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    try {
      final status = await s.paymentStatus(ref);
      if (!mounted) return;
      setState(() => _status = status);
      if (status == 'SUCCESS') _done();
      if (status == 'FAILED') _poll?.cancel();
      if (!quiet && status == 'PENDING') setState(() => _error = 'We have not received the payment yet. MoMo can take a minute.');
    } catch (e) {
      if (!quiet && mounted) setState(() => _error = _message(e));
    } finally {
      if (!quiet && mounted) setState(() => _busy = false);
    }
  }

  Future<void> _simulate(DriverState s) async {
    setState(() => _busy = true);
    try {
      await s.simulatePayment(_reference!);
      _done();
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _message(Object e) => e is ApiException ? e.message : 'Something went wrong. Please try again.';

  void _done() {
    _poll?.cancel();
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<DriverState>();
    final owed = s.feesOwed;
    final limit = ((s.profile?['maxDebt'] as num?) ?? 0).round();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SheetHandle(),
          const SizedBox(height: 12),
          ...switch (_stage) {
            _Stage.choose => _choose(s, owed, limit),
            _Stage.waiting => _waiting(s),
            _Stage.simulate => _simulateView(s),
          },
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Colors.red.shade700)),
            ),
        ]),
      ),
    );
  }

  List<Widget> _choose(DriverState s, int owed, int limit) {
    if (owed <= 0) {
      return [
        const Text('Nothing to pay', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text('You do not owe any Apex fees.', style: TextStyle(color: Colors.grey.shade600)),
        const SizedBox(height: 16),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ];
    }
    final afterAll = owed > limit ? 'Paying it all puts you back online.' : 'Paying keeps you clear of the ${cedis(limit)} limit.';
    return [
      const Text('Pay Apex fees', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('Apex\'s share of your cash trips. $afterAll', style: TextStyle(color: Colors.grey.shade600)),
      const SizedBox(height: 16),
      _option(
        selected: _payAll,
        title: 'Pay everything',
        trailing: Text(cedis(owed), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        onTap: () => setState(() => _payAll = true),
      ),
      const SizedBox(height: 8),
      _option(
        selected: !_payAll,
        title: 'Pay part of it',
        onTap: () => setState(() => _payAll = false),
      ),
      if (!_payAll) ...[
        const SizedBox(height: 8),
        TextField(
          controller: _amount,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: const InputDecoration(prefixText: 'GH₵ ', labelText: 'Amount', border: OutlineInputBorder()),
          onChanged: (_) => setState(() {}),
        ),
        if (owed - (_chosen(owed).$1 ?? 0) > limit)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Pay at least ${cedis(owed - limit)} to go online again.',
                style: TextStyle(color: Colors.red.shade700)),
          ),
      ],
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: _busy ? null : () => _start(s),
        icon: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.phone_iphone),
        label: Text('Pay ${_chosen(owed).$1 == null ? '' : cedis(_chosen(owed).$1)} with MoMo or card'),
      ),
      const SizedBox(height: 6),
      Text('MTN MoMo, Telecel Cash, AirtelTigo Money or card, through Paystack.',
          textAlign: TextAlign.center, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
    ];
  }

  Widget _option({required bool selected, required String title, Widget? trailing, required VoidCallback onTap}) {
    return Material(
      color: selected ? Brand.accent.withValues(alpha: 0.08) : surfaceMuted(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: selected ? Brand.accent : Colors.transparent, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(children: [
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: selected ? Brand.accent : null),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
            if (trailing != null) trailing,
          ]),
        ),
      ),
    );
  }

  List<Widget> _waiting(DriverState s) {
    final failed = _status == 'FAILED';
    return [
      Text(failed ? 'Payment failed' : 'Finish paying on the Paystack page',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text(
        failed
            ? 'Nothing was taken from your account. You can try again.'
            : 'For MoMo, approve the prompt on your phone. We will update your balance as soon as Paystack confirms it.',
        style: TextStyle(color: Colors.grey.shade600),
      ),
      const SizedBox(height: 20),
      if (!failed) ...[
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 20),
        FilledButton(onPressed: _busy ? null : () => _check(s), child: const Text('I have paid')),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _openCheckout, child: const Text('Open payment page again')),
      ] else
        FilledButton(
          onPressed: () => setState(() {
            _stage = _Stage.choose;
            _status = null;
            _reference = null;
          }),
          child: const Text('Try again'),
        ),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
    ];
  }

  List<Widget> _simulateView(DriverState s) => [
        const Text('Payments are not set up', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text('This server has no Paystack account yet. In development you can mark the payment as paid.',
            style: TextStyle(color: Colors.grey.shade600)),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : () => _simulate(s), child: const Text('Simulate payment')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ];
}
