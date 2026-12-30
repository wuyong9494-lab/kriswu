import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

/// Snapshot the exact rows being viewed. No file is written simply by browsing reports.
struct DutyCSVFile: Transferable, Equatable, Sendable {
    enum Contents: Sendable, Equatable {
        case workload([PersonWorkload], [String: Int])
        case balance(BalanceReport, String, BalanceReport, String)
    }
    let name: String
    let contents: Contents

    private func encoded() -> Data {
        let csv: String
        switch contents {
        case let .workload(people, rest):
            csv = WorkloadCSV.make(people, restBalance: rest)
        case let .balance(week, weekTitle, month, monthTitle):
            csv = WorkloadCSV.balance(week, title: weekTitle) + "\n" + WorkloadCSV.balance(month, title: monthTitle)
        }
        return Data([0xEF, 0xBB, 0xBF]) + Data(csv.utf8)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { (file: DutyCSVFile) in
            let manager = FileManager.default
            let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(file.name)
            do {
                try file.encoded().write(to: url, options: [.atomic, .completeFileProtection])
                return SentTransferredFile(url)
            } catch {
                try? manager.removeItem(at: directory)
                throw error
            }
        }
    }
}
