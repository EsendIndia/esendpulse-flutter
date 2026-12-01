import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'inapp_rules.dart';

/// What the SDK remembers between launches.
///
/// Two files with two lifetimes, kept apart on purpose:
///
/// - **state.json**: identity, the frequency memory, the session clock and the
///   places cache. Small, read on every decision, kept in memory and written
///   through.
/// - **events.json**: the pending event queue, which can be thousands of
///   events after a spell offline and is rewritten as it drains.
///
/// Every write goes to a temporary file that is then renamed over the real
/// one, so a process killed mid-write loses the newest change rather than the
/// whole file. Writes are chained, never concurrent.
class Store {
  Store._(this._dir, this._state);

  static const maxQueued = 5000;

  final Directory _dir;
  final Map<String, dynamic> _state;
  Future<void> _writes = Future.value();

  static Future<Store> open(Directory dir) async {
    Map<String, dynamic> state = {};
    try {
      await dir.create(recursive: true);
      final file = File('${dir.path}/state.json');
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map<String, dynamic>) state = json;
      }
    } catch (_) {
      // Unreadable memory means a new anonymous person and caps that start
      // over: annoying once, and better than an SDK that throws on launch.
    }
    final store = Store._(dir, state);
    if (store.anonymousId.isEmpty) {
      state['anonymousId'] = newUuid();
      store._saveState();
    }
    return store;
  }

  // ---- Identity -----------------------------------------------------------

  String get anonymousId => _state['anonymousId'] is String ? _state['anonymousId'] as String : '';

  String? get externalId => _state['externalId'] as String?;
  set externalId(String? value) => _put('externalId', value);

  String? get identityHash => _state['identityHash'] as String?;
  set identityHash(String? value) => _put('identityHash', value);

  /// The push tokens registered, by kind (`fcm`, `apns`, `xiaomi`, `huawei`),
  /// so they can follow the person on identify and reset.
  Map<String, String> get pushTokens {
    final raw = _state['pushTokens'];
    if (raw is! Map) return {};
    return {
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is String) entry.key as String: entry.value as String,
    };
  }

  void rememberPushToken(String kind, String token) => _put('pushTokens', {...pushTokens, kind: token});

  /// Sign-out: a new anonymous person, and none of the old one's memory.
  void reset() {
    _state
      ..remove('externalId')
      ..remove('identityHash')
      // The frequency memory describes what a person has seen, and this is a
      // different person on the same handset.
      ..remove('seen')
      ..['anonymousId'] = newUuid();
    _saveState();
  }

  // ---- Sessions -----------------------------------------------------------

  void markBackgrounded([DateTime? now]) =>
      _put('backgroundedAt', (now ?? DateTime.now()).millisecondsSinceEpoch);

  /// Starts a new session if the app has been away long enough, and says so.
  bool startSessionIfNeeded(Duration timeout, [DateTime? now]) {
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final backgrounded = _state['backgroundedAt'] is int ? _state['backgroundedAt'] as int : 0;
    final hasSession = (_state['sessionStartedAt'] is int ? _state['sessionStartedAt'] as int : 0) > 0;
    if (hasSession && at - backgrounded <= timeout.inMilliseconds) return false;

    _state['sessionStartedAt'] = at;
    // Per-session counters are per session, so they start again here. The
    // daily and lifetime ones deliberately do not.
    final seen = _seenAll();
    _state['seen'] = {
      for (final entry in seen.entries) entry.key: entry.value.copyWith(session: 0, dismissed: false).toJson(),
    };
    _saveState();
    return true;
  }

  // ---- In-app frequency memory --------------------------------------------

  InAppSeenState seen(String id) => _seenAll()[id] ?? InAppSeenState.never;

  void remember(String id, InAppSeenState Function(InAppSeenState) update) {
    final raw = _state['seen'] is Map ? Map<String, dynamic>.from(_state['seen'] as Map) : <String, dynamic>{};
    raw[id] = update(InAppSeenState.fromJson(raw[id])).toJson();
    _state['seen'] = raw;
    _saveState();
  }

  Map<String, InAppSeenState> _seenAll() {
    final raw = _state['seen'];
    if (raw is! Map) return {};
    return {for (final entry in raw.entries) '${entry.key}': InAppSeenState.fromJson(entry.value)};
  }

  // ---- Places -------------------------------------------------------------

  Map<String, dynamic> get geofencing =>
      _state['geo'] is Map ? Map<String, dynamic>.from(_state['geo'] as Map) : <String, dynamic>{};
  set geofencing(Map<String, dynamic> value) => _put('geo', value);

  // ---- The event queue ----------------------------------------------------

  Future<List<Map<String, dynamic>>> loadQueue() async {
    try {
      final file = File('${_dir.path}/events.json');
      if (!await file.exists()) return [];
      final json = jsonDecode(await file.readAsString());
      return json is List ? json.whereType<Map<String, dynamic>>().toList() : [];
    } catch (_) {
      return [];
    }
  }

  /// Capped, oldest first out: a week-old tap matters less than this
  /// morning's, and the server drops stale events from journey triggers anyway.
  void saveQueue(List<Map<String, dynamic>> events) {
    final capped = events.length > maxQueued ? events.sublist(events.length - maxQueued) : events;
    _write('events.json', jsonEncode(capped));
  }

  /// Every pending write, finished. For tests and for a flush before exit.
  Future<void> settle() => _writes;

  // ---- Plumbing -----------------------------------------------------------

  void _put(String key, Object? value) {
    if (value == null) {
      _state.remove(key);
    } else {
      _state[key] = value;
    }
    _saveState();
  }

  void _saveState() => _write('state.json', jsonEncode(_state));

  void _write(String name, String contents) {
    _writes = _writes.then((_) async {
      try {
        final temp = File('${_dir.path}/$name.tmp');
        await temp.writeAsString(contents, flush: true);
        await temp.rename('${_dir.path}/$name');
      } catch (_) {
        // A full disk must not take somebody's app down over analytics.
      }
    });
  }
}

final _random = Random.secure();

/// A version 4 UUID.
String newUuid() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}
