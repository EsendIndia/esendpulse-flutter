package com.esendpulse.flutter;

import java.util.ArrayList;
import java.util.List;

/**
 * The rich-push decisions the drawing code needs while the app may not be
 * running: a Java copy of the matching rules in lib/src/push_rules.dart, held
 * to the same cases by PushRulesTest.
 */
final class PushRules {
    private PushRules() {}

    /** Stable for one message, different between two; the same number Dart computes. */
    static int notificationId(String token) {
        return token.hashCode() & 0x7fffffff;
    }

    /** Where a carousel goes on an arrow. Wraps: a tray has no scrollbar to show the end. */
    static int nextSlide(int current, int count, boolean forward) {
        if (count <= 0) return 0;
        int step = forward ? 1 : -1;
        return ((current + step) % count + count) % count;
    }

    /** Has the countdown finished, by the handset's own clock? */
    static boolean timerExpired(Long endsAt, long now) {
        return endsAt != null && now >= endsAt;
    }

    static boolean needsCustomLayout(String kind) {
        return RichPush.CAROUSEL.equals(kind) || RichPush.RATING.equals(kind) || RichPush.PRODUCT.equals(kind);
    }

    /** Stars are clamped rather than trusted: a payload is not a promise. */
    static int starCount(int raw) {
        return Math.max(3, Math.min(5, raw));
    }

    /** The pictures worth fetching before posting: the icon and only what is visible. */
    static List<String> imagesToFetch(RichPush push, int slideIndex, int max) {
        List<String> out = new ArrayList<>();
        add(out, push.icon, max);
        if (RichPush.BIG_PICTURE.equals(push.kind)) {
            add(out, push.image, max);
        } else if (RichPush.CAROUSEL.equals(push.kind)) {
            if (slideIndex >= 0 && slideIndex < push.slides.size()) add(out, push.slides.get(slideIndex).imageUrl, max);
        } else if (RichPush.PRODUCT.equals(push.kind)) {
            for (int i = 0; i < Math.min(max, push.products.size()); i++) add(out, push.products.get(i).imageUrl, max);
        } else {
            add(out, push.image, max);
        }
        return out;
    }

    private static void add(List<String> out, String url, int max) {
        if (url == null || url.trim().isEmpty() || out.contains(url) || out.size() >= max) return;
        out.add(url);
    }

    /** The most specific link: a button's, then a carousel slide's, then the notification's. */
    static String linkFor(RichPush push, String actionId, int slideIndex) {
        if (actionId != null) {
            for (RichPush.Action action : push.actions) {
                if (action.id.equals(actionId)) return action.url != null ? action.url : push.url;
            }
        }
        if (RichPush.CAROUSEL.equals(push.kind) && slideIndex >= 0 && slideIndex < push.slides.size()) {
            String slideUrl = push.slides.get(slideIndex).url;
            if (slideUrl != null) return slideUrl;
        }
        return push.url;
    }
}
