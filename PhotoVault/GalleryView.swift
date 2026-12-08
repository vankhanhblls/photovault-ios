import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PickedMediaFile: Transferable {
    let url: URL
    let ext: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest, ext: ext)
        }
        FileRepresentation(importedContentType: .image) { received in
            let ext = received.file.pathExtension.isEmpty ? "jpg" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest, ext: ext)
        }
    }
}

struct GalleryView: View {
    let viewMode: String
    let albumId: Int?
    let title: String

    @ObservedObject var api = APIClient.shared
    @ObservedObject var backup = BackupManager.shared
    @AppStorage("pv_grid_cols") private var gridCols: Int = 4

    @State private var items: [MediaItem] = []
    @State private var totalCount: Int = 0
    @State private var hasMore: Bool = false
    @State private var loading: Bool = false
    @State private var activeReqId: Int = 0
    @State private var searchText: String = ""
    @State private var searchTask: Task<Void, Never>?
    @State private var kindFilter: String = ""
    @State private var cloudFilter: String = ""
    @State private var sortKey: String = "new"
    @State private var groupMode: String = "day"
    @State private var yearFilter: String = ""
    @State private var monthFilter: String = ""
    @State private var useDateRange: Bool = false
    @State private var fromDate: Date = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var toDate: Date = Date()
    @State private var availableYears: [Int] = []

    @State private var selectMode: Bool = false
    @State private var selectedIDs: Set<Int> = []
    @State private var viewerIndex: Int?
    @State private var showFilterSheet: Bool = false
    @State private var albumPickerIDs: [Int]?
    @State private var shareLinkIDs: [Int]?
    @State private var infoItem: MediaItem?
    @State private var shareFileURL: URL?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var uploadStatus: String?
    @State private var showEmptyTrashConfirm: Bool = false

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: max(3, min(5, gridCols)))
    }

    private var groupedSections: [(String, [MediaItem])] {
        if sortKey != "new" && sortKey != "old" {
            return [("", items)]
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "vi_VN")
        if groupMode == "year" {
            df.dateFormat = "'Năm' yyyy"
        } else if groupMode == "month" {
            df.dateFormat = "'Tháng' M, yyyy"
        } else {
            df.dateStyle = .medium
        }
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
        mainContent
            .navigationTitle(selectMode ? "\(selectedIDs.count) đã chọn" : title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Tìm tên tệp, ghi chú...")
            .onChange(of: searchText) { _ in
                searchTask?.cancel()
                searchTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if !Task.isCancelled {
                        await load(reset: true)
                    }
                }
            }
            .onChange(of: api.dataRevision) { _ in
                if viewerIndex == nil && !selectMode {
                    Task { await load(reset: true) }
                }
            }
            .toolbar { toolbarContent }
            .alert("Dọn sạch thùng rác?", isPresented: $showEmptyTrashConfirm) {
                Button("Hủy", role: .cancel) {}
                Button("Xóa vĩnh viễn", role: .destructive) {
                    Task {
                        _ = await APIClient.shared.mediaAction(ids: [], op: "empty")
                        await load(reset: true)
                    }
                }
            } message: {
                Text("Toàn bộ tệp trong thùng rác sẽ bị xóa vĩnh viễn khỏi ổ đĩa máy chủ.")
            }
            .onChange(of: pickerItems) { newItems in
                if !newItems.isEmpty {
                    Task { await uploadPickedItems(newItems) }
                }
            }
            .fullScreenCover(isPresented: viewerPresentedBinding) {
                if let idx = viewerIndex {
                    MediaViewerView(
                        items: $items,
                        currentIndex: idx,
                        isTrashView: viewMode == "trash",
                        onChanged: { Task { await load(reset: true) } },
                        onNearEnd: {
                            if hasMore && !loading {
                                Task { await load(reset: false) }
                            }
                        }
                    )
                }
            }
            .sheet(isPresented: $showFilterSheet) { filterSheetView }
            .sheet(item: albumPickerBinding) { box in
                AlbumPickerSheet(ids: box.ids) {
                    selectMode = false
                    selectedIDs.removeAll()
                }
            }
            .sheet(item: shareLinkBinding) { box in
                CreateShareSheet(ids: box.ids)
            }
            .sheet(item: $infoItem) { item in
                MediaInfoSheet(item: item) { _, _ in
                    Task { await load(reset: true) }
                }
            }
            .sheet(item: shareFileBinding) { item in
                ShareSheet(items: [item.url])
            }
            .task {
                if items.isEmpty { await load(reset: true) }
            }
    }

    private var viewerPresentedBinding: Binding<Bool> {
        Binding(
            get: { viewerIndex != nil },
            set: { if !$0 { viewerIndex = nil } }
        )
    }

    private var albumPickerBinding: Binding<IDListBox?> {
        Binding(
            get: { albumPickerIDs.map { IDListBox(ids: $0) } },
            set: { albumPickerIDs = $0?.ids }
        )
    }

    private var shareLinkBinding: Binding<IDListBox?> {
        Binding(
            get: { shareLinkIDs.map { IDListBox(ids: $0) } },
            set: { shareLinkIDs = $0?.ids }
        )
    }

    private var shareFileBinding: Binding<IdentifiableURL?> {
        Binding(
            get: { shareFileURL.map { IdentifiableURL(url: $0) } },
            set: { shareFileURL = $0?.url }
        )
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            backupBanner
            uploadBanner
            if viewMode == "all" {
                quickFilterBar
            }
            mediaScrollView
            if selectMode {
                selectionBar
            }
        }
    }

    @ViewBuilder
    private var backupBanner: some View {
        if backup.isRunning {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.75)
                Text("Đang sao lưu \(backup.processedCount)/\(backup.totalPending): \(backup.currentFile)")
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.14))
        }
    }

    @ViewBuilder
    private var uploadBanner: some View {
        if let uploadStatus {
            HStack {
                ProgressView().scaleEffect(0.8)
                Text(uploadStatus).font(.caption)
                Spacer()
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.12))
        }
    }

    private var quickFilterBar: some View {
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
                filterChip("Lọc nâng cao", active: !yearFilter.isEmpty || !monthFilter.isEmpty || useDateRange || sortKey != "new" || groupMode != "day") {
                    showFilterSheet = true
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var mediaScrollView: some View {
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
                        sectionView(title: sectionTitle, sectionItems: sectionItems)
                    }
                    footerView
                }
            }
        }
        .refreshable { await load(reset: true) }
    }

    private func sectionView(title sectionTitle: String, sectionItems: [MediaItem]) -> some View {
        Section {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(sectionItems) { item in
                    mediaCell(item)
                }
            }
        } header: {
            if !sectionTitle.isEmpty {
                HStack {
                    Text(sectionTitle).font(.subheadline.weight(.semibold))
                    Spacer()
                    if selectMode {
                        let ids = sectionItems.map { $0.id }
                        let allSelected = ids.allSatisfy { selectedIDs.contains($0) }
                        Button(allSelected ? "Bỏ nhóm" : "Chọn nhóm") {
                            for id in ids {
                                if allSelected { selectedIDs.remove(id) }
                                else { selectedIDs.insert(id) }
                            }
                        }
                        .font(.caption.weight(.medium))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial)
            }
        }
    }

    @ViewBuilder
    private var footerView: some View {
        if hasMore {
            HStack {
                Spacer()
                ProgressView().onAppear { Task { await load(reset: false) } }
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

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if viewMode == "trash" && !items.isEmpty && api.currentUser?.has("delete") == true {
                Button("Dọn sạch", role: .destructive) { showEmptyTrashConfirm = true }
            }
            if viewMode == "all" && !selectMode && api.currentUser?.has("upload") == true {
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

    private var filterSheetView: some View {
        NavigationStack {
            Form {
                Section("Hiển thị & Sắp xếp") {
                    Picker("Sắp xếp", selection: $sortKey) {
                        Text("Mới nhất").tag("new")
                        Text("Cũ nhất").tag("old")
                        Text("Tên A-Z").tag("name")
                        Text("Dung lượng lớn").tag("big")
                        Text("Dung lượng nhỏ").tag("small")
                    }
                    Picker("Nhóm thời gian", selection: $groupMode) {
                        Text("Theo ngày").tag("day")
                        Text("Theo tháng").tag("month")
                        Text("Theo năm").tag("year")
                    }
                    Picker("Số cột lưới", selection: $gridCols) {
                        Text("3 cột (Lớn)").tag(3)
                        Text("4 cột (Chuẩn)").tag(4)
                        Text("5 cột (Nhỏ)").tag(5)
                    }
                }
                Section("Lọc thời gian & Trạng thái") {
                    Picker("Năm", selection: $yearFilter) {
                        Text("Mọi năm").tag("")
                        ForEach(availableYears, id: \.self) { y in Text("\(y)").tag("\(y)") }
                    }
                    Picker("Tháng", selection: $monthFilter) {
                        Text("Mọi tháng").tag("")
                        ForEach(1...12, id: \.self) { m in Text("Tháng \(m)").tag("\(m)") }
                    }
                    Toggle("Lọc theo khoảng ngày", isOn: $useDateRange)
                    if useDateRange {
                        DatePicker("Từ ngày", selection: $fromDate, displayedComponents: .date)
                        DatePicker("Đến ngày", selection: $toDate, displayedComponents: .date)
                    }
                    Picker("Google Photos", selection: $cloudFilter) {
                        Text("Mọi trạng thái").tag("")
                        Text("Đã tải lên").tag("done")
                        Text("Chưa tải lên").tag("none")
                        Text("Lỗi").tag("error")
                    }
                }
            }
            .navigationTitle("Bộ lọc & Hiển thị")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Xóa lọc") {
                        sortKey = "new"
                        groupMode = "day"
                        yearFilter = ""
                        monthFilter = ""
                        useDateRange = false
                        cloudFilter = ""
                        showFilterSheet = false
                        Task { await load(reset: true) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Áp dụng") {
                        showFilterSheet = false
                        Task { await load(reset: true) }
                    }
                }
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
                AuthImage(
                    url: APIClient.shared.thumbURL(id: item.id),
                    videoFallbackURL: item.isVideo ? APIClient.shared.fileURL(id: item.id) : nil,
                    contentMode: .fill
                )
                .frame(width: geo.size.width, height: geo.size.width)
                .clipped()
                .opacity(isSelected ? 0.7 : 1.0)

                if item.isVideo {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill").font(.system(size: 8))
                        Text("Video").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.65), in: Capsule())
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
            .contextMenu { cellContextMenu(for: item) }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func cellContextMenu(for item: MediaItem) -> some View {
        Button { infoItem = item } label: {
            Label("Chi tiết & Ghi chú", systemImage: "info.circle")
        }

        if viewMode != "trash" {
            if api.currentUser?.has("edit") == true {
                Button {
                    Task {
                        _ = await APIClient.shared.mediaAction(ids: [item.id], op: item.fav ? "unfav" : "fav")
                        await load(reset: true)
                    }
                } label: {
                    Label(item.fav ? "Bỏ yêu thích" : "Yêu thích", systemImage: item.fav ? "star.slash" : "star")
                }

                Button { albumPickerIDs = [item.id] } label: {
                    Label("Thêm vào Album", systemImage: "rectangle.stack.badge.plus")
                }

                if viewMode == "album", let albId = albumId {
                    Button {
                        Task {
                            _ = await APIClient.shared.updateAlbumMedia(albumId: albId, ids: [item.id], op: "remove")
                            await load(reset: true)
                        }
                    } label: {
                        Label("Gỡ khỏi Album", systemImage: "minus.circle")
                    }
                }

                Button { shareLinkIDs = [item.id] } label: {
                    Label("Chia sẻ liên kết", systemImage: "link.badge.plus")
                }
            }

            if api.currentUser?.has("download") == true {
                Button {
                    Task {
                        if let url = await APIClient.shared.downloadFileToTemp(id: item.id, filename: item.name) {
                            await MainActor.run { shareFileURL = url }
                        }
                    }
                } label: {
                    Label("Tải về iPhone", systemImage: "square.and.arrow.down")
                }
            }

            if api.currentUser?.has("google") == true {
                Button {
                    Task { _ = await APIClient.shared.triggerGoogleSync(ids: [item.id]) }
                } label: {
                    Label("Tải lên Google Photos", systemImage: "icloud.and.arrow.up")
                }
            }

            if api.currentUser?.has("delete") == true {
                Button(role: .destructive) {
                    Task {
                        _ = await APIClient.shared.mediaAction(ids: [item.id], op: "trash")
                        await load(reset: true)
                    }
                } label: {
                    Label("Xóa vào thùng rác", systemImage: "trash")
                }
            }
        } else if api.currentUser?.has("delete") == true {
            Button {
                Task {
                    _ = await APIClient.shared.mediaAction(ids: [item.id], op: "restore")
                    await load(reset: true)
                }
            } label: {
                Label("Khôi phục", systemImage: "arrow.uturn.backward")
            }
            Button(role: .destructive) {
                Task {
                    _ = await APIClient.shared.mediaAction(ids: [item.id], op: "purge")
                    await load(reset: true)
                }
            } label: {
                Label("Xóa vĩnh viễn", systemImage: "trash.slash")
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 16) {
            if viewMode == "trash" {
                Button("Khôi phục") { runBulkAction("restore") }
                Spacer()
                Button("Xóa vĩnh viễn", role: .destructive) { runBulkAction("purge") }
            } else {
                if api.currentUser?.has("edit") == true {
                    Button { runBulkAction("fav") } label: { Image(systemName: "star") }
                    Button { albumPickerIDs = Array(selectedIDs) } label: { Image(systemName: "rectangle.stack.badge.plus") }
                    if viewMode == "album", let albId = albumId {
                        Button {
                            let ids = Array(selectedIDs)
                            Task {
                                _ = await APIClient.shared.updateAlbumMedia(albumId: albId, ids: ids, op: "remove")
                                await MainActor.run {
                                    selectMode = false
                                    selectedIDs.removeAll()
                                }
                                await load(reset: true)
                            }
                        } label: { Image(systemName: "minus.circle") }
                    }
                    Button { shareLinkIDs = Array(selectedIDs) } label: { Image(systemName: "link.badge.plus") }
                }
                if api.currentUser?.has("download") == true {
                    Button {
                        let ids = Array(selectedIDs)
                        Task {
                            await MainActor.run { uploadStatus = "Đang nén ZIP..." }
                            let zipURL = await APIClient.shared.downloadZip(ids: ids)
                            await MainActor.run {
                                uploadStatus = nil
                                if let zipURL { shareFileURL = zipURL }
                            }
                        }
                    } label: { Image(systemName: "archivebox") }
                }
                if api.currentUser?.has("google") == true {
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
                if api.currentUser?.has("delete") == true {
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
        if !reset && loading { return }
        let reqId = await MainActor.run { () -> Int in
            activeReqId += 1
            loading = true
            return activeReqId
        }
        let offset = reset ? 0 : items.count
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let frStr = useDateRange ? df.string(from: fromDate) : ""
        let toStr = useDateRange ? df.string(from: toDate) : ""

        let res = await APIClient.shared.fetchMedia(
            view: viewMode,
            albumId: albumId,
            offset: offset,
            limit: 80,
            kind: kindFilter,
            cloud: cloudFilter,
            year: yearFilter,
            month: monthFilter,
            fromDate: frStr,
            toDate: toStr,
            sort: sortKey,
            query: searchText,
            includeMeta: reset
        )
        await MainActor.run {
            guard reqId == activeReqId else { return }
            if let res {
                if reset {
                    items = res.items
                    if !res.years.isEmpty { availableYears = res.years }
                } else {
                    items.append(contentsOf: res.items)
                }
                totalCount = res.total
                hasMore = res.hasMore
            }
            loading = false
        }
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
        var okCount = 0
        for item in picked {
            done += 1
            await MainActor.run { uploadStatus = "Đang tải lên \(done)/\(picked.count)..." }
            if let pickedFile = try? await item.loadTransferable(type: PickedMediaFile.self) {
                let filename = "PV_\(Int(Date().timeIntervalSince1970))_\(done).\(pickedFile.ext)"
                let res = await APIClient.shared.uploadFile(fileURL: pickedFile.url, filename: filename, mtimeMs: Int64(Date().timeIntervalSince1970 * 1000))
                try? FileManager.default.removeItem(at: pickedFile.url)
                if res == "ok" { okCount += 1 }
            } else if let data = try? await item.loadTransferable(type: Data.self) {
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let filename = "PV_\(Int(Date().timeIntervalSince1970))_\(done).\(ext)"
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
                try? data.write(to: tmp)
                let res = await APIClient.shared.uploadFile(fileURL: tmp, filename: filename, mtimeMs: Int64(Date().timeIntervalSince1970 * 1000))
                try? FileManager.default.removeItem(at: tmp)
                if res == "ok" { okCount += 1 }
            }
        }
        await MainActor.run {
            pickerItems = []
            uploadStatus = nil
        }
        if okCount > 0 {
            APIClient.shared.notifyDataChanged()
        }
        NotificationManager.shared.send(title: "Tải lên hoàn tất", body: "Đã tải lên \(okCount)/\(picked.count) tệp mới vào PhotoVault.")
        await load(reset: true)
    }
}

struct IDListBox: Identifiable {
    let id = UUID()
    let ids: [Int]
}

struct AlbumPickerSheet: View {
    let ids: [Int]
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [AlbumItem] = []
    @State private var showCreate = false
    @State private var newAlbumName = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(albums) { album in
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
            }
            .navigationTitle("Thêm vào album")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newAlbumName = ""
                        showCreate = true
                    } label: { Image(systemName: "plus") }
                }
            }
            .alert("Tạo album mới", isPresented: $showCreate) {
                TextField("Tên album", text: $newAlbumName)
                Button("Hủy", role: .cancel) {}
                Button("Tạo & Thêm") {
                    Task {
                        _ = await APIClient.shared.createAlbum(name: newAlbumName)
                        let updated = await APIClient.shared.fetchAlbums()
                        if let first = updated.first {
                            _ = await APIClient.shared.updateAlbumMedia(albumId: first.id, ids: ids, op: "add")
                            await MainActor.run {
                                onDone()
                                dismiss()
                            }
                        }
                    }
                }
            }
            .task { albums = await APIClient.shared.fetchAlbums() }
        }
    }
}
