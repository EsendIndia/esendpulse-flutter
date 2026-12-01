// The same cases as packages/core/src/inapp-message.test.ts, InAppRulesTest.kt
// and InAppRulesTests.swift. These rules exist four times now, and the failure
// they guard against is the copies drifting apart: one campaign behaving
// differently in the Flutter app than on the web, with nothing to explain why.
import 'package:esendpulse/esendpulse.dart';
import 'package:flutter_test/flutter_test.dart';

InAppSeenState seen({
  int session = 0,
  int today = 0,
  String day = '',
  int lifetime = 0,
  bool converted = false,
  bool dismissed = false,
}) =>
    InAppSeenState(
      session: session,
      today: today,
      day: day,
      lifetime: lifetime,
      converted: converted,
      dismissed: dismissed,
    );

void main() {
  group('normalize', () {
    test('an out-of-range delay is clamped', () {
      expect(
        normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.appLaunch, delaySeconds: -5)).delaySeconds,
        0,
      );
      expect(
        normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.appLaunch, delaySeconds: 99999))
            .delaySeconds,
        InAppLimits.delaySeconds.max,
      );
    });

    test('a blank event name keeps its kind', () {
      // Turning it into app_launch would show the message to everybody.
      final trigger = normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.event, eventName: '   '));
      expect(trigger.kind, InAppTrigger.event);
      expect(trigger.eventName, '');
    });

    test('frequency defaults and clamps', () {
      expect(normalizeInAppFrequency(null).perSession, InAppFrequency.defaults.perSession);
      final clamped = normalizeInAppFrequency(const InAppFrequency(perSession: 999, perDay: -3, lifetime: 4));
      expect(clamped.perSession, InAppLimits.perSession.max);
      expect(clamped.perDay, 0);
      expect(clamped.lifetime, 4);
    });
  });

  group('triggers', () {
    test('app launch fires once the delay has passed', () {
      final trigger = normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.appLaunch, delaySeconds: 10));
      expect(inAppTriggerFired(trigger, const InAppMoment(InAppTrigger.appLaunch, secondsSinceMoment: 9)), isFalse);
      expect(inAppTriggerFired(trigger, const InAppMoment(InAppTrigger.appLaunch, secondsSinceMoment: 10)), isTrue);
    });

    test('a different kind never fires', () {
      final trigger = normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.screen, screenName: 'cart'));
      expect(inAppTriggerFired(trigger, const InAppMoment(InAppTrigger.appLaunch)), isFalse);
    });

    test('names match ignoring case and padding', () {
      final event =
          normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.event, eventName: 'Product_Viewed'));
      expect(inAppTriggerFired(event, const InAppMoment(InAppTrigger.event, eventName: ' product_viewed ')), isTrue);
      expect(inAppTriggerFired(event, const InAppMoment(InAppTrigger.event, eventName: 'cart_viewed')), isFalse);

      final screen = normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.screen, screenName: 'checkout'));
      expect(inAppTriggerFired(screen, const InAppMoment(InAppTrigger.screen, screenName: 'Checkout')), isTrue);
    });

    test('a named trigger with no name never fires', () {
      final event = normalizeInAppTrigger(const InAppTriggerConfig(kind: InAppTrigger.event, eventName: ''));
      expect(inAppTriggerFired(event, const InAppMoment(InAppTrigger.event, eventName: 'anything')), isFalse);
    });
  });

  group('eligibility', () {
    const frequency = InAppFrequency(perSession: 1, perDay: 2, lifetime: 5);

    test('an unseen message is eligible', () {
      expect(inAppIsEligible(frequency, seen(), '2026-08-22'), isTrue);
    });

    test('a pressed button ends it for ever', () {
      expect(inAppIsEligible(frequency, seen(converted: true), '2026-08-22'), isFalse);
    });

    test('a dismissal stops this session only', () {
      expect(inAppIsEligible(frequency, seen(session: 1, dismissed: true), '2026-08-22'), isFalse);
      // New session: the counters reset, and the memory alone does not block.
      expect(inAppIsEligible(frequency, seen(session: 0, dismissed: true), '2026-08-22'), isTrue);
    });

    test('session cap', () {
      expect(inAppIsEligible(frequency, seen(session: 1), '2026-08-22'), isFalse);
      expect(
        inAppIsEligible(const InAppFrequency(perSession: 0, perDay: 2, lifetime: 5), seen(session: 9), '2026-08-22'),
        isTrue,
      );
    });

    test('the daily cap applies only to the day it was counted', () {
      expect(inAppIsEligible(frequency, seen(today: 2, day: '2026-08-22'), '2026-08-22'), isFalse);
      // Yesterday's tally must not spend today's budget.
      expect(inAppIsEligible(frequency, seen(today: 2, day: '2026-08-21'), '2026-08-22'), isTrue);
    });

    test('lifetime cap', () {
      expect(inAppIsEligible(frequency, seen(lifetime: 5), '2026-08-22'), isFalse);
    });
  });

  group('links and days', () {
    test('deep links are valid destinations', () {
      expect(isInAppLink('myapp://cart'), isTrue);
      expect(isInAppLink('https://example.com/offer'), isTrue);
      expect(isInAppLink('/cart'), isFalse);
      expect(isInAppLink('cart'), isFalse);
    });

    test('the day key names the local calendar day', () {
      expect(inAppDayKey(DateTime(2026, 8, 22, 23, 30)), '2026-08-22');
      expect(inAppDayKey(DateTime(2026, 1, 5)), '2026-01-05');
    });
  });

  group('wire', () {
    test('trigger and frequency are read in the dashboard\'s camelCase', () {
      final message = InAppMessage.fromJson({
        'id': 'm1',
        'layout': 'banner_top',
        'headline': 'Hi',
        'trigger': {'kind': 'screen', 'screenName': ' Checkout ', 'delaySeconds': 3},
        'frequency': {'perSession': 2, 'perDay': 0, 'lifetime': 9},
        'priority': 7,
      });
      expect(message.layout, InAppLayout.bannerTop);
      expect(message.trigger.kind, InAppTrigger.screen);
      expect(message.trigger.screenName, 'Checkout');
      expect(message.trigger.delaySeconds, 3);
      expect(message.frequency.perSession, 2);
      expect(message.frequency.perDay, 0);
      expect(message.dismissible, isTrue);
      expect(message.priority, 7);
    });

    test('an unknown layout falls back to a dialog rather than vanishing', () {
      expect(InAppMessage.fromJson({'id': 'm', 'layout': 'hologram'}).layout, InAppLayout.modal);
    });
  });
}
