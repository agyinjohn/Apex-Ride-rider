import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/driver_state.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';

/// Chat with the passenger (or sender) during a trip. Quick replies keep it to one tap while driving.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.trip});
  final DriverTrip trip;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _messages = <ChatMessage>[];
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final _subs = <StreamSubscription>[];
  late final DriverState _s = context.read<DriverState>();
  bool _loading = true;
  bool _sending = false;

  String get _tripId => widget.trip.id;

  List<String> get _quickReplies => widget.trip.isDelivery
      ? ["I'm at the pickup", 'On my way to deliver', "I'm outside", 'Please call me']
      : ["I'm here", 'On my way', 'Running 2 minutes late', 'Where are you?'];

  @override
  void initState() {
    super.initState();
    _s.chatOpenFor = _tripId;
    _s.chatUnread = 0;
    _subs.add(_s.chatMessages.listen((m) {
      if (m['tripId'] != _tripId) return;
      final msg = ChatMessage.fromJson(m);
      if (_messages.any((x) => x.id == msg.id)) return;
      setState(() => _messages.add(msg));
      _toBottom();
      if (!msg.mine) _markRead();
    }));
    _subs.add(_s.chatReads.listen((r) {
      if (r['tripId'] != _tripId) return;
      final ids = Set<String>.from(r['ids'] as List);
      setState(() {
        for (final m in _messages) {
          if (ids.contains(m.id)) m.readAt ??= DateTime.now();
        }
      });
    }));
    _load();
  }

  @override
  void dispose() {
    if (_s.chatOpenFor == _tripId) _s.chatOpenFor = null;
    _s.chatUnread = 0;
    for (final x in _subs) {
      x.cancel();
    }
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await _s.api.get('/trips/$_tripId/messages') as List;
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(res.map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m))));
        _loading = false;
      });
      _toBottom();
      _markRead();
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showError(context, e);
      }
    }
  }

  void _markRead() => _s.api.post('/trips/$_tripId/messages/read').catchError((_) => null);

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      });

  Future<void> _send([String? text]) async {
    final body = (text ?? _ctrl.text).trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final res = await _s.api.post('/trips/$_tripId/messages', {'body': body});
      final msg = ChatMessage.fromJson(Map<String, dynamic>.from(res));
      if (!mounted) return;
      setState(() {
        if (!_messages.any((x) => x.id == msg.id)) _messages.add(msg);
        if (text == null) _ctrl.clear();
      });
      _toBottom();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final who = widget.trip.isDelivery ? 'Sender' : 'Passenger';
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.trip.passengerName, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('$who · trip ${widget.trip.code}', style: TextStyle(fontSize: 13, color: muted)),
        ]),
      ),
      body: Column(children: [
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _messages.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text('No messages yet. Use a quick reply below if you are driving.',
                            textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: muted)),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      itemCount: _messages.length,
                      itemBuilder: (_, i) => _Bubble(_messages[i]),
                    ),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final q in _quickReplies)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ActionChip(label: Text(q), onPressed: _sending ? null : () => _send(q)),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  maxLength: 500,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(hintText: 'Message', counterText: '', border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _sending ? null : _send,
                style: IconButton.styleFrom(backgroundColor: Brand.accent, minimumSize: const Size(52, 52)),
                icon: const Icon(Icons.send_rounded, color: Colors.white),
                tooltip: 'Send',
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.m);
  final ChatMessage m;

  @override
  Widget build(BuildContext context) {
    final mine = m.mine;
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.75),
        decoration: BoxDecoration(
          color: mine ? Brand.accent : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(mine ? 18 : 4),
            bottomRight: Radius.circular(mine ? 4 : 18),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
          Text(m.body, style: TextStyle(fontSize: 16, color: mine ? Colors.white : null)),
          const SizedBox(height: 2),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text(DateFormat('HH:mm').format(m.createdAt),
                style: TextStyle(fontSize: 11, color: mine ? Colors.white70 : scheme.onSurfaceVariant)),
            if (mine) ...[
              const SizedBox(width: 4),
              Icon(m.readAt != null ? Icons.done_all : Icons.done, size: 14, color: Colors.white70),
              if (m.readAt != null) const Text(' Read', style: TextStyle(fontSize: 11, color: Colors.white70)),
            ],
          ]),
        ]),
      ),
    );
  }
}
