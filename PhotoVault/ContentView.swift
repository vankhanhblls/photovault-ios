import SwiftUI

struct PhotosHomeView: View {
    @State private var sourceTab: String = "device"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Nguồn ảnh", selection: $sourceTab) {
                    Text("Trên máy").tag("device")
                    Text("Máy chủ").tag("server")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                if sourceTab == "device" {
                    DeviceGalleryView()
                } else {
                    GalleryView(viewMode: "all", albumId: nil, title: "Ảnh")
                }
            }
            .navigationTitle(sourceTab == "device" ? "Ảnh trên máy" : "Ảnh máy chủ")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct AppLockOverlayView: View {
    @ObservedObject var appLock = AppLockManager.shared

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.blue)
                Text("PhotoVault đã khóa")
                    .font(.title2.bold())
                Text("Xác thực bằng Face ID, Touch ID hoặc mật mã để tiếp tục.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                if let err = appLock.authError {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                Button {
                    appLock.authenticate()
                } label: {
                    Label("Mở khóa PhotoVault", systemImage: "faceid")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .onAppear {
            appLock.authenticate()
        }
    }
}

struct ContentView: View {
    @ObservedObject var api = APIClient.shared
    @ObservedObject var backup = BackupManager.shared
    @ObservedObject var appLock = AppLockManager.shared

    var body: some View {
        ZStack {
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
                        PhotosHomeView()
                            .tabItem { Label("Ảnh", systemImage: "photo.on.rectangle.angled") }

                        AlbumsView()
                            .tabItem { Label("Album", systemImage: "rectangle.stack") }

                        ToolsView()
                            .tabItem { Label("Tiện ích", systemImage: "square.grid.2x2") }

                        BackupView()
                            .tabItem { Label("Sao lưu", systemImage: backup.isRunning ? "icloud.and.arrow.up.fill" : "icloud.and.arrow.up") }

                        SettingsView()
                            .tabItem { Label("Cài đặt", systemImage: "gearshape") }
                    }
                } else {
                    AuthView()
                }
            }

            if appLock.isLocked {
                AppLockOverlayView()
            }
        }
        .task { await api.checkSession() }
    }
}
