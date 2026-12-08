import SwiftUI
import PhotosUI

struct GalleryView: View {
    let viewMode: String
    let albumId: Int?
    let title: String

    @State private var items: [MediaItem] = []
    @State private var totalCount: Int = 0
    @State private var hasMore: Bool = false
    @State private var loading: Bool = false
    @State private var searchText: String = ""
    @State private var kindFilter: String = ""
    @State private var cloudFilter: String = ""
    @State private var sortKey: String = "new"
    @State private var yearFilter: String = ""
    @State private var availableYears: [Int] = []

    @State private var selectMode: Bool = false
    @State private var selectedIDs: Set<Int> = []
    @State private var viewerIndex: Int?
    @State private var showFilterSheet: Bool = false
    @State private var showAlbumPicker: Bool = false
    @State private var showShareSheet: Bool = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var uploadStatus: String?

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    private var groupedSections: [(String, [MediaItem])] {
        if sortKey != "new" && sortKey != "old" {
            return [("", items)]
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "vi_VN")
        df.dateStyle = .medium
        var order: [String] = []
        var map: [String: [MediaItem]] = [:]
        for item in items {
            let key = df.string(from: item.date)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(item)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let uploadStatus {
                HStack {
                    ProgressView().scaleEffect(0.8)
                    Text(uploadStatus).font(.caption)
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(Color.blue.opacity(0.12))
            }

            if viewMode == "all" {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip("Tất cả", active: kindFilter.isEmpty && cloudFilter.isEmpty) {
                            kindFilter = ""
                            cloudFilter = ""
                            Task { await load(reset: true) }
                        }
                        filterChip("Ảnh", active: kindFilter == "image") {
                            kindFilter = kindFilter == "image" ? "" : "image"
                            Task { await load(reset: true) }
                        }
                        filterChip("Video", active: kindFilter == "video") {
                            kindFilter = kindFilter == "video" ? "" : "video"
                            Task { await load(reset: true) }
                        }
                        filterChip("Đã lên Google", active: cloudFilter == "done") {
                            cloudFilter = cloudFilter == "done" ? "" : "done"
                            Task { await load(reset: true) }
                        }
                        filterChip("Lọc nâng cao", active: !yearFilter.isEmpty || sortKey != "new") {
                            showFilterSheet = true
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }

            ScrollView {
                if items.isEmpty && !loading {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                        Text("Không có ảnh hoặc video nào")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 80)
                } else {
                    LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                        ForEach(groupedSections, id: \.0) { sectionTitle, sectionItems in
                            Section {
                                LazyVGrid(columns: columns, spacing: 2) {
                                    ForEach(sectionItems) { item in
                                        mediaCell(item)
                                    }
                                }
                            } header: {
                                if !sectionTitle.isEmpty {
                                    HStack {
                                        Text(sectionTitle)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(.ultraThinMaterial)
                                }
                            }
                        }

                        if hasMore {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .onAppear {
                                        Task { await load(reset: false) }
                                    }
                                Spacer()
                            }
                            .padding()
                        } else if !items.isEmpty {
                            HStack {
                                Spacer()
                                Text("Tổng cộng \(items.count)/\(totalCount) mục")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.vertical, 16)
                        }
                    }
                }
            }
            .refreshable {
                await load(reset: true)
            }

            if selectMode {
                selectionBar
            }
        }
        .navigationTitle(selectMode ? "\(selectedIDs.count) đã chọn" : title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Tìm tên tệp, ghi chú...")
        .onChange(of: searchText) { _ in
            Task { await load(reset: true) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if viewMode == "all" && !selectMode && APIClient.shared.currentUser?.has("upload") == true {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .any(of: [.images, .videos])) {
                        Image(systemName: "plus.circle")
                    }
                }
                Button(selectMode ? "Xong" : "Chọn") {
                    selectMode.toggle()
                    if !selectMode { selectedIDs.removeAll() }
                }
            }
        }
        .onChange(of: pickerItems) { newItems in
            if !newItems.isEmpty {
                Task { await uploadPickedItems(newItems) }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { viewerIndex != nil },
            set: { if !$0 { viewerIndex = nil } }
        )) {
            if let idx = viewerIndex {
                MediaViewerView(items: $items, currentIndex: idx, isTrashView: viewMode == "trash") {
                    Task { await load(reset: true) }
                }
            }
        }
        .sheet(isPresented: $showFilterSheet) {
            NavigationStack {
                Form {
                    Picker("Sắp xếp", selection: $sortKey) {
                        Text("Mới nhất").tag("new")
                        Text("Cũ nhất").tag("old")
                        Text("Tên A-Z").tag("name")
                        Text("Dung lượng lớn").tag("big")
                        Text("Dung lượng nhỏ").tag("small")
                    }
                    Picker("Năm", selection: $yearFilter) {
                        Text("Mọi năm").tag("")
                        ForEach(availableYears, id: \.self) { y in
                            Text("\(y)").tag("\(y)")
                        }
                    }
                    Picker("Google Photos", selection: $cloudFilter) {
                        Text("Mọi trạng thái").tag("")
                        Text("Đã tải lên").tag("done")
                        Text("Chưa tải lên").tag("none")
                        Text("Lỗi").tag("error")
                    }
                }
                .navigationTitle("Bộ lọc")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Áp dụng") {
                            showFilterSheet = false
                            Task { await load(reset: true) }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showAlbumPicker) {
            AlbumPickerSheet(ids: Array(selectedIDs)) {
                selectMode = false
                selectedIDs.removeAll()
            }
        }
        .sheet(isPresented: $showShareSheet) {
            CreateShareSheet(ids: Array(selectedIDs))
        }
        .task {
            if items.isEmpty {
                await load(reset: true)
            }
        }
    }

    private func filterChip(_ text: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.blue : Color(.secondarySystemBackground), in: Capsule())
                .foregroundStyle(active ? .white : .primary)
        }
    }

    private func mediaCell(_ item: MediaItem) -> some View {
        let isSelected = selectedIDs.contains(item.id)
        return GeometryReader { geo in
            ZStack(alignment: .bottomTrailing) {
                AuthImage(url: APIClient.shared.thumbURL(id: item.id), contentMode: .fill)
                    .frame(width: geo.size.width, height: geo.size.width)
                    .clipped()
                    .opacity(isSelected ? 0.7 : 1.0)

                if item.isVideo {
                    Image(systemName: "play.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(4)
                }

                if item.fav {
                    VStack {
                        Spacer()
                        HStack {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(.yellow)
                                .shadow(radius: 2)
                                .padding(4)
                            Spacer()
                        }
                    }
                }

                if selectMode {
                    VStack {
                        HStack {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? .blue : .white)
                                .background(Circle().fill(isSelected ? .white : .black.opacity(0.3)))
                                .padding(4)
                            Spacer()
                        }
                        Spacer()
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if selectMode {
                    if isSelected { selectedIDs.remove(item.id) }
                    else { selectedIDs.insert(item.id) }
                } else if let idx = items.firstIndex(where: { $0.id == item.id }) {
                    viewerIndex = idx
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var selectionBar: some View {
        HStack(spacing: 18) {
            if viewMode == "trash" {
                Button("Khôi phục") { runBulkAction("restore") }
                    .disabled(selectedIDs.isEmpty)
                Spacer()
                Button("Xóa vĩnh viễn", role: .destructive) { runBulkAction("purge") }
                    .disabled(selectedIDs.isEmpty)
            } else {
                if APIClient.shared.currentUser?.has("edit") == true {
                    Button { runBulkAction("fav") } label: { Image(systemName: "star") }
                    Button { showAlbumPicker = true } label: { Image(systemName: "rectangle.stack.badge.plus") }
                    Button { showShareSheet = true } label: { Image(systemName: "link.badge.plus") }
                }
                if APIClient.shared.currentUser?.has("google") == true {
                    Button {
                        let ids = Array(selectedIDs)
                        Task {
                            _ = await APIClient.shared.triggerGoogleSync(ids: ids)
                            await MainActor.run {
                                selectMode = false
                                selectedIDs.removeAll()
                            }
                        }
                    } label: { Image(systemName: "icloud.and.arrow.up") }
                }
                Spacer()
                if APIClient.shared.currentUser?.has("delete") == true {
                    Button(role: .destructive) { runBulkAction("trash") } label: { Image(systemName: "trash") }
                }
            }
        }
        .disabled(selectedIDs.isEmpty)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private func load(reset: Bool) async {
        if loading { return }
        loading = true
        let offset = reset ? 0 : items.count
        if let res = await APIClient.shared.fetchMedia(
            view: viewMode,
            albumId: albumId,
            offset: offset,
            limit: 80,
            kind: kindFilter,
            cloud: cloudFilter,
            year: yearFilter,
            sort: sortKey,
            query: searchText,
            includeMeta: reset
        ) {
            await MainActor.run {
                if reset {
                    items = res.items
                    if !res.years.isEmpty { availableYears = res.years }
                } else {
                    items.append(contentsOf: res.items)
                }
                totalCount = res.total
                hasMore = res.hasMore
            }
        }
        await MainActor.run { loading = false }
    }

    private func runBulkAction(_ op: String) {
        let ids = Array(selectedIDs)
        Task {
            _ = await APIClient.shared.mediaAction(ids: ids, op: op)
            await MainActor.run {
                selectMode = false
                selectedIDs.removeAll()
            }
            await load(reset: true)
        }
    }

    private func uploadPickedItems(_ picked: [PhotosPickerItem]) async {
        await MainActor.run { uploadStatus = "Đang tải lên 0/\(picked.count)..." }
        var done = 0
        for item in picked {
            done += 1
            await MainActor.run { uploadStatus = "Đang tải lên \(done)/\(picked.count)..." }
            if let data = try? await item.loadTransferable(type: Data.self) {
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let filename = "IMG_\(Int(Date().timeIntervalSince1970))_\(done).\(ext)"
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
                try? data.write(to: tmp)
                _ = await APIClient.shared.uploadFile(fileURL: tmp, filename: filename, mtimeMs: Int64(Date().timeIntervalSince1970 * 1000))
                try? FileManager.default.removeItem(at: tmp)
            }
        }
        await MainActor.run {
            pickerItems = []
            uploadStatus = nil
        }
        NotificationManager.shared.send(title: "Tải lên hoàn tất", body: "Đã tải lên \(picked.count) tệp vào PhotoVault.")
        await load(reset: true)
    }
}

struct AlbumPickerSheet: View {
    let ids: [Int]
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [AlbumItem] = []

    var body: some View {
        NavigationStack {
            List(albums) { album in
                Button {
                    Task {
                        _ = await APIClient.shared.updateAlbumMedia(albumId: album.id, ids: ids, op: "add")
                        await MainActor.run {
                            onDone()
                            dismiss()
                        }
                    }
                } label: {
                    HStack {
                        Text(album.name)
                        Spacer()
                        Text("\(album.n) mục").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Thêm vào album")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .task { albums = await APIClient.shared.fetchAlbums() }
        }
    }
}
