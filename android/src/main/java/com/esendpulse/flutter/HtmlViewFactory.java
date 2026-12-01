package com.esendpulse.flutter;

import android.annotation.SuppressLint;
import android.content.Context;
import android.graphics.Color;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;

import java.util.HashMap;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMessageCodec;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

/**
 * The sandboxed WebView behind EsendPulseHtmlView: a campaign's custom HTML,
 * or the muted corner video. Locked down as the Android SDK's is: no storage,
 * no file or content access, no third-party cookies, and a null base URL so
 * the page has an opaque origin and can read nothing of the app's.
 */
final class HtmlViewFactory extends PlatformViewFactory {
    private final BinaryMessenger messenger;

    HtmlViewFactory(BinaryMessenger messenger) {
        super(StandardMessageCodec.INSTANCE);
        this.messenger = messenger;
    }

    @Override
    public PlatformView create(Context context, int id, Object args) {
        Map<?, ?> params = args instanceof Map ? (Map<?, ?>) args : new HashMap<>();
        Object html = params.get("html");
        boolean autoplay = Boolean.TRUE.equals(params.get("autoplay"));
        return new HtmlView(context, new MethodChannel(messenger, "esendpulse/html_" + id),
                html instanceof String ? (String) html : "", autoplay);
    }

    private static final class HtmlView implements PlatformView {
        private final WebView web;

        /**
         * The page talks back the way it does on the web, so one campaign's
         * markup works everywhere: parent.postMessage({ notify: 'click', value: '9' }, '*').
         * In a top-level document parent is the window itself, so overriding
         * parent.postMessage overrides the call the page makes.
         */
        private static final String SHIM = "<script>"
                + "window.parent = window.parent || window;"
                + "window.parent.postMessage = function (data) {"
                + "  var kind = data && data.notify;"
                + "  var value = data && data.value != null ? String(data.value) : null;"
                + "  if (kind) window.notifyAndroid.post(String(kind), value);"
                + "};"
                + "</script>";

        @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
        HtmlView(Context context, final MethodChannel channel, String html, boolean autoplay) {
            web = new WebView(context);
            web.setBackgroundColor(Color.TRANSPARENT);
            WebSettings settings = web.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(false);
            settings.setAllowFileAccess(false);
            settings.setAllowContentAccess(false);
            settings.setMediaPlaybackRequiresUserGesture(!autoplay);
            CookieManager.getInstance().setAcceptThirdPartyCookies(web, false);

            final Handler main = new Handler(Looper.getMainLooper());
            web.addJavascriptInterface(new Object() {
                @JavascriptInterface
                public void post(final String kind, final String value) {
                    // Arrives on a WebView thread of its own.
                    final String answer = value != null && value.length() > 1100 ? value.substring(0, 1100) : value;
                    main.post(new Runnable() {
                        @Override
                        public void run() {
                            Map<String, Object> event = new HashMap<>();
                            event.put("kind", kind);
                            event.put("value", answer);
                            channel.invokeMethod("post", event);
                        }
                    });
                }
            }, "notifyAndroid");

            // After the page, as the Android SDK does: before a doctype it would
            // put the page in quirks mode, and pages only post on a tap.
            web.loadDataWithBaseURL(null, html + SHIM, "text/html", "utf-8", null);
        }

        @Override
        public View getView() {
            return web;
        }

        @Override
        public void dispose() {
            web.destroy();
        }
    }
}
