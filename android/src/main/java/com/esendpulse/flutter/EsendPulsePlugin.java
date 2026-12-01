package com.esendpulse.flutter;

import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/**
 * The Android half of the plugin: only what Dart cannot do. Reading what the
 * device is, drawing notifications, the pull job, the sandboxed web view, and
 * the taps on notifications the SDK drew, which arrive at the app's launch
 * activity.
 */
public class EsendPulsePlugin implements FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware,
        PluginRegistry.NewIntentListener {

    private static final ExecutorService work = Executors.newSingleThreadExecutor();

    private final Handler main = new Handler(Looper.getMainLooper());
    private MethodChannel channel;
    private Context context;
    private ActivityPluginBinding activity;
    private boolean listening;
    private Map<String, Object> initialOpen;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "esendpulse");
        channel.setMethodCallHandler(this);
        binding.getPlatformViewRegistry()
                .registerViewFactory("esendpulse/html", new HtmlViewFactory(binding.getBinaryMessenger()));
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }

    @Override
    public void onMethodCall(MethodCall call, final MethodChannel.Result result) {
        Store store = new Store(context);
        switch (call.method) {
            case "context":
                result.success(deviceContext());
                break;
            case "configure":
                boolean pull = Boolean.TRUE.equals(call.argument("pullNotifications"));
                store.configure(call.<String>argument("host"), call.<String>argument("key"),
                        call.<String>argument("smallIcon"), pull);
                Integer interval = call.argument("pullIntervalMinutes");
                if (pull) PushPull.schedule(context, interval != null ? interval : 60);
                else PushPull.cancel(context);
                result.success(null);
                break;
            case "identity":
                store.identity(call.<String>argument("anonymousId"), call.<String>argument("externalId"));
                result.success(null);
                break;
            case "showPush":
                result.success(EsendPulsePush.show(context, call.<String>argument("notify")));
                break;
            case "pullPendingPushes":
                final Context app = context;
                work.execute(new Runnable() {
                    @Override
                    public void run() {
                        final int drawn = PushPull.pull(app);
                        main.post(new Runnable() {
                            @Override
                            public void run() {
                                result.success(drawn);
                            }
                        });
                    }
                });
                break;
            case "initialOpen":
                result.success(initialOpen);
                initialOpen = null;
                break;
            case "storedHost":
                result.success(store.host());
                break;
            case "listening":
                listening = true;
                result.success(null);
                break;
            default:
                result.notImplemented();
        }
    }

    /** What this device is, in the property names the platform stores. */
    private Map<String, Object> deviceContext() {
        Map<String, Object> out = new HashMap<>();
        out.put("platform", "android");
        out.put("os", "Android");
        out.put("os_version", Build.VERSION.RELEASE != null ? Build.VERSION.RELEASE : String.valueOf(Build.VERSION.SDK_INT));
        // "Pixel 8" rather than "Google Pixel 8" when the make is already in the model.
        String model = Build.MODEL != null ? Build.MODEL : "";
        String make = Build.MANUFACTURER != null ? Build.MANUFACTURER : "";
        out.put("device", model.toLowerCase(Locale.ROOT).startsWith(make.toLowerCase(Locale.ROOT))
                ? model : (make + " " + model).trim());
        out.put("timezone", TimeZone.getDefault().getID());
        out.put("locale", Locale.getDefault().toLanguageTag());
        try {
            out.put("app_version", context.getPackageManager().getPackageInfo(context.getPackageName(), 0).versionName);
        } catch (Exception ignored) {
            // An app that cannot read its own package still tracks events.
        }
        out.put("filesDir", context.getFilesDir().getAbsolutePath());
        return out;
    }

    // ---- Taps on notifications the SDK drew ---------------------------------

    @Override
    public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding;
        binding.addOnNewIntentListener(this);
        handleOpen(binding.getActivity().getIntent(), true);
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        activity = binding;
        binding.addOnNewIntentListener(this);
    }

    @Override
    public void onDetachedFromActivity() {
        if (activity != null) activity.removeOnNewIntentListener(this);
        activity = null;
    }

    @Override
    public boolean onNewIntent(Intent intent) {
        return handleOpen(intent, false);
    }

    /**
     * Report the tap at once, while it is certain to be heard, then hand it to
     * Dart: straight away if Dart is listening, or as the initial open.
     */
    private boolean handleOpen(Intent intent, boolean launch) {
        if (intent == null || !EsendPulsePush.ACTION_OPEN.equals(intent.getAction())) return false;
        String raw = intent.getStringExtra(EsendPulsePush.EXTRA_PUSH);
        RichPush push = PushPayload.decode(raw);
        if (push == null) return false;
        String actionId = intent.getStringExtra(EsendPulsePush.EXTRA_ACTION);
        String override = intent.getStringExtra(EsendPulsePush.EXTRA_URL);
        int slide = intent.getIntExtra(EsendPulsePush.EXTRA_SLIDE, 0);

        if (actionId != null) Net.report(context, push.token, "action", actionId, null);
        else Net.report(context, push.token, "open", null, null);
        // A button tap does not clear the notification by itself.
        EsendPulsePush.cancel(context, push);
        // Handled once: a rotation re-attaches with the same intent.
        intent.setAction(Intent.ACTION_MAIN);
        intent.removeExtra(EsendPulsePush.EXTRA_PUSH);

        Map<String, Object> event = new HashMap<>();
        event.put("notify", raw);
        event.put("actionId", actionId != null ? "action:" + actionId : null);
        event.put("url", override != null ? override : PushRules.linkFor(push, actionId, slide));
        event.put("slide", slide);
        event.put("reported", true);
        if (!launch && listening) channel.invokeMethod("pushOpened", event);
        else initialOpen = event;
        return true;
    }
}
