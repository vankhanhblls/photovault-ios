import Foundation
import LocalAuthentication

final class AppLockManager: ObservableObject {
    static let shared = AppLockManager()

    @Published var isLocked: Bool = false
    @Published var authError: String?
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "pv_app_lock")
            if !isEnabled {
                isLocked = false
                authError = nil
            }
        }
    }

    private init() {
        let enabled = UserDefaults.standard.bool(forKey: "pv_app_lock")
        self.isEnabled = enabled
        self.isLocked = enabled
    }

    func lockIfEnabled() {
        if isEnabled {
            isLocked = true
            authError = nil
        }
    }

    func authenticate() {
        guard isEnabled else {
            isLocked = false
            return
        }
        let context = LAContext()
        var error: NSError?
        let reason = "Xác thực để mở khóa thư viện ảnh PhotoVault"

        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, evalError in
                DispatchQueue.main.async {
                    if success {
                        self.isLocked = false
                        self.authError = nil
                    } else {
                        self.authError = evalError?.localizedDescription ?? "Xác thực không thành công"
                    }
                }
            }
        } else {
            DispatchQueue.main.async {
                self.authError = error?.localizedDescription ?? "Thiết bị chưa bật Face ID / Touch ID hoặc mật mã"
            }
        }
    }
}
