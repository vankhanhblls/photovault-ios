import SwiftUI

@main
struct PhotoVaultApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BackupManager.shared.registerBackgroundTasks()
        NotificationManager.shared.refreshStatus()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    NotificationManager.shared.requestPermission()
                    BackupManager.shared.triggerAutoBackupIfNeeded()
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .background {
                        BackupManager.shared.scheduleBackgroundTask()
                    } else if phase == .active {
                        BackupManager.shared.refreshLibraryStats()
                        BackupManager.shared.triggerAutoBackupIfNeeded()
                    }
                }
        }
    }
}
