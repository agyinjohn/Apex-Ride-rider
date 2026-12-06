import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'documents_screen.dart';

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

  String _normPlate(String p) => p.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Checks the form before anything is sent; returns a message or null.
  String? _validate() {
    if (_name.text.trim().length < 2) return 'Enter your full name';
    final anyVehicle = [_make, _model, _color, _plate].any((c) => c.text.trim().isNotEmpty);
    if (anyVehicle) {
      if (_make.text.trim().length < 2) return 'Enter the vehicle make, e.g. Toyota';
      if (_model.text.trim().isEmpty) return 'Enter the vehicle model';
      if (_color.text.trim().length < 2) return 'Enter the vehicle colour';
      if (!RegExp(r'^[A-Z0-9][A-Z0-9 -]{3,14}$').hasMatch(_normPlate(_plate.text))) return 'Enter a valid number plate, e.g. GR 1234-24';
    }
    final lic = _license.text.trim();
    if (lic.isNotEmpty && (lic.length < 4 || lic.length > 30)) return 'Enter a valid licence number';
    return null;
  }

  Future<void> _save() async {
    final s = context.read<DriverState>();
    final problem = _validate();
    if (problem != null) {
      showInfo(context, problem);
      return;
    }
    final v = s.profile?['vehicle'] as Map?;
    final vehicleChanged = _plate.text.trim().isNotEmpty &&
        (v == null ||
            v['make'] != _make.text.trim() ||
            v['model'] != _model.text.trim() ||
            v['color'] != _color.text.trim() ||
            v['plate'] != _normPlate(_plate.text) ||
            v['category'] != _category);
    final licenceChanged = _license.text.trim().isNotEmpty &&
        _license.text.trim().toUpperCase() != ((s.profile?['licenseNo'] as String?) ?? '');
    if ((vehicleChanged || licenceChanged) && s.verified) {
      final ok = await confirm(context, 'Re-verification needed',
          'Changing your ${vehicleChanged ? 'vehicle' : 'licence'} takes you offline until Apex checks it again. Continue?',
          yes: 'Save changes', no: 'Cancel');
      if (!ok) return;
    }
    setState(() => _saving = true);
    try {
      if (_name.text.trim() != (s.me?['name'] ?? '')) {
        s.me = Map<String, dynamic>.from(await s.api.patch('/me', {'name': _name.text.trim()}));
      }
      if (licenceChanged) await s.api.put('/drivers/me/license', {'licenseNo': _license.text.trim()});
      final changed = vehicleChanged;
      if (changed) {
        await s.api.put('/drivers/me/vehicle', {
          'make': _make.text.trim(),
          'model': _model.text.trim(),
          'color': _color.text.trim(),
          'plate': _normPlate(_plate.text),
          'category': _category,
        });
      }
      await s.refreshProfile();
      if (mounted) {
        showInfo(context, changed || licenceChanged ? 'Saved. Apex will review your details before you can go online.' : 'Saved');
      }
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
      // Pull down to check whether Apex has verified you yet.
      body: RefreshIndicator(
        onRefresh: () => s.refreshProfile().catchError((Object e) {
          if (context.mounted) showError(context, e);
        }),
        child: ListView(padding: const EdgeInsets.all(20), children: [
        Row(children: [
          Icon(s.verified ? Icons.verified : Icons.hourglass_top, color: s.verified ? Brand.success : Colors.orange),
          const SizedBox(width: 8),
          Text(s.verified ? 'Verified driver' : 'Awaiting verification', style: const TextStyle(fontWeight: FontWeight.w700)),
          const Spacer(),
          Text((s.me?['phone'] as String?) ?? ''),
        ]),
        if (s.blockers.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: surfaceMuted(context), borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('To start driving', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              for (final b in s.blockers)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    const Icon(Icons.radio_button_unchecked, size: 16),
                    const SizedBox(width: 6),
                    Expanded(child: Text(blockerMessage(b))),
                  ]),
                ),
            ]),
          ),
        ],
        const SizedBox(height: 12),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          tileColor: surfaceMuted(context),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          leading: const Icon(Icons.folder_shared_outlined),
          title: const Text('Documents', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Licence, Ghana Card, vehicle papers, photo'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const DocumentsScreen()));
            if (context.mounted) s.refreshProfile().catchError((_) {});
          },
        ),
        const SizedBox(height: 16),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Full name')),
        const SizedBox(height: 12),
        TextField(
          controller: _license,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: "Driver's licence number"),
        ),
        const SizedBox(height: 24),
        const Text('Vehicle', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _category,
          decoration: const InputDecoration(labelText: 'Service'),
          items: [for (final e in _categories.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: s.trip?.isActive == true ? null : (v) => setState(() => _category = v ?? _category),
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
        if (s.trip?.isActive == true)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('You can change your vehicle after this trip.', style: TextStyle(color: Colors.grey.shade600)),
          ),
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
      ),
    );
  }
}
