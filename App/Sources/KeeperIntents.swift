import AppIntents

/// Lets the Shortcuts app start the keeper, for example when the phone joins the hotspot.
/// `AudioPlaybackIntent` is what allows the silent audio to start while the app is in the background.
struct StartKeeperIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Bağlantı Tutucu'yu Başlat"
    static let description = IntentDescription("Erişim noktası bağlantısını canlı tutmaya başlar.")

    @MainActor
    func perform() async throws -> some IntentResult {
        KeeperEngine.shared.start()
        return .result()
    }
}

struct StopKeeperIntent: AppIntent {
    static let title: LocalizedStringResource = "Bağlantı Tutucu'yu Durdur"
    static let description = IntentDescription("Bağlantıyı canlı tutmayı bırakır.")

    @MainActor
    func perform() async throws -> some IntentResult {
        KeeperEngine.shared.stop()
        return .result()
    }
}

struct KeeperShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartKeeperIntent(), phrases: ["\(.applicationName) başlat"],
                    shortTitle: "Başlat", systemImageName: "wifi")
        AppShortcut(intent: StopKeeperIntent(), phrases: ["\(.applicationName) durdur"],
                    shortTitle: "Durdur", systemImageName: "stop.fill")
    }
}
