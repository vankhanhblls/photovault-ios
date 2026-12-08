import SwiftUI

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

struct ContentView: View {
    @AppStorage("pv_server_url") private var savedURL: String = ""
    @ObservedObject var backup = BackupManager.shared
    @State private var selectedTab: Int = 0
    @State private var isLoading: Bool = false
    @State private var webError: String?
    @State private var reloadTrigger: Bool = false
    @State private var shareFileURL: URL?

    var body: some View {
        Group {
            if let validURL = URL(string: savedURL), !savedURL.isEmpty {
                TabView(selection: $selectedTab) {
                    ZStack {
                        WebView(
                            url: validURL,
                            isLoading: $isLoading,
                            errorMessage: $webError,
                            reloadTrigger: $reloadTrigger,
                            onDownloadReady: { fileURL in
                                self.shareFileURL = fileURL
                            }
                        )
                        .ignoresSafeArea(edges: .top)

                        if isLoading {
                            ProgressView()
                                .scaleEffect(1.2)
                                .padding(18)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }

                        if let err = webError {
                            VStack(spacing: 14) {
                                Image(systemName: "wifi.exclamationmark")
                                    .font(.system(size: 42))
                                    .foregroundStyle(.orange)
                                Text("Mất kết nối máy chủ")
                                    .font(.headline)
                                Text(err)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal)
                                HStack(spacing: 12) {
                                    Button("Thử lại") {
                                        webError = nil
                                        reloadTrigger = true
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Button("Cài đặt") {
                                        selectedTab = 2
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(24)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                            .padding()
                        }
                    }
                    .tabItem {
                        Label("Thư viện", systemImage: "photo.on.rectangle.angled")
                    }
                    .tag(0)

                    BackupView()
                        .tabItem {
                            Label("Sao lưu", systemImage: backup.isRunning ? "icloud.and.arrow.up.fill" : "icloud.and.arrow.up")
                        }
                        .tag(1)

                    SettingsView(onServerChanged: {
                        webError = nil
                        reloadTrigger = true
                        selectedTab = 0
                    })
                    .tabItem {
                        Label("Cài đặt", systemImage: "gearshape")
                    }
                    .tag(2)
                }
            } else {
                SettingsView(onServerChanged: {
                    webError = nil
                    reloadTrigger = true
                    selectedTab = 0
                })
            }
        }
        .sheet(item: Binding(
            get: { shareFileURL.map { IdentifiableURL(url: $0) } },
            set: { shareFileURL = $0?.url }
        )) { item in
            ShareSheet(items: [item.url])
        }
    }
}
