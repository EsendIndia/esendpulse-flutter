package com.esendpulse.flutter;

import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.content.ComponentName;
import android.content.Context;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.HashMap;
import java.util.Map;

/**
 * Pull notifications: fetching the pushes this handset missed.
 *
 * Some Android builds (Xiaomi, Oppo, Vivo, Huawei among them) stop a
 * backgrounded app so thoroughly that an FCM message never wakes it, and the
 * notification is never drawn while the server believes it was sent. So the
 * SDK asks: on every return to the foreground and, when the app opts in, on a
 * periodic job. It draws what it has not drawn already (remembered by
 * tracking token, the same id a late FCM copy would replace) and tells the
 * server which, for the "Delivered by pull" count on the push page.
 */
final class PushPull {
    private PushPull() {}

    private static final int JOB_ID = 0x6E5F5002;

    static void schedule(Context context, int intervalMinutes) {
        JobScheduler scheduler = (JobScheduler) context.getSystemService(Context.JOB_SCHEDULER_SERVICE);
        if (scheduler == null) return;
        JobInfo job = new JobInfo.Builder(JOB_ID, new ComponentName(context, EsendPulsePullJobService.class))
                .setPeriodic(Math.max(15, intervalMinutes) * 60_000L)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .build();
        try {
            scheduler.schedule(job);
        } catch (Exception ignored) {
            // A refused schedule leaves the foreground pull, which still works.
        }
    }

    static void cancel(Context context) {
        JobScheduler scheduler = (JobScheduler) context.getSystemService(Context.JOB_SCHEDULER_SERVICE);
        if (scheduler != null) scheduler.cancel(JOB_ID);
    }

    /** Fetch, draw what is new, acknowledge. Blocking; returns how many were drawn. */
    static int pull(Context context) {
        Store store = new Store(context);
        String host = store.host();
        String key = store.key();
        String anonymousId = store.anonymousId();
        if (host == null || key == null || anonymousId == null) return 0;
        String externalId = store.externalId();
        try {
            Map<String, String> query = new HashMap<>();
            query.put("anonymous_id", anonymousId);
            if (externalId != null) query.put("external_id", externalId);
            JSONArray pushes = Net.get(host, key, "/v1/push/pending", query).optJSONArray("pushes");
            if (pushes == null) return 0;

            JSONArray drawn = new JSONArray();
            for (int i = 0; i < pushes.length(); i++) {
                JSONObject item = pushes.optJSONObject(i);
                if (item == null) continue;
                RichPush push = PushPayload.parse(item.optJSONObject("notify"));
                String id = PushPayload.string(item, "id");
                if (push == null || id == null || store.hasShownPush(push.token)) continue;
                EsendPulsePush.post(context, push, 0, 0, true);
                drawn.put(id);
            }
            if (drawn.length() > 0) {
                JSONObject body = new JSONObject().put("anonymous_id", anonymousId).put("ids", drawn);
                if (externalId != null) body.put("external_id", externalId);
                Net.post(host, key, "/v1/push/pulled", body);
            }
            return drawn.length();
        } catch (Exception e) {
            return 0;
        }
    }
}
