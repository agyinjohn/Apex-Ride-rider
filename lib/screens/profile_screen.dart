import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

const _categories = {
  'ECONOMY': 'Apex (everyday car)',
  'COMFORT': 'Comfort (newer car)',
  'MOTO_DELIVERY': 'Motorbike delivery',
  'CAR_DELIVERY': 'Car delivery',
};

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _name = TextEditingController();
  final _license = TextEditingController();
  final _make = TextEditingController();
  final _model = TextEditingController();
  final _color = TextEditingController();
  final _plate = TextEditingController();
  String _category = 'ECONOMY';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = context.read<DriverState>();
    _name.text = (s.me?['name'] as String?) ?? '';
    _license.text = (s.profile?['licenseNo'] as String?) ?? '';
    final v = s.profile?['vehicle'] as Map?;
    if (v != null) {
      _make.text = v['make'] ?? '';
      _model.text = v['model'] ?? '';
      _color.text = v['color'] ?? '';
      _plate.text = v['plate'] ?? '';
      _category = v['category'] ?? 'ECONOMY';
    }
  }

  Future<void> _save() async {
    final s = context.read<DriverState>();
    setState(() => _saving = true);
    try {
      if (_name.text.trim().length >= 2) s.me = await s.api.patch('/me', {'name': _name.text.trim()});
      if (_license.text.trim().isNotEmpty) await s.api.put('/drivers/me/license', {'licenseNo': _license.text.trim()}).catchError((_) => null);
      final v = s.profile?['vehicle'] as Map?;
      final changed = v == null ||
          v['make'] != _make.text.trim() ||
          v['model'] != _model.text.trim() ||
          v['color'] != _color.text.trim() ||
          v['plate'] != _plate.text.trim().toUpperCase() ||
          v['category'] != _category;
      if (changed && _plate.text.trim().isNotEmpty) {
        await s.api.put('/drivers/me/vehicle', {
          'make': _make.text.trim(),
          'model': _model.text.trim(),
          'color': _color.text.trim(),
          'plate': _plate.text.trim(),
          'category': _category,
        });
      }
      await s.refreshProfile();
      if (mounted) showInfo(context, changed ? 'Saved. Apex will review your vehicle before you can go online.' : 'Saved');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<DriverState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Profile and vehicle')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Row(children: [
          Icon(s.verified ? Icons.verified : Icons.hourglass_top, color: s.verified ? Brand.success : Colors.orange),
          const SizedBox(width: 8),
          Text(s.verified ? 'Verified driver' : 'Awaiting verification', style: const TextStyle(fontWeight: FontWeight.w700)),
          const Spacer(),
          Text((s.me?['phone'] as String?) ?? ''),
        ]),
        const SizedBox(height: 16),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Full name')),
        const SizedBox(height: 12),
        TextField(controller: _license, decoration: const InputDecoration(labelText: "Driver's licence number")),
        const SizedBox(height: 24),
        const Text('Vehicle', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _category,
          decoration: const InputDecoration(labelText: 'Service'),
          items: [for (final e in _categories.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => _category = v ?? _category),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _make, decoration: const InputDecoration(labelText: 'Make (e.g. Toyota)'))),
          const SizedBox(width: 12),
          Expanded(child: TextField(controller: _model, decoration: const InputDecoration(labelText: 'Model'))),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _color, decoration: const InputDecoration(labelText: 'Colour'))),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _plate,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Plate (GR 1234-24)'),
            ),
          ),
        ]),
        const SizedBox(height: 24),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
        const SizedBox(height: 12),
        TextButton.icon(
          icon: const Icon(Icons.logout),
          label: const Text('Log out'),
          onPressed: () async {
            if (await confirm(context, 'Log out?', 'You will go offline.')) {
              await s.logout();
              if (context.mounted) Navigator.popUntil(context, (r) => r.isFirst);
            }
          },
        ),
      ]),
    );
  }
}
