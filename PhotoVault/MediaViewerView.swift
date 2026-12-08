import SwiftUI
import AVKit
import AVFoundation

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

struct ZoomableImageView: View {
    let url: URL?
    @State private var scale: CGFloat = 1.0

    var body: some View {
        AuthImage(url: url, contentMode: .fit)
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
    }
}

struct AuthVideoPlayerView: View {
    let url: URL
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
            configureAudioSession()
            setupAndPlayIfNeeded()
        }
        .onChange(of: isActive) { active in
            if active {
                configureAudioSession()
                setupAndPlayIfNeeded()
            } else {
                player?.pause()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    private func setupAndPlayIfNeeded() {
        guard isActive else { return }
        if let player {
            player.isMuted = false
            player.volume = 1.0
            player.play()
            return
        }
        let headers = APIClient.shared.authHeaders(for: url)
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.isMuted = false
        p.volume = 1.0
        self.player = p
        p.play()
    }
}

struct MediaViewerView: View {
    @Binding var items: [MediaItem]
    @State var currentIndex: Int
    let isTrashView: Bool
    let onChanged: () -> Void
    var onNearEnd: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var showInfo = false
    @State private var showShareLink = false
    @State private var shareFileURL: URL?
    @State private var downloading = false
    @State private var toastMsg: String?
    @State private var slideshowRunning = false
    @State private var slideshowTask: Task<Void, Never>?

    private var currentItem: MediaItem? {
        guard currentIndex >= 0 && currentIndex < items.count else { return nil }
        return items[currentIndex]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                pagerContent
                toastOverlay
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.6), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { viewerToolbar }
            .onChange(of: currentIndex) { idx in
                if idx >= items.count - 5 {
                    onNearEnd?()
                }
            }
            .onDisappear {
                stopSlideshow()
            }
            .sheet(isPresented: $showInfo) {
                if let item = currentItem {
                    MediaInfoSheet(item: item) { newName, newNote in
                        if currentIndex < items.count {
                            items[currentIndex].name = newName
                            items[currentIndex].note = newNote
                        }
                        onChanged()
                    }
                }
            }
            .sheet(isPresented: $showShareLink) {
                if let item = currentItem { CreateShareSheet(ids: [item.id]) }
            }
            .sheet(item: shareFileBinding) { item in
                ShareSheet(items: [item.url])
            }
        }
    }

    private var shareFileBinding: Binding<IdentifiableURL?> {
        Binding(
            get: { shareFileURL.map { IdentifiableURL(url: $0) } },
            set: { shareFileURL = $0?.url }
        )
    }

    @ViewBuilder
    private var pagerContent: some View {
        if !items.isEmpty {
            TabView(selection: $currentIndex) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    Group {
                        if item.isVideo, let url = APIClient.shared.fileURL(id: item.id) {
                            AuthVideoPlayerView(url: url, isActive: currentIndex == idx)
                        } else {
                            ZoomableImageView(url: APIClient.shared.fileURL(id: item.id))
                        }
                    }
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let toastMsg {
            VStack {
                Spacer()
                Text(toastMsg)
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 70)
            }
        }
    }

    @ToolbarContentBuilder
    private var viewerToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button { dismiss() } label: { Image(systemName: "xmark") }
        }
        ToolbarItem(placement: .principal) {
            Text(currentItem?.name ?? "").font(.footnote).lineLimit(1)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                toggleSlideshow()
            } label: {
                Image(systemName: slideshowRunning ? "pause.circle.fill" : "play.circle")
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if let item = currentItem {
                if APIClient.shared.currentUser?.has("edit") == true {
                    Button { toggleFav(item) } label: {
                        Image(systemName: item.fav ? "star.fill" : "star")
                            .foregroundStyle(item.fav ? .yellow : .white)
                    }
                    Spacer()
                    Button { showShareLink = true } label: {
                        Image(systemName: "link.badge.plus")
                    }
                    Spacer()
                }

                if APIClient.shared.currentUser?.has("download") == true {
                    Button { downloadCurrent(item) } label: {
                        if downloading { ProgressView().tint(.white) }
                        else { Image(systemName: "square.and.arrow.down") }
                    }
                    Spacer()
                }

                Button { showInfo = true } label: {
                    Image(systemName: "info.circle")
                }

                if APIClient.shared.currentUser?.has("delete") == true {
                    Spacer()
                    Button(role: .destructive) { trashOrRestore(item) } label: {
                        Image(systemName: isTrashView ? "arrow.uturn.backward" : "trash")
                            .foregroundStyle(isTrashView ? .green : .red)
                    }
                }
            }
        }
    }

    private func toggleSlideshow() {
        if slideshowRunning {
            stopSlideshow()
        } else {
            slideshowRunning = true
            slideshowTask = Task {
                while !Task.isCancelled && slideshowRunning {
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    if Task.isCancelled || !slideshowRunning { break }
                    await MainActor.run {
                        if currentIndex + 1 < items.count {
                            withAnimation { currentIndex += 1 }
                        } else {
                            stopSlideshow()
                        }
                    }
                }
            }
        }
    }

    private func stopSlideshow() {
        slideshowRunning = false
        slideshowTask?.cancel()
        slideshowTask = nil
    }

    private func showToast(_ text: String) {
        toastMsg = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if toastMsg == text { toastMsg = nil }
        }
    }

    private func toggleFav(_ item: MediaItem) {
        let op = item.fav ? "unfav" : "fav"
        Task {
            let (ok, _) = await APIClient.shared.mediaAction(ids: [item.id], op: op)
            if ok {
                await MainActor.run {
                    if currentIndex < items.count {
                        items[currentIndex].fav.toggle()
                    }
                    onChanged()
                }
            }
        }
    }

    private func downloadCurrent(_ item: MediaItem) {
        downloading = true
        Task {
            let url = await APIClient.shared.downloadFileToTemp(id: item.id, filename: item.name)
            await MainActor.run {
                downloading = false
                if let url {
                    NotificationManager.shared.send(title: "Tải tệp hoàn tất", body: "Đã tải xong \(item.name)")
                    shareFileURL = url
                } else {
                    showToast("Không thể tải tệp")
                }
            }
        }
    }

    private func trashOrRestore(_ item: MediaItem) {
        let op = isTrashView ? "restore" : "trash"
        Task {
            let (ok, _) = await APIClient.shared.mediaAction(ids: [item.id], op: op)
            if ok {
                await MainActor.run {
                    if currentIndex < items.count {
                        items.remove(at: currentIndex)
                    }
                    onChanged()
                    if items.isEmpty { dismiss() }
                    else if currentIndex >= items.count { currentIndex = items.count - 1 }
                }
            }
        }
    }
}

struct MediaInfoSheet: View {
    let item: MediaItem
    let onSaved: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var info: [String: String] = [:]
    @State private var name: String = ""
    @State private var note: String = ""
    @State private var saving = false
    @State private var msg: String?

    var body: some View {
        NavigationStack {
            Form {
                if APIClient.shared.currentUser?.has("edit") == true {
                    Section("Chỉnh sửa") {
                        TextField("Tên tệp", text: $name)
                        TextField("Ghi chú", text: $note, axis: .vertical).lineLimit(3...5)
                        Button { saveMeta() } label: {
                            HStack {
                                if saving { ProgressView() }
                                Text("Lưu thay đổi")
                            }
                        }
                        .disabled(saving)
                        if let msg { Text(msg).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                Section("Thông tin chi tiết") {
                    ForEach(info.keys.sorted(), id: \.self) { key in
                        if key != "Ghi chú" {
                            HStack(alignment: .top) {
                                Text(key).foregroundStyle(.secondary)
                                Spacer()
                                Text(info[key] ?? "").multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Chi tiết")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
            }
            .task {
                name = item.name
                note = item.note
                info = await APIClient.shared.fetchInfo(id: item.id)
                if let n = info["Ghi chú"], !n.isEmpty { note = n }
            }
        }
    }

    private func saveMeta() {
        saving = true
        Task {
            let (ok, err) = await APIClient.shared.updateMeta(id: item.id, name: name, note: note)
            await MainActor.run {
                saving = false
                if ok {
                    msg = "Đã lưu thông tin"
                    onSaved(name, note)
                } else {
                    msg = err ?? "Lỗi khi lưu"
                }
            }
        }
    }
}

struct CreateShareSheet: View {
    let ids: [Int]
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var days = 7
    @State private var urlMode = "auto"
    @State private var password = ""
    @State private var allowDownload = true
    @State private var creating = false
    @State private var created: CreateShareResult?
    @State private var copiedNote: String?
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Tùy chọn chia sẻ (\(ids.count) mục)") {
                    TextField("Tiêu đề (không bắt buộc)", text: $title)
                    Picker("Thời hạn", selection: $days) {
                        Text("Không giới hạn").tag(0)
                        Text("1 ngày").tag(1)
                        Text("7 ngày").tag(7)
                        Text("30 ngày").tag(30)
                    }
                    Picker("Loại liên kết", selection: $urlMode) {
                        Text("Tự động").tag("auto")
                        Text("Theo Tên miền").tag("domain")
                        Text("Theo IP nội bộ").tag("local")
                    }
                    PasswordField(title: "Mật khẩu bảo vệ (tùy chọn)", text: $password)
                    Toggle("Cho phép tải ảnh/video gốc", isOn: $allowDownload)
                }

                Section {
                    Button { create() } label: {
                        HStack {
                            if creating { ProgressView() }
                            Text("Tạo liên kết chia sẻ")
                        }
                    }
                    .disabled(creating)
                }

                if let errorMsg { Text(errorMsg).foregroundStyle(.red).font(.footnote) }

                if let res = created {
                    Section("Liên kết đã tạo") {
                        Text(res.url).font(.footnote).textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = res.url
                            copiedNote = "Đã sao chép liên kết chính"
                        } label: {
                            Label("Sao chép liên kết chính", systemImage: "doc.on.doc")
                        }
                        if !res.urlLocal.isEmpty {
                            Button {
                                UIPasteboard.general.string = res.urlLocal
                                copiedNote = "Đã sao chép link IP nội bộ"
                            } label: {
                                Label("Sao chép link IP nội bộ (LAN)", systemImage: "wifi")
                            }
                        }
                        if !res.urlDomain.isEmpty {
                            Button {
                                UIPasteboard.general.string = res.urlDomain
                                copiedNote = "Đã sao chép link Tên miền"
                            } label: {
                                Label("Sao chép link Tên miền", systemImage: "globe")
                            }
                        }
                        if let copiedNote {
                            Text(copiedNote).font(.caption).foregroundStyle(.green)
                        }
                    }
                }
            }
            .navigationTitle("Chia sẻ cho khách")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
            }
        }
    }

    private func create() {
        creating = true
        errorMsg = nil
        copiedNote = nil
        Task {
            let (res, err) = await APIClient.shared.createShare(ids: ids, title: title, days: days, password: password, allowDownload: allowDownload, urlMode: urlMode)
            await MainActor.run {
                creating = false
                if let res { created = res }
                else { errorMsg = err }
            }
        }
    }
}
