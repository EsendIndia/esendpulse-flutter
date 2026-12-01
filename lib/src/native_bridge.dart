import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The thin native layer, and only what Dart cannot do itself: read what the
/// device is, draw an Android notification, run the pull job while the app is
/// not, and hear about taps on notifications the SDK drew.
///
/// Every call is safe to make anywhere. A missing plugin (a unit test, a
/// desktop build, an isolate the app did not register plugins in) answers
/// with the fallback, never with an exception in the app's code.
abstract final class NativeBridge {
  static const channel = MethodChannel('esendpulse');

  static final _opens = StreamController<Map<dynamic, dynamic>>.broadcast();
  static bool _listening = false;

  /// Taps the native side reports while the app is running.
  static Stream<Map<dynamic, dynamic>> get opens {
    _listen();
    return _opens.stream;
  }

  static void _listen() {
    if (_listening) return;
    _listening = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'pushOpened' && call.arguments is Map) _opens.add(call.arguments as Map);
      return null;
    });
    unawaited(_invoke<void>('listening', null, null));
  }

  /// What this device is: platform, OS, model, zone, locale, app version, and
  /// the directory the SDK keeps its files in.
  static Future<Map<dynamic, dynamic>> context() async =>
      await _invoke<Map<dynamic, dynamic>>('context', null, null) ?? const {};

  /// Remember what a cold process needs: where to report, which key to pull
  /// with, the notification icon, and whether the pull job should run.
  static Future<void> configure(Map<String, Object?> arguments) => _invoke<void>('configure', arguments, null);

  /// Who a cold pull job asks for.
  static Future<void> identity(String anonymousId, String? externalId) =>
      _invoke<void>('identity', {'anonymousId': anonymousId, 'externalId': externalId}, null);

  /// Draw a rich notification (Android). False when nothing was drawn.
  static Future<bool> showPush(String notifyJson) async =>
      await _invoke<bool>('showPush', {'notify': notifyJson}, false) ?? false;

  /// Fetch and draw the pushes this handset missed (Android). How many were drawn.
  static Future<int> pullPendingPushes() async => await _invoke<int>('pullPendingPushes', null, 0) ?? 0;

  /// The tap that launched the app, if it was on a notification the SDK drew.
  static Future<Map<dynamic, dynamic>?> initialOpen() {
    _listen();
    return _invoke<Map<dynamic, dynamic>>('initialOpen', null, null);
  }

  /// The host a previous start remembered, for a process that has not started the SDK.
  static Future<String?> storedHost() => _invoke<String>('storedHost', null, null);

  static Future<T?> _invoke<T>(String method, Object? arguments, T? fallback) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return fallback;
    } on PlatformException catch (error) {
      debugPrint('[esendpulse] $method failed: ${error.message}');
      return fallback;
    }
  }
}
