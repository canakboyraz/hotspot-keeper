import Foundation
import AVFoundation
import Network
import UserNotifications

/// Keeps the hotspot link busy so the other iPhone never turns its Personal Hotspot off.
///
/// How it works:
/// 1. Plays silent audio with `.mixWithOthers`. This keeps the app running in the
///    background, never uses the speaker and never stops other apps' sound.
/// 2. Every few seconds it sends a tiny HEAD request (a few hundred bytes), so the link is never idle.
/// 3. If several requests fail in a row it sends a notification, and another when the link is back.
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
    @Published private(set) var audioProblem: String?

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

    // Plain HTTP on purpose: no TLS handshake, so each check costs only a few hundred bytes.
    // Allowed for this one host in Info.plist (NSAppTransportSecurity).
    private let pingURL = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 10
        c.waitsForConnectivity = false
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.integer(forKey: Keys.interval)
        interval = saved > 0 ? saved : 20
        notifyOnDrop = defaults.object(forKey: Keys.notify) as? Bool ?? true

        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.status == .satisfied && path.usesInterfaceType(.wifi)
            Task { @MainActor in
                guard let self else { return }
                let changed = self.onWiFi != wifi
                self.onWiFi = wifi
                // Check straight away when the network comes back.
                if changed && wifi && self.isRunning { self.ping() }
            }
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
        startAudio()
        startTimer()
        ping()
        if notifyOnDrop { requestNotificationPermission() }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        UserDefaults.standard.set(false, forKey: Keys.wasRunning)
        timer?.invalidate()
        timer = nil
        stopAudio()
        linkState = .unknown
    }

    /// Called when the app comes back to the screen: makes sure the audio is still going.
    func refreshIfNeeded() {
        guard isRunning else { return }
        if !engine.isRunning || !player.isPlaying { startAudio() }
        ping()
    }

    func resetCounters() {
        okCount = 0
        failCount = 0
    }

    // MARK: Silent audio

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
            let ended = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            guard ended else { return }
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                try? await Task.sleep(nanoseconds: 500_000_000)
                self.startAudio()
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
            Task { @MainActor in self?.ping() }
        }
        t.tolerance = 1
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
                let (_, response) = try await session.data(for: request)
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
            if dropNotified {
                dropNotified = false
                notify(title: "Bağlantı geri geldi", body: "Erişim noktası bağlantısı yeniden çalışıyor.")
            }
        } else {
            failCount += 1
            consecutiveFails += 1
            if consecutiveFails >= 2 {
                linkState = .offline
                if !dropNotified {
                    dropNotified = true
                    notify(title: "Bağlantı koptu",
                           body: "Erişim noktasına yeniden bağlanmak için Wi-Fi ayarlarını aç.")
                }
            }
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
}
