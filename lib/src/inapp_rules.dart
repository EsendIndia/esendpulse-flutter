/// When an in-app message may appear, and how often.
///
/// A port of `packages/core/src/inapp-message.ts`, the same port the native
/// SDKs carry in `InAppRules.kt` and `InAppRules.swift`. The decision is made
/// on the device because the facts it needs (which screen, which session, how
/// many today) are gone by the time a server could hear about them.
///
/// The tests are the same cases as the TypeScript, Kotlin and Swift ones, so a
/// change on one side that the others do not follow fails a test instead of
/// producing four products that behave differently on the same campaign.
library;

enum InAppTrigger {
  appLaunch('app_launch'),
  event('event'),
  screen('screen');

  const InAppTrigger(this.wire);
  final String wire;

  static InAppTrigger? fromWire(Object? raw) {
    for (final value in values) {
      if (value.wire == raw) return value;
    }
    return null;
  }
}

enum InAppLayout {
  modal('modal'),
  halfInterstitial('half_interstitial'),
  cover('cover'),
  bannerTop('banner_top'),
  bannerBottom('banner_bottom'),

  /// A small muted video in a corner, over the app, while the person carries on.
  pip('pip'),
  customHtml('custom_html');

  const InAppLayout(this.wire);
  final String wire;

  /// Layouts that are a line of text with somewhere to go.
  bool get isBanner => this == bannerTop || this == bannerBottom;

  /// Layouts that sit over the app without dimming it or taking its touches.
  bool get isFloating => this == pip;

  static InAppLayout? fromWire(Object? raw) {
    for (final value in values) {
      if (value.wire == raw) return value;
    }
    return null;
  }
}

class InAppTriggerConfig {
  const InAppTriggerConfig({
    required this.kind,
    this.eventName,
    this.screenName,
    this.delaySeconds = 0,
  });

  final InAppTrigger kind;

  /// For [InAppTrigger.event]: the event name that opens the moment.
  final String? eventName;

  /// For [InAppTrigger.screen]: the screen the app reported.
  final String? screenName;

  /// Seconds to wait after that moment before showing. 0 means straight away.
  final int delaySeconds;
}

/// How often a message may appear.
///
/// [perDay] exists because an app session is not a browsing session: people
/// open an app eleven times a day for ten seconds each, and "once per session"
/// on that pattern is eleven interruptions.
class InAppFrequency {
  const InAppFrequency({this.perSession = 1, this.perDay = 2, this.lifetime = 5});

  final int perSession;
  final int perDay;
  final int lifetime;

  static const defaults = InAppFrequency();
}

class InAppBounds {
  const InAppBounds(this.min, this.max, this.fallback);
  final int min;
  final int max;
  final int fallback;
}

abstract final class InAppLimits {
  static const delaySeconds = InAppBounds(0, 300, 0);
  static const perSession = InAppBounds(0, 20, 1);
  static const perDay = InAppBounds(0, 50, 2);
  static const lifetime = InAppBounds(0, 100, 5);
}

int _clamp(int? value, InAppBounds bounds) {
  final n = value ?? bounds.fallback;
  return n < bounds.min ? bounds.min : (n > bounds.max ? bounds.max : n);
}

InAppTriggerConfig normalizeInAppTrigger(InAppTriggerConfig? raw) {
  if (raw == null) return const InAppTriggerConfig(kind: InAppTrigger.appLaunch);
  final delay = _clamp(raw.delaySeconds, InAppLimits.delaySeconds);
  // A blank name keeps its kind rather than falling back to app launch:
  // turning it into "show everybody" is the opposite of what an author who
  // chose "after an event" asked for.
  return switch (raw.kind) {
    InAppTrigger.event => InAppTriggerConfig(
        kind: InAppTrigger.event,
        eventName: (raw.eventName ?? '').trim(),
        delaySeconds: delay,
      ),
    InAppTrigger.screen => InAppTriggerConfig(
        kind: InAppTrigger.screen,
        screenName: (raw.screenName ?? '').trim(),
        delaySeconds: delay,
      ),
    InAppTrigger.appLaunch => InAppTriggerConfig(kind: InAppTrigger.appLaunch, delaySeconds: delay),
  };
}

InAppFrequency normalizeInAppFrequency(InAppFrequency? raw) => InAppFrequency(
      perSession: _clamp(raw?.perSession, InAppLimits.perSession),
      perDay: _clamp(raw?.perDay, InAppLimits.perDay),
      lifetime: _clamp(raw?.lifetime, InAppLimits.lifetime),
    );

/// What just happened in the app, as the SDK sees it.
class InAppMoment {
  const InAppMoment(this.kind, {this.eventName, this.screenName, this.secondsSinceMoment = 0});

  final InAppTrigger kind;
  final String? eventName;
  final String? screenName;

  /// Seconds since that moment.
  final int secondsSinceMoment;

  InAppMoment after(int seconds) =>
      InAppMoment(kind, eventName: eventName, screenName: screenName, secondsSinceMoment: seconds);
}

/// Has this trigger's moment arrived?
///
/// Names match case-insensitively and trimmed: an app reporting `Checkout`
/// against a dashboard that says `checkout` is one screen to every human who
/// looks at it, and a message that silently never appears is the hardest bug
/// this channel produces.
bool inAppTriggerFired(InAppTriggerConfig trigger, InAppMoment moment) {
  if (trigger.kind != moment.kind) return false;
  if (moment.secondsSinceMoment < trigger.delaySeconds) return false;

  bool same(String? a, String? b) {
    final want = (a ?? '').trim().toLowerCase();
    if (want.isEmpty) return false;
    return want == (b ?? '').trim().toLowerCase();
  }

  return switch (trigger.kind) {
    InAppTrigger.event => same(trigger.eventName, moment.eventName),
    InAppTrigger.screen => same(trigger.screenName, moment.screenName),
    InAppTrigger.appLaunch => true,
  };
}

/// What this device remembers about a message it has met before.
class InAppSeenState {
  const InAppSeenState({
    this.session = 0,
    this.today = 0,
    this.day = '',
    this.lifetime = 0,
    this.converted = false,
    this.dismissed = false,
  });

  /// Times shown in this app session.
  final int session;

  /// Times shown on the day named by [day].
  final int today;

  /// The calendar day [today] counts, as yyyy-MM-dd in the device's zone.
  final String day;

  /// Times shown on this device, ever.
  final int lifetime;

  /// True once somebody pressed its button.
  final bool converted;

  /// True once somebody closed it by hand.
  final bool dismissed;

  static const never = InAppSeenState();

  InAppSeenState copyWith({
    int? session,
    int? today,
    String? day,
    int? lifetime,
    bool? converted,
    bool? dismissed,
  }) =>
      InAppSeenState(
        session: session ?? this.session,
        today: today ?? this.today,
        day: day ?? this.day,
        lifetime: lifetime ?? this.lifetime,
        converted: converted ?? this.converted,
        dismissed: dismissed ?? this.dismissed,
      );

  Map<String, Object> toJson() => {
        'session': session,
        'today': today,
        'day': day,
        'lifetime': lifetime,
        'converted': converted,
        'dismissed': dismissed,
      };

  static InAppSeenState fromJson(Object? raw) {
    if (raw is! Map) return never;
    int n(String key) => raw[key] is int ? raw[key] as int : 0;
    return InAppSeenState(
      session: n('session'),
      today: n('today'),
      day: raw['day'] is String ? raw['day'] as String : '',
      lifetime: n('lifetime'),
      converted: raw['converted'] == true,
      dismissed: raw['dismissed'] == true,
    );
  }
}

/// May this message be shown again?
///
/// [InAppSeenState.today] is believed only when it belongs to the day being
/// asked about: a stale counter from last Tuesday must not spend today's
/// budget. The day is passed in rather than read from a clock, which is what
/// keeps the rule testable.
bool inAppIsEligible(InAppFrequency frequency, InAppSeenState seen, String today) {
  if (seen.converted) return false;
  // Closed by hand means "not now". Tomorrow's budget may still allow it, but
  // repeating it inside the session it was just closed in re-asks a question
  // answered seconds ago.
  if (seen.dismissed && seen.session > 0) return false;
  if (frequency.perSession > 0 && seen.session >= frequency.perSession) return false;
  if (frequency.lifetime > 0 && seen.lifetime >= frequency.lifetime) return false;
  if (frequency.perDay > 0 && seen.day == today && seen.today >= frequency.perDay) return false;
  return true;
}

/// The calendar day, as the frequency counters name it, in the device's zone.
String inAppDayKey([DateTime? date]) {
  final d = (date ?? DateTime.now()).toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
}

final _link = RegExp(r'^[a-z][a-z0-9+.-]*://\S+$', caseSensitive: false);

/// A destination the app can open.
///
/// Usually not a web address: the point of an in-app message is to move
/// somebody deeper into the app, which means a deep link. Demanding http(s)
/// would refuse the most common correct answer.
bool isInAppLink(String value) => _link.hasMatch(value.trim());
