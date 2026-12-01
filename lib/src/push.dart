import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'native_bridge.dart';
import 'push_rules.dart';
import 'transport.dart';

/// Somebody opened a notification, or pressed something on it.
class PushOpen {
  const PushOpen({required this.response, this.url, this.push, this.data = const {}});

  /// Where to take them: the button's link, the slide's, or the
  /// notification's, most specific first. Usually a deep link or a page of
  /// the app's own site; routing it is the app's job.
  final String? url;

  /// What they did: a plain open, a button, a star rating or a typed reply.
  final PushResponse response;

  /// The template, when the push came from eSend Pulse with one.
  final RichPush? push;

  /// The push's data map as it arrived.
  final Map<dynamic, dynamic> data;

  /// The id of the button pressed, if one was.
  String? get actionId => switch (response) {
        PushActionResponse(:final id) => id,
        _ => null,
      };
}

/// Push notifications: drawing them, and hearing what people did with them.
///
/// Static, and usable before `EsendPulse.start` has run, because a push can
/// arrive in a background isolate that never ran the app's `main`.
///
/// The SDK does not depend on Firebase. The app that already has
/// `firebase_messaging` hands over the token and the message data:
///
/// ```dart
/// FirebaseMessaging.onMessage.listen((m) => EsendPulsePush.handle(m.data));
/// FirebaseMessaging.onMessageOpenedApp.listen((m) => EsendPulsePush.opened(m.data));
/// EsendPulsePush.opens.listen((open) => router.go(open.url));
/// ```
abstract final class EsendPulsePush {
  static final _opens = StreamController<PushOpen>.broadcast();
  static StreamSubscription<Map<dynamic, dynamic>>? _native;
  static final _recent = <String, DateTime>{};

  /// Set by `EsendPulse.start`; read from the native side otherwise.
  static String? host;

  /// The eSend Pulse template in a push's data, or null when it is not ours.
  static RichPush? payload(Map<dynamic, dynamic> data) => PushPayload.from(data);

  /// Every open: taps on notifications the SDK drew, and every push passed
  /// to [opened]. Route [PushOpen.url] from here.
  static Stream<PushOpen> get opens {
    _native ??= NativeBridge.opens.listen((event) => unawaited(_fromNative(event)));
    return _opens.stream;
  }

  /// The notification tap that launched the app, if the SDK drew it.
  ///
  /// Call once at start-up, after listening to [opens]: it is emitted there
  /// too, so every open is routed in one place. A tap on a notification the
  /// system drew arrives through `firebase_messaging`'s `getInitialMessage`
  /// instead: pass that to [opened].
  static Future<PushOpen?> initialOpen() async {
    final event = await NativeBridge.initialOpen();
    return event == null ? null : _fromNative(event);
  }

  /// Draw a push the SDK should draw. Returns false when it is not ours.
  ///
  /// Call it for every message `firebase_messaging` hands over, in the
  /// foreground handler and in the background one. On Android it draws the
  /// rich templates (carousel, rating, products, countdown, reply, buttons)
  /// that the system cannot. On iOS the system draws every notification
  /// itself, so this returns false and the app's own foreground presentation
  /// options decide.
  static Future<bool> handle(Map<dynamic, dynamic> data) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final raw = data[PushPayload.dataKey];
    final push = PushPayload.from(data);
    if (push == null) return false;
    return NativeBridge.showPush(raw is String ? raw : jsonEncode(raw));
  }

  /// Report that a push was opened, and hand back where it leads.
  ///
  /// For notifications the system drew: `firebase_messaging`'s
  /// `onMessageOpenedApp` and `getInitialMessage`, or a local notification
  /// the app showed with the same data. Pass [actionId] and [text] when the
  /// tap was on a button or a reply field. Emits on [opens] as well.
  ///
  /// A push that is not from eSend Pulse still comes back, with its `url`
  /// data key if it has one, so the app can route every open in one place.
  /// The same tap reported twice (two plugins can both hear it) counts once.
  static Future<PushOpen?> opened(Map<dynamic, dynamic> data, {String? actionId, String? text}) async {
    final push = PushPayload.from(data);
    final response = PushRules.response(actionId, text: text);
    if (push != null && _isRepeat(push.token, response)) return null;

    final open = PushOpen(
      response: response,
      push: push,
      data: data,
      url: push == null
          ? (data['url'] is String ? data['url'] as String : null)
          : PushRules.linkFor(push, actionId: response is PushActionResponse ? response.id : null),
    );
    if (push != null) unawaited(_report(push, response));
    _opens.add(open);
    return open;
  }

  /// Tell the platform what somebody did to a notification. Fire-and-forget.
  static Future<void> report(String token, String kind, {String? value, String? eventName}) async {
    final target = host ?? await NativeBridge.storedHost();
    if (target == null || target.isEmpty) return;
    await reportPushResponse(target, token, kind, value: value, eventName: eventName);
  }

  static Future<void> _report(RichPush push, PushResponse response) => switch (response) {
        PushOpenResponse() => report(push.token, 'open'),
        PushActionResponse(:final id) => report(push.token, 'action', value: id),
        PushRatingResponse(:final stars) =>
          report(push.token, 'rating', value: '$stars', eventName: push.eventName),
        PushReplyResponse(:final text) => report(push.token, 'reply', value: text, eventName: push.eventName),
      };

  /// From the native side: an Android tap it already reported, or an iOS
  /// response it is handing over to be reported here.
  static Future<PushOpen?> _fromNative(Map<dynamic, dynamic> event) async {
    final raw = event['notify'];
    final data = <dynamic, dynamic>{PushPayload.dataKey: raw};
    final actionId = event['actionId'] as String?;
    final text = event['text'] as String?;
    if (event['reported'] != true) return opened(data, actionId: actionId, text: text);

    final push = PushPayload.from(data);
    final response = PushRules.response(actionId, text: text);
    if (push != null && _isRepeat(push.token, response)) return null;
    final open = PushOpen(
      response: response,
      push: push,
      data: data,
      url: event['url'] as String? ??
          (push == null
              ? null
              : PushRules.linkFor(
                  push,
                  actionId: response is PushActionResponse ? response.id : null,
                  slideIndex: event['slide'] as int? ?? 0,
                )),
    );
    _opens.add(open);
    return open;
  }

  static bool _isRepeat(String token, PushResponse response) {
    final key = '$token:${response.runtimeType}';
    final now = DateTime.now();
    _recent.removeWhere((_, at) => now.difference(at) > const Duration(seconds: 10));
    if (_recent.containsKey(key)) return true;
    _recent[key] = now;
    return false;
  }
}
