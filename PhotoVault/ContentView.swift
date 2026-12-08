import SwiftUI

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ContentView: View {
    @AppStorage("pv_server_url") private var savedURL: String = ""
    @State private var inputURL: String = ""
    @State private var checking: Bool = false
    @State private var checkError: String?
    @State private var isLoading: Bool = false
    @State private var webError: String?
    @State private var reloadTrigger: Bool = false
    @State private var showServerSheet: Bool = false
    @State private var shareFileURL: URL?

    var body: some View {
        Group {
            if let validURL = URL(string: savedURL), !savedURL.isEmpty {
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
                    .ignoresSafeArea()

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

                                Button("Đổi máy chủ") {
                                    inputURL = savedURL
                                    showServerSheet = true
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                        .padding()
                    }
                }
                .onShake {
                    inputURL = savedURL
                    showServerSheet = true
                }
            } else {
                setupView
            }
        }
        .sheet(isPresented: $showServerSheet) {
            NavigationStack {
                setupView
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Đóng") { showServerSheet = false }
                        }
                    }
            }
        }
        .sheet(item: Binding(
            get: { shareFileURL.map { IdentifiableURL(url: $0) } },
            set: { shareFileURL = $0?.url }
        )) { item in
            ShareSheet(items: [item.url])
        }
        .onAppear {
            if inputURL.isEmpty {
                inputURL = savedURL.isEmpty ? "http://192.168.1.100:5006" : savedURL
            }
        }
    }

    private var setupView: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "photo.stack.fill")
                .font(.system(size: 60))
                .foregroundStyle(.blue)

            Text("PhotoVault")
                .font(.largeTitle.bold())

            Text("Nhập địa chỉ máy chủ đang chạy app.py\n(Ví dụ: http://192.168.1.10:5006 hoặc https://photos.domain.com)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            TextField("http://192.168.1.100:5006", text: $inputURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 24)

            if let checkError {
                Text(checkError)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button {
                connectServer()
            } label: {
                HStack {
                    if checking { ProgressView().tint(.white) }
                    Text(checking ? "Đang kiểm tra..." : "Kết nối máy chủ")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(checking || inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .padding(.horizontal, 24)

            Text("Mẹo: Lắc nhẹ iPhone bất cứ lúc nào để đổi địa chỉ máy chủ.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func connectServer() {
        checkError = nil
        var raw = inputURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "http://" + raw
        }
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        guard let baseURL = URL(string: raw),
              let apiURL = URL(string: raw + "/api/me") else {
            checkError = "Địa chỉ URL không hợp lệ."
            return
        }

        checking = true
        var req = URLRequest(url: apiURL)
        req.timeoutInterval = 8

        URLSession.shared.dataTask(with: req) { _, response, error in
            DispatchQueue.main.async {
                checking = false
                if let error {
                    checkError = "Không kết nối được: \(error.localizedDescription)"
                    return
                }
                if let http = response as? HTTPURLResponse, (200...499).contains(http.statusCode) {
                    savedURL = baseURL.absoluteString
                    webError = nil
                    showServerSheet = false
                    reloadTrigger = true
                } else {
                    checkError = "Máy chủ không phản hồi đúng định dạng PhotoVault."
                }
            }
        }.resume()
    }
}

struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

extension UIDevice {
    static let deviceDidShakeNotification = Notification.Name(rawValue: "deviceDidShakeNotification")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: UIDevice.deviceDidShakeNotification, object: nil)
        }
    }
}

struct DeviceShakeViewModifier: ViewModifier {
    let action: () -> Void
    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: UIDevice.deviceDidShakeNotification)) { _ in
            action()
        }
    }
}

extension View {
    func onShake(perform action: @escaping () -> Void) -> some View {
        self.modifier(DeviceShakeViewModifier(action: action))
    }
}
