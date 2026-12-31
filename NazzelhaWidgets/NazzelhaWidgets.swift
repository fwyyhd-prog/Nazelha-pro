import ActivityKit
import SwiftUI
import WidgetKit

@main
struct AzhalniWidgets: WidgetBundle {
    var body: some Widget {
        DownloadLiveActivity()
    }
}

struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            // شاشة القفل
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.pink)
                    Text(context.attributes.title)
                        .font(.headline).lineLimit(1)
                    Spacer()
                    Text("\(Int(context.state.progress * 100))٪")
                        .font(.headline.bold())
                }
                ProgressView(value: context.state.progress)
                    .tint(.pink)
                HStack(spacing: 10) {
                    Text(context.state.statusText)
                    Text(context.state.downloadedText)
                    if !context.state.speedText.isEmpty {
                        Text(context.state.speedText).foregroundStyle(.green)
                    }
                    if !context.state.etaText.isEmpty {
                        Text(context.state.etaText)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding()
            .activityBackgroundTint(Color(red: 0.08, green: 0.05, blue: 0.18))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.pink)
                        .font(.title3)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.progress * 100))٪")
                        .font(.headline.bold())
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title)
                        .font(.subheadline.bold()).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: context.state.progress).tint(.pink)
                        HStack(spacing: 10) {
                            Text(context.state.downloadedText)
                            if !context.state.speedText.isEmpty {
                                Text(context.state.speedText).foregroundStyle(.green)
                            }
                            if !context.state.etaText.isEmpty {
                                Text(context.state.etaText)
                            }
                        }
                        .font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.pink)
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))٪")
                    .font(.caption.bold())
            } minimal: {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.pink)
            }
        }
    }
}
