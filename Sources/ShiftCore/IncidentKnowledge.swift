import Foundation

/// 值班故障速记条目（沉淀在本机可搜故障知识库，支持按卫星/站点/症状检索相似处置方案）。
public struct DutyIncident: Codable, Equatable, Identifiable, Sendable {
    public enum Category: String, Codable, CaseIterable, Identifiable, Sendable {
        case telemetry
        case passPlan
        case equipment
        case network
        case software
        case other

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .telemetry: return "遥测异常"
            case .passPlan: return "数传计划"
            case .equipment: return "设备告警"
            case .network: return "链路网络"
            case .software: return "软件系统"
            case .other: return "其他"
            }
        }
    }

    public enum Status: String, Codable, CaseIterable, Identifiable, Sendable {
        case open
        case resolved

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .open: return "处理中"
            case .resolved: return "已闭环"
            }
        }
    }

    public var id: UUID
    public var createdAt: Date
    public var updatedAt: Date
    public var satellite: String
    public var station: String
    public var category: Category
    public var symptom: String
    public var resolution: String
    public var status: Status
    public var photoFileName: String?
    public var tags: [String]

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        satellite: String = "",
        station: String = "",
        category: Category = .other,
        symptom: String = "",
        resolution: String = "",
        status: Status = .open,
        photoFileName: String? = nil,
        tags: [String] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.satellite = satellite
        self.station = station
        self.category = category
        self.symptom = symptom
        self.resolution = resolution
        self.status = status
        self.photoFileName = photoFileName
        self.tags = tags
    }
}

public enum IncidentKnowledgeMatcher {
    public struct QuickDraft: Equatable, Sendable {
        public var satellite: String
        public var station: String
        public var category: DutyIncident.Category
        public var symptom: String
        public var resolution: String

        public init(
            satellite: String = "",
            station: String = "",
            category: DutyIncident.Category = .other,
            symptom: String = "",
            resolution: String = ""
        ) {
            self.satellite = satellite
            self.station = station
            self.category = category
            self.symptom = symptom
            self.resolution = resolution
        }
    }

    /// 从语音口述/简短文字中自动提取卫星、站点、分类、现象与处置方式。
    public static func parseQuickDraft(
        from text: String,
        knownSatellites: [String] = [],
        knownStations: [String] = []
    ) -> QuickDraft {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return QuickDraft() }
        let lower = trimmed.lowercased()

        let matchedSat = knownSatellites
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
            .sorted { $0.count > $1.count }
            .first { lower.contains($0.lowercased()) } ?? ""

        let matchedStation = knownStations
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
            .sorted { $0.count > $1.count }
            .first { lower.contains($0.lowercased()) } ?? ""

        let category: DutyIncident.Category = {
            if ["数传", "计划", "圈号", "过境", "下发"].contains(where: trimmed.contains) { return .passPlan }
            if ["遥测", "帧同步", "解调", "码率"].contains(where: trimmed.contains) { return .telemetry }
            if ["网络", "链路", "断开", "超时", "丢包", "vpn", "专线"].contains(where: lower.contains) { return .network }
            if ["天线", "功放", "机柜", "设备", "告警", "电源", "温度"].contains(where: trimmed.contains) { return .equipment }
            if ["报错", "崩溃", "软件", "数据库", "重启服务", "界面"].contains(where: trimmed.contains) { return .software }
            return .other
        }()

        let splitKeywords = ["处置：", "处置:", "处理：", "处理:", "解决：", "解决:", "处置", "处理方法", "处理", "解决", "重启后", "重启", "已恢复", "恢复", "改为"]
        var symptom = trimmed
        var resolution = ""
        for kw in splitKeywords {
            if let range = trimmed.range(of: kw) {
                let left = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "，,。；;：: \n\t"))
                let rightStart = kw.hasPrefix("重启") || kw.hasPrefix("已恢复") || kw.hasPrefix("恢复") || kw.hasPrefix("改为") ? range.lowerBound : range.upperBound
                let right = String(trimmed[rightStart...]).trimmingCharacters(in: CharacterSet(charactersIn: "，,。；;：: \n\t"))
                if !left.isEmpty && !right.isEmpty {
                    symptom = left
                    resolution = right
                    break
                }
            }
        }

        return QuickDraft(
            satellite: matchedSat,
            station: matchedStation,
            category: category,
            symptom: symptom,
            resolution: resolution
        )
    }

    public static func search(_ query: String, status: DutyIncident.Status?, in incidents: [DutyIncident]) -> [DutyIncident] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return incidents.filter { item in
            if let status, item.status != status { return false }
            guard !q.isEmpty else { return true }
            let haystack = [item.satellite, item.station, item.category.title, item.symptom, item.resolution, item.tags.joined(separator: " ")]
                .joined(separator: " ")
                .lowercased()
            return haystack.contains(q)
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// 相似度检索：优先返回已闭环（resolved）且匹配卫星/站点/中文二元词或英文编号的历史案例。
    public static func similarIncidents(
        query: String,
        satellite: String,
        station: String,
        in incidents: [DutyIncident],
        excluding: UUID? = nil,
        limit: Int = 3
    ) -> [DutyIncident] {
        guard limit > 0 else { return [] }
        let sat = satellite.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let st = station.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = extractTokens(query)

        let scored: [(DutyIncident, Int)] = incidents.compactMap { item in
            if let excluding, item.id == excluding { return nil }
            var score = 0
            let itemSat = item.satellite.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let itemSt = item.station.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !sat.isEmpty && !itemSat.isEmpty && (itemSat == sat || itemSat.contains(sat) || sat.contains(itemSat)) {
                score += 40
            }
            if !st.isEmpty && !itemSt.isEmpty && (itemSt == st || itemSt.contains(st) || st.contains(itemSt)) {
                score += 25
            }
            if !tokens.isEmpty {
                let itemTokens = extractTokens("\(item.satellite) \(item.station) \(item.symptom) \(item.resolution) \(item.tags.joined(separator: " "))")
                let overlap = tokens.intersection(itemTokens).count
                score += overlap * 8
            }
            guard score >= 16 else { return nil }
            if item.status == .resolved && !item.resolution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                score += 18
            }
            return (item, score)
        }

        return scored
            .sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                return a.0.updatedAt > b.0.updatedAt
            }
            .prefix(limit)
            .map(\.0)
    }

    private static func extractTokens(_ text: String) -> Set<String> {
        let lower = text.lowercased()
        var tokens = Set<String>()
        // 英文/数字标识
        let parts = lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
        for p in parts where p.count >= 2 {
            tokens.insert(p)
        }
        // 中文连续字符二元切分（bigram）
        let chars = Array(lower)
        func isCJK(_ ch: Character) -> Bool {
            ch.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        }
        if chars.count >= 2 {
            for i in 0..<(chars.count - 1) where isCJK(chars[i]) && isCJK(chars[i + 1]) {
                tokens.insert(String([chars[i], chars[i + 1]]))
            }
        }
        return tokens
    }
}
