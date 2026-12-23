import Foundation

enum APIError: LocalizedError {
    case serverNotConfigured
    case invalidServerURL
    case invalidLink
    case unauthorized
    case serverMessage(String)
    case network(String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .serverNotConfigured:
            return "لم تُدخل عنوان خادم الاستخراج بعد. اذهب إلى الإعدادات وأدخل عنوان خادمك، أو الصق رابط ملف مباشر (mp4/mp3/jpg) ليعمل بدون خادم."
        case .invalidServerURL:
            return "عنوان الخادم غير صحيح. تأكد أنه يبدأ بـ http:// أو https://"
        case .invalidLink:
            return "الرابط غير صحيح. الصق رابطًا كاملًا يبدأ بـ https://"
        case .unauthorized:
            return "رفض الخادم الطلب: مفتاح API غير صحيح أو مفقود. راجعه في الإعدادات."
        case .serverMessage(let message):
            return message
        case .network(let message):
            return "تعذر الاتصال بالخادم: \(message)"
        case .decoding:
            return "رد الخادم بصيغة غير متوقعة. تأكد أن الخادم يعمل بأحدث نسخة."
        }
    }
}

struct APIClient {
    var serverURL: String
    var apiKey: String

    private func baseURL() throws -> URL {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError.serverNotConfigured }
        let cleaned = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        guard let url = URL(string: cleaned),
              let scheme = url.scheme, scheme == "http" || scheme == "https",
              url.host != nil else {
            throw APIError.invalidServerURL
        }
        return url
    }

    private func makeRequest(path: String, method: String) throws -> URLRequest {
        let url = try baseURL().appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        }
        return request
    }

    /// فحص صحة الخادم. يرجع وصفًا مختصرًا عند النجاح.
    func healthCheck() async throws -> String {
        let request = try makeRequest(path: "health", method: "GET")
        let (data, response) = try await perform(request)
        try validate(response: response, data: data)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let version = json["yt_dlp_version"] as? String {
            return "الخادم يعمل ✓ (yt-dlp \(version))"
        }
        return "الخادم يعمل ✓"
    }

    /// استخراج صيغ التنزيل المتاحة لرابط منصة.
    func extract(url link: String) async throws -> ExtractResult {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme, scheme == "http" || scheme == "https" else {
            throw APIError.invalidLink
        }
        var request = try makeRequest(path: "extract", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["url": trimmed])
        let (data, response) = try await perform(request)
        try validate(response: response, data: data)
        do {
            let result = try JSONDecoder().decode(ExtractResult.self, from: data)
            if result.formats.isEmpty {
                throw APIError.serverMessage("لم يجد الخادم صيغًا قابلة للتنزيل لهذا الرابط. قد يكون المحتوى خاصًا أو محميًا.")
            }
            return result
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.decoding
        }
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch {
            throw APIError.network(error.localizedDescription)
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let detail = json["detail"] as? String, !detail.isEmpty {
                throw APIError.serverMessage(detail)
            }
            throw APIError.serverMessage("رد الخادم بخطأ (\(http.statusCode)). حاول مجددًا أو حدّث yt-dlp على الخادم.")
        }
    }
}

// MARK: - فحص رابط مباشر بدون خادم (HEAD + Content-Type/Disposition)

extension APIClient {
    /// إن كان الرابط ملفًا مباشرًا بأي نوع (حتى بدون امتداد في الرابط)
    /// يرجع نتيجة جاهزة للتنزيل من التطبيق مباشرة، وإلا nil.
    static func probeDirectFile(url link: String) async -> ExtractResult? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme, scheme == "http" || scheme == "https" else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 20
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<400).contains(http.statusCode) else { return nil }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "")
            .components(separatedBy: ";").first?
            .trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        // صفحات HTML ليست ملفًا مباشرًا — تذهب للخادم (generic + مسح الصفحة)
        if contentType.contains("text/html") || contentType.contains("application/xhtml") {
            return nil
        }
        if contentType.contains("mpegurl") || contentType.contains("dash+xml") {
            return nil // بث HLS/DASH عبر الخادم
        }

        let disposition = http.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        var fileName = Self.fileName(fromDisposition: disposition)
        if fileName == nil {
            let last = url.lastPathComponent
            if !last.isEmpty && last != "/" { fileName = last.removingPercentEncoding ?? last }
        }
        let extFromName = ((fileName ?? "") as NSString).pathExtension.lowercased()
        let ext = !extFromName.isEmpty ? extFromName
            : (Self.extensionForContentType(contentType) ?? "bin")
        let kind = Self.kindForContentType(contentType)
            ?? PlatformDetector.directExtensions[ext] ?? .file
        var title = fileName ?? "ملف مباشر"
        if (title as NSString).pathExtension.lowercased() == ext {
            title = (title as NSString).deletingPathExtension
        }
        if title.isEmpty { title = "ملف مباشر" }
        let size = http.expectedContentLength > 0 ? http.expectedContentLength : nil
        let format = MediaFormat(
            id: "direct-probe",
            label: "\(kind.arabicName) \(ext.uppercased())",
            kind: kind,
            url: trimmed,
            ext: ext,
            filesize: size,
            hasAudio: true,
            watermark: .clean
        )
        return ExtractResult(title: title, platform: "رابط مباشر",
                             webpageURL: trimmed, formats: [format])
    }

    static func fileName(fromDisposition disposition: String) -> String? {
        // filename*=UTF-8''name.ext  أو  filename="name.ext"
        for part in disposition.components(separatedBy: ";") {
            let piece = part.trimmingCharacters(in: .whitespaces)
            if piece.lowercased().hasPrefix("filename*=") {
                let value = String(piece.dropFirst("filename*=".count))
                let encoded = value.components(separatedBy: "''").last ?? value
                return encoded.removingPercentEncoding ?? encoded
            }
            if piece.lowercased().hasPrefix("filename=") {
                var value = String(piece.dropFirst("filename=".count))
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                return value.removingPercentEncoding ?? value
            }
        }
        return nil
    }

    static func kindForContentType(_ contentType: String) -> MediaKind? {
        if contentType.hasPrefix("video/") { return .video }
        if contentType.hasPrefix("audio/") { return .audio }
        if contentType.hasPrefix("image/") { return .image }
        if contentType.hasPrefix("application/") || contentType.hasPrefix("text/") { return .file }
        return nil
    }

    static func extensionForContentType(_ contentType: String) -> String? {
        let map: [String: String] = [
            "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm",
            "video/x-matroska": "mkv",
            "audio/mpeg": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a",
            "audio/wav": "wav", "audio/x-wav": "wav", "audio/ogg": "ogg", "audio/flac": "flac",
            "image/jpeg": "jpg", "image/png": "png", "image/gif": "gif",
            "image/webp": "webp", "image/heic": "heic",
            "application/pdf": "pdf", "application/zip": "zip",
            "application/x-rar-compressed": "rar", "application/x-7z-compressed": "7z",
            "application/octet-stream": "bin", "text/plain": "txt"
        ]
        return map[contentType]
    }
}
