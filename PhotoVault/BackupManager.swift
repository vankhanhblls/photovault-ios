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
    static let userAgent = "PhotoVault-iOS/2.0"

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
        didSet { UserDefaults.standard.set(includeVideos, forKey: "pv_include_videos") }
    }

    @Published var notifyEnabled: Bool {
        didSet { UserDefaults.standard.set(notifyEnabled, forKey: "pv_notify_enabled") }
    }

    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.photovault.ios.network")
    private var cancelRequested = false
    private var session: URLSession!
    private var csrfToken: String = ""
    private var backedUpIDs: Set<String> = []
    private let idsFileURL: URL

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

        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpShouldSetCookies = true
        cfg.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 1800
        self.session = URLSession(configuration: cfg)

        loadBackedUpIDs()
        startNetworkMonitor()
        PHPhotoLibrary.shared().register(self)
        refreshLibraryStats()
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
        task.expirationHandler = {
            self.stopBackup()
        }
        Task {
            await self.runBackup(isBackground: true)
            task.setTaskCompleted(success: true)
        }
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isWiFiConnected = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async {
            self.refreshLibraryStats()
            self.triggerAutoBackupIfNeeded()
        }
    }

    func requestPhotoPermission(completion: ((PHAuthorizationStatus) -> Void)? = nil) {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            DispatchQueue.main.async {
                self.photoAuthStatus = status
                self.refreshLibraryStats()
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
        let assets = fetchAllAssets()
        totalLibraryCount = assets.count
        backedUpTotalCount = backedUpIDs.count
    }

    func resetBackupHistory() {
        backedUpIDs.removeAll()
        saveBackedUpIDs()
        backedUpTotalCount = 0
        recentLogs.removeAll()
        statusText = "Đã đặt lại lịch sử sao lưu"
    }

    func stopBackup() {
        cancelRequested = true
        DispatchQueue.main.async {
            self.statusText = "Đang dừng..."
        }
    }

    func triggerAutoBackupIfNeeded() {
        guard autoBackupEnabled, !isRunning else { return }
        if wifiOnly && !isWiFiConnected { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        Task {
            await runBackup(isBackground: false)
        }
    }

    func startManualBackup() {
        guard !isRunning else { return }
        Task {
            await runBackup(isBackground: false)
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
        result.enumerateObjects { asset, _, _ in
            arr.append(asset)
        }
        return arr
    }

    private func serverBaseURL() -> String? {
        let raw = (UserDefaults.standard.string(forKey: "pv_server_url") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }

    private func ensureAuthenticated(baseURL: String) async -> (Bool, String?) {
        guard let meURL = URL(string: baseURL + "/api/me") else {
            return (false, "URL máy chủ không hợp lệ")
        }
        if let (data, resp) = try? await session.data(from: meURL),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           obj["user"] != nil, !(obj["user"] is NSNull) {
            self.csrfToken = (obj["csrf"] as? String) ?? ""
            return (true, nil)
        }

        guard let username = KeychainHelper.load(account: "username"),
              let password = KeychainHelper.load(account: "password"),
              !username.isEmpty, !password.isEmpty else {
            return (false, "Chưa đăng nhập tài khoản sao lưu trong tab Cài đặt")
        }

        guard let loginURL = URL(string: baseURL + "/api/login") else {
            return (false, "URL đăng nhập không hợp lệ")
        }
        var req = URLRequest(url: loginURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": username, "password": password])

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return (false, "Không nhận được phản hồi từ máy chủ")
            }
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if http.statusCode == 200, (obj["ok"] as? Bool) == true {
                self.csrfToken = (obj["csrf"] as? String) ?? ""
                return (true, nil)
            }
            return (false, (obj["error"] as? String) ?? "Sai tên đăng nhập hoặc mật khẩu")
        } catch {
            return (false, "Lỗi kết nối: \(error.localizedDescription)")
        }
    }

    func testLogin(baseURL: String, username: String, password: String) async -> (Bool, String) {
        KeychainHelper.save(username, account: "username")
        KeychainHelper.save(password, account: "password")
        guard let loginURL = URL(string: baseURL + "/api/login") else {
            return (false, "URL không hợp lệ")
        }
        var req = URLRequest(url: loginURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": username, "password": password])
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return (false, "Không kết nối được máy chủ")
            }
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if http.statusCode == 200, (obj["ok"] as? Bool) == true {
                self.csrfToken = (obj["csrf"] as? String) ?? ""
                return (true, "Đăng nhập thành công")
            }
            return (false, (obj["error"] as? String) ?? "Đăng nhập thất bại")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func runBackup(isBackground: Bool) async {
        if isRunning { return }
        guard let baseURL = serverBaseURL() else {
            await MainActor.run { self.statusText = "Chưa cấu hình địa chỉ máy chủ" }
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
            self.statusText = "Đang xác thực máy chủ..."
            self.processedCount = 0
            self.uploadedCount = 0
            self.duplicateCount = 0
            self.errorCount = 0
            self.currentProgress = 0
            self.currentFile = ""
        }

        let (authed, authErr) = await ensureAuthenticated(baseURL: baseURL)
        if !authed {
            await MainActor.run {
                self.isRunning = false
                self.statusText = authErr ?? "Cần đăng nhập lại"
            }
            if isBackground {
                NotificationManager.shared.send(
                    title: "PhotoVault cần đăng nhập",
                    body: authErr ?? "Vui lòng mở ứng dụng và đăng nhập lại để tiếp tục sao lưu."
                )
            }
            return
        }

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
                UIApplication.shared.beginBackgroundTask(withName: "PhotoVaultBackup") {
                    self.stopBackup()
                }
            }
        }

        for (index, asset) in pending.enumerated() {
            if cancelRequested { break }
            if wifiOnly && !isWiFiConnected {
                await MainActor.run { self.statusText = "Tạm dừng do mất Wi-Fi" }
                break
            }

            let fileInfo = await exportAsset(asset)
            guard let (tempURL, filename, mtimeMs) = fileInfo else {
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

            let result = await uploadFile(baseURL: baseURL, fileURL: tempURL, filename: filename, mtimeMs: mtimeMs)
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
                self.appendLog(filename: filename, status: result)
            }
        }

        saveBackedUpIDs()
        let now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "pv_last_backup")

        let up = self.uploadedCount
        let dup = self.duplicateCount
        let err = self.errorCount
        let stopped = self.cancelRequested

        await MainActor.run {
            self.lastBackupDate = now
            self.isRunning = false
            self.currentFile = ""
            if stopped {
                self.statusText = "Đã dừng sao lưu (Tải lên: \(up), Trùng: \(dup))"
            } else {
                self.statusText = "Hoàn tất (Mới: \(up), Trùng bỏ qua: \(dup), Lỗi: \(err))"
            }
        }

        if bgTaskID != .invalid {
            await MainActor.run {
                UIApplication.shared.endBackgroundTask(bgTaskID)
            }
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
        if recentLogs.count > 50 {
            recentLogs.removeLast(recentLogs.count - 50)
        }
    }

    private func exportAsset(_ asset: PHAsset) async -> (URL, String, Int64)? {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferredTypes: [PHAssetResourceType] = asset.mediaType == .video
            ? [.video, .fullSizeVideo]
            : [.photo, .fullSizePhoto]
        guard let resource = resources.first(where: { preferredTypes.contains($0.type) }) ?? resources.first else {
            return nil
        }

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

    private func uploadFile(baseURL: String, fileURL: URL, filename: String, mtimeMs: Int64) async -> String {
        guard let url = URL(string: baseURL + "/api/upload") else { return "err" }
        let boundary = "Boundary-" + UUID().uuidString
        let bodyFile = FileManager.default.temporaryDirectory.appendingPathComponent("up_" + UUID().uuidString + ".body")

        do {
            FileManager.default.createFile(atPath: bodyFile.path, contents: nil)
            let out = try FileHandle(forWritingTo: bodyFile)
            defer {
                try? out.close()
                try? FileManager.default.removeItem(at: bodyFile)
            }

            func writeStr(_ s: String) {
                if let d = s.data(using: .utf8) {
                    out.write(d)
                }
            }

            writeStr("--\(boundary)\r\n")
            writeStr("Content-Disposition: form-data; name=\"mtime\"\r\n\r\n")
            writeStr("\(mtimeMs)\r\n")

            if !csrfToken.isEmpty {
                writeStr("--\(boundary)\r\n")
                writeStr("Content-Disposition: form-data; name=\"csrf_token\"\r\n\r\n")
                writeStr("\(csrfToken)\r\n")
            }

            writeStr("--\(boundary)\r\n")
            writeStr("Content-Disposition: form-data; name=\"files\"; filename=\"\(filename)\"\r\n")
            writeStr("Content-Type: application/octet-stream\r\n\r\n")

            let input = try FileHandle(forReadingFrom: fileURL)
            defer { try? input.close() }
            while true {
                let chunk = input.readData(ofLength: 1024 * 1024)
                if chunk.isEmpty { break }
                out.write(chunk)
            }

            writeStr("\r\n--\(boundary)--\r\n")
            try out.synchronize()

            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            if !csrfToken.isEmpty {
                req.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-Token")
            }

            let (data, resp) = try await session.upload(for: req, fromFile: bodyFile)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return "err"
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arr = obj["res"] as? [String],
               let first = arr.first {
                return first
            }
            return "ok"
        } catch {
            return "err"
        }
    }
}
