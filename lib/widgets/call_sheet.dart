import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme.dart';
import 'common.dart';

/// Explains a call through the Apex number, then dials it. Without calling set up on the server,
/// offers chat instead. [number] and [code] come from `POST /trips/:id/call`.
Future<void> showCallSheet(
  BuildContext context, {
  required String name,
  required String? number,
  required String? code,
  required VoidCallback onChat,
}) =>
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SheetHandle(),
            if (number == null) ...[
              Text('Calling is not available', style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text('Send $name a message instead. They get it straight away.', style: TextStyle(fontSize: 16, color: Colors.grey.shade700)),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(c);
                  onChat();
                },
                icon: const Icon(Icons.chat_bubble_outline),
                label: const Text('Send a message'),
              ),
            ] else ...[
              Text('Call $name', style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text("Your call goes through Apex, so neither of you sees the other's number.",
                  style: TextStyle(fontSize: 16, color: Colors.grey.shade700)),
              if (code != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Brand.accent.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    Expanded(
                      child: Text('Calling from another phone? Enter this code when asked.',
                          style: TextStyle(fontSize: 14, color: Colors.grey.shade800)),
                    ),
                    const SizedBox(width: 12),
                    Text(code, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 3)),
                  ]),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () async {
                  Navigator.pop(c);
                  if (!await launchUrl(Uri.parse('tel:$number')) && context.mounted) {
                    showInfo(context, 'Could not start the call. Dial $number');
                  }
                },
                icon: const Icon(Icons.call),
                label: const Text('Call now'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(c);
                  onChat();
                },
                child: const Text('Send a message instead'),
              ),
            ],
          ]),
        ),
      ),
    );
