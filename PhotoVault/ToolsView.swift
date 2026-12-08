import SwiftUI

struct ToolsView: View {
    @ObservedObject var api = APIClient.shared
    @State private var stats: StatsInfo?

    var body: some View {
        NavigationStack {
            List {
                Section("Bộ sưu tập") {
                    NavigationLink {
                        GalleryView(viewMode: "fav", albumId: nil, title: "Yêu thích")
                    } label: {
                        Label("Yêu thích", systemImage: "star.fill").badge(stats?.favorites ?? 0)
                    }

                    NavigationLink {
                        GalleryView(viewMode: "video", albumId: nil, title: "Video")
                    } label: {
                        Label("Video", systemImage: "video.fill").badge(stats?.videos ?? 0)
                    }

                    NavigationLink {
                        GalleryView(viewMode: "trash", albumId: nil, title: "Thùng rác")
                    } label: {
                        Label("Thùng rác", systemImage: "trash").badge(stats?.trash ?? 0)
                    }
                }

                Section("Công cụ quản lý") {
                    NavigationLink { DuplicatesView() } label: {
                        Label("Lọc tệp trùng lặp", systemImage: "doc.on.doc")
                    }
                    NavigationLink { LargeFilesView() } label: {
                        Label("Tệp dung lượng lớn", systemImage: "externaldrive.badge.timemachine")
                    }

                    if api.currentUser?.has("edit") == true {
                        NavigationLink { SharesListView() } label: {
                            Label("Liên kết chia sẻ", systemImage: "link")
                        }
                    }
                }

                if let stats {
                    Section("Dung lượng máy chủ") {
                        HStack {
                            Text("Tổng số tệp")
                            Spacer()
                            Text("\(stats.total) (\(formatBytes(stats.total_size)))").foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Ảnh / Video")
                            Spacer()
                            Text("\(stats.images) ảnh · \(stats.videos) video").foregroundStyle(.secondary)
                        }
                        if stats.disk_total > 0 {
                            let pct = Double(stats.disk_used) / Double(stats.disk_total)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Ổ đĩa lưu trữ")
                                    Spacer()
                                    Text("\(Int(pct * 100))%").fontWeight(.semibold)
                                }
                                ProgressView(value: pct)
                                    .tint(pct > 0.9 ? .red : (pct > 0.8 ? .orange : .blue))
                                Text("Đã dùng \(formatBytes(stats.disk_used)) / \(formatBytes(stats.disk_total)) · Trống \(formatBytes(stats.disk_free))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Tiện ích")
            .refreshable { stats = await APIClient.shared.fetchStats() }
            .onChange(of: api.dataRevision) { _ in
                Task { stats = await APIClient.shared.fetchStats() }
            }
            .task { stats = await APIClient.shared.fetchStats() }
        }
    }
}

struct DuplicatesView: View {
    @State private var mode = "name"
    @State private var result: DuplicateResult?
    @State private var flatItems: [MediaItem] = []
    @State private var viewerIndex: Int?
    @State private var loading = false
    @State private var showConfirmDelete = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Chế độ", selection: $mode) {
                Text("Tên").tag("name")
                Text("Dung lượng").tag("size")
                Text("Tên + Size").tag("both")
                Text("SHA1").tag("sha1")
            }
            .pickerStyle(.segmented)
            .padding()
            .onChange(of: mode) { _ in Task { await load() } }

            if loading {
                Spacer()
                ProgressView("Đang quét tệp trùng...")
                Spacer()
            } else if let res = result, !res.groups.isEmpty {
                List {
                    Section {
                        HStack {
                            Text("\(res.totalGroups) nhóm · \(res.totalItems) tệp").font(.subheadline)
                            Spacer()
                            if APIClient.shared.currentUser?.has("delete") == true {
                                Button("Xóa bản thừa", role: .destructive) { showConfirmDelete = true }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }

                    ForEach(res.groups) { group in
                        Section(group.label) {
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    if let fIdx = flatItems.firstIndex(where: { $0.id == item.id }) {
                                        viewerIndex = fIdx
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        AuthImage(
                                            url: APIClient.shared.thumbURL(id: item.id),
                                            videoFallbackURL: item.isVideo ? APIClient.shared.fileURL(id: item.id) : nil,
                                            contentMode: .fill
                                        )
                                        .frame(width: 48, height: 48)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        VStack(alignment: .leading) {
                                            Text(item.name).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                            Text(formatBytes(item.size)).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if idx == 0 {
                                            Text("Gốc")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Color.green.opacity(0.15), in: Capsule())
                                                .foregroundStyle(.green)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Spacer()
                Text("Không tìm thấy tệp trùng nào.").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .navigationTitle("Lọc tệp trùng")
        .alert("Chuyển tất cả bản trùng thừa vào thùng rác?", isPresented: $showConfirmDelete) {
            Button("Hủy", role: .cancel) {}
            Button("Xóa bản thừa", role: .destructive) {
                if let res = result { deleteExtras(res) }
            }
        } message: {
            Text("Mỗi nhóm trùng sẽ giữ lại 1 bản gốc cũ nhất.")
        }
        .fullScreenCover(isPresented: Binding(
            get: { viewerIndex != nil },
            set: { if !$0 { viewerIndex = nil } }
        )) {
            if let idx = viewerIndex {
                MediaViewerView(items: $flatItems, currentIndex: idx, isTrashView: false) {
                    Task { await load() }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        loading = true
        let res = await APIClient.shared.fetchDuplicates(mode: mode)
        await MainActor.run {
            result = res
            flatItems = res?.groups.flatMap { $0.items } ?? []
            loading = false
        }
    }

    private func deleteExtras(_ res: DuplicateResult) {
        let extraIDs = res.groups.flatMap { $0.items.dropFirst().map { $0.id } }
        guard !extraIDs.isEmpty else { return }
        Task {
            _ = await APIClient.shared.mediaAction(ids: extraIDs, op: "trash")
            await load()
        }
    }
}

struct SharesListView: View {
    @State private var shares: [ShareLinkItem] = []

    var body: some View {
        List {
            if shares.isEmpty {
                Text("Chưa có liên kết chia sẻ nào.").foregroundStyle(.secondary)
            } else {
                ForEach(shares) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.title.isEmpty ? "Ảnh & Video chia sẻ" : item.title).font(.headline)
                            Spacer()
                            Text(item.expired ? "Hết hạn" : "Hoạt động")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((item.expired ? Color.red : Color.green).opacity(0.15), in: Capsule())
                                .foregroundStyle(item.expired ? .red : .green)
                        }
                        Text("\(item.count) mục · \(item.views) lượt xem\(item.has_password ? " · 🔒 Có mật khẩu" : "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(item.url).font(.caption2).foregroundStyle(.blue).lineLimit(1)
                        HStack(spacing: 6) {
                            if let loc = item.url_local, !loc.isEmpty {
                                Button("Copy IP") { UIPasteboard.general.string = loc }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                            if let dom = item.url_domain, !dom.isEmpty {
                                Button("Copy Domain") { UIPasteboard.general.string = dom }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                            } else {
                                Button("Sao chép") { UIPasteboard.general.string = item.url }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                            if let url = URL(string: item.url) {
                                Link("Mở", destination: url)
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                            Button("Thu hồi", role: .destructive) {
                                Task {
                                    await APIClient.shared.deleteShare(token: item.token)
                                    shares = await APIClient.shared.fetchShares()
                                }
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Liên kết chia sẻ")
        .refreshable { shares = await APIClient.shared.fetchShares() }
        .task { shares = await APIClient.shared.fetchShares() }
    }
}


struct LargeFilesView: View {
    @State private var minMB: Int = 20
    @State private var items: [MediaItem] = []
    @State private var totalSize: Int64 = 0
    @State private var loading: Bool = false
    @State private var viewerIndex: Int?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Ngưỡng dung lượng", selection: $minMB) {
                Text("≥ 5 MB").tag(5)
                Text("≥ 20 MB").tag(20)
                Text("≥ 50 MB").tag(50)
                Text("≥ 100 MB").tag(100)
                Text("Top 100").tag(0)
            }
            .pickerStyle(.segmented)
            .padding()
            .onChange(of: minMB) { _ in Task { await load() } }

            if loading {
                Spacer()
                ProgressView("Đang quét tệp dung lượng lớn...")
                Spacer()
            } else if items.isEmpty {
                Spacer()
                Text("Không có tệp nào đạt mức dung lượng này.").foregroundStyle(.secondary)
                Spacer()
            } else {
                List {
                    Section("Tổng cộng \(items.count) tệp · \(formatBytes(totalSize))") {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                viewerIndex = idx
                            } label: {
                                HStack(spacing: 12) {
                                    AuthImage(
                                        url: APIClient.shared.thumbURL(id: item.id),
                                        videoFallbackURL: item.isVideo ? APIClient.shared.fileURL(id: item.id) : nil,
                                        contentMode: .fill
                                    )
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                        Text("\(item.isVideo ? "Video" : "Ảnh") · \(formatBytes(item.size))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                if APIClient.shared.currentUser?.has("delete") == true {
                                    Button(role: .destructive) {
                                        Task {
                                            _ = await APIClient.shared.mediaAction(ids: [item.id], op: "trash")
                                            await load()
                                        }
                                    } label: { Label("Xóa", systemImage: "trash") }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Tệp dung lượng lớn")
        .fullScreenCover(isPresented: Binding(
            get: { viewerIndex != nil },
            set: { if !$0 { viewerIndex = nil } }
        )) {
            if let idx = viewerIndex {
                MediaViewerView(items: $items, currentIndex: idx, isTrashView: false) {
                    Task { await load() }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        loading = true
        let res = await APIClient.shared.fetchLargeFiles(minMB: minMB, limit: 100)
        await MainActor.run {
            items = res?.items ?? []
            totalSize = res?.totalSize ?? 0
            loading = false
        }
    }
}
