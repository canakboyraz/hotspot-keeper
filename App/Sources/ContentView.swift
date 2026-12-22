import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    StatusCard()
                    startButton
                    HotspotCard()
                    UsageCard()
                    StatsCard()
                    SettingsCard()
                    LogCard()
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
            Label("Arka planda birkaç saniyede bir çok küçük bir istek gönderir. Harcadığı veriyi yukarıda görebilirsin.",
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

// MARK: - Hotspot to rejoin

private struct HotspotCard: View {
    @EnvironmentObject private var keeper: KeeperEngine
    @StateObject private var reader = CurrentNetworkReader()
    @State private var name = ""
    @State private var password = ""

    private var canSave: Bool {
        !name.isEmpty && name.utf8.count <= 32 && (8...63).contains(password.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Otomatik yeniden bağlanma").font(.headline)
            if keeper.hotspotName.isEmpty { form } else { saved }
            if let message = keeper.joinMessage ?? reader.message {
                Text(message).font(.footnote).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var saved: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(keeper.hotspotName, systemImage: "personalhotspot")
                Spacer()
                Button("Değiştir") {
                    name = keeper.hotspotName
                    password = ""
                    keeper.forgetHotspot()
                }
                .font(.footnote)
            }
            Button {
                keeper.joinNow()
            } label: {
                Text(keeper.joining ? "Bağlanıyor…" : "Şimdi bağlan").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(keeper.joining)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Kopunca bağlanılacak erişim noktasını bir kez kaydet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField("Ağ adı, örneğin iPhone 12", text: $name)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            Button("Şu an bağlı olduğum ağı kullan") { reader.read { name = $0 } }
                .font(.footnote)
            SecureField("Erişim noktası şifresi", text: $password)
                .textFieldStyle(.roundedBorder)
            Button {
                keeper.saveHotspot(name: name, password: password)
                password = ""
            } label: {
                Text("Kaydet ve bağlan").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSave)
        }
    }
}

// MARK: - Data usage

private struct UsageCard: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Veri kullanımı").font(.headline)
                Spacer()
                Button("Sıfırla") { keeper.resetUsage() }
                    .font(.footnote)
            }
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("Bugün")
                    Text("Bu ay")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                GridRow {
                    Text("Erişim noktası (tüm telefon)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(size(keeper.usage.hotspotToday)).bold()
                    Text(size(keeper.usage.hotspotMonth)).bold()
                }
                GridRow {
                    Text("Sadece bu uygulama")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(size(keeper.usage.appToday))
                    Text(size(keeper.usage.appMonth))
                }
                .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .monospacedDigit()
            Text("Uygulama çalışırken ölçülür, yaklaşık değerdir.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func size(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        let tr = Locale(identifier: "tr_TR")
        if mb >= 1000 { return String(format: "%.2f GB", locale: tr, mb / 1000) }
        return String(format: mb >= 100 ? "%.0f MB" : "%.1f MB", locale: tr, mb)
    }
}

// MARK: - History

private struct LogCard: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Geçmiş").font(.headline)
                Spacer()
                if !keeper.log.isEmpty {
                    Button("Temizle") { keeper.clearLog() }
                        .font(.footnote)
                }
            }
            if keeper.log.isEmpty {
                Text("Kopma olursa saati ve nedeni burada görünür.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(keeper.log.prefix(30)) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(color(entry.kind)).frame(width: 8, height: 8)
                    Text(entry.text)
                    Spacer()
                    Text(entry.date, format: .dateTime.day().month(.twoDigits).hour().minute())
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func color(_ kind: LogEntry.Kind) -> Color {
        switch kind {
        case .good: return .green
        case .bad: return .red
        case .info: return .gray
        }
    }
}

// MARK: - Stats

private struct StatsCard: View {
    @EnvironmentObject private var keeper: KeeperEngine

    var body: some View {
        VStack(spacing: 0) {
            row("Ağ", keeper.onHotspot ? "Kişisel Erişim Noktası" : keeper.onWiFi ? "Wi-Fi" : "Wi-Fi yok")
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
                Text("5 sn").tag(5)
                Text("10 sn").tag(10)
                Text("20 sn").tag(20)
                Text("30 sn").tag(30)
            }
            .pickerStyle(.segmented)

            Toggle("Koparsa bildirim gönder", isOn: $keeper.notifyOnDrop)
        }
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
