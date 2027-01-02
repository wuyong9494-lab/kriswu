import Foundation

extension DutyImagingCoverage {
    struct Selection: Sendable {
        let rows: [Int]
        let exact: Bool
        let percent: Double
    }

    /// Each disjoint area interval is associated with a bitmask of scenes that
    /// cover it. Find a smallest set hitting every nonempty interval, not just
    /// the target's centre. No scheduling feasibility is asserted.
    static func select(indices: [Int], partitions: [UInt64: Double], chronological: [Double],
                       highDensity: Bool, percent: Double) throws -> Selection? {
        guard percent > 0 else { return nil }
        let first = chronological.indices.filter { chronological[$0] > 0 }.map { indices[$0] }
        guard !partitions.isEmpty, indices.count <= 64 else {
            return Selection(rows:first, exact:false,percent:percent)
        }
        let parts = partitions.keys.sorted { a,b in
            let l = a.nonzeroBitCount, r = b.nonzeroBitCount
            return l == r ? a < b : l < r
        }
        // Area-weighted greedy upper bound, then remove redundant selections.
        var best: UInt64 = 0
        while true {
            try Task.checkCancellation()
            var gain = [Double](repeating:0,count:indices.count)
            for set in parts where set & best == 0 {
                let area = partitions[set]!
                var bits = set
                while bits != 0 {
                    gain[bits.trailingZeroBitCount] += area
                    bits &= bits-1
                }
            }
            guard let maxIndex = gain.indices.max(by:{ gain[$0] < gain[$1] }), gain[maxIndex] > 0 else { break }
            best |= UInt64(1) << maxIndex
        }
        for i in indices.indices.reversed() where best & (UInt64(1) << i) != 0 {
            let reduced = best ^ (UInt64(1) << i)
            if parts.allSatisfy({ $0 & reduced != 0 }) { best = reduced }
        }
        // Most constrained uncovered set first. If the bounded search cannot
        // prove optimality, keep the best known *complete* subset and label it.
        var budget = 650_000
        var visited = Set<UInt64>()
        func search(_ used: UInt64) {
            guard budget > 0, !Task.isCancelled, used.nonzeroBitCount < best.nonzeroBitCount else { return }
            guard visited.count < 30_000 else { budget = 0; return }
            guard visited.insert(used).inserted else { return }
            var picked: UInt64 = 0
            for set in parts {
                budget -= 1
                if budget <= 0 { return }
                if set & used == 0 { picked = set; break }
            }
            if picked == 0 { best = used; return }
            while picked != 0 && budget > 0 {
                let index = picked.trailingZeroBitCount
                picked &= picked-1
                search(used | (UInt64(1) << index))
            }
        }
        if !highDensity { search(0) }
        try Task.checkCancellation()
        let chosen = indices.indices.filter { best & (UInt64(1) << $0) != 0 }.map { indices[$0] }
        let exact = !highDensity && budget > 0
        return Selection(rows:!exact && first.count < chosen.count ? first : chosen, exact:exact, percent:percent)
    }

    /// Horizontal swath cut in the same projection as the numerical report.
    struct Slice: Sendable {
        let left, right: Double
        let count: Int
        let highlight: Bool
    }
    func slice(at y: Double, through last: Int, track: String?, scene: Int?) -> [Slice] {
        var events = [(x:Double,index:Int)]()
        func add(_ polygon:[XY], _ index:Int) {
            guard var a = polygon.last else { return }
            for b in polygon {
                if (a.y > y) != (b.y > y) {
                    events.append((a.x + (y-a.y)/(b.y-a.y)*(b.x-a.x),index))
                }
                a = b
            }
        }
        add(outline,-1)
        for i in footprints.indices where i <= last { add(footprints[i],i) }
        events.sort { $0.x < $1.x }
        var active = Set<Int>()
        var highlighted = Set<Int>()
        var inside = false, previous = 0.0
        var result = [Slice]()
        for (x,i) in events {
            if inside && x > previous {
                result.append(.init(left:previous,right:x,count:active.count,highlight:!highlighted.isEmpty))
            }
            if i < 0 { inside.toggle() }
            else if active.remove(i) != nil { highlighted.remove(i) }
            else {
                active.insert(i)
                if track == trackNames[i] || scene == i { highlighted.insert(i) }
            }
            previous = x
        }
        return result
    }

    func hits(at q: XY) -> [Int]? {
        func contains(_ polygon: [XY]) -> Bool {
            guard var a = polygon.last else { return false }
            var inside = false
            for b in polygon {
                if (a.y > q.y) != (b.y > q.y) {
                    let x = a.x + (q.y-a.y)/(b.y-a.y)*(b.x-a.x)
                    if x > q.x { inside.toggle() }
                }
                a = b
            }
            return inside
        }
        guard contains(outline) else { return nil }
        return footprints.indices.filter { contains(footprints[$0]) }
    }
}
