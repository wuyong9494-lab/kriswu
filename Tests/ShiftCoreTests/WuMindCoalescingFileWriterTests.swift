import XCTest
@testable import ShiftCore

final class WuMindCoalescingFileWriterTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("coalesce-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testFlushMakesLatestPayloadDurableAndCreatesDirectories() throws {
        let writer = WuMindCoalescingFileWriter(label: "test.coalesce.flush")
        let url = dir.appendingPathComponent("nested/project.json")
        for i in 0..<50 {
            writer.write(Data("v\(i)".utf8), to: url)
        }
        writer.flush()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "v49", "latest write must win")
        XCTAssertLessThanOrEqual(writer.completedWrites, 50)
        XCTAssertGreaterThanOrEqual(writer.completedWrites, 1)
    }

    func testBurstToSameURLIsCoalesced() throws {
        let writer = WuMindCoalescingFileWriter(label: "test.coalesce.burst")
        let url = dir.appendingPathComponent("scene.json")
        // Block the queue so every submission lands while one drain is pending.
        let gate = DispatchSemaphore(value: 0)
        writer.write(to: dir.appendingPathComponent("gate.json")) {
            gate.wait()
            return Data("gate".utf8)
        }
        for i in 0..<200 {
            writer.write(Data("s\(i)".utf8), to: url)
        }
        gate.signal()
        writer.flush()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "s199")
        XCTAssertEqual(writer.completedWrites, 2, "200 edits to one file collapse into a single physical write")
    }

    func testIndependentURLsAreAllWritten() throws {
        let writer = WuMindCoalescingFileWriter(label: "test.coalesce.multi")
        for i in 0..<5 {
            writer.write(Data("\(i)".utf8), to: dir.appendingPathComponent("f\(i).json"))
        }
        writer.flush()
        for i in 0..<5 {
            XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("f\(i).json"), encoding: .utf8), "\(i)")
        }
    }

    func testEncodeFailureIsCountedAndDoesNotBlockLaterWrites() throws {
        struct Boom: Error {}
        let writer = WuMindCoalescingFileWriter(label: "test.coalesce.fail")
        writer.write(to: dir.appendingPathComponent("bad.json")) { throw Boom() }
        writer.write(Data("ok".utf8), to: dir.appendingPathComponent("good.json"))
        writer.flush()
        XCTAssertEqual(writer.failedWrites, 1)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("good.json"), encoding: .utf8), "ok")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("bad.json").path))
    }

    func testRemoveCancelsPendingWriteSoDeletedFileNeverResurrects() throws {
        let writer = WuMindCoalescingFileWriter(label: "test.coalesce.remove")
        let url = dir.appendingPathComponent("p.json")
        writer.write(Data("first".utf8), to: url)
        writer.flush()
        let gate = DispatchSemaphore(value: 0)
        writer.write(to: dir.appendingPathComponent("gate.json")) { gate.wait(); return Data() }
        writer.write(Data("queued-after-delete-request".utf8), to: url)
        writer.remove(at: url)
        gate.signal()
        writer.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testPerformObservesAllPriorWrites() throws {
        let writer = WuMindCoalescingFileWriter(label: "test.coalesce.perform")
        let url = dir.appendingPathComponent("idx.json")
        writer.write(Data("latest".utf8), to: url)
        let done = expectation(description: "perform")
        writer.perform {
            XCTAssertEqual(try? String(contentsOf: url, encoding: .utf8), "latest")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }
}
