import Foundation

struct UserInfo: Codable, Equatable {
    let name: String
    let role: String
    let perms: [String]

    func has(_ perm: String) -> Bool {
        perms.contains(perm)
    }
}

struct MeResponse: Codable {
    let user: UserInfo?
    let need_setup: Bool?
    let csrf: String?
    let local_url: String?
    let domain_url: String?
}

struct MediaItem: Identifiable, Hashable {
    let id: Int
    let taken: Double
    let kind: String
    var fav: Bool
    let gs: String
    var name: String
    let size: Int64
    var note: String
    let width: Int
    let height: Int

    var isVideo: Bool { kind == "video" }
    var date: Date { Date(timeIntervalSince1970: taken) }

    static func fromRow(_ arr: [Any]) -> MediaItem? {
        guard arr.count >= 7,
              let id = (arr[0] as? NSNumber)?.intValue else { return nil }
        let taken = (arr[1] as? NSNumber)?.doubleValue ?? 0
        let kind = (arr[2] as? String) ?? "image"
        let fav = ((arr[3] as? NSNumber)?.intValue ?? 0) != 0
        let gs = (arr[4] as? String) ?? ""
        let name = (arr[5] as? String) ?? ""
        let size = (arr[6] as? NSNumber)?.int64Value ?? 0
        let note = arr.count > 7 ? ((arr[7] as? String) ?? "") : ""
        let width = arr.count > 8 ? ((arr[8] as? NSNumber)?.intValue ?? 0) : 0
        let height = arr.count > 9 ? ((arr[9] as? NSNumber)?.intValue ?? 0) : 0
        return MediaItem(id: id, taken: taken, kind: kind, fav: fav, gs: gs, name: name, size: size, note: note, width: width, height: height)
    }
}

struct MediaPageResult {
    let items: [MediaItem]
    let total: Int
    let hasMore: Bool
    let years: [Int]
}

struct AlbumItem: Identifiable, Codable, Hashable {
    let id: Int
    let name: String
    let n: Int
    let cover: Int?
}

struct StatsInfo: Codable {
    let total: Int
    let total_size: Int64
    let images: Int
    let images_size: Int64
    let videos: Int
    let videos_size: Int64
    let favorites: Int
    let trash: Int
    let trash_size: Int64
    let albums: Int
    let disk_total: Int64
    let disk_used: Int64
    let disk_free: Int64
    let storage_path: String?
}

struct DuplicateGroup: Identifiable {
    let id: String
    let label: String
    let count: Int
    let items: [MediaItem]
}

struct DuplicateResult {
    let mode: String
    let totalGroups: Int
    let totalItems: Int
    let groups: [DuplicateGroup]
}

struct ShareLinkItem: Identifiable, Codable {
    var id: String { token }
    let token: String
    let title: String
    let count: Int
    let has_password: Bool
    let allow_download: Bool
    let expires_at: Double
    let expired: Bool
    let created_by: String
    let created_at: Double
    let views: Int
    let url: String
    let url_local: String?
    let url_domain: String?
}

struct CreateShareResult {
    let url: String
    let urlLocal: String
    let urlDomain: String
}

struct LargeFilesResult {
    let items: [MediaItem]
    let total: Int
    let totalSize: Int64
}

struct UserAccount: Identifiable, Codable {
    var id: String { name }
    let name: String
    let role: String
    let perms: [String]
}

struct DriveInfo: Identifiable, Codable {
    var id: String { path }
    let path: String
    let label: String
    let fs: String
    let device: String
    let total: Int64
    let free: Int64
}

struct ServerSettingsInfo: Codable {
    let storage: String?
    let roots: [String]?
    let auto_scan: Bool?
    let interval: Int?
    let auto_google: Bool?
    let local_url: String?
    let domain_url: String?
    let lan_ip: String?
    let port: Int?
}

struct GoogleConfigInfo: Codable {
    let configured: Bool
    let client_id_masked: String
    let redirect_uri: String
    let encrypted: Bool
    let cipher: String
}

struct GoogleRecentItem: Identifiable {
    let id: Int
    let name: String
    let status: String
    let size: Int64
}

struct ServerStatusInfo {
    let scanRunning: Bool
    let scanMsg: String
    let scanFound: Int
    let scanSeen: Int
    let scanRemoved: Int
    let gConfigured: Bool
    let gConnected: Bool
    let gRunning: Bool
    let gPulling: Bool
    let gImporting: Bool
    let gCur: String
    let gSent: Int64
    let gTotal: Int64
    let gPullDone: Int
    let gPullTotal: Int
    let gImpDone: Int
    let gImpTotal: Int
    let gMsg: String
    let doneCount: Int
    let uploadingCount: Int
    let pendingCount: Int
    let errorCount: Int
    let noneCount: Int
    let recent: [GoogleRecentItem]
}

let allPermissionsList: [(String, String)] = [
    ("view", "Xem"),
    ("upload", "Tải lên"),
    ("edit", "Sửa/Album"),
    ("delete", "Xóa"),
    ("download", "Tải về"),
    ("google", "Google"),
    ("settings", "Cài đặt"),
    ("users", "Người dùng")
]

let defaultRolePermissions: [String: [String]] = [
    "admin": ["view", "upload", "edit", "delete", "download", "google", "settings", "users"],
    "editor": ["view", "upload", "edit", "delete", "download"],
    "viewer": ["view", "download"]
]

func formatBytes(_ bytes: Int64) -> String {
    let b = Double(bytes)
    if b >= 1e12 { return String(format: "%.2f TB", b / 1e12) }
    if b >= 1e9 { return String(format: "%.2f GB", b / 1e9) }
    if b >= 1e6 { return String(format: "%.1f MB", b / 1e6) }
    return String(format: "%.0f KB", max(1, b / 1e3))
}
