import Flutter
import UIKit
import UserNotifications

/// The iOS half of the plugin: only what Dart cannot do. Reading what the
/// device is, the sandboxed web view, and the taps on eSend Pulse
/// notifications, including the buttons, stars and reply field the app's
/// notification service extension registered.
///
/// Taps reach this plugin through the app delegate, which Flutter's
/// `FlutterAppDelegate` forwards to plugins once it is the notification
/// center's delegate (the same line `flutter_local_notifications` asks for).
public class EsendPulsePlugin: NSObject, FlutterPlugin {
    private let channel: FlutterMethodChannel
    private var listening = false
    private var initialOpen: [String: Any]?

    init(channel: FlutterMethodChannel) {
        self.channel = channel
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "esendpulse", binaryMessenger: registrar.messenger())
        let instance = EsendPulsePlugin(channel: channel)
        registrar.addMethodCallDelegate(instance, channel: channel)
        registrar.addApplicationDelegate(instance)
        registrar.register(HtmlViewFactory(messenger: registrar.messenger()), withId: "esendpulse/html")
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any]
        switch call.method {
        case "context":
            result(Self.deviceContext())
        case "configure":
            // Kept for the extension's fallback and for a process that has not
            // started the SDK yet.
            UserDefaults.standard.set(args?["host"] as? String, forKey: "esendpulse.host")
            result(nil)
        case "storedHost":
            result(UserDefaults.standard.string(forKey: "esendpulse.host"))
        case "identity":
            result(nil)
        case "showPush":
            // iOS draws every notification itself.
            result(false)
        case "pullPendingPushes":
            result(0)
        case "initialOpen":
            result(initialOpen)
            initialOpen = nil
        case "listening":
            listening = true
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// What this device is, in the property names the platform stores.
    static func deviceContext() -> [String: Any] {
        var info = utsname()
        uname(&info)
        // "iPhone16,2" rather than a marketing name, which is not on the device.
        let machine = withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        var context: [String: Any] = [
            "platform": "ios",
            "os": UIDevice.current.systemName,
            "os_version": UIDevice.current.systemVersion,
            "device": machine.isEmpty ? UIDevice.current.model : machine,
            "timezone": TimeZone.current.identifier,
        ]
        if let locale = Locale.preferredLanguages.first { context["locale"] = locale }
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            context["app_version"] = version
        }
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            context["filesDir"] = support.path
        }
        return context
    }

    // MARK: - Taps

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        guard let notify = userInfo["notify"] else { return }
        let raw: String?
        if let string = notify as? String {
            raw = string
        } else if let data = try? JSONSerialization.data(withJSONObject: notify) {
            raw = String(data: data, encoding: .utf8)
        } else {
            raw = nil
        }
        guard let raw else { return }

        var event: [String: Any] = [
            "notify": raw,
            "actionId": response.actionIdentifier,
            // Reported from Dart, which reads the action the same way for
            // both phones.
            "reported": false,
        ]
        if let text = (response as? UNTextInputNotificationResponse)?.userText { event["text"] = text }
        if listening {
            channel.invokeMethod("pushOpened", arguments: event)
        } else {
            initialOpen = event
        }
        completionHandler()
    }
}
