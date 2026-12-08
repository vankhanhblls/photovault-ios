import SwiftUI
import Photos

struct BackupView: View {
    @ObservedObject var backup = BackupManager.shared
    @ObservedObject var notif = NotificationManager.shared
    @State private var showResetConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: backup.isRunning ? "icloud.and.arrow.up.fill" : "checkmark.icloud.fill")
                                .font(.title2)
                                .foregroundStyle(backup.isRunning ? .blue : .green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(backup.isRunning ? "Đang sao lưu..." : "Trạng thái sao lưu")
                                    .font(.headline)
                                Text(backup.statusText)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        if backup.isRunning {
                            ProgressView(value: backup.currentProgress)
                                .tint(.blue)
                            HStack {
                                Text(backup.currentFile)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(backup.processedCount)/\(backup.totalPending)")
                                    .font(.caption.monospacedDigit())
                            }
                        }

                        HStack(spacing: 12) {
                            statBox(title: "Trên iPhone", value: "\(backup.totalLibraryCount)", color: .primary)
                            statBox(title: "Đã sao lưu", value: "\(backup.backedUpTotalCount)", color: .green)
                            statBox(title: "Wi-Fi", value: backup.isWiFiConnected ? "Có" : "Không", color: backup.isWiFiConnected ? .blue : .orange)
                        }

                        if let last = backup.lastBackupDate {
                            Text("Lần sao lưu gần nhất: \(last.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if backup.photoAuthStatus != .authorized && backup.photoAuthStatus != .limited {
                            Button {
                                backup.requestPhotoPermission()
                            } label: {
                                Label("Cấp quyền truy cập Thư viện ảnh", systemImage: "photo.on.rectangle.angled")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        } else if backup.isRunning {
                            Button(role: .destructive) {
                                backup.stopBackup()
                            } label: {
                                Label("Dừng sao lưu", systemImage: "stop.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button {
                                backup.startManualBackup()
                            } label: {
                                Label("Sao lưu ngay", systemImage: "icloud.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("Tùy chọn tự động") {
                    Toggle("Tự động sao lưu ảnh/video mới", isOn: $backup.autoBackupEnabled)
                    Toggle("Chỉ sao lưu khi có Wi-Fi", isOn: $backup.wifiOnly)
                    Toggle("Bao gồm cả Video", isOn: $backup.includeVideos)
                    Toggle("Thông báo khi sao lưu xong", isOn: $backup.notifyEnabled)
                        .onChange(of: backup.notifyEnabled) { newVal in
                            if newVal && !notif.isAuthorized {
                                notif.requestPermission()
                            }
                        }
                }

                if !backup.recentLogs.isEmpty {
                    Section("Hoạt động gần đây") {
                        ForEach(backup.recentLogs.prefix(20)) { item in
                            HStack {
                                Text(item.filename)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                Spacer()
                                statusBadge(item.status)
                            }
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        showResetConfirm = true
                    } label: {
                        Label("Đặt lại lịch sử sao lưu", systemImage: "arrow.counterclockwise")
                    }
                } footer: {
                    Text("Đặt lại lịch sử sẽ cho phép ứng dụng quét lại toàn bộ ảnh trên iPhone. Máy chủ vẫn tự động lọc trùng bằng mã SHA1.")
                }
            }
            .navigationTitle("Sao lưu tự động")
            .onAppear {
                backup.refreshLibraryStats()
                notif.refreshStatus()
            }
            .alert("Đặt lại lịch sử sao lưu?", isPresented: $showResetConfirm) {
                Button("Hủy", role: .cancel) {}
                Button("Đặt lại", role: .destructive) {
                    backup.resetBackupHistory()
                }
            } message: {
                Text("Ứng dụng sẽ kiểm tra lại toàn bộ ảnh và video trên iPhone ở lần sao lưu tiếp theo.")
            }
        }
    }

    private func statBox(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private func statusBadge(_ status: String) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case "ok": return ("Đã tải lên", .green)
            case "dup": return ("Đã có", .secondary)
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
