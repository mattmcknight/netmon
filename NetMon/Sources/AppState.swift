import Foundation
import Combine

@MainActor
final class AppState: ObservableObject {
    let link = LinkMonitor()
    let probes = ProbeEngine()
    let notifier = Notifier()

    /// Recent up→down / down→up transitions for the outage log.
    @Published private(set) var outageLog: [OutageEvent] = []

    struct OutageEvent: Identifiable {
        let id = UUID()
        let at: Date
        let from: WANStatus
        let to: WANStatus
    }

    init() {
        notifier.requestAuthorization()
        probes.onStatusChange = { [weak self] old, new, at in
            guard let self else { return }
            self.notifier.notifyStatusChange(old: old, new: new)
            var log = self.outageLog
            log.append(OutageEvent(at: at, from: old, to: new))
            if log.count > 50 { log.removeFirst(log.count - 50) }
            self.outageLog = log
        }
        link.start()
        probes.start()
    }
}
