import Foundation

/// Retries are limited to idempotent reads. Login, edits and all billing operations stay single-shot.
enum DutyReadPolicy {
    static func retry(method: String, path: String, attempt: Int, errorCode: URLError.Code?) -> Bool {
        guard method == "GET", path == "/bootstrap" || path == "schedule-file", attempt == 0 else { return false }
        return errorCode == .networkConnectionLost || errorCode == .cannotConnectToHost || errorCode == .dnsLookupFailed
    }

    static func validator(_ text: String?) -> String? {
        guard let text, text.utf8.count <= 256 else { return nil }
        let value = text.hasPrefix("W/") ? String(text.dropFirst(2)) : text
        guard value.count >= 2, value.first == "\"", value.last == "\"",
              value.utf8.dropFirst().dropLast().allSatisfy({ $0 == 33 || (35...126).contains($0) }) else { return nil }
        return text
    }
}
