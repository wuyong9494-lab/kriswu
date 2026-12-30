import Foundation

enum WuMindShotSourceMatch {
    // The local work ID may have changed to a server ID after synchronization.
    // A conflicting job or submission always takes precedence over a matching ID.
    static func pending(workID: String, workKey: String?, workJob: String?,
                        receiptID: String?, shotKey: String?, shotJob: String?) -> Bool {
        func normalized(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        var matched = !workID.isEmpty && workID == receiptID
        for pair in [(workJob, shotJob), (workKey, shotKey)] {
            if let lhs = normalized(pair.0), let rhs = normalized(pair.1) {
                guard lhs == rhs else { return false }
                matched = true
            }
        }
        return matched
    }
}
