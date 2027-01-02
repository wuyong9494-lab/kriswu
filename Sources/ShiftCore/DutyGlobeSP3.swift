import Foundation

/// High-cadence SP3-c/d terrestrial ephemerides. Clock offsets are not spatial
/// coordinates. Keep identities, breaks and velocity provenance intact.
enum DutyGlobeSP3 {
    private typealias Problem = DutyGlobeCSV.Problem
    private typealias V = SIMD3<Double>
    private typealias State = DutyGlobeOEM.State
    private struct Node {
        let epoch: Date
        let p: V
        var v: V?
        let segment: Int
    }

    static func parse(_ input: [Substring], orientation: DutyPrecision.Table?) throws -> DutyGlobe.Dataset {
        let lines = input.filter { !$0.isEmpty }
        guard let header = lines.first, header.utf8.count < 256,
              ["#cP","#cV","#dP","#dV"].contains(String(header.prefix(3))),
              lines.count <= DutyGlobeCSV.maxRows, lines.last?.trimmingCharacters(in:.whitespaces) == "EOF"
        else { throw Problem("SP3 需使用 c 或 d 版完整文本，最多 60,000 行。") }
        let velocity = header.prefix(3).last == "V"
        let fields = header.split(separator:" ")
        guard fields.count >= 9, let expected = Int(fields[6]), expected >= 2,
              ["ITRF","ITR93","ITR97","ITR00","ITR05","ITR08","ITR14","ITR20","IGS00","IGS05","IGS08","IGb08","IGS14","IGb14","IGS20","IGb20","WGS84"].contains(String(fields[8]))
        else { throw Problem("请核对 SP3 历元数和 ITRF、IGS 或 WGS84 地固参考系。") }
        guard let timing = lines.prefix(128).first(where:{ $0.hasPrefix("%c ") })?.split(separator:" "),
              timing.count > 3, ["UTC","GPS"].contains(String(timing[3])) else {
            throw Problem("SP3 需要明确的 UTC 或 GPS 时间系统。")
        }
        let gps = timing[3] == "GPS"
        guard let line = lines.dropFirst().first, line.hasPrefix("## "),
              let cadence = line.split(separator:" ").dropFirst(3).first.flatMap({Double($0)}),
              cadence >= 0.01, cadence <= 300 else { throw Problem("请提供采样间隔不超过 300 秒的 SP3 星历。") }
        var parser = DutyGlobeCSV.UTCParser()
        var count = 0, tracks = [String:[Node]](), epoch: Date?
        var reported = Set<String>()
        var previousOffset: Int?
        for (index,row) in lines.enumerated() {
            if index.isMultiple(of:128) { try Task.checkCancellation() }
            let invalid = Problem("请核对 SP3 历元、卫星编号及位置速度记录。",line:index+1)
            guard row.utf8.count <= 512 else { throw invalid }
            if row.first == "*" {
                let stamp = row.split(separator:" ")
                guard stamp.count == 7, let y = Int(stamp[1]), (1980...2199).contains(y),
                      let m = Int(stamp[2]), (1...12).contains(m),
                      let d = Int(stamp[3]), (1...31).contains(d),
                      let h = Int(stamp[4]), (0...23).contains(h),
                      let min = Int(stamp[5]), (0...59).contains(min),
                      let sec = Double(stamp[6]), sec >= 0, sec < 60,
                      let zero = parser.date(String(format:"%04d-%02d-%02dT%02d:%02d:00Z",y,m,d,h,min))
                else { throw invalid }
                let value = zero.addingTimeInterval(sec)
                let offset = try DutyPrecision.Table.sp3Offset(at:value,gps:gps,orientation:orientation)
                if let previousOffset, previousOffset != offset {
                    throw Problem("SP3 跨越闰秒，请在闰秒前后分文件导入。")
                }
                previousOffset = offset
                let date = value.addingTimeInterval(gps ? -Double(offset-19) : 0)
                if let epoch {
                    guard !reported.isEmpty, abs(date.timeIntervalSince(epoch)-cadence) < 0.00001 else { throw invalid }
                }
                count += 1
                epoch = date
                reported.removeAll(keepingCapacity:true)
                continue
            }
            guard row.first == "P" || row.first == "V" else {
                if epoch != nil && !row.hasPrefix("EP") && !row.hasPrefix("EV") && !row.hasPrefix("EOF") {
                    throw invalid
                }
                continue
            }
            let bytes = Array(row.utf8)
            guard let epoch, bytes.count >= 46, bytes.allSatisfy({ $0 < 128 }) else { throw invalid }
            func field(_ start: Int,_ width: Int) -> String {
                String(decoding:bytes[start..<(start+width)],as:UTF8.self).trimmingCharacters(in:.whitespaces)
            }
            let id = field(1,3)
            guard id.count == 3,id.allSatisfy({ $0.isLetter || $0.isNumber }),
                  let x = Double(field(4,14)),let y = Double(field(18,14)),let z = Double(field(32,14)),
                  x.isFinite,y.isFinite,z.isFinite else { throw invalid }
            let vec = V(x,y,z)
            if row.first == "V" {
                guard velocity, reported.contains(id) else { throw invalid }
                if vec == .zero && tracks[id]?.last?.epoch != epoch { continue }
                guard var tail = tracks[id]?.last, tail.epoch == epoch, tail.v == nil,
                      norm(vec) < 200_000, vec != .zero else { throw invalid }
                tail.v = vec * 0.0001 // decimetres/second -> km/s
                tracks[id]?.removeLast()
                tracks[id]?.append(tail)
                continue
            }
            guard reported.insert(id).inserted,reported.count <= 64 else { throw invalid }
            if vec == .zero { continue } // missing orbit, leave a discontinuity
            let alt = State.geodetic(vec).altitude
            guard (80...50_000).contains(alt), tracks[id] != nil || tracks.count < 64 else { throw invalid }
            var segment = 0
            if let last = tracks[id]?.last {
                let maneuver = bytes.count >= 79 && bytes[78] == 77
                let gap = epoch.timeIntervalSince(last.epoch)
                segment = last.segment + (maneuver || abs(gap-cadence) > 0.00001 ? 1 : 0)
                if segment == last.segment && norm(vec-last.p) > 20 * gap { throw invalid }
            }
            tracks[id,default:[]].append(Node(epoch:epoch,p:vec,segment:segment))
        }
        guard !reported.isEmpty, count == expected, !tracks.isEmpty else { throw Problem("SP3 不完整或没有可用位置。") }
        var output = [DutyGlobe.Track]()
        for id in tracks.keys.sorted() {
            guard let points = tracks[id],points.count > 1 else { throw Problem("SP3 每颗卫星至少需要两个有效时刻。") }
            var samples = [DutyGlobe.Sample]()
            for i in points.indices {
                if i.isMultiple(of:128) { try Task.checkCancellation() }
                let point = points[i]
                guard let v = velocity ? point.v : derivative(points,i), norm(v) < 20 else {
                    throw Problem("SP3 缺速度或连续位置不足。P 型每段至少需要三个历元。")
                }
                let state = State(segment:point.segment,position:point.p,velocity:v)
                if let previous = samples.last, let old = previous.state, old.segment == point.segment,
                   !old.clearsEarth(to:state,span:point.epoch.timeIntervalSince(previous.date)) {
                    throw Problem("SP3 插值轨迹可能穿过地球。")
                }
                samples.append(.init(date:point.epoch,point:State.geodetic(point.p),state:state))
            }
            let info = DutyPrecision.Info(label:"SP3 · " + String(timing[3]),epoch:points.first?.epoch,
                frame:String(fields[8]),earthOrientation:"地固坐标 · 无需旋转",
                method:velocity ? "原始位置速度 · 三次 Hermite" : "位置差分估速 · 三次 Hermite",
                notes:velocity ? [] : ["速度由同段最多五点位置估计，非文件实测速度。"])
            output.append(.init(name:id,samples:samples,precision:info))
        }
        return .init(tracks:output,stations:[])
    }

    private static func norm(_ v: V) -> Double { hypot(hypot(v.x,v.y),v.z) }

    /// Differentiate a local Lagrange stencil. Do not cross an orbit maneuver.
    private static func derivative(_ points:[Node], _ i:Int) -> V? {
        var lo = i, hi = i
        while hi-lo < 4 {
            let left = lo > 0 && points[lo-1].segment == points[i].segment
            let right = hi+1 < points.count && points[hi+1].segment == points[i].segment
            if left && (!right || i-lo <= hi-i) { lo -= 1 }
            else if right { hi += 1 }
            else { break }
        }
        guard hi-lo >= 2 else { return nil }
        var v = V.zero
        for j in lo...hi where j != i {
            var weight = 1/points[j].epoch.timeIntervalSince(points[i].epoch)
            for k in lo...hi where k != i && k != j {
                weight *= points[i].epoch.timeIntervalSince(points[k].epoch) / points[j].epoch.timeIntervalSince(points[k].epoch)
            }
            v += (points[j].p-points[i].p)*weight
        }
        return v
    }
}
