/// Only limits rows presented to SwiftUI. Search, export and history always use the complete conversation.
enum WuMindTranscriptWindow {
    static let page = 96

    static func initial(count: Int) -> Int {
        count > 160 ? count - page : 0
    }

    static func start(count: Int, retainedStart: Int?, target: Int? = nil) -> Int {
        let first = max(0, min(retainedStart ?? initial(count: count), max(0, count - 1)))
        guard let target, target >= 0, target < count, target < first else { return first }
        return max(0, target - page / 2)
    }
}
