import Foundation

/// Adaptive frame-pacing controller for high-throughput SSE token streaming.
/// Keeps short interactive replies ultra-responsive (~22 Hz) while progressively widening
/// the UI commit window as response length grows so multi-kilobyte Markdown re-layout never
/// saturates the main thread or causes thermal throttling.
public struct WuMindStreamPacer: Sendable, Equatable {
    public struct DirtyFields: OptionSet, Sendable, Equatable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }

        public static let reasoning      = DirtyFields(rawValue: 1 << 0)
        public static let answer         = DirtyFields(rawValue: 1 << 1)
        public static let agentSteps     = DirtyFields(rawValue: 1 << 2)
        public static let status         = DirtyFields(rawValue: 1 << 3)
        public static let citations      = DirtyFields(rawValue: 1 << 4)
        public static let toolFailures   = DirtyFields(rawValue: 1 << 5)
        public static let all: DirtyFields = [.reasoning, .answer, .agentSteps, .status, .citations, .toolFailures]
    }

    public init() {}

    /// Returns the recommended flush interval in nanoseconds based on rendered payload size
    /// and whether smooth streaming mode is enabled.
    public static func flushIntervalNanoseconds(answerByteCount: Int, smoothMode: Bool) -> UInt64 {
        let clamped = max(0, answerByteCount)
        if !smoothMode {
            // Eco / reduced-motion cadence
            if clamped < 8_192 { return 110_000_000 }   // ~9 Hz
            if clamped < 32_768 { return 150_000_000 }  // ~6.6 Hz
            return 200_000_000                          // 5 Hz
        }
        if clamped < 4_096 { return 45_000_000 }        // ~22 Hz crisp initial feel
        if clamped < 16_384 { return 75_000_000 }        // ~13 Hz balanced mid-length
        if clamped < 49_152 { return 115_000_000 }       // ~8.7 Hz long technical answer
        return 160_000_000                               // ~6.25 Hz mega document protection
    }
}
