import SwiftUI

struct StatusPopover: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var probes: ProbeEngine
    @EnvironmentObject var link: LinkMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            linkSection
            Divider()
            probesSection
            if !appState.outageLog.isEmpty {
                Divider()
                outageSection
            }
            Divider()
            footer
        }
        .padding(10)
        .frame(minWidth: 340)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(statusText).font(.headline)
                Text("since \(appState.probes.statusSince, style: .relative) ago")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let ms = probes.medianLatencyMs {
                Text("\(ms) ms")
                    .monospacedDigit()
                    .font(.system(.body, design: .rounded).weight(.semibold))
            }
        }
    }

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Local link", systemImage: "antenna.radiowaves.left.and.right")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Interface")
                Spacer()
                Text(link.interface.rawValue)
                    .foregroundStyle(link.pathSatisfied ? Color.primary : Color.red)
            }
            if let wifi = link.wifi {
                if let ssid = wifi.ssid {
                    HStack { Text("SSID"); Spacer(); Text(ssid).foregroundStyle(.secondary) }
                }
                if let rssi = wifi.rssi {
                    HStack {
                        Text("Signal")
                        Spacer()
                        Text("\(rssi) dBm \(rssiBars(rssi))").foregroundStyle(.secondary)
                    }
                }
                if let tx = wifi.txRateMbps {
                    HStack { Text("Link rate"); Spacer(); Text("\(Int(tx)) Mbps").foregroundStyle(.secondary) }
                }
            }
        }
        .font(.callout)
    }

    private var probesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("WAN probes", systemImage: "network")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(probes.targets) { t in
                ProbeRow(target: t)
            }
            if let last = probes.lastProbeAt {
                Text("last probe \(last, style: .relative) ago")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private var outageSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Recent transitions", systemImage: "clock.arrow.circlepath")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(appState.outageLog.suffix(6).reversed()) { e in
                HStack {
                    Text(e.at, style: .time).monospacedDigit()
                    Text("\(e.from.rawValue) → \(e.to.rawValue)")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.caption)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Probe now") { probes.probeNow() }
                .keyboardShortcut("r")
            Spacer()
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    private var statusColor: Color {
        switch probes.status {
        case .up: return .green
        case .degraded: return .yellow
        case .down: return .red
        case .unknown: return .gray
        }
    }

    private var statusText: String {
        switch probes.status {
        case .up: return "Internet OK"
        case .degraded: return "Internet degraded"
        case .down: return "Internet DOWN"
        case .unknown: return "Waiting for first probes…"
        }
    }

    private func rssiBars(_ rssi: Int) -> String {
        switch rssi {
        case ..<(-80): return "▁"
        case ..<(-70): return "▁▂"
        case ..<(-60): return "▁▂▃"
        case ..<(-50): return "▁▂▃▅"
        default: return "▁▂▃▅▇"
        }
    }
}

struct ProbeRow: View {
    let target: ProbeTarget
    @EnvironmentObject var probes: ProbeEngine

    var body: some View {
        let history = probes.recentResults[target.id] ?? []
        let stats = probes.targetStats.first { $0.targetId == target.id }
        HStack(spacing: 8) {
            Image(systemName: dotIcon(stats?.lastSuccess))
                .foregroundStyle(dotColor(stats?.lastSuccess))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(target.displayName).lineLimit(1)
                    if target.informational {
                        Text("info")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.2))
                            .clipShape(Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(target.url.host ?? target.url.absoluteString)
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            sparkline(history: history)
                .frame(width: 60, height: 14)
            Text(latencyText(stats))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
    }

    private func dotIcon(_ ok: Bool?) -> String {
        switch ok {
        case .some(true): return "checkmark.circle.fill"
        case .some(false): return "xmark.circle.fill"
        case .none: return "circle.dotted"
        }
    }

    private func dotColor(_ ok: Bool?) -> Color {
        switch ok {
        case .some(true): return .green
        case .some(false): return .red
        case .none: return .secondary
        }
    }

    private func latencyText(_ stats: TargetStats?) -> String {
        guard let stats else { return "—" }
        if let ms = stats.medianLatency.map({ Int($0 * 1000) }) {
            let rate = Int((stats.successRate * 100).rounded())
            return "\(ms)ms \(rate)%"
        }
        return "loss"
    }

    private func sparkline(history: [ProbeResult]) -> some View {
        GeometryReader { geo in
            let count = max(history.count, 1)
            let w = geo.size.width / CGFloat(max(count, 1))
            let h = geo.size.height
            ZStack(alignment: .leading) {
                ForEach(Array(history.enumerated()), id: \.element.id) { idx, r in
                    let x = CGFloat(idx) * w
                    if r.success, let lat = r.latency {
                        // Latency bar, scaled: 0ms→0, 500ms→full height
                        let barH = min(h, max(2, CGFloat(lat) / 0.5 * h))
                        Rectangle()
                            .fill(Color.green.opacity(0.8))
                            .frame(width: max(w - 1, 1), height: barH)
                            .offset(x: x, y: h - barH)
                    } else {
                        Rectangle()
                            .fill(Color.red.opacity(0.85))
                            .frame(width: max(w - 1, 1), height: h)
                            .offset(x: x, y: 0)
                    }
                }
            }
        }
    }
}
