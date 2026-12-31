import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var urlText: String = ""
    @State private var isExtracting = false
    @State private var result: ExtractResult?
    @State private var selectedFormatID: String?
    @State private var errorMessage: String?
    @State private var clipboardHasURL = false
    @State private var showDuplicateAlert = false
    @State private var confirmedDuplicateURL: String?
    @State private var showBatch = false
    @State private var showYouTube = false
    @State private var showConvert = false
    @State private var showHistory = false
    @State private var batchText: String = ""
    @State private var isBatchRunning = false
    @State private var batchStatus: String?
    @State private var pendingAction: PendingAction?
    @State private var showWiFiAlert = false
    @FocusState private var focusedField: Field?

    private enum Field { case url, batch }

    private enum PendingAction {
        case extract
        case startSelected
        case batch
    }

    private var selectedFormat: MediaFormat? {
        guard let result, let selectedFormatID else { return nil }
        return result.formats.first { $0.id == selectedFormatID }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.auroraBackground
                ScrollView {
                    VStack(spacing: 20) {
                        header
                        // خانة التحميل أول شيء بعد العنوان (طلب فهد)،
                        // وأيقونات المنصات آخر شيء تحت
                        if clipboardHasURL && urlText.isEmpty {
                            clipboardBanner
                        }
                        linkCard
                        if result != nil || errorMessage != nil {
                            HStack {
                                Button {
                                    focusedField = nil
                                    result = nil
                                    errorMessage = nil
                                    selectedFormatID = nil
                                    urlText = ""
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "chevron.backward")
                                        Text(store.tr("رجوع", "Back"))
                                    }
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Color.white.opacity(0.12))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                Spacer()
                            }
                        }
                        if let errorMessage {
                            errorCard(errorMessage)
                        }
                        if isExtracting {
                            ProgressView { Text(store.tr("جارٍ استخراج الصيغ…", "Extracting formats…")) }
                                .padding(.vertical, 8)
                        }
                        if let result {
                            resultCard(result)
                        }
                        batchCard
                        featureDock
                        howItWorksCard
                        platformGrid
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationBarHidden(true)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(store.tr("تم", "Done")) { focusedField = nil }
                        .bold()
                }
            }
        }
        .onAppear { checkClipboard() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { checkClipboard() }
        }
        .onChange(of: store.pendingURL) { _, newValue in
            guard let newValue, !newValue.isEmpty else { return }
            urlText = newValue
            store.pendingURL = nil
            confirmedDuplicateURL = newValue
            Task { await performExtract() }
        }
        .sheet(isPresented: $showYouTube) {
            YouTubePlayView().environmentObject(store)
        }
        .sheet(isPresented: $showConvert) {
            ConvertView(mode: .convert).environmentObject(store)
        }
        .sheet(isPresented: $showHistory) {
            HistoryView().environmentObject(store)
        }
        .alert(store.tr("رابط مكرر", "Duplicate link"), isPresented: $showDuplicateAlert) {
            Button(store.tr("تنزيل مجددًا", "Download again")) {
                confirmedDuplicateURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await performExtract() }
            }
            Button(store.tr("إلغاء", "Cancel"), role: .cancel) { }
        } message: {
            Text(store.tr("سبق أن نزّلت هذا الرابط. هل تريد تنزيله مجددًا؟",
                          "You already downloaded this link. Download it again?"))
        }
        .alert(store.tr("تحذير بيانات الجوال", "Cellular data warning"), isPresented: $showWiFiAlert) {
            Button(store.tr("متابعة رغم ذلك", "Continue anyway")) {
                runPendingAction()
            }
            Button(store.tr("إلغاء", "Cancel"), role: .cancel) { pendingAction = nil }
        } message: {
            Text(store.wifiWarning ?? "")
        }
    }

    // MARK: - أقسام الواجهة

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.accentGradient)
                        .frame(width: 56, height: 56)
                    Image(systemName: "arrow.down.to.line")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.tr("أزهلني", "Azhalni"))
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                    Text(store.tr("حمّل وشغّل وحوّل من أي رابط — بدون علامة مائية وبدون إعلانات",
                                  "Download, play and convert from any link"))
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
            }
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text(store.tr("نفضّل دائمًا المصدر الأصلي بدون علامة مائية متى توفر من المنصة",
                              "We always prefer the original source without a watermark when available"))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
            }
        }
    }

    /// رصيف المميزات الكبرى — أول ما يراه المستخدم بعد العنوان.
    private var featureDock: some View {
        HStack(spacing: 6) {
            Button { showYouTube = true } label: {
                IconTile(title: "يوتيوب", symbol: "play.rectangle.fill",
                         colors: [Color(red: 0.85, green: 0.05, blue: 0.10),
                                  Color(red: 0.55, green: 0.02, blue: 0.05)],
                         subtitle: "بدون إعلانات")
            }
            .buttonStyle(.plain)
            Button { showConvert = true } label: {
                IconTile(title: "تحويل الصيغ", symbol: "arrow.triangle.2.circlepath",
                         colors: [Theme.violet, Theme.magenta],
                         subtitle: "أكبر عدد صيغ")
            }
            .buttonStyle(.plain)
            Button { store.selectedTab = 2 } label: {
                IconTile(title: "المكتبة", symbol: "folder.fill",
                         colors: [Color(red: 0.98, green: 0.65, blue: 0.10),
                                  Color(red: 0.90, green: 0.40, blue: 0.05)],
                         subtitle: "مجلدات وقوائم")
            }
            .buttonStyle(.plain)
            Button { showHistory = true } label: {
                IconTile(title: "السجل", symbol: "clock.arrow.circlepath",
                         colors: [Color(red: 0.25, green: 0.60, blue: 1.0),
                                  Color(red: 0.10, green: 0.35, blue: 0.85)],
                         subtitle: "روابطك السابقة")
            }
            .buttonStyle(.plain)
            Button { store.returnToContainer() } label: {
                IconTile(title: "الكونتينر", symbol: "square.grid.2x2.fill",
                         colors: [Color(red: 0.15, green: 0.80, blue: 0.55),
                                  Color(red: 0.05, green: 0.55, blue: 0.40)],
                         subtitle: "عودة سريعة")
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .cardStyle()
    }

    /// شبكة المنصات مرتبة بالأكثر استخدامًا، كل بلاطة بلون هويتها.
    private var platformGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Theme.amber)
                Text(store.tr("المنصات المدعومة", "Supported platforms"))
                    .font(.headline).foregroundStyle(.white)
                Spacer()
                Text(store.tr("الصق الرابط وسنتعرف عليها", "Paste a link, we detect it"))
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4),
                      spacing: 6) {
                ForEach(PlatformDetector.tiles) { tile in
                    IconTile(title: tile.name, symbol: tile.symbol, colors: tile.colors)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var clipboardBanner: some View {
        Button {
            pasteFromClipboard()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.clipboard.fill")
                    .foregroundStyle(Theme.pasteBlue)
                Text(store.tr("وجدنا رابطًا في الحافظة — اضغط للصقه",
                              "Found a link in your clipboard — tap to paste"))
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.forward")
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(14)
            .background(Theme.pasteBlue.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(store.tr("تحميل", "Download"))
                .font(.title2.bold())
                .foregroundStyle(.white)

            HStack(spacing: 10) {
                TextField(store.tr("الصق رابط الفيديو أو الصوت أو الصور هنا…",
                                   "Paste a video, audio or photo link here…"),
                          text: $urlText)
                    .focused($focusedField, equals: .url)
                    .submitLabel(.go)
                    .onSubmit { requestAction(.extract) }
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                    .background(Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.cardStroke, lineWidth: 1)
                    )

                Button {
                    pasteFromClipboard()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.clipboard")
                        Text(store.tr("لصق", "Paste")).bold()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Theme.pasteBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }

            if let platform = PlatformDetector.platformName(for: urlText),
               !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(store.tr("المنصة المكتشفة: \(platform)", "Detected platform: \(platform)"))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            Button {
                requestAction(.extract)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(store.tr("استخراج وتحميل", "Extract & Download"))
                }
            }
            .buttonStyle(PrimaryButtonStyle(enabled: !urlText.isEmpty && !isExtracting))
            .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isExtracting)
        }
        .padding(18)
        .cardStyle()
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
            }
            // بديل أخير دائمًا: تنزيل الرابط نفسه كملف بدل طريق مسدود
            if URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)) != nil {
                Button {
                    downloadLinkAsFile()
                } label: {
                    Label(store.tr("تنزيل الرابط كملف كما هو", "Download the link itself as a file"),
                          systemImage: "doc.arrow.down")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func downloadLinkAsFile() {
        let link = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: link) else { return }
        let ext = url.pathExtension.isEmpty ? "bin" : url.pathExtension.lowercased()
        let title = url.lastPathComponent.isEmpty ? (url.host ?? "ملف") : url.lastPathComponent
        let format = MediaFormat(id: "as-file",
                                 label: store.tr("تنزيل الرابط كملف", "Download link as file"),
                                 kind: .file, url: link, ext: ext,
                                 watermark: .unknown)
        let fallback = ExtractResult(title: title, platform: "رابط ويب عام",
                                     webpageURL: link, formats: [format])
        store.enqueue(result: fallback, format: format, sourceURL: link)
        errorMessage = nil
        store.selectedTab = 1
    }

    private func resultCard(_ result: ExtractResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                if let thumbnail = result.thumbnail, let url = URL(string: thumbnail) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        ZStack {
                            Theme.card
                            Image(systemName: "photo").foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .frame(width: 104, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(result.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(3)
                    HStack(spacing: 8) {
                        Text(result.platform)
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Theme.accentEnd.opacity(0.2))
                            .foregroundStyle(Theme.accentEnd)
                            .clipShape(Capsule())
                        if let duration = FormatHelper.duration(result.duration) {
                            Label(duration, systemImage: "clock")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                }
                Spacer()
            }

            if let note = result.note, !note.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Theme.pasteBlue)
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(12)
                .background(Theme.pasteBlue.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if !result.hasCleanFormat {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(store.tr("تنبيه: لم يتوفر مصدر نظيف مؤكد لهذا الرابط من المنصة. الخيارات أدناه موضّحة حالتها بصراحة قبل التنزيل.",
                                  "Note: no confirmed clean source is available for this link. Each option below states its watermark status honestly."))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(12)
                .background(Color.orange.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Text(store.tr("اختر الجودة (الأعلى النظيفة مختارة افتراضيًا)",
                          "Choose quality (best clean source preselected)"))
                .font(.subheadline.bold())
                .foregroundStyle(.white.opacity(0.85))

            VStack(spacing: 8) {
                ForEach(result.formats) { format in
                    formatRow(format)
                }
            }

            if let selected = selectedFormat, selected.watermark == .watermarked {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(store.tr("الخيار المحدد يحتوي علامة مائية مطبوعة من المنصة نفسها، ولا نستخدم قصًّا أو معالجة لإخفائها. اختر خيارًا نظيفًا إن توفر.",
                                  "The selected option contains a watermark printed by the platform itself. We do not crop or process video to hide it."))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(12)
                .background(Color.orange.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Button {
                requestAction(.startSelected)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.to.line")
                    Text(store.tr("بدء التحميل", "Start Download"))
                }
            }
            .buttonStyle(PrimaryButtonStyle(enabled: selectedFormat != nil))
            .disabled(selectedFormat == nil)
        }
        .padding(18)
        .cardStyle()
    }

    private func formatRow(_ format: MediaFormat) -> some View {
        let isSelected = selectedFormatID == format.id
        return Button {
            selectedFormatID = format.id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Theme.accentEnd : .white.opacity(0.4))
                    .font(.title3)
                Image(systemName: format.kind.systemImage)
                    .foregroundStyle(.white.opacity(0.8))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(format.label)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                        WatermarkBadge(state: format.watermark)
                    }
                    HStack(spacing: 8) {
                        Text(format.kind.arabicName)
                        if let size = format.filesize, size > 0 {
                            Text("≈ \(FormatHelper.bytes(size))")
                        }
                        if format.kind == .video && !format.hasAudio {
                            Text(store.tr("بدون صوت", "No audio"))
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
            }
            .padding(12)
            .background(isSelected ? Theme.accentEnd.opacity(0.12) : Color.black.opacity(0.25))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.accentEnd.opacity(0.6) : Theme.cardStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var batchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation { showBatch.toggle() }
            } label: {
                HStack {
                    Label(store.tr("تحميل جماعي (عدة روابط)", "Batch download (multiple links)"),
                          systemImage: "list.bullet.rectangle")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: showBatch ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .buttonStyle(.plain)

            if showBatch {
                Text(store.tr("الصق رابطًا في كل سطر، وسيُختار لكل رابط أعلى جودة نظيفة بدون علامة مائية متى توفرت.",
                              "Paste one link per line. The best clean quality will be chosen for each."))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.65))
                TextEditor(text: $batchText)
                    .focused($focusedField, equals: .batch)
                    .frame(height: 120)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.white)
                Button {
                    requestAction(.batch)
                } label: {
                    if isBatchRunning {
                        ProgressView().tint(.white)
                    } else {
                        Text(store.tr("إضافة الكل إلى قائمة الانتظار", "Add all to queue"))
                    }
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !batchText.isEmpty && !isBatchRunning))
                .disabled(batchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBatchRunning)
                if let batchStatus {
                    Text(batchStatus)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .padding(18)
        .cardStyle()
    }

    private var howItWorksCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.tr("كيف يعمل؟", "How it works"))
                .font(.headline)
                .foregroundStyle(.white)
            Text(store.tr("يقبل أي رابط، مو شرط سوشل ميديا: ملف مباشر بأي نوع (فيديو/صوت/صورة/PDF/ZIP…) يُنزَّل فورًا بدون خادم، ورابط بث HLS/DASH أو منصة أو أي صفحة ويب يستخرجه خادمك الخاص بأعلى جودة نظيفة بدون علامة مائية متى توفرت، وإن لم يوجد وسيط يعرض تنزيل الرابط كملف. المحتوى المحمي بـ DRM أو خلف تسجيل دخول/دفع لا يمكن استخراجه. نزّل فقط المحتوى الذي تملك حق تنزيله.",
                          "Accepts any link, not just social media: direct files of any type download instantly without a server; HLS/DASH streams, platforms and any web page are extracted by your own server in the best clean quality without a watermark when available; if no media is found you can download the link itself as a file. DRM-protected or login/paywalled content cannot be extracted. Only download content you have the right to download."))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .lineSpacing(4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - المنطق

    private func checkClipboard() {
        clipboardHasURL = UIPasteboard.general.hasURLs
    }

    private func pasteFromClipboard() {
        if let text = UIPasteboard.general.string {
            urlText = Self.firstURL(in: text) ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
            clipboardHasURL = false
            errorMessage = nil
        }
    }

    static func firstURL(in text: String) -> String? {
        let parts = text.components(separatedBy: .whitespacesAndNewlines)
        return parts.first { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
    }

    private func requestAction(_ action: PendingAction) {
        focusedField = nil
        if store.wifiWarning != nil && action != .extract {
            pendingAction = action
            showWiFiAlert = true
            return
        }
        pendingAction = action
        runPendingAction()
    }

    private func runPendingAction() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        switch action {
        case .extract:
            let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            if store.isDuplicate(url: trimmed) && confirmedDuplicateURL != trimmed {
                showDuplicateAlert = true
                return
            }
            Task { await performExtract() }
        case .startSelected:
            startSelectedDownload()
        case .batch:
            Task { await performBatch() }
        }
    }

    private func performExtract() async {
        let link = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        isExtracting = true
        errorMessage = nil
        result = nil
        selectedFormatID = nil
        defer { isExtracting = false }
        do {
            let extracted = try await resolve(link: link)
            result = extracted
            selectedFormatID = extracted.defaultFormat(preference: store.settings.defaultQuality)?.id
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// محرك الروابط العام — سلسلة بدائل مرتبة:
    /// 1) ملف مباشر معروف الامتداد، 2) فحص HEAD لملف مباشر بأي نوع،
    /// 3) الخادم: بث HLS/DASH، منصات، أي صفحة ويب (yt-dlp ثم مسح HTML ثم كملف).
    private func resolve(link: String) async throws -> ExtractResult {
        if let direct = PlatformDetector.directResult(for: link) {
            return direct
        }
        if !PlatformDetector.isStreamLink(link),
           let probed = await APIClient.probeDirectFile(url: link) {
            return probed
        }
        return try await store.apiClient.extract(url: link)
    }

    private func startSelectedDownload() {
        guard let result, let format = selectedFormat else { return }
        store.enqueue(result: result, format: format, sourceURL: urlText)
        store.toastMessage = store.tr("أُضيف إلى قائمة التحميلات ✓", "Added to downloads ✓")
        store.selectedTab = 1
    }

    private func performBatch() async {
        let links = batchText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !links.isEmpty else { return }
        isBatchRunning = true
        defer { isBatchRunning = false }
        var added = 0
        var failed = 0
        for (index, link) in links.enumerated() {
            batchStatus = store.tr("جارٍ معالجة \(index + 1) من \(links.count)…",
                                   "Processing \(index + 1) of \(links.count)…")
            do {
                let extracted = try await resolve(link: link)
                guard let format = extracted.defaultFormat(preference: store.settings.defaultQuality) else {
                    failed += 1
                    continue
                }
                store.enqueue(result: extracted, format: format, sourceURL: link)
                added += 1
            } catch {
                failed += 1
            }
        }
        batchStatus = store.tr("أُضيف \(added) تنزيلًا إلى القائمة، وفشل \(failed).",
                               "Added \(added) downloads, \(failed) failed.")
        if added > 0 {
            batchText = ""
            store.selectedTab = 1
        }
    }
}
