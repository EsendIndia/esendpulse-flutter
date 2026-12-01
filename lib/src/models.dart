import 'inapp_rules.dart';

/// The wire shapes, exactly as `/v1` speaks them.
///
/// Read by hand: an unreadable field becomes a sensible default rather than
/// an exception, because one odd card must not cost somebody the whole tray.

String? _str(Map<dynamic, dynamic> json, String key) {
  final value = json[key];
  return value is String && value.isNotEmpty ? value : null;
}

int _int(Map<dynamic, dynamic> json, String key, int fallback) {
  final value = json[key];
  return value is num ? value.toInt() : fallback;
}

/// An unreadable timestamp becomes "now": a card with a slightly wrong age
/// still belongs in the tray.
DateTime _date(Object? raw) => (raw is String ? DateTime.tryParse(raw) : null) ?? DateTime.now().toUtc();

List<Map<dynamic, dynamic>> _maps(Object? raw) => raw is List ? raw.whereType<Map>().toList() : const [];

/// A card in somebody's tray.
class InboxMessage {
  const InboxMessage({
    required this.id,
    required this.title,
    required this.body,
    required this.createdAt,
    required this.read,
    this.url,
    this.imageUrl,
    this.category,
    this.layout = InboxLayout.card,
    this.slides = const [],
    this.cta,
  });

  final String id;
  final String title;
  final String body;
  final String? url;
  final String? imageUrl;

  /// Which tab it belongs under. Null means it only appears under "All".
  final String? category;

  /// A carousel shows this card as its first slide, then [slides].
  final InboxLayout layout;
  final List<InboxSlide> slides;

  /// A button under the card: opens a link, or copies a code.
  final InboxCta? cta;
  final DateTime createdAt;
  final bool read;

  InboxMessage copyWith({bool? read}) => InboxMessage(
        id: id,
        title: title,
        body: body,
        createdAt: createdAt,
        read: read ?? this.read,
        url: url,
        imageUrl: imageUrl,
        category: category,
        layout: layout,
        slides: slides,
        cta: cta,
      );

  static InboxMessage fromJson(Map<dynamic, dynamic> json) {
    final cta = json['cta'];
    return InboxMessage(
      id: _str(json, 'id') ?? '',
      title: _str(json, 'title') ?? '',
      body: _str(json, 'body') ?? '',
      url: _str(json, 'url'),
      imageUrl: _str(json, 'image_url'),
      category: _str(json, 'category'),
      layout: json['layout'] == 'carousel' ? InboxLayout.carousel : InboxLayout.card,
      slides: _maps(json['slides']).map(InboxSlide.fromJson).toList(),
      cta: cta is Map ? InboxCta.fromJson(cta) : null,
      createdAt: _date(json['created_at']),
      read: json['read'] == true,
    );
  }
}

enum InboxLayout { card, carousel }

class InboxSlide {
  const InboxSlide({required this.title, required this.body, this.imageUrl, this.url});
  final String title;
  final String body;
  final String? imageUrl;
  final String? url;

  static InboxSlide fromJson(Map<dynamic, dynamic> json) => InboxSlide(
        title: _str(json, 'title') ?? '',
        body: _str(json, 'body') ?? '',
        imageUrl: _str(json, 'image_url'),
        url: _str(json, 'url'),
      );
}

enum InboxCtaKind { open, copy }

class InboxCta {
  const InboxCta({required this.kind, required this.label, required this.value});
  final InboxCtaKind kind;
  final String label;

  /// A link for [InboxCtaKind.open], the code for [InboxCtaKind.copy].
  final String value;

  static InboxCta fromJson(Map<dynamic, dynamic> json) => InboxCta(
        kind: json['kind'] == 'copy' ? InboxCtaKind.copy : InboxCtaKind.open,
        label: _str(json, 'label') ?? '',
        value: _str(json, 'value') ?? '',
      );
}

class InboxPage {
  const InboxPage({required this.messages, required this.unread, this.unreadByCategory = const {}});

  final List<InboxMessage> messages;

  /// Counted by the server over the whole tray, not this page or tab: a badge
  /// that undercounts teaches people to ignore it.
  final int unread;
  final Map<String, int> unreadByCategory;

  static InboxPage fromJson(Map<dynamic, dynamic> json) {
    final byCategory = json['unread_by_category'];
    return InboxPage(
      messages: _maps(json['messages']).map(InboxMessage.fromJson).toList(),
      unread: _int(json, 'unread', 0),
      unreadByCategory: {
        if (byCategory is Map)
          for (final entry in byCategory.entries)
            if (entry.key is String && entry.value is num) entry.key as String: (entry.value as num).toInt(),
      },
    );
  }
}

/// One tab across the top of the inbox, as the dashboard defines it.
class InboxCategory {
  const InboxCategory({required this.key, required this.name});
  final String key;
  final String name;
}

/// A message waiting to be shown inside the app.
class InAppMessage {
  const InAppMessage({
    required this.id,
    required this.layout,
    required this.headline,
    required this.body,
    required this.dismissible,
    required this.trigger,
    required this.frequency,
    this.html,
    this.imageUrl,
    this.videoUrl,
    this.corner,
    this.ctaLabel,
    this.ctaUrl,
    this.priority = 0,
  });

  final String id;
  final InAppLayout layout;
  final String headline;
  final String body;

  /// Only for [InAppLayout.customHtml].
  final String? html;
  final String? imageUrl;

  /// Only for [InAppLayout.pip]: the https MP4/WebM that plays in the corner.
  final String? videoUrl;

  /// For [InAppLayout.pip]: bottom_right (default), bottom_left, top_right, top_left.
  final String? corner;
  final String? ctaLabel;

  /// Usually a deep link into a router this SDK has never heard of.
  final String? ctaUrl;
  final bool dismissible;
  final InAppTriggerConfig trigger;
  final InAppFrequency frequency;
  final int priority;

  static InAppMessage fromJson(Map<dynamic, dynamic> json) {
    // The trigger and frequency columns are written by the dashboard in
    // TypeScript, so their keys are camelCase while every key around them is
    // snake_case.
    final trigger = json['trigger'];
    final frequency = json['frequency'];
    return InAppMessage(
      id: _str(json, 'id') ?? '',
      // An unknown layout is a newer dashboard talking to an older app. The
      // words are still worth showing, so it falls back to a dialog.
      layout: InAppLayout.fromWire(json['layout']) ?? InAppLayout.modal,
      headline: _str(json, 'headline') ?? '',
      body: _str(json, 'body') ?? '',
      html: _str(json, 'html'),
      imageUrl: _str(json, 'image_url'),
      videoUrl: _str(json, 'video_url'),
      corner: _str(json, 'corner'),
      ctaLabel: _str(json, 'cta_label'),
      ctaUrl: _str(json, 'cta_url'),
      dismissible: json['dismissible'] != false,
      priority: _int(json, 'priority', 0),
      trigger: normalizeInAppTrigger(
        trigger is Map
            ? InAppTriggerConfig(
                kind: InAppTrigger.fromWire(trigger['kind']) ?? InAppTrigger.appLaunch,
                eventName: _str(trigger, 'eventName'),
                screenName: _str(trigger, 'screenName'),
                delaySeconds: _int(trigger, 'delaySeconds', 0),
              )
            : null,
      ),
      frequency: normalizeInAppFrequency(
        frequency is Map
            ? InAppFrequency(
                perSession: _int(frequency, 'perSession', InAppLimits.perSession.fallback),
                perDay: _int(frequency, 'perDay', InAppLimits.perDay.fallback),
                lifetime: _int(frequency, 'lifetime', InAppLimits.lifetime.fallback),
              )
            : null,
      ),
    );
  }
}

enum NativeLayout { banner, card, carousel }

/// What fills one of the app's own containers, best first.
class NativeUnit {
  const NativeUnit({
    required this.id,
    required this.layout,
    required this.priority,
    required this.items,
    required this.createdAt,
  });

  final String id;
  final NativeLayout layout;

  /// 1 is the top of the slot.
  final int priority;
  final List<NativeItem> items;
  final DateTime createdAt;

  static NativeUnit fromJson(Map<dynamic, dynamic> json) => NativeUnit(
        id: _str(json, 'id') ?? '',
        layout: switch (json['layout']) {
          'banner' => NativeLayout.banner,
          'carousel' => NativeLayout.carousel,
          _ => NativeLayout.card,
        },
        priority: _int(json, 'priority', 5),
        items: _maps(json['items']).map(NativeItem.fromJson).toList(),
        createdAt: _date(json['created_at']),
      );
}

class NativeItem {
  const NativeItem({required this.title, required this.body, this.imageUrl, this.ctaLabel, this.ctaUrl});
  final String title;
  final String body;
  final String? imageUrl;
  final String? ctaLabel;
  final String? ctaUrl;

  static NativeItem fromJson(Map<dynamic, dynamic> json) => NativeItem(
        title: _str(json, 'title') ?? '',
        body: _str(json, 'body') ?? '',
        imageUrl: _str(json, 'image_url'),
        ctaLabel: _str(json, 'cta_label'),
        ctaUrl: _str(json, 'cta_url'),
      );
}

/// One of the project's subscription groups, and where this person stands.
class SubscriptionGroup {
  const SubscriptionGroup({
    required this.id,
    required this.name,
    required this.kind,
    required this.subscribed,
    required this.chosen,
    required this.manageable,
    this.description,
  });

  final String id;
  final String name;
  final String? description;

  /// `marketing` or `transactional` as the dashboard set it.
  final String kind;

  /// The answer, whether or not they gave it.
  final bool subscribed;

  /// Whether they gave it. A default is not a choice, and a preference screen
  /// that showed one as a choice would be putting words in their mouth.
  final bool chosen;

  /// False for transactional groups, which a person cannot opt out of.
  final bool manageable;

  static SubscriptionGroup fromJson(Map<dynamic, dynamic> json) => SubscriptionGroup(
        id: _str(json, 'id') ?? '',
        name: _str(json, 'name') ?? '',
        description: _str(json, 'description'),
        kind: _str(json, 'kind') ?? '',
        subscribed: json['subscribed'] == true,
        chosen: json['chosen'] == true,
        manageable: json['manageable'] != false,
      );
}

class SubscriptionUpdate {
  const SubscriptionUpdate({required this.updated, this.ignored = const []});

  final int updated;

  /// Groups that were not changed: unknown ids, or transactional ones.
  final List<String> ignored;
}
