import Foundation

/// Counts Wi-Fi data used today and this month, from the system's own counters for the Wi-Fi interface.
///
/// Covers the whole phone, not only this app. Traffic is counted while the keeper is running
/// and the network is a Personal Hotspot (iOS marks those as "expensive").
struct UsageMeter: Codable {
    private(set) var dayKey = ""
    private(set) var monthKey = ""
    private(set) var hotspotToday: Int64 = 0
    private(set) var hotspotMonth: Int64 = 0
    private(set) var appToday: Int64 = 0
    private(set) var appMonth: Int64 = 0

    /// Day of the month the data plan renews. Optional so that counters saved by older versions still load.
    private var renewalDay: Int?
    var renewsOn: Int { renewalDay ?? 1 }

    private static let storeKey = "usageMeter"

    static func load() -> UsageMeter {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let meter = try? JSONDecoder().decode(UsageMeter.self, from: data) else { return UsageMeter() }
        return meter
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }

    mutating func add(hotspot: Int64 = 0, app: Int64 = 0) {
        rollOver()
        hotspotToday += hotspot
        hotspotMonth += hotspot
        appToday += app
        appMonth += app
    }

    mutating func reset() {
        let day = renewalDay
        self = UsageMeter()
        renewalDay = day
    }

    /// Moves the renewal day without losing what was counted so far.
    mutating func setRenewalDay(_ day: Int) {
        rollOver()
        renewalDay = day
        monthKey = periodKey(Date())
    }

    /// The month in which the current plan period began.
    private func periodKey(_ now: Date) -> String {
        let shifted = Calendar.current.date(byAdding: .day, value: 1 - renewsOn, to: now) ?? now
        let c = Calendar.current.dateComponents([.year, .month], from: shifted)
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }

    /// Starts from zero on a new day or month.
    mutating func rollOver(now: Date = Date()) {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let month = periodKey(now)
        let day = "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
        if day != dayKey { dayKey = day; hotspotToday = 0; appToday = 0 }
        if month != monthKey { monthKey = month; hotspotMonth = 0; appMonth = 0 }
    }
}

/// Raw byte counters of the Wi-Fi interface (en0). They are 32-bit and wrap around at 4 GB.
struct WiFiCounters {
    let received: UInt32
    let sent: UInt32

    static func read() -> WiFiCounters? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var item = list
        while let current = item {
            let entry = current.pointee
            if let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
               String(cString: entry.ifa_name) == "en0", let raw = entry.ifa_data {
                let data = raw.assumingMemoryBound(to: if_data.self).pointee
                return WiFiCounters(received: data.ifi_ibytes, sent: data.ifi_obytes)
            }
            item = entry.ifa_next
        }
        return nil
    }

    func bytes(since old: WiFiCounters) -> Int64 {
        Self.delta(received, old.received) + Self.delta(sent, old.sent)
    }

    private static func delta(_ new: UInt32, _ old: UInt32) -> Int64 {
        if new >= old { return Int64(new - old) }
        // Smaller than before: either it wrapped at 4 GB, or the system reset it to zero.
        let wrapped = new &- old
        return wrapped < 1_000_000_000 ? Int64(wrapped) : Int64(new)
    }
}
