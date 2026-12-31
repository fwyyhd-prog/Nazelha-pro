import Foundation
import SwiftUI

// MARK: - أنواع الوسائط

enum MediaKind: String, Codable, CaseIterable {
    case video
    case audio
    case image
    case file

    var arabicName: String {
        switch self {
        case .video: return "فيديو"
        case .audio: return "صوت"
        case .image: return "صورة"
        case .file: return "ملف"
        }
    }

    var systemImage: String {
        switch self {
        case .video: return "film"
        case .audio: return "music.note"
        case .image: return "photo"
        case .file: return "doc"
        }
    }
}

// MARK: - حالة العلامة المائية

/// يرسلها الخادم كـ false (نظيف) أو true (موسوم) أو "unknown" (غير مؤكد).
enum WatermarkState: String, Codable, Hashable {
    case clean
    case watermarked
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            self = bool ? .watermarked : .clean
        } else if let string = try? container.decode(String.self) {
            switch string.lowercased() {
            case "false", "clean", "no": self = .clean
            case "true", "watermarked", "yes": self = .watermarked
            default: self = .unknown
            }
        } else {
            self = .unknown
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .clean: try container.encode(false)
        case .watermarked: try container.encode(true)
        case .unknown: try container.encode("unknown")
        }
    }

    var arabicBadge: String {
        switch self {
        case .clean: return "بدون علامة مائية ✓"
        case .watermarked: return "فيه علامة مائية ⚠"
        case .unknown: return "العلامة المائية غير مؤكدة"
        }
    }
}

// MARK: - صيغة متاحة للتنزيل (من الخادم أو رابط مباشر)

struct MediaFormat: Identifiable, Codable, Hashable {
    var id: String
    var label: String
    var kind: MediaKind
    var url: String
    var ext: String?
    var filesize: Int64?
    var width: Int?
    var height: Int?
    var abr: Double?
    var hasAudio: Bool
    var watermark: WatermarkState

    enum CodingKeys: String, CodingKey {
        case id, label, kind, url, ext, filesize, width, height, abr, watermark
        case hasAudio = "has_audio"
    }

    init(id: String, label: String, kind: MediaKind, url: String,
         ext: String? = nil, filesize: Int64? = nil,
         width: Int? = nil, height: Int? = nil, abr: Double? = nil,
         hasAudio: Bool = true, watermark: WatermarkState = .unknown) {
        self.id = id
        self.label = label
        self.kind = kind
        self.url = url
        self.ext = ext
        self.filesize = filesize
        self.width = width
        self.height = height
        self.abr = abr
        self.hasAudio = hasAudio
        self.watermark = watermark
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? "صيغة"
        kind = try c.decodeIfPresent(MediaKind.self, forKey: .kind) ?? .file
        url = try c.decode(String.self, forKey: .url)
        ext = try c.decodeIfPresent(String.self, forKey: .ext)
        filesize = try c.decodeIfPresent(Int64.self, forKey: .filesize)
        width = try c.decodeIfPresent(Int.self, forKey: .width)
        height = try c.decodeIfPresent(Int.self, forKey: .height)
        abr = try c.decodeIfPresent(Double.self, forKey: .abr)
        hasAudio = try c.decodeIfPresent(Bool.self, forKey: .hasAudio) ?? true
        watermark = try c.decodeIfPresent(WatermarkState.self, forKey: .watermark) ?? .unknown
    }
}

// MARK: - نتيجة الاستخراج من الخادم

struct ExtractResult: Codable {
    var title: String
    var platform: String
    var thumbnail: String?
    var duration: Double?
    var webpageURL: String?
    var note: String?
    var formats: [MediaFormat]

    enum CodingKeys: String, CodingKey {
        case title, platform, thumbnail, duration, formats, note
        case webpageURL = "webpage_url"
    }

    init(title: String, platform: String, thumbnail: String? = nil,
         duration: Double? = nil, webpageURL: String? = nil,
         note: String? = nil, formats: [MediaFormat]) {
        self.title = title
        self.platform = platform
        self.thumbnail = thumbnail
        self.duration = duration
        self.webpageURL = webpageURL
        self.note = note
        self.formats = formats
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "بدون عنوان"
        platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? "منصة"
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration)
        webpageURL = try c.decodeIfPresent(String.self, forKey: .webpageURL)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        formats = try c.decodeIfPresent([MediaFormat].self, forKey: .formats) ?? []
    }
}

// MARK: - عنصر تنزيل / مكتبة

enum DownloadStatus: String, Codable {
    case queued
    case downloading
    case paused
    case completed
    case failed
    case cancelled

    var arabicName: String {
        switch self {
        case .queued: return "في الانتظار"
        case .downloading: return "جارٍ التنزيل"
        case .paused: return "موقوف مؤقتًا"
        case .completed: return "اكتمل"
        case .failed: return "فشل"
        case .cancelled: return "أُلغي"
        }
    }
}

struct DownloadItem: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var sourceURL: String
    var remoteURL: String
    var formatLabel: String
    var kind: MediaKind
    var ext: String
    var thumbnailURL: String?
    var status: DownloadStatus
    var progress: Double
    var downloadedBytes: Int64
    var totalBytes: Int64
    var fileName: String?
    var isFavorite: Bool
    var errorMessage: String?
    var createdAt: Date
    /// مجلد المكتبة (اختياري — توافق مع بيانات النسخ القديمة)
    var folderID: UUID?
    /// قوائم التشغيل التي ينتمي لها العنصر
    var playlistIDs: [UUID]?

    init(title: String, sourceURL: String, remoteURL: String,
         formatLabel: String, kind: MediaKind, ext: String,
         thumbnailURL: String? = nil, totalBytes: Int64 = 0) {
        self.id = UUID()
        self.title = title
        self.sourceURL = sourceURL
        self.remoteURL = remoteURL
        self.formatLabel = formatLabel
        self.kind = kind
        self.ext = ext
        self.thumbnailURL = thumbnailURL
        self.status = .queued
        self.progress = 0
        self.downloadedBytes = 0
        self.totalBytes = totalBytes
        self.fileName = nil
        self.isFavorite = false
        self.errorMessage = nil
        self.createdAt = Date()
    }
}

// MARK: - سجل الروابط

struct HistoryEntry: Identifiable, Codable, Hashable {
    var id: UUID
    var url: String
    var title: String
    var platform: String
    var date: Date

    init(url: String, title: String, platform: String) {
        self.id = UUID()
        self.url = url
        self.title = title
        self.platform = platform
        self.date = Date()
    }
}

// MARK: - الإعدادات

struct AppSettings: Codable {
    var serverURL: String = "https://nazelha-pro.onrender.com"
    var apiKey: String = ""
    /// highest | balanced | audio
    var defaultQuality: String = "highest"
    var wifiOnly: Bool = false
    /// ar | en
    var language: String = "ar"
    /// dark | light | system
    var theme: String = "dark"
    var maxConcurrent: Int = 2
}

// MARK: - كشف المنصة والروابط المباشرة

enum PlatformDetector {
    static let supported: [(name: String, symbol: String)] = [
        ("YouTube", "play.rectangle.fill"),
        ("TikTok", "music.note"),
        ("Instagram", "camera.fill"),
        ("X", "at"),
        ("Facebook", "person.2.fill"),
        ("Pinterest", "pin.fill"),
        ("Twitch", "gamecontroller.fill"),
        ("LinkedIn", "briefcase.fill"),
        ("Tumblr", "textformat"),
        ("SoundCloud", "cloud.fill"),
        ("Vimeo", "video.fill"),
        ("Reddit", "bubble.left.fill"),
        ("رابط مباشر", "link"),
        ("بث HLS/DASH", "antenna.radiowaves.left.and.right"),
        ("أي رابط ويب", "globe")
    ]

    static func platformName(for urlString: String) -> String? {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased() else { return nil }
        if isStreamURL(url) { return "بث HLS/DASH" }
        if isDirectFile(url) { return "رابط مباشر" }
        let map: [(String, String)] = [
            ("youtube", "YouTube"), ("youtu.be", "YouTube"),
            ("tiktok", "TikTok"),
            ("instagram", "Instagram"),
            ("twitter", "X"), ("x.com", "X"),
            ("facebook", "Facebook"), ("fb.watch", "Facebook"),
            ("pinterest", "Pinterest"), ("pin.it", "Pinterest"),
            ("twitch", "Twitch"),
            ("linkedin", "LinkedIn"),
            ("tumblr", "Tumblr"),
            ("soundcloud", "SoundCloud"),
            ("vimeo", "Vimeo"),
            ("reddit", "Reddit"),
            ("threads", "Threads"),
            ("snapchat", "Snapchat"),
            ("dailymotion", "Dailymotion"),
            ("bilibili", "Bilibili")
        ]
        for (needle, name) in map where host.contains(needle) {
            return name
        }
        return "رابط ويب عام"
    }

    /// أي نوع ملف مباشر يُنزَّل كما هو دون خادم.
    static let directExtensions: [String: MediaKind] = [
        "mp4": .video, "mov": .video, "m4v": .video, "webm": .video, "mkv": .video,
        "avi": .video, "3gp": .video, "ts": .video,
        "mp3": .audio, "m4a": .audio, "wav": .audio, "aac": .audio, "ogg": .audio,
        "flac": .audio, "opus": .audio, "wma": .audio,
        "jpg": .image, "jpeg": .image, "png": .image, "gif": .image, "webp": .image,
        "heic": .image, "bmp": .image, "svg": .image, "tiff": .image,
        "pdf": .file, "zip": .file, "rar": .file, "7z": .file, "tar": .file, "gz": .file,
        "doc": .file, "docx": .file, "xls": .file, "xlsx": .file, "ppt": .file, "pptx": .file,
        "txt": .file, "csv": .file, "epub": .file, "apk": .file, "ipa": .file,
        "dmg": .file, "iso": .file, "bin": .file
    ]

    static func isDirectFile(_ url: URL) -> Bool {
        directExtensions[url.pathExtension.lowercased()] != nil
    }

    /// روابط بث HLS/DASH تحتاج الخادم (yt-dlp) لتحويلها إلى ملف.
    static func isStreamURL(_ url: URL) -> Bool {
        ["m3u8", "mpd"].contains(url.pathExtension.lowercased())
    }

    static func isStreamLink(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return false }
        return isStreamURL(url)
    }

    /// يبني نتيجة استخراج محلية لرابط ملف مباشر — يعمل بدون خادم.
    static func directResult(for urlString: String) -> ExtractResult? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let kind = directExtensions[url.pathExtension.lowercased()] else { return nil }
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        let title = name.isEmpty ? "ملف مباشر" : name.removingPercentEncoding ?? name
        let format = MediaFormat(
            id: "direct",
            label: "\(kind.arabicName) \(ext.uppercased())",
            kind: kind,
            url: trimmed,
            ext: ext,
            hasAudio: true,
            watermark: .clean
        )
        return ExtractResult(title: title, platform: "رابط مباشر",
                             webpageURL: trimmed, formats: [format])
    }
}

// MARK: - تنسيق الأرقام

enum FormatHelper {
    static func bytes(_ value: Int64) -> String {
        if value <= 0 { return "—" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: value)
    }

    static func duration(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "" }
        return bytes(Int64(bytesPerSecond)) + "/ث"
    }

    static func eta(remainingBytes: Int64, bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0, remainingBytes > 0 else { return "" }
        let seconds = Int(Double(remainingBytes) / bytesPerSecond)
        if seconds < 60 { return "متبقٍ \(seconds) ث" }
        if seconds < 3600 { return "متبقٍ \(seconds / 60) د" }
        return "متبقٍ \(seconds / 3600) س \(seconds % 3600 / 60) د"
    }
}

// MARK: - اختيار الصيغة الافتراضية (النظيف أولًا دائمًا)

extension ExtractResult {
    /// أعلى جودة نظيفة بدون علامة مائية متى توفرت، وإلا الأفضل المتاح.
    func defaultFormat(preference: String) -> MediaFormat? {
        func rank(_ format: MediaFormat) -> Int {
            switch format.watermark {
            case .clean: return 0
            case .unknown: return 1
            case .watermarked: return 2
            }
        }
        let sorted = formats.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.hasAudio != b.hasAudio { return a.hasAudio && !b.hasAudio }
            return (a.height ?? 0) > (b.height ?? 0)
        }
        switch preference {
        case "audio":
            return sorted.first(where: { $0.kind == .audio }) ?? sorted.first
        case "balanced":
            let videos = sorted.filter { $0.kind == .video }
            return videos.first(where: { ($0.height ?? 0) <= 720 && ($0.height ?? 0) > 0 })
                ?? videos.first ?? sorted.first
        default:
            return sorted.first(where: { $0.kind == .video }) ?? sorted.first
        }
    }

    var hasCleanFormat: Bool {
        formats.contains { $0.watermark == .clean }
    }
}


// MARK: - مجلدات وقوائم تشغيل المكتبة

struct LibraryFolder: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var symbol: String
    var createdAt: Date
    init(name: String, symbol: String = "folder.fill") {
        self.id = UUID(); self.name = name; self.symbol = symbol; self.createdAt = Date()
    }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var createdAt: Date
    init(name: String) {
        self.id = UUID(); self.name = name; self.createdAt = Date()
    }
}

// MARK: - بلاطات المنصات بألوان هوياتها

struct PlatformTile: Identifiable {
    let name: String
    let symbol: String
    let colors: [Color]
    var domains: [String] = []
    var id: String { name }
}

extension PlatformDetector {
    /// ترتيب مقصود: الأكثر استخدامًا أولًا، ثم بقية المنصات، ثم الروابط العامة.
    static let tiles: [PlatformTile] = [
        PlatformTile(name: "YouTube", symbol: "play.rectangle.fill",
                     colors: [Color(red: 0.85, green: 0.05, blue: 0.10), Color(red: 0.55, green: 0.02, blue: 0.05)]),
        PlatformTile(name: "TikTok", symbol: "music.note",
                     colors: [Color(red: 0.10, green: 0.85, blue: 0.85), Color(red: 0.95, green: 0.15, blue: 0.40)]),
        PlatformTile(name: "Instagram", symbol: "camera.fill",
                     colors: [Color(red: 0.98, green: 0.65, blue: 0.10), Color(red: 0.85, green: 0.15, blue: 0.45), Color(red: 0.45, green: 0.20, blue: 0.85)]),
        PlatformTile(name: "X", symbol: "at",
                     colors: [Color(red: 0.25, green: 0.25, blue: 0.30), Color.black]),
        PlatformTile(name: "Snapchat", symbol: "ghost.fill",
                     colors: [Color(red: 0.98, green: 0.85, blue: 0.10), Color(red: 0.95, green: 0.65, blue: 0.05)]),
        PlatformTile(name: "Facebook", symbol: "person.2.fill",
                     colors: [Color(red: 0.15, green: 0.45, blue: 0.95), Color(red: 0.05, green: 0.25, blue: 0.70)]),
        PlatformTile(name: "Pinterest", symbol: "pin.fill",
                     colors: [Color(red: 0.90, green: 0.10, blue: 0.20), Color(red: 0.60, green: 0.05, blue: 0.15)]),
        PlatformTile(name: "Twitch", symbol: "gamecontroller.fill",
                     colors: [Color(red: 0.60, green: 0.35, blue: 0.98), Color(red: 0.35, green: 0.15, blue: 0.75)]),
        PlatformTile(name: "SoundCloud", symbol: "cloud.fill",
                     colors: [Color(red: 0.98, green: 0.55, blue: 0.10), Color(red: 0.90, green: 0.35, blue: 0.05)]),
        PlatformTile(name: "LinkedIn", symbol: "briefcase.fill",
                     colors: [Color(red: 0.05, green: 0.45, blue: 0.75), Color(red: 0.02, green: 0.30, blue: 0.55)]),
        PlatformTile(name: "Threads", symbol: "at.circle.fill",
                     colors: [Color(red: 0.08, green: 0.08, blue: 0.10), Color(red: 0.35, green: 0.35, blue: 0.42)],
                     domains: ["threads.net", "threads.com"]),
        PlatformTile(name: "Reddit", symbol: "bubble.left.and.bubble.right.fill",
                     colors: [Color(red: 1.0, green: 0.32, blue: 0.0), Color(red: 1.0, green: 0.55, blue: 0.1)],
                     domains: ["reddit.com", "redd.it"]),
        PlatformTile(name: "Vimeo", symbol: "v.circle.fill",
                     colors: [Color(red: 0.10, green: 0.72, blue: 0.92), Color(red: 0.05, green: 0.45, blue: 0.75)],
                     domains: ["vimeo.com"]),
        PlatformTile(name: "Tumblr", symbol: "t.circle.fill",
                     colors: [Color(red: 0.13, green: 0.20, blue: 0.33), Color(red: 0.25, green: 0.38, blue: 0.58)],
                     domains: ["tumblr.com"]),
        PlatformTile(name: "Dailymotion", symbol: "d.circle.fill",
                     colors: [Color(red: 0.05, green: 0.35, blue: 0.95), Color(red: 0.35, green: 0.15, blue: 0.85)],
                     domains: ["dailymotion.com", "dai.ly"]),
        PlatformTile(name: "Bilibili", symbol: "tv.fill",
                     colors: [Color(red: 0.0, green: 0.68, blue: 0.85), Color(red: 0.95, green: 0.45, blue: 0.65)],
                     domains: ["bilibili.com", "b23.tv"]),
        PlatformTile(name: "رابط مباشر", symbol: "link",
                     colors: [Color(red: 0.15, green: 0.80, blue: 0.55), Color(red: 0.05, green: 0.55, blue: 0.40)]),
        PlatformTile(name: "بث HLS/DASH", symbol: "antenna.radiowaves.left.and.right",
                     colors: [Color(red: 0.55, green: 0.30, blue: 0.98), Color(red: 0.35, green: 0.15, blue: 0.75)]),
        PlatformTile(name: "أي رابط ويب", symbol: "globe",
                     colors: [Color(red: 0.25, green: 0.60, blue: 1.0), Color(red: 0.10, green: 0.35, blue: 0.85)])
    ]
}
