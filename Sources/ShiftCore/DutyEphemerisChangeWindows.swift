import Foundation

/// The caller must supply the same target coordinates and a common time span.
/// Overlap is stronger evidence than proximity. Never reuse a window or flatten
/// an unresolved split into a single apparent time shift.
enum DutyWindowChange {
    struct Window: Codable, Equatable, Sendable {
        let track, target: String
        let start, peak, end: Date
        let roll: Double?
        let clippedStart, clippedEnd: Bool

        init(track: String, target: String, start: Date, peak: Date, end: Date,
             roll: Double? = nil, clippedStart: Bool = false, clippedEnd: Bool = false) {
            self.track = track
            self.target = target
            self.start = start
            self.peak = peak
            self.end = end
            self.roll = roll
            self.clippedStart = clippedStart
            self.clippedEnd = clippedEnd
        }

        init(_ candidate: DutyImaging.Candidate) {
            let w = candidate.window
            self.init(track:w.track, target:w.station.name, start:w.start, peak:candidate.best.instant, end:w.end,
                      roll:candidate.best.roll, clippedStart:w.clippedStart, clippedEnd:w.clippedEnd)
        }

        init(_ pass: DutyGlobeAccess.Window) {
            self.init(track:pass.track, target:pass.station.name, start:pass.start, peak:pass.peak, end:pass.end,
                      clippedStart:pass.clippedStart, clippedEnd:pass.clippedEnd)
        }

        fileprivate var clipped: Bool { clippedStart || clippedEnd }
    }

    enum Kind: String, CaseIterable, Sendable {
        case matched = "对应", added = "新增", removed = "消失"
        case split = "拆分", merged = "合并", ambiguous = "待复核"
    }
    struct Event: Identifiable, Sendable {
        let id: Int
        let kind: Kind
        let old, new: [Window]

        var clipped: Bool { old.contains(where:\.clipped) || new.contains(where:\.clipped) }
        var nearbyOnly: Bool {
            guard kind == .matched, let a = old.first, let b = new.first else { return false }
            return a.end <= b.start || b.end <= a.start
        }
        var startDelta: Double? {
            guard kind == .matched, let a = old.first, let b = new.first,
                  !a.clippedStart, !b.clippedStart else { return nil }
            return b.start.timeIntervalSince(a.start)
        }
        var endDelta: Double? {
            guard kind == .matched, let a = old.first, let b = new.first,
                  !a.clippedEnd, !b.clippedEnd else { return nil }
            return b.end.timeIntervalSince(a.end)
        }
        var peakDelta: Double? {
            guard kind == .matched, !clipped, let a = old.first, let b = new.first else { return nil }
            return b.peak.timeIntervalSince(a.peak)
        }
        var rollDelta: Double? {
            guard kind == .matched, !clipped, let a = old.first?.roll, let b = new.first?.roll else { return nil }
            return b - a
        }
    }

    private struct Key: Hashable {
        let satellite, target: String
        init(_ w: Window) {
            let label = w.track.trimmingCharacters(in:.whitespacesAndNewlines)
            satellite = DutySTKBatch.catalogID(label).map(DutySTKBatch.decimalID) ?? label.uppercased()
            target = w.target.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        }
    }

    static func compare(old: [Window], new: [Window], interval: ClosedRange<Date>,
                        maximumShift: TimeInterval = 120) throws -> [Event] {
        guard interval.lowerBound.timeIntervalSince1970.isFinite, interval.upperBound.timeIntervalSince1970.isFinite,
              interval.lowerBound < interval.upperBound, maximumShift.isFinite, maximumShift >= 0,
              old.count + new.count <= 80_000 else { throw DutySTK.Issue("请检查对比时段、匹配容差及窗口数量。") }
        func group(_ windows: [Window]) throws -> [Key:[Window]] {
            var buckets = [Key:[Window]]()
            for (i,w) in windows.enumerated() {
                if i % 128 == 0 { try Task.checkCancellation() }
                let k = Key(w)
                guard !k.satellite.isEmpty, !k.target.isEmpty, w.start < w.end,
                      interval.contains(w.start), interval.contains(w.end), (w.start...w.end).contains(w.peak),
                      w.roll.map({ $0.isFinite && abs($0) <= 180 }) ?? true else {
                    throw DutySTK.Issue("存在无效窗口或窗口超出共同分析时段，请核对对象和时间。")
                }
                buckets[k, default:[]].append(w)
            }
            return buckets
        }
        let a = try group(old), b = try group(new)
        var result = [Event]()
        for key in Set(a.keys).union(b.keys).sorted(by:{
            if $0.satellite == $1.satellite { return $0.target < $1.target }
            return $0.satellite < $1.satellite
        }) {
            try Task.checkCancellation()
            let lhs = (a[key] ?? []).sorted { $0.start < $1.start }
            let rhs = (b[key] ?? []).sorted { $0.start < $1.start }
            // A duplicated identity or an overlap within either series makes
            // this pair of objects unsafe to reconcile automatically.
            if [lhs,rhs].contains(where:{ list in zip(list,list.dropFirst()).contains { $0.end > $1.start } }) {
                result.append(Event(id:result.count,kind:.ambiguous,old:lhs,new:rhs))
            } else {
                try merge(lhs,rhs,maximumShift,&result)
            }
        }
        return result
    }

    /// Ordered sweep over disjoint windows. Accumulate separated rows until
    /// the next overlapping component. Fallback matches cannot cross it.
    private static func merge(_ a:[Window], _ b:[Window], _ shift:Double, _ result:inout [Event]) throws {
        var i = 0, j = 0, oldTail = 0, newTail = 0
        while i < a.count, j < b.count {
            try Task.checkCancellation()
            if a[i].end <= b[j].start { i += 1; continue }
            if b[j].end <= a[i].start { j += 1; continue }
            try nearby(a[oldTail..<i],b[newTail..<j],shift,&result)
            let first = i, second = j
            i += 1; j += 1
            while true {
                if i < a.count, a[i].start < b[j-1].end { i += 1 }
                else if j < b.count, b[j].start < a[i-1].end { j += 1 }
                else { break }
            }
            let kind: Kind
            switch (i-first,j-second) {
            case (1,1): kind = .matched
            case (1,_): kind = .split
            case (_,1): kind = .merged
            default: kind = .ambiguous
            }
            result.append(Event(id:result.count,kind:kind,old:Array(a[first..<i]),new:Array(b[second..<j])))
            oldTail = i; newTail = j
        }
        try nearby(a[oldTail...],b[newTail...],shift,&result)
    }

    /// Only a unique isolated candidate on each side qualifies for a peak-only
    /// match. If there is more than one explanation leave the whole set open.
    private static func nearby(_ a:ArraySlice<Window>, _ b:ArraySlice<Window>, _ shift:Double,
                               _ result:inout [Event]) throws {
        var i = a.startIndex, j = b.startIndex
        while i < a.endIndex || j < b.endIndex {
            try Task.checkCancellation()
            if j == b.endIndex || (i < a.endIndex && b[j].peak.timeIntervalSince(a[i].peak) > shift) {
                result.append(Event(id:result.count,kind:.removed,old:[a[i]],new:[]))
                i += 1
            } else if i == a.endIndex || a[i].peak.timeIntervalSince(b[j].peak) > shift {
                result.append(Event(id:result.count,kind:.added,old:[],new:[b[j]]))
                j += 1
            } else {
                let first = i, second = j
                i += 1; j += 1
                while true {
                    if i < a.endIndex, a[i].peak.timeIntervalSince(b[j-1].peak) <= shift { i += 1 }
                    else if j < b.endIndex, b[j].peak.timeIntervalSince(a[i-1].peak) <= shift { j += 1 }
                    else { break }
                }
                let single = i == first+1 && j == second+1
                let kind:Kind = single && !a[first].clipped && !b[second].clipped ? .matched : .ambiguous
                result.append(Event(id:result.count,kind:kind,old:Array(a[first..<i]),new:Array(b[second..<j])))
            }
        }
    }
}
