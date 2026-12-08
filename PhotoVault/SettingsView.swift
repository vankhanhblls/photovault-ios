import SwiftUI

struct SettingsView: View {
    @ObservedObject var api = APIClient.shared
    @ObservedObject var notif = NotificationManager.shared
    @ObservedObject var appLock = AppLockManager.shared
    @AppStorage("pv_theme") private var appTheme: String = "system"
    @State private var showChangePw = false
    @State private var oldPw = ""
    @State private var newPw = ""
    @State private var pwMsg: String?
    @State private var showServerEdit = false
    @State private var editLocalURL = ""
    @State private var editDomainURL = ""
    @State private var serverMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                if let user = api.currentUser {
                    Section("Tài khoản") {
                        HStack {
                            Text("Người dùng")
                            Spacer()
                            Text("\(user.name) (\(user.role))").foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Đang kết nối")
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(api.activeConnectionLabel).font(.caption.weight(.semibold)).foregroundStyle(.blue)
                                Text(api.serverURL).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Button("Cấu hình IP nội bộ & Tên miền") {
                            editLocalURL = api.localServerURL
                            editDomainURL = api.domainServerURL
                            serverMsg = nil
                            showServerEdit = true
                        }
                        Button("Đổi mật khẩu") {
                            oldPw = ""
                            newPw = ""
                            pwMsg = nil
                            showChangePw = true
                        }
                        Button("Đăng xuất", role: .destructive) {
                            Task { await api.logout() }
                        }
                    }
                }

                Section("Giao diện & Bảo mật") {
                    Picker("Chủ đề", selection: $appTheme) {
                        Text("Theo hệ thống").tag("system")
                        Text("Sáng").tag("light")
                        Text("Tối").tag("dark")
                    }
                    Toggle("Khóa ứng dụng (Face ID / Touch ID)", isOn: $appLock.isEnabled)
                }

                if api.currentUser?.has("settings") == true || api.currentUser?.has("users") == true {
                    Section("Quản trị máy chủ") {
                        if api.currentUser?.has("settings") == true {
                            NavigationLink("Lưu trữ & Ổ cứng máy chủ") {
                                ServerStorageView()
                            }
                            NavigationLink("Cấu hình Google Photos API") {
                                GoogleConfigView()
                            }
                            NavigationLink("Nhật ký bảo mật máy chủ") {
                                SecurityLogsView()
                            }
                        }
                        if api.currentUser?.has("users") == true {
                            NavigationLink("Quản lý người dùng") {
                                UsersManagementView()
                            }
                        }
                    }
                }

                Section("Thông báo & Quyền") {
                    HStack {
                        Text("Quyền thông báo")
                        Spacer()
                        Text(notif.isAuthorized ? "Đã bật" : "Chưa bật")
                            .foregroundStyle(notif.isAuthorized ? .green : .orange)
                    }
                    if !notif.isAuthorized {
                        Button("Cấp quyền thông báo") { notif.requestPermission() }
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

                Section("Ứng dụng") {
                    HStack {
                        Text("Phiên bản")
                        Spacer()
                        Text("8.0.0 Native").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Cài đặt")
            .onAppear { notif.refreshStatus() }
            .sheet(isPresented: $showServerEdit) {
                NavigationStack {
                    Form {
                        Section("Địa chỉ kết nối") {
                            TextField("IP nội bộ (vd: http://192.168.1.100:5006)", text: $editLocalURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                            TextField("Tên miền từ xa (vd: https://photos.tenmien.com)", text: $editDomainURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }
                        if let serverMsg {
                            Text(serverMsg).font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Lưu & tự động chọn kết nối tốt nhất") {
                            Task {
                                let (ok, msg) = await api.saveAndTestServers(localRaw: editLocalURL, domainRaw: editDomainURL)
                                await MainActor.run {
                                    serverMsg = msg
                                    if ok { showServerEdit = false }
                                }
                            }
                        }
                    }
                    .navigationTitle("IP & Tên miền")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Đóng") { showServerEdit = false } }
                    }
                }
            }
            .sheet(isPresented: $showChangePw) {
                NavigationStack {
                    Form {
                        PasswordField(title: "Mật khẩu cũ", text: $oldPw)
                        PasswordField(title: "Mật khẩu mới (≥ 6 ký tự)", text: $newPw)
                        if let pwMsg { Text(pwMsg).font(.footnote).foregroundStyle(.secondary) }
                        Button("Lưu mật khẩu") {
                            Task {
                                let (ok, err) = await api.changePassword(old: oldPw, new: newPw)
                                await MainActor.run {
                                    if ok {
                                        KeychainHelper.save(newPw, account: "password")
                                        showChangePw = false
                                    } else {
                                        pwMsg = err ?? "Đổi mật khẩu thất bại"
                                    }
                                }
                            }
                        }
                        .disabled(oldPw.isEmpty || newPw.count < 6)
                    }
                    .navigationTitle("Đổi mật khẩu")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Đóng") { showChangePw = false } }
                    }
                }
            }
        }
    }
}

struct ServerStorageView: View {
    @State private var settings: ServerSettingsInfo?
    @State private var drives: [DriveInfo] = []
    @State private var autoScan = true
    @State private var scanMinutes = 5
    @State private var autoGoogle = false
    @State private var statusMsg: String?

    var body: some View {
        List {
            if let statusMsg {
                Text(statusMsg).font(.footnote).foregroundStyle(.blue)
            }
            if let s = settings {
                Section("Thư mục lưu trữ chính") {
                    Text(s.storage ?? "").font(.footnote).textSelection(.enabled)
                }

                Section("Thư mục theo dõi thêm") {
                    let roots = s.roots ?? []
                    if roots.isEmpty {
                        Text("Chưa thêm thư mục ngoài.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(roots, id: \.self) { rootPath in
                            HStack {
                                Text(rootPath).font(.caption).lineLimit(2)
                                Spacer()
                                Button("Bỏ", role: .destructive) {
                                    Task {
                                        _ = await APIClient.shared.updateServerSettings(["remove_root": rootPath])
                                        await reload()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Section("Tự động hóa máy chủ") {
                    Toggle("Tự động quét thư mục", isOn: $autoScan)
                        .onChange(of: autoScan) { val in
                            Task { _ = await APIClient.shared.updateServerSettings(["auto_scan": val]) }
                        }
                    Stepper("Chu kỳ quét: \(scanMinutes) phút", value: $scanMinutes, in: 1...120)
                        .onChange(of: scanMinutes) { val in
                            Task { _ = await APIClient.shared.updateServerSettings(["interval": val * 60]) }
                        }
                    Toggle("Tự động đẩy lên Google Photos", isOn: $autoGoogle)
                        .onChange(of: autoGoogle) { val in
                            Task { _ = await APIClient.shared.updateServerSettings(["auto_google": val]) }
                        }
                }
            }

            Section("Ổ cứng trên máy chủ") {
                ForEach(drives) { d in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(d.label).font(.headline)
                        Text(d.path).font(.caption).foregroundStyle(.secondary)
                        let used = max(0, d.total - d.free)
                        let pct = d.total > 0 ? Double(used) / Double(d.total) : 0
                        ProgressView(value: pct)
                        Text("Trống \(formatBytes(d.free)) / \(formatBytes(d.total))")
                            .font(.caption2).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button("Đặt lưu chính") {
                                Task {
                                    _ = await APIClient.shared.updateServerSettings(["storage": d.path, "scan": true])
                                    statusMsg = "Đã đặt lưu chính: \(d.path)"
                                    await reload()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("+ Theo dõi") {
                                Task {
                                    _ = await APIClient.shared.updateServerSettings(["add_root": d.path, "scan": true])
                                    statusMsg = "Đã thêm theo dõi: \(d.path)"
                                    await reload()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Lưu trữ máy chủ")
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        settings = await APIClient.shared.fetchServerSettings()
        drives = await APIClient.shared.fetchDrives()
        autoScan = settings?.auto_scan ?? true
        scanMinutes = max(1, (settings?.interval ?? 300) / 60)
        autoGoogle = settings?.auto_google ?? false
    }
}

struct GoogleConfigView: View {
    @State private var cfg: GoogleConfigInfo?
    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var rawJson = ""
    @State private var msg: String?

    var body: some View {
        Form {
            if let cfg {
                Section("Trạng thái") {
                    HStack {
                        Text("Cấu hình")
                        Spacer()
                        Text(cfg.configured ? "Đã cấu hình" : "Chưa cấu hình")
                            .foregroundStyle(cfg.configured ? .green : .orange)
                    }
                    if !cfg.client_id_masked.isEmpty {
                        Text(cfg.client_id_masked).font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Redirect URI").font(.caption).foregroundStyle(.secondary)
                        Text(cfg.redirect_uri).font(.caption2).textSelection(.enabled)
                    }
                    Button("Sao chép Redirect URI") {
                        UIPasteboard.general.string = cfg.redirect_uri
                        msg = "Đã sao chép Redirect URI"
                    }
                }
            }

            Section("Cập nhật Google OAuth") {
                TextField("Client ID", text: $clientId).textInputAutocapitalization(.never).autocorrectionDisabled()
                PasswordField(title: "Client Secret", text: $clientSecret)
                TextField("Hoặc dán nội dung google_client.json", text: $rawJson, axis: .vertical).lineLimit(3...6)
                Button("Lưu & mã hóa API") {
                    Task {
                        let (ok, err) = await APIClient.shared.saveGoogleConfig(clientId: clientId, clientSecret: clientSecret, rawJson: rawJson)
                        await MainActor.run { msg = ok ? "Đã lưu cấu hình Google API" : (err ?? "Lỗi") }
                        cfg = await APIClient.shared.fetchGoogleConfig()
                    }
                }
                if let msg { Text(msg).font(.footnote).foregroundStyle(.secondary) }
            }

            if cfg?.configured == true {
                Section {
                    if let loginURL = APIClient.shared.googleLoginURL() {
                        Link("Kết nối tài khoản Google (Safari)", destination: loginURL)
                    }
                    Button("Xóa cấu hình Google API", role: .destructive) {
                        Task {
                            await APIClient.shared.deleteGoogleConfig()
                            cfg = await APIClient.shared.fetchGoogleConfig()
                        }
                    }
                }
            }
        }
        .navigationTitle("Google Photos API")
        .task { cfg = await APIClient.shared.fetchGoogleConfig() }
    }
}

struct UsersManagementView: View {
    @State private var users: [UserAccount] = []
    @State private var editingUser: UserAccount?
    @State private var showAdd = false

    var body: some View {
        List {
            ForEach(users) { user in
                HStack {
                    Button {
                        editingUser = user
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name).font(.headline).foregroundStyle(.primary)
                            Text("\(user.role) · \(user.perms.count) quyền").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if user.name != APIClient.shared.currentUser?.name {
                        Button(role: .destructive) {
                            Task {
                                _ = await APIClient.shared.deleteUser(name: user.name)
                                users = await APIClient.shared.fetchUsers()
                            }
                        } label: { Image(systemName: "trash") }
                    }
                }
            }
        }
        .navigationTitle("Người dùng")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "person.badge.plus") }
            }
        }
        .sheet(isPresented: $showAdd) {
            UserEditorSheet(existing: nil) {
                Task { users = await APIClient.shared.fetchUsers() }
            }
        }
        .sheet(item: $editingUser) { user in
            UserEditorSheet(existing: user) {
                Task { users = await APIClient.shared.fetchUsers() }
            }
        }
        .task { users = await APIClient.shared.fetchUsers() }
    }
}

struct UserEditorSheet: View {
    let existing: UserAccount?
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var password = ""
    @State private var role = "viewer"
    @State private var perms: Set<String> = ["view", "download"]
    @State private var errMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Thông tin tài khoản") {
                    TextField("Tên đăng nhập", text: $name)
                        .disabled(existing != nil)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasswordField(title: existing == nil ? "Mật khẩu (≥ 6 ký tự)" : "Mật khẩu mới (bỏ trống nếu giữ)", text: $password)
                    Picker("Vai trò", selection: $role) {
                        Text("viewer").tag("viewer")
                        Text("editor").tag("editor")
                        Text("admin").tag("admin")
                    }
                    .onChange(of: role) { newRole in
                        if let def = defaultRolePermissions[newRole] {
                            perms = Set(def)
                        }
                    }
                }

                Section("Phân quyền chi tiết") {
                    ForEach(allPermissionsList, id: \.0) { key, label in
                        Toggle(label, isOn: Binding(
                            get: { role == "admin" ? true : perms.contains(key) },
                            set: { on in
                                if on { perms.insert(key) } else { perms.remove(key) }
                            }
                        ))
                        .disabled(role == "admin")
                    }
                }

                if let errMsg {
                    Text(errMsg).foregroundStyle(.red).font(.footnote)
                }

                Button("Lưu người dùng") {
                    Task {
                        let (ok, err) = await APIClient.shared.saveUser(
                            name: name.trimmingCharacters(in: .whitespaces),
                            role: role,
                            password: password,
                            perms: Array(perms)
                        )
                        await MainActor.run {
                            if ok {
                                onSaved()
                                dismiss()
                            } else {
                                errMsg = err ?? "Lỗi khi lưu"
                            }
                        }
                    }
                }
                .disabled(name.isEmpty || (existing == nil && password.count < 6))
            }
            .navigationTitle(existing == nil ? "Thêm người dùng" : "Sửa người dùng")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
            }
            .onAppear {
                if let u = existing {
                    name = u.name
                    role = u.role
                    perms = Set(u.perms)
                }
            }
        }
    }
}


struct SecurityLogsView: View {
    @State private var logs: [String] = []
    @State private var loading = false

    var body: some View {
        List {
            if loading {
                ProgressView("Đang tải nhật ký...")
            } else if logs.isEmpty {
                Text("Chưa có sự kiện bảo mật nào.").foregroundStyle(.secondary)
            } else {
                ForEach(Array(logs.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Nhật ký bảo mật")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        let res = await APIClient.shared.fetchSecurityLogs()
        await MainActor.run {
            logs = res
            loading = false
        }
    }
}
