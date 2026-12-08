import SwiftUI

struct SettingsView: View {
    @AppStorage("pv_server_url") private var savedURL: String = ""
    @ObservedObject var notif = NotificationManager.shared
    @ObservedObject var backup = BackupManager.shared

    @State private var inputURL: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var checkingServer = false
    @State private var serverMsg: String?
    @State private var loggingIn = false
    @State private var loginMsg: String?
    let onServerChanged: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Máy chủ PhotoVault") {
                    TextField("http://192.168.1.100:5006", text: $inputURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Button {
                        saveServer()
                    } label: {
                        HStack {
                            if checkingServer { ProgressView() }
                            Text(checkingServer ? "Đang kiểm tra..." : "Lưu & kiểm tra kết nối")
                        }
                    }
                    .disabled(checkingServer || inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let serverMsg {
                        Text(serverMsg)
                            .font(.footnote)
                            .foregroundStyle(serverMsg.contains("thành công") ? .green : .red)
                    }
                }

                Section {
                    TextField("Tên đăng nhập PhotoVault", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Mật khẩu", text: $password)

                    Button {
                        loginBackgroundAccount()
                    } label: {
                        HStack {
                            if loggingIn { ProgressView() }
                            Text(loggingIn ? "Đang xác thực..." : "Lưu tài khoản sao lưu nền")
                        }
                    }
                    .disabled(loggingIn || savedURL.isEmpty || username.isEmpty || password.isEmpty)

                    if let loginMsg {
                        Text(loginMsg)
                            .font(.footnote)
                            .foregroundStyle(loginMsg.contains("thành công") ? .green : .red)
                    }
                } header: {
                    Text("Tài khoản sao lưu tự động")
                } footer: {
                    Text("Thông tin đăng nhập được mã hóa trong Apple Keychain để ứng dụng có thể tự động sao lưu ảnh chạy nền.")
                }

                Section("Thông báo & Quyền") {
                    HStack {
                        Text("Quyền thông báo")
                        Spacer()
                        Text(notif.isAuthorized ? "Đã bật" : "Chưa bật")
                            .foregroundStyle(notif.isAuthorized ? .green : .orange)
                    }
                    if !notif.isAuthorized {
                        Button("Cấp quyền thông báo") {
                            notif.requestPermission()
                        }
                    } else {
                        Button("Gửi thông báo thử nghiệm") {
                            notif.send(title: "PhotoVault", body: "Thông báo hoạt động bình thường!")
                        }
                    }

                    Button("Mở Cài đặt hệ thống iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }

                Section("Thông tin ứng dụng") {
                    HStack {
                        Text("Phiên bản")
                        Spacer()
                        Text("2.0.0")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Cài đặt")
            .onAppear {
                if inputURL.isEmpty {
                    inputURL = savedURL.isEmpty ? "http://192.168.1.100:5006" : savedURL
                }
                if username.isEmpty {
                    username = KeychainHelper.load(account: "username") ?? ""
                }
                notif.refreshStatus()
            }
        }
    }

    private func saveServer() {
        serverMsg = nil
        var raw = inputURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "http://" + raw
        }
        while raw.hasSuffix("/") { raw.removeLast() }
        guard let baseURL = URL(string: raw),
              let apiURL = URL(string: raw + "/api/me") else {
            serverMsg = "Địa chỉ URL không hợp lệ."
            return
        }
        checkingServer = true
        var req = URLRequest(url: apiURL)
        req.timeoutInterval = 8
        URLSession.shared.dataTask(with: req) { _, response, error in
            DispatchQueue.main.async {
                checkingServer = false
                if let error {
                    serverMsg = "Không kết nối được: \(error.localizedDescription)"
                    return
                }
                if let http = response as? HTTPURLResponse, (200...499).contains(http.statusCode) {
                    savedURL = baseURL.absoluteString
                    serverMsg = "Kết nối máy chủ thành công!"
                    onServerChanged()
                } else {
                    serverMsg = "Máy chủ không phản hồi đúng định dạng PhotoVault."
                }
            }
        }.resume()
    }

    private func loginBackgroundAccount() {
        loginMsg = nil
        loggingIn = true
        Task {
            let (ok, msg) = await backup.testLogin(baseURL: savedURL, username: username.trimmingCharacters(in: .whitespaces), password: password)
            await MainActor.run {
                loggingIn = false
                loginMsg = ok ? "Đã lưu tài khoản thành công!" : msg
            }
        }
    }
}
