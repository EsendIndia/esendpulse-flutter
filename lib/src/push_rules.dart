import 'dart:convert';

/// The rich-push payload and the decisions it needs, with no platform in them.
///
/// The same rules as `packages/core/src/push-template.ts`, `PushRules.kt` and
/// `PushRules.swift`: which link a tap follows, where a carousel goes, when a
/// countdown is over, which pictures are worth fetching. Both phones' rules
/// live here, because a Flutter app is both phones. The Android drawing code
/// carries a Java copy of the few it needs to redraw a notification while the
/// app is not running, and that copy has the same tests.

/// The template kinds the server can send. Anything else is drawn as [basic].
enum PushKind {
  basic('basic'),
  bigPicture('big_picture'),
  carousel('carousel'),
  timer('timer'),
  rating('rating'),
  input('input'),
  product('product');

  const PushKind(this.wire);
  final String wire;

  /// Unknown kinds fall back rather than failing: a handset older than the
  /// campaign that reached it must still deliver the title and the body.
  static PushKind from(Object? wire) {
    for (final kind in values) {
      if (kind.wire == wire) return kind;
    }
    return basic;
  }
}

class PushAction {
  const PushAction({required this.id, required this.label, this.url});
  final String id;
  final String label;
  final String? url;
}

class PushSlide {
  const PushSlide({required this.imageUrl, this.caption, this.url});
  final String imageUrl;
  final String? caption;
  final String? url;
}

class PushProduct {
  const PushProduct({required this.id, this.title, this.price, this.imageUrl, this.url});
  final String id;
  final String? title;
  final String? price;
  final String? imageUrl;
  final String? url;
}

/// The payload as the handset holds it: see `core/push-template.ts`.
class RichPush {
  const RichPush({
    this.version = 1,
    this.kind = PushKind.basic,
    required this.title,
    this.body = '',
    required this.token,
    this.url,
    this.image,
    this.icon,
    this.summary,
    this.actions = const [],
    this.endsAtMillis,
    this.afterTitle,
    this.afterBody,
    this.slides = const [],
    this.autoRotate = false,
    this.rotateSeconds = 4,
    this.stars = 5,
    this.placeholder,
    this.submitLabel,
    this.eventName,
    this.thanksTitle,
    this.thanksBody,
    this.products = const [],
    this.ctaLabel,
    this.channelId,
  });

  final int version;
  final PushKind kind;
  final String title;
  final String body;

  /// The delivery's tracking token: what every response is reported against.
  final String token;
  final String? url;
  final String? image;
  final String? icon;
  final String? summary;
  final List<PushAction> actions;

  /// When a countdown ends, in milliseconds since the epoch, as JavaScript wrote it.
  final int? endsAtMillis;
  final String? afterTitle;
  final String? afterBody;
  final List<PushSlide> slides;
  final bool autoRotate;
  final int rotateSeconds;
  final int stars;
  final String? placeholder;
  final String? submitLabel;
  final String? eventName;
  final String? thanksTitle;
  final String? thanksBody;
  final List<PushProduct> products;
  final String? ctaLabel;
  final String? channelId;

  DateTime? get endsAt =>
      endsAtMillis == null ? null : DateTime.fromMillisecondsSinceEpoch(endsAtMillis!, isUtc: true);
}

/// Reading the `notify` data key off a push.
///
/// Nothing in here throws. A push arrives from a server this app does not
/// control, on an SDK that may be older than the campaign that sent it, and a
/// parser that failed on an unfamiliar field would turn a new template into
/// silence on every handset that has not updated.
abstract final class PushPayload {
  /// The data key the server puts the whole template under.
  static const dataKey = 'notify';

  /// The template in an FCM data map or an APNs `userInfo`, or null.
  ///
  /// Null is the ordinary case, not an error: a plain notification carries no
  /// `notify` key, and the app should treat it exactly as it always has.
  static RichPush? from(Map<dynamic, dynamic>? data) {
    final raw = data?[dataKey];
    if (raw is Map) return parse(raw);
    if (raw is String) return decode(raw);
    return null;
  }

  static RichPush? decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      return json is Map ? parse(json) : null;
    } catch (_) {
      return null;
    }
  }

  static RichPush? parse(Map<dynamic, dynamic> json) {
    final title = _string(json, 'title');
    final token = _string(json, 'token');
    if (title == null || token == null) return null;

    List<T> list<T>(String key, T? Function(Map<dynamic, dynamic>) map) {
      final value = json[key];
      if (value is! List) return const [];
      final out = <T>[];
      for (final item in value) {
        final mapped = item is Map ? map(item) : null;
        if (mapped != null) out.add(mapped);
      }
      return out;
    }

    return RichPush(
      version: _int(json['v']) ?? 1,
      kind: PushKind.from(json['kind']),
      title: title,
      body: _string(json, 'body') ?? '',
      token: token,
      url: _string(json, 'url'),
      image: _string(json, 'image'),
      icon: _string(json, 'icon'),
      summary: _string(json, 'summary'),
      actions: list('actions', (item) {
        final id = _string(item, 'id');
        if (id == null) return null;
        return PushAction(id: id, label: _string(item, 'label') ?? id, url: _string(item, 'url'));
      }),
      endsAtMillis: _int(json['endsAt']),
      afterTitle: _string(json, 'afterTitle'),
      afterBody: _string(json, 'afterBody'),
      slides: list('slides', (item) {
        final image = _string(item, 'imageUrl');
        if (image == null) return null;
        return PushSlide(imageUrl: image, caption: _string(item, 'caption'), url: _string(item, 'url'));
      }),
      autoRotate: json['autoRotate'] == true,
      rotateSeconds: _int(json['rotateSeconds']) ?? 4,
      stars: _int(json['stars']) ?? 5,
      placeholder: _string(json, 'placeholder'),
      submitLabel: _string(json, 'submitLabel'),
      eventName: _string(json, 'eventName'),
      thanksTitle: _string(json, 'thanksTitle'),
      thanksBody: _string(json, 'thanksBody'),
      products: list('products', (item) {
        final id = _string(item, 'id');
        if (id == null) return null;
        return PushProduct(
          id: id,
          title: _string(item, 'title'),
          price: _string(item, 'price'),
          imageUrl: _string(item, 'imageUrl'),
          url: _string(item, 'url'),
        );
      }),
      ctaLabel: _string(json, 'ctaLabel'),
      channelId: _string(json, 'channelId'),
    );
  }

  static String? _string(Map<dynamic, dynamic> json, String key) {
    final value = json[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  static int? _int(Object? value) => switch (value) {
        final int v => v,
        final double v when v.isFinite => v.round(),
        final String v => int.tryParse(v),
        _ => null,
      };
}

/// What a tap on a notification meant, read back off its action identifier.
sealed class PushResponse {
  const PushResponse();
}

class PushOpenResponse extends PushResponse {
  const PushOpenResponse();
  @override
  bool operator ==(Object other) => other is PushOpenResponse;
  @override
  int get hashCode => 0;
}

class PushActionResponse extends PushResponse {
  const PushActionResponse(this.id);
  final String id;
  @override
  bool operator ==(Object other) => other is PushActionResponse && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

class PushRatingResponse extends PushResponse {
  const PushRatingResponse(this.stars);
  final int stars;
  @override
  bool operator ==(Object other) => other is PushRatingResponse && other.stars == stars;
  @override
  int get hashCode => stars;
}

class PushReplyResponse extends PushResponse {
  const PushReplyResponse(this.text);
  final String text;
  @override
  bool operator ==(Object other) => other is PushReplyResponse && other.text == text;
  @override
  int get hashCode => text.hashCode;
}

/// A button iOS should show for a notification.
class PushButton {
  const PushButton({required this.id, required this.label, this.input = false});
  final String id;
  final String label;

  /// True for the one button that opens a text field.
  final bool input;
}

abstract final class PushRules {
  /// `UNNotificationDefaultActionIdentifier`, spelled out.
  static const defaultActionIdentifier = 'com.apple.UNNotificationDefaultActionIdentifier';

  /// Stars are clamped rather than trusted: a payload is not a promise.
  static int starCount(int raw) => raw < 3 ? 3 : (raw > 5 ? 5 : raw);

  /// Has the countdown finished, by the handset's own clock?
  ///
  /// The only clock the person can see. A phone whose time is wrong shows a
  /// wrong countdown, which beats one that disagrees with the lock screen.
  static bool timerExpired(int? endsAtMillis, int nowMillis) =>
      endsAtMillis != null && nowMillis >= endsAtMillis;

  /// Title and body once the countdown is done, falling back to the originals.
  static (String, String) expiredText(RichPush push) =>
      (push.afterTitle ?? push.title, push.afterBody ?? push.body);

  /// Where a carousel goes when the reader presses an arrow. Wraps, because a
  /// tray notification has no scrollbar to say the end has been reached.
  static int nextSlide(int current, int count, {required bool forward}) {
    if (count <= 0) return 0;
    final step = forward ? 1 : -1;
    return ((current + step) % count + count) % count;
  }

  /// A notification id that is stable for one message and different between two.
  ///
  /// Java's `String.hashCode`, so the id Dart computes is the id the Android
  /// side draws under: a pulled copy and a late FCM copy replace each other.
  static int notificationId(String token) {
    var hash = 0;
    for (final unit in token.codeUnits) {
      hash = (31 * hash + unit) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }

  /// Does this template need the SDK's own layout rather than the system's?
  static bool needsCustomLayout(PushKind kind) =>
      kind == PushKind.carousel || kind == PushKind.rating || kind == PushKind.product;

  /// The pictures worth fetching before an Android notification is posted.
  ///
  /// Only the visible slide, and at most [max]: the reader is waiting, and
  /// six product downloads would keep the tray empty until all six finish.
  static List<String> imagesToFetch(RichPush push, int slideIndex, {int max = 3}) {
    final out = <String>[];
    void add(String? url) {
      if (url == null || url.trim().isEmpty || out.contains(url) || out.length >= max) return;
      out.add(url);
    }

    add(push.icon);
    switch (push.kind) {
      case PushKind.bigPicture:
        add(push.image);
      case PushKind.carousel:
        if (slideIndex >= 0 && slideIndex < push.slides.length) add(push.slides[slideIndex].imageUrl);
      case PushKind.product:
        for (final product in push.products.take(max)) {
          add(product.imageUrl);
        }
      default:
        add(push.image);
    }
    return out;
  }

  /// Which link a tap should follow: the most specific one wins.
  ///
  /// A button's own link beats a carousel slide's, which beats the
  /// notification's. Sending somebody who pressed "Track my parcel" to the
  /// campaign's landing page is the most annoying thing a notification can do.
  static String? linkFor(RichPush push, {String? actionId, int slideIndex = 0}) {
    if (actionId != null) {
      for (final action in push.actions) {
        if (action.id == actionId) return action.url ?? push.url;
      }
    }
    if (push.kind == PushKind.carousel && slideIndex >= 0 && slideIndex < push.slides.length) {
      final slideUrl = push.slides[slideIndex].url;
      if (slideUrl != null) return slideUrl;
    }
    return push.url;
  }

  /// The one picture an iOS notification service extension attaches.
  static String? attachmentUrl(RichPush push) => switch (push.kind) {
        PushKind.bigPicture => push.image,
        PushKind.carousel => push.slides.isNotEmpty ? push.slides.first.imageUrl : push.image,
        PushKind.product =>
          push.products.isNotEmpty && push.products.first.imageUrl != null ? push.products.first.imageUrl : push.image,
        _ => push.image,
      };

  /// The iOS category this notification's buttons are registered under.
  /// Named from the token, so two campaigns arriving at once keep their own.
  static String categoryId(RichPush push) {
    final token = push.token.length > 16 ? push.token.substring(0, 16) : push.token;
    return 'notify.${push.kind.wire}.$token';
  }

  /// The buttons iOS should show. A rating is one button per star.
  static List<PushButton> buttons(RichPush push) {
    final fromActions = [
      for (final action in push.actions) PushButton(id: 'action:${action.id}', label: action.label),
    ];
    return switch (push.kind) {
      PushKind.rating => [
          for (var n = 1; n <= starCount(push.stars); n++) PushButton(id: 'rating:$n', label: '★' * n),
        ],
      PushKind.input => [
          PushButton(id: 'reply', label: push.submitLabel ?? 'Send', input: true),
          ...fromActions,
        ],
      _ => fromActions,
    };
  }

  /// What a tapped button meant. Anything unrecognised is a plain tap.
  static PushResponse response(String? actionId, {String? text}) {
    final id = actionId ?? defaultActionIdentifier;
    if (id == defaultActionIdentifier) return const PushOpenResponse();
    if (id.startsWith('rating:')) return PushRatingResponse(int.tryParse(id.substring(7)) ?? 0);
    if (id == 'reply') return PushReplyResponse(text ?? '');
    if (id.startsWith('action:')) return PushActionResponse(id.substring(7));
    return const PushOpenResponse();
  }
}
