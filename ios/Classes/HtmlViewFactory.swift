import Flutter
import UIKit
import WebKit

/// The sandboxed `WKWebView` behind `EsendPulseHtmlView`: a campaign's custom
/// HTML, or the muted corner video. No persistent store and no base URL, as
/// the iOS SDK's own: a campaign's page is not a place to keep cookies, and it
/// can read nothing of the app's.
final class HtmlViewFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
    }

    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        let params = args as? [String: Any] ?? [:]
        return HtmlView(
            frame: frame,
            channel: FlutterMethodChannel(name: "esendpulse/html_\(viewId)", binaryMessenger: messenger),
            html: params["html"] as? String ?? "",
            autoplay: params["autoplay"] as? Bool ?? false
        )
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }
}

private final class HtmlView: NSObject, FlutterPlatformView, WKScriptMessageHandler {
    private let web: WKWebView
    private let channel: FlutterMethodChannel

    /// The page talks back the way it does on the web, so one campaign's markup
    /// works everywhere: `parent.postMessage({ notify: 'click', value: '9' }, '*')`.
    private static let shim = """
    <script>
    window.parent = window.parent || window;
    window.parent.postMessage = function (data) {
      var kind = data && data.notify;
      if (!kind) return;
      if (data.value != null) {
        window.webkit.messageHandlers.notify.postMessage({ kind: String(kind), value: String(data.value) });
      } else {
        window.webkit.messageHandlers.notify.postMessage(String(kind));
      }
    };
    </script>
    """

    init(frame: CGRect, channel: FlutterMethodChannel, html: String, autoplay: Bool) {
        self.channel = channel
        let controller = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        if autoplay { config.mediaTypesRequiringUserActionForPlayback = [] }
        web = WKWebView(frame: frame, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        super.init()
        // Held weakly: the controller retains its handlers, and a view that
        // retained itself through it would never be freed.
        controller.add(WeakHandler(self), name: "notify")
        web.loadHTMLString(html + Self.shim, baseURL: nil)
    }

    deinit {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "notify")
    }

    func view() -> UIView { web }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        var event: [String: Any] = [:]
        if let kind = message.body as? String {
            event["kind"] = kind
        } else if let body = message.body as? [String: Any], let kind = body["kind"] as? String {
            event["kind"] = kind
            if let value = body["value"] as? String { event["value"] = String(value.prefix(1100)) }
        } else {
            return
        }
        channel.invokeMethod("post", arguments: event)
    }
}

private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
