import SwiftUI

struct ContentView: View {
    @ObservedObject var api = APIClient.shared
    @ObservedObject var backup = BackupManager.shared

    var body: some View {
        Group {
            if api.isCheckingAuth {
                VStack(spacing: 14) {
                    ProgressView().scaleEffect(1.2)
                    Text("Đang kết nối PhotoVault...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if api.currentUser != nil {
                TabView {
                    NavigationStack {
                        GalleryView(viewMode: "all", albumId: nil, title: "Ảnh")
                    }
                    .tabItem {
                        Label("Ảnh", systemImage: "photo.on.rectangle.angled")
                    }

                    AlbumsView()
                        .tabItem {
                            Label("Album", systemImage: "rectangle.stack")
                        }

                    ToolsView()
                        .tabItem {
                            Label("Tiện ích", systemImage: "square.grid.2x2")
                        }

                    BackupView()
                        .tabItem {
                            Label("Sao lưu", systemImage: backup.isRunning ? "icloud.and.arrow.up.fill" : "icloud.and.arrow.up")
                        }

                    SettingsView()
                        .tabItem {
                            Label("Cài đặt", systemImage: "gearshape")
                        }
                }
            } else {
                AuthView()
            }
        }
        .task {
            await api.checkSession()
        }
    }
}
