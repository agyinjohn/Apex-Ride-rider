import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';

/// Firebase settings, passed at build time so no project config is committed:
///   --dart-define=FIREBASE_PROJECT_ID=... --dart-define=FIREBASE_SENDER_ID=...
///   --dart-define=FIREBASE_ANDROID_API_KEY=... --dart-define=FIREBASE_ANDROID_APP_ID=...
///   --dart-define=FIREBASE_IOS_API_KEY=...     --dart-define=FIREBASE_IOS_APP_ID=...
/// Without them the app runs without push notifications and relies on the live connection.
class PushConfig {
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const _androidApiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
  static const _androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const _iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');
  static const _iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');

  static FirebaseOptions? get options {
    if (kIsWeb || _projectId.isEmpty || _senderId.isEmpty) return null;
    final (apiKey, appId) = switch (defaultTargetPlatform) {
      TargetPlatform.android => (_androidApiKey, _androidAppId),
      TargetPlatform.iOS => (_iosApiKey, _iosAppId),
      _ => ('', ''),
    };
    if (apiKey.isEmpty || appId.isEmpty) return null;
    return FirebaseOptions(apiKey: apiKey, appId: appId, messagingSenderId: _senderId, projectId: _projectId);
  }
}

/// Push notifications through Firebase Cloud Messaging. Every method is safe to call when
/// push is not configured: it does nothing.
class Push {
  Push._();
  static final instance = Push._();

  bool _enabled = false;
  String? _token;
  StreamSubscription<String>? _refresh;
  final _opened = StreamController<Map<String, dynamic>>.broadcast();

  bool get enabled => _enabled;

  /// The `data` of each notification the user taps (e.g. `{type: offer, tripId: ...}`).
  Stream<Map<String, dynamic>> get opened => _opened.stream;

  /// Call once before runApp.
  Future<void> init() async {
    final options = PushConfig.options;
    if (options == null) return;
    try {
      await Firebase.initializeApp(options: options);
      _enabled = true;
      FirebaseMessaging.onMessageOpenedApp.listen((m) => _opened.add(m.data));
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) scheduleMicrotask(() => _opened.add(initial.data));
    } catch (e) {
      debugPrint('Push disabled: $e');
    }
  }

  /// After sign-in: asks for permission and tells the API where to reach this device.
  Future<void> register(ApiClient api) async {
    if (!_enabled) return;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      // The classic registration token, which the API sends to as FCM v1 `message.token`.
      // firebase_messaging 17 also offers register()/onRegistered (installation IDs); move to it
      // together with the API once that send target is confirmed for HTTP v1.
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;
      _token = token;
      await api.post('/me/devices', {'token': token, 'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'});
      await _refresh?.cancel();
      // ignore: deprecated_member_use
      _refresh = FirebaseMessaging.instance.onTokenRefresh.listen((t) {
        _token = t;
        api.post('/me/devices', {'token': t, 'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'})
            .catchError((_) => null);
      });
    } catch (e) {
      debugPrint('Push registration failed: $e');
    }
  }

  /// Before sign-out, while the session is still valid: stop this user's notifications here.
  Future<void> unregister(ApiClient api) async {
    await _refresh?.cancel();
    _refresh = null;
    final token = _token;
    _token = null;
    if (!_enabled || token == null || api.token == null) return;
    await api.delete('/me/devices', {'token': token}).catchError((_) => null);
  }
}
