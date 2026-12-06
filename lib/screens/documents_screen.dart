import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

/// One of the driver's documents, as `GET /drivers/me/documents` lists it.
class DriverDocument {
  DriverDocument.fromJson(Map<String, dynamic> j)
      : type = j['type'] as String,
        label = j['label'] as String,
        needsExpiry = j['needsExpiry'] == true,
        status = j['status'] as String,
        expiresAt = j['expiresAt'] == null ? null : DateTime.parse(j['expiresAt'] as String).toLocal(),
        expiresSoon = j['expiresSoon'] == true,
        rejectReason = j['rejectReason'] as String?,
        mime = j['mime'] as String?;

  final String type, label, status;
  final bool needsExpiry, expiresSoon;
  final DateTime? expiresAt;
  final String? rejectReason, mime;

  bool get needsAction => status == 'MISSING' || status == 'REJECTED' || status == 'EXPIRED';

  /// What to tell the driver about where to find the right document.
  String get hint => switch (type) {
        'PROFILE_PHOTO' => 'A clear photo of your face, no hat or sunglasses. Passengers see it.',
        'DRIVERS_LICENSE' => 'The front of your DVLA licence, all four corners showing.',
        'GHANA_CARD' => 'The front of your Ghana Card, with your photo and PIN readable.',
        'VEHICLE_REGISTRATION' => 'The DVLA registration document for the vehicle you drive.',
        'ROADWORTHY' => 'Your current roadworthy certificate (sticker or paper).',
        'INSURANCE' => 'The insurance certificate or sticker for this vehicle.',
        _ => '',
      };
}

/// Lets the driver upload and replace the documents Apex needs, and see how review is going.
class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key});

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends State<DocumentsScreen> with WidgetsBindingObserver {
  List<DriverDocument>? _docs;
  Timer? _poll;
  bool _verified = false;
  String? _busy; // the type being uploaded

  DriverState get _state => context.read<DriverState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    // While anything is being checked, look again now and then so a review shows up without a pull.
    _poll = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_busy == null && (_docs?.any((d) => d.status == 'PENDING') ?? false)) _load();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = Map<String, dynamic>.from(await _state.api.get('/drivers/me/documents'));
      if (!mounted) return;
      final wasVerified = _verified;
      setState(() {
        _verified = res['verified'] == true;
        _docs = [for (final d in res['items'] as List) DriverDocument.fromJson(Map<String, dynamic>.from(d))];
      });
      // Just approved: update the home screen so the driver can go online.
      if (_verified && !wasVerified) unawaited(_state.refreshProfile().catchError((_) {}));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _open(DriverDocument d) async {
    final result = await showModalBottomSheet<_Upload>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _UploadSheet(doc: d),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = d.type);
    try {
      await _state.api.upload('/drivers/me/documents/${d.type}', result.bytes, result.name, fields: {
        if (result.expiresAt != null) 'expiresAt': DateFormat('yyyy-MM-dd').format(result.expiresAt!),
      });
      if (!mounted) return;
      showInfo(context, '${d.label} sent for review');
      await _load();
      await _state.refreshProfile();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final docs = _docs;
    final todo = docs?.where((d) => d.needsAction).length ?? 0;
    final inReview = docs?.where((d) => d.status == 'PENDING').length ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Documents')),
      body: docs == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
                _Summary(verified: _verified, todo: todo, inReview: inReview),
                const SizedBox(height: 16),
                for (final d in docs) ...[
                  _DocTile(doc: d, busy: _busy == d.type, onTap: _busy == null ? () => _open(d) : null),
                  const SizedBox(height: 10),
                ],
                const SizedBox(height: 8),
                Text('Photos must be sharp and show the whole document. We check each one, usually within a working day.',
                    style: TextStyle(color: Colors.grey.shade600)),
              ]),
            ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.verified, required this.todo, required this.inReview});
  final bool verified;
  final int todo, inReview;

  @override
  Widget build(BuildContext context) {
    final (icon, color, title, body) = verified && todo == 0
        ? (Icons.verified, Brand.success, "You're verified", inReview > 0 ? 'We are checking the document you replaced. You can keep driving.' : 'All your documents are approved.')
        : todo > 0
            ? (Icons.upload_file, Brand.accent, '$todo to upload', 'Upload the documents marked below. You can drive once they are all approved.')
            : (Icons.hourglass_top, Colors.orange, 'Being checked', 'We are checking your documents. We will notify you when you can drive.');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        Icon(icon, color: color, size: 32),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(body),
          ]),
        ),
      ]),
    );
  }
}

class _DocTile extends StatelessWidget {
  const _DocTile({required this.doc, required this.busy, required this.onTap});
  final DriverDocument doc;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (doc.status) {
      'APPROVED' => (doc.expiresSoon ? 'Expires soon' : 'Approved', doc.expiresSoon ? Colors.orange : Brand.success),
      'PENDING' => ('Being checked', Colors.orange),
      'REJECTED' => ('Upload again', Theme.of(context).colorScheme.error),
      'EXPIRED' => ('Expired', Theme.of(context).colorScheme.error),
      _ => ('Upload', Brand.accent),
    };
    final sub = <String>[
      if (doc.status == 'REJECTED' && doc.rejectReason != null) doc.rejectReason!,
      if (doc.expiresAt != null) '${doc.status == 'EXPIRED' ? 'Expired' : 'Expires'} ${DateFormat('d MMM yyyy').format(doc.expiresAt!)}',
    ];
    return Material(
      color: surfaceMuted(context),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(children: [
            Icon(_icon(doc.type), size: 28),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(doc.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                for (final line in sub)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(line,
                        style: TextStyle(
                            color: doc.status == 'REJECTED' && line == doc.rejectReason ? Theme.of(context).colorScheme.error : Colors.grey.shade700)),
                  ),
              ]),
            ),
            const SizedBox(width: 8),
            busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                    child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
          ]),
        ),
      ),
    );
  }

  static IconData _icon(String type) => switch (type) {
        'PROFILE_PHOTO' => Icons.face_outlined,
        'DRIVERS_LICENSE' => Icons.badge_outlined,
        'GHANA_CARD' => Icons.credit_card,
        'VEHICLE_REGISTRATION' => Icons.description_outlined,
        'ROADWORTHY' => Icons.build_circle_outlined,
        'INSURANCE' => Icons.shield_outlined,
        _ => Icons.insert_drive_file_outlined,
      };
}

class _Upload {
  const _Upload(this.bytes, this.name, this.expiresAt);
  final List<int> bytes;
  final String name;
  final DateTime? expiresAt;
}

/// Shows what is on file, then takes a new photo and (where needed) the expiry date.
class _UploadSheet extends StatefulWidget {
  const _UploadSheet({required this.doc});
  final DriverDocument doc;

  @override
  State<_UploadSheet> createState() => _UploadSheetState();
}

class _UploadSheetState extends State<_UploadSheet> {
  static const _maxBytes = 5 * 1024 * 1024;
  DateTime? _expiry;
  XFile? _file;
  List<int>? _bytes;
  List<int>? _current; // what is on file now, if it is an image
  bool _loadingCurrent = false;

  DriverDocument get d => widget.doc;

  @override
  void initState() {
    super.initState();
    _expiry = d.status == 'EXPIRED' ? null : d.expiresAt;
    if (d.status != 'MISSING' && d.mime != null && d.mime!.startsWith('image/')) _loadCurrent();
  }

  Future<void> _loadCurrent() async {
    setState(() => _loadingCurrent = true);
    try {
      final b = await context.read<DriverState>().api.bytes('/drivers/me/documents/${d.type}/file');
      if (mounted) setState(() => _current = b);
    } catch (_) {
      // The preview is a nicety; uploading still works without it.
    } finally {
      if (mounted) setState(() => _loadingCurrent = false);
    }
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final f = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2000,
        maxHeight: 2000,
        imageQuality: 85,
        preferredCameraDevice: d.type == 'PROFILE_PHOTO' ? CameraDevice.front : CameraDevice.rear,
      );
      if (f == null) return;
      final bytes = await f.readAsBytes();
      if (!mounted) return;
      if (bytes.length > _maxBytes) {
        showError(context, 'That photo is over 5 MB. Try again with the camera.');
        return;
      }
      setState(() {
        _file = f;
        _bytes = bytes;
      });
    } catch (e) {
      if (mounted) showError(context, 'Could not open the ${source == ImageSource.camera ? 'camera' : 'gallery'}. Check the app has permission.');
    }
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry ?? now.add(const Duration(days: 365)),
      firstDate: now.add(const Duration(days: 1)),
      lastDate: DateTime(now.year + 15),
      helpText: 'Expiry date: ${d.label}',
    );
    if (picked != null) setState(() => _expiry = picked);
  }

  bool get _ready => _bytes != null && (!d.needsExpiry || _expiry != null);

  @override
  Widget build(BuildContext context) {
    final preview = _bytes ?? _current;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SheetHandle(),
          Text(d.label, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(d.hint, style: TextStyle(color: Colors.grey.shade700, fontSize: 15)),
          if (d.status == 'REJECTED' && d.rejectReason != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.errorContainer, borderRadius: BorderRadius.circular(12)),
              child: Text('Not accepted: ${d.rejectReason}', style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
            ),
          ],
          const SizedBox(height: 14),
          Container(
            height: 190,
            decoration: BoxDecoration(color: surfaceMuted(context), borderRadius: BorderRadius.circular(14)),
            clipBehavior: Clip.antiAlias,
            child: preview != null
                ? Image.memory(Uint8List.fromList(preview), fit: BoxFit.contain)
                : Center(
                    child: _loadingCurrent
                        ? const CircularProgressIndicator()
                        : Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(d.mime == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.photo_camera_outlined,
                                size: 40, color: Colors.grey.shade600),
                            const SizedBox(height: 6),
                            Text(d.mime == 'application/pdf' ? 'PDF on file' : 'No photo yet', style: TextStyle(color: Colors.grey.shade600)),
                          ]),
                  ),
          ),
          if (_file != null)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('New photo ready to send', textAlign: TextAlign.center, style: TextStyle(color: Brand.success, fontWeight: FontWeight.w600)),
            ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Take photo'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Gallery'),
              ),
            ),
          ]),
          if (d.needsExpiry) ...[
            const SizedBox(height: 12),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              tileColor: surfaceMuted(context),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              leading: const Icon(Icons.event_outlined),
              title: Text(_expiry == null ? 'Add the expiry date' : 'Expires ${DateFormat('d MMM yyyy').format(_expiry!)}'),
              subtitle: const Text('As printed on the document'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickExpiry,
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _ready
                ? () => Navigator.pop(context, _Upload(_bytes!, _file!.name.isEmpty ? '${d.type.toLowerCase()}.jpg' : _file!.name, _expiry))
                : null,
            child: Text(_bytes == null ? 'Take a photo first' : d.needsExpiry && _expiry == null ? 'Add the expiry date' : 'Send for review'),
          ),
        ]),
      ),
    );
  }
}
