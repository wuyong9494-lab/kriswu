import Foundation

/// A report has one satellite, one reference frame and at most one ground target.
/// Nothing is uploaded, no time offsets or sign choices are fitted to the data.
enum DutySTK {
    typealias Site = DutyGlobe.Station
    typealias Track = DutyGlobe.Track
    typealias V = SIMD3<Double>
    struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
    enum Metric: String, CaseIterable, Identifiable, Sendable, Codable {
        case position = "三维位置", velocity = "三维速度", radial = "地心径向", along = "地固沿迹", cross = "地固横迹"
        case inTrack = "惯性沿迹 T", normal = "轨道法向 N", x = "地固 X", y = "地固 Y", z = "地固 Z"
        case azimuth = "方位角", elevation = "仰角", range = "斜距"
        case roll = "侧摆", pitch = "俯仰", offNadir = "离轴角", incidence = "入射角"
        case start = "开始时间", stop = "结束时间", peak = "峰值时刻", coverage = "覆盖率"
        var id: Self { self }
        var unit: String {
            switch self {
            case .position, .radial, .along, .cross, .inTrack, .normal, .x, .y, .z, .range: return "m"
            case .velocity: return "m/s"
            case .start, .stop, .peak: return "s"
            case .coverage: return "百分点"
            default: return "°"
            }
        }
        var tolerance: Double {
            switch self {
            case .position, .radial, .along, .cross, .inTrack, .normal, .x, .y, .z: return 1
            case .range: return 10
            case .start, .stop, .peak: return 0.1
            case .coverage: return 0.5
            default: return 0.01
            }
        }
    }

    struct Reference: Sendable {
        let line: Int
        let time: Date
        var end: Date?
        var peak: Date?
        var position: V?
        var velocity: V?
        var fields = [Metric: Double]()
        var revolution: Int?
    }
    struct Report: Sendable {
        let rows: [Reference]
        let columns: [String]
        let ignored: [String]
        var object: String?
        var site: String?
        var supplied = [InputKey:String]()
        var windows: Bool { rows.first?.end != nil }
        var state: Bool { rows.first?.position != nil }
        var needsSite: Bool { windows || rows.contains { !$0.fields.isEmpty } }
        var hasRoll: Bool { rows.contains { $0.fields[.roll] != nil } }
        var hasImaging: Bool {
            rows.contains { row in row.fields.keys.contains(where: { [.roll, .pitch, .offNadir, .incidence, .coverage].contains($0) }) }
        }
        var title: String {
            if windows { return "时间窗口" }
            if state { return "地固位置与状态" }
            return hasImaging ? "成像角度" : "方位、仰角与斜距"
        }
    }
    enum Column: Hashable {
        case time, entry, exit, peak, satellite, site, duration, revolution
        case p(Int), v(Int), metric(Metric), input(InputKey)
    }
    static let maxBytes = 8_388_608
    static let maxRows = 40_000

    static func stamp(_ date: Date) -> String {
        let micros = Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
        let sub = Int((micros % 1_000_000 + 1_000_000) % 1_000_000)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let dc = cal.dateComponents([.year,.month,.day,.hour,.minute,.second], from:
            Date(timeIntervalSince1970: Double(micros - Int64(sub)) / 1_000_000))
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%06dZ", dc.year!, dc.month!, dc.day!, dc.hour!, dc.minute!, dc.second!, sub)
    }

    struct Time {
        private var utc = DutyGlobeCSV.UTCParser()
        private static let months = "jan feb mar apr may jun jul aug sep oct nov dec".split(separator: " ")
        mutating func parse(_ value: String) -> Date? {
            guard value.utf8.count <= 48, value.utf8.allSatisfy({ $0 < 128 }) else { return nil }
            var raw = value
            if raw.hasSuffix("Z") { raw.removeLast() }
            let split = raw.split(separator: ".", omittingEmptySubsequences: false)
            guard split.count == 1 || split.count == 2 else { return nil }
            var seconds = 0.0
            if split.count == 2 {
                guard (1...9).contains(split[1].count), split[1].allSatisfy(\.isNumber),
                      let val = Double("0." + split[1]) else { return nil }
                seconds = val
            }
            var iso = String(split[0])
            if iso.contains(" ") {
                let part = iso.split(separator: " ")
                if part.count == 4, part[0].allSatisfy(\.isNumber), let day = Int(part[0]), (1...31).contains(day),
                   let month = Self.months.firstIndex(of: part[1].lowercased()[...]), part[2].count == 4 {
                    iso = String(part[2]) + String(format: "-%02d-%02dT", month+1, day) + part[3]
                } else if part.count == 2 { iso = part.joined(separator: "T") }
                else { return nil }
            }
            return utc.date(iso+"Z")?.addingTimeInterval(seconds)
        }
    }

    // All distances normalised to metres, angles to degrees. Refuse unspecified units.
    private static func column(_ title: String) -> (Column,Double)? {
        let key = title.lowercased().filter { !" ()[]_\t".contains($0) }
            .replacingOccurrences(of: "/sec", with: "/s")
        if let field = InputKey.allCases.first(where: { $0.rawValue.lowercased().filter { !" ()[]_".contains($0) } == key }) {
            return (.input(field),1)
        }
        switch key {
        case "timeutcg","timeutc","utc","utcg","时刻utc": return (.time,1)
        case "starttimeutcg","starttimeutc","startutc","startutcg","开始utc": return (.entry,1)
        case "stoptimeutcg","stoptimeutc","stoputc","stoputcg","endutc","结束utc": return (.exit,1)
        case "peakutc","peaktimeutcg","timeofmaxelevationutcg","centerutc": return (.peak,1)
        case "durationsec","durations": return (.duration,1)
        case "satellite","satellitename","norad","noradcatid","卫星","卫星编号": return (.satellite,1)
        case "facility","target","station","facilityname","targetname","目标","站点": return (.site,1)
        case "revolution","rev","revnumber","orbitnumber","revolutionnumber","圈次": return (.revolution,1)
        case "coverage%","coveragepct","percentcoverage","覆盖率%": return (.metric(.coverage),1)
        case "rangekm","slantrangekm","斜距km": return (.metric(.range),1000)
        case "rangem","slantrangem","斜距m": return (.metric(.range),1)
        default: break
        }
        for (i,axis) in ["x","y","z"].enumerated() {
            for (unit,factor) in [("km",1000.0),("m",1.0)] {
                if [axis+unit,"fixed"+axis+unit,"ecef"+axis+unit,"position"+axis+unit].contains(key) {
                    return (.p(i),factor)
                }
                let speed = unit+"/s"
                if ["v"+axis,axis+"velocity","velocity"+axis,axis+"dot","fixedv"+axis].contains(where: { key == $0+speed }) {
                    return (.v(i),factor)
                }
            }
        }
        for suffix in ["deg","°","rad"] where key.hasSuffix(suffix) {
            let name = String(key.dropLast(suffix.count))
            let keys: [String:Metric] = ["azimuth":.azimuth,"az":.azimuth,"elevation":.elevation,"el":.elevation,
                "maxelevation":.elevation,"maxelev":.elevation,"maxel":.elevation,"roll":.roll,"rollangle":.roll,
                "pitch":.pitch,"pitchangle":.pitch,"offnadir":.offNadir,"offnadirangle":.offNadir,
                "incidence":.incidence,"incidenceangle":.incidence,"侧摆":.roll,"俯仰":.pitch,
                "离轴角":.offNadir,"仰角":.elevation,"方位角":.azimuth]
            if let field = keys[name] { return (.metric(field),suffix == "rad" ? 180 / .pi : 1) }
        }
        return nil
    }

    /// CSV / TSV and STK fixed-width reports. Do not discard malformed data or
    /// repeated header blocks that might mix satellites or ground locations.
    static func parse(_ bytes: Data) throws -> Report {
        let all = try grouped(bytes)
        guard all.count == 1, let first = all.first else { throw Issue("含多个对象，请改用批量对账。") }
        return first
    }

    /// A shared header declares the units for all rows, including interleaved objects.
    /// Keep the physical row number so an outlier can be found in the original export.
    static func grouped(_ bytes: Data) throws -> [Report] {
        struct Pair: Hashable { let satellite, site: String? }
        guard bytes.count <= maxBytes, var text = String(data: bytes, encoding: .utf8),
              !text.utf8.contains(0) else { throw Issue("需要 UTF-8 文本，文件上限 8 MB。") }
        if text.first == "\u{feff}" { text.removeFirst() }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count <= maxRows + 256 else { throw Issue("请按时段拆分报告，最多 40000 行。") }
        var labels: [String] = [], ignored: [String] = []
        var separator: Character?
        var map: [Column:(Int,Double)] = [:]
        var groups = [Pair:[Reference]](), order = [Pair]()
        var metadata = [Pair:[InputKey:String]]()
        var inputs = [(Int,InputKey)]()
        var count = 0
        var time = Time()
        let blanks = try NSRegularExpression(pattern:" {2,}")
        func cells(_ s: String, _ sep: Character?) -> [String] {
            if let sep {
                if s.contains("\"") {
                    return (TabularTextParser.rows(s, separator: sep).first ?? []).map { $0.trimmingCharacters(in:.whitespaces) }
                }
                return s.split(separator: sep, omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespaces) }
            }
            return blanks.stringByReplacingMatches(in: s, range:NSRange(s.startIndex..., in:s), withTemplate:"\t").components(separatedBy:"\t")
        }
        for (i,raw) in lines.enumerated() {
            if i % 256 == 0 { try Task.checkCancellation() }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            func bad(_ msg: String) -> Issue { Issue("第 \(i+1) 行 · " + msg) }
            guard line.utf8.count <= 4096, line.filter({ $0 == "\"" }).count.isMultiple(of:2) else {
                throw bad("列过长或引号未闭合。")
            }
            if labels.isEmpty {
                guard i < 64 else { throw Issue("未找到 UTCG 表头，请导出单对象 CSV。") }
                if ["J2000","INERTIAL","ICRF","GCRF","TEME","TRUEOFDATE","TRUE OF DATE","EME2000","ECI POSITION"].contains(where: line.uppercased().contains) {
                    throw bad("位置参考系未对齐，请使用地固系 Fixed 报告。")
                }
                separator = ([",","\t",";"] as [Character]).first { line.contains($0) }
                let fields = cells(line,separator)
                let definitions = fields.map(column)
                guard definitions.contains(where: { $0?.0 == .time || $0?.0 == .entry }) else { continue }
                labels = fields
                guard fields.count <= 64 else { throw bad("列数超过 64。") }
                for (j,definition) in definitions.enumerated() {
                    guard let (key,factor) = definition else {
                        if !["","access","index","number","pass","pass number"].contains(fields[j].lowercased()) {
                            ignored.append(String(fields[j].prefix(64)))
                        }
                        continue
                    }
                    guard map[key] == nil else { throw bad("重复列 " + fields[j]) }
                    if case let .input(field) = key { inputs.append((j,field)) }
                    map[key] = (j,factor)
                }
                let p = (0...2).filter { map[.p($0)] != nil }.count
                let v = (0...2).filter { map[.v($0)] != nil }.count
                guard (p == 0 || p == 3), (v == 0 || v == 3 && p == 3) else { throw bad("地固位置或速度分量不完整，需注明单位。") }
                let hasMetrics = Metric.allCases.contains { map[.metric($0)] != nil }
                if map[.entry] != nil {
                    guard map[.exit] != nil, map[.time] == nil, p == 0 else { throw bad("窗口需配对开始与结束时间，不可混入定时状态。") }
                } else {
                    guard map[.exit] == nil, map[.peak] == nil, p == 3 || hasMetrics,
                          map[.metric(.coverage)] == nil else { throw bad("请核对单位。支持 Fixed 位置、AER、成像角或起止窗口。") }
                }
                continue
            }
            if line.allSatisfy({ "-= \t".contains($0) }) { continue }
            let fields = cells(line,separator)
            guard fields.count == labels.count, count < maxRows else { throw bad("列数与表头不符，或行数过多。") }
            func read(_ c:Column) -> String { map[c].map { fields[$0.0] } ?? "" }
            func numeric(_ c:Column) throws -> Double {
                guard let (j,factor) = map[c], let number = Double(fields[j]), number.isFinite, abs(number) < 1e13 else {
                    throw bad("缺少有效的数值或单位。")
                }
                return number * factor
            }
            func identity(_ c: Column) throws -> String? {
                guard map[c] != nil else { return nil }
                let label = read(c)
                guard !label.isEmpty, label.utf8.count <= 256,
                      label.rangeOfCharacter(from:.controlCharacters) == nil else { throw bad("需要有效的卫星或目标名称。") }
                return label
            }
            let key = try Pair(satellite: identity(.satellite), site: identity(.site))
            if groups[key] == nil {
                guard order.count < 256 else { throw bad("超过 256 组卫星与目标，请分批导入。") }
                order.append(key)
            }
            for (index,field) in inputs where !fields[index].isEmpty {
                guard let value = field.normalized(fields[index]) else {
                    throw bad(field.rawValue + " 无效。仅支持 UTC 时标和 Fixed 地固输出。")
                }
                if let previous = metadata[key]?[field], previous != value {
                    throw bad("同一对象的 " + field.rawValue + " 不一致，请分批导入。")
                }
                metadata[key,default:[:]][field] = value
            }
            let windows = map[.entry] != nil
            guard let at = time.parse(read(windows ? .entry : .time)) else { throw bad("时刻无效，请使用 UTCG 或 ISO UTC。") }
            var item = Reference(line:i+1, time:at)
            if map[.revolution] != nil {
                guard let rev = Int(read(.revolution)), (0...999_999_999).contains(rev) else {
                    throw bad("圈次需要非负整数。")
                }
                item.revolution = rev
            }
            if windows {
                guard let end = time.parse(read(.exit)), end > at else { throw bad("结束时间应晚于开始时间。") }
                item.end = end
                if map[.peak] != nil {
                    guard let peak = time.parse(read(.peak)), (at...end).contains(peak) else { throw bad("峰值不在窗口内。") }
                    item.peak = peak
                }
                if map[.duration] != nil, abs(try numeric(.duration) - end.timeIntervalSince(at)) > 0.01 {
                    throw bad("持续时间与起止时间不一致，请核对时间精度。")
                }
            }
            if map[.p(0)] != nil { item.position = try V(numeric(.p(0)),numeric(.p(1)),numeric(.p(2))) }
            if map[.v(0)] != nil { item.velocity = try V(numeric(.v(0)),numeric(.v(1)),numeric(.v(2))) }
            for m in Metric.allCases where map[.metric(m)] != nil {
                let n = try numeric(.metric(m))
                let valid: Bool
                switch m {
                case .range: valid = n > 0
                case .coverage: valid = (0...100).contains(n)
                case .elevation: valid = (-90...90).contains(n)
                case .azimuth: valid = (-360...360).contains(n)
                default: valid = (-180...180).contains(n)
                }
                guard valid else { throw bad("请核对 \(m.rawValue) 的单位或范围。") }
                item.fields[m] = n
            }
            groups[key,default:[]].append(item)
            count += 1
        }
        guard count > 0 else { throw Issue("未找到时刻数据，请核对 UTCG 表头及报告格式。") }
        return try order.map { key in
            let rows = (groups.removeValue(forKey:key) ?? []).sorted { $0.time < $1.time }
            for (a,b) in zip(rows,rows.dropFirst()) where b.time == a.time || b.time < (a.end ?? a.time) {
                throw Issue("第 \(b.line) 行与同一对象的其他时刻重复或窗口重叠，请检查星名、目标和约束。")
            }
            return Report(rows:rows, columns:labels, ignored:ignored, object:key.satellite, site:key.site, supplied:metadata[key] ?? [:])
        }
    }
}
