import SwiftUI

struct AuthView: View {
    @ObservedObject var api = APIClient.shared
    @State private var localInput: String = ""
    @State private var domainInput: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var serverConnected: Bool = false
    @State private var busy: Bool = false
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    Image(systemName: "photo.stack.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.blue)
                        .padding(.top, 36)

                    VStack(spacing: 6) {
                        Text("PhotoVault")
                            .font(.largeTitle.bold())
                        Text(serverConnected ? (api.needSetup ? "Tạo tài khoản quản trị đầu tiên" : "Đăng nhập thư viện ảnh của bạn") : "Kết nối qua IP nội bộ hoặc Tên miền")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 14) {
                        serverInputSection
                        if !serverConnected {
                            connectButton
                        } else {
                            credentialsSection
                        }
                        if let errorMsg {
                            Text(errorMsg)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
            .onAppear {
                if localInput.isEmpty {
                    localInput = api.localServerURL.isEmpty ? (api.serverURL.isEmpty ? "http://192.168.1.100:5006" : api.serverURL) : api.localServerURL
                }
                if domainInput.isEmpty {
                    domainInput = api.domainServerURL
                }
                if username.isEmpty {
                    username = KeychainHelper.load(account: "username") ?? ""
                }
                if !api.serverURL.isEmpty {
                    serverConnected = true
                }
            }
        }
    }

    private var serverInputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("IP mạng nội bộ (LAN - ưu tiên khi ở nhà)").font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("http://192.168.1.100:5006", text: $localInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    if serverConnected && api.serverURL == api.localServerURL && !api.localServerURL.isEmpty {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Tên miền từ xa (tùy chọn - dùng khi ra ngoài)").font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("https://photos.tenmien.com", text: $domainInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    if serverConnected && api.serverURL == api.domainServerURL && !api.domainServerURL.isEmpty {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            }
        }
    }

    private var connectButton: some View {
        Button { connectServer() } label: {
            HStack {
                if busy { ProgressView().tint(.white) }
                Text(busy ? "Đang kiểm tra kết nối..." : "Kết nối máy chủ").fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busy || (localInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && domainInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    }

    private var credentialsSection: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Tên đăng nhập").font(.caption).foregroundStyle(.secondary)
                TextField("Nhập tên đăng nhập", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Mật khẩu").font(.caption).foregroundStyle(.secondary)
                PasswordField(title: "Nhập mật khẩu (≥ 6 ký tự)", text: $password, styledBox: true)
            }

            Button { submitLogin() } label: {
                HStack {
                    if busy { ProgressView().tint(.white) }
                    Text(busy ? "Đang xử lý..." : (api.needSetup ? "Tạo & đăng nhập" : "Đăng nhập")).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || username.isEmpty || password.isEmpty)

            Button("Đổi địa chỉ máy chủ") {
                serverConnected = false
                errorMsg = nil
            }
            .font(.footnote)
        }
    }

    private func connectServer() {
        errorMsg = nil
        busy = true
        Task {
            let (ok, msg) = await api.saveAndTestServers(localRaw: localInput, domainRaw: domainInput)
            await MainActor.run {
                busy = false
                if ok { serverConnected = true }
                else { errorMsg = msg }
            }
        }
    }

    private func submitLogin() {
        errorMsg = nil
        busy = true
        Task {
            let (ok, msg) = await api.login(name: username.trimmingCharacters(in: .whitespaces), password: password, isSetup: api.needSetup)
            await MainActor.run {
                busy = false
                if !ok { errorMsg = msg }
            }
        }
    }
}
