import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    StatusCard()
                    startButton
                    StatsCard()
                    SettingsCard()
                    infoText
                }
                .padding(20)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Bağlantı Tutucu")
        }
    }

    private var startButton: some View {
        Button {
            keeper.toggle()
        } label: {
            Text(keeper.isRunning ? "Durdur" : "Başlat")
                .font(.title3.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(keeper.isRunning ? Color.red.opacity(0.85) : Color.green.opacity(0.85))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var infoText: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Ses çıkarmaz, hoparlörü kullanmaz. YouTube, Spotify gibi uygulamaların sesini kesmez.",
                  systemImage: "speaker.slash")
            Label("Arka planda birkaç saniyede bir çok küçük bir istek gönderir. 20 sn aralıkla günde yaklaşık 2–3 MB veri harcar.",
                  systemImage: "antenna.radiowaves.left.and.right")
            Label("Uygulamayı uygulama değiştiriciden yukarı kaydırıp kapatırsan çalışmayı bırakır.",
                  systemImage: "exclamationmark.triangle")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Status

private struct StatusCard: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.18))
                    .frame(width: 140, height: 140)
                Circle()
                    .stroke(color, lineWidth: 4)
                    .frame(width: 140, height: 140)
                Image(systemName: icon)
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(title)
                .font(.title2.bold())
            if let problem = keeper.audioProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private var color: Color {
        guard keeper.isRunning else { return .gray }
        switch keeper.linkState {
        case .online: return .green
        case .offline: return .red
        case .unknown: return .yellow
        }
    }

    private var icon: String {
        guard keeper.isRunning else { return "pause.fill" }
        switch keeper.linkState {
        case .online: return "wifi"
        case .offline: return "wifi.slash"
        case .unknown: return "wifi.exclamationmark"
        }
    }

    private var title: String {
        guard keeper.isRunning else { return "Kapalı" }
        switch keeper.linkState {
        case .online: return "Bağlantı canlı"
        case .offline: return "Bağlantı yok"
        case .unknown: return "Kontrol ediliyor…"
        }
    }
}

// MARK: - Stats

private struct StatsCard: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        VStack(spacing: 0) {
            row("Ağ", keeper.onWiFi ? "Wi-Fi" : "Wi-Fi değil")
            Divider()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                row("Son başarılı kontrol", lastSuccessText(now: context.date))
            }
            Divider()
            row("Gecikme", keeper.lastLatencyMs.map { "\($0) ms" } ?? "—")
            Divider()
            row("Başarılı / başarısız", "\(keeper.okCount) / \(keeper.failCount)")
        }
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            Button("Sayaçları sıfırla") { keeper.resetCounters() }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func lastSuccessText(now: Date) -> String {
        guard let last = keeper.lastSuccess else { return "—" }
        let seconds = max(0, Int(now.timeIntervalSince(last)))
        if seconds < 60 { return "\(seconds) sn önce" }
        return "\(seconds / 60) dk önce"
    }
}

// MARK: - Settings

private struct SettingsCard: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Kontrol sıklığı")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Picker("Kontrol sıklığı", selection: $keeper.interval) {
                Text("10 sn").tag(10)
                Text("20 sn").tag(20)
                Text("30 sn").tag(30)
                Text("60 sn").tag(60)
            }
            .pickerStyle(.segmented)

            Toggle("Koparsa bildirim gönder", isOn: $keeper.notifyOnDrop)
        }
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
