package com.esendpulse.flutter;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/**
 * Reading the notify JSON. Nothing in here throws: a push arrives from a
 * server this app does not control, and a parser that failed on an unfamiliar
 * field would turn a new template into silence.
 */
final class PushPayload {
    private PushPayload() {}

    static RichPush decode(String raw) {
        if (raw == null || raw.trim().isEmpty()) return null;
        try {
            return parse(new JSONObject(raw));
        } catch (Exception e) {
            return null;
        }
    }

    static RichPush parse(JSONObject json) {
        String title = string(json, "title");
        String token = string(json, "token");
        if (title == null || token == null) return null;

        RichPush push = new RichPush();
        push.raw = json.toString();
        push.kind = orDefault(string(json, "kind"), RichPush.BASIC);
        push.title = title;
        push.body = orDefault(string(json, "body"), "");
        push.token = token;
        push.url = string(json, "url");
        push.image = string(json, "image");
        push.icon = string(json, "icon");
        push.summary = string(json, "summary");
        push.endsAt = json.has("endsAt") && !json.isNull("endsAt") ? json.optLong("endsAt") : null;
        push.afterTitle = string(json, "afterTitle");
        push.afterBody = string(json, "afterBody");
        push.stars = json.optInt("stars", 5);
        push.placeholder = string(json, "placeholder");
        push.submitLabel = string(json, "submitLabel");
        push.eventName = string(json, "eventName");
        push.thanksTitle = string(json, "thanksTitle");
        push.thanksBody = string(json, "thanksBody");
        push.channelId = string(json, "channelId");

        List<RichPush.Action> actions = new ArrayList<>();
        for (JSONObject item : objects(json, "actions")) {
            String id = string(item, "id");
            if (id != null) actions.add(new RichPush.Action(id, orDefault(string(item, "label"), id), string(item, "url")));
        }
        push.actions = actions;

        List<RichPush.Slide> slides = new ArrayList<>();
        for (JSONObject item : objects(json, "slides")) {
            String image = string(item, "imageUrl");
            if (image != null) slides.add(new RichPush.Slide(image, string(item, "caption"), string(item, "url")));
        }
        push.slides = slides;

        List<RichPush.Product> products = new ArrayList<>();
        for (JSONObject item : objects(json, "products")) {
            String id = string(item, "id");
            if (id != null) {
                products.add(new RichPush.Product(id, string(item, "title"), string(item, "price"),
                        string(item, "imageUrl"), string(item, "url")));
            }
        }
        push.products = products;
        return push;
    }

    private static List<JSONObject> objects(JSONObject json, String key) {
        List<JSONObject> out = new ArrayList<>();
        JSONArray array = json.optJSONArray(key);
        if (array == null) return out;
        for (int i = 0; i < array.length(); i++) {
            JSONObject item = array.optJSONObject(i);
            if (item != null) out.add(item);
        }
        return out;
    }

    /** optString answers "" for absent and "null" for a JSON null. */
    static String string(JSONObject json, String key) {
        if (json == null || !json.has(key) || json.isNull(key)) return null;
        String value = json.optString(key, "");
        return value.isEmpty() ? null : value;
    }

    private static String orDefault(String value, String fallback) {
        return value != null ? value : fallback;
    }
}
