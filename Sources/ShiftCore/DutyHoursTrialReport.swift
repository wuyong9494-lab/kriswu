#if HOURS_CLOUDBASE_TRIAL
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Read-only sample. Its local references cannot identify a server task or
/// authorize an update. Never insert this snapshot in an organizer's history.
struct DutyHoursTrialReport: Sendable {
    let snapshot: DutyHoursCollection
    let capturedAt: Date
    let workbook: DutyHoursWorkbook
    let invitationAddress: String?
    static let maximumBytes = 2 * 1024 * 1024

    private typealias Collection = DutyHoursCollection
    private struct Sample: Decodable {
        let schema: String
        let invitation: String?
        let capturedAt, deadline: Int
        let template: Data
        let submissions: [Reply]
    }

    private struct Reply: Decodable {
        let slot, version, submittedAt: Int
        let values: [[Double]]
        let departure: String
        let additions: [DutyHoursWorkbook.Project]
    }

    // Pin the entire blank workbook before parsing it, including any hidden
    // cells, relationships and metadata. The submitted values remain untrusted.
    private static let digest = "c8d1cbde3be6875fff6b8d512e19754d47ea67add72ef16404c5a92e7ec60799"
    private static func matches(_ data: Data, digest: String) throws -> Bool {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == digest
        #elseif os(Linux)
        // The standalone Linux exporter has no CryptoKit. No input goes on the
        // command line or on disk. Only the fixed system executable is used.
        let task = Process()
        let input = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
        task.standardInput = input
        task.standardOutput = output
        try task.run()
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        task.waitUntilExit()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        return task.terminationStatus == 0 && result.starts(with: digest.utf8)
        #else
        return false
        #endif
    }

    init(data: Data) throws {
        let invalid = Collection.Failure.mismatch
        guard data.count <= Self.maximumBytes,
              let sample = try? JSONDecoder().decode(Sample.self, from: data),
              sample.schema == "wx-hours-sample-1", sample.submissions.count <= 39,
              (1...4_102_444_800).contains(sample.capturedAt),
              (1...4_102_444_800).contains(sample.deadline),
              try Self.matches(sample.template, digest: Self.digest) else { throw invalid }
        // Only this trial's already distributed public URL can be shared.
        // Offline simulations have no link. Never follow a URL from a document.
        if let link = sample.invitation {
            guard sample.deadline == 1_799_140_318, link.utf8.count <= 256,
                  try Self.matches(Data(link.utf8), digest:
                    "96c2e7c0702dd0ab97f571740c2df8bc56e75d69f48c9c5bdd1a35adf9fffaae")
            else { throw invalid }
        }
        invitationAddress = sample.invitation
        let book = try DutyHoursWorkbook(data: sample.template)
        guard book.months == [.init(key: "2026-11", days: 21), .init(key: "2026-12", days: 23)],
              book.lines.count == 39 * 7, book.catalog.count == 12 else { throw invalid }
        let roster: [Collection.Participant] = try (1...39).map { slot in
            let first = (slot - 1) * 7
            let lines = book.lines[first..<(first + 7)]
            let name = String(format: "体验员%02d", slot), code = String(format: "%04d", slot)
            guard lines.allSatisfy({ $0.name == name && $0.employeeID == code }),
                  lines.map(\.projectID) == book.catalog.prefix(7).map(\.code) else { throw invalid }
            return .init(id: "sample-" + code, name: name, employeeID: code, rows: lines.map(\.row))
        }
        let invitation = Collection.Invitation(
            id: sample.schema, months: book.months, deadline: sample.deadline,
            members: roster.map { .init(ref: $0.id, proof: "", box: "", count: $0.rows.count) }
        )
        let date = Date(timeIntervalSince1970: TimeInterval(sample.capturedAt))
        var item = Collection(invitation: invitation, participants: roster, created: date,
                              digest: Self.digest, originalName: "微信试填_模拟汇总.xlsx")
        try item.index(book)
        let catalog = Collection.lookup(book.catalog)
        var members = roster.map {
            Collection.Submission(ref: $0.id, version: 0, submittedAt: 0, returned: false, values: nil)
        }
        for reply in sample.submissions {
            guard (1...39).contains(reply.slot), members[reply.slot - 1].version == 0,
                  (1...Int(Int32.max)).contains(reply.version),
                  (1...sample.capturedAt).contains(reply.submittedAt), reply.submittedAt < sample.deadline,
                  reply.departure.utf8.count <= 10, reply.additions.count <= 20,
                  reply.additions.allSatisfy({ $0.code.utf8.count <= 256 && $0.title.utf8.count <= 480 &&
                      $0.start.utf8.count <= 10 && $0.end.utf8.count <= 10 }),
                  reply.values.count == 7 + reply.additions.count,
                  reply.values.allSatisfy({ row in
                      row.count == 2 && row.allSatisfy { (0...31).contains($0) && ($0 * 100).rounded() / 100 == $0 }
                  }) else { throw invalid }
            var member = Collection.Submission(
                ref: roster[reply.slot - 1].id, version: reply.version, submittedAt: reply.submittedAt,
                returned: false, values: reply.values, addedCount: reply.additions.count,
                changes: .init(departure: reply.departure, additions: reply.additions)
            )
            member.reviewNotes = try item.review(member, catalog: catalog)
            members[reply.slot - 1] = member
        }
        try item.receive(.init(id: item.id, deadline: sample.deadline, closed: true, members: members, enhanced: true))
        snapshot = item
        capturedAt = date
        workbook = book
    }

    func export() throws -> Data {
        try snapshot.exportWorkbook(workbook, kind: snapshot.exportKind)
    }
}
#endif
