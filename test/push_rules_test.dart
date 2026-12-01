// The same cases as packages/core/src/push-template.test.ts, PushRulesTest.kt
// and PushRulesTests.swift. A Flutter app is both phones, so both sets live here.
import 'package:esendpulse/esendpulse.dart';
import 'package:flutter_test/flutter_test.dart';

RichPush push({
  PushKind kind = PushKind.basic,
  List<PushSlide> slides = const [],
  List<PushProduct> products = const [],
  List<PushAction> actions = const [],
  String? url,
  String? image,
  String? icon,
  int? endsAt,
  String? afterTitle,
  String? afterBody,
  int stars = 5,
  String? submitLabel,
  String token = 'abcdef0123456789abcdef0123456789',
}) =>
    RichPush(
      kind: kind,
      title: 'Title',
      body: 'Body',
      token: token,
      url: url,
      image: image,
      icon: icon,
      actions: actions,
      endsAtMillis: endsAt,
      afterTitle: afterTitle,
      afterBody: afterBody,
      slides: slides,
      products: products,
      stars: stars,
      submitLabel: submitLabel,
    );

void main() {
  group('kinds', () {
    test('an unknown kind falls back rather than failing', () {
      expect(PushKind.from('hologram'), PushKind.basic);
      expect(PushKind.from(null), PushKind.basic);
      expect(PushKind.from('carousel'), PushKind.carousel);
      expect(PushKind.from('big_picture'), PushKind.bigPicture);
    });

    test('only three kinds need the custom layout', () {
      expect(PushRules.needsCustomLayout(PushKind.carousel), isTrue);
      expect(PushRules.needsCustomLayout(PushKind.rating), isTrue);
      expect(PushRules.needsCustomLayout(PushKind.product), isTrue);
      expect(PushRules.needsCustomLayout(PushKind.timer), isFalse);
      expect(PushRules.needsCustomLayout(PushKind.input), isFalse);
    });
  });

  group('notification id', () {
    test('two messages get two notifications', () {
      expect(PushRules.notificationId('one'), isNot(PushRules.notificationId('two')));
      expect(PushRules.notificationId('one'), PushRules.notificationId('one'));
      expect(PushRules.notificationId('anything'), greaterThanOrEqualTo(0));
    });

    test('it is the id the Android side draws under', () {
      // Java: ("abc".hashCode() & 0x7fffffff) == 96354; a 32-char token
      // overflows and must wrap exactly the way a Java int does.
      expect(PushRules.notificationId('abc'), 96354);
      expect(PushRules.notificationId('abcdef0123456789abcdef0123456789'), 226864464);
    });
  });

  group('carousel', () {
    test('wraps in both directions', () {
      expect(PushRules.nextSlide(0, 3, forward: true), 1);
      expect(PushRules.nextSlide(2, 3, forward: true), 0);
      expect(PushRules.nextSlide(0, 3, forward: false), 2);
    });

    test('survives an empty payload', () {
      expect(PushRules.nextSlide(0, 0, forward: true), 0);
    });
  });

  group('timer', () {
    test('a countdown ends on the handset\'s own clock', () {
      expect(PushRules.timerExpired(2000, 1999), isFalse);
      expect(PushRules.timerExpired(2000, 2000), isTrue);
      expect(PushRules.timerExpired(null, 1 << 62), isFalse);
    });

    test('expired text falls back to the original', () {
      expect(PushRules.expiredText(push()), ('Title', 'Body'));
      expect(PushRules.expiredText(push(afterTitle: 'Gone')), ('Gone', 'Body'));
    });
  });

  group('images (Android)', () {
    test('only the visible slide is fetched', () {
      final p = push(kind: PushKind.carousel, slides: const [
        PushSlide(imageUrl: 'https://a/1.png'),
        PushSlide(imageUrl: 'https://a/2.png'),
        PushSlide(imageUrl: 'https://a/3.png'),
      ]);
      expect(PushRules.imagesToFetch(p, 1), ['https://a/2.png']);
    });

    test('the icon is always worth fetching', () {
      final p = push(kind: PushKind.bigPicture, image: 'https://a/big.png', icon: 'https://a/i.png');
      expect(PushRules.imagesToFetch(p, 0), ['https://a/i.png', 'https://a/big.png']);
    });

    test('product images are capped so the tray does not wait', () {
      final p = push(kind: PushKind.product, products: [
        for (var i = 1; i <= 6; i++) PushProduct(id: 's$i', imageUrl: 'https://a/$i.png'),
      ]);
      expect(PushRules.imagesToFetch(p, 0).length, 3);
    });

    test('the same url is not fetched twice', () {
      final p = push(kind: PushKind.bigPicture, image: 'https://a/x.png', icon: 'https://a/x.png');
      expect(PushRules.imagesToFetch(p, 0).length, 1);
    });
  });

  group('attachment (iOS)', () {
    test('only one picture is downloaded', () {
      expect(
        PushRules.attachmentUrl(push(kind: PushKind.carousel, slides: const [
          PushSlide(imageUrl: 'https://a/1.png'),
          PushSlide(imageUrl: 'https://a/2.png'),
        ])),
        'https://a/1.png',
      );
      expect(
        PushRules.attachmentUrl(push(
          kind: PushKind.product,
          products: const [PushProduct(id: 's1', imageUrl: 'https://a/p.png')],
        )),
        'https://a/p.png',
      );
      expect(PushRules.attachmentUrl(push()), isNull);
    });
  });

  group('links', () {
    test('the most specific link wins', () {
      final p = push(
        kind: PushKind.carousel,
        url: 'https://shop/campaign',
        slides: const [
          PushSlide(imageUrl: 'https://a/1.png', url: 'https://shop/slide-one'),
          PushSlide(imageUrl: 'https://a/2.png'),
        ],
        actions: const [PushAction(id: 'buy', label: 'Buy', url: 'https://shop/buy')],
      );
      expect(PushRules.linkFor(p, actionId: 'buy'), 'https://shop/buy');
      expect(PushRules.linkFor(p), 'https://shop/slide-one');
      expect(PushRules.linkFor(p, slideIndex: 1), 'https://shop/campaign');
    });

    test('a button without a link still opens the campaign', () {
      final p = push(url: 'https://shop/campaign', actions: const [PushAction(id: 'later', label: 'Later')]);
      expect(PushRules.linkFor(p, actionId: 'later'), 'https://shop/campaign');
    });

    test('nothing to open is not an error', () {
      expect(PushRules.linkFor(push()), isNull);
    });
  });

  group('buttons (iOS)', () {
    test('a rating becomes one button per star', () {
      final buttons = PushRules.buttons(push(kind: PushKind.rating, stars: 4));
      expect(buttons.length, 4);
      expect(buttons[0].id, 'rating:1');
      expect(buttons[3].label, '★★★★');
      expect(buttons[0].input, isFalse);
    });

    test('a reply is the only button that takes text', () {
      final buttons = PushRules.buttons(push(
        kind: PushKind.input,
        actions: const [PushAction(id: 'later', label: 'Later')],
        submitLabel: 'Send it',
      ));
      expect(buttons[0].input, isTrue);
      expect(buttons[0].label, 'Send it');
      expect(buttons[1].id, 'action:later');
      expect(buttons[1].input, isFalse);
    });

    test('two campaigns get two categories', () {
      final a = PushRules.categoryId(push());
      expect(a, isNot(PushRules.categoryId(push(token: 'ffffffffffffffffffffffffffffffff'))));
      expect(a, isNot(PushRules.categoryId(push(kind: PushKind.rating))));
    });

    test('an action identifier is read back into what happened', () {
      expect(PushRules.response('rating:4'), const PushRatingResponse(4));
      expect(PushRules.response('reply', text: 'loved it'), const PushReplyResponse('loved it'));
      expect(PushRules.response('action:buy'), const PushActionResponse('buy'));
      expect(PushRules.response(PushRules.defaultActionIdentifier), const PushOpenResponse());
      expect(PushRules.response(null), const PushOpenResponse());
      // Anything unrecognised is a plain tap, not a crash.
      expect(PushRules.response('who-knows'), const PushOpenResponse());
    });
  });

  group('stars', () {
    test('are clamped because a payload is not a promise', () {
      expect(PushRules.starCount(0), 3);
      expect(PushRules.starCount(99), 5);
      expect(PushRules.starCount(4), 4);
    });
  });

  group('payload', () {
    test('decodes what the server sends, as an FCM string or an APNs map', () {
      const raw = '{"v":1,"kind":"carousel","title":"Sale","body":"Everything must go",'
          '"token":"abcdef0123456789abcdef0123456789","endsAt":1700000000000,'
          '"slides":[{"imageUrl":"https://a/1.png","caption":"One"},{"caption":"no image"}],'
          '"actions":[{"id":"shop","label":"Shop"}],"surprise":{"nested":true}}';
      final fromString = EsendPulsePush.payload({'notify': raw});
      expect(fromString?.kind, PushKind.carousel);
      expect(fromString?.slides.length, 1);
      expect(fromString?.slides.first.caption, 'One');
      expect(fromString?.actions.first.id, 'shop');
      expect(fromString?.endsAtMillis, 1700000000000);

      final fromMap = EsendPulsePush.payload({
        'notify': {'title': 'Hi', 'token': 'abc', 'kind': 'rating', 'stars': 4},
      });
      expect(fromMap?.kind, PushKind.rating);
      expect(fromMap?.stars, 4);
    });

    test('a payload without a token is not ours, and junk never throws', () {
      expect(EsendPulsePush.payload({'notify': '{"title":"Hi","kind":"basic"}'}), isNull);
      expect(EsendPulsePush.payload({'aps': {'alert': 'hi'}}), isNull);
      expect(EsendPulsePush.payload({'notify': '{not json'}), isNull);
      expect(EsendPulsePush.payload({'notify': 42}), isNull);
    });
  });
}
