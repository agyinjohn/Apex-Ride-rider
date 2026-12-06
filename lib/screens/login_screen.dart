import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

/// Phone number, then 6-digit code. New numbers are registered automatically.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _devCode;

  Future<void> _send() async {
    if (_busy) return;
    if (_phone.text.replaceAll(RegExp(r'\D'), '').length < 9) {
      showInfo(context, 'Enter your phone number, e.g. 24 123 4567');
      return;
    }
    setState(() => _busy = true);
    try {
      _devCode = await context.read<DriverState>().requestOtp(_phone.text);
      _code.clear();
      setState(() => _codeSent = true);
      if (mounted) showInfo(context, 'Code sent');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_busy || _code.text.length != 6) return;
    setState(() => _busy = true);
    try {
      await context.read<DriverState>().verifyOtp(_phone.text, _code.text);
    } catch (e) {
      _code.clear();
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 40),
              Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: Brand.accent, borderRadius: BorderRadius.circular(12)),
                  child: const Icon(Icons.local_taxi, color: Colors.white),
                ),
                const SizedBox(width: 12),
                const Text('Apex Driver', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
              ]),
              const SizedBox(height: 32),
              Text(_codeSent ? 'Enter the 6-digit code' : 'Sign in to drive',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(_codeSent ? 'We sent it by SMS to ${_phone.text}' : 'Use the phone number you registered with.',
                  style: TextStyle(color: Colors.grey.shade600)),
              if (context.watch<DriverState>().signedOutReason case final reason?) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: surfaceMuted(context), borderRadius: BorderRadius.circular(12)),
                  child: Row(children: [
                    const Icon(Icons.info_outline),
                    const SizedBox(width: 10),
                    Expanded(child: Text(reason)),
                  ]),
                ),
              ],
              const SizedBox(height: 24),
              if (!_codeSent)
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  autofocus: true,
                  decoration: const InputDecoration(prefixText: '+233  ', hintText: '24 123 4567'),
                )
              else ...[
                TextField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  autofocus: true,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(fontSize: 24, letterSpacing: 8),
                  decoration: const InputDecoration(counterText: '', hintText: '000000'),
                  onChanged: (v) {
                    if (v.length == 6) _verify();
                  },
                ),
                if (_devCode != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('Development code: $_devCode', style: TextStyle(color: Colors.grey.shade600)),
                  ),
                Row(children: [
                  TextButton(onPressed: _busy ? null : () => setState(() => _codeSent = false), child: const Text('Change number')),
                  const Spacer(),
                  TextButton(onPressed: _busy ? null : _send, child: const Text('Send a new code')),
                ]),
              ],
              const Spacer(),
              FilledButton(
                onPressed: _busy ? null : (_codeSent ? _verify : _send),
                child: _busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(_codeSent ? 'Verify' : 'Continue'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
