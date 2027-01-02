import Foundation

/// Local point samples, never a substitute for an on-orbit observation.
enum DutyWeatherGrid {
    typealias Point = DutyGlobe.Point
    typealias Issue = DutySTK.Issue
    struct Reading: Sendable {
        let location: Point
        let cloud: Double
        let low, mid, high, precipitation, visibility: Double?
        var snowDepth: Double?
    }
    enum Layer: String, Sendable, CaseIterable {
        case total = "总云量", low = "低云", mid = "中云", high = "高云"
        case rain = "降水强度", sight = "能见度", snow = "积雪深度"
        var unit: String {
            switch self {
            case .rain: return "mm/h"
            case .sight: return "km"
            case .snow: return "cm"
            default: return "%"
            }
        }
        func value(_ r: Reading) -> Double? {
            switch self {
            case .total: return r.cloud
            case .low: return r.low
            case .mid: return r.mid
            case .high: return r.high
            case .rain: return r.precipitation
            case .sight: return r.visibility
            case .snow: return r.snowDepth
            }
        }
    }
    struct Frame: Identifiable, Sendable {
        var id: Date { time }
        let time: Date
        let readings: [Reading]
        var mean: Double { readings.reduce(0) { $0+$1.cloud } / Double(readings.count) }
        func passing(cloudAtMost threshold: Double) -> Int {
            readings.lazy.filter { $0.cloud <= threshold }.count
        }
        func average(_ key: KeyPath<Reading, Double?>) -> Double? {
            let values = readings.compactMap { $0[keyPath:key] }
            return values.count == readings.count ? values.reduce(0,+) / Double(values.count) : nil
        }
    }
    struct Series: Sendable {
        let kind: String
        let source: String
        let frames: [Frame]
        let excluded: Int
        func closest(to date: Date) -> Int? {
            guard let i = frames.indices.min(by: {
                abs(frames[$0].time.timeIntervalSince(date)) < abs(frames[$1].time.timeIntervalSince(date))
            }), abs(frames[i].time.timeIntervalSince(date)) <= 1800 else { return nil }
            return i
        }
    }
    static let header = "utc,lat,lon,cloud_pct,low_pct,mid_pct,high_pct,precip_mm_h,visibility_km"
    static let snowHeader = header + ",snow_depth_cm"
    struct Key: Hashable { let date: Date; let lat, lon: Double }
    static func parse(_ data: Data, polygon: [Point]) throws -> Series {
        guard (3...512).contains(polygon.count), let anchor = polygon.first, data.count <= 4_194_304,
              var text = String(data:data,encoding:.utf8) else { throw Issue("需有效的目标边界和 4 MB 内的 UTF-8 CSV。") }
        if text.first == "\u{feff}" { text.removeFirst() }
        let lines = text.split(whereSeparator:\.isNewline)
        guard (3...30002).contains(lines.count), lines[1] == header || lines[1] == snowHeader else {
            throw Issue("第二行需为规定表头，最多支持 30000 个格点。")
        }
        let attrs = lines[0].split(separator:",",omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespaces) }
        guard attrs.count == 2, ["forecast","observation"].contains(attrs[0]), !attrs[1].isEmpty,
              attrs[1].count <= 100 else { throw Issue("第一行需为 forecast 或 observation，逗号后写明数据来源。") }
        func unwrap(_ x: Double) -> Double { (x-anchor.longitude).remainder(dividingBy:360) }
        let path = polygon.map { SIMD2(unwrap($0.longitude),$0.latitude) }
        let minX = path.map(\.x).min()!, maxX = path.map(\.x).max()!
        let minY = path.map(\.y).min()!, maxY = path.map(\.y).max()!
        guard maxX-minX < 180 else { throw Issue("暂不支持环极气象区域。") }
        func contains(_ x: Double,_ y: Double) -> Bool {
            guard x >= minX, x <= maxX, y >= minY, y <= maxY else { return false }
            var a = path.last!, inside = false
            for b in path {
                let delta = (b.x-a.x)*(y-a.y)-(b.y-a.y)*(x-a.x)
                if abs(delta) < 1e-12, x >= min(a.x,b.x), x <= max(a.x,b.x), y >= min(a.y,b.y), y <= max(a.y,b.y) { return true }
                if (a.y > y) != (b.y > y), delta*(b.y-a.y) > 0 { inside.toggle() }
                a = b
            }
            return inside
        }
        var frames: [Date:[Reading]] = [:], seen = Set<Key>(), excluded = 0, parser = DutySTK.Time()
        for (i,row) in lines.dropFirst(2).enumerated() {
            if i.isMultiple(of:128) { try Task.checkCancellation() }
            let issue = Issue("第 \(i+3) 行格式、时刻或数值无效。缺失的可选项请留空。")
            guard row.utf8.count <= 512 else { throw issue }
            let cols = row.split(separator:",",omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespaces) }
            let hasSnow = lines[1] == snowHeader
            guard cols.count == (hasSnow ? 10 : 9), let t = parser.parse(cols[0]), let lat = Double(cols[1]), let lon = Double(cols[2]),
                  (-90...90).contains(lat),(-180...180).contains(lon), let total = Double(cols[3]), (0...100).contains(total)
            else { throw issue }
            func read(_ index: Int, max: Double = 100) throws -> Double? {
                guard !cols[index].isEmpty else { return nil }
                guard let v = Double(cols[index]), (0...max).contains(v) else { throw issue }
                return v
            }
            let item = try Reading(location:Point(latitude:lat,longitude:lon),cloud:total,
                                   low:read(4),mid:read(5),high:read(6),precipitation:read(7,max:2000),visibility:read(8,max:2000),
                                   snowDepth:hasSnow ? read(9,max:5000) : nil)
            guard seen.insert(.init(date:t,lat:lat,lon:lon == 180 ? -180 : lon)).inserted else {
                throw Issue("第 \(i+3) 行时刻和坐标重复，请使用同一来源的一组格点。")
            }
            guard contains(unwrap(lon),lat) else { excluded += 1; continue }
            frames[t,default:[]].append(item)
            guard frames.count <= 500 else { throw Issue("最多 500 个有效时刻，请缩短时段。") }
        }
        guard !frames.isEmpty else { throw Issue("选定边界内没有有效格点，未估计云量。") }
        let ordered = frames.keys.sorted().map { Frame(time:$0,readings:frames[$0]!) }
        return Series(kind:attrs[0] == "forecast" ? "预报" : "观测",source:attrs[1],frames:ordered,excluded:excluded)
    }
}
