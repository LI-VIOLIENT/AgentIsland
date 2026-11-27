import Foundation
import UserNotifications

@MainActor
public final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NotificationService()

    public var onSelectSession: ((String) -> Void)?

    private var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private override init() {
        super.init()
    }

    public func configure() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func postSessionAlert(session: MonitoredSession, isError: Bool) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        let prefix = session.agent.displayName
        content.title = isError ? "\(prefix) 任务出错或中断" : "\(prefix) 任务已完成"
        content.subtitle = session.title
        content.body = session.statusSummary
        content.userInfo = ["sessionId": session.id]
        content.threadIdentifier = "agent-island-\(session.agent.rawValue)"

        let request = UNNotificationRequest(
            identifier: "agent-island-\(session.id)-\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let sessionId = response.notification.request.content.userInfo["sessionId"] as? String
        Task { @MainActor in
            if let sessionId {
                NotificationService.shared.onSelectSession?(sessionId)
            }
            completionHandler()
        }
    }
}
