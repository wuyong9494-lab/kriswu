import Foundation
import UIKit
@preconcurrency import MetricKit

/// Lightweight, zero-SDK-bloat native MetricKit observer that captures iOS runtime health
/// (hang count, max hang duration, crash diagnostic count, peak memory MB, median launch time)
/// into a local ring buffer for on-device diagnostics and optional anonymized Gateway rollup.
struct WuMindMetricSummary: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var recordedAt: Date = Date()
    var appVersion: String
    var buildNumber: String
    var osVersion: String
    var deviceClass: String
    var kind: String
    var hangCount: Int
    var maxHangMs: Int
    var crashCount: Int
    var peakMemoryMB: Int
    var launchP50Ms: Int
}

final class WuMindMetricKitMonitor: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = WuMindMetricKitMonitor()

    private let stateQueue = DispatchQueue(label: "com.kriswu.wumind.metrickit")
    private var started = false
    private var cachedDeviceClass = "iOS"
    private let maxStoredEntries = 30

    private override init() {
        super.init()
    }

    @MainActor
    func start() {
        let deviceClass = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let shouldRegister: Bool = stateQueue.sync {
            cachedDeviceClass = deviceClass
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldRegister else { return }
        MXMetricManager.shared.add(self)
    }

    func recentSummaries() -> [WuMindMetricSummary] {
        stateQueue.sync { loadLocked() }
    }

    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        guard !payloads.isEmpty else { return }
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let deviceClass = stateQueue.sync { cachedDeviceClass }

        var totalPeakMB = 0
        var totalLaunchMs = 0
        var launchSamples = 0

        for payload in payloads {
            if let peak = payload.memoryMetrics?.peakMemoryUsage {
                let mb = Int(peak.converted(to: .megabytes).value.rounded())
                totalPeakMB = max(totalPeakMB, mb)
            }
            if let histogram = payload.applicationLaunchMetrics?.histogrammedTimeToFirstDraw {
                let enumerator = histogram.bucketEnumerator
                var bestCount = 0
                var bestMs = 0
                while let bucket = enumerator.nextObject() as? MXHistogramBucket<UnitDuration> {
                    if bucket.bucketCount > bestCount {
                        bestCount = bucket.bucketCount
                        let mid = (bucket.bucketStart.converted(to: .milliseconds).value +
                                   bucket.bucketEnd.converted(to: .milliseconds).value) * 0.5
                        bestMs = Int(mid.rounded())
                    }
                }
                if bestMs > 0 {
                    totalLaunchMs += bestMs
                    launchSamples += 1
                }
            }
        }

        let summary = WuMindMetricSummary(
            appVersion: appVersion,
            buildNumber: buildNumber,
            osVersion: osVersion,
            deviceClass: deviceClass,
            kind: "metrickit_metrics",
            hangCount: 0,
            maxHangMs: 0,
            crashCount: 0,
            peakMemoryMB: totalPeakMB,
            launchP50Ms: launchSamples > 0 ? (totalLaunchMs / launchSamples) : 0
        )
        persistAndUpload(summary)
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard !payloads.isEmpty else { return }
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let deviceClass = stateQueue.sync { cachedDeviceClass }

        var hangCount = 0
        var maxHangMs = 0
        var crashCount = 0

        for payload in payloads {
            if let hangs = payload.hangDiagnostics {
                hangCount += hangs.count
                for h in hangs {
                    let ms = Int(h.hangDuration.converted(to: .milliseconds).value.rounded())
                    maxHangMs = max(maxHangMs, ms)
                }
            }
            if let crashes = payload.crashDiagnostics {
                crashCount += crashes.count
            }
        }

        guard hangCount > 0 || crashCount > 0 else { return }
        let summary = WuMindMetricSummary(
            appVersion: appVersion,
            buildNumber: buildNumber,
            osVersion: osVersion,
            deviceClass: deviceClass,
            kind: "metrickit_diagnostics",
            hangCount: hangCount,
            maxHangMs: maxHangMs,
            crashCount: crashCount,
            peakMemoryMB: 0,
            launchP50Ms: 0
        )
        persistAndUpload(summary)
    }

    private func persistAndUpload(_ summary: WuMindMetricSummary) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            var list = self.loadLocked()
            list.insert(summary, at: 0)
            if list.count > self.maxStoredEntries {
                list = Array(list.prefix(self.maxStoredEntries))
            }
            self.saveLocked(list)
            Task {
                await Self.uploadAnonymizedSummaryIfConfigured(summary)
            }
        }
    }

    private static func uploadAnonymizedSummaryIfConfigured(_ summary: WuMindMetricSummary) async {
        let (isDemo, baseURL, token) = await MainActor.run {
            (
                AppStore.isDemo,
                WuMindStore.shared.gatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                WuMindStore.shared.managedSessionToken ?? ""
            )
        }
        guard !isDemo, !baseURL.isEmpty else { return }
        let cleaned = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(cleaned)/v1/telemetry/client") else { return }
        guard let payload = try? JSONEncoder().encode(summary) else { return }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = payload
        _ = try? await URLSession.shared.data(for: req)
    }

    private func storageURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("WuMindMetrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("metrickit_summaries.json")
    }

    private func loadLocked() -> [WuMindMetricSummary] {
        guard let url = storageURL(), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WuMindMetricSummary].self, from: data)) ?? []
    }

    private func saveLocked(_ items: [WuMindMetricSummary]) {
        guard let url = storageURL(), let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}
