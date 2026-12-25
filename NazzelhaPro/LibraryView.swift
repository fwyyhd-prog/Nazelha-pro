import AVKit
import QuickLook
import SwiftUI
import UIKit

struct LibraryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var searchText = ""
    @State private var favoritesOnly = false
    @State private var selectedItem: DownloadItem?
    @State private var showDeleteAllConfirm = false

    private var completedItems: [DownloadItem] {
        store.items.filter { item in
            guard item.status == .completed else { return false }
            if favoritesOnly && !item.isFavorite { return false }
            if !searchText.isEmpty
                && !item.title.localizedCaseInsensitiveContains(searchText) { return false }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 14) {
                    storageHeader
                    if completedItems.isEmpty {
                        emptyState
                    } else {
                        ScrollView {
                            VStack(spacing: 12) {
                                ForEach(completedItems) { item in
                                    libraryRow(item)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 20)
                        }
                    }
                }
            }
            .navigationTitle(store.tr("المكتبة", "Library"))
            .toolbarColorScheme(.dark, for: .navigationBar)
            .searchable(text: $searchText,
                        prompt: Text(store.tr("ابحث في مكتبتك…", "Search your library…")))
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackToHomeButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        favoritesOnly.toggle()
                    } label: {
                        Image(systemName: favoritesOnly ? "star.fill" : "star")
                            .foregroundStyle(favoritesOnly ? .yellow : .white)
                    }
                }
            }
            .sheet(item: $selectedItem) { item in
                MediaPlayerView(item: item)
                    .environmentObject(store)
            }
            .confirmationDialog(
                store.tr("حذف كل ملفات المكتبة؟", "Delete all library files?"),
                isPresented: $showDeleteAllConfirm,
                titleVisibility: .visible
            ) {
                Button(store.tr("حذف الكل", "Delete all"), role: .destructive) {
                    store.deleteAllCompleted()
                }
                Button(store.tr("إلغاء", "Cancel"), role: .cancel) { }
            }
        }
    }

    private var storageHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "internaldrive.fill")
                .foregroundStyle(Theme.accentEnd)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.tr("إجمالي حجم المكتبة", "Total library size"))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                Text(FormatHelper.bytes(store.totalStorageBytes))
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            Spacer()
            if !store.items.filter({ $0.status == .completed }).isEmpty {
                Button(role: .destructive) {
                    showDeleteAllConfirm = true
                } label: {
                    Text(store.tr("حذف الكل", "Delete all"))
                        .font(.caption.bold())
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(16)
        .cardStyle()
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder")
                .font(.system(size: 52))
                .foregroundStyle(.white.opacity(0.35))
            Text(favoritesOnly
                 ? store.tr("لا توجد عناصر مفضلة بعد", "No favorites yet")
                 : store.tr("مكتبتك فارغة", "Your library is empty"))
                .font(.headline)
                .foregroundStyle(.white)
            Text(store.tr("الملفات المكتملة التنزيل ستظهر هنا للتشغيل والمشاركة.",
                          "Completed downloads will appear here for playback and sharing."))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(24)
    }

    private func libraryRow(_ item: DownloadItem) -> some View {
        HStack(spacing: 12) {
            Button {
                selectedItem = item
            } label: {
                HStack(spacing: 12) {
                    thumbnail(item)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("\(item.kind.arabicName) • \(item.formatLabel) • \(FormatHelper.bytes(item.totalBytes))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Image(systemName: item.kind == .image ? "eye.fill" : "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.accentEnd)
                }
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    store.toggleFavorite(item)
                } label: {
                    Label(item.isFavorite
                          ? store.tr("إزالة من المفضلة", "Remove from favorites")
                          : store.tr("إضافة للمفضلة", "Add to favorites"),
                          systemImage: item.isFavorite ? "star.slash" : "star")
                }
                if item.kind == .video || item.kind == .image {
                    Button {
                        store.saveToPhotos(item)
                    } label: {
                        Label(store.tr("حفظ في الصور", "Save to Photos"),
                              systemImage: "photo.badge.plus")
                    }
                }
                if let url = store.fileURL(for: item) {
                    ShareLink(item: url) {
                        Label(store.tr("مشاركة", "Share"), systemImage: "square.and.arrow.up")
                    }
                }
                Button(role: .destructive) {
                    store.delete(item)
                } label: {
                    Label(store.tr("حذف", "Delete"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.7))
            }

            if item.isFavorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                    .font(.caption)
            }
        }
        .padding(14)
        .cardStyle()
    }

    @ViewBuilder
    private func thumbnail(_ item: DownloadItem) -> some View {
        if item.kind == .image, let url = store.fileURL(for: item),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 64, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if let thumb = item.thumbnailURL, let url = URL(string: thumb) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Theme.card
            }
            .frame(width: 64, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            ZStack {
                Theme.card
                Image(systemName: item.kind.systemImage)
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(width: 64, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

// MARK: - مشغّل / عارض الوسائط داخل التطبيق

struct MediaPlayerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let item: DownloadItem
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                content
            }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(store.tr("إغلاق", "Close")) { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if let url = store.fileURL(for: item) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
            .onAppear {
                if (item.kind == .video || item.kind == .audio),
                   let url = store.fileURL(for: item) {
                    player = AVPlayer(url: url)
                    player?.play()
                }
            }
            .onDisappear {
                player?.pause()
                player = nil
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let url = store.fileURL(for: item) {
            switch item.kind {
            case .video, .audio:
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    ProgressView().tint(.white)
                }
            case .image:
                if let image = UIImage(contentsOfFile: url.path) {
                    ScrollView([.vertical, .horizontal]) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    }
                } else {
                    Text(store.tr("تعذر عرض الصورة", "Could not display image"))
                        .foregroundStyle(.white)
                }
            case .file:
                QuickLookPreview(url: url)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text(store.tr("الملف غير موجود على الجهاز", "File not found on device"))
                    .foregroundStyle(.white)
            }
        }
    }
}

/// معاينة ملفات عامة (PDF/ZIP/مستندات…) عبر QuickLook.
struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController,
                               previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
