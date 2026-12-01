package com.esendpulse.flutter;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Build;
import android.view.View;
import android.widget.RemoteViews;

import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Drawing a rich notification: a port of the Android SDK's EsendPulsePush,
 * written for minSdk 21.
 *
 * Android renders a notification in the system UI from RemoteViews and
 * bitmaps that must be in hand before it is posted, so every picture is
 * fetched first on a background thread, and only the visible carousel slide.
 *
 * Taps that open the app are activity intents to the app's own launch
 * activity, not broadcasts: since Android 12 a receiver may not start an
 * activity from a notification tap. The plugin picks them up from there.
 */
final class EsendPulsePush {
    private EsendPulsePush() {}

    static final String DEFAULT_CHANNEL_ID = "esendpulse_default";
    static final String ACTION_OPEN = "com.esendpulse.flutter.action.OPEN";
    static final String EXTRA_PUSH = "com.esendpulse.flutter.PUSH";
    static final String EXTRA_ACTION = "com.esendpulse.flutter.ACTION";
    static final String EXTRA_SLIDE = "com.esendpulse.flutter.SLIDE";
    static final String EXTRA_URL = "com.esendpulse.flutter.URL";
    static final String EXTRA_RATING = "com.esendpulse.flutter.RATING";
    static final String KEY_REPLY = "com.esendpulse.flutter.REPLY";

    private static final ExecutorService work = Executors.newSingleThreadExecutor();

    /** Draw it off the calling thread. False when the payload is not ours. */
    static boolean show(Context context, String raw) {
        final RichPush push = PushPayload.decode(raw);
        if (push == null) return false;
        final Context app = context.getApplicationContext();
        work.execute(new Runnable() {
            @Override
            public void run() {
                post(app, push, 0, 0, true);
            }
        });
        return true;
    }

    /** Re-post the same notification in a new state: a swiped carousel, a tapped star. */
    static void repost(Context context, final RichPush push, final int slide, final int rated) {
        final Context app = context.getApplicationContext();
        work.execute(new Runnable() {
            @Override
            public void run() {
                post(app, push, slide, rated, false);
            }
        });
    }

    /** Blocking: the pull job draws on its own thread and waits for it. */
    static void post(Context context, RichPush push, int slide, int rated, boolean firstDraw) {
        NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (manager == null) return;
        String channelId = ensureChannel(manager, push);
        // Remembered before drawing, so a pull that races this never draws twice.
        if (firstDraw) new Store(context).markPushShown(push.token);

        boolean expired = PushRules.timerExpired(push.endsAt, System.currentTimeMillis());
        String title = push.title;
        String body = push.body;
        if (expired) {
            if (push.afterTitle != null) title = push.afterTitle;
            if (push.afterBody != null) body = push.afterBody;
        } else if (rated > 0) {
            if (push.thanksTitle != null) title = push.thanksTitle;
            if (push.thanksBody != null) body = push.thanksBody;
        }

        Map<String, Bitmap> images = new HashMap<>();
        for (String url : PushRules.imagesToFetch(push, slide, 3)) {
            Bitmap bitmap = fetchBitmap(url);
            if (bitmap != null) images.put(url, bitmap);
        }

        Notification.Builder builder = builder(context, channelId)
                .setSmallIcon(smallIcon(context))
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true);
        PendingIntent open = openIntent(context, push, slide, null, null);
        if (open != null) builder.setContentIntent(open);
        if (push.summary != null) builder.setSubText(push.summary);
        if (push.icon != null && images.containsKey(push.icon)) builder.setLargeIcon(images.get(push.icon));

        RemoteViews expanded = null;
        boolean finished = rated > 0 || expired;
        if (finished) {
            // A rating given and a countdown run out are both "this notification
            // is finished": the controls come off and its last words stay.
            builder.setStyle(new Notification.BigTextStyle().bigText(body));
        } else if (RichPush.BIG_PICTURE.equals(push.kind)) {
            Bitmap picture = push.image == null ? null : images.get(push.image);
            builder.setStyle(picture != null
                    ? new Notification.BigPictureStyle().bigPicture(picture)
                    : new Notification.BigTextStyle().bigText(body));
        } else if (RichPush.TIMER.equals(push.kind) && push.endsAt != null && Build.VERSION.SDK_INT >= 24) {
            // The framework's own countdown ticks in the tray with no process alive.
            builder.setWhen(push.endsAt).setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true);
        } else if (RichPush.INPUT.equals(push.kind)) {
            builder.setStyle(new Notification.BigTextStyle().bigText(body));
            builder.addAction(replyAction(context, push));
        } else if (RichPush.CAROUSEL.equals(push.kind) && !push.slides.isEmpty()) {
            expanded = carouselViews(context, push, slide, images, title, body);
        } else if (RichPush.RATING.equals(push.kind)) {
            expanded = ratingViews(context, push, title, body);
        } else if (RichPush.PRODUCT.equals(push.kind) && !push.products.isEmpty()) {
            expanded = productViews(context, push, images, title);
        } else {
            builder.setStyle(new Notification.BigTextStyle().bigText(body));
        }

        if (expanded != null && Build.VERSION.SDK_INT >= 24) {
            builder.setStyle(new Notification.DecoratedCustomViewStyle());
            builder.setCustomBigContentView(expanded);
        }

        // Buttons last, under whatever style was chosen, and gone once answered.
        if (!finished) {
            for (int i = 0; i < Math.min(3, push.actions.size()); i++) {
                RichPush.Action action = push.actions.get(i);
                PendingIntent pi = openIntent(context, push, slide, action.id, null);
                if (pi != null) builder.addAction(action(action.label, pi));
            }
        }

        Notification notification = builder.build();
        if (expanded != null && Build.VERSION.SDK_INT < 24) setBigContentView(notification, expanded);
        manager.notify(PushRules.notificationId(push.token), notification);

        // The one signal nobody else can give: this handset drew it. Only on
        // the first draw, or one swiped carousel would count as five deliveries.
        if (firstDraw) Net.report(context, push.token, "impression", null, null);
    }

    static void cancel(Context context, RichPush push) {
        NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (manager != null) manager.cancel(PushRules.notificationId(push.token));
    }

    /** A one-line notification saying the reply arrived, posted under the same id. */
    static void showThanks(Context context, RichPush push) {
        NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (manager == null) return;
        if (push.thanksTitle == null) {
            manager.cancel(PushRules.notificationId(push.token));
            return;
        }
        Notification notification = builder(context, ensureChannel(manager, push))
                .setSmallIcon(smallIcon(context))
                .setContentTitle(push.thanksTitle)
                .setContentText(push.thanksBody != null ? push.thanksBody : "")
                .setAutoCancel(true)
                .build();
        manager.notify(PushRules.notificationId(push.token), notification);
    }

    // ---- layouts ----------------------------------------------------------

    private static RemoteViews carouselViews(Context context, RichPush push, int slide, Map<String, Bitmap> images,
                                             String title, String body) {
        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.esendpulse_carousel);
        views.setTextViewText(R.id.esendpulse_carousel_title, title);
        views.setTextViewText(R.id.esendpulse_carousel_body, body);
        RichPush.Slide current = slide >= 0 && slide < push.slides.size() ? push.slides.get(slide) : push.slides.get(0);
        views.setTextViewText(R.id.esendpulse_carousel_caption, current.caption != null ? current.caption : "");
        Bitmap bitmap = images.get(current.imageUrl);
        if (bitmap != null) views.setImageViewBitmap(R.id.esendpulse_carousel_image, bitmap);
        PendingIntent open = openIntent(context, push, slide, null, null);
        if (open != null) views.setOnClickPendingIntent(R.id.esendpulse_carousel_image, open);
        int count = push.slides.size();
        views.setOnClickPendingIntent(R.id.esendpulse_carousel_prev,
                receiverIntent(context, push, EsendPulsePushReceiver.ACTION_SLIDE, PushRules.nextSlide(slide, count, false), 0));
        views.setOnClickPendingIntent(R.id.esendpulse_carousel_next,
                receiverIntent(context, push, EsendPulsePushReceiver.ACTION_SLIDE, PushRules.nextSlide(slide, count, true), 0));
        return views;
    }

    private static RemoteViews ratingViews(Context context, RichPush push, String title, String body) {
        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.esendpulse_rating);
        views.setTextViewText(R.id.esendpulse_rating_title, title);
        views.setTextViewText(R.id.esendpulse_rating_body, body);
        int stars = PushRules.starCount(push.stars);
        int[] ids = {R.id.esendpulse_star_1, R.id.esendpulse_star_2, R.id.esendpulse_star_3,
                R.id.esendpulse_star_4, R.id.esendpulse_star_5};
        for (int i = 0; i < ids.length; i++) {
            if (i < stars) {
                views.setViewVisibility(ids[i], View.VISIBLE);
                views.setOnClickPendingIntent(ids[i],
                        receiverIntent(context, push, EsendPulsePushReceiver.ACTION_RATE, 0, i + 1));
            } else {
                views.setViewVisibility(ids[i], View.GONE);
            }
        }
        return views;
    }

    private static RemoteViews productViews(Context context, RichPush push, Map<String, Bitmap> images, String title) {
        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.esendpulse_products);
        views.setTextViewText(R.id.esendpulse_products_title, title);
        int[][] slots = {
                {R.id.esendpulse_product_1, R.id.esendpulse_product_image_1, R.id.esendpulse_product_title_1, R.id.esendpulse_product_price_1},
                {R.id.esendpulse_product_2, R.id.esendpulse_product_image_2, R.id.esendpulse_product_title_2, R.id.esendpulse_product_price_2},
                {R.id.esendpulse_product_3, R.id.esendpulse_product_image_3, R.id.esendpulse_product_title_3, R.id.esendpulse_product_price_3},
        };
        for (int i = 0; i < slots.length; i++) {
            int[] slot = slots[i];
            if (i >= push.products.size()) {
                views.setViewVisibility(slot[0], View.GONE);
                continue;
            }
            RichPush.Product product = push.products.get(i);
            views.setViewVisibility(slot[0], View.VISIBLE);
            views.setTextViewText(slot[2], product.title != null ? product.title : product.id);
            views.setTextViewText(slot[3], product.price != null ? product.price : "");
            Bitmap bitmap = product.imageUrl == null ? null : images.get(product.imageUrl);
            if (bitmap != null) views.setImageViewBitmap(slot[1], bitmap);
            // Each product is its own tap target: three things that all open
            // the same page are three times as annoying as one link.
            PendingIntent open = openIntent(context, push, 0, null, product.url != null ? product.url : push.url);
            if (open != null) views.setOnClickPendingIntent(slot[0], open);
        }
        return views;
    }

    private static Notification.Action replyAction(Context context, RichPush push) {
        RemoteInput input = new RemoteInput.Builder(KEY_REPLY)
                .setLabel(push.placeholder != null ? push.placeholder : "Reply")
                .build();
        PendingIntent pi = receiverIntent(context, push, EsendPulsePushReceiver.ACTION_REPLY, 0, 0);
        @SuppressWarnings("deprecation")
        Notification.Action.Builder action = new Notification.Action.Builder(
                0, push.submitLabel != null ? push.submitLabel : "Send", pi);
        return action.addRemoteInput(input).build();
    }

    @SuppressWarnings("deprecation")
    private static Notification.Action action(String label, PendingIntent intent) {
        return new Notification.Action.Builder(0, label, intent).build();
    }

    @SuppressWarnings("deprecation")
    private static void setBigContentView(Notification notification, RemoteViews views) {
        notification.bigContentView = views;
    }

    // ---- intents ------------------------------------------------------------

    /**
     * Every pending intent needs its own request code: two that differ only in
     * their extras are the same pending intent to Android.
     */
    private static int requestCode(String token, String suffix) {
        return (token + suffix).hashCode() & 0x7fffffff;
    }

    private static int flags(boolean mutable) {
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (mutable && Build.VERSION.SDK_INT >= 31) flags |= PendingIntent.FLAG_MUTABLE;
        if (!mutable && Build.VERSION.SDK_INT >= 23) flags |= PendingIntent.FLAG_IMMUTABLE;
        return flags;
    }

    /** Opens the app at its launch activity, carrying what was tapped. */
    private static PendingIntent openIntent(Context context, RichPush push, int slide, String actionId, String url) {
        Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (launch == null || launch.getComponent() == null) return null;
        // An action of our own rather than MAIN/LAUNCHER: an intent equal to
        // the task's root intent only brings the task forward, and the tap
        // would never reach the app.
        Intent intent = new Intent(ACTION_OPEN)
                .setComponent(launch.getComponent())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra(EXTRA_PUSH, push.raw)
                .putExtra(EXTRA_SLIDE, slide);
        if (actionId != null) intent.putExtra(EXTRA_ACTION, actionId);
        if (url != null) intent.putExtra(EXTRA_URL, url);
        String suffix = "open" + slide + (actionId != null ? actionId : "") + (url != null ? url : "");
        return PendingIntent.getActivity(context, requestCode(push.token, suffix), intent, flags(false));
    }

    private static PendingIntent receiverIntent(Context context, RichPush push, String action, int slide, int rating) {
        Intent intent = new Intent(context, EsendPulsePushReceiver.class)
                .setAction(action)
                .setPackage(context.getPackageName())
                .putExtra(EXTRA_PUSH, push.raw)
                .putExtra(EXTRA_SLIDE, slide)
                .putExtra(EXTRA_RATING, rating);
        boolean reply = EsendPulsePushReceiver.ACTION_REPLY.equals(action);
        // A reply carries the typed text back in the intent, which the system
        // can only write into a mutable one.
        return PendingIntent.getBroadcast(context, requestCode(push.token, action + slide + rating), intent, flags(reply));
    }

    // ---- plumbing -----------------------------------------------------------

    private static Notification.Builder builder(Context context, String channelId) {
        if (Build.VERSION.SDK_INT >= 26) return new Notification.Builder(context, channelId);
        @SuppressWarnings("deprecation")
        Notification.Builder legacy = new Notification.Builder(context);
        return legacy;
    }

    /**
     * The payload's channel when the app created it, ours otherwise. A channel
     * that does not exist on this handset would make Android drop the
     * notification without a word.
     */
    private static String ensureChannel(NotificationManager manager, RichPush push) {
        if (Build.VERSION.SDK_INT < 26) return push.channelId != null ? push.channelId : DEFAULT_CHANNEL_ID;
        if (push.channelId != null && manager.getNotificationChannel(push.channelId) != null) return push.channelId;
        if (manager.getNotificationChannel(DEFAULT_CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                    new NotificationChannel(DEFAULT_CHANNEL_ID, "Notifications", NotificationManager.IMPORTANCE_DEFAULT));
        }
        return DEFAULT_CHANNEL_ID;
    }

    /**
     * The icon the app named at start, else the one it gave Firebase in its
     * manifest, else a system one. Android refuses to post without one.
     */
    static int smallIcon(Context context) {
        String name = new Store(context).smallIcon();
        String pkg = context.getPackageName();
        int id = 0;
        if (name != null && !name.isEmpty()) {
            id = context.getResources().getIdentifier(name, "drawable", pkg);
            if (id == 0) id = context.getResources().getIdentifier(name, "mipmap", pkg);
        }
        if (id == 0) {
            try {
                ApplicationInfo info = context.getPackageManager().getApplicationInfo(pkg, PackageManager.GET_META_DATA);
                if (info.metaData != null) {
                    id = info.metaData.getInt("com.google.firebase.messaging.default_notification_icon", 0);
                }
            } catch (Exception ignored) {
                // Fall through to the system icon.
            }
        }
        return id != 0 ? id : android.R.drawable.ic_dialog_info;
    }

    private static Bitmap fetchBitmap(String url) {
        try {
            byte[] bytes = Net.bytes(url);
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
        } catch (Exception e) {
            // Every template reads acceptably without its picture.
            return null;
        }
    }
}
