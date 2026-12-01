import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'geofence_rules.dart';
import 'inapp_host.dart';
import 'inapp_rules.dart';
import 'models.dart';
import 'native_bridge.dart';
import 'push.dart';
import 'store.dart';
import 'transport.dart';

part 'geofencing.dart';

class EsendPulseConfig {
  const EsendPulseConfig({
    required this.key,
    required this.host,
    this.flushInterval = const Duration(seconds: 5),
    this.maxBatchSize = 20,
    this.sessionTimeout = const Duration(minutes: 30),
    this.pullNotifications = false,
    this.pullIntervalMinutes = 60,
    this.androidNotificationIcon,
    this.storageDirectory,
  });

  /// Publishable key (`pk_...`). A secret key must never ship in an app.
  final String key;

  /// API base, e.g. `https://api.esendpulse.com`.
  final String host;
  final Duration flushInterval;

  /// Queued events that trigger a flush before the timer does. 1 to 100.
  final int maxBatchSize;

  /// Time in the background after which the next foreground counts as a new
  /// session. Thirty minutes is the convention the frequency caps assume.
  final Duration sessionTimeout;

  /// Android: fetch the app pushes this handset missed, when the app comes
  /// to the foreground and on a system job every [pullIntervalMinutes]
  /// (fifteen at the least) while it is away. For the OEM builds that stop
  /// FCM from waking a backgrounded app.
  final bool pullNotifications;
  final int pullIntervalMinutes;

  /// Android: the drawable resource the SDK's notifications use as their
  /// small icon, by name (`ic_notification` for `res/drawable/ic_notification.png`).
  /// Android refuses to post without one, and cannot guess which is right.
  final String? androidNotificationIcon;

  /// Where the SDK keeps its files. Defaults to a folder in the app's private
  /// files directory.
  final Directory? storageDirectory;
}

/// The eSend Pulse client.
///
/// Same surface as the Android and iOS SDKs: track, identify, push tokens,
/// the app inbox, in-app messages, with the differences a phone forces.
///
/// - **The queue survives the process.** Pending events are written to disk
///   and sent on the next launch: an app is killed without warning, and an
///   event that only lived in memory never happened.
/// - **Nothing here throws into the app.** A server that cannot be reached
///   means an empty inbox, the fallback config and events that wait. Fetches
///   answer null when they could not get an answer, so "empty" and "offline"
///   stay distinguishable.
/// - **Nothing blocks start-up.** [start] returns at once; calls made before
///   the SDK has read its files are queued and run in order.
class EsendPulse with WidgetsBindingObserver {
  EsendPulse._(this.config)
      : _enabled = !config.key.startsWith('sk_'),
        _maxBatch = config.maxBatchSize.clamp(1, 100);

  static EsendPulse? _instance;

  /// The client [start] made.
  ///
  /// Throws if nothing has started it: the mistake is always the same one, a
  /// call before `main` ran `start`, and a message naming it beats a null
  /// error at the call site. [maybeInstance] answers null instead.
  static EsendPulse get instance =>
      _instance ?? (throw StateError('[esendpulse] EsendPulse.start(...) has not been called yet'));

  static EsendPulse? get maybeInstance => _instance;

  /// Start the SDK. Call once, early in `main`, after
  /// `WidgetsFlutterBinding.ensureInitialized()`.
  ///
  /// A secret (`sk_`) key is refused: the SDK stays switched off, an
  /// assertion fails in a debug build, and the app keeps running. A secret
  /// key in an app is a secret key in everybody's hands.
  static EsendPulse start(EsendPulseConfig config) {
    _instance?._stop();
    final client = EsendPulse._(config);
    _instance = client;
    if (!client._enabled) {
      const message = '[esendpulse] a secret key must never ship in an app: use the publishable (pk_) key';
      debugPrint(message);
      assert(false, message);
      client._ready.complete();
      return client;
    }
    EsendPulsePush.host = config.host;
    unawaited(client._boot());
    return client;
  }

  final EsendPulseConfig config;
  final bool _enabled;
  final int _maxBatch;

  final _ready = Completer<void>();
  bool _isReady = false;
  late Store _store;
  late final Transport _transport = Transport(
    key: config.key,
    host: config.host,
    headers: () {
      final hash = _isReady ? _store.identityHash : null;
      return hash != null && _store.externalId != null ? {'X-Identity-Hash': hash} : const {};
    },
  );

  List<Map<String, dynamic>> _pending = [];
  Future<void>? _flushing;
  Timer? _timer;
  bool _inForeground = true;
  Map<String, Object?> _deviceContext = const {};
  bool _contextSent = false;

  List<InAppMessage>? _inAppCache;
  Future<int>? _inAppSync;
  bool _inAppSyncedOnce = false;
  final _scheduled = <String>{};
  final _timers = <Timer>{};
  Map<String, Object?>? _configCache;
  final _unreadWatchers = <Future<void> Function()>{};

  /// Return false to draw the message yourself. The SDK then reports nothing
  /// until you call [inAppShown], [inAppClicked] and [inAppDismissed].
  bool Function(InAppMessage message)? shouldPresentInApp;

  /// The person pressed a message's button. Open [InAppMessage.ctaUrl]: it is
  /// usually a deep link into a router this SDK has never heard of. [value]
  /// is what a custom page answered, such as a survey's score.
  void Function(InAppMessage message, String? value)? onInAppClick;

  /// Finished reading its files; every call made before this has run.
  Future<void> get ready => _ready.future;

  Future<void> _boot() async {
    unawaited(_ready.future.then((_) => _isReady = true));
    try {
      final device = await NativeBridge.context();
      final filesDir = device['filesDir'] as String? ?? Directory.systemTemp.path;
      _deviceContext = {
        for (final key in const ['platform', 'os', 'os_version', 'device', 'timezone', 'locale', 'app_version'])
          if (device[key] is String && (device[key] as String).isNotEmpty) '\$$key': device[key],
      };
      _store = await Store.open(config.storageDirectory ?? Directory('$filesDir/esendpulse'));
      _pending = await _store.loadQueue();
      _store.startSessionIfNeeded(config.sessionTimeout);
    } catch (error) {
      debugPrint('[esendpulse] could not read its files, starting fresh: $error');
      _store = await Store.open(Directory('${Directory.systemTemp.path}/esendpulse'));
    }

    _timer = Timer.periodic(config.flushInterval, (_) => unawaited(_flushNow()));
    WidgetsBinding.instance.addObserver(this);
    unawaited(NativeBridge.configure({
      'host': config.host,
      'key': config.key,
      'smallIcon': config.androidNotificationIcon,
      'pullNotifications': config.pullNotifications,
      'pullIntervalMinutes': config.pullIntervalMinutes,
    }));
    unawaited(NativeBridge.identity(_store.anonymousId, _store.externalId));
    _ready.complete();
    if (config.pullNotifications) unawaited(pullPendingPushes());
  }

  void _stop() {
    _timer?.cancel();
    for (final timer in _timers) {
      timer.cancel();
    }
    if (_isReady) WidgetsBinding.instance.removeObserver(this);
    _transport.close();
  }

  /// Stop timers and observers. For tests, and for an app that starts the
  /// SDK again with another key.
  @visibleForTesting
  Future<void> dispose() async {
    _stop();
    if (_isReady) await _store.settle();
    if (identical(_instance, this)) _instance = null;
  }

  /// Run [action] once the files are read, in call order. A switched-off
  /// client answers [fallback] without running anything.
  Future<T> _run<T>(FutureOr<T> Function() action, T fallback) {
    if (!_enabled) return Future.value(fallback);
    if (_isReady) return Future.sync(action);
    return _ready.future.then((_) => action());
  }

  // ---- Identity -----------------------------------------------------------

  /// Empty until [ready].
  String get anonymousId => _isReady ? _store.anonymousId : '';
  String? get externalId => _isReady ? _store.externalId : null;

  /// After sign-in. The anonymous history merges into this person on the server.
  ///
  /// [identityHash] is the HMAC-SHA256 of [externalId] your server computes
  /// with the identity secret, for projects that verify identities.
  void identify(String externalId, [Map<String, Object?> traits = const {}, String? identityHash]) {
    unawaited(_run(() {
      final changed = _store.externalId != externalId;
      _store.externalId = externalId;
      if (identityHash != null || changed) _store.identityHash = identityHash;
      if (changed) _personChanged();
    }, null));
    track(r'$identify', traits);
  }

  /// The proof that this device is who it says it is. See [identify].
  void setIdentityHash(String? hash) => unawaited(_run(() => _store.identityHash = hash, null));

  /// After sign-out. A new anonymous person starts here.
  void reset() => unawaited(_run(() {
        _store.reset();
        _personChanged();
      }, null));

  /// Messages, config and push tokens belonged to whoever was here before.
  void _personChanged() {
    _inAppCache = null;
    _scheduled.clear();
    _configCache = null;
    unawaited(NativeBridge.identity(_store.anonymousId, _store.externalId));
    // A device that keeps a signed-out person's token would keep getting
    // their notifications; it follows whoever is here now.
    for (final entry in _store.pushTokens.entries) {
      unawaited(_postToken(entry.value, entry.key));
    }
  }

  Map<String, String> _identityQuery() => {
        'anonymous_id': _store.anonymousId,
        if (_store.externalId != null) 'external_id': _store.externalId!,
      };

  // ---- Events -------------------------------------------------------------

  static final _eventName = RegExp(r'^\$?[\w .-]+$');

  /// Queue an event. Sent in batches every few seconds, and kept on disk
  /// until the server has it.
  void track(String name, [Map<String, Object?> properties = const {}]) {
    final at = _iso(DateTime.now());
    // The server rejects a whole batch over one bad name, so a bad name is
    // refused here, where it costs one event instead of a hundred.
    if (name.isEmpty || name.length > 120 || !_eventName.hasMatch(name)) {
      debugPrint('[esendpulse] event "$name" not sent: names are letters, digits, space, "_", "." and "-"');
      return;
    }
    unawaited(_run(() {
      // Device context rides on the first event of the process: nobody's
      // edge stamps these requests, so if the app does not say what it runs
      // on, nobody knows.
      final merged = _contextSent ? properties : {..._deviceContext, ...properties};
      _contextSent = true;
      _pending.add({
        'event_id': newUuid(),
        'name': name,
        if (_store.externalId != null) 'external_id': _store.externalId,
        'anonymous_id': _store.anonymousId,
        'timestamp': at,
        'properties': _jsonSafe(merged),
      });
      _store.saveQueue(_pending);
      if (_pending.length >= _maxBatch) unawaited(_flushNow());
    }, null));
  }

  /// Send what is queued. Safe at any time; finishes when the queue is
  /// empty or the server cannot be reached.
  Future<void> flush() => _run(_flushNow, null);

  Future<void> _flushNow() => _flushing ??= _drain().whenComplete(() => _flushing = null);

  Future<void> _drain() async {
    while (_pending.isNotEmpty) {
      final batch = _pending.take(100).toList();
      _pending.removeRange(0, batch.length);
      _store.saveQueue(_pending);
      try {
        await _transport.postJson('/v1/events', {'events': batch});
      } on TransportException catch (error) {
        if (!error.isWorthRetrying) {
          // A 4xx is our own bug. Retrying it forever would block everything
          // behind it, so the batch is dropped and the rest goes on.
          debugPrint('[esendpulse] events dropped: $error');
          continue;
        }
        // Back on the front of the queue and back on disk: a transient
        // failure must not cost the events.
        _pending.insertAll(0, batch);
        _store.saveQueue(_pending);
        return;
      }
    }
  }

  // ---- The app's own lifecycle --------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_inForeground) {
      _inForeground = true;
      unawaited(_run(() {
        if (_store.startSessionIfNeeded(config.sessionTimeout)) {
          // A new session: the per-session counters start again, and the
          // messages may well have changed while the app was away.
          _inAppCache = null;
          _scheduled.clear();
        }
        for (final check in _unreadWatchers.toList()) {
          unawaited(check());
        }
      }, null));
      if (config.pullNotifications) unawaited(pullPendingPushes());
    } else if (state == AppLifecycleState.paused && _inForeground) {
      _inForeground = false;
      // Last chance before the process may be killed.
      unawaited(_run(() {
        _store.markBackgrounded();
        return _flushNow();
      }, null));
    }
  }

  // ---- Push ---------------------------------------------------------------

  /// Register the device's FCM token. The app that has `firebase_messaging`
  /// does the asking; call this with every token it hands over.
  Future<bool> registerPushToken(String token) => _register(token, 'fcm');

  /// Register the raw APNs token as lowercase hex, for an iOS app that sends
  /// through Apple directly rather than through Firebase.
  Future<bool> registerApnsToken(String hexToken) => _register(hexToken.toLowerCase(), 'apns');

  /// Register the MiPush registration id, alongside the FCM token. Used only
  /// when nothing confirms the FCM copy was drawn, which on a Chinese ROM is
  /// a real and frequent outcome.
  Future<bool> registerMiPushToken(String registrationId) => _register(registrationId, 'xiaomi');

  /// Register the HMS push token: the only way in on a Huawei handset with no
  /// Google Play Services.
  Future<bool> registerHuaweiToken(String token) => _register(token, 'huawei');

  Future<bool> _register(String token, String kind) => _run(() {
        _store.rememberPushToken(kind, token);
        return _postToken(token, kind);
      }, false);

  Future<bool> _postToken(String token, String kind) async {
    try {
      await _transport.postJson('/v1/push/subscriptions', {
        ..._identityQuery(),
        'kind': kind,
        'subscription': {'endpoint': token, 'keys': <String, String>{}},
      });
      return true;
    } on TransportException {
      return false;
    }
  }

  /// Fetch and draw any app push this handset missed (Android). Called on
  /// every return to the foreground when [EsendPulseConfig.pullNotifications]
  /// is on; public so an app can ask at a moment of its own.
  Future<int> pullPendingPushes() => _run(NativeBridge.pullPendingPushes, 0);

  // ---- App inbox ----------------------------------------------------------

  /// Somebody's tray, newest first. Null when the server could not be asked.
  ///
  /// Paging is by the oldest card already held ([before]), not an offset:
  /// the tray grows at the top while somebody is reading it. [category]
  /// filters the list; the unread counts stay whole-tray.
  Future<InboxPage?> inbox({int limit = 50, DateTime? before, String? category}) => _run(() async {
        try {
          final json = await _transport.getJson('/v1/inbox', {
            ..._identityQuery(),
            'limit': '${limit.clamp(1, 100)}',
            if (before != null) 'before': _iso(before),
            if (category != null && category.isNotEmpty) 'category': category,
          });
          return InboxPage.fromJson(json);
        } on TransportException {
          return null;
        }
      }, null);

  /// The tabs this project's inbox has, as the dashboard defines them.
  Future<List<InboxCategory>?> inboxCategories() => _run(() async {
        try {
          final json = await _transport.getJson('/v1/inbox/categories');
          final list = json['categories'];
          return [
            if (list is List)
              for (final item in list.whereType<Map>())
                if (item['key'] is String && item['name'] is String)
                  InboxCategory(key: item['key'] as String, name: item['name'] as String),
          ];
        } on TransportException {
          return null;
        }
      }, null);

  /// Mark cards read: [ids], or the whole tray, or all of one [category].
  Future<bool> markInboxRead({List<String>? ids, String? category}) => _inboxPost('/v1/inbox/read', {
        if (ids != null && ids.isNotEmpty)
          'ids': ids
        else ...{
          'all': true,
          if (category != null && category.isNotEmpty) 'category': category,
        },
      });

  /// Record a card's click. Clicking implies reading.
  Future<bool> clickInboxMessage(String id) => _inboxPost('/v1/inbox/click', {'id': id});

  /// Clear a card out of the tray. The delivery it came from is untouched,
  /// so campaign numbers do not shrink because somebody tidied up.
  Future<bool> dismissInboxMessage(String id) => _inboxPost('/v1/inbox/dismiss', {'id': id});

  Future<bool> _inboxPost(String path, Map<String, Object?> body) => _run(() async {
        try {
          await _transport.postJson(path, {..._identityQuery(), ...body});
          for (final check in _unreadWatchers.toList()) {
            unawaited(check());
          }
          return true;
        } on TransportException {
          return false;
        }
      }, false);

  /// The unread count, kept current: polled while listened to and the app
  /// is in the foreground, re-checked on every return to it and after every
  /// read, click or dismiss. Emits only when the number changes.
  Stream<int> watchInboxUnread({Duration every = const Duration(seconds: 60)}) {
    late final StreamController<int> controller;
    Timer? timer;
    var last = -1;

    Future<void> check() async {
      if (!_inForeground || controller.isClosed) return;
      final page = await inbox(limit: 1);
      if (page == null || page.unread == last || controller.isClosed) return;
      last = page.unread;
      controller.add(last);
    }

    controller = StreamController<int>(
      onListen: () {
        _unreadWatchers.add(check);
        unawaited(check());
        final interval = every < const Duration(seconds: 15) ? const Duration(seconds: 15) : every;
        timer = Timer.periodic(interval, (_) => unawaited(check()));
      },
      onCancel: () {
        timer?.cancel();
        _unreadWatchers.remove(check);
      },
    );
    return controller.stream;
  }

  // ---- In-app messages ----------------------------------------------------

  /// Fetch everything this person is eligible for, and hold it.
  ///
  /// Call once at launch. Moments after that are answered from memory: a
  /// network round trip between a tap and the message reads as the app
  /// hesitating. A moment that arrives while this is in flight waits for it.
  Future<int> syncInAppMessages() => _run(() => _inAppSync ??= _syncInApp().whenComplete(() => _inAppSync = null), 0);

  Future<int> _syncInApp() async {
    try {
      final json = await _transport.getJson('/v1/inapp', _identityQuery());
      final list = json['messages'];
      _inAppCache = [
        if (list is List)
          for (final item in list.whereType<Map>()) InAppMessage.fromJson(item),
      ];
      _inAppSyncedOnce = true;
      return _inAppCache!.length;
    } on TransportException {
      return 0;
    }
  }

  /// The app came to the front.
  void appLaunched() => inAppMoment(const InAppMoment(InAppTrigger.appLaunch));

  /// A screen opened. Use the same name the campaign uses.
  void screenViewed(String name) => inAppMoment(InAppMoment(InAppTrigger.screen, screenName: name));

  /// Track an event and offer it as an in-app moment: the common case.
  void trackAndTrigger(String name, [Map<String, Object?> properties = const {}]) {
    track(name, properties);
    inAppMoment(InAppMoment(InAppTrigger.event, eventName: name));
  }

  /// Tell the SDK a moment happened, and show whatever belongs to it.
  void inAppMoment(InAppMoment moment) => unawaited(_run(() async {
        // The cache is dropped when the person or the session changes. If it
        // was ever synced, it is fetched again rather than staying empty.
        if (_inAppCache == null && _inAppSyncedOnce) unawaited(syncInAppMessages());
        if (_inAppSync != null) await _inAppSync;

        final cache = _inAppCache;
        if (cache == null || cache.isEmpty) return;
        final today = inAppDayKey();

        // One at a time. Two overlays on a phone is not two messages, it is a
        // screen nobody can leave. The api hands them over by priority.
        InAppMessage? message;
        for (final candidate in cache) {
          if (!_scheduled.contains(candidate.id) &&
              inAppIsEligible(candidate.frequency, _store.seen(candidate.id), today) &&
              inAppTriggerFired(candidate.trigger, moment.after(candidate.trigger.delaySeconds))) {
            message = candidate;
            break;
          }
        }
        if (message == null) return;
        final chosen = message;

        _scheduled.add(chosen.id);
        late final Timer timer;
        timer = Timer(Duration(seconds: chosen.trigger.delaySeconds), () {
          _timers.remove(timer);
          // Checked again at showing time: during a thirty-second wait the
          // person may have moved on, or another message taken the screen.
          if (!inAppIsEligible(chosen.frequency, _store.seen(chosen.id), inAppDayKey())) {
            _scheduled.remove(chosen.id);
            return;
          }
          _present(chosen);
        });
        _timers.add(timer);
      }, null));

  void _present(InAppMessage message) {
    if (shouldPresentInApp?.call(message) == false) return;
    final presenter = InAppHost.current;
    final shown = presenter?.present(message, (outcome, value) {
          switch (outcome) {
            case InAppOutcome.shown:
              inAppShown(message.id);
            case InAppOutcome.clicked:
              inAppClicked(message.id, value);
              onInAppClick?.call(message, value);
            case InAppOutcome.dismissed:
              inAppDismissed(message.id);
          }
        }) ??
        false;
    // Nothing on screen to draw on, or something already there. Forget it was
    // scheduled so the next moment can offer it again.
    if (!shown) _scheduled.remove(message.id);
  }

  // ---- In-app reporting (public, for apps that draw their own) -------------

  void inAppShown(String id) => unawaited(_run(() {
        final today = inAppDayKey();
        _store.remember(
          id,
          (seen) => seen.copyWith(
            session: seen.session + 1,
            lifetime: seen.lifetime + 1,
            // A tally from another day is not this day's tally.
            today: seen.day == today ? seen.today + 1 : 1,
            day: today,
          ),
        );
        return _reportInApp('shown', id);
      }, null));

  /// Pass [value] for what the person answered (a survey's score). It is
  /// kept on the message and recorded as an `inapp_response` event.
  void inAppClicked(String id, [String? value]) => unawaited(_run(() {
        _store.remember(id, (seen) => seen.copyWith(converted: true));
        return _reportInApp('click', id, value);
      }, null));

  void inAppDismissed(String id) => unawaited(_run(() {
        _store.remember(id, (seen) => seen.copyWith(dismissed: true));
        return _reportInApp('dismiss', id);
      }, null));

  Future<void> _reportInApp(String kind, String id, [String? value]) async {
    try {
      await _transport.postJson('/v1/inapp/$kind', {
        ..._identityQuery(),
        'id': id,
        if (value != null) 'value': value.length > 1100 ? value.substring(0, 1100) : value,
      });
    } on TransportException {
      // The counters on the device are already right; the campaign's number
      // is one short, which is the cost of an offline tap.
    }
  }

  // ---- Remote config ------------------------------------------------------

  /// Remote config, fetched once and answered from memory afterwards.
  ///
  /// [fallback] is the contract, not politeness: on a bad connection the app
  /// gets what the build shipped with rather than a blank screen.
  Future<Map<String, Object?>> remoteConfig([Map<String, Object?> fallback = const {}]) => _run(() async {
        if (_configCache != null) return {...fallback, ..._configCache!};
        try {
          final json = await _transport.getJson('/v1/config', {
            if (_store.externalId != null)
              'external_id': _store.externalId!
            else
              'anonymous_id': _store.anonymousId,
          });
          final config = json['config'];
          _configCache = config is Map ? {for (final e in config.entries) '${e.key}': e.value} : {};
          return {...fallback, ..._configCache!};
        } on TransportException {
          return fallback;
        }
      }, fallback);

  /// Ask again next time, after a sign-in for instance.
  void clearConfigCache() => _configCache = null;

  // ---- Native display -----------------------------------------------------

  /// What belongs in one of the app's own containers, best first. Null when
  /// the server could not be asked; empty when there is nothing for it.
  Future<List<NativeUnit>?> nativeUnits(String slot) => _run(() async {
        try {
          final json = await _transport.getJson('/v1/native-display', {..._identityQuery(), 'slot': slot});
          final list = json['units'];
          return [
            if (list is List)
              for (final item in list.whereType<Map>()) NativeUnit.fromJson(item),
          ];
        } on TransportException {
          return null;
        }
      }, null);

  /// A unit was actually drawn: this channel's open.
  Future<bool> nativeShown(String id) => _nativePost('shown', id);
  Future<bool> nativeClicked(String id) => _nativePost('click', id);
  Future<bool> nativeDismissed(String id) => _nativePost('dismiss', id);

  Future<bool> _nativePost(String kind, String id) => _run(() async {
        try {
          await _transport.postJson('/v1/native-display/$kind', {..._identityQuery(), 'id': id});
          return true;
        } on TransportException {
          return false;
        }
      }, false);

  // ---- Subscription preferences -------------------------------------------

  /// The project's subscription groups and where this person stands on each.
  Future<List<SubscriptionGroup>?> subscriptions() => _run(() async {
        try {
          final json = await _transport.getJson('/v1/subscriptions', _identityQuery());
          final list = json['groups'];
          return [
            if (list is List)
              for (final item in list.whereType<Map>()) SubscriptionGroup.fromJson(item),
          ];
        } on TransportException {
          return null;
        }
      }, null);

  /// Change the groups named, and only those. Transactional groups cannot be
  /// switched off and come back in [SubscriptionUpdate.ignored].
  Future<SubscriptionUpdate?> updateSubscriptions(Map<String, bool> groups) => _run(() async {
        try {
          final json = await _transport.postJson('/v1/subscriptions', {
            ..._identityQuery(),
            'groups': [
              for (final entry in groups.entries) {'id': entry.key, 'subscribed': entry.value},
            ],
          });
          final ignored = json['ignored'];
          return SubscriptionUpdate(
            updated: json['updated'] is num ? (json['updated'] as num).toInt() : 0,
            ignored: ignored is List ? ignored.whereType<String>().toList() : const [],
          );
        } on TransportException {
          return null;
        }
      }, null);

  // ---- Places -------------------------------------------------------------

  /// Geofencing, driven by the locations the app passes in.
  late final EsendPulseGeofencing geofencing = EsendPulseGeofencing._(this);
}

/// Milliseconds, always three digits: the one shape every JSON date parser reads.
String _iso(DateTime date) =>
    DateTime.fromMillisecondsSinceEpoch(date.millisecondsSinceEpoch, isUtc: true).toIso8601String();

/// Whatever the app passed, as something JSON can hold, decided when it is
/// tracked rather than when it is sent: properties have to survive the disk.
Object? _jsonSafe(Object? value) => switch (value) {
      null || String() || bool() || int() => value,
      final double v => v.isFinite ? v : v.toString(),
      final DateTime v => _iso(v),
      final Map<dynamic, dynamic> v => {for (final e in v.entries) '${e.key}': _jsonSafe(e.value)},
      final Iterable<dynamic> v => v.map(_jsonSafe).toList(),
      _ => value.toString(),
    };

