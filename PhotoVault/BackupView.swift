import SwiftUI
import Photos

struct BackupView: View {
    @ObservedObject var backup = BackupManager.shared
    @ObservedObject var notif = NotificationManager.shared
    @State private var serverStatus: ServerStatusInfo?
    @State private var showResetConfirm = false
    @State private var actionMsg: String?

    var body: some View {
        NavigationStack {
            List {
                iphoneBackupSection
                if let st = serverStatus {
                    serverSyncSection(st)
                    if !st.recent.isEmpty {
                        Section("Hoạt động Google Photos gần đây") {
                            ForEach(st.recent.prefix(10)) { item in
                                HStack {
                                    Text(item.name).font(.subheadline).lineLimit(1)
                                    Spacer()
                                    statusBadge(item.status)
                                }
                            }
                        }
                    }
                }
                if !backup.recentLogs.isEmpty {
                    Section("Hoạt động sao lưu iPhone") {
                        ForEach(backup.recentLogs.prefix(15)) { item in
                            HStack {
                                Text(item.filename).font(.subheadline).lineLimit(1)
                                Spacer()
                                statusBadge(item.status)
                            }
                        }
                    }
                }
                Section("Công cụ thư viện iPhone") {
                    Button {
                        Task {
                            let matched = await backup.syncBackupStatusWithServer()
                            await MainActor.run {
                                actionMsg = matched > 0
                                    ? "Đã đối chiếu thêm \(matched) tệp có sẵn trên máy chủ."
                                    : "Trạng thái sao lưu đã khớp với máy chủ."
                            }
                        }
                    } label: {
                        HStack {
                            Label("Đối chiếu trạng thái với máy chủ", systemImage: "arrow.triangle.2.circlepath.icloud")
                            Spacer()
                            if backup.isSyncingServerStatus { ProgressView().scaleEffect(0.8) }
                        }
                    }
                    .disabled(backup.isSyncingServerStatus)

                    Button {
                        Task {
                            let (_, _, msg) = await backup.freeUpSpace()
                            await MainActor.run { actionMsg = msg }
                        }
                    } label: {
                        Label("Giải phóng dung lượng iPhone", systemImage: "sparkles.rectangle.stack")
                    }
                    .disabled(backup.backedUpTotalCount == 0 || backup.isRunning)

                    Button(role: .destructive) { showResetConfirm = true } label: {
                        Label("Đặt lại lịch sử sao lưu", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle("Sao lưu")
            .refreshable {
                backup.refreshLibraryStats()
                serverStatus = await APIClient.shared.fetchStatus()
            }
            .task {
                backup.refreshLibraryStats()
                serverStatus = await APIClient.shared.fetchStatus()
            }
            .alert("Đặt lại lịch sử sao lưu?", isPresented: $showResetConfirm) {
                Button("Hủy", role: .cancel) {}
                Button("Đặt lại", role: .destructive) { backup.resetBackupHistory() }
            }
        }
    }

    private var iphoneBackupSection: some View {
        Section("Sao lưu từ iPhone này") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: backup.isRunning ? "icloud.and.arrow.up.fill" : "checkmark.icloud.fill")
                        .font(.title2)
                        .foregroundStyle(backup.isRunning ? .blue : .green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(backup.isRunning ? "Đang sao lưu..." : "Trạng thái sao lưu").font(.headline)
                        Text(backup.statusText).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if backup.isRunning {
                    ProgressView(value: backup.currentProgress).tint(.blue)
                    HStack {
                        Text(backup.currentFile).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text("\(backup.processedCount)/\(backup.totalPending)").font(.caption.monospacedDigit())
                    }
                }

                HStack(spacing: 10) {
                    statBox(title: "Trên iPhone", value: "\(backup.totalLibraryCount)", color: .primary)
                    statBox(title: "Đã sao lưu", value: "\(backup.backedUpTotalCount)", color: .green)
                    statBox(title: "Wi-Fi", value: backup.isWiFiConnected ? "Có" : "Không", color: backup.isWiFiConnected ? .blue : .orange)
                }

                if backup.photoAuthStatus != .authorized && backup.photoAuthStatus != .limited {
                    Button { backup.requestPhotoPermission() } label: {
                        Label("Cấp quyền Thư viện ảnh", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else if backup.isRunning {
                    Button(role: .destructive) { backup.stopBackup() } label: {
                        Label("Dừng sao lưu", systemImage: "stop.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button { backup.startManualBackup() } label: {
                        Label("Sao lưu ngay", systemImage: "icloud.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.vertical, 6)

            Toggle("Tự động sao lưu ảnh/video mới", isOn: $backup.autoBackupEnabled)
            Toggle("Chỉ sao lưu khi có Wi-Fi", isOn: $backup.wifiOnly)
            Toggle("Bao gồm cả Video", isOn: $backup.includeVideos)
            Toggle("Thông báo tiến trình & ảnh mới", isOn: $backup.notifyEnabled)
                .onChange(of: backup.notifyEnabled) { newVal in
                    if newVal && !notif.isAuthorized { notif.requestPermission() }
                }
        }
    }

    private func serverSyncSection(_ st: ServerStatusInfo) -> some View {
        Section("Máy chủ & Google Photos") {
            if let actionMsg {
                Text(actionMsg).font(.footnote).foregroundStyle(.blue)
            }
            if st.gRunning {
                let pct = st.gTotal > 0 ? Double(st.gSent) / Double(st.gTotal) : 0
                VStack(alignment: .leading, spacing: 4) {
                    Text("Đang tải lên Google: \(st.gCur)").font(.caption)
                    ProgressView(value: pct)
                }
            } else if st.gPulling {
                let pct = st.gPullTotal > 0 ? Double(st.gPullDone) / Double(st.gPullTotal) : 0
                VStack(alignment: .leading, spacing: 4) {
                    Text("Đang tải từ Google về: \(st.gPullDone)/\(st.gPullTotal)").font(.caption)
                    ProgressView(value: pct)
                }
            } else if st.gImporting {
                let pct = st.gImpTotal > 0 ? Double(st.gImpDone) / Double(st.gImpTotal) : 0
                VStack(alignment: .leading, spacing: 4) {
                    Text("Đang nhập Google Picker: \(st.gImpDone)/\(st.gImpTotal)").font(.caption)
                    ProgressView(value: pct)
                }
            }

            HStack {
                Text("Đã lên Google Photos")
                Spacer()
                Text("\(st.doneCount)").foregroundStyle(.green)
            }
            HStack {
                Text("Đang chờ / Chưa lên")
                Spacer()
                Text("\(st.pendingCount + st.uploadingCount) / \(st.noneCount)").foregroundStyle(.secondary)
            }
            if st.errorCount > 0 {
                HStack {
                    Text("Lỗi Google Photos")
                    Spacer()
                    Text("\(st.errorCount)").foregroundStyle(.red)
                }
            }
            if !st.scanMsg.isEmpty {
                Text("Quét máy chủ: \(st.scanMsg) (mới \(st.scanFound))").font(.caption).foregroundStyle(.secondary)
            }

            if APIClient.shared.currentUser?.has("settings") == true {
                Button {
                    Task {
                        _ = await APIClient.shared.triggerScan(prune: false)
                        actionMsg = "Đã bắt đầu quét thư mục máy chủ"
                        serverStatus = await APIClient.shared.fetchStatus()
                    }
                } label: {
                    Label(st.scanRunning ? "Đang quét thư mục..." : "Quét thư mục máy chủ ngay", systemImage: "arrow.triangle.2.circlepath")
                }
                Button {
                    Task {
                        _ = await APIClient.shared.triggerScan(prune: true)
                        actionMsg = "Đang quét & dọn tệp đã xóa..."
                        serverStatus = await APIClient.shared.fetchStatus()
                    }
                } label: {
                    Label("Quét & dọn tệp đã xóa", systemImage: "sparkles")
                }
            }

            if APIClient.shared.currentUser?.has("google") == true {
                if st.gConnected {
                    Button {
                        Task {
                            _ = await APIClient.shared.triggerGoogleSync()
                            actionMsg = "Đã bắt đầu tải tất cả lên Google Photos"
                            serverStatus = await APIClient.shared.fetchStatus()
                        }
                    } label: {
                        Label("Tải tất cả lên Google Photos", systemImage: "icloud.and.arrow.up")
                    }
                    if st.errorCount > 0 {
                        Button {
                            Task {
                                _ = await APIClient.shared.triggerGoogleSync(retry: true)
                                actionMsg = "Đang thử lại các mục lỗi..."
                                serverStatus = await APIClient.shared.fetchStatus()
                            }
                        } label: {
                            Label("Thử lại mục lỗi Google", systemImage: "arrow.clockwise")
                        }
                    }
                    Button {
                        Task {
                            _ = await APIClient.shared.triggerGooglePull()
                            actionMsg = "Đang đồng bộ từ Google Photos về..."
                            serverStatus = await APIClient.shared.fetchStatus()
                        }
                    } label: {
                        Label("Đồng bộ từ Google Photos về", systemImage: "icloud.and.arrow.down")
                    }
                    Button {
                        Task {
                            let (uri, err) = await APIClient.shared.googlePickerStart()
                            await MainActor.run {
                                if let uri, let url = URL(string: uri) {
                                    UIApplication.shared.open(url)
                                    actionMsg = "Sau khi chọn ảnh trên Google, bấm Nhập ảnh đã chọn."
                                } else {
                                    actionMsg = err
                                }
                            }
                        }
                    } label: {
                        Label("Chọn ảnh từ Google Photos", systemImage: "photo.badge.plus")
                    }
                    Button {
                        Task {
                            let (_, msg) = await APIClient.shared.googlePickerImport()
                            await MainActor.run { actionMsg = msg }
                            serverStatus = await APIClient.shared.fetchStatus()
                        }
                    } label: {
                        Label("Nhập ảnh đã chọn (Google Picker)", systemImage: "square.and.arrow.down.on.square")
                    }
                    Button(role: .destructive) {
                        Task {
                            _ = await APIClient.shared.googleLogout()
                            serverStatus = await APIClient.shared.fetchStatus()
                        }
                    } label: {
                        Label("Ngắt kết nối Google Photos", systemImage: "xmark.icloud")
                    }
                } else if st.gConfigured, let loginURL = APIClient.shared.googleLoginURL() {
                    Link(destination: loginURL) {
                        Label("Kết nối tài khoản Google (Safari)", systemImage: "link.icloud")
                    }
                }
            }
        }
    }

    private func statBox(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private func statusBadge(_ status: String) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case "ok", "done": return ("Đã tải lên", .green)
            case "dup": return ("Đã có", .secondary)
            case "uploading": return ("Đang tải", .blue)
            case "pending": return ("Đang chờ", .orange)
            case "skip": return ("Bỏ qua", .orange)
            default: return ("Lỗi", .red)
            }
        }()
        return Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
