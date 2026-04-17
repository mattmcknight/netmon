import Foundation
import Combine

struct ProbeTarget: Identifiable, Sendable, Hashable {
    let id: String
    let displayName: String
    let url: URL
    let expectedBodyContains: String?
    /// Informational probes are shown in the UI but do NOT influence the overall
    /// WAN status. Apple's captive-portal URL is informational because in-flight
    /// portals (United, GoGo, Viasat) frequently intercept it even when the WAN
    /// itself is healthy.
    let informational: Bool

    static let defaults: [ProbeTarget] = [
        ProbeTarget(
            id: "cloudflare-1111",
            displayName: "Cloudflare 1.1.1.1",
            url: URL(string: "https://1.1.1.1/")!,
            expectedBodyContains: nil,
            informational: false
        ),
        ProbeTarget(
            id: "google-dns",
            displayName: "Google DNS (dns.google)",
            url: URL(string: "https://dns.google/resolve?name=apple.com&type=A")!,
            expectedBodyContains: "Answer",
            informational: false
        ),
        ProbeTarget(
            id: "apple-captive",
            displayName: "Apple captive portal",
            url: URL(string: "http://captive.apple.com/hotspot-detect.html")!,
            expectedBodyContains: "Success",
            informational: true
        )
    ]
}

struct ProbeResult: Identifiable, Sendable {
    let id = UUID()
    let targetId: String
    let timestamp: Date
    let success: Bool
    let latency: TimeInterval?  // seconds, nil on failure
    let errorDescription: String?
}

enum WANStatus: String, Sendable {
    case up
    case degraded
    case down
    case unknown
}

struct TargetStats: Sendable {
    let targetId: String
    let lastSuccess: Bool?
    let successRate: Double  // 0...1 over the window
    let medianLatency: TimeInterval?
    let sampleCount: Int
}

@MainActor
final class ProbeEngine: ObservableObject {
    @Published private(set) var status: WANStatus = .unknown
    @Published private(set) var statusSince: Date = Date()
    @Published private(set) var recentResults: [String: [ProbeResult]] = [:]
    @Published private(set) var targetStats: [TargetStats] = []
    @Published private(set) var lastProbeAt: Date?
    @Published private(set) var medianLatencyMs: Int?

    /// Called when the WAN state transitions (oldStatus, newStatus, at)
    var onStatusChange: ((WANStatus, WANStatus, Date) -> Void)?

    let targets: [ProbeTarget]
    private let windowSize = 12   // ~60s of history at 5s cadence
    private let cadence: TimeInterval = 5
    private let perProbeTimeout: TimeInterval = 3
    private var loopTask: Task<Void, Never>?
    private let session: URLSession

    init(targets: [ProbeTarget] = ProbeTarget.defaults) {
        self.targets = targets
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3
        cfg.timeoutIntervalForResource = 4
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        cfg.httpShouldUsePipelining = false
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
        for t in targets { recentResults[t.id] = [] }
    }

    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runOneRound()
                try? await Task.sleep(nanoseconds: UInt64((self?.cadence ?? 5) * 1_000_000_000))
            }
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    func probeNow() {
        Task { [weak self] in await self?.runOneRound() }
    }

    private func runOneRound() async {
        let targets = self.targets
        let results: [ProbeResult] = await withTaskGroup(of: ProbeResult.self) { group in
            for t in targets {
                group.addTask { [session, perProbeTimeout] in
                    await Self.probe(target: t, session: session, timeout: perProbeTimeout)
                }
            }
            var out: [ProbeResult] = []
            for await r in group { out.append(r) }
            return out
        }
        ingest(results: results)
    }

    private func ingest(results: [ProbeResult]) {
        let now = Date()
        lastProbeAt = now
        for r in results {
            var arr = recentResults[r.targetId] ?? []
            arr.append(r)
            if arr.count > windowSize { arr.removeFirst(arr.count - windowSize) }
            recentResults[r.targetId] = arr
        }

        // Recompute per-target stats
        var newStats: [TargetStats] = []
        var scoringLatencies: [TimeInterval] = []
        var scoringStats: [TargetStats] = []
        for t in targets {
            let arr = recentResults[t.id] ?? []
            let successes = arr.filter { $0.success }
            let rate = arr.isEmpty ? 0 : Double(successes.count) / Double(arr.count)
            let latencies = successes.compactMap { $0.latency }.sorted()
            let median: TimeInterval? = latencies.isEmpty ? nil : latencies[latencies.count / 2]
            let stat = TargetStats(
                targetId: t.id,
                lastSuccess: arr.last?.success,
                successRate: rate,
                medianLatency: median,
                sampleCount: arr.count
            )
            newStats.append(stat)
            if !t.informational {
                scoringLatencies.append(contentsOf: latencies)
                scoringStats.append(stat)
            }
        }
        targetStats = newStats
        if !scoringLatencies.isEmpty {
            let sorted = scoringLatencies.sorted()
            medianLatencyMs = Int((sorted[sorted.count / 2]) * 1000)
        } else {
            medianLatencyMs = nil
        }

        // Derive overall status from scoring (non-informational) probes only
        let new = deriveStatus(stats: scoringStats)
        if new != status {
            let old = status
            status = new
            statusSince = now
            onStatusChange?(old, new, now)
        }
    }

    private func deriveStatus(stats: [TargetStats]) -> WANStatus {
        // Require at least 3 samples total before leaving .unknown
        let totalSamples = stats.reduce(0) { $0 + $1.sampleCount }
        guard totalSamples >= 2 else { return .unknown }

        let rates = stats.map { $0.successRate }
        let avg = rates.reduce(0, +) / Double(max(rates.count, 1))

        // All zero → down
        if rates.allSatisfy({ $0 <= 0.1 }) { return .down }
        if avg < 0.4 { return .down }
        if avg < 0.85 { return .degraded }
        return .up
    }

    // MARK: - Static probe implementation

    private static func probe(target: ProbeTarget, session: URLSession, timeout: TimeInterval) async -> ProbeResult {
        var req = URLRequest(url: target.url)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        req.setValue("NetMon/0.1", forHTTPHeaderField: "User-Agent")
        let t0 = Date()
        do {
            let (data, resp) = try await session.data(for: req)
            let dt = Date().timeIntervalSince(t0)
            guard let http = resp as? HTTPURLResponse else {
                return ProbeResult(targetId: target.id, timestamp: t0, success: false,
                                   latency: nil, errorDescription: "no-http-response")
            }
            let okStatus = (200..<400).contains(http.statusCode)
            var bodyOK = true
            if let needle = target.expectedBodyContains {
                let str = String(data: data, encoding: .utf8) ?? ""
                bodyOK = str.contains(needle)
            }
            if okStatus && bodyOK {
                return ProbeResult(targetId: target.id, timestamp: t0, success: true,
                                   latency: dt, errorDescription: nil)
            }
            return ProbeResult(targetId: target.id, timestamp: t0, success: false,
                               latency: dt,
                               errorDescription: "http \(http.statusCode)\(bodyOK ? "" : " body-mismatch")")
        } catch {
            let dt = Date().timeIntervalSince(t0)
            return ProbeResult(targetId: target.id, timestamp: t0, success: false,
                               latency: dt, errorDescription: (error as NSError).localizedDescription)
        }
    }
}
