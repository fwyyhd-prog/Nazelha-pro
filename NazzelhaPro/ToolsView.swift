import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// صفحة الأدوات: يوتيوب — مشاهدة رسمية، تحويل الصيغ، ضغط الفيديو،
/// العودة للكونتينر — مرتبة بلاطات ملونة واضحة.
struct ToolsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showYouTube = false
    @State private var showConvert = false
    @State private var showCompress = false

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.auroraBackground
                ScrollView {
                    VStack(spacing: 20) {
                        header
                        LazyVGrid(columns: columns, spacing: 14) {
                            toolCard(title: "يوتيوب — مشاهدة رسمية",
                                     subtitle: "مشاهدة رسمية + فتح الرابط",
                                     symbol: "play.rectangle.fill",
                                     colors: [Color(red: 0.85, green: 0.05, blue: 0.10),
                                              Color(red: 0.55, green: 0.02, blue: 0.05)]) {
                                showYouTube = true
                            }
                            toolCard(title: "تحويل الصيغ",
                                     subtitle: "فيديو • صوت • صور • PDF",
                                     symbol: "arrow.triangle.2.circlepath",
                                     colors: [Theme.violet, Theme.magenta]) {
                                showConvert = true
                            }
                            toolCard(title: "ضغط الفيديو",
                                     subtitle: "تقليل الحجم والدقة",
                                     symbol: "arrow.down.right.and.arrow.up.left",
                                     colors: [Color(red: 0.10, green: 0.70, blue: 0.90),
                                              Color(red: 0.15, green: 0.40, blue: 0.95)]) {
                                showCompress = true
                            }
                            toolCard(title: "العودة للكونتينر",
                                     subtitle: "zKontainer / LiveContainer",
                                     symbol: "square.grid.2x2.fill",
                                     colors: [Color(red: 0.15, green: 0.80, blue: 0.55),
                                              Color(red: 0.05, green: 0.55, blue: 0.40)]) {
                                store.returnToContainer()
                            }
                        }
                        formatsCard
                    }
                    .padding(20)
                }
            }
            .navigationTitle("الأدوات")
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackToHomeButton() }
            }
            .sheet(isPresented: $showYouTube) {
                YouTubePlayView().environmentObject(store)
            }
            .sheet(isPresented: $showConvert) {
                ConvertView(mode: .convert).environmentObject(store)
            }
            .sheet(isPresented: $showCompress) {
                ConvertView(mode: .compress).environmentObject(store)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 54, height: 54)
                    .shadow(color: Theme.magenta.opacity(0.45), radius: 12, y: 6)
                Image(systemName: "wand.and.stars")
                    .font(.title2.bold()).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("أدوات أزهلني").font(.title2.bold()).foregroundStyle(.white)
                Text("كل أداة شغالة فعليًا — لا أزرار وهمية")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
        }
    }

    private func toolCard(title: String, subtitle: String, symbol: String,
                          colors: [Color], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: colors,
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                        .frame(width: 54, height: 54)
                        .shadow(color: (colors.last ?? .purple).opacity(0.45),
                                radius: 10, y: 5)
                    Image(systemName: symbol)
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                    Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var formatsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("الصيغ المدعومة للتحويل", systemImage: "list.bullet.rectangle.fill")
                .font(.headline).foregroundStyle(.white)
            Text("فيديو: MP4 • MOV • M4V • MKV • WebM • AVI • GIF • 3GP • TS\nصوت: M4A • MP3 • WAV • AAC • FLAC • OGG • Opus • WMA • AIFF\nصور: JPG • PNG • HEIC • WebP • BMP • TIFF • PDF\nالمحلي على الجهاز أولًا، والباقي عبر خادمك — وكل صيغة موسومة بمكان تنفيذها قبل التحويل.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                .lineSpacing(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18).cardStyle()
    }
}

// MARK: - شاشة التحويل / الضغط

struct ConvertView: View {
    enum Mode { case convert, compress }
    let mode: Mode
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var sourceURL: URL?
    @State private var sourceName = ""
    @State private var sourceKind: MediaKind = .video
    @State private var selectedTarget: ConvertEngine.Target?
    @State private var height = 0
    @State private var isWorking = false
    @State private var progress = 0.0
    @State private var statusMessage: String?
    @State private var showImporter = false
    @State private var showLibraryPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false

    private var targets: [ConvertEngine.Target] {
        if mode == .compress {
            return ConvertEngine.videoTargets.filter { $0.local }
        }
        return ConvertEngine.targets(for: sourceKind)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.auroraBackground
                ScrollView {
                    VStack(spacing: 18) {
                        sourceCard
                        if sourceURL != nil {
                            if mode == .compress || sourceKind == .video {
                                heightCard
                            }
                            targetCard
                            convertButton
                        }
                        if isWorking {
                            VStack(spacing: 8) {
                                ProgressView(value: progress).tint(Theme.magenta)
                                Text("جارٍ \(mode == .compress ? "الضغط" : "التحويل")… \(Int(progress * 100))٪")
                                    .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                            }
                            .padding(16).cardStyle()
                        }
                        if let statusMessage {
                            Text(statusMessage)
                                .font(.subheadline).foregroundStyle(.white.opacity(0.9))
                                .padding(14).cardStyle()
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(mode == .compress ? "ضغط الفيديو" : "تحويل الصيغ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("إغلاق") { dismiss() }
                }
            }
            // منتقي مستندات بنسخ فعلي يقبل أي ملف — fileImporter بأنواع
            // محدودة كان يظلّل أغلب الملفات فلا تُختار أصلًا
            .sheet(isPresented: $showImporter) {
                DocumentPickerView { url in
                    showImporter = false
                    if let url { pick(url) }
                }
            }
            .photosPicker(isPresented: $showPhotoPicker,
                          selection: $photoItem,
                          matching: .any(of: [.videos, .images]))
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await pickPhoto(item) }
            }
            .sheet(isPresented: $showLibraryPicker) {
                LibraryPickerView { item in
                    if let url = store.fileURL(for: item) {
                        sourceURL = url
                        sourceName = item.title
                        sourceKind = item.kind
                        selectedTarget = targets.first
                    }
                    showLibraryPicker = false
                }
                .environmentObject(store)
            }
        }
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("١ — اختر الملف").font(.headline).foregroundStyle(.white)
            if let sourceURL {
                HStack(spacing: 10) {
                    Image(systemName: sourceKind.systemImage)
                        .foregroundStyle(Theme.magenta)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sourceName).font(.subheadline.bold())
                            .foregroundStyle(.white).lineLimit(2)
                        Text(sourceURL.pathExtension.uppercased())
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                }
                .padding(12)
                .background(Color.black.opacity(0.25))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            HStack(spacing: 10) {
                Button {
                    showLibraryPicker = true
                } label: {
                    Label("من المكتبة", systemImage: "folder.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.violet.opacity(0.85))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                Button {
                    showImporter = true
                } label: {
                    Label("من الملفات", systemImage: "doc.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.pasteBlue.opacity(0.9))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                Button {
                    showPhotoPicker = true
                } label: {
                    Label("من الصور", systemImage: "photo.on.rectangle")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.magenta.opacity(0.9))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Text("يقبل أي ملف: فيديو، صوت، صورة، أو أي صيغة أخرى من الملفات.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(18).cardStyle()
    }

    private var heightCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(mode == .compress ? "٢ — الدقة بعد الضغط" : "الدقة (اختياري)")
                .font(.headline).foregroundStyle(.white)
            Picker("الدقة", selection: $height) {
                Text("الأصلية").tag(0)
                Text("1080p").tag(1080)
                Text("720p").tag(720)
                Text("540p").tag(540)
                Text("360p").tag(360)
            }
            .pickerStyle(.segmented)
            Text("كلما قلّت الدقة صغُر الحجم أكثر. الضغط المحلي يستخدم محرك الجهاز.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(18).cardStyle()
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode == .compress ? "٣ — صيغة الناتج" : "٢ — حوّل إلى")
                .font(.headline).foregroundStyle(.white)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                GridItem(.flexible())], spacing: 10) {
                ForEach(targets) { target in
                    Button {
                        selectedTarget = target
                    } label: {
                        VStack(spacing: 4) {
                            Text(target.label)
                                .font(.subheadline.bold()).foregroundStyle(.white)
                            Text(target.placeLabel)
                                .font(.caption2)
                                .foregroundStyle(target.local ? .green : .orange)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(selectedTarget == target
                                    ? Theme.magenta.opacity(0.30)
                                    : Color.black.opacity(0.25))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(selectedTarget == target
                                        ? Theme.magenta : Theme.cardStroke, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(18).cardStyle()
    }

    private var convertButton: some View {
        Button {
            Task { await runConvert() }
        } label: {
            Label(mode == .compress ? "اضغط الآن" : "حوّل الآن",
                  systemImage: "wand.and.stars")
        }
        .buttonStyle(PrimaryButtonStyle(enabled: selectedTarget != nil && !isWorking))
        .disabled(selectedTarget == nil || isWorking)
    }

    private func pick(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        // انسخ للمؤقت لأن صلاحية الوصول تنتهي
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("azhalni-convert-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(
                url.lastPathComponent.isEmpty ? "file" : url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: copy)
            adopt(copy, displayName: url.deletingPathExtension().lastPathComponent)
        } catch {
            statusMessage = "اخترت الملف لكن فشل نسخه إلى مساحة التطبيق: \(error.localizedDescription)"
        }
    }

    private func pickPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self)
            else {
                statusMessage = "تعذر قراءة العنصر من الصور."
                return
            }
            let type = item.supportedContentTypes.first
            let ext = type?.preferredFilenameExtension ?? "mov"
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("azhalni-convert-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent("photo.\(ext)")
            try data.write(to: copy)
            adopt(copy, displayName: "من الصور")
        } catch {
            statusMessage = "اخترت العنصر لكن فشل نسخه من الصور: \(error.localizedDescription)"
        }
        photoItem = nil
    }

    private func adopt(_ copy: URL, displayName: String) {
        sourceURL = copy
        sourceName = displayName.isEmpty ? copy.lastPathComponent : displayName
        sourceKind = Self.kind(for: copy)
        selectedTarget = ConvertEngine.targets(for: sourceKind)
            .first { $0.ext != copy.pathExtension.lowercased() }
        statusMessage = nil
    }

    static func kind(for url: URL) -> MediaKind {
        let ext = url.pathExtension.lowercased()
        if let known = PlatformDetector.directExtensions[ext] { return known }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .image) { return .image }
        }
        return .file
    }

    private func runConvert() async {
        guard let sourceURL, let target = selectedTarget else { return }
        isWorking = true
        progress = 0
        statusMessage = nil
        defer { isWorking = false }
        do {
            let output: URL
            if target.local {
                do {
                    output = try await ConvertEngine.convertLocal(
                        source: sourceURL, target: target, height: height
                    ) { value in
                        DispatchQueue.main.async { progress = value }
                    }
                } catch {
                    // بديل تلقائي: ما لا يحوّله الجهاز يحوّله الخادم
                    statusMessage = "التحويل المحلي تعذر، أجرّب عبر الخادم…"
                    progress = 0.4
                    output = try await ConvertEngine.convertViaServer(
                        source: sourceURL, target: target, height: height,
                        serverURL: store.settings.serverURL,
                        apiKey: store.settings.apiKey)
                    progress = 1
                }
            } else {
                progress = 0.4
                output = try await ConvertEngine.convertViaServer(
                    source: sourceURL, target: target, height: height,
                    serverURL: store.settings.serverURL, apiKey: store.settings.apiKey)
                progress = 1
            }
            let item = store.addLocalFile(
                at: output,
                title: "\(sourceName) (\(target.label))",
                kind: target.kind, ext: target.ext)
            let size = FormatHelper.bytes(item.totalBytes)
            statusMessage = "تم ✓ حُفظ في المكتبة بصيغة \(target.label) — الحجم \(size). افتح المكتبة للتشغيل أو المشاركة."
            store.toastMessage = "اكتمل التحويل ✓"
        } catch {
            statusMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

/// اختيار عنصر مكتمل من المكتبة للتحويل/الضغط.
struct LibraryPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let onPick: (DownloadItem) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.auroraBackground
                List(store.items.filter { $0.status == .completed }) { item in
                    Button {
                        onPick(item)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.kind.systemImage)
                                .foregroundStyle(Theme.magenta)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(.white).lineLimit(2)
                                Text("\(item.ext.uppercased()) • \(FormatHelper.bytes(item.totalBytes))")
                                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("اختر من المكتبة")
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("إغلاق") { dismiss() }
                }
            }
        }
    }
}

/// منتقي مستندات يقبل أي ملف وينسخه فعليًا داخل التطبيق (asCopy)،
/// فلا صلاحيات أمنية منتهية ولا ملفات مظللة.
struct DocumentPickerView: UIViewControllerRepresentable {
    let onPick: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item],
            asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController,
                                context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL?) -> Void
        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            onPick(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick(nil)
        }
    }
}
