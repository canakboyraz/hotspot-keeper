import Charts
import SwiftUI

/// One interruption, kept on the phone for 60 days.
struct DropRecord: Codable, Identifiable {
    enum Cause: String, Codable, CaseIterable {
        case wifi, internet, appStopped

        var title: String {
            switch self {
            case .wifi: return "Wi-Fi koptu"
            case .internet: return "İnternet gelmedi"
            case .appStopped: return "Uygulama durdu"
            }
        }

        var hint: String {
            switch self {
            case .wifi: return "Erişim noktası kapanmış veya telefonlar uzaklaşmış olabilir."
            case .internet: return "Wi-Fi bağlıydı. Diğer telefonun çekimi veya aramalar neden olmuş olabilir."
            case .appStopped: return "iOS bu telefonda uygulamayı durdurmuş."
            }
        }

        var color: Color {
            switch self {
            case .wifi: return .red
            case .internet: return .orange
            case .appStopped: return .purple
            }
        }
    }

    var id = UUID()
    let start: Date
    let end: Date
    let cause: Cause

    var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

enum DropHistory {
    private static let key = "dropHistory"

    static func load() -> [DropRecord] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([DropRecord].self, from: data)) ?? []
    }

    static func save(_ records: [DropRecord]) {
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct SummaryCard: View {
    @EnvironmentObject private var keeper: KeeperEngine

    private var week: [DropRecord] {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        return keeper.drops.filter { $0.start >= start }
    }

    var body: some View {
        let week = week
        VStack(alignment: .leading, spacing: 14) {
            Text("Son 7 günün özeti").font(.headline)
            if week.isEmpty {
                Text("Kayıtlı kopma yok.").font(.footnote).foregroundStyle(.secondary)
            } else {
                HStack {
                    figure("\(week.count)", "kopma")
                    figure(KeeperEngine.duration(week.reduce(0) { $0 + $1.seconds }), "toplam")
                    figure(KeeperEngine.duration(week.map(\.seconds).max() ?? 0), "en uzun")
                }
                Text("Günün saatine göre").font(.footnote).foregroundStyle(.secondary)
                Chart(week) { drop in
                    BarMark(x: .value("Saat", Calendar.current.component(.hour, from: drop.start)),
                            y: .value("Kopma", 1), width: 8)
                        .foregroundStyle(drop.cause.color)
                }
                .chartXScale(domain: -0.5...23.5)
                .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 23]) }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                .frame(height: 110)
                ForEach(DropRecord.Cause.allCases, id: \.self) { cause in
                    let count = week.filter { $0.cause == cause }.count
                    if count > 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(cause.color).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(cause.title): \(count) kez").font(.subheadline)
                                Text(cause.hint).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.bold()).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
