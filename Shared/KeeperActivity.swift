import ActivityKit
import Foundation

/// Data shown on the lock screen and in the Dynamic Island. Used by the app and the widget extension.
struct KeeperActivityAttributes: ActivityAttributes {
    enum Status: String, Codable, Hashable { case checking, online, offline }

    struct ContentState: Codable, Hashable {
        var status: Status
        var todayBytes: Int64
        var periodBytes: Int64
        /// Share of the data plan used, or nil when no plan is set.
        var quotaPercent: Int?
    }

    let startedAt: Date
}

enum ByteText {
    static func format(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        let tr = Locale(identifier: "tr_TR")
        if mb >= 1000 { return String(format: "%.2f GB", locale: tr, mb / 1000) }
        return String(format: mb >= 100 ? "%.0f MB" : "%.1f MB", locale: tr, mb)
    }
}
