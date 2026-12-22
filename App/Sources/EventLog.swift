import Foundation

/// One line in the on-screen history. Kept on the phone only.
struct LogEntry: Codable, Identifiable {
    enum Kind: String, Codable { case info, good, bad }
    var id = UUID()
    var date = Date()
    let kind: Kind
    let text: String
}

enum EventLog {
    private static let key = "eventLog"
    static let limit = 100

    static func load() -> [LogEntry] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([LogEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [LogEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
