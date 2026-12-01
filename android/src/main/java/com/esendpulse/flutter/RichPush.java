package com.esendpulse.flutter;

import java.util.Collections;
import java.util.List;

/**
 * The rich-push payload as the handset holds it: see core/push-template.ts and
 * lib/src/push_rules.dart. Plain Java with no org.json, so the rules that read
 * it run as JVM unit tests.
 */
final class RichPush {
    static final String BASIC = "basic";
    static final String BIG_PICTURE = "big_picture";
    static final String CAROUSEL = "carousel";
    static final String TIMER = "timer";
    static final String RATING = "rating";
    static final String INPUT = "input";
    static final String PRODUCT = "product";

    static final class Action {
        final String id;
        final String label;
        final String url;

        Action(String id, String label, String url) {
            this.id = id;
            this.label = label;
            this.url = url;
        }
    }

    static final class Slide {
        final String imageUrl;
        final String caption;
        final String url;

        Slide(String imageUrl, String caption, String url) {
            this.imageUrl = imageUrl;
            this.caption = caption;
            this.url = url;
        }
    }

    static final class Product {
        final String id;
        final String title;
        final String price;
        final String imageUrl;
        final String url;

        Product(String id, String title, String price, String imageUrl, String url) {
            this.id = id;
            this.title = title;
            this.price = price;
            this.imageUrl = imageUrl;
            this.url = url;
        }
    }

    String kind = BASIC;
    String title = "";
    String body = "";
    String token = "";
    String url;
    String image;
    String icon;
    String summary;
    List<Action> actions = Collections.emptyList();
    Long endsAt;
    String afterTitle;
    String afterBody;
    List<Slide> slides = Collections.emptyList();
    int stars = 5;
    String placeholder;
    String submitLabel;
    String eventName;
    String thanksTitle;
    String thanksBody;
    List<Product> products = Collections.emptyList();
    String channelId;

    /** The JSON it was read from, handed through intents unchanged. */
    String raw = "{}";
}
