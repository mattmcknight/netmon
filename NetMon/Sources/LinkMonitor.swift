import Foundation
import Combine
import Network
import CoreWLAN

enum LinkInterface: String, Sendable {
    case wifi
    case wired
    case cellular
    case other
    case none
}

struct WiFiInfo: Sendable {
    let ssid: String?
    let bssid: String?
    let rssi: Int?    // dBm, typically -30 (great) to -90 (unusable)
    let txRateMbps: Double?
    let channel: Int?
}

@MainActor
final class LinkMonitor: ObservableObject {
    @Published private(set) var interface: LinkInterface = .none
    @Published private(set) var isExpensive: Bool = false
    @Published private(set) var isConstrained: Bool = false
    @Published private(set) var pathSatisfied: Bool = false
    @Published private(set) var wifi: WiFiInfo?

    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "com.mmcknight.netmon.path")
    private var wifiTimer: Timer?

    func start() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.apply(path: path)
            }
        }
        pathMonitor.start(queue: pathQueue)

        refreshWiFi()
        wifiTimer?.invalidate()
        wifiTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshWiFi() }
        }
    }

    func stop() {
        pathMonitor.cancel()
        wifiTimer?.invalidate()
        wifiTimer = nil
    }

    private func apply(path: NWPath) {
        pathSatisfied = path.status == .satisfied
        isExpensive = path.isExpensive
        isConstrained = path.isConstrained
        if path.usesInterfaceType(.wifi) {
            interface = .wifi
        } else if path.usesInterfaceType(.wiredEthernet) {
            interface = .wired
        } else if path.usesInterfaceType(.cellular) {
            interface = .cellular
        } else if path.status == .satisfied {
            interface = .other
        } else {
            interface = .none
        }
    }

    private func refreshWiFi() {
        guard let iface = CWWiFiClient.shared().interface() else {
            wifi = nil
            return
        }
        wifi = WiFiInfo(
            ssid: iface.ssid(),
            bssid: iface.bssid(),
            rssi: iface.rssiValue() == 0 ? nil : iface.rssiValue(),
            txRateMbps: iface.transmitRate() == 0 ? nil : iface.transmitRate(),
            channel: iface.wlanChannel()?.channelNumber
        )
    }
}
