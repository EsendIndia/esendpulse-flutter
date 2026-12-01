package com.esendpulse.flutter;

import android.app.RemoteInput;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;

/**
 * The controls on a rich notification that must not open the app: carousel
 * arrows, stars and the reply field. Each is recorded and the notification
 * redrawn here, with no Dart running. Reports go to POST /t/p against the
 * delivery's own token, so a rating lands on the campaign that asked for it.
 */
public class EsendPulsePushReceiver extends BroadcastReceiver {
    static final String ACTION_SLIDE = "com.esendpulse.flutter.action.SLIDE";
    static final String ACTION_RATE = "com.esendpulse.flutter.action.RATE";
    static final String ACTION_REPLY = "com.esendpulse.flutter.action.REPLY";

    @Override
    public void onReceive(Context context, Intent intent) {
        RichPush push = PushPayload.decode(intent.getStringExtra(EsendPulsePush.EXTRA_PUSH));
        if (push == null || intent.getAction() == null) return;
        int slide = intent.getIntExtra(EsendPulsePush.EXTRA_SLIDE, 0);

        switch (intent.getAction()) {
            case ACTION_SLIDE:
                // Not reported: navigation inside a notification is not
                // engagement with the message.
                EsendPulsePush.repost(context, push, slide, 0);
                break;
            case ACTION_RATE:
                int stars = intent.getIntExtra(EsendPulsePush.EXTRA_RATING, 0);
                Net.report(context, push.token, "rating", String.valueOf(stars), push.eventName);
                // The notification stays and says thank you: a tap that makes
                // something vanish leaves people unsure it registered.
                EsendPulsePush.repost(context, push, slide, stars);
                break;
            case ACTION_REPLY:
                Bundle results = RemoteInput.getResultsFromIntent(intent);
                CharSequence typed = results == null ? null : results.getCharSequence(EsendPulsePush.KEY_REPLY);
                Net.report(context, push.token, "reply", typed == null ? "" : typed.toString(), push.eventName);
                EsendPulsePush.showThanks(context, push);
                break;
            default:
                break;
        }
    }
}
