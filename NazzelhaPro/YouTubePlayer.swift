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

    func play(url: URL, title: String, apiKey: String) {
        stop()
        self.title = title
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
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
        player = newPlayer
        newPlayer.play()
        isPlaying = true
        setupRemoteCommands()
        updateNowPlaying()
        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main
        ) { [weak self] _ in self?.updateNowPlaying() }
    }

    func toggle() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause(); isPlaying = false
        } else {
            player.play(); isPlaying = true
        }
        updateNowPlaying()
    }

    func stop() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.playCommand.addTarget { [weak self] _ in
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
    }

    private func updateNowPlaying() {
        guard let player, let item = player.currentItem else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title.isEmpty ? "أزهلني" : title,
            MPMediaItemPropertyArtist: "أزهلني — يوتيوب بدون إعلانات",
            MPNowPlayingInfoPropertyPlaybackRate: player.rate,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: item.currentTime().seconds,
        ]
        let duration = item.duration.seconds
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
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
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.auroraBackground
                ScrollView {
                    VStack(spacing: 18) {
                        header
                        linkCard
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
            .navigationTitle("يوتيوب بدون إعلانات")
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
                    Task { await extract() }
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
                Text("بدون إعلانات • يشتغل في الخلفية • تحكم من شاشة القفل")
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
                Task { await extract() }
            } label: {
                Label("استخراج وتشغيل", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle(enabled: !urlText.isEmpty && !isLoading))
            .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isLoading)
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
                VideoPlayer(player: player)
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
                    Text("حجب إعلانات مدمج — افتح أي فيديو واضغط «تشغيل بدون إعلانات»")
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
            URLQueryItem(name: "format_id", value: format.id),
        ]
        guard let url = components.url else { return }
        bgPlayer.play(url: url, title: result.title, apiKey: store.settings.apiKey)
    }
}

// MARK: - متصفح يوتيوب المدمج مع حجب الإعلانات

struct YouTubeBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    let onPlay: (String) -> Void
    @State private var currentURL: URL?

    var body: some View {
        NavigationStack {
            YouTubeWebView(currentURL: $currentURL)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("يوتيوب")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("إغلاق") { dismiss() }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            if let url = currentURL?.absoluteString {
                                onPlay(url)
                            }
                        } label: {
                            Label("تشغيل بدون إعلانات + خلفية", systemImage: "play.fill")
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

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        AdBlockRules.install(into: webView.configuration.userContentController)
        if let url = URL(string: "https://m.youtube.com") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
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
