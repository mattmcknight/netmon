import SwiftUI

@main
struct NetMonApp: App {
    @StateObject private var appState = AppState()

    init() {
        // Keep probes firing even when the user hasn't interacted recently.
        ProcessInfo.processInfo.disableAutomaticTermination("Monitoring WAN health")
        ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Active WAN probes"
        )
    }

    var body: some Scene {
        MenuBarExtra {
            StatusPopover()
                .environmentObject(appState)
                .environmentObject(appState.probes)
                .environmentObject(appState.link)
        } label: {
            MenuBarLabel()
                .environmentObject(appState.probes)
                .environmentObject(appState.link)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject var probes: ProbeEngine
    @EnvironmentObject var link: LinkMonitor

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .symbolRenderingMode(.palette)
                .foregroundStyle(color)
            Text(label)
                .monospacedDigit()
                .font(.system(size: 11, weight: .medium))
        }
    }

    private var iconName: String {
        switch probes.status {
        case .up: return "wifi"
        case .degraded: return "wifi.exclamationmark"
        case .down: return "wifi.slash"
        case .unknown: return "wifi.circle"
        }
    }

    private var color: Color {
        switch probes.status {
        case .up: return .green
        case .degraded: return .yellow
        case .down: return .red
        case .unknown: return .secondary
        }
    }

    private var label: String {
        switch probes.status {
        case .down: return "DOWN"
        case .unknown: return "…"
        case .degraded, .up:
            if let ms = probes.medianLatencyMs { return "\(ms)ms" }
            return "—"
        }
    }
}
