import Foundation

/// An orbit-to-orbit comparison. Neither catalog is a truth reference. The
/// same UTC and transforming conventions are used for both propagations.
enum DutyEphemerisChange {
    typealias Catalog = DutySatelliteCatalog
    typealias Entry = Catalog.Entry
    typealias Windows = DutyWindowChange
    typealias Track = DutyGlobe.Track
    typealias V = SIMD3<Double>
    typealias EOP = DutyPrecision.Table
    typealias Issue = DutySTK.Issue

    struct Observation: Sendable {
        let site: DutyGlobe.Station
        let minimum: Double
        let imaging: DutyImaging.Limits?
    }

    struct Sample: Sendable, Identifiable {
        let date: Date
        let radial, along, normal: Double
        var id: Date { date }
        var distance: Double { hypot(hypot(radial,along),normal) }
    }

    enum Status: String, Sendable {
        case computed = "已对比", onlyOld = "仅 A 有", onlyNew = "仅 B 有"
        case conflict = "标识冲突", outside = "超出历元", invalid = "无法推算"
    }

    struct Change: Identifiable, Sendable {
        let id: String
        let old, new: Entry?
        let status: Status
        var samples: [Sample] = []
        var access: [Windows.Event]?
        var imaging: [Windows.Event]?
        var note: String?
        var name: String { new?.display ?? old?.display ?? id }
        var maximum: Sample? { samples.max { $0.distance < $1.distance } }
        // Preserve the sign of the largest absolute shift. A clipped or
        // merely adjacent event is not evidence of a trustworthy time shift.
        private func largestShift(_ events:[Windows.Event]?,_ field:KeyPath<Windows.Event,Double?>) -> Double? {
            events?.filter { !$0.nearbyOnly && !$0.clipped && $0.kind == .matched }
                .compactMap { $0[keyPath:field] }.max { abs($0) < abs($1) }
        }
        var accessShift: Double? { largestShift(access,\.peakDelta) }
        var imagingShift: Double? { largestShift(imaging,\.peakDelta) }
        var rollShift: Double? { largestShift(imaging,\.rollDelta) }
        var rms: Double? {
            guard !samples.isEmpty else { return nil }
            return sqrt(samples.reduce(0.0) { $0 + $1.distance*$1.distance } / Double(samples.count))
        }
        var ageDifference: TimeInterval? {
            guard let old, let new else { return nil }
            return new.epoch.timeIntervalSince(old.epoch)
        }
        var needsReview: Bool {
            if status != .computed || note != nil { return true }
            return [access,imaging].compactMap { $0 }.contains { events in
                events.contains { $0.clipped || $0.kind == .ambiguous || $0.nearbyOnly }
            }
        }
    }

    struct Report: Sendable {
        let range: ClosedRange<Date>
        let reference, candidate: String
        let observation: Observation?
        let earth: String
        let rows: [Change]
        let rejectedA, rejectedB: Int
        var computed: Int { rows.filter { $0.status == .computed }.count }
        var needsReview: Int { rows.filter(\.needsReview).count }
    }

    static func key(_ id: String) -> String {
        DutySTKBatch.decimalID(DutySTKBatch.catalogID(id) ?? id)
    }

    private static func grouped(_ snapshot: Catalog.Snapshot) -> [String:[Entry]] {
        Dictionary(grouping:snapshot.items) { key($0.id) }
    }

    /// Valid start range for all matched satellites under the ±7 day policy.
    /// Missing satellites are listed separately and do not shrink that range.
    static func starts(old: Catalog.Snapshot,new: Catalog.Snapshot,selection: Set<String>,
                       hours: Int,table: EOP?) -> ClosedRange<Date>? {
        let a = grouped(old), b = grouped(new)
        let selected = Set(selection.map(key))
        var low: Date?, high: Date?
        for (id,pair) in a {
            guard pair.count == 1, let first = pair.first, let others = b[id],
                  others.count == 1, let second = others.first, selected.isEmpty || selected.contains(id) else { continue }
            let l = max(first.epoch,second.epoch).addingTimeInterval(-604800)
            let r = min(first.epoch,second.epoch).addingTimeInterval(604800)
            low = max(low ?? l,l)
            high = min(high ?? r,r)
        }
        guard let low,let high,(1...24).contains(hours) else { return nil }
        let left = max(table?.first ?? low,low)
        let right = min(table?.last ?? high,high).addingTimeInterval(-Double(hours)*3600)
        return right >= left ? left...right : nil
    }

    static func compare(old: Catalog.Snapshot, new: Catalog.Snapshot, reference: String, candidate: String,
                        selection: Set<String> = [], start:Date, hours:Int = 24, table:EOP? = nil,
                        observation: Observation? = nil) throws -> Report {
        try Task.checkCancellation()
        guard abs(start.timeIntervalSince1970) < 32_000_000_000, (1...24).contains(hours) else {
            throw Issue("请选取 1 至 24 小时的共同分析时段。")
        }
        let interval = start...start.addingTimeInterval(Double(hours)*3600)
        try table?.verify(from:interval.lowerBound,to:interval.upperBound)
        if let observation {
            let p = observation.site.point
            guard !observation.site.name.isEmpty, (-90...90).contains(p.latitude),
                  (-180...180).contains(p.longitude), (-0.5...10).contains(p.altitude),
                  (0...90).contains(observation.minimum) else { throw Issue("请检查目标经纬度、椭球高和最低仰角。") }
            try observation.imaging?.validate()
        }
        let a = grouped(old), b = grouped(new)
        let ids = selection.isEmpty ? Set(a.keys).union(b.keys) : Set(selection.map(key))
        guard (1...256).contains(ids.count) else { throw Issue("一次最多核对 256 颗卫星，请在目录勾选要对比的卫星。") }
        var changes = [Change]()
        for id in ids.sorted() {
            try Task.checkCancellation()
            let left = a[id] ?? [], right = b[id] ?? []
            let first = left.first, second = right.first
            if left.count > 1 || right.count > 1 {
                changes.append(.init(id:id,old:first,new:second,status:.conflict,note:"同一目录有重复别名。"))
                continue
            }
            guard let first, let second else {
                let status:Status = first != nil ? .onlyOld : second != nil ? .onlyNew : .invalid
                changes.append(.init(id:id,old:first,new:second,status:status))
                continue
            }
            if let one = first.internationalID, let two = second.internationalID, one != two {
                changes.append(.init(id:id,old:first,new:second,status:.conflict,note:"国际编号不一致，请核对两期根数。"))
                continue
            }
            guard [first,second].allSatisfy({ entry in
                interval.lowerBound.timeIntervalSince(entry.epoch) >= -604800 &&
                interval.upperBound.timeIntervalSince(entry.epoch) <= 604800
            }) else {
                changes.append(.init(id:id,old:first,new:second,status:.outside,note:"请将时段调整至两份根数各自历元前后 7 天的交集内。"))
                continue
            }
            do {
                let values = try trend(first,second,start,hours)
                var item = Change(id:id,old:first,new:second,status:.computed,samples:values)
                if let observation {
                    do {
                        let lhs = try propagated(first,id,interval,table)
                        let rhs = try propagated(second,id,interval,table)
                        let site = observation.site
                        let oldPass = try visible(lhs,site,interval,observation.minimum)
                        let newPass = try visible(rhs,site,interval,observation.minimum)
                        item.access = try Windows.compare(old:oldPass,new:newPass,interval:interval)
                        if let limits = observation.imaging {
                            let firstResults = try imaging(lhs,site,interval,limits)
                            let secondResults = try imaging(rhs,site,interval,limits)
                            item.imaging = try Windows.compare(old:firstResults,new:secondResults,interval:interval)
                        }
                    } catch is CancellationError { throw CancellationError() }
                    catch { item.note = error.localizedDescription }
                }
                changes.append(item)
            } catch is CancellationError { throw CancellationError() }
            catch {
                changes.append(.init(id:id,old:first,new:second,status:.invalid,note:error.localizedDescription))
            }
        }
        return Report(range:interval,reference:reference,candidate:candidate,observation:observation,
                      earth:DutyPrecision.Frame.teme.description(table),rows:changes,
                      rejectedA:old.rejected,rejectedB:new.rejected)
    }

    private static func propagated(_ entry:Entry, _ id:String, _ interval:ClosedRange<Date>, _ table:EOP?) throws -> Track {
        let state: @Sendable (Date) -> DutyGlobeOEM.State? = { entry.state(at:$0,table:table) }
        var samples = [DutyGlobe.Sample]()
        let minutes = Int((interval.upperBound.timeIntervalSince(interval.lowerBound)/60).rounded())
        for i in 0...minutes {
            if i % 32 == 0 { try Task.checkCancellation() }
            let d = i == minutes ? interval.upperBound : interval.lowerBound.addingTimeInterval(Double(i)*60)
            guard let pv = state(d) else { throw Catalog.Issue.unavailable }
            let p = DutyGlobeOEM.State.geodetic(pv.position)
            guard (80...50_000).contains(p.altitude),p.latitude.isFinite,p.longitude.isFinite else { throw Catalog.Issue.unavailable }
            samples.append(.init(date:d,point:p,state:pv))
        }
        return Track(name:"NORAD "+id,samples:samples,directState:state)
    }

    private static func visible(_ track:Track,_ site:DutyGlobe.Station,_ range:ClosedRange<Date>,
                                _ minimum:Double) throws -> [Windows.Window] {
        let report = try DutyGlobeAccess.solve(tracks:[track],stations:[site],interval:range,minimum:minimum)
        guard report.partial.isEmpty,report.unavailable.isEmpty else { throw Issue("轨道覆盖不足，过境变化未判定。") }
        return report.windows.map(Windows.Window.init)
    }

    private static func imaging(_ track:Track,_ site:DutyGlobe.Station,_ range:ClosedRange<Date>,
                                _ limits:DutyImaging.Limits) throws -> [Windows.Window] {
        let report = try DutyImaging.solve(tracks:[track],targets:[site],interval:range,limits:limits)
        guard report.partial.isEmpty,report.missing.isEmpty,report.indeterminate == 0 else {
            throw Issue("存在缺测或无法判定的窗口，成像变化未判定。")
        }
        return report.candidates.map(Windows.Window.init)
    }

    private static func cross(_ a:V,_ b:V) -> V {
        V(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
    }

    /// TEME-to-TEME at common UTC. R points outward, N follows A's moment
    /// vector, T = N x R. Rotating-frame velocity is never used as inertial.
    static func components(position:V,velocity:V,other:V,date: Date) throws -> Sample {
        let h = cross(position,velocity)
        let r = sqrt((position*position).sum()), m = sqrt((h*h).sum())
        guard r.isFinite, m.isFinite, r > 0, m > 0 else { throw Issue("轨道方向不明确。") }
        let radial = position/r, normal = h/m, along = cross(normal,radial)
        let delta = (other-position)*1000
        let sample = Sample(date:date,radial:(delta*radial).sum(),along:(delta*along).sum(),normal:(delta*normal).sum())
        guard sample.distance.isFinite else { throw Catalog.Issue.unavailable }
        return sample
    }

    private static func trend(_ first:Entry,_ second:Entry,_ start:Date,_ hours:Int) throws -> [Sample] {
        var result = [Sample]()
        result.reserveCapacity(60*hours+1)
        for t in 0...(60*hours) {
            if t % 32 == 0 { try Task.checkCancellation() }
            let date = start.addingTimeInterval(Double(t)*60)
            let one = try first.model.position(at:date)
            let two = try second.model.position(at:date)
            for pv in [one,two] {
                let h = DutyGlobeOEM.State.geodetic(pv.position).altitude
                guard (80...50_000).contains(h) else { throw Catalog.Issue.unavailable }
            }
            result.append(try components(position:one.position,velocity:one.velocity,other:two.position,date:date))
        }
        return result
    }
}
