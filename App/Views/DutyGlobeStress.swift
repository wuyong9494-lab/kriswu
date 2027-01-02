#if targetEnvironment(simulator)
import Darwin
import Foundation

/// Only from a simulator UI test. Count memory after mounted transitions;
/// physical footprint and leak diagnosis still require Instruments on device.
struct DutyGlobeStress {
    static let rounds = 50
    static let steps = rounds * 5
    private(set) var count = 0
    private var rss = [Int]()
    var complete: Bool { count > Self.steps }

    mutating func record() {
        count += 1
        var info = mach_task_basic_info()
        var size = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &size)
            }
        }
        if status == KERN_SUCCESS { rss.append(Int(info.resident_size / 1_048_576)) }
    }

    var report: String {
        let title = "已切换 \(Self.rounds) 轮"
        guard let peak = rss.max(), let first = rss.first, let last = rss.last else { return title + " · 无内存记录" }
        return title + " · RSS 初始 \(first) / 峰值 \(peak) / 末次 \(last) MiB"
    }
}
#endif
