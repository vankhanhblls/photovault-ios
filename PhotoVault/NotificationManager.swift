import Foundation
import UserNotifications

final class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    static let progressId = "pv_backup_progress"
    static let newMediaId = "pv_new_media_detected"
    @Published var isAuthorized: Bool = false

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        refreshStatus()
    }

    func refreshStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                self.isAuthorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            }
        }
    }

    func requestPermission(completion: ((Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async {
                self.isAuthorized = granted
                completion?(granted)
            }
        }
    }

    func send(title: String, body: String, identifier: String = UUID().uuidString, silent: Bool = false) {
        let enabled = UserDefaults.standard.object(forKey: "pv_notify_enabled") as? Bool ?? true
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if !silent {
            content.sound = .default
        }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func updateBackupProgress(processed: Int, total: Int, filename: String) {
        let pct = total > 0 ? Int(Double(processed) / Double(total) * 100) : 0
        send(
            title: "PhotoVault đang sao lưu (\(pct)%)",
            body: "Đang tải \(processed)/\(total): \(filename)",
            identifier: Self.progressId,
            silent: true
        )
    }

    func clearBackupProgress() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.progressId])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.progressId])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if notification.request.identifier == Self.progressId {
            completionHandler([.list])
        } else {
            completionHandler([.banner, .sound, .list])
        }
    }
}
