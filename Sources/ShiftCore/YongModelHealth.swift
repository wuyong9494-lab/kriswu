import Foundation

/// Only observations from a request, never the size of a provider's directory.
/// The owner discards the entire window on session change. No prompts or credentials.
struct YongModelHealth: Equatable, Sendable {
    enum Capability: Hashable, Sendable { case chat, image, video, voice }
    enum Outcome: String, Sendable {
        case delivered = "已实测"
        case unconfirmed = "有回复，型号待核"
        case mismatch = "型号不符"
        case denied = "服务商拒绝"
        case credit = "上游余额不足"
        case unavailable = "型号未开通"
        case interrupted = "上次未完成"

        static func gateway(_ error: Error) -> Self? {
            guard let problem = error as? WuMindGatewayClient.GatewayError else {
                return error is CancellationError ? nil : .interrupted
            }
            switch problem {
            case .modelNotEnabled: return .unavailable
            case .upstreamAuthFailed: return .denied
            case .upstreamBalanceInsufficient: return .credit
            case .network, .invalidResponse, .serverMessage: return .interrupted
            // Wallet, budget and content policy are not model outages.
            default: return nil
            }
        }
    }
    enum Order: String, CaseIterable, Identifiable {
        case standard = "推荐"
        case price = "低价"
        case speed = "首字速度"
        case reliability = "成功率"
        var id: Self { self }
    }
    struct Sample: Equatable, Sendable {
        let key: String
        let model: String
        let capability: Capability
        let outcome: Outcome
        var firstMs: Int? = nil
        var time = Date()
    }
    struct Result: Equatable, Sendable {
        let last: Sample
        let delivered: Int
        let total: Int
        let median: Int?
        var rate: Double { Double(delivered) / Double(total) }
        var text: String {
            let ratio = total > 1 ? " · 成功 \(delivered)/\(total)" : ""
            let speed = median.map { " · 首字 \($0) ms" } ?? ""
            return last.outcome.rawValue + ratio + speed
        }
    }
    private(set) var samples: [Sample] = []

    mutating func record(_ sample: Sample) {
        guard !sample.key.isEmpty, !sample.model.isEmpty else { return }
        samples.removeAll { $0.key == sample.key && $0.capability == sample.capability }
        samples.insert(sample, at: 0)
        if samples.count > 120 { samples.removeLast(samples.count - 120) }
    }
    func results(_ capability: Capability) -> [String:Result] {
        var result = [String:Result]()
        for (id, rows) in Dictionary(grouping: samples.filter { $0.capability == capability }, by: \.model) {
            guard let first = rows.first else { continue }
            let successful = rows.filter { $0.outcome == .delivered }
            let times = successful.compactMap(\.firstMs).filter { $0 > 0 }.sorted()
            let mid = times.count / 2
            var median: Int?
            if !times.isEmpty {
                let a = times[(times.count - 1) / 2]
                median = a + (times[mid] - a) / 2
            }
            result[id] = .init(last: first, delivered: successful.count, total: rows.count, median: median)
        }
        return result
    }

    static func chatOutcome(_ trace: WuMindCallTraceRecord, hasAnswer: Bool) -> Outcome? {
        guard trace.succeeded, hasAnswer, trace.failureCode == nil else { return nil }
        if trace.providerModelConflict == true || trace.selectedModelID != trace.actualModelID { return .mismatch }
        if let reported = trace.providerReportedModelID, !reported.isEmpty {
            return reported.caseInsensitiveCompare(trace.selectedModelID) == .orderedSame ? .delivered : .mismatch
        }
        return .unconfirmed
    }

    /// Currency per one million tokens, weighted as a representative request.
    static func estimate(_ model: WuMindPricingItem, input: Int = 1000, output: Int = 500) -> Double? {
        guard input >= 0, output >= 0, model.inputPricePerMillion > 0, model.outputPricePerMillion > 0 else { return nil }
        let amount = (Double(input) * model.inputPricePerMillion + Double(output) * model.outputPricePerMillion) / 1_000_000
        return amount.isFinite ? amount : nil
    }

    static func rank(_ item: WuMindPricingItem, order: Order, result: Result?) -> Double {
        switch order {
        case .standard: return 0
        case .price: return estimate(item) ?? .infinity
        case .speed: return result?.median.map { Double($0) } ?? .infinity
        case .reliability: return result.map { -$0.rate } ?? .infinity
        }
    }
    static func wallet(verified: Bool, exempt: Bool, balance: Double?) -> String {
        guard verified else { return "余额待核对，检查不会扣费" }
        if exempt { return "当前账号免扣费" }
        guard let balance, balance.isFinite else { return "暂未取得余额" }
        return balance > 0 ? "按实际用量结算" : "余额不足，充值后可用付费服务"
    }
}
