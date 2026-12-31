import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import UIKit
import WebKit

/// مشغّل أصلي يعمل في الخلفية ومع إطفاء الشاشة، مع تحكم شاشة القفل.
/// المصدر صيغة مستخرجة عبر خادم المستخدم (/stream) — لا إعلانات أصلًا
/// لأن التشغيل من مصدر الفيديو مباشرة، لا من صفحة يوتيوب.
final class BackgroundPlayer: ObservableObject {
    static let shared = BackgroundPlayer()
    @Published var player: AVPlayer?
    @Published var title: String = ""
    @Published var isPlaying = false
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var artworkURL: String?

    func play(url: URL, title: String, apiKey: String, artworkURL: String? = nil) {
        stop()
        self.title = title
        self.artworkURL = artworkURL
        activateAudioSession()
        let asset: AVURLAsset
        if apiKey.isEmpty {
            asset = AVURLAsset(url: url)
        } else {
            asset = AVURLAsset(url: url, options: [
                "AVURLAssetHTTPHeaderFieldsKey": ["X-API-Key": apiKey]
            ])
        }
        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.allowsExternalPlayback = true
        // السبب الجذري لتوقف الخلفية سابقًا: بدون هذه السياسة يوقف
        // النظام تشغيل الفيديو عند إطفاء الشاشة/الخروج من التطبيق
        newPlayer.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        newPlayer.preventsDisplaySleepDuringVideoPlayback = false
        player = newPlayer
        newPlayer.play()
        isPlaying = true
        setupRemoteCommands()
        observeInterruptions()
        loadArtwork()
        updateNowPlaying()
        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main
        ) { [weak self] _ in self?.updateNowPlaying() }
        statusObserver = newPlayer.observe(\.timeControlStatus,
                                           options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                self?.isPlaying = player.timeControlStatus == .playing
                self?.updateNowPlaying()
            }
        }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback,
                                 options: [.allowAirPlay])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    private func observeInterruptions() {
        NotificationCenter.default.removeObserver(
            self, name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil)
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .ended {
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                .contains(.shouldResume) {
                activateAudioSession()
                player?.play()
                isPlaying = true
            }
        }
        updateNowPlaying()
    }

    private func loadArtwork() {
        guard let artworkURL, let url = URL(string: artworkURL) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                self?.artworkImage = image
                self?.updateNowPlaying()
            }
        }.resume()
    }

    private var artworkImage: UIImage?

    func toggle() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause(); isPlaying = false
        } else {
            activateAudioSession()
            player.play(); isPlaying = true
        }
        updateNowPlaying()
    }

    func seek(by seconds: Double) {
        guard let player, let item = player.currentItem else { return }
        let target = max(0, item.currentTime().seconds + seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        updateNowPlaying()
    }

    func stop() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
        artworkImage = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand,
                        center.togglePlayPauseCommand,
                        center.skipForwardCommand, center.skipBackwardCommand,
                        center.changePlaybackPositionCommand] {
            command.removeTarget(nil)
            command.isEnabled = true
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        center.playCommand.addTarget { [weak self] _ in
            self?.activateAudioSession()
            self?.player?.play(); self?.isPlaying = true; self?.updateNowPlaying()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.player?.pause(); self?.isPlaying = false; self?.updateNowPlaying()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.toggle(); return .success
        }
        center.skipForwardCommand.addTarget { [weak self] _ in
            self?.seek(by: 15); return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            self?.seek(by: -15); return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent
            else { return .commandFailed }
            self?.player?.seek(to: CMTime(seconds: event.positionTime,
                                           preferredTimescale: 600))
            self?.updateNowPlaying()
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let player, let item = player.currentItem else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title.isEmpty ? "أزهلني" : title,
            MPMediaItemPropertyArtist: "أزهلني",
            MPNowPlayingInfoPropertyPlaybackRate: player.rate,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: item.currentTime().seconds
        ]
        let duration = item.duration.seconds
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if let artworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(
                boundsSize: artworkImage.size) { _ in artworkImage }
        }
        info[MPNowPlayingInfoPropertyMediaType] =
            MPNowPlayingInfoMediaType.video.rawValue
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState =
            player.timeControlStatus == .playing ? .playing : .paused
    }
}

/// عرض فيديو بـAVPlayerLayer مباشرة — SwiftUI VideoPlayer كان يوقف
/// التشغيل عند الانتقال للخلفية، وAVPlayerLayer مع سياسة الخلفية يكمل.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

/// شاشة تشغيل يوتيوب: استخراج عبر الخادم ثم تشغيل أصلي بالخلفية،
/// أو تنزيل مباشر. لا إعلانات لأن المصدر مباشر.
struct YouTubePlayView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var bgPlayer = BackgroundPlayer.shared
    @State private var urlText = ""
    @State private var result: ExtractResult?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showBrowser = false
    @State private var embedID: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.auroraBackground
                ScrollView {
                    VStack(spacing: 18) {
                        header
                        linkCard
                        if let embedID {
                            embedSection(embedID)
                        }
                        if isLoading {
                            ProgressView { Text("جارٍ الاستخراج من الخادم…") }
                                .tint(.white).foregroundStyle(.white)
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.subheadline).foregroundStyle(.orange)
                                .padding(14).cardStyle()
                        }
                        if let result {
                            resultSection(result)
                        }
                        if bgPlayer.player != nil {
                            playerSection
                        }
                        browserButton
                        noteCard
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("يوتيوب — مشاهدة رسمية")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("إغلاق") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("تم") { focused = false }.bold()
                }
            }
            .sheet(isPresented: $showBrowser) {
                YouTubeBrowserView { link in
                    urlText = link
                    showBrowser = false
                    embedID = Self.videoID(from: link)
                }
                .environmentObject(store)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.85, green: 0.05, blue: 0.10),
                                                  Color(red: 0.55, green: 0.02, blue: 0.05)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 62, height: 62)
                    .shadow(color: .red.opacity(0.45), radius: 12, y: 6)
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 30)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("يوتيوب على مزاجك")
                    .font(.title2.bold()).foregroundStyle(.white)
                Text("مشاهدة رسمية داخل التطبيق — التحميل للمملوك/المصرح فقط")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
        }
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField("الصق رابط يوتيوب أو Shorts…", text: $urlText)
                    .focused($focused)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.white)
                    .padding(14)
                    .background(Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button {
                    if let text = UIPasteboard.general.string {
                        urlText = HomeView.firstURL(in: text) ?? text
                    }
                } label: {
                    Text("لصق").bold().foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .background(Theme.pasteBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            Button {
                focused = false
                embedID = Self.videoID(from: urlText)
                if embedID == nil {
                    errorMessage = "provider_blocked: تعذر التعرف على معرف الفيديو من الرابط."
                } else {
                    errorMessage = nil
                }
            } label: {
                Label("مشاهدة رسمية", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle(enabled: !urlText.isEmpty && !isLoading))
            .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isLoading)
        }
        .padding(18).cardStyle()
    }


    static func videoID(from link: String) -> String? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return nil }
        if url.host?.contains("youtu.be") == true {
            let id = url.lastPathComponent
            return id.isEmpty ? nil : id
        }
        if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value, !query.isEmpty {
            return query
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let index = parts.firstIndex(where: { ["shorts", "embed", "live"].contains($0) }),
           index + 1 < parts.count {
            return parts[index + 1]
        }
        return nil
    }

    private func embedSection(_ id: String) -> some View {
        VStack(spacing: 12) {
            YouTubeEmbedView(videoID: id)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            if let url = URL(string: "https://www.youtube.com/watch?v=\(id)") {
                Link(destination: url) {
                    Label("فتح في يوتيوب", systemImage: "arrow.up.forward.app")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.red.opacity(0.85)).clipShape(Capsule())
                }
            }
            Text("مشاهدة رسمية مرئية عبر مشغّل يوتيوب المضمّن. لا تنزيل ولا تشغيل خلفية ليوتيوب؛ الخلفية للوسائط المحلية المصرحة في المكتبة.")
                .font(.caption).foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .padding(18).cardStyle()
    }

    private func resultSection(_ result: ExtractResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(result.title)
                .font(.headline).foregroundStyle(.white).lineLimit(3)
            ForEach(result.formats.filter { $0.kind == .video || $0.kind == .audio }) { format in
                HStack(spacing: 10) {
                    Image(systemName: format.kind.systemImage)
                        .foregroundStyle(.white.opacity(0.8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(format.label).font(.subheadline.bold()).foregroundStyle(.white)
                        if let size = format.filesize, size > 0 {
                            Text("≈ \(FormatHelper.bytes(size))")
                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    Spacer()
                    if !format.id.contains("+") {
                        Button {
                            play(format: format, result: result)
                        } label: {
                            Label("تشغيل", systemImage: "play.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Color.red.opacity(0.85))
                                .foregroundStyle(.white).clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        store.enqueue(result: result, format: format, sourceURL: urlText)
                        store.toastMessage = "أُضيف إلى التحميلات ✓"
                        store.selectedTab = 1
                        dismiss()
                    } label: {
                        Label("تنزيل", systemImage: "arrow.down.to.line")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Theme.violet.opacity(0.85))
                            .foregroundStyle(.white).clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(Color.black.opacity(0.25))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Text("التشغيل الفوري للجودات المدمجة (فيديو+صوت). الجودات العالية المدمجة عبر الخادم تُنزَّل كملف ثم تعمل من المكتبة بالخلفية أيضًا.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(18).cardStyle()
    }

    private var playerSection: some View {
        VStack(spacing: 12) {
            if let player = bgPlayer.player {
                PlayerLayerView(player: player)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            HStack(spacing: 14) {
                Button {
                    bgPlayer.toggle()
                } label: {
                    Label(bgPlayer.isPlaying ? "إيقاف مؤقت" : "تشغيل",
                          systemImage: bgPlayer.isPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Theme.accentGradient)
                        .foregroundStyle(.white).clipShape(Capsule())
                }
                .buttonStyle(.plain)
                Button(role: .destructive) {
                    bgPlayer.stop()
                } label: {
                    Label("إيقاف", systemImage: "stop.fill")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Color.white.opacity(0.12))
                        .foregroundStyle(.white).clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Text("اطفئ الشاشة أو اخرج من التطبيق — الصوت يكمل، والتحكم من شاشة القفل ومركز التحكم.")
                .font(.caption).foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .padding(18).cardStyle()
    }

    private var browserButton: some View {
        Button {
            showBrowser = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "safari.fill")
                    .font(.title2).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("تصفح يوتيوب داخل أزهلني")
                        .font(.headline).foregroundStyle(.white)
                    Text("تصفح رسمي — افتح أي فيديو واضغط «مشاهدة رسمية»")
                        .font(.caption).foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(.white.opacity(0.5))
            }
            .padding(16).cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var noteCard: some View {
        Text("ملاحظة صريحة: التشغيل من مصدر الفيديو مباشرة فلا إعلانات فيه أصلًا. التصفح المدمج يحجب إعلانات الصفحة بقواعد محدثة، ويوتيوب يغيّر طرقه أحيانًا فقد يحتاج الحجب تحديثًا. الفيديوهات الخاصة/المقيدة بالعمر لا تعمل.")
            .font(.caption).foregroundStyle(.white.opacity(0.6))
            .padding(14).cardStyle()
    }

    private func extract() async {
        let link = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            result = try await store.apiClient.extract(url: link)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func play(format: MediaFormat, result: ExtractResult) {
        let server = store.settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: server) else { return }
        components.path = "/stream"
        components.queryItems = [
            URLQueryItem(name: "url", value: urlText.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "format_id", value: format.id)
        ]
        guard let url = components.url else { return }
        bgPlayer.play(url: url, title: result.title,
                      apiKey: store.settings.apiKey,
                      artworkURL: result.thumbnail)
    }
}


/// مشغّل يوتيوب الرسمي المضمّن (IFrame) — مرئي دائمًا.
struct YouTubeEmbedView: UIViewRepresentable {
    let videoID: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        if let url = URL(string: "https://www.youtube.com/embed/\(videoID)?playsinline=1&rel=0") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - متصفح يوتيوب الرسمي

struct YouTubeBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    let onPlay: (String) -> Void
    @State private var currentURL: URL?
    @State private var pipRequested = 0

    var body: some View {
        NavigationStack {
            YouTubeWebView(currentURL: $currentURL, pipRequested: pipRequested)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("يوتيوب")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("إغلاق") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button {
                            pipRequested += 1
                        } label: {
                            Label("صورة داخل صورة", systemImage: "pip.enter")
                        }
                        Spacer()
                        Button {
                            if let url = currentURL?.absoluteString {
                                onPlay(url)
                            }
                        } label: {
                            Label("مشاهدة رسمية", systemImage: "play.fill")
                                .bold()
                        }
                        .disabled(!(currentURL?.absoluteString.contains("watch") ?? false)
                                  && !(currentURL?.absoluteString.contains("shorts") ?? false))
                    }
                }
        }
    }
}

struct YouTubeWebView: UIViewRepresentable {
    @Binding var currentURL: URL?
    var pipRequested: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        if let url = URL(string: "https://m.youtube.com") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if pipRequested > context.coordinator.lastPipRequest {
            context.coordinator.lastPipRequest = pipRequested
            // صورة داخل صورة من مشغّل الصفحة: تكمل عند الخروج من التطبيق
            uiView.evaluateJavaScript("""
            (function(){var v=document.querySelector('video');
            if(v&&v.webkitSetPresentationMode){
              v.webkitSetPresentationMode('picture-in-picture');}})();
            """)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastPipRequest = 0
        let parent: YouTubeWebView
        init(parent: YouTubeWebView) { self.parent = parent }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.currentURL = webView.url
        }
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url {
                parent.currentURL = url
            }
            decisionHandler(.allow)
        }
    }
}

/// قواعد حجب إعلانات يوتيوب (شبكة + إخفاء عناصر + تخطي تلقائي).
enum AdBlockRules {
    static func install(into controller: WKUserContentController) {
        let rules = """
        [
          {"trigger":{"url-filter":".*doubleclick\\\\.net.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":".*googlesyndication\\\\.com.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":".*googleadservices\\\\.com.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":".*youtube\\\\.com/api/stats/ads.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":".*youtube\\\\.com/pagead/.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":".*youtube\\\\.com/get_midroll_info.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":".*","if-domain":["*youtube.com"]},
           "action":{"type":"css-display-none","selector":".ytp-ad-module,.video-ads,ytm-promoted-video-renderer,ytm-companion-ad-renderer,.ad-container,ytm-ad-slot-renderer,ytd-ad-slot-renderer,#player-ads,.ytp-ad-overlay-container"}}
        ]
        """
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AzhalniYouTubeAdBlock", encodedContentRuleList: rules
        ) { list, _ in
            if let list { controller.add(list) }
        }
        let skipJS = """
        setInterval(function(){
          var skip=document.querySelector('.ytp-skip-ad-button,.ytp-ad-skip-button,.ytp-skip-ad-button-modern');
          if(skip){skip.click();}
          var ad=document.querySelector('.ad-showing video, .ytp-ad-player-overlay');
          var v=document.querySelector('video');
          if(ad&&v){v.muted=true; if(isFinite(v.duration)){v.currentTime=v.duration;}}
        },700);
        """
        controller.addUserScript(WKUserScript(
            source: skipJS, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
    }
}
