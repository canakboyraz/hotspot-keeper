import ActivityKit
import SwiftUI
import WidgetKit

@main
struct KeeperWidgets: WidgetBundle {
    var body: some Widget { KeeperLiveActivity() }
}

struct KeeperLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KeeperActivityAttributes.self) { context in
            let look = Look(context.state.status, stale: context.isStale)
            HStack(spacing: 14) {
                Image(systemName: look.icon).font(.title2.bold()).foregroundStyle(look.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(look.title).font(.headline)
                    Text("Bağlantı Tutucu").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Bugün \(ByteText.format(context.state.todayBytes))").font(.subheadline.bold())
                    if let percent = context.state.quotaPercent {
                        Text("Paketin %\(percent)'i").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
            }
            .padding(16)
            .activityBackgroundTint(.black.opacity(0.6))
            .activitySystemActionForegroundColor(.white)
            .environment(\.colorScheme, .dark)
        } dynamicIsland: { context in
            let look = Look(context.state.status, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: look.icon).font(.title2.bold()).foregroundStyle(look.color)
                }
                DynamicIslandExpandedRegion(.center) { Text(look.title).font(.headline) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text("Bugün \(ByteText.format(context.state.todayBytes))")
                        Spacer()
                        Text("Dönem \(ByteText.format(context.state.periodBytes))")
                    }
                    .font(.subheadline)
                    .monospacedDigit()
                }
            } compactLeading: {
                Image(systemName: look.icon).foregroundStyle(look.color)
            } compactTrailing: {
                Text(ByteText.format(context.state.todayBytes)).font(.caption2).monospacedDigit()
            } minimal: {
                Image(systemName: look.icon).foregroundStyle(look.color)
            }
        }
    }
}

private struct Look {
    let title: String
    let icon: String
    let color: Color

    init(_ status: KeeperActivityAttributes.Status, stale: Bool) {
        if stale {
            (title, icon, color) = ("Uygulama durmuş olabilir", "exclamationmark.triangle.fill", .orange)
            return
        }
        switch status {
        case .online: (title, icon, color) = ("Bağlantı canlı", "wifi", .green)
        case .offline: (title, icon, color) = ("Bağlantı yok", "wifi.slash", .red)
        case .checking: (title, icon, color) = ("Kontrol ediliyor", "wifi.exclamationmark", .yellow)
        }
    }
}
