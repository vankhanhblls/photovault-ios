import SwiftUI

struct SettingsView: View {
    @ObservedObject var api = APIClient.shared
    @ObservedObject var notif = NotificationManager.shared
    @State private var showChangePw = false
    @State private var oldPw = ""
    @State private var newPw = ""
    @State private var pwMsg: String?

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
                            Text("Máy chủ")
                            Spacer()
                            Text(api.serverURL).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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

                if api.currentUser?.has("users") == true {
                    Section("Quản trị") {
                        NavigationLink("Quản lý người dùng") {
                            UsersManagementView()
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
                        Text("3.0.0 Native").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Cài đặt")
            .onAppear { notif.refreshStatus() }
            .sheet(isPresented: $showChangePw) {
                NavigationStack {
                    Form {
                        SecureField("Mật khẩu cũ", text: $oldPw)
                        SecureField("Mật khẩu mới (≥ 6 ký tự)", text: $newPw)
                        if let pwMsg {
                            Text(pwMsg).font(.footnote).foregroundStyle(.secondary)
                        }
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
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Đóng") { showChangePw = false }
                        }
                    }
                }
            }
        }
    }
}

struct UsersManagementView: View {
    @State private var users: [UserAccount] = []
    @State private var showAdd = false
    @State private var newName = ""
    @State private var newPass = ""
    @State private var newRole = "viewer"

    var body: some View {
        List {
            ForEach(users) { user in
                HStack {
                    VStack(alignment: .leading) {
                        Text(user.name).font(.headline)
                        Text(user.role).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if user.name != APIClient.shared.currentUser?.name {
                        Button(role: .destructive) {
                            Task {
                                _ = await APIClient.shared.deleteUser(name: user.name)
                                users = await APIClient.shared.fetchUsers()
                            }
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Người dùng")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    newPass = ""
                    newRole = "viewer"
                    showAdd = true
                } label: {
                    Image(systemName: "person.badge.plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                Form {
                    TextField("Tên đăng nhập", text: $newName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Mật khẩu (≥ 6 ký tự)", text: $newPass)
                    Picker("Vai trò", selection: $newRole) {
                        Text("viewer").tag("viewer")
                        Text("editor").tag("editor")
                        Text("admin").tag("admin")
                    }
                    Button("Thêm người dùng") {
                        Task {
                            _ = await APIClient.shared.saveUser(name: newName, role: newRole, password: newPass)
                            users = await APIClient.shared.fetchUsers()
                            showAdd = false
                        }
                    }
                    .disabled(newName.isEmpty || newPass.count < 6)
                }
                .navigationTitle("Thêm người dùng")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Đóng") { showAdd = false }
                    }
                }
            }
        }
        .task { users = await APIClient.shared.fetchUsers() }
    }
}
