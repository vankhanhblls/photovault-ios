import Foundation
import Photos
import Network
import BackgroundTasks
import UIKit

struct BackupLogItem: Identifiable, Codable {
    let id: UUID
    let filename: String
    let status: String
    let time: Date

    init(filename: String, status: String, time: Date = Date()) {
        self.id = UUID()
        self.filename = filename
        self.status = status
        self.time = time
    }
}

final class BackupManager: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    static let shared = BackupManager()
    static let bgTaskId = "com.photovault.ios.backup"

    @Published var isRunning: Bool = false
    @Published var statusText: String = "Sẵn sàng sao lưu"
    @Published var currentFile: String = ""
    @Published var currentProgress: Double = 0
    @Published var totalPending: Int = 0
    @Published var processedCount: Int = 0
    @Published var uploadedCount: Int = 0
    @Published var duplicateCount: Int = 0
    @Published var errorCount: Int = 0
    @Published var totalLibraryCount: Int = 0
    @Published var backedUpTotalCount: Int = 0
    @Published var lastBackupDate: Date?
    @Published var isWiFiConnected: Bool = true
    @Published var photoAuthStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var recentLogs: [BackupLogItem] = []
    @Published var currentUploadingID: String? = nil
    @Published var isSyncingServerStatus: Bool = false
    @Published var libraryRevision: Int = 0

    @Published var autoBackupEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoBackupEnabled, forKey: "pv_auto_backup")
            if autoBackupEnabled {
                scheduleBackgroundTask()
                triggerAutoBackupIfNeeded()
            }
        }
    }

    @Published var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: "pv_wifi_only") }
    }

    @Published var includeVideos: Bool {
        didSet {
            UserDefaults.standard.set(includeVideos, forKey: "pv_include_videos")
            refreshLibraryStats()
        }
    }

    @Published var notifyEnabled: Bool {
        didSet { UserDefaults.standard.set(notifyEnabled, forKey: "pv_notify_enabled") }
    }

    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.photovault.ios.network")
    private var cancelRequested = false
    private var backedUpIDs: Set<String> = []
    private let idsFileURL: URL
    private var lastKnownAssetCount: Int = -1
    private var lastServerSyncTime: Date = .distantPast

    private override init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.idsFileURL = docs.appendingPathComponent("backed_up_ids.json")
        self.autoBackupEnabled = UserDefaults.standard.bool(forKey: "pv_auto_backup")
        self.wifiOnly = UserDefaults.standard.object(forKey: "pv_wifi_only") as? Bool ?? true
        self.includeVideos = UserDefaults.standard.object(forKey: "pv_include_videos") as? Bool ?? true
        self.notifyEnabled = UserDefaults.standard.object(forKey: "pv_notify_enabled") as? Bool ?? true
        if let ts = UserDefaults.standard.object(forKey: "pv_last_backup") as? Double {
            self.lastBackupDate = Date(timeIntervalSince1970: ts)
        }
        super.init()
        loadBackedUpIDs()
        startNetworkMonitor()
        PHPhotoLibrary.shared().register(self)
        refreshLibraryStats()
        lastKnownAssetCount = totalLibraryCount
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        pathMonitor.cancel()
    }

    func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgTaskId, using: nil) { task in
            guard let bgTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleBackgroundTask(bgTask)
        }
    }

    func scheduleBackgroundTask() {
        guard autoBackupEnabled else { return }
        let req = BGProcessingTaskRequest(identifier: Self.bgTaskId)
        req.requiresNetworkConnectivity = true
        req.requiresExternalPower = false
        req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    private func handleBackgroundTask(_ task: BGProcessingTask) {
        scheduleBackgroundTask()
        task.expirationHandler = { self.stopBackup() }
        Task {
            await self.runBackup(isBackground: true)
            task.setTaskCompleted(success: true)
        }
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            DispatchQueue.main.async {
                let wasOff = self?.isWiFiConnected == false
                self?.isWiFiConnected = wifi
                if wasOff && wifi {
                    self?.triggerAutoBackupIfNeeded()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async {
            let oldCount = self.lastKnownAssetCount
            self.refreshLibraryStats()
            let newPending = self.fetchAllAssets().filter { !self.backedUpIDs.contains($0.localIdentifier) }.count
            if oldCount >= 0 && self.totalLibraryCount > oldCount && newPending > 0 {
                let added = self.totalLibraryCount - oldCount
                if self.autoBackupEnabled {
                    if self.wifiOnly && !self.isWiFiConnected {
                        NotificationManager.shared.send(
                            title: "Phát hiện \(added) ảnh/video mới",
                            body: "Đang chờ kết nối Wi-Fi để tự động sao lưu lên PhotoVault.",
                            identifier: NotificationManager.newMediaId
                        )
                    } else {
                        NotificationManager.shared.send(
                            title: "Phát hiện \(added) ảnh/video mới",
                            body: "Đang bắt đầu sao lưu lên máy chủ PhotoVault...",
                            identifier: NotificationManager.newMediaId
                        )
                    }
                } else {
                    NotificationManager.shared.send(
                        title: "Có \(added) ảnh/video mới chưa sao lưu",
                        body: "Mở PhotoVault để sao lưu ngay lên máy chủ.",
                        identifier: NotificationManager.newMediaId
                    )
                }
            }
            self.lastKnownAssetCount = self.totalLibraryCount
            self.triggerAutoBackupIfNeeded()
        }
    }

    func requestPhotoPermission(completion: ((PHAuthorizationStatus) -> Void)? = nil) {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            DispatchQueue.main.async {
                self.photoAuthStatus = status
                self.refreshLibraryStats()
                self.lastKnownAssetCount = self.totalLibraryCount
                completion?(status)
            }
        }
    }

    func refreshLibraryStats() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        photoAuthStatus = status
        guard status == .authorized || status == .limited else {
            totalLibraryCount = 0
            backedUpTotalCount = backedUpIDs.count
            return
        }
        totalLibraryCount = fetchAllAssets().count
        backedUpTotalCount = backedUpIDs.count
        libraryRevision &+= 1
    }

    func resetBackupHistory() {
        backedUpIDs.removeAll()
        saveBackedUpIDs()
        backedUpTotalCount = 0
        recentLogs.removeAll()
        statusText = "Đang đồng bộ lại trạng thái từ máy chủ..."
        libraryRevision &+= 1
        Task {
            let matched = await self.syncBackupStatusWithServer()
            await MainActor.run {
                self.statusText = matched > 0
                    ? "Đã đặt lại & tự động đối chiếu \(matched) tệp có sẵn trên máy chủ"
                    : "Đã đặt lại lịch sử sao lưu"
            }
        }
    }

    func autoSyncStatusWithServerIfNeeded(force: Bool = false) async {
        guard APIClient.shared.currentUser != nil else { return }
        if !force && Date().timeIntervalSince(lastServerSyncTime) < 20 { return }
        lastServerSyncTime = Date()
        _ = await syncBackupStatusWithServer()
    }

    func stopBackup() {
        cancelRequested = true
        DispatchQueue.main.async { self.statusText = "Đang dừng..." }
    }

    func triggerAutoBackupIfNeeded() {
        guard autoBackupEnabled, !isRunning else { return }
        if wifiOnly && !isWiFiConnected { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        Task { await runBackup(isBackground: false) }
    }

    func startManualBackup() {
        guard !isRunning else { return }
        Task { await runBackup(isBackground: false) }
    }

    func isBackedUp(_ localIdentifier: String) -> Bool {
        backedUpIDs.contains(localIdentifier)
    }

    func fetchLibraryAssets(includeVideosOverride: Bool? = nil, newestFirst: Bool = true) -> [PHAsset] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: !newestFirst)]
        let incVid = includeVideosOverride ?? true
        if incVid {
            opts.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        } else {
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
        let result = PHAsset.fetchAssets(with: opts)
        var arr: [PHAsset] = []
        arr.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in arr.append(asset) }
        return arr
    }

    func syncBackupStatusWithServer() async -> Int {
        if isSyncingServerStatus { return 0 }
        await MainActor.run { self.isSyncingServerStatus = true }
        defer {
            Task { @MainActor in self.isSyncingServerStatus = false }
        }
        let serverNames = await APIClient.shared.fetchAllServerFilenames()
        guard !serverNames.isEmpty else { return 0 }
        let assets = fetchLibraryAssets(includeVideosOverride: true, newestFirst: false)
        var matched = 0
        for asset in assets {
            if backedUpIDs.contains(asset.localIdentifier) { continue }
            let resources = PHAssetResource.assetResources(for: asset)
            let names = resources.map { $0.originalFilename.lowercased() }
            if names.contains(where: { serverNames.contains($0) }) {
                backedUpIDs.insert(asset.localIdentifier)
                matched += 1
            }
        }
        if matched > 0 {
            saveBackedUpIDs()
            await MainActor.run {
                self.backedUpTotalCount = self.backedUpIDs.count
                self.libraryRevision &+= 1
                self.statusText = "Đã đối chiếu thêm \(matched) tệp có sẵn trên máy chủ"
            }
        }
        return matched
    }

    func backupSpecificAssets(_ assets: [PHAsset]) async {
        guard !assets.isEmpty, !isRunning else { return }
        let api = APIClient.shared
        guard !api.serverURL.isEmpty else {
            await MainActor.run { self.statusText = "Chưa cấu hình máy chủ" }
            return
        }
        cancelRequested = false
        await MainActor.run {
            self.isRunning = true
            self.statusText = "Đang sao lưu \(assets.count) mục đã chọn..."
            self.processedCount = 0
            self.totalPending = assets.count
            self.uploadedCount = 0
            self.duplicateCount = 0
            self.errorCount = 0
            self.currentProgress = 0
            self.currentFile = ""
        }
        await api.checkSession()
        guard api.currentUser != nil else {
            await MainActor.run {
                self.isRunning = false
                self.statusText = "Cần đăng nhập lại để sao lưu"
            }
            return
        }
        for (index, asset) in assets.enumerated() {
            if cancelRequested { break }
            await MainActor.run { self.currentUploadingID = asset.localIdentifier }
            guard let (tempURL, filename, mtimeMs) = await exportAsset(asset) else {
                await MainActor.run {
                    self.errorCount += 1
                    self.processedCount = index + 1
                    self.currentProgress = Double(index + 1) / Double(assets.count)
                    self.appendLog(filename: "Asset #\(index + 1)", status: "err")
                }
                continue
            }
            await MainActor.run {
                self.currentFile = filename
                self.statusText = "Đang sao lưu \(index + 1)/\(assets.count): \(filename)"
            }
            let result = await api.uploadFile(fileURL: tempURL, filename: filename, mtimeMs: mtimeMs)
            try? FileManager.default.removeItem(at: tempURL)
            if result == "ok" || result == "dup" || result == "skip" {
                backedUpIDs.insert(asset.localIdentifier)
                saveBackedUpIDs()
            }
            await MainActor.run {
                if result == "ok" { self.uploadedCount += 1 }
                else if result == "dup" { self.duplicateCount += 1 }
                else if result != "skip" { self.errorCount += 1 }
                self.processedCount = index + 1
                self.backedUpTotalCount = self.backedUpIDs.count
                self.currentProgress = Double(index + 1) / Double(assets.count)
                self.libraryRevision &+= 1
                self.appendLog(filename: filename, status: result)
            }
        }
        saveBackedUpIDs()
        if uploadedCount > 0 { api.notifyDataChanged() }
        let up = self.uploadedCount
        let dup = self.duplicateCount
        let err = self.errorCount
        await MainActor.run {
            self.currentUploadingID = nil
            self.isRunning = false
            self.currentFile = ""
            self.statusText = "Hoàn tất (Mới: \(up), Trùng: \(dup), Lỗi: \(err))"
            self.libraryRevision &+= 1
        }
    }

    func freeUpSpace() async -> (Bool, Int, String) {
        let assets = fetchLibraryAssets(includeVideosOverride: true, newestFirst: false)
        let toDelete = assets.filter { backedUpIDs.contains($0.localIdentifier) }
        guard !toDelete.isEmpty else {
            return (false, 0, "Không có ảnh/video nào đã sao lưu trên máy để dọn.")
        }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(toDelete as NSFastEnumeration)
            }) { success, error in
                DispatchQueue.main.async {
                    if success {
                        self.refreshLibraryStats()
                        continuation.resume(returning: (true, toDelete.count, "Đã giải phóng \(toDelete.count) ảnh/video đã sao lưu khỏi iPhone."))
                    } else {
                        continuation.resume(returning: (false, 0, error?.localizedDescription ?? "Người dùng đã hủy thao tác xóa."))
                    }
                }
            }
        }
    }

    private func loadBackedUpIDs() {
        guard let data = try? Data(contentsOf: idsFileURL),
              let arr = try? JSONDecoder().decode([String].self, from: data) else {
            backedUpIDs = []
            return
        }
        backedUpIDs = Set(arr)
        backedUpTotalCount = backedUpIDs.count
    }

    private func saveBackedUpIDs() {
        if let data = try? JSONEncoder().encode(Array(backedUpIDs)) {
            try? data.write(to: idsFileURL, options: .atomic)
        }
    }

    private func fetchAllAssets() -> [PHAsset] {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        if includeVideos {
            opts.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        } else {
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
        let result = PHAsset.fetchAssets(with: opts)
        var arr: [PHAsset] = []
        arr.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in arr.append(asset) }
        return arr
    }

    func runBackup(isBackground: Bool) async {
        if isRunning { return }
        let api = APIClient.shared
        guard !api.serverURL.isEmpty else {
            await MainActor.run { self.statusText = "Chưa cấu hình máy chủ" }
            return
        }
        if wifiOnly && !isWiFiConnected {
            await MainActor.run { self.statusText = "Đang chờ kết nối Wi-Fi để sao lưu" }
            return
        }
        let auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard auth == .authorized || auth == .limited else {
            await MainActor.run { self.statusText = "Chưa cấp quyền truy cập Thư viện ảnh" }
            return
        }

        cancelRequested = false
        await MainActor.run {
            self.isRunning = true
            self.statusText = "Đang kiểm tra phiên đăng nhập..."
            self.processedCount = 0
            self.uploadedCount = 0
            self.duplicateCount = 0
            self.errorCount = 0
            self.currentProgress = 0
            self.currentFile = ""
        }

        await api.checkSession()
        if api.currentUser == nil {
            await MainActor.run {
                self.isRunning = false
                self.statusText = "Cần đăng nhập lại để sao lưu"
            }
            if isBackground {
                NotificationManager.shared.send(
                    title: "PhotoVault cần đăng nhập",
                    body: "Vui lòng mở ứng dụng và đăng nhập lại để tiếp tục sao lưu."
                )
            }
            return
        }

        await MainActor.run { self.statusText = "Đang đối chiếu trạng thái với máy chủ..." }
        _ = await syncBackupStatusWithServer()

        let allAssets = fetchAllAssets()
        let pending = allAssets.filter { !backedUpIDs.contains($0.localIdentifier) }

        await MainActor.run {
            self.totalLibraryCount = allAssets.count
            self.totalPending = pending.count
        }

        if pending.isEmpty {
            let now = Date()
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "pv_last_backup")
            await MainActor.run {
                self.lastBackupDate = now
                self.isRunning = false
                self.statusText = "Tất cả ảnh & video đã được sao lưu"
            }
            return
        }

        var bgTaskID: UIBackgroundTaskIdentifier = .invalid
        if !isBackground {
            bgTaskID = await MainActor.run {
                UIApplication.shared.beginBackgroundTask(withName: "PhotoVaultBackup") { self.stopBackup() }
            }
        }

        NotificationManager.shared.updateBackupProgress(processed: 0, total: pending.count, filename: "Đang chuẩn bị...")

        for (index, asset) in pending.enumerated() {
            if cancelRequested { break }
            if wifiOnly && !isWiFiConnected {
                await MainActor.run { self.statusText = "Tạm dừng do mất Wi-Fi" }
                break
            }

            await MainActor.run { self.currentUploadingID = asset.localIdentifier }

            guard let (tempURL, filename, mtimeMs) = await exportAsset(asset) else {
                await MainActor.run {
                    self.errorCount += 1
                    self.processedCount = index + 1
                    self.currentProgress = Double(index + 1) / Double(pending.count)
                    self.appendLog(filename: "Asset #\(index + 1)", status: "err")
                }
                continue
            }

            await MainActor.run {
                self.currentFile = filename
                self.statusText = "Đang sao lưu \(index + 1)/\(pending.count): \(filename)"
            }

            if index == 0 || (index + 1) % 3 == 0 || index == pending.count - 1 {
                NotificationManager.shared.updateBackupProgress(processed: index + 1, total: pending.count, filename: filename)
            }

            let result = await api.uploadFile(fileURL: tempURL, filename: filename, mtimeMs: mtimeMs)
            try? FileManager.default.removeItem(at: tempURL)

            if result == "ok" || result == "dup" || result == "skip" {
                backedUpIDs.insert(asset.localIdentifier)
                if (index + 1) % 5 == 0 || index == pending.count - 1 {
                    saveBackedUpIDs()
                }
            }

            await MainActor.run {
                if result == "ok" { self.uploadedCount += 1 }
                else if result == "dup" { self.duplicateCount += 1 }
                else if result != "skip" { self.errorCount += 1 }
                self.processedCount = index + 1
                self.backedUpTotalCount = self.backedUpIDs.count
                self.currentProgress = Double(index + 1) / Double(pending.count)
                self.libraryRevision &+= 1
                self.appendLog(filename: filename, status: result)
            }
        }

        saveBackedUpIDs()
        NotificationManager.shared.clearBackupProgress()
        let now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "pv_last_backup")

        let up = self.uploadedCount
        let dup = self.duplicateCount
        let err = self.errorCount
        let stopped = self.cancelRequested

        if up > 0 {
            api.notifyDataChanged()
        }

        await MainActor.run {
            self.currentUploadingID = nil
            self.lastBackupDate = now
            self.isRunning = false
            self.currentFile = ""
            self.libraryRevision &+= 1
            if stopped {
                self.statusText = "Đã dừng (Tải lên: \(up), Trùng: \(dup))"
            } else {
                self.statusText = "Hoàn tất (Mới: \(up), Trùng bỏ qua: \(dup), Lỗi: \(err))"
            }
        }

        if bgTaskID != .invalid {
            await MainActor.run { UIApplication.shared.endBackgroundTask(bgTaskID) }
        }

        if up > 0 || err > 0 {
            let body = err > 0
                ? "Đã tải lên \(up) tệp mới, bỏ qua \(dup) trùng, \(err) lỗi."
                : "Đã sao lưu an toàn \(up) ảnh/video mới lên PhotoVault."
            NotificationManager.shared.send(title: "Sao lưu PhotoVault hoàn tất", body: body)
        }
    }

    private func appendLog(filename: String, status: String) {
        recentLogs.insert(BackupLogItem(filename: filename, status: status), at: 0)
        if recentLogs.count > 50 { recentLogs.removeLast(recentLogs.count - 50) }
    }

    private func exportAsset(_ asset: PHAsset) async -> (URL, String, Int64)? {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferredTypes: [PHAssetResourceType] = asset.mediaType == .video ? [.video, .fullSizeVideo] : [.photo, .fullSizePhoto]
        guard let resource = resources.first(where: { preferredTypes.contains($0.type) }) ?? resources.first else { return nil }

        let filename = resource.originalFilename
        let ext = (filename as NSString).pathExtension
        let safeExt = ext.isEmpty ? (asset.mediaType == .video ? "mov" : "jpg") : ext
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + safeExt)
        try? FileManager.default.removeItem(at: tempURL)

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let mtimeMs = Int64((asset.creationDate ?? Date()).timeIntervalSince1970 * 1000)

        return await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempURL, options: options) { error in
                if error != nil {
                    try? FileManager.default.removeItem(at: tempURL)
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: (tempURL, filename, mtimeMs))
                }
            }
        }
    }
}
