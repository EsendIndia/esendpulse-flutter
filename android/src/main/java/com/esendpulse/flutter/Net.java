package com.esendpulse.flutter;

import android.content.Context;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.Charset;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** HttpURLConnection, blocking: call it from a background thread. */
final class Net {
    private Net() {}

    private static final Charset UTF8 = Charset.forName("UTF-8");
    private static final ExecutorService reports = Executors.newSingleThreadExecutor();

    static JSONObject get(String host, String key, String path, Map<String, String> query) throws Exception {
        StringBuilder url = new StringBuilder(host).append(path);
        char join = '?';
        for (Map.Entry<String, String> entry : query.entrySet()) {
            if (entry.getValue() == null) continue;
            url.append(join).append(URLEncoder.encode(entry.getKey(), "UTF-8"))
                    .append('=').append(URLEncoder.encode(entry.getValue(), "UTF-8"));
            join = '&';
        }
        return new JSONObject(send(url.toString(), "GET", key, null));
    }

    static String post(String host, String key, String path, JSONObject body) throws Exception {
        return send(host + path, "POST", key, body.toString());
    }

    private static String send(String url, String method, String key, String body) throws Exception {
        HttpURLConnection connection = (HttpURLConnection) new URL(url).openConnection();
        try {
            connection.setRequestMethod(method);
            connection.setConnectTimeout(10_000);
            connection.setReadTimeout(20_000);
            connection.setRequestProperty("Accept", "application/json");
            if (key != null) connection.setRequestProperty("X-Api-Key", key);
            if (body != null) {
                connection.setDoOutput(true);
                connection.setRequestProperty("Content-Type", "application/json");
                OutputStream out = connection.getOutputStream();
                out.write(body.getBytes(UTF8));
                out.close();
            }
            int status = connection.getResponseCode();
            InputStream in = status >= 200 && status < 300 ? connection.getInputStream() : connection.getErrorStream();
            String text = in == null ? "" : read(in);
            if (status < 200 || status > 299) throw new Exception("HTTP " + status);
            return text;
        } finally {
            connection.disconnect();
        }
    }

    static byte[] bytes(String url) throws Exception {
        HttpURLConnection connection = (HttpURLConnection) new URL(url).openConnection();
        try {
            connection.setConnectTimeout(5_000);
            connection.setReadTimeout(5_000);
            connection.setInstanceFollowRedirects(true);
            InputStream in = connection.getInputStream();
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            int n;
            while ((n = in.read(buffer)) > 0) out.write(buffer, 0, n);
            in.close();
            return out.toByteArray();
        } finally {
            connection.disconnect();
        }
    }

    private static String read(InputStream in) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buffer = new byte[4096];
        int n;
        while ((n = in.read(buffer)) > 0) out.write(buffer, 0, n);
        in.close();
        return new String(out.toByteArray(), UTF8);
    }

    /**
     * POST /t/p: what somebody did to a notification. Fire-and-forget; the
     * endpoint is idempotent per token and kind, and the token is the
     * credential, so no key is sent.
     */
    static void report(Context context, final String token, final String kind, final String value, final String event) {
        final String host = new Store(context).host();
        if (host == null || token == null) return;
        reports.execute(new Runnable() {
            @Override
            public void run() {
                try {
                    JSONObject body = new JSONObject().put("token", token).put("kind", kind);
                    if (value != null) body.put("value", value);
                    if (event != null) body.put("event", event);
                    post(host, null, "/t/p", body);
                } catch (Exception ignored) {
                    // Nothing to do about it and nothing to show the person.
                }
            }
        });
    }
}
