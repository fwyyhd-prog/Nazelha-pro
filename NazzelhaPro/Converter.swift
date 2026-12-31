import AVFoundation
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// محرك تحويل الصيغ: محلي على الجهاز قد الإمكان (AVFoundation/ImageIO)،
/// وما لا يدعمه الجهاز (MP3/MKV/WebM...) عبر خادم المستخدم ffmpeg —
/// وكل صيغة موسومة بمكان تنفيذها بصراحة في الواجهة.
enum ConvertEngine {

    struct Target: Identifiable, Hashable {
        let ext: String
        let label: String
        let kind: MediaKind
        let local: Bool
        var id: String { ext }
        var placeLabel: String { local ? "على الجهاز" : "عبر الخادم" }
    }

    static let videoTargets: [Target] = [
        .init(ext: "mp4", label: "MP4", kind: .video, local: true),
        .init(ext: "mov", label: "MOV", kind: .video, local: true),
        .init(ext: "m4v", label: "M4V", kind: .video, local: true),
        .init(ext: "mkv", label: "MKV", kind: .video, local: false),
        .init(ext: "webm", label: "WebM", kind: .video, local: false),
        .init(ext: "avi", label: "AVI", kind: .video, local: false),
        .init(ext: "gif", label: "GIF متحرك", kind: .video, local: false),
        .init(ext: "3gp", label: "3GP", kind: .video, local: false),
        .init(ext: "ts", label: "TS", kind: .video, local: false),
    ]
    static let audioTargets: [Target] = [
        .init(ext: "m4a", label: "M4A", kind: .audio, local: true),
        .init(ext: "mp3", label: "MP3", kind: .audio, local: false),
        .init(ext: "wav", label: "WAV", kind: .audio, local: false),
        .init(ext: "aac", label: "AAC", kind: .audio, local: false),
        .init(ext: "flac", label: "FLAC", kind: .audio, local: false),
        .init(ext: "ogg", label: "OGG", kind: .audio, local: false),
        .init(ext: "opus", label: "Opus", kind: .audio, local: false),
        .init(ext: "wma", label: "WMA", kind: .audio, local: false),
        .init(ext: "aiff", label: "AIFF", kind: .audio, local: false),
    ]
    static let imageTargets: [Target] = [
        .init(ext: "jpg", label: "JPG", kind: .image, local: true),
        .init(ext: "png", label: "PNG", kind: .image, local: true),
        .init(ext: "heic", label: "HEIC", kind: .image, local: true),
        .init(ext: "webp", label: "WebP", kind: .image, local: false),
        .init(ext: "bmp", label: "BMP", kind: .image, local: false),
        .init(ext: "tiff", label: "TIFF", kind: .image, local: false),
        .init(ext: "pdf", label: "PDF", kind: .file, local: true),
    ]

    static func targets(for kind: MediaKind) -> [Target] {
        switch kind {
        case .video: return videoTargets + audioTargets + imageTargets.filter { $0.ext == "gif" || $0.ext == "jpg" || $0.ext == "png" }
        case .audio: return audioTargets
        case .image: return imageTargets
        case .file: return videoTargets + audioTargets + imageTargets
        }
    }

    enum ConvertError: LocalizedError {
        case unsupported(String)
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .unsupported(let m), .failed(let m): return m
            }
        }
    }

    /// تحويل محلي. height اختياري لضغط/تصغير الدقة (فيديو).
    static func convertLocal(source: URL, target: Target, height: Int = 0,
                             progress: @escaping (Double) -> Void) async throws -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(base)-converted.\(target.ext)")
        try? FileManager.default.removeItem(at: out)

        if target.kind == .image || target.ext == "pdf" {
            if let image = UIImage(contentsOfFile: source.path) {
                try convertImage(image, to: target.ext, out: out)
                progress(1)
                return out
            }
            // صورة من فيديو: أول إطار
            let asset = AVURLAsset(url: source)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            let cg = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
            try convertImage(UIImage(cgImage: cg), to: target.ext, out: out)
            progress(1)
            return out
        }

        let asset = AVURLAsset(url: source)
        let preset: String
        let fileType: AVFileType
        switch target.ext {
        case "m4a":
            preset = AVAssetExportPresetAppleM4A; fileType = .m4a
        case "wav":
            preset = AVAssetExportPresetPassthrough; fileType = .wav
        case "mov":
            preset = presetForHeight(height); fileType = .mov
        default:
            preset = presetForHeight(height); fileType = .mp4
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConvertError.unsupported("جهازك لا يدعم التحويل إلى \(target.label) محليًا — جرّب عبر الخادم.")
        }
        session.outputURL = out
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true
        let timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            progress(Double(session.progress))
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        timer.invalidate()
        progress(1)
        if session.status == .completed {
            return out
        }
        throw ConvertError.failed(session.error?.localizedDescription
            ?? "تعذر التحويل محليًا إلى \(target.label). جرّب صيغة عبر الخادم.")
    }

    private static func presetForHeight(_ height: Int) -> String {
        switch height {
        case 2160: return AVAssetExportPreset3840x2160
        case 1080: return AVAssetExportPreset1920x1080
        case 720: return AVAssetExportPreset1280x720
        case 540: return AVAssetExportPreset960x540
        case 360: return AVAssetExportPreset640x480
        default: return AVAssetExportPresetHighestQuality
        }
    }

    private static func convertImage(_ image: UIImage, to ext: String, out: URL) throws {
        let data: Data?
        switch ext {
        case "jpg": data = image.jpegData(compressionQuality: 0.92)
        case "png": data = image.pngData()
        case "heic":
            let mutable = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                mutable, UTType.heic.identifier as CFString, 1, nil),
                  let cg = image.cgImage else {
                throw ConvertError.failed("تعذر إنشاء HEIC على هذا الجهاز.")
            }
            CGImageDestinationAddImage(dest, cg, nil)
            guard CGImageDestinationFinalize(dest) else {
                throw ConvertError.failed("تعذر إنشاء HEIC على هذا الجهاز.")
            }
            data = mutable as Data
        case "pdf":
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: image.size))
            data = renderer.pdfData { context in
                context.beginPage()
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
        default:
            throw ConvertError.unsupported("تحويل الصورة إلى \(ext.uppercased()) يتم عبر الخادم.")
        }
        guard let data else { throw ConvertError.failed("تعذر تحويل الصورة.") }
        try data.write(to: out)
    }

    /// تحويل عبر خادم المستخدم (ffmpeg): رفع الملف واستلام الناتج.
    static func convertViaServer(source: URL, target: Target, height: Int = 0,
                                 serverURL: String, apiKey: String) async throws -> URL {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let base = URL(string: trimmed) else {
            throw ConvertError.failed("عنوان الخادم غير مضبوط في الإعدادات.")
        }
        let boundary = "Azhalni-\(UUID().uuidString)"
        var request = URLRequest(url: base.appendingPathComponent("convert"))
        request.httpMethod = "POST"
        request.timeoutInterval = 900
        request.setValue("multipart/form-data; boundary=\(boundary)",
                         forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "X-API-Key") }
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("target", target.ext)
        if height > 0 { field("height", String(height)) }
        let fileData = try Data(contentsOf: source)
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(source.lastPathComponent)\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ConvertError.failed("رد غير متوقع من الخادم.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let detail = json["detail"] as? String {
                throw ConvertError.failed(detail)
            }
            throw ConvertError.failed("رفض الخادم التحويل (\(http.statusCode)).")
        }
        let baseName = source.deletingPathExtension().lastPathComponent
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(baseName)-converted.\(target.ext)")
        try? FileManager.default.removeItem(at: out)
        try data.write(to: out)
        return out
    }
}
