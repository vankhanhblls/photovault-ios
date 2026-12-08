import SwiftUI
import AVFoundation

@main
struct PhotoVaultApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("pv_theme") private var appTheme: String = "system"

    init() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .moviePlayback, options: [])
        try? audio.setActive(true)
        BackupManager.shared.registerBackgroundTasks()
        NotificationManager.shared.refreshStatus()
    }

    private var colorScheme: ColorScheme? {
        if appTheme == "dark" { return .dark }
        if appTheme == "light" { return .light }
        return nil
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(colorScheme)
                .onAppear {
                    NotificationManager.shared.requestPermission()
                    BackupManager.shared.triggerAutoBackupIfNeeded()
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .background {
                        BackupManager.shared.scheduleBackgroundTask()
                        AppLockManager.shared.lockIfEnabled()
                    } else if phase == .active {
                        BackupManager.shared.refreshLibraryStats()
                        Task {
                            _ = await APIClient.shared.resolveBestServerURL()
                            await BackupManager.shared.autoSyncStatusWithServerIfNeeded()
                            await MainActor.run {
                                BackupManager.shared.triggerAutoBackupIfNeeded()
                            }
                        }
                    }
                }
        }
    }
}
