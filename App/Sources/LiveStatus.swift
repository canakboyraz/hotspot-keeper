import ActivityKit
import Foundation

/// Starts, refreshes and ends the lock screen / Dynamic Island status.
@MainActor
final class LiveStatus {
    private typealias KeeperActivity = Activity<KeeperActivityAttributes>
    private var last: KeeperActivityAttributes.ContentState?
    private var lastUpdate = Date.distantPast

    /// iOS lets an app start one only while it is on screen, and ends it after about 8 hours.
    func update(_ state: KeeperActivityAttributes.ContentState, onScreen: Bool) {
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(5 * 60))
        var current = KeeperActivity.activities.first { $0.activityState == .active || $0.activityState == .stale }
        if onScreen, let old = current, Date().timeIntervalSince(old.attributes.startedAt) > 4 * 3600 {
            end()
            current = nil
        }
        guard let current else {
            guard onScreen, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            _ = try? KeeperActivity.request(attributes: KeeperActivityAttributes(startedAt: Date()), content: content)
            last = state
            lastUpdate = Date()
            return
        }
        // A changed status shows at once; the data counter once a minute.
        guard state.status != last?.status || Date().timeIntervalSince(lastUpdate) >= 60 else { return }
        last = state
        lastUpdate = Date()
        Task { await current.update(content) }
    }

    func end() {
        last = nil
        for activity in KeeperActivity.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
