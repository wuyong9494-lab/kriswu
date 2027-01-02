import Foundation

extension DutySatelliteCatalog {
    static func validInternationalID(_ value: String?) -> String? {
        guard let value, value.utf8.count <= 12, value.range(of:#"^(19[5-9][0-9]|20[0-9]{2})-[0-9]{3}[A-Z]{1,3}$"#,
                                                            options:.regularExpression) != nil else { return nil }
        return value
    }
    static func tleInternationalID(_ line: String) -> String? {
        let id = String(line.dropFirst(9).prefix(8)).trimmingCharacters(in:.whitespaces)
        guard let year = Int(id.prefix(2)), id.count >= 6 else { return nil }
        return validInternationalID(String(year < 57 ? 2000 + year : 1900 + year)+"-"+id.dropFirst(2))
    }
}
extension DutySatelliteCatalog.Entry {
    var series: String {
        let text = name.uppercased()
        if provisional { return "待核对" }
        if text.contains("GAOFEN") { return "高分" }
        if text.contains("KUANFU") || text.contains("KUAN FU") { return "宽幅" }
        if text.contains("SHIPIN") || text.contains("VIDEO") { return "视频" }
        if text.contains("GUANGPU") || text.contains("SPECTR") { return "光谱" }
        return "其他"
    }
    var period: Double { 1440/model.catalogAngles.revs }
    var meanAltitudeKM: Double {
        let scale = period*60/(2*Double.pi)
        return cbrt(398600.8*scale*scale)-6378.135
    }
    var trackName: String { name == "NORAD "+id ? name : name+" · "+id }
    func state(at date: Date, table: DutyPrecision.Table?) -> DutyGlobeOEM.State? {
        guard abs(date.timeIntervalSince(epoch)) <= 604800,
              let pv = try? model.position(at:date) else { return nil }
        return DutyPrecision.Frame.teme.fixed(.init(segment:0,position:pv.position,velocity:pv.velocity),
                                               at:date,table:table)
    }
}

enum DutyJilin {
    typealias Catalog = DutySatelliteCatalog
    typealias Entry = Catalog.Entry
    typealias Point = DutyGlobe.Point
    typealias EOP = DutyPrecision.Table
    typealias V = SIMD3<Double>
    typealias Issue = DutySTK.Issue
    struct Profile: Sendable {
        static let header = "norad,alias,launch_utc,payload"
        let alias: String
        let launch: String
        let payload: String
        static func parse(_ bytes: Data, entries: [Entry]) throws -> [String:Profile] {
            guard bytes.count <= Catalog.maximumBytes,let text = String(data:bytes,encoding:.utf8) else {
                throw Issue("请使用小于 512 KB 的 UTF-8 CSV 文件。")
            }
            let lines = text.drop(while:{ $0 == "\u{feff}" }).split(whereSeparator:\.isNewline)
            guard lines.first.map(String.init) == header, lines.count <= 4097 else { throw Issue("档案表头应为 "+header+"，最多 4096 行。") }
            let ids = Set(entries.map(\.id))
            var profiles = [String:Profile]()
            let format = DateFormatter()
            format.locale = Locale(identifier:"en_US_POSIX")
            format.timeZone = .gmt
            format.dateFormat = "yyyy-MM-dd"
            format.isLenient = false
            for (index,line) in lines.dropFirst().enumerated() {
                let values = line.split(separator:",",omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespaces) }
                guard values.count == 4, values.allSatisfy({ $0.count <= 128 && !$0.contains("\"") }),
                      !values[0].isEmpty, !values[1].isEmpty, profiles[values[0]] == nil else {
                    throw Issue("第 \(index+2) 条档案列数、名称或编号有误，请检查重复项。")
                }
                guard ids.contains(values[0]) else { continue }
                if !values[2].isEmpty {
                    guard let date = format.date(from:values[2]), format.string(from:date) == values[2] else {
                        throw Issue("第 \(index+2) 条档案发射日期无效。")
                    }
                }
                profiles[values[0]] = Profile(alias:values[1],launch:values[2],payload:values[3])
            }
            guard !profiles.isEmpty else { throw Issue("没有与当前目录匹配的 NORAD 编号。") }
            return profiles
        }
    }
    struct Version: Sendable, Identifiable {
        let snapshot: Catalog.Snapshot
        var id: Date { snapshot.received }
        func find(_ id: String) -> Entry? { snapshot.items.first { $0.id == id } }
    }
    static func changes(_ versions: [Version], id: String) -> [Entry] {
        var seen = Set<Date>()
        return versions.sorted { $0.id > $1.id }.compactMap { item in
            guard let entry = item.find(id), seen.insert(entry.epoch).inserted else { return nil }
            return entry
        }
    }
    struct Fix: Sendable, Identifiable {
        let id: String
        let point: Point
        let position: V
        let velocity: V
        let pole: V
        let direction: String
    }
    struct Relative: Sendable, Identifiable {
        let id: String
        let rangeKM: Double
        let changeKMS: Double?
        let planeAngle: Double
    }
    struct Snapshot: Sendable {
        let date: Date
        var fixes: [String:Fix] = [:]
        var groups: [String:Int] = [:]
        var count: Int { Set(groups.values).count }
        func relatives(of id: String) -> [Relative] {
            guard let first = fixes[id] else { return [] }
            var result = [Relative]()
            for other in fixes.values where other.id != id {
                let delta = other.position-first.position, speed = other.velocity-first.velocity
                let range = sqrt((delta*delta).sum())
                let rate: Double? = range > 1e-9 ? (delta*speed).sum()/range : nil
                let cosine = min(1.0,max(-1.0,(first.pole*other.pole).sum()))
                result.append(Relative(id:other.id,rangeKM:range,changeKMS:rate,planeAngle:acos(cosine)*180 / .pi))
            }
            result.sort { a,b in
                if a.rangeKM == b.rangeKM { return a.id < b.id }
                return a.rangeKM < b.rangeKM
            }
            return result
        }
    }

    /// Compare inertial plane normals at one common time, never the RAAN values
    /// from different epochs. Every pair in a cluster is within the displayed tolerance.
    static func snapshot(_ entries: [Entry], at time: Date, table: EOP?) throws -> Snapshot {
        var result = Snapshot(date:time)
        var groups = [[V]]()
        let threshold = cos(2 * Double.pi/180)
        for entry in entries.sorted(by:{ $0.id < $1.id }) {
            try Task.checkCancellation()
            guard let fixed = entry.state(at:time,table:table),let pv = try? entry.model.position(at:time) else { continue }
            let p = pv.position, v = pv.velocity
            let h = V(p.y*v.z-p.z*v.y,p.z*v.x-p.x*v.z,p.x*v.y-p.y*v.x)
            let length = sqrt((h*h).sum())
            guard length > 1e-9 else { continue }
            let pole = h/length
            let geo = DutyGlobeOEM.State.geodetic(fixed.position)
            let dir = abs(fixed.velocity.z) < 1e-5 ? "转向附近" : (fixed.velocity.z > 0 ? "北行" : "南行")
            result.fixes[entry.id] = .init(id:entry.id,point:geo,position:fixed.position,
                                           velocity:fixed.velocity,pole:pole,direction:dir)
            let index = groups.firstIndex { group in group.allSatisfy { ($0*pole).sum() >= threshold } } ?? groups.count
            if index == groups.count { groups.append([]) }
            groups[index].append(pole)
            result.groups[entry.id] = index+1
        }
        return result
    }

    struct Coverage: Sendable {
        struct Cell: Sendable {
            var count = 0
            var first: Date?
            var last: Date?
            var lastStart: Date?
            var totalSpacing = 0.0
            var maximumGap = 0.0
            var meanSpacing: Double? { count > 1 ? totalSpacing/Double(count-1) : nil }
            mutating func observe(_ date: Date, from start: Date, step: Double) {
                if last == date { return }
                if last == nil || date.timeIntervalSince(last!) > step+0.01 {
                    count += 1
                    if let lastStart { totalSpacing += date.timeIntervalSince(lastStart) }
                    maximumGap = max(maximumGap,date.timeIntervalSince(last ?? start))
                    lastStart = date
                }
                if first == nil { first = date }
                last = date
            }
        }
        static let columns = 72, rows = 36
        static func point(_ i: Int) -> Point {
            Point(latitude:87.5-Double(i/columns)*5,longitude:Double(i%columns)*5-177.5)
        }
        let begin: Date
        let end: Date
        let step: Double
        let angle: Double
        let members: [String]
        let cells: [Cell]
        var covered: Int { cells.filter { $0.count > 0 }.count }
        var weighted: Double {
            var all = 0.0, hit = 0.0
            for i in cells.indices {
                let w = cos(Self.point(i).latitude*DutyGlobe.radians)
                all += w
                if cells[i].count > 0 { hit += w }
            }
            return 100 * hit/all
        }
        var table: DutyOrbitExchange.Sheet {
            let n = DutyOrbitExchange.n
            let rows = cells.enumerated().map { pair -> [String] in
                let c = pair.element, p = Coverage.point(pair.offset)
                return [n(p.latitude),n(p.longitude),String(c.count),n(c.meanSpacing),n(c.maximumGap),
                        c.first.map(DutySTK.stamp) ?? "",c.last.map(DutySTK.stamp) ?? "",
                        DutySTK.stamp(begin),DutySTK.stamp(end),n(step),n(angle)]
            }
            return .init(name:"网格估算",headers:["纬度","经度","连续可见段数","平均重访 s","最长空档 s","首次 UTC","末次 UTC",
                                                   "起始 UTC","截止 UTC","采样秒","最大离轴 °"],rows:rows)
        }
    }
    /// A sample is accepted only if the grid centre is above the local horizon
    /// and the line of sight is inside the analyst's off-nadir limit. Bounds only
    /// prune far-away latitude bands. The actual test uses WGS84 positions.
    static func heatmap(_ entries: [Entry],start: Date,hours: Int,angle: Double,step: Int,table: EOP?) throws -> Coverage {
        guard (1...256).contains(entries.count),Set(entries.map(\.id)).count == entries.count,
              [1,3,6,12,24].contains(hours), [15,30,60,120].contains(step), (0...90).contains(angle),
              entries.allSatisfy({ $0.eligible(start) }) else { throw Issue("请选取 1 至 256 颗有效卫星并核对时段、采样和离轴角。") }
        let total = hours*3600, finish = start.addingTimeInterval(Double(total))
        try table?.verify(from:start,to:finish)
        typealias C = Coverage
        let points = (0..<(C.rows*C.columns)).map(C.point)
        let xyz = points.map(\.ecef)
        let normals = points.map { V($0.normal.z,$0.normal.x,$0.normal.y) }
        var cells = Array(repeating:C.Cell(),count:points.count)
        let cosine = cos(angle * DutyGlobe.radians)
        // Longitude range for each 5° latitude bin is bounded by the spherical
        // horizon plus 1° to allow for flattening. This avoids a full raster pass per satellite.
        let sinLat = (0..<C.rows).map { sin(points[$0*C.columns].latitude*DutyGlobe.radians) }
        let cosLat = (0..<C.rows).map { cos(points[$0*C.columns].latitude*DutyGlobe.radians) }
        for seconds in stride(from:0,through:total,by:step) {
            try Task.checkCancellation()
            let date = start.addingTimeInterval(Double(seconds))
            for sat in entries {
                guard let state = sat.state(at:date,table:table) else { throw Issue("轨道无法覆盖选定时刻，请检查根数或地球定向表。") }
                let pt = DutyGlobeOEM.State.geodetic(state.position)
                let axis = V(pt.normal.z,pt.normal.x,pt.normal.y)
                let r = sqrt((state.position*state.position).sum())
                guard r > 6356 else { throw Issue("轨道高度无效。") }
                let horizon = acos(6356/r)+DutyGlobe.radians
                let cap = cos(horizon)
                let row0 = max(0,Int(floor((87.5-pt.latitude-horizon/DutyGlobe.radians)/5)))
                let row1 = min(C.rows-1,Int(ceil((87.5-pt.latitude+horizon/DutyGlobe.radians)/5)))
                let y = sin(pt.latitude*DutyGlobe.radians)
                let x = cos(pt.latitude*DutyGlobe.radians)
                let col0 = Int(((pt.longitude+177.5)/5).rounded())
                guard row1 >= row0 else { continue }
                for row in row0...row1 {
                    let cut = (cap-sinLat[row]*y)/max(1e-15,cosLat[row]*x)
                    if cut > 1 { continue }
                    let span = min(36,Int(ceil(acos(max(-1,cut))/DutyGlobe.radians/5))+1)
                    for index in (-span)...min(span,35) {
                        let col = (col0+index+C.columns)%C.columns
                        let i = row*C.columns+col
                        if cells[i].last == date { continue }
                        let ray = state.position-xyz[i]
                        guard (ray*normals[i]).sum() > 0 else { continue }
                        let slant = sqrt((ray*ray).sum())
                        if (ray*axis).sum() + 1e-9 >= cosine*slant { cells[i].observe(date,from:start,step:Double(step)) }
                    }
                }
            }
        }
        for i in cells.indices {
            let tail = finish.timeIntervalSince(cells[i].last ?? start)
            cells[i].maximumGap = max(cells[i].maximumGap,tail)
        }
        return Coverage(begin:start,end:finish,step:Double(step),angle:angle,members:entries.map(\.id),cells:cells)
    }
}
