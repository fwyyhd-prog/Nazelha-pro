import Combine
import ActivityKit
import Foundation
import UIKit
import Network
import Photos
import UserNotifications

/// الحالة المركزية للتطبيق: الإعدادات، السجل، مدير التنزيلات، المكتبة.
/// الحفظ محلي بـ JSON (Codable) داخل مجلد المستندات — بسيط وموثوق.
final class AppStore: NSObject, ObservableObject {

    @Published var settings = AppSettings() {
        didSet { save(settings, to: "settings.json") }
    }
    @Published var items: [DownloadItem] = []
    @Published var history: [HistoryEntry] = []
    @Published var folders: [LibraryFolder] = []
    @Published var playlists: [Playlist] = []
    @Published var speeds: [UUID: Double] = [:]
    @Published var toastMessage: String?
    @Published var selectedTab: Int = 0
    @Published var pendingURL: String?
    @Published var isOnWiFi: Bool = true
    @Published var isConnected: Bool = true

    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var lastSample: [UUID: (bytes: Int64, date: Date)] = [:]
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "nazzelha.network")

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    override init() {
        super.init()
        loadAll()
        startNetworkMonitor()
    }

    // MARK: - ترجمة الواجهة (عربي افتراضي / إنجليزي)

    func tr(_ arabic: String, _ english: String) -> String {
        settings.language == "en" ? english : arabic
    }

    var apiClient: APIClient {
        APIClient(serverURL: settings.serverURL, apiKey: settings.apiKey)
    }

    // MARK: - مسارات الملفات

    var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var downloadsURL: URL {
        let url = documentsURL.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private var resumeURL: URL {
        let url = documentsURL.appendingPathComponent("ResumeData", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func fileURL(for item: DownloadItem) -> URL? {
        guard let fileName = item.fileName else { return nil }
        let url = downloadsURL.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var totalStorageBytes: Int64 {
        items.filter { $0.status == .completed }
            .reduce(0) { sum, item in
                guard let url = fileURL(for: item),
                      let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                      let size = attrs[.size] as? NSNumber
                else { return sum }
                return sum + size.int64Value
            }
    }

    // MARK: - الحفظ والتحميل (JSON)

    private func save<T: Encodable>(_ value: T, to fileName: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: documentsURL.appendingPathComponent(fileName), options: .atomic)
    }

    private func load<T: Decodable>(_ type: T.Type, from fileName: String) -> T? {
        let url = documentsURL.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private func loadAll() {
        if let saved = load(AppSettings.self, from: "settings.json") {
            settings = saved
        }
        if let savedItems = load([DownloadItem].self, from: "downloads.json") {
            // أي تنزيل كان جاريًا عند إغلاق التطبيق يصبح موقوفًا قابلًا للاستئناف/إعادة البدء.
            items = savedItems.map { item in
                var copy = item
                if copy.status == .downloading || copy.status == .queued {
                    copy.status = .paused
                }
                return copy
            }
        }
        if let savedHistory = load([HistoryEntry].self, from: "history.json") {
            history = savedHistory
        }
        if let savedFolders = load([LibraryFolder].self, from: "folders.json") {
            folders = savedFolders
        }
        if let savedPlaylists = load([Playlist].self, from: "playlists.json") {
            playlists = savedPlaylists
        }
        // قيمة محفوظة فارغة لعنوان الخادم ترجع للافتراضي بدل كسر الاستخراج
        if settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.serverURL = "https://nazelha-pro.onrender.com"
        }
    }

    private func persistItems() { save(items, to: "downloads.json") }
    private func persistHistory() { save(history, to: "history.json") }

    // MARK: - مراقبة الشبكة (لخيار Wi-Fi فقط)

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isConnected = path.status == .satisfied
                self?.isOnWiFi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    /// تحذير Wi-Fi فقط: يرجع رسالة إن كان التنزيل الآن سيستهلك بيانات الجوال.
    var wifiWarning: String? {
        if settings.wifiOnly && isConnected && !isOnWiFi {
            return tr("خيار «Wi-Fi فقط» مفعّل وأنت الآن على بيانات الجوال. اتصل بـ Wi-Fi أو عطّل الخيار من الإعدادات.",
                      "“Wi-Fi only” is on and you are on cellular data. Connect to Wi-Fi or disable the option in Settings.")
        }
        return nil
    }

    // MARK: - السجل ومنع التكرار

    func isDuplicate(url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return history.contains { $0.url == trimmed }
            || items.contains { $0.sourceURL == trimmed && $0.status == .completed }
    }

    func addHistory(url: String, title: String, platform: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        history.removeAll { $0.url == trimmed }
        history.insert(HistoryEntry(url: trimmed, title: title, platform: platform), at: 0)
        if history.count > 200 { history = Array(history.prefix(200)) }
        persistHistory()
    }

    func clearHistory() {
        history.removeAll()
        persistHistory()
    }

    func removeHistory(_ entry: HistoryEntry) {
        history.removeAll { $0.id == entry.id }
        persistHistory()
    }

    // MARK: - بدء التنزيلات وإدارتها

    @discardableResult
    func enqueue(result: ExtractResult, format: MediaFormat, sourceURL: String) -> DownloadItem {
        let ext = (format.ext?.isEmpty == false ? format.ext! : "mp4").lowercased()
        var item = DownloadItem(
            title: result.title,
            sourceURL: sourceURL.trimmingCharacters(in: .whitespacesAndNewlines),
            remoteURL: format.url,
            formatLabel: format.label,
            kind: format.kind,
            ext: ext,
            thumbnailURL: result.thumbnail,
            totalBytes: format.filesize ?? 0
        )
        item.status = .queued
        items.insert(item, at: 0)
        addHistory(url: sourceURL, title: result.title, platform: result.platform)
        persistItems()
        requestNotificationPermissionIfNeeded()
        pumpQueue()
        return item
    }

    private var activeCount: Int {
        items.filter { $0.status == .downloading }.count
    }

    private func pumpQueue() {
        let limit = max(1, settings.maxConcurrent)
        guard activeCount < limit else { return }
        // الأقدم في الانتظار أولًا (القائمة مرتبة الأحدث أولًا، فنأخذ من النهاية)
        let queued = items.filter { $0.status == .queued }.reversed()
        for item in queued {
            if activeCount >= limit { break }
            startTask(for: item.id)
        }
    }

    private func startTask(for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items[index]
        let task: URLSessionDownloadTask
        let resumeFile = resumeURL.appendingPathComponent("\(id.uuidString).data")
        if let resumeData = try? Data(contentsOf: resumeFile), !resumeData.isEmpty {
            task = session.downloadTask(withResumeData: resumeData)
            try? FileManager.default.removeItem(at: resumeFile)
        } else {
            guard let url = URL(string: item.remoteURL) else {
                update(id: id) { $0.status = .failed; $0.errorMessage = "رابط التنزيل غير صالح." }
                return
            }
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                             forHTTPHeaderField: "User-Agent")
            // تنزيلات الدمج/البث تمر عبر خادم المستخدم وتحتاج مفتاحه
            let server = settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !server.isEmpty, !settings.apiKey.isEmpty,
               item.remoteURL.hasPrefix(server) {
                request.setValue(settings.apiKey, forHTTPHeaderField: "X-API-Key")
            }
            task = session.downloadTask(with: request)
        }
        task.taskDescription = id.uuidString
        tasks[id] = task
        lastSample[id] = (item.downloadedBytes, Date())
        update(id: id) { $0.status = .downloading; $0.errorMessage = nil }
        if let current = items.first(where: { $0.id == id }) {
            startLiveActivity(for: current)
        }
        task.resume()
    }

    func pause(_ item: DownloadItem) {
        guard let task = tasks[item.id] else {
            update(id: item.id) { $0.status = .paused }
            persistItems()
            return
        }
        task.cancel(byProducingResumeData: { [weak self] resumeData in
            guard let self else { return }
            if let resumeData, !resumeData.isEmpty {
                let file = self.resumeURL.appendingPathComponent("\(item.id.uuidString).data")
                try? resumeData.write(to: file, options: .atomic)
            }
            DispatchQueue.main.async {
                self.tasks[item.id] = nil
                self.speeds[item.id] = nil
                self.update(id: item.id) { $0.status = .paused }
                self.persistItems()
                self.pumpQueue()
            }
        })
    }

    func resume(_ item: DownloadItem) {
        update(id: item.id) { $0.status = .queued; $0.errorMessage = nil }
        persistItems()
        pumpQueue()
    }

    func cancel(_ item: DownloadItem) {
        tasks[item.id]?.cancel()
        tasks[item.id] = nil
        speeds[item.id] = nil
        try? FileManager.default.removeItem(
            at: resumeURL.appendingPathComponent("\(item.id.uuidString).data"))
        update(id: item.id) { $0.status = .cancelled; $0.progress = 0; $0.downloadedBytes = 0 }
        persistItems()
        pumpQueue()
    }

    func retry(_ item: DownloadItem) {
        update(id: item.id) {
            $0.status = .queued
            $0.progress = 0
            $0.downloadedBytes = 0
            $0.errorMessage = nil
        }
        persistItems()
        pumpQueue()
    }

    func delete(_ item: DownloadItem) {
        tasks[item.id]?.cancel()
        tasks[item.id] = nil
        if let url = fileURL(for: item) {
            try? FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(
            at: resumeURL.appendingPathComponent("\(item.id.uuidString).data"))
        items.removeAll { $0.id == item.id }
        persistItems()
        pumpQueue()
    }

    func toggleFavorite(_ item: DownloadItem) {
        update(id: item.id) { $0.isFavorite.toggle() }
        persistItems()
    }

    func deleteAllCompleted() {
        for item in items where item.status == .completed {
            if let url = fileURL(for: item) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        items.removeAll { $0.status == .completed }
        persistItems()
    }

    private func update(id: UUID, _ change: (inout DownloadItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }


    // MARK: - مجلدات وقوائم تشغيل

    func createFolder(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        folders.append(LibraryFolder(name: trimmed))
        save(folders, to: "folders.json")
    }

    func deleteFolder(_ folder: LibraryFolder) {
        folders.removeAll { $0.id == folder.id }
        for index in items.indices where items[index].folderID == folder.id {
            items[index].folderID = nil
        }
        save(folders, to: "folders.json")
        persistItems()
    }

    func assign(_ item: DownloadItem, toFolder folder: LibraryFolder?) {
        update(id: item.id) { $0.folderID = folder?.id }
        persistItems()
    }

    func createPlaylist(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        playlists.append(Playlist(name: trimmed))
        save(playlists, to: "playlists.json")
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        for index in items.indices {
            items[index].playlistIDs?.removeAll { $0 == playlist.id }
        }
        save(playlists, to: "playlists.json")
        persistItems()
    }

    func togglePlaylist(_ item: DownloadItem, playlist: Playlist) {
        update(id: item.id) { current in
            var ids = current.playlistIDs ?? []
            if ids.contains(playlist.id) {
                ids.removeAll { $0 == playlist.id }
            } else {
                ids.append(playlist.id)
            }
            current.playlistIDs = ids
        }
        persistItems()
    }

    func playlistItems(_ playlist: Playlist) -> [DownloadItem] {
        items.filter { $0.status == .completed && ($0.playlistIDs ?? []).contains(playlist.id) }
    }

    // MARK: - إضافة ملف محلي (ناتج تحويل/ضغط) للمكتبة

    @discardableResult
    func addLocalFile(at source: URL, title: String, kind: MediaKind, ext: String) -> DownloadItem {
        var item = DownloadItem(title: title, sourceURL: "محلي",
                                remoteURL: "", formatLabel: ext.uppercased(),
                                kind: kind, ext: ext)
        let fileName = safeFileName(title: title, ext: ext, id: item.id)
        let destination = downloadsURL.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            var size: Int64 = 0
            if let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
               let number = attrs[.size] as? NSNumber {
                size = number.int64Value
            }
            item.status = .completed
            item.progress = 1
            item.fileName = fileName
            item.downloadedBytes = size
            item.totalBytes = size
        } catch {
            item.status = .failed
            item.errorMessage = "تعذر حفظ الملف المحوّل: \(error.localizedDescription)"
        }
        items.insert(item, at: 0)
        persistItems()
        return item
    }

    // MARK: - العودة للكونتينر

    /// يرجع لقائمة zKontainer/LiveContainer. إن لم يكن التطبيق داخل
    /// كونتينر يشرح ذلك بدل زر صامت.
    func returnToContainer() {
        let candidates = [
            "zcontainer://livecontainer-launch?bundle-name=ui",
            "livecontainer://livecontainer-launch?bundle-name=ui",
            "livecontainer2://livecontainer-launch?bundle-name=ui",
            "livecontainer3://livecontainer-launch?bundle-name=ui"
        ]
        for candidate in candidates {
            if let url = URL(string: candidate),
               UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
        toastMessage = tr("لم يُعثر على كونتينر (zKontainer/LiveContainer) على هذا الجهاز — الزر يعمل عند تشغيل أزهلني داخله.",
                          "No container found on this device.")
    }

    // MARK: - Live Activity (الجزيرة الديناميكية وشاشة القفل)

    private var liveActivities: [UUID: Activity<DownloadActivityAttributes>] = [:]
    private var lastActivityUpdate: [UUID: Date] = [:]

    var liveActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func startLiveActivity(for item: DownloadItem) {
        guard liveActivitiesEnabled, liveActivities[item.id] == nil else { return }
        let attributes = DownloadActivityAttributes(title: item.title)
        let state = DownloadActivityAttributes.ContentState(
            progress: item.progress,
            downloadedText: "\(FormatHelper.bytes(item.downloadedBytes)) / \(FormatHelper.bytes(item.totalBytes))",
            speedText: "", etaText: "", statusText: item.status.arabicName)
        do {
            liveActivities[item.id] = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil))
        } catch {
            // التثبيت الجانبي/الكونتينر قد يمنع الامتداد — التقدم داخل
            // التطبيق والإشعارات يبقيان بديلًا، ولا ندّعي أنها تعمل.
        }
    }

    func updateLiveActivity(for item: DownloadItem) {
        guard let activity = liveActivities[item.id] else { return }
        let now = Date()
        if let last = lastActivityUpdate[item.id], now.timeIntervalSince(last) < 1.5 {
            return
        }
        lastActivityUpdate[item.id] = now
        let speed = speeds[item.id] ?? 0
        let remaining = max(0, item.totalBytes - item.downloadedBytes)
        let state = DownloadActivityAttributes.ContentState(
            progress: item.progress,
            downloadedText: "\(FormatHelper.bytes(item.downloadedBytes)) / \(FormatHelper.bytes(item.totalBytes))",
            speedText: speed > 0 ? FormatHelper.speed(speed) : "",
            etaText: speed > 0 ? FormatHelper.eta(remainingBytes: remaining, bytesPerSecond: speed) : "",
            statusText: item.status.arabicName)
        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func endLiveActivity(for item: DownloadItem) {
        guard let activity = liveActivities.removeValue(forKey: item.id) else { return }
        lastActivityUpdate[item.id] = nil
        let state = DownloadActivityAttributes.ContentState(
            progress: item.status == .completed ? 1 : item.progress,
            downloadedText: FormatHelper.bytes(item.totalBytes),
            speedText: "", etaText: "", statusText: item.status.arabicName)
        Task {
            await activity.end(ActivityContent(state: state, staleDate: nil),
                               dismissalPolicy: .after(Date().addingTimeInterval(20)))
        }
    }

    // MARK: - الحفظ في الصور

    func saveToPhotos(_ item: DownloadItem) {
        guard let url = fileURL(for: item) else {
            toastMessage = tr("الملف غير موجود محليًا.", "File not found locally.")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard let self else { return }
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    self.toastMessage = self.tr("لم تمنح إذن الحفظ في الصور. فعّله من إعدادات iOS ← أزهلني.",
                                                "Photos permission denied. Enable it in iOS Settings.")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                if item.kind == .video {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                } else if item.kind == .image {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
            } completionHandler: { success, error in
                DispatchQueue.main.async {
                    if success {
                        self.toastMessage = self.tr("حُفظ في الصور ✓", "Saved to Photos ✓")
                    } else {
                        self.toastMessage = self.tr("تعذر الحفظ في الصور: \(error?.localizedDescription ?? "")",
                                                    "Could not save to Photos.")
                    }
                }
            }
        }
    }

    // MARK: - الإشعارات المحلية

    private var didRequestNotifications = false

    func requestNotificationPermissionIfNeeded() {
        guard !didRequestNotifications else { return }
        didRequestNotifications = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyCompleted(title: String) {
        let content = UNMutableNotificationContent()
        content.title = tr("اكتمل التنزيل ✓", "Download complete ✓")
        content.body = title
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - اسم ملف آمن

    private func safeFileName(title: String, ext: String, id: UUID) -> String {
        let illegal = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        var base = title.components(separatedBy: illegal).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.count > 60 { base = String(base.prefix(60)) }
        if base.isEmpty { base = "media" }
        return "\(base)-\(id.uuidString.prefix(8)).\(ext)"
    }
}

// MARK: - URLSessionDownloadDelegate

extension AppStore: URLSessionDownloadDelegate {

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let idString = downloadTask.taskDescription,
              let id = UUID(uuidString: idString) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // حساب السرعة من آخر عينة
            let now = Date()
            if let last = self.lastSample[id] {
                let elapsed = now.timeIntervalSince(last.date)
                if elapsed >= 0.5 {
                    let delta = Double(totalBytesWritten - last.bytes)
                    if delta >= 0 {
                        self.speeds[id] = delta / elapsed
                    }
                    self.lastSample[id] = (totalBytesWritten, now)
                }
            } else {
                self.lastSample[id] = (totalBytesWritten, now)
            }
            self.update(id: id) { item in
                item.downloadedBytes = totalBytesWritten
                if totalBytesExpectedToWrite > 0 {
                    item.totalBytes = totalBytesExpectedToWrite
                    item.progress = min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
                }
            }
            if let current = self.items.first(where: { $0.id == id }) {
                self.updateLiveActivity(for: current)
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let idString = downloadTask.taskDescription,
              let id = UUID(uuidString: idString) else { return }
        // يجب نقل الملف فورًا قبل عودة الدالة
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("nazzelha-\(id.uuidString)")
        try? FileManager.default.removeItem(at: tempCopy)
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.update(id: id) {
                    $0.status = .failed
                    $0.errorMessage = "تعذر حفظ الملف المنزّل."
                }
                self?.persistItems()
            }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let item = self.items.first(where: { $0.id == id }) else { return }
            let fileName = self.safeFileName(title: item.title, ext: item.ext, id: id)
            let destination = self.downloadsURL.appendingPathComponent(fileName)
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.moveItem(at: tempCopy, to: destination)
                var size = item.totalBytes
                if let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
                   let number = attrs[.size] as? NSNumber {
                    size = number.int64Value
                }
                self.update(id: id) {
                    $0.status = .completed
                    $0.progress = 1
                    $0.fileName = fileName
                    $0.downloadedBytes = size
                    $0.totalBytes = size
                    $0.errorMessage = nil
                }
                self.notifyCompleted(title: item.title)
            } catch {
                self.update(id: id) {
                    $0.status = .failed
                    $0.errorMessage = "تعذر حفظ الملف في المكتبة: \(error.localizedDescription)"
                }
            }
            self.tasks[id] = nil
            self.speeds[id] = nil
            if let current = self.items.first(where: { $0.id == id }) {
                self.endLiveActivity(for: current)
            }
            self.persistItems()
            self.pumpQueue()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard let error,
              let idString = task.taskDescription,
              let id = UUID(uuidString: idString) else { return }
        // الإلغاء اليدوي/الإيقاف المؤقت يصل هنا أيضًا — لا نعتبره فشلًا
        if (error as NSError).code == NSURLErrorCancelled { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
               !resumeData.isEmpty {
                let file = self.resumeURL.appendingPathComponent("\(id.uuidString).data")
                try? resumeData.write(to: file, options: .atomic)
                self.update(id: id) {
                    $0.status = .paused
                    $0.errorMessage = "انقطع الاتصال — يمكنك الاستئناف."
                }
            } else {
                self.update(id: id) {
                    $0.status = .failed
                    $0.errorMessage = error.localizedDescription
                }
            }
            self.tasks[id] = nil
            self.speeds[id] = nil
            if let current = self.items.first(where: { $0.id == id }) {
                self.endLiveActivity(for: current)
            }
            self.persistItems()
            self.pumpQueue()
        }
    }
}
