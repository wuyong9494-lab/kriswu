/// Only limits rows presented to SwiftUI. Search, export and history always use the complete conversation.
enum WuMindTranscriptWindow {
    static let page = 96

    static func initial(count: Int) -> Int {
        count > 160 ? count - page : 0
    }

    /// A jump near the beginning of a long thread must not register thousands
    /// of scroll targets. Adjacent windows overlap by one page for anchoring.
    static func range(count: Int, retainedStart: Int?, detached: Bool) -> Range<Int> {
        let count = max(0, count)
        let first = start(count: count, retainedStart: detached ? retainedStart : nil)
        return first..<(first + min(page * 2, count - first))
    }

    static func start(count: Int, retainedStart: Int?, target: Int? = nil) -> Int {
        let first = max(0, min(retainedStart ?? initial(count: count), max(0, count - 1)))
        guard let target, target >= 0, target < count,
              target < first || target - first >= page * 2 else { return first }
        return max(0, target - page / 2)
    }
}
