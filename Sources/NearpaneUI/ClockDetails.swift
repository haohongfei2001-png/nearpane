import NearpaneCore
import SwiftUI

struct ClockDetails: View {
    let host: HostSession
    private static let regions = Dictionary(grouping: TimeZone.knownTimeZoneIdentifiers) {
        String($0.split(separator: "/").first ?? "")
    }

    static func location(_ zone: TimeZone, at date: Date) -> String {
        let format = Date.FormatStyle(timeZone: zone).timeZone(.exemplarLocation)
        let name = date.formatted(format)
        // Fixed offsets don't have a representative city.
        if name.isEmpty || name == date.formatted(Date.FormatStyle(timeZone: .gmt).timeZone(.exemplarLocation)) {
            return zone.localizedName(for: .shortGeneric, locale: .autoupdatingCurrent) ?? zone.identifier
        }
        return name
    }

    var body: some View {
        Group {
            TimelineView(.everyMinute) { tick in
                VStack(alignment: .leading, spacing: 12) {
                    LabeledContent("本地时间") {
                        Text(LocalClock.time(tick.date)).monospacedDigit().accessibilityIdentifier("clock-local-time")
                    }
                    LabeledContent("额外时区") { timeZoneMenu(at: tick.date) }
                }
            }
            if host.clockNeedsAttention {
                Text("额外时区未能读取。原设置已保留，可重新选择。").font(.caption)
            }
        }
    }

    private func timeZoneMenu(at date: Date) -> some View {
        let zone = host.configuration.clockTimeZoneID.flatMap(TimeZone.init(identifier:))
        let value = zone.map { Self.location($0, at: date) + "  " + LocalClock.time(date, zone: $0) }
            ?? (host.clockNeedsAttention ? "重新选择" : "仅本地时间")
        return Menu {
            Button("仅本地时间") { Task { await host.setClockTimeZone(nil) } }
            ForEach(Self.regions.keys.sorted(), id: \.self) { region in
                Menu(region) {
                    ForEach(Self.regions[region] ?? [], id: \.self) { id in
                        Button(id.replacingOccurrences(of: "_", with: " ")) { Task { await host.setClockTimeZone(id) } }
                    }
                }
            }
        } label: {
            Text(value).monospacedDigit().lineLimit(1).truncationMode(.middle)
        }
        .accessibilityLabel("额外时区").accessibilityValue(value)
        .help(host.configuration.clockTimeZoneID ?? "选择额外时区")
    }
}
