import Foundation
import UserNotifications

/// Rich eSend Pulse notifications on iOS, in the app's notification service
/// extension: the picture, the buttons (stars, a reply field, the campaign's
/// actions), the countdown's closing words, and the impression receipt.
///
/// iOS never lets an app draw a notification. The extension runs for a few
/// seconds before one is shown and may change its text, attach one picture
/// and choose which buttons it has, which is everything done here. It is a
/// separate process with no Flutter in it, which is why this is its own pod.
///
/// The simplest extension is this class with nothing added, and the API host
/// in the extension's Info.plist under `EsendPulseHost`:
///
/// ```swift
/// import EsendPulseNotificationService
/// class NotificationService: EsendPulseNotificationServiceExtension {}
/// ```
///
/// An extension that already does something else calls
/// `EsendPulseNotificationService.enrich` from its own `didReceive`.
open class EsendPulseNotificationServiceExtension: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    /// Where impressions are reported. Read from Info.plist by default.
    open var apiHost: String {
        Bundle.main.object(forInfoDictionaryKey: "EsendPulseHost") as? String ?? ""
    }

    override open func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        handler = contentHandler
        original = request.content
        EsendPulseNotificationService.enrich(request, apiHost: apiHost) { [weak self] content in
            self?.deliver(content)
        }
    }

    /// Out of time: show it as it arrived rather than not at all.
    override open func serviceExtensionTimeWillExpire() {
        if let original { deliver(original) }
    }

    private func deliver(_ content: UNNotificationContent) {
        guard let handler else { return }
        self.handler = nil
        handler(content)
    }
}

public enum EsendPulseNotificationService {
    /// The data key the server puts the template under.
    public static let dataKey = "notify"

    /// Rewrite a notification before it is shown. Hands back the original,
    /// untouched, for anything that is not from eSend Pulse. Best-effort
    /// throughout: a notification without its picture is still the message,
    /// and one that never arrives because this failed is not.
    public static func enrich(
        _ request: UNNotificationRequest,
        apiHost: String,
        completion: @escaping (UNNotificationContent) -> Void
    ) {
        guard let push = Payload(request.content.userInfo),
              let content = request.content.mutableCopy() as? UNMutableNotificationContent
        else {
            completion(request.content)
            return
        }

        // The handset has it: the one fact the send side cannot know. Not an
        // open; the server writes it to delivered_at only.
        report(apiHost, token: push.token, kind: "impression")

        // A countdown that ran out while the phone was offline arrives as the
        // message it ended on, not as an offer that has already closed.
        if let endsAt = push.endsAt, Date().timeIntervalSince1970 * 1000 >= endsAt {
            content.title = push.afterTitle ?? push.title
            content.body = push.afterBody ?? push.body
        }
        if let summary = push.summary { content.subtitle = summary }

        // The category goes in before the notification is handed back, or it
        // can be shown before its buttons exist.
        registerCategory(for: push) { registered in
            if registered { content.categoryIdentifier = push.categoryId }
            attach(push.attachmentURL, to: content) { completion(content) }
        }
    }

    // MARK: - Buttons

    /// iOS categories are global and set as a whole, so the existing set is
    /// read, ours replaced by identifier, and the app's own left alone. Ours
    /// are pruned to the most recent few: the system never removes one.
    private static func registerCategory(for push: Payload, then: @escaping (Bool) -> Void) {
        let buttons = push.buttons
        guard !buttons.isEmpty else { return then(false) }
        let actions: [UNNotificationAction] = buttons.map { button in
            if button.input {
                return UNTextInputNotificationAction(
                    identifier: button.id,
                    title: button.label,
                    options: [],
                    textInputButtonTitle: push.submitLabel ?? "Send",
                    textInputPlaceholder: push.placeholder ?? ""
                )
            }
            return UNNotificationAction(identifier: button.id, title: button.label, options: [.foreground])
        }
        let category = UNNotificationCategory(
            identifier: push.categoryId,
            actions: actions,
            intentIdentifiers: [],
            options: []
        )
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            var kept = existing.filter { $0.identifier != push.categoryId }
            let ours = kept.filter { $0.identifier.hasPrefix("notify.") }
            if ours.count >= 32 {
                for stale in ours.prefix(ours.count - 31) { kept.remove(stale) }
            }
            kept.insert(category)
            center.setNotificationCategories(kept)
            then(true)
        }
    }

    // MARK: - Picture

    /// One download with a short budget: an overrunning extension is killed
    /// and shows the unmodified notification.
    private static func attach(_ urlString: String?, to content: UNMutableNotificationContent, then: @escaping () -> Void) {
        guard let urlString, let url = URL(string: urlString) else { return then() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        URLSession(configuration: configuration).downloadTask(with: url) { location, _, _ in
            defer { then() }
            guard let location else { return }
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "." + ext)
            do {
                try FileManager.default.moveItem(at: location, to: destination)
                content.attachments = [try UNNotificationAttachment(identifier: "notify", url: destination)]
            } catch {
                // Left without its picture, which every template reads without.
            }
        }.resume()
    }

    // MARK: - Reporting

    /// Fire-and-forget POST /t/p. The token is the credential.
    static func report(_ host: String, token: String, kind: String) {
        let base = host.hasSuffix("/") ? String(host.dropLast()) : host
        guard !base.isEmpty, let url = URL(string: base + "/t/p") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["token": token, "kind": kind])
        URLSession.shared.dataTask(with: request).resume()
    }
}

/// The part of the payload the extension needs, with the same rules as
/// `PushRules` in lib/src/push_rules.dart and the iOS SDK's PushRules.swift.
struct Payload {
    let kind: String
    let title: String
    let body: String
    let token: String
    let summary: String?
    let endsAt: Double?
    let afterTitle: String?
    let afterBody: String?
    let image: String?
    let firstSlide: String?
    let firstProduct: String?
    let actions: [(id: String, label: String)]
    let stars: Int
    let placeholder: String?
    let submitLabel: String?

    init?(_ userInfo: [AnyHashable: Any]) {
        guard let raw = userInfo[EsendPulseNotificationService.dataKey] else { return nil }
        let data: Data?
        if let string = raw as? String {
            data = string.data(using: .utf8)
        } else {
            data = try? JSONSerialization.data(withJSONObject: raw)
        }
        guard let data,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let title = json["title"] as? String, !title.isEmpty,
              let token = json["token"] as? String, !token.isEmpty
        else { return nil }

        func string(_ value: Any?) -> String? {
            guard let value = value as? String, !value.isEmpty else { return nil }
            return value
        }
        func first(_ key: String) -> [String: Any]? { (json[key] as? [[String: Any]])?.first }

        self.kind = string(json["kind"]) ?? "basic"
        self.title = title
        self.body = string(json["body"]) ?? ""
        self.token = token
        self.summary = string(json["summary"])
        self.endsAt = (json["endsAt"] as? NSNumber)?.doubleValue
        self.afterTitle = string(json["afterTitle"])
        self.afterBody = string(json["afterBody"])
        self.image = string(json["image"])
        self.firstSlide = string(first("slides")?["imageUrl"])
        self.firstProduct = string(first("products")?["imageUrl"])
        self.actions = (json["actions"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = string(item["id"]) else { return nil }
            return (id: id, label: string(item["label"]) ?? id)
        }
        self.stars = min(max((json["stars"] as? NSNumber)?.intValue ?? 5, 3), 5)
        self.placeholder = string(json["placeholder"])
        self.submitLabel = string(json["submitLabel"])
    }

    /// Named from the token, so two campaigns arriving together keep their own buttons.
    var categoryId: String { "notify.\(kind).\(token.prefix(16))" }

    /// The one picture: the big picture, the first slide, or the first product.
    var attachmentURL: String? {
        switch kind {
        case "carousel": return firstSlide ?? image
        case "product": return firstProduct ?? image
        default: return image
        }
    }

    var buttons: [(id: String, label: String, input: Bool)] {
        let fromActions = actions.map { (id: "action:\($0.id)", label: $0.label, input: false) }
        switch kind {
        case "rating":
            return (1...stars).map { (id: "rating:\($0)", label: String(repeating: "★", count: $0), input: false) }
        case "input":
            return [(id: "reply", label: submitLabel ?? "Send", input: true)] + fromActions
        default:
            return fromActions
        }
    }
}
