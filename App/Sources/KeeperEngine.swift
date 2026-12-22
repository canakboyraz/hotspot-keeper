import Foundation
import AVFoundation
import Network
import UserNotifications
import UIKit

/// Keeps the hotspot link busy so the other iPhone never turns its Personal Hotspot off.
///
/// How it works:
/// 1. Plays silent audio with `.mixWithOthers`. This keeps the app running in the
///    background, never uses the speaker and never stops other apps' sound.
/// 2. Every few seconds it sends a tiny HEAD request (a few hundred bytes), so the link is never idle.
/// 3. Every check also restarts the silent audio if something stopped it.
/// 4. If the link drops it checks every 3 seconds, logs the reason and sends a notification.
/// 5. A "watchdog" notification is always scheduled a few minutes ahead and pushed back while the
///    app runs. If iOS ever stops the app, that notification fires and tells the user.
@MainActor
final class KeeperEngine: ObservableObject {

    enum LinkState { case unknown, online, offline }

    private enum Keys {
        static let interval = "interval"
        static let notify = "notifyOnDrop"
        static let wasRunning = "wasRunning"
    }

    // MARK: Published state

    @Published private(set) var isRunning = false
    @Published private(set) var linkState: LinkState = .unknown
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var lastLatencyMs: Int?
    @Published private(set) var okCount = 0
    @Published private(set) var failCount = 0
    @Published private(set) var onWiFi = false
    /// True when the Wi-Fi network is a Personal Hotspot (iOS calls these "expensive").
    @Published private(set) var onHotspot = false
    @Published private(set) var audioProblem: String?
    @Published private(set) var usage = UsageMeter.load()
    @Published private(set) var log = EventLog.load()
    /// Name of the hotspot to rejoin by itself; empty when none is saved.
    @Published private(set) var hotspotName = SavedHotspot.name
    @Published private(set) var joining = false
    @Published private(set) var joinMessage: String?

    /// Seconds between pings.
    @Published var interval: Int {
        didSet {
            UserDefaults.standard.set(interval, forKey: Keys.interval)
            if isRunning { startTimer() }
        }
    }

    @Published var notifyOnDrop: Bool {
        didSet { UserDefaults.standard.set(notifyOnDrop, forKey: Keys.notify) }
    }

    // MARK: Private

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var silentBuffer: AVAudioPCMBuffer?
    private var engineReady = false

    private var timer: Timer?
    private let monitor = NWPathMonitor()
    private var consecutiveFails = 0
    private var dropNotified = false
    private var pingInFlight = false
    private var observers: [NSObjectProtocol] = []
    private var retryTask: Task<Void, Never>?
    private var lastTick: Date?
    private var dropStarted: Date?
    private var lastCounters: WiFiCounters?
    private var lastWatchdog: Date?
    private var lastJoin: Date?
    private var triedInBackground = false
    private var joinDeclined = false
    private var pathKnown = false
    private var audioInterrupted = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private static let watchdogID = "watchdog"
    private static let watchdogDelay: TimeInterval = 5 * 60

    // Plain HTTP on purpose: no TLS handshake, so each check costs only a few hundred bytes.
    // Allowed for this one host in Info.plist (NSAppTransportSecurity).
    private let pingURL = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 10
        c.waitsForConnectivity = false
        // Only Wi-Fi counts: on a phone with its own SIM, mobile data must not hide a dropped hotspot.
        c.allowsCellularAccess = false
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.integer(forKey: Keys.interval)
        interval = saved > 0 ? min(saved, 30) : 10
        notifyOnDrop = defaults.object(forKey: Keys.notify) as? Bool ?? true

        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.status == .satisfied && path.usesInterfaceType(.wifi)
            let hotspot = wifi && path.isExpensive
            Task { @MainActor in self?.pathChanged(wifi: wifi, hotspot: hotspot) }
        }
        monitor.start(queue: DispatchQueue(label: "path-monitor"))

        observeAudioSession()

        if defaults.bool(forKey: Keys.wasRunning) {
            start()
        }
    }

    // MARK: Start / stop

    func toggle() {
        isRunning ? stop() : start()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        UserDefaults.standard.set(true, forKey: Keys.wasRunning)
        consecutiveFails = 0
        dropNotified = false
        dropStarted = nil
        lastTick = nil
        lastCounters = WiFiCounters.read()
        addLog(.info, "Başlatıldı")
        startAudio()
        startTimer()
        ping()
        if notifyOnDrop { requestNotificationPermission() }
        pushBackWatchdog(force: true)
    }

    func stop() {
        guard isRunning else { return }
        measureUsage()
        addLog(.info, "Durduruldu")
        isRunning = false
        retryTask?.cancel()
        retryTask = nil
        cancelWatchdog()
        endBackgroundTime()
        UserDefaults.standard.set(false, forKey: Keys.wasRunning)
        timer?.invalidate()
        timer = nil
        stopAudio()
        linkState = .unknown
    }

    /// Called when the app comes back to the screen: makes sure the audio is still going.
    func refreshIfNeeded() {
        guard isRunning else { return }
        tick()
        if pathKnown && !onWiFi { rejoinIfPossible() }
    }

    // MARK: Rejoining the hotspot

    func saveHotspot(name: String, password: String) {
        guard SavedHotspot.save(name: name, password: password) else {
            joinMessage = "Şifre kaydedilemedi."
            return
        }
        if !hotspotName.isEmpty && hotspotName != name { WiFiJoiner.forget(name: hotspotName) }
        hotspotName = name
        joinNow()
    }

    func forgetHotspot() {
        WiFiJoiner.forget(name: hotspotName)
        SavedHotspot.clear()
        hotspotName = ""
        joinMessage = nil
    }

    /// The user asked for it, so earlier refusals no longer count.
    func joinNow() {
        joinDeclined = false
        lastJoin = nil
        join(inBackground: false)
    }

    /// Called while the Wi-Fi link is down. iOS joins networks for an app only when it is on screen,
    /// so in the background this is tried once per drop; on screen, every 10 seconds.
    private func rejoinIfPossible() {
        guard !hotspotName.isEmpty, !joinDeclined else { return }
        let background = UIApplication.shared.applicationState == .background
        if background {
            guard !triedInBackground else { return }
            triedInBackground = true
        } else if let last = lastJoin, Date().timeIntervalSince(last) < 10 {
            return
        }
        join(inBackground: background)
    }

    private func join(inBackground: Bool) {
        // iOS sometimes never answers when Wi-Fi is off, so a pending try expires after 30 seconds.
        if joining, let last = lastJoin, Date().timeIntervalSince(last) < 30 { return }
        guard let password = SavedHotspot.password else {
            joinMessage = "Şifre okunamadı, ağı yeniden kaydet."
            return
        }
        let name = hotspotName
        let started = Date()
        lastJoin = started
        joining = true
        joinMessage = nil
        Task { @MainActor in
            let outcome = await WiFiJoiner.join(name: name, password: password)
            guard lastJoin == started else { return }
            joining = false
            switch outcome {
            case .accepted:
                addLog(.info, "Yeniden bağlanma istendi: \(name)")
                ping()
            case .declined where !inBackground:
                joinDeclined = true
                joinMessage = "Bağlanma izni verilmedi."
            case .declined:
                addLog(.info, "iOS arka planda bağlanmaya izin vermedi")
            case .failed(let reason):
                if !inBackground { joinMessage = "Bağlanılamadı: \(reason)" }
                addLog(.info, "Yeniden bağlanma denemesi başarısız")
            }
        }
    }

    /// Runs on every timer beat.
    private func tick() {
        guard isRunning else { return }
        let now = Date()
        if let last = lastTick {
            let gap = now.timeIntervalSince(last)
            if gap > Double(interval) * 2 + 30 {
                addLog(.bad, "iOS uygulamayı \(Self.duration(gap)) durdurmuş")
            }
        }
        lastTick = now
        ensureAudio()
        measureUsage()
        pushBackWatchdog()
        ping()
    }

    private func pathChanged(wifi: Bool, hotspot: Bool) {
        // Bytes so far belong to the network we were on until now.
        measureUsage()
        let changed = pathKnown && onWiFi != wifi
        pathKnown = true
        onWiFi = wifi
        onHotspot = hotspot
        guard isRunning, changed else { return }
        if wifi {
            addLog(.info, hotspot ? "Erişim noktasına bağlandı" : "Wi-Fi ağına bağlandı")
        } else {
            addLog(.bad, "Wi-Fi bağlantısı koptu")
        }
        ping()
    }

    // MARK: Usage and history

    private func measureUsage() {
        guard isRunning, let now = WiFiCounters.read() else { return }
        let used = lastCounters.map { now.bytes(since: $0) } ?? 0
        lastCounters = now
        usage.add(hotspot: onHotspot ? used : 0)
        usage.save()
    }

    func resetUsage() {
        usage.reset()
        usage.rollOver()
        usage.save()
    }

    private func addLog(_ kind: LogEntry.Kind, _ text: String) {
        log.insert(LogEntry(kind: kind, text: text), at: 0)
        if log.count > EventLog.limit { log.removeLast(log.count - EventLog.limit) }
        EventLog.save(log)
    }

    func clearLog() {
        log = []
        EventLog.save(log)
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        if s < 60 { return "\(s) sn" }
        if s < 3600 { return "\(s / 60) dk" }
        return "\(s / 3600) sa \(s % 3600 / 60) dk"
    }

    func resetCounters() {
        okCount = 0
        failCount = 0
    }

    // MARK: Silent audio

    /// Restarts the silent audio if anything stopped it. Without it iOS suspends the app.
    private func ensureAudio() {
        guard isRunning, audioInterrupted || !engine.isRunning || !player.isPlaying else { return }
        startAudio()
        if audioProblem == nil {
            audioInterrupted = false
            endBackgroundTime()
        }
    }

    /// Asks iOS for a little extra time while a call or another app holds the audio.
    private func beginBackgroundTime() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func startAudio() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try audioSession.setActive(true)

            if !engineReady {
                guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else {
                    audioProblem = "Ses biçimi oluşturulamadı."
                    return
                }
                buffer.frameLength = buffer.frameCapacity
                if let channel = buffer.floatChannelData?[0] {
                    channel.update(repeating: 0, count: Int(buffer.frameLength))
                }
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                silentBuffer = buffer
                engineReady = true
            }

            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            if let buffer = silentBuffer {
                player.stop()
                player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
                player.play()
            }
            audioProblem = nil
        } catch {
            audioProblem = "Arka plan sesi başlatılamadı: \(error.localizedDescription)"
        }
    }

    private func stopAudio() {
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Rebuilds the audio engine from scratch (after the system resets its media services).
    private func rebuildAudio() {
        engine.stop()
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        engineReady = false
        if isRunning { startAudio() }
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default

        // A phone call or another app took over the audio: restart once it ends.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                if began {
                    self.audioInterrupted = true
                    self.addLog(.info, "Arama veya başka bir uygulama sesi devraldı")
                    self.beginBackgroundTime()
                }
                // Do not rely on the "ended" message alone, iOS does not always send it.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self.ensureAudio()
            }
        })

        // Headphones / Bluetooth changed: the engine stops itself, so start it again.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.startAudio()
            }
        })

        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rebuildAudio() }
        })
    }

    // MARK: Ping

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func ping() {
        guard isRunning, !pingInFlight else { return }
        pingInFlight = true
        var request = URLRequest(url: pingURL)
        request.httpMethod = "HEAD"
        let started = Date()

        Task { @MainActor in
            defer { self.pingInFlight = false }
            do {
                let (_, response) = try await session.data(for: request, delegate: ByteCounter { [weak self] bytes in
                    Task { @MainActor in self?.usage.add(app: bytes) }
                })
                let ok = (response as? HTTPURLResponse)?.statusCode == 200
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                handle(success: ok, latencyMs: ok ? ms : nil)
            } catch {
                handle(success: false, latencyMs: nil)
            }
        }
    }

    private func handle(success: Bool, latencyMs: Int?) {
        guard isRunning else { return }
        if success {
            okCount += 1
            lastSuccess = Date()
            lastLatencyMs = latencyMs
            consecutiveFails = 0
            linkState = .online
            triedInBackground = false
            retryTask?.cancel()
            retryTask = nil
            if let since = dropStarted {
                addLog(.good, "Bağlantı geri geldi (\(Self.duration(Date().timeIntervalSince(since))) sürdü)")
                dropStarted = nil
            }
            if dropNotified {
                dropNotified = false
                notify(title: "Bağlantı geri geldi", body: "Erişim noktası bağlantısı yeniden çalışıyor.")
            }
        } else {
            failCount += 1
            consecutiveFails += 1
            if consecutiveFails >= 2 {
                linkState = .offline
                if dropStarted == nil {
                    dropStarted = Date()
                    if onWiFi { addLog(.bad, "Wi-Fi bağlı ama internet yok") }
                }
                if pathKnown && !onWiFi { rejoinIfPossible() }
                if !dropNotified {
                    dropNotified = true
                    notify(title: "Bağlantı koptu",
                           body: onWiFi
                               ? "Wi-Fi bağlı ama internet gelmiyor. Diğer telefonun çekim gücüne bak."
                               : hotspotName.isEmpty
                                   ? "Yeniden bağlanmak için Wi-Fi ayarlarından erişim noktasını seç."
                                   : "Buna dokun, uygulama \(hotspotName) ağına yeniden bağlansın.")
                }
            }
            retrySoon()
        }
    }

    /// While the link is down, check every 3 seconds instead of waiting for the next beat.
    private func retrySoon() {
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.ping()
        }
    }

    // MARK: Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(title: String, body: String) {
        guard notifyOnDrop else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Keeps moving the "app stopped" notification ahead. It only fires if the app stops running.
    private func pushBackWatchdog(force: Bool = false) {
        guard notifyOnDrop else { cancelWatchdog(); return }
        if !force, let last = lastWatchdog, Date().timeIntervalSince(last) < 60 { return }
        lastWatchdog = Date()
        let content = UNMutableNotificationContent()
        content.title = "Bağlantı Tutucu durdu"
        content.body = "Bağlantıyı korumaya devam etmesi için dokunup aç."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Self.watchdogDelay, repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: Self.watchdogID, content: content, trigger: trigger))
    }

    private func cancelWatchdog() {
        lastWatchdog = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.watchdogID])
    }
}

/// Reports roughly how many bytes one check used, including TCP/IP overhead.
private final class ByteCounter: NSObject, URLSessionTaskDelegate {
    private let report: @Sendable (Int64) -> Void

    init(report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didFinishCollecting metrics: URLSessionTaskMetrics) {
        let total = metrics.transactionMetrics.reduce(Int64(0)) { sum, m in
            sum + m.countOfRequestHeaderBytesSent + m.countOfRequestBodyBytesSent
                + m.countOfResponseHeaderBytesReceived + m.countOfResponseBodyBytesReceived
                + (m.isReusedConnection ? 160 : 450)   // estimated packet headers and handshake
        }
        report(total)
    }
}
