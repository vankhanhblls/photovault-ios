import Foundation
import SwiftUI

final class APIClient: ObservableObject {
    static let shared = APIClient()
    static let userAgent = "PhotoVault-iOS/8.0"

    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "pv_server_url") }
    }
    @Published var localServerURL: String {
        didSet { UserDefaults.standard.set(localServerURL, forKey: "pv_local_url") }
    }
    @Published var domainServerURL: String {
        didSet { UserDefaults.standard.set(domainServerURL, forKey: "pv_domain_url") }
    }
    @Published var activeConnectionLabel: String = "Mặc định"
    @Published var currentUser: UserInfo?
    @Published var needSetup: Bool = false
    @Published var isCheckingAuth: Bool = true
    @Published var dataRevision: Int = 0

    var csrfToken: String = ""
    private var requireManualLogin: Bool {
        get { UserDefaults.standard.bool(forKey: "pv_require_manual_login") }
        set { UserDefaults.standard.set(newValue, forKey: "pv_require_manual_login") }
    }
    let session: URLSession

    private init() {
        self.serverURL = UserDefaults.standard.string(forKey: "pv_server_url") ?? ""
        self.localServerURL = UserDefaults.standard.string(forKey: "pv_local_url") ?? ""
        self.domainServerURL = UserDefaults.standard.string(forKey: "pv_domain_url") ?? ""
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpShouldSetCookies = true
        cfg.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 1800
        self.session = URLSession(configuration: cfg)
    }

    func notifyDataChanged() {
        DispatchQueue.main.async {
            self.dataRevision &+= 1
        }
    }

    func clearAllCookies() {
        if let cookies = HTTPCookieStorage.shared.cookies {
            for cookie in cookies {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
    }

    private func invalidateLocalAuth(markManualRequired: Bool) {
        KeychainHelper.delete(account: "password")
        clearAllCookies()
        csrfToken = ""
        if markManualRequired {
            requireManualLogin = true
        }
    }

    func normalizeURL(_ raw: String, defaultScheme: String = "http") -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = defaultScheme + "://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private func probeServer(_ baseURL: String, timeout: TimeInterval = 2.5) async -> MeResponse? {
        guard !baseURL.isEmpty, let url = URL(string: baseURL + "/api/me") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try? JSONDecoder().decode(MeResponse.self, from: data)
        } catch {
            return nil
        }
    }

    private func syncURLsFromServer(_ me: MeResponse) async {
        let srvLocal = normalizeURL(me.local_url ?? "", defaultScheme: "http")
        let srvDomain = normalizeURL(me.domain_url ?? "", defaultScheme: "https")
        await MainActor.run {
            if !srvLocal.isEmpty && self.localServerURL != srvLocal {
                self.localServerURL = srvLocal
            }
            if !srvDomain.isEmpty && self.domainServerURL != srvDomain {
                self.domainServerURL = srvDomain
            }
        }
    }

    @discardableResult
    func resolveBestServerURL() async -> Bool {
        let local = localServerURL
        let domain = domainServerURL

        if !local.isEmpty, await probeServer(local, timeout: 2.2) != nil {
            await MainActor.run {
                self.serverURL = local
                self.activeConnectionLabel = "Mạng nội bộ (IP)"
            }
            return true
        }
        if !domain.isEmpty, await probeServer(domain, timeout: 5.0) != nil {
            await MainActor.run {
                self.serverURL = domain
                self.activeConnectionLabel = "Tên miền từ xa"
            }
            return true
        }
        if !serverURL.isEmpty, await probeServer(serverURL, timeout: 4.0) != nil {
            await MainActor.run {
                self.activeConnectionLabel = self.serverURL == local ? "Mạng nội bộ (IP)" : "Tên miền / Máy chủ"
            }
            return true
        }
        return false
    }

    func saveAndTestServers(localRaw: String, domainRaw: String) async -> (Bool, String) {
        let local = normalizeURL(localRaw, defaultScheme: "http")
        let domain = normalizeURL(domainRaw, defaultScheme: "https")
        guard !local.isEmpty || !domain.isEmpty else {
            return (false, "Vui lòng nhập ít nhất IP nội bộ hoặc Tên miền")
        }
        if !local.isEmpty, let decoded = await probeServer(local, timeout: 3.0) {
            await MainActor.run {
                self.localServerURL = local
                if !domain.isEmpty { self.domainServerURL = domain }
                self.serverURL = local
                self.activeConnectionLabel = "Mạng nội bộ (IP)"
                self.needSetup = decoded.need_setup ?? false
                self.csrfToken = decoded.csrf ?? ""
                if !self.requireManualLogin, let user = decoded.user { self.currentUser = user }
            }
            await syncURLsFromServer(decoded)
            return (true, "Đã kết nối qua mạng nội bộ (IP)")
        }
        if !domain.isEmpty, let decoded = await probeServer(domain, timeout: 6.0) {
            await MainActor.run {
                if !local.isEmpty { self.localServerURL = local }
                self.domainServerURL = domain
                self.serverURL = domain
                self.activeConnectionLabel = "Tên miền từ xa"
                self.needSetup = decoded.need_setup ?? false
                self.csrfToken = decoded.csrf ?? ""
                if !self.requireManualLogin, let user = decoded.user { self.currentUser = user }
            }
            await syncURLsFromServer(decoded)
            return (true, "Đã kết nối qua tên miền từ xa")
        }
        return (false, "Không kết nối được tới IP nội bộ hay Tên miền đã nhập")
    }

    func thumbURL(id: Int) -> URL? {
        URL(string: "\(serverURL)/thumb/\(id)")
    }

    func fileURL(id: Int, download: Bool = false) -> URL? {
        URL(string: "\(serverURL)/file/\(id)\(download ? "?dl=1" : "")")
    }

    func googleLoginURL() -> URL? {
        URL(string: "\(serverURL)/google/login")
    }

    func authHeaders(for url: URL) -> [String: String] {
        var headers = ["User-Agent": Self.userAgent]
        if let cookies = HTTPCookieStorage.shared.cookies(for: url) {
            let cookieHeader = HTTPCookie.requestHeaderFields(with: cookies)
            for (k, v) in cookieHeader {
                headers[k] = v
            }
        }
        return headers
    }

    func checkSession() async {
        _ = await resolveBestServerURL()
        if requireManualLogin {
            clearAllCookies()
            KeychainHelper.delete(account: "password")
            await MainActor.run {
                self.currentUser = nil
                self.isCheckingAuth = false
            }
            return
        }
        guard !serverURL.isEmpty, let url = URL(string: serverURL + "/api/me") else {
            await MainActor.run {
                self.currentUser = nil
                self.isCheckingAuth = false
            }
            return
        }
        do {
            let (data, resp) = try await session.data(from: url)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                let decoded = try JSONDecoder().decode(MeResponse.self, from: data)
                self.csrfToken = decoded.csrf ?? ""
                if let user = decoded.user {
                    await syncURLsFromServer(decoded)
                    await MainActor.run {
                        self.currentUser = user
                        self.needSetup = false
                        self.isCheckingAuth = false
                    }
                    Task { await BackupManager.shared.autoSyncStatusWithServerIfNeeded(force: true) }
                    return
                }
                if let savedUser = KeychainHelper.load(account: "username"),
                   let savedPass = KeychainHelper.load(account: "password"),
                   !savedUser.isEmpty, !savedPass.isEmpty, decoded.need_setup != true {
                    let (ok, _) = await login(name: savedUser, password: savedPass, isSetup: false)
                    if ok { return }
                }
                await MainActor.run {
                    self.currentUser = nil
                    self.needSetup = decoded.need_setup ?? false
                    self.isCheckingAuth = false
                }
                return
            }
        } catch {}
        await MainActor.run { self.isCheckingAuth = false }
    }

    func testServer(_ rawURL: String) async -> (Bool, String, Bool) {
        let normalized = normalizeURL(rawURL)
        guard let url = URL(string: normalized + "/api/me") else {
            return (false, "Địa chỉ URL không hợp lệ", false)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let decoded = try? JSONDecoder().decode(MeResponse.self, from: data) else {
                return (false, "Máy chủ không phản hồi đúng PhotoVault", false)
            }
            await MainActor.run {
                self.serverURL = normalized
                self.needSetup = decoded.need_setup ?? false
                self.csrfToken = decoded.csrf ?? ""
                if !self.requireManualLogin, let user = decoded.user { self.currentUser = user }
            }
            return (true, "Kết nối thành công", decoded.need_setup ?? false)
        } catch {
            return (false, "Không kết nối được: \(error.localizedDescription)", false)
        }
    }

    func login(name: String, password: String, isSetup: Bool) async -> (Bool, String) {
        let path = isSetup ? "/api/setup" : "/api/login"
        guard let url = URL(string: serverURL + path) else {
            return (false, "Chưa cấu hình máy chủ")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": name, "password": password])
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return (false, "Không nhận được phản hồi")
            }
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if http.statusCode == 200, (obj["ok"] as? Bool) == true {
                self.requireManualLogin = false
                self.csrfToken = (obj["csrf"] as? String) ?? ""
                KeychainHelper.save(name, account: "username")
                KeychainHelper.save(password, account: "password")
                await fetchMeOnly()
                return (true, "Đăng nhập thành công")
            }
            invalidateLocalAuth(markManualRequired: true)
            await MainActor.run { self.currentUser = nil }
            return (false, (obj["error"] as? String) ?? "Sai tên đăng nhập hoặc mật khẩu")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private func fetchMeOnly() async {
        guard let url = URL(string: serverURL + "/api/me") else { return }
        if let (data, _) = try? await session.data(from: url),
           let decoded = try? JSONDecoder().decode(MeResponse.self, from: data) {
            self.csrfToken = decoded.csrf ?? self.csrfToken
            await syncURLsFromServer(decoded)
            await MainActor.run {
                self.currentUser = decoded.user
                self.needSetup = decoded.need_setup ?? false
                self.isCheckingAuth = false
            }
            if decoded.user != nil {
                Task { await BackupManager.shared.autoSyncStatusWithServerIfNeeded(force: true) }
            }
        }
    }

    func logout() async {
        _ = await postJSON("/api/logout", body: [:])
        invalidateLocalAuth(markManualRequired: true)
        ImageCache.shared.clear()
        await MainActor.run { self.currentUser = nil }
    }

    func requestData(_ path: String, method: String = "GET", body: [String: Any]? = nil, retryOnAuth: Bool = true) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: serverURL + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if !csrfToken.isEmpty && method != "GET" {
            req.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-Token")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if (http.statusCode == 401 || http.statusCode == 403) && retryOnAuth {
            if let savedUser = KeychainHelper.load(account: "username"),
               let savedPass = KeychainHelper.load(account: "password"),
               !savedUser.isEmpty, !savedPass.isEmpty {
                let (ok, _) = await login(name: savedUser, password: savedPass, isSetup: false)
                if ok {
                    return try await requestData(path, method: method, body: body, retryOnAuth: false)
                }
            }
            if http.statusCode == 401 {
                await MainActor.run { self.currentUser = nil }
            }
        }
        return (data, http)
    }

    func postJSON(_ path: String, body: [String: Any], method: String = "POST") async -> (Bool, String?) {
        do {
            let (data, http) = try await requestData(path, method: method, body: body)
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if (200...299).contains(http.statusCode) {
                return (true, obj["error"] as? String)
            }
            return (false, (obj["error"] as? String) ?? "Lỗi máy chủ (\(http.statusCode))")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func fetchMedia(
        view: String = "all",
        albumId: Int? = nil,
        offset: Int = 0,
        limit: Int = 80,
        kind: String = "",
        cloud: String = "",
        year: String = "",
        month: String = "",
        fromDate: String = "",
        toDate: String = "",
        sort: String = "new",
        query: String = "",
        includeMeta: Bool = false
    ) async -> MediaPageResult? {
        var comps = URLComponents(string: serverURL + "/api/media")
        var qItems = [
            URLQueryItem(name: "paged", value: "1"),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "view", value: view),
            URLQueryItem(name: "sort", value: sort)
        ]
        if let albumId { qItems.append(URLQueryItem(name: "album", value: String(albumId))) }
        if !kind.isEmpty { qItems.append(URLQueryItem(name: "kind", value: kind)) }
        if !cloud.isEmpty { qItems.append(URLQueryItem(name: "cloud", value: cloud)) }
        if !year.isEmpty { qItems.append(URLQueryItem(name: "year", value: year)) }
        if !month.isEmpty { qItems.append(URLQueryItem(name: "month", value: month)) }
        if !fromDate.isEmpty { qItems.append(URLQueryItem(name: "from", value: fromDate)) }
        if !toDate.isEmpty { qItems.append(URLQueryItem(name: "to", value: toDate)) }
        if !query.isEmpty { qItems.append(URLQueryItem(name: "q", value: query)) }
        if includeMeta { qItems.append(URLQueryItem(name: "include_meta", value: "1")) }
        comps?.queryItems = qItems
        guard let url = comps?.url else { return nil }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let rawItems = (obj["items"] as? [[Any]]) ?? []
            let items = rawItems.compactMap { MediaItem.fromRow($0) }
            let total = (obj["total"] as? NSNumber)?.intValue ?? items.count
            let hasMore = (obj["has_more"] as? Bool) ?? false
            let years = (obj["years"] as? [NSNumber])?.map { $0.intValue } ?? []
            return MediaPageResult(items: items, total: total, hasMore: hasMore, years: years)
        } catch {
            return nil
        }
    }

    func fetchAllServerFilenames() async -> Set<String> {
        guard let (data, http) = try? await requestData("/api/media?view=all"),
              http.statusCode == 200,
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else {
            return []
        }
        var names = Set<String>()
        names.reserveCapacity(rows.count)
        for row in rows {
            if row.count > 5, let name = row[5] as? String, !name.isEmpty {
                names.insert(name.lowercased())
            }
        }
        return names
    }

    func fetchStats() async -> StatsInfo? {
        guard let (data, http) = try? await requestData("/api/stats"), http.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(StatsInfo.self, from: data)
    }

    func fetchInfo(id: Int) async -> [String: String] {
        guard let (data, http) = try? await requestData("/api/info/\(id)"), http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj { out[k] = "\(v)" }
        return out
    }

    func updateMeta(id: Int, name: String, note: String) async -> (Bool, String?) {
        let res = await postJSON("/api/media/\(id)/meta", body: ["name": name, "note": note])
        if res.0 { notifyDataChanged() }
        return res
    }

    func mediaAction(ids: [Int], op: String) async -> (Bool, String?) {
        let res = await postJSON("/api/action", body: ["ids": ids, "op": op])
        if res.0 { notifyDataChanged() }
        return res
    }

    func downloadZip(ids: [Int]) async -> URL? {
        guard let url = URL(string: serverURL + "/api/zip") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !csrfToken.isEmpty { req.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-Token") }
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["ids": ids])
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("photos.zip")
            try? FileManager.default.removeItem(at: dest)
            try data.write(to: dest)
            return dest
        } catch {
            return nil
        }
    }

    func fetchAlbums() async -> [AlbumItem] {
        guard let (data, http) = try? await requestData("/api/albums"), http.statusCode == 200,
              let arr = try? JSONDecoder().decode([AlbumItem].self, from: data) else { return [] }
        return arr
    }

    func createAlbum(name: String) async -> (Bool, String?) {
        let res = await postJSON("/api/albums", body: ["name": name])
        if res.0 { notifyDataChanged() }
        return res
    }

    func renameAlbum(id: Int, name: String) async -> (Bool, String?) {
        let res = await postJSON("/api/albums/\(id)", body: ["name": name], method: "PATCH")
        if res.0 { notifyDataChanged() }
        return res
    }

    func deleteAlbum(id: Int) async -> (Bool, String?) {
        do {
            let (_, http) = try await requestData("/api/albums/\(id)", method: "DELETE")
            let ok = (200...299).contains(http.statusCode)
            if ok { notifyDataChanged() }
            return (ok, nil)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func updateAlbumMedia(albumId: Int, ids: [Int], op: String) async -> (Bool, String?) {
        let res = await postJSON("/api/albums/\(albumId)", body: ["ids": ids, "op": op])
        if res.0 { notifyDataChanged() }
        return res
    }

    func fetchDuplicates(mode: String) async -> DuplicateResult? {
        guard let (data, http) = try? await requestData("/api/duplicates?mode=\(mode)"), http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let rawGroups = (obj["groups"] as? [[String: Any]]) ?? []
        let groups: [DuplicateGroup] = rawGroups.compactMap { g in
            let key = (g["key"] as? String) ?? UUID().uuidString
            let label = (g["label"] as? String) ?? ""
            let count = (g["count"] as? NSNumber)?.intValue ?? 0
            let rawItems = (g["items"] as? [[Any]]) ?? []
            let items = rawItems.compactMap { MediaItem.fromRow($0) }
            return DuplicateGroup(id: key, label: label, count: count, items: items)
        }
        return DuplicateResult(
            mode: mode,
            totalGroups: (obj["total_groups"] as? NSNumber)?.intValue ?? groups.count,
            totalItems: (obj["total_items"] as? NSNumber)?.intValue ?? 0,
            groups: groups
        )
    }

    func fetchShares() async -> [ShareLinkItem] {
        guard let (data, http) = try? await requestData("/api/shares"), http.statusCode == 200,
              let arr = try? JSONDecoder().decode([ShareLinkItem].self, from: data) else { return [] }
        return arr
    }

    func createShare(ids: [Int], title: String, days: Int, password: String, allowDownload: Bool, urlMode: String = "auto") async -> (CreateShareResult?, String?) {
        do {
            let (data, http) = try await requestData("/api/shares", method: "POST", body: [
                "ids": ids,
                "title": title,
                "days": days,
                "password": password,
                "allow_download": allowDownload,
                "url_mode": urlMode
            ])
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if (200...299).contains(http.statusCode), let url = obj["url"] as? String {
                let res = CreateShareResult(
                    url: url,
                    urlLocal: (obj["url_local"] as? String) ?? "",
                    urlDomain: (obj["url_domain"] as? String) ?? ""
                )
                return (res, nil)
            }
            return (nil, (obj["error"] as? String) ?? "Không tạo được liên kết")
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    func fetchLargeFiles(minMB: Int = 20, limit: Int = 100) async -> LargeFilesResult? {
        guard let (data, http) = try? await requestData("/api/large_files?min_mb=\(minMB)&limit=\(limit)"),
              http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let rawItems = (obj["items"] as? [[Any]]) ?? []
        let items = rawItems.compactMap { MediaItem.fromRow($0) }
        let total = (obj["total"] as? NSNumber)?.intValue ?? items.count
        let totalSize = (obj["total_size"] as? NSNumber)?.int64Value ?? 0
        return LargeFilesResult(items: items, total: total, totalSize: totalSize)
    }

    func fetchSecurityLogs() async -> [String] {
        guard let (data, http) = try? await requestData("/api/security/logs"),
              http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let logs = obj["logs"] as? [String] else { return [] }
        return logs
    }

    func deleteShare(token: String) async {
        _ = try? await requestData("/api/shares/\(token)", method: "DELETE")
    }

    func fetchStatus() async -> ServerStatusInfo? {
        guard let (data, http) = try? await requestData("/api/status"), http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let scan = (obj["scan"] as? [String: Any]) ?? [:]
        let g = (obj["g"] as? [String: Any]) ?? [:]
        let cnt = (obj["counts"] as? [String: NSNumber]) ?? [:]
        let rawRec = (obj["recent"] as? [[Any]]) ?? []
        let recItems: [GoogleRecentItem] = rawRec.compactMap { arr in
            guard arr.count >= 4,
                  let id = (arr[0] as? NSNumber)?.intValue,
                  let name = arr[1] as? String,
                  let st = arr[2] as? String else { return nil }
            let sz = (arr[3] as? NSNumber)?.int64Value ?? 0
            return GoogleRecentItem(id: id, name: name, status: st, size: sz)
        }
        return ServerStatusInfo(
            scanRunning: (scan["running"] as? Bool) ?? false,
            scanMsg: (scan["msg"] as? String) ?? "",
            scanFound: (scan["found"] as? NSNumber)?.intValue ?? 0,
            scanSeen: (scan["seen"] as? NSNumber)?.intValue ?? 0,
            scanRemoved: (scan["removed"] as? NSNumber)?.intValue ?? 0,
            gConfigured: (g["configured"] as? Bool) ?? false,
            gConnected: (g["connected"] as? Bool) ?? false,
            gRunning: (g["running"] as? Bool) ?? false,
            gPulling: (g["pulling"] as? Bool) ?? false,
            gImporting: (g["importing"] as? Bool) ?? false,
            gCur: (g["cur"] as? String) ?? "",
            gSent: (g["sent"] as? NSNumber)?.int64Value ?? 0,
            gTotal: (g["total"] as? NSNumber)?.int64Value ?? 0,
            gPullDone: (g["pull_done"] as? NSNumber)?.intValue ?? 0,
            gPullTotal: (g["pull_total"] as? NSNumber)?.intValue ?? 0,
            gImpDone: (g["imp_done"] as? NSNumber)?.intValue ?? 0,
            gImpTotal: (g["imp_total"] as? NSNumber)?.intValue ?? 0,
            gMsg: (g["msg"] as? String) ?? "",
            doneCount: cnt["done"]?.intValue ?? 0,
            uploadingCount: cnt["uploading"]?.intValue ?? 0,
            pendingCount: cnt["pending"]?.intValue ?? 0,
            errorCount: cnt["error"]?.intValue ?? 0,
            noneCount: cnt["none"]?.intValue ?? 0,
            recent: recItems
        )
    }

    func fetchServerSettings() async -> ServerSettingsInfo? {
        guard let (data, http) = try? await requestData("/api/settings"), http.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(ServerSettingsInfo.self, from: data)
    }

    func updateServerSettings(_ body: [String: Any]) async -> (Bool, String?) {
        await postJSON("/api/settings", body: body)
    }

    func fetchDrives() async -> [DriveInfo] {
        guard let (data, http) = try? await requestData("/api/drives"), http.statusCode == 200,
              let arr = try? JSONDecoder().decode([DriveInfo].self, from: data) else { return [] }
        return arr
    }

    func fetchGoogleConfig() async -> GoogleConfigInfo? {
        guard let (data, http) = try? await requestData("/api/google/config"), http.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(GoogleConfigInfo.self, from: data)
    }

    func saveGoogleConfig(clientId: String, clientSecret: String, rawJson: String) async -> (Bool, String?) {
        await postJSON("/api/google/config", body: ["client_id": clientId, "client_secret": clientSecret, "json": rawJson])
    }

    func deleteGoogleConfig() async {
        _ = try? await requestData("/api/google/config", method: "DELETE")
    }

    func googleLogout() async -> (Bool, String?) {
        await postJSON("/google/logout", body: [:])
    }

    func googlePickerStart() async -> (String?, String?) {
        do {
            let (data, http) = try await requestData("/api/google/picker/start", method: "POST", body: [:])
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if (200...299).contains(http.statusCode), let uri = obj["uri"] as? String {
                return (uri, nil)
            }
            return (nil, (obj["error"] as? String) ?? "Không mở được Google Picker")
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    func googlePickerImport() async -> (Bool, String) {
        do {
            let (data, http) = try await requestData("/api/google/picker/import", method: "POST", body: [:])
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if (obj["waiting"] as? Bool) == true {
                return (false, "Bạn chưa chọn xong ảnh trên Google Photos")
            }
            if (200...299).contains(http.statusCode) {
                return (true, "Đang nhập ảnh đã chọn (tự kiểm tra trùng)...")
            }
            return (false, (obj["error"] as? String) ?? "Lỗi nhập ảnh")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func triggerScan(prune: Bool = false) async -> (Bool, String?) {
        await postJSON("/api/settings", body: ["scan": true, "prune": prune])
    }

    func triggerGoogleSync(ids: [Int]? = nil, retry: Bool = false) async -> (Bool, String?) {
        var body: [String: Any] = [:]
        if let ids { body["ids"] = ids }
        if retry { body["retry"] = true }
        return await postJSON("/api/google/sync", body: body)
    }

    func triggerGooglePull() async -> (Bool, String?) {
        await postJSON("/api/google/pull", body: [:])
    }

    func changePassword(old: String, new: String) async -> (Bool, String?) {
        await postJSON("/api/password", body: ["old": old, "new": new])
    }

    func fetchUsers() async -> [UserAccount] {
        guard let (data, http) = try? await requestData("/api/users"), http.statusCode == 200,
              let arr = try? JSONDecoder().decode([UserAccount].self, from: data) else { return [] }
        return arr
    }

    func saveUser(name: String, role: String, password: String, perms: [String]? = nil) async -> (Bool, String?) {
        var body: [String: Any] = ["name": name, "role": role, "password": password]
        if let perms { body["perms"] = perms }
        return await postJSON("/api/users", body: body)
    }

    func deleteUser(name: String) async -> (Bool, String?) {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return (false, "Tên không hợp lệ")
        }
        do {
            let (data, http) = try await requestData("/api/users/\(encoded)", method: "DELETE")
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            return ((200...299).contains(http.statusCode), obj["error"] as? String)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func downloadFileToTemp(id: Int, filename: String) async -> URL? {
        guard let url = fileURL(id: id, download: true) else { return nil }
        do {
            let (tempLoc, resp) = try await session.download(from: url)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tempLoc, to: dest)
            return dest
        } catch {
            return nil
        }
    }

    func uploadFile(fileURL: URL, filename: String, mtimeMs: Int64, retryOnAuth: Bool = true) async -> String {
        guard let url = URL(string: serverURL + "/api/upload") else { return "err" }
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
                if let d = s.data(using: .utf8) { out.write(d) }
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
            guard let http = resp as? HTTPURLResponse else { return "err" }
            if (http.statusCode == 401 || http.statusCode == 403) && retryOnAuth {
                if let savedUser = KeychainHelper.load(account: "username"),
                   let savedPass = KeychainHelper.load(account: "password"),
                   !savedUser.isEmpty, !savedPass.isEmpty {
                    let (ok, _) = await login(name: savedUser, password: savedPass, isSetup: false)
                    if ok {
                        return await uploadFile(fileURL: fileURL, filename: filename, mtimeMs: mtimeMs, retryOnAuth: false)
                    }
                }
            }
            guard (200...299).contains(http.statusCode) else { return "err" }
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
