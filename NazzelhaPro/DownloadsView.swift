import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var store: AppStore

    private var activeItems: [DownloadItem] {
        store.items.filter { $0.status != .completed }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                if activeItems.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(activeItems) { item in
                                downloadRow(item)
                            }
                        }
                        .padding(20)
                    }
                }
            }
            .navigationTitle(store.tr("التحميلات", "Downloads"))
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackToHomeButton() }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 56))
                .foregroundStyle(.white.opacity(0.35))
            Text(store.tr("لا توجد تحميلات جارية", "No active downloads"))
                .font(.headline)
                .foregroundStyle(.white)
            Text(store.tr("الصق رابطًا في الرئيسية وابدأ أول تنزيل.",
                          "Paste a link on Home to start your first download."))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
            Button(store.tr("الذهاب إلى الرئيسية", "Go to Home")) {
                store.selectedTab = 0
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, 40)
        }
        .padding(24)
    }

    private func downloadRow(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                thumbnail(item)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text("\(item.formatLabel) • \(item.status.arabicName)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    if let error = item.errorMessage, item.status == .failed || item.status == .paused {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
                Spacer()
            }

            if item.status == .downloading || item.status == .paused || item.status == .queued {
                ProgressView(value: item.progress)
                    .tint(Theme.accentEnd)
                HStack(spacing: 10) {
                    Text("\(Int(item.progress * 100))٪")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                    Text("\(FormatHelper.bytes(item.downloadedBytes)) / \(FormatHelper.bytes(item.totalBytes))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    if item.status == .downloading, let speed = store.speeds[item.id], speed > 0 {
                        Text(FormatHelper.speed(speed))
                            .font(.caption)
                            .foregroundStyle(.green)
                        let remaining = max(0, item.totalBytes - item.downloadedBytes)
                        Text(FormatHelper.eta(remainingBytes: remaining, bytesPerSecond: speed))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                }
            }

            HStack(spacing: 10) {
                switch item.status {
                case .downloading:
                    actionButton(title: store.tr("إيقاف مؤقت", "Pause"), icon: "pause.fill") {
                        store.pause(item)
                    }
                    actionButton(title: store.tr("إلغاء", "Cancel"), icon: "xmark", destructive: true) {
                        store.cancel(item)
                    }
                case .paused, .queued:
                    actionButton(title: store.tr("استئناف", "Resume"), icon: "play.fill") {
                        store.resume(item)
                    }
                    actionButton(title: store.tr("إلغاء", "Cancel"), icon: "xmark", destructive: true) {
                        store.cancel(item)
                    }
                case .failed, .cancelled:
                    actionButton(title: store.tr("إعادة المحاولة", "Retry"), icon: "arrow.clockwise") {
                        store.retry(item)
                    }
                case .completed:
                    EmptyView()
                }
                Spacer()
                Button(role: .destructive) {
                    store.delete(item)
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red.opacity(0.9))
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func actionButton(title: String, icon: String, destructive: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.bold())
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(destructive ? Color.red.opacity(0.18) : Theme.accentEnd.opacity(0.18))
                .foregroundStyle(destructive ? .red : Theme.accentEnd)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func thumbnail(_ item: DownloadItem) -> some View {
        if let thumb = item.thumbnailURL, let url = URL(string: thumb) {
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
