import ActivityKit
import Foundation

/// سمات Live Activity لمتابعة التحميل من الجزيرة الديناميكية وشاشة القفل.
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var progress: Double
        var downloadedText: String
        var speedText: String
        var etaText: String
        var statusText: String
    }
    var title: String
}
