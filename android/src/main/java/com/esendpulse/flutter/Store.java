package com.esendpulse.flutter;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * What a cold process needs to know: where to report, which key to pull with,
 * who is signed in, the notification icon, and which pushes were already drawn.
 *
 * The Dart side owns the real state. This is the copy the receiver and the
 * pull job read when the system starts the app for them and no Dart is running.
 */
final class Store {
    private static final String HOST = "host";
    private static final String KEY = "key";
    private static final String ICON = "smallIcon";
    private static final String ANONYMOUS_ID = "anonymousId";
    private static final String EXTERNAL_ID = "externalId";
    private static final String PULL = "pullNotifications";
    private static final String SHOWN = "shownPushes";

    private final SharedPreferences prefs;

    Store(Context context) {
        prefs = context.getApplicationContext().getSharedPreferences("com.esendpulse.flutter", Context.MODE_PRIVATE);
    }

    String host() { return prefs.getString(HOST, null); }
    String key() { return prefs.getString(KEY, null); }
    String smallIcon() { return prefs.getString(ICON, null); }
    String anonymousId() { return prefs.getString(ANONYMOUS_ID, null); }
    String externalId() { return prefs.getString(EXTERNAL_ID, null); }
    boolean pullNotifications() { return prefs.getBoolean(PULL, false); }

    void configure(String host, String key, String smallIcon, boolean pull) {
        prefs.edit()
                .putString(HOST, host)
                .putString(KEY, key)
                .putString(ICON, smallIcon)
                .putBoolean(PULL, pull)
                .apply();
    }

    void identity(String anonymousId, String externalId) {
        prefs.edit().putString(ANONYMOUS_ID, anonymousId).putString(EXTERNAL_ID, externalId).apply();
    }

    /**
     * Tracking tokens of the notifications this handset drew, over FCM or from
     * a pull, so a pull never draws a second copy. The last two hundred is a
     * fortnight of the busiest campaign imaginable.
     */
    synchronized boolean hasShownPush(String token) {
        return shown().contains(token);
    }

    synchronized void markPushShown(String token) {
        List<String> all = shown();
        all.remove(token);
        all.add(token);
        while (all.size() > 200) all.remove(0);
        StringBuilder joined = new StringBuilder();
        for (String t : all) {
            if (joined.length() > 0) joined.append('\n');
            joined.append(t);
        }
        prefs.edit().putString(SHOWN, joined.toString()).apply();
    }

    private List<String> shown() {
        String raw = prefs.getString(SHOWN, "");
        List<String> out = new ArrayList<>();
        for (String t : Arrays.asList(raw.split("\n"))) {
            if (!t.isEmpty()) out.add(t);
        }
        return out;
    }
}
