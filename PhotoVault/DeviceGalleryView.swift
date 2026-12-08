import SwiftUI
import Photos
import AVKit
import AVFoundation

struct LocalAssetItem: Identifiable, Hashable {
    let id: String
    let asset: PHAsset

    init(_ asset: PHAsset) {
        self.id = asset.localIdentifier
        self.asset = asset
    }

    var isVideo: Bool { asset.mediaType == .video }
    var date: Date { asset.creationDate ?? Date.distantPast }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: LocalAssetItem, rhs: LocalAssetItem) -> Bool {
        lhs.id == rhs.id
    }
}

struct DeviceGalleryView: View {
    @ObservedObject var backup = BackupManager.shared
    @ObservedObject var api = APIClient.shared
    @AppStorage("pv_grid_cols") private var gridCols: Int = 4

    @State private var allAssets: [LocalAssetItem] = []
    @State private var filterMode: String = "all"
    @State private var selectMode: Bool = false
    @State private var selectedIDs: Set<String> = []
    @State private var viewerIndex: Int?
    @State private var infoAsset: PHAsset?
    @State private var syncMsg: String?

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: max(3, min(5, gridCols)))
    }

    private var filteredAssets: [LocalAssetItem] {
        switch filterMode {
        case "pending":
            return allAssets.filter { !backup.isBackedUp($0.id) }
        case "backed":
            return allAssets.filter { backup.isBackedUp($0.id) }
        case "video":
            return allAssets.filter { $0.isVideo }
        default:
            return allAssets
        }
    }

    private var pendingCount: Int {
        allAssets.filter { !backup.isBackedUp($0.id) }.count
    }

    private var backedCount: Int {
        allAssets.count - pendingCount
    }

    private var groupedSections: [(String, [LocalAssetItem])] {
        let df = DateFormatter()
        df.locale = Locale(identifier: "vi_VN")
        df.dateStyle = .medium
        var order: [String] = []
        var map: [String: [LocalAssetItem]] = [:]
        for item in filteredAssets {
            let key = df.string(from: item.date)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(item)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        VStack(spacing: 0) {
            statusHeaderBar
            filterBar
            contentArea
            if selectMode {
                selectionFooter
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !selectMode {
                    Button {
                        Task {
                            let matched = await backup.syncBackupStatusWithServer()
                            await MainActor.run {
                                syncMsg = matched > 0
                                    ? "Đã đối chiếu thêm \(matched) tệp đã có trên máy chủ"
                                    : "Trạng thái sao lưu đã khớp với máy chủ"
                            }
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            await MainActor.run { syncMsg = nil }
                        }
                    } label: {
                        if backup.isSyncingServerStatus {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath.icloud")
                        }
                    }
                    .disabled(backup.isSyncingServerStatus)
                }
                Button(selectMode ? "Xong" : "Chọn") {
                    selectMode.toggle()
                    if !selectMode { selectedIDs.removeAll() }
                }
            }
        }
        .fullScreenCover(isPresented: viewerPresentedBinding) {
            if let idx = viewerIndex {
                LocalMediaViewerView(assets: filteredAssets, currentIndex: idx)
            }
        }
        .sheet(item: infoAssetBinding) { item in
            LocalAssetInfoSheet(asset: item.asset)
        }
        .onAppear {
            loadDeviceAssets()
        }
        .onChange(of: backup.libraryRevision) { _ in
            loadDeviceAssets()
        }
        .onChange(of: backup.photoAuthStatus) { _ in
            loadDeviceAssets()
        }
    }

    private var viewerPresentedBinding: Binding<Bool> {
        Binding(
            get: { viewerIndex != nil },
            set: { if !$0 { viewerIndex = nil } }
        )
    }

    private var infoAssetBinding: Binding<LocalAssetItem?> {
        Binding(
            get: { infoAsset.map { LocalAssetItem($0) } },
            set: { infoAsset = $0?.asset }
        )
    }

    @ViewBuilder
    private var statusHeaderBar: some View {
        if let syncMsg {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(syncMsg).font(.caption).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.green.opacity(0.12))
        } else if backup.isRunning {
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.75)
                    Text("Đang sao lưu \(backup.processedCount)/\(backup.totalPending): \(backup.currentFile)")
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button("Dừng") { backup.stopBackup() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
                ProgressView(value: backup.currentProgress).tint(.blue)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.12))
        } else if pendingCount > 0 && (backup.photoAuthStatus == .authorized || backup.photoAuthStatus == .limited) {
            HStack(spacing: 8) {
                Image(systemName: "icloud.slash.fill").foregroundStyle(.orange)
                Text("\(pendingCount) ảnh/video chưa sao lưu · \(backedCount) đã sao lưu")
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
                Button("Sao lưu") { backup.startManualBackup() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.12))
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Tất cả (\(allAssets.count))", active: filterMode == "all") { filterMode = "all" }
                chip("Chưa sao lưu (\(pendingCount))", active: filterMode == "pending") { filterMode = "pending" }
                chip("Đã sao lưu (\(backedCount))", active: filterMode == "backed") { filterMode = "backed" }
                chip("Video", active: filterMode == "video") { filterMode = "video" }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ text: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.blue : Color(.secondarySystemBackground), in: Capsule())
                .foregroundStyle(active ? .white : .primary)
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        if backup.photoAuthStatus != .authorized && backup.photoAuthStatus != .limited {
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 54))
                    .foregroundStyle(.blue)
                Text("Cấp quyền Thư viện ảnh")
                    .font(.headline)
                Text("PhotoVault cần quyền truy cập ảnh và video trên iPhone để hiển thị trạng thái đã sao lưu hoặc chưa sao lưu.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button("Cho phép truy cập ảnh") {
                    backup.requestPhotoPermission()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
        } else if filteredAssets.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: filterMode == "pending" ? "checkmark.icloud.fill" : "photo.on.rectangle")
                    .font(.system(size: 48))
                    .foregroundStyle(filterMode == "pending" ? .green : .secondary)
                Text(filterMode == "pending" ? "Tất cả ảnh và video đã được sao lưu!" : "Không có ảnh hoặc video nào")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                    ForEach(groupedSections, id: \.0) { sectionTitle, sectionItems in
                        sectionGrid(title: sectionTitle, items: sectionItems)
                    }
                }
            }
            .refreshable {
                backup.refreshLibraryStats()
                loadDeviceAssets()
                _ = await backup.syncBackupStatusWithServer()
            }
        }
    }

    private func sectionGrid(title: String, items: [LocalAssetItem]) -> some View {
        Section {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(items) { item in
                    localCell(item)
                }
            }
        } header: {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                if selectMode {
                    let ids = items.map { $0.id }
                    let allSel = ids.allSatisfy { selectedIDs.contains($0) }
                    Button(allSel ? "Bỏ nhóm" : "Chọn nhóm") {
                        for id in ids {
                            if allSel { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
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

    private func localCell(_ item: LocalAssetItem) -> some View {
        let isBacked = backup.isBackedUp(item.id)
        let isUploading = backup.currentUploadingID == item.id
        let isSelected = selectedIDs.contains(item.id)

        return GeometryReader { geo in
            ZStack {
                LocalAssetThumbnail(asset: item.asset, targetSize: CGSize(width: geo.size.width * 2, height: geo.size.width * 2))
                    .frame(width: geo.size.width, height: geo.size.width)
                    .clipped()
                    .opacity(isSelected ? 0.65 : 1.0)

                VStack {
                    HStack {
                        if selectMode {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? .blue : .white)
                                .background(Circle().fill(isSelected ? .white : .black.opacity(0.35)))
                                .padding(4)
                        }
                        Spacer()
                        backupBadge(isBacked: isBacked, isUploading: isUploading)
                            .padding(4)
                    }
                    Spacer()
                    if item.isVideo {
                        HStack {
                            Spacer()
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill").font(.system(size: 8))
                                Text(formatDuration(item.asset.duration))
                                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.65), in: Capsule())
                            .padding(4)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if selectMode {
                    if isSelected { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
                } else if let idx = filteredAssets.firstIndex(where: { $0.id == item.id }) {
                    viewerIndex = idx
                }
            }
            .contextMenu {
                Button { infoAsset = item.asset } label: {
                    Label("Thông tin chi tiết", systemImage: "info.circle")
                }
                if !isBacked && !backup.isRunning {
                    Button {
                        Task { await backup.backupSpecificAssets([item.asset]) }
                    } label: {
                        Label("Sao lưu tệp này ngay", systemImage: "icloud.and.arrow.up")
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func backupBadge(isBacked: Bool, isUploading: Bool) -> some View {
        if isUploading {
            ProgressView()
                .scaleEffect(0.55)
                .tint(.white)
                .frame(width: 22, height: 22)
                .background(Color.blue.opacity(0.85), in: Circle())
        } else if isBacked {
            Image(systemName: "checkmark.icloud.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.green.opacity(0.88), in: Circle())
        } else {
            Image(systemName: "icloud.slash.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.orange.opacity(0.9), in: Circle())
        }
    }

    private var selectionFooter: some View {
        HStack {
            Text("\(selectedIDs.count) đã chọn").font(.subheadline.weight(.medium))
            Spacer()
            Button {
                let chosen = allAssets.filter { selectedIDs.contains($0.id) }.map { $0.asset }
                selectMode = false
                selectedIDs.removeAll()
                Task { await backup.backupSpecificAssets(chosen) }
            } label: {
                Label("Sao lưu mục đã chọn", systemImage: "icloud.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(selectedIDs.isEmpty || backup.isRunning)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func loadDeviceAssets() {
        let fetched = backup.fetchLibraryAssets(includeVideosOverride: true, newestFirst: true)
        allAssets = fetched.map { LocalAssetItem($0) }
    }

    private func formatDuration(_ sec: TimeInterval) -> String {
        let total = Int(sec.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

struct LocalAssetThumbnail: View {
    let asset: PHAsset
    let targetSize: CGSize
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color(.secondarySystemBackground)
            }
        }
        .task(id: asset.localIdentifier) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true
        let sz = CGSize(width: max(120, targetSize.width), height: max(120, targetSize.height))
        PHImageManager.default().requestImage(for: asset, targetSize: sz, contentMode: .aspectFill, options: opts) { img, _ in
            if let img {
                DispatchQueue.main.async { self.image = img }
            }
        }
    }
}

struct LocalMediaViewerView: View {
    let assets: [LocalAssetItem]
    @State var currentIndex: Int
    @ObservedObject var backup = BackupManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showInfo = false

    private var currentItem: LocalAssetItem? {
        guard currentIndex >= 0 && currentIndex < assets.count else { return nil }
        return assets[currentIndex]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if !assets.isEmpty {
                    TabView(selection: $currentIndex) {
                        ForEach(Array(assets.enumerated()), id: \.element.id) { idx, item in
                            Group {
                                if item.isVideo {
                                    LocalVideoPlayerView(asset: item.asset, isActive: currentIndex == idx)
                                } else {
                                    LocalFullImageView(asset: item.asset)
                                }
                            }
                            .tag(idx)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.6), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .principal) {
                    if let item = currentItem {
                        let backed = backup.isBackedUp(item.id)
                        HStack(spacing: 6) {
                            Image(systemName: backed ? "checkmark.icloud.fill" : "icloud.slash.fill")
                                .foregroundStyle(backed ? .green : .orange)
                            Text(backed ? "Đã sao lưu" : "Chưa sao lưu")
                                .font(.footnote.weight(.semibold))
                        }
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if let item = currentItem {
                        let backed = backup.isBackedUp(item.id)
                        if !backed {
                            Button {
                                Task { await backup.backupSpecificAssets([item.asset]) }
                            } label: {
                                Label(backup.currentUploadingID == item.id ? "Đang sao lưu..." : "Sao lưu ngay", systemImage: "icloud.and.arrow.up")
                            }
                            .disabled(backup.isRunning)
                        } else {
                            Label("Đã có trên PhotoVault", systemImage: "checkmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(.green)
                        }
                        Spacer()
                        Button { showInfo = true } label: {
                            Image(systemName: "info.circle")
                        }
                    }
                }
            }
            .sheet(isPresented: $showInfo) {
                if let item = currentItem {
                    LocalAssetInfoSheet(asset: item.asset)
                }
            }
        }
    }
}

struct LocalFullImageView: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1.0

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { val in scale = max(1.0, min(val, 5.0)) }
                            .onEnded { _ in
                                if scale < 1.1 { withAnimation { scale = 1.0 } }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation { scale = scale > 1.0 ? 1.0 : 2.5 }
                    }
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: asset.localIdentifier) {
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: PHImageManagerMaximumSize, contentMode: .aspectFit, options: opts) { img, _ in
                if let img {
                    DispatchQueue.main.async { self.image = img }
                }
            }
        }
    }
}

struct LocalVideoPlayerView: View {
    let asset: PHAsset
    let isActive: Bool
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView().tint(.white)
            }
        }
        .onAppear {
            configureAudio()
            if isActive { loadAndPlay() }
        }
        .onChange(of: isActive) { active in
            if active {
                configureAudio()
                loadAndPlay()
            } else {
                player?.pause()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func configureAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    private func loadAndPlay() {
        if let player {
            player.isMuted = false
            player.volume = 1.0
            player.play()
            return
        }
        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .automatic
        PHImageManager.default().requestPlayerItem(forVideo: asset, options: opts) { item, _ in
            guard let item else { return }
            DispatchQueue.main.async {
                let p = AVPlayer(playerItem: item)
                p.isMuted = false
                p.volume = 1.0
                self.player = p
                if self.isActive { p.play() }
            }
        }
    }
}

struct LocalAssetInfoSheet: View {
    let asset: PHAsset
    @ObservedObject var backup = BackupManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let res = PHAssetResource.assetResources(for: asset).first
        let df = DateFormatter()
        df.locale = Locale(identifier: "vi_VN")
        df.dateStyle = .medium
        df.timeStyle = .short
        let backed = backup.isBackedUp(asset.localIdentifier)

        return NavigationStack {
            Form {
                Section("Trạng thái sao lưu") {
                    HStack {
                        Image(systemName: backed ? "checkmark.icloud.fill" : "icloud.slash.fill")
                            .foregroundStyle(backed ? .green : .orange)
                        Text(backed ? "Đã sao lưu lên PhotoVault" : "Chưa sao lưu")
                            .fontWeight(.medium)
                    }
                }
                Section("Thông tin tệp trên iPhone") {
                    row("Tên tệp", res?.originalFilename ?? "Không rõ")
                    row("Loại", asset.mediaType == .video ? "Video" : "Ảnh")
                    row("Ngày chụp", asset.creationDate.map { df.string(from: $0) } ?? "Không rõ")
                    row("Độ phân giải", "\(asset.pixelWidth) × \(asset.pixelHeight)")
                    if asset.mediaType == .video {
                        row("Thời lượng", String(format: "%.1f giây", asset.duration))
                    }
                }
            }
            .navigationTitle("Chi tiết tệp")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(.secondary)
            Spacer()
            Text(v).multilineTextAlignment(.trailing)
        }
    }
}
