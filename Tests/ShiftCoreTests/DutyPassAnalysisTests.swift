import XCTest
@testable import ShiftCore

final class DutyPassAnalysisTests: XCTestCase {
    typealias Pass = DutyPassAnalysis
    private let start = Date(timeIntervalSince1970: 1_767_225_600)
    private let station = DutyGlobe.Station(name: "A", point: .init(latitude: 0, longitude: 0))
    private func time(_ t: Double) -> Date { start.addingTimeInterval(t) }

    private func track(_ name: String, _ entries: [(Double,Double,Double,Double)]) -> DutyGlobe.Track {
        .init(name: name, samples: entries.map { t, lat, lon, height in
            .init(date: time(t), point: .init(latitude: lat, longitude: lon, altitude: height))
        })
    }

    func testSingleAndMultiStationQueriesAgreePerPair() throws {
        let tracks = [track("1", [(0, -10, 0, 500), (200, 10, 0, 500)]),
                      track("2", [(0, 10, 0, 500), (200, -10, 0, 500)])]
        let sites = [station, Pass.Site(name: "B", point: .init(latitude: 0, longitude: 1, altitude: 1))]
        let batch = try Pass.solve(tracks: tracks, sites: sites, interval: start...time(200), minimum: 40, source: "fixture")
        XCTAssertEqual(batch.report.windows.count, 4)
        XCTAssertEqual(batch.summary.maximumCount, 4)
        for t in tracks {
            for s in sites {
                let single = try Pass.solve(tracks: [t], sites: [s], interval: start...time(200), minimum: 40, source: "fixture")
                let w = try XCTUnwrap(single.report.windows.first)
                let match = try XCTUnwrap(batch.report.windows.first { $0.id == w.id })
                XCTAssertEqual(w.peak, match.peak)
                XCTAssertEqual(w.end, match.end)
                let g = try XCTUnwrap(batch.geometry[w.id])
                XCTAssertEqual(g.direction, t.name == "1" ? "升轨" : "降轨")
                XCTAssertEqual(g.minimumKM, try XCTUnwrap(single.geometry[w.id]).minimumKM, accuracy: 1e-7)
                if t.name == "1" && s.name == "A" {
                    XCTAssertEqual(try XCTUnwrap(g.entryAzimuth), 180, accuracy: 1e-6)
                    XCTAssertEqual(try XCTUnwrap(g.exitAzimuth), 0, accuracy: 1e-6)
                }
            }
        }
    }

    func testSlantRangeMinimumIsIndependentOfElevationPeak() throws {
        // At zenith the spacecraft is still descending in height. A crossing at
        // maximum elevation must not be reported as closest approach.
        let t = track("test", [(0, 0, -2, 800), (200, 0, 2, 650)])
        let output = try Pass.solve(tracks: [t], sites: [station], interval: start...time(200), minimum: 0, source: "fixture")
        let w = try XCTUnwrap(output.report.windows.first)
        let g = try XCTUnwrap(output.geometry[w.id])
        XCTAssertEqual(w.peak.timeIntervalSince(start), 100, accuracy: 0.0001)
        XCTAssertTrue(w.clippedStart && w.clippedEnd)
        XCTAssertNil(g.direction)
        XCTAssertEqual(try XCTUnwrap(g.entryAzimuth), 270, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(g.exitAzimuth), 90, accuracy: 1e-6)
        XCTAssertLessThan(g.minimumKM, w.rangeKM - 1)
        XCTAssertGreaterThan(g.closest, w.peak)
        let observer = DutyGlobeAccess.Observer(station.point)
        for i in 0...2000 {
            let p = try XCTUnwrap(t.position(at: time(Double(i)/10)))
            XCTAssertLessThanOrEqual(g.minimumKM, observer.look(at: p.ecef).rangeKM + 1e-6)
        }
    }

    func testDiscontinuityAndUndefinedAzimuth() throws {
        let t = track("test", [(0,0,0,600), (10,0,1,600), (311,0,-1,600), (321,0,0,600)])
        let output = try Pass.solve(tracks: [t], sites: [station], interval: start...time(321), minimum: 0, source: "fixture")
        XCTAssertEqual(output.report.windows.count, 2)
        XCTAssertEqual(output.report.partial, [t.name])
        let first = try XCTUnwrap(output.report.windows.first)
        let last = try XCTUnwrap(output.report.windows.last)
        let a = try XCTUnwrap(output.geometry[first.id]), b = try XCTUnwrap(output.geometry[last.id])
        XCTAssertNil(a.entryAzimuth)
        XCTAssertNil(b.exitAzimuth)
        XCTAssertEqual(a.closest, start)
        XCTAssertEqual(b.closest, time(321))
        XCTAssertEqual(output.summary.covered, 20, accuracy: 0.00001)
        XCTAssertEqual(output.summary.simultaneous, 0)
        XCTAssertEqual(output.summary.gaps, [time(10)..<time(311)])
    }

    func testHalfOpenTimelineAndTripleOverlap() throws {
        func row(_ name: String, _ a: Double, _ b: Double) -> Pass.Window {
            .init(track: name, station: station, start: time(a), peak: time((a+b)/2), end: time(b),
                  elevation: 10, rangeKM: 3000, clippedStart: false, clippedEnd: false)
        }
        let windows = [row("A",0,10),row("B",2,9),row("C",5,11),row("D",11,16)]
        let summary = Pass.summarize(windows.reversed(), in: time(-1)...time(22))
        XCTAssertEqual(summary.covered, 16)
        XCTAssertEqual(summary.simultaneous, 8)
        XCTAssertEqual(summary.maximumCount, 3)
        XCTAssertEqual(summary.overlaps, Set(windows.prefix(3).map(\.id)))
        XCTAssertEqual(summary.gaps, [time(-1)..<time(0), time(16)..<time(22)])
        XCTAssertEqual(summary.intersections, [time(2)..<time(10)])
    }

    func testExportRetainsSourceAndEscapesStationNames() throws {
        let t = track("NORAD 12345", [(0, 0, 0, 500), (60, 1, 0, 500)])
        let s = Pass.Site(name: "=1+2<&>", point: station.point)
        let data = try Pass.solve(tracks: [t], sites: [s], interval: start...time(60), minimum: 0, source: "CSV & UTC")
        let sheets = try data.sheets()
        XCTAssertEqual(sheets.count, 4)
        for sheet in sheets {
            XCTAssertFalse(sheet.rows.isEmpty)
            XCTAssertTrue(sheet.rows.allSatisfy { $0.count == sheet.headers.count })
        }
        let detail = try XCTUnwrap(sheets.first)
        let csv = String(decoding: DutyOrbitExchange.csv(detail), as: UTF8.self)
        XCTAssertTrue(csv.contains("'=1+2<&>"))
        XCTAssertTrue(csv.contains(",12345,"))
        XCTAssertTrue(csv.contains(DutySTK.stamp(start)))
        XCTAssertTrue(csv.contains("CSV & UTC"))
        let kml = String(decoding: try data.kml(), as: UTF8.self)
        XCTAssertTrue(kml.contains("=1+2&lt;&amp;&gt;"))
        XCTAssertTrue(kml.contains("<TimeSpan>"))
        XCTAssertTrue(kml.contains("CSV &amp; UTC"))
        XCTAssertFalse(kml.contains("<Polygon>"))
        XCTAssertNil(Pass.Output.catalog(track("12345", [])))
    }

    func testInvalidSelectionAndDemoExportsDenied() throws {
        let t = track("A", [(0,0,0,600),(60,0,1,600)])
        let span = start...time(60)
        XCTAssertThrowsError(try Pass.solve(tracks: [t], sites: [], interval: span, minimum: 0, source: "CSV"))
        XCTAssertThrowsError(try Pass.solve(tracks: [t, t], sites: [station], interval: span, minimum: 0, source: "CSV"))
        XCTAssertThrowsError(try Pass.solve(tracks: [t], sites: [station,station], interval: span, minimum: 0, source: "CSV"))
        XCTAssertThrowsError(try Pass.solve(tracks: [t], sites: Array(repeating: station, count: 2049), interval: span, minimum: 0, source: "CSV"))
        let demo = DutyGlobe.Dataset.demo(epoch: start)
        let simulated = try Pass.solve(tracks: demo.tracks, sites: demo.stations, interval: span, minimum: 0, source: "test")
        XCTAssertTrue(simulated.isExample)
        XCTAssertThrowsError(try simulated.sheets())
        XCTAssertThrowsError(try simulated.kml())
        let sample = try Pass.solve(tracks: [t], sites: [station], interval: span, minimum: 0, source: "示例导入")
        XCTAssertThrowsError(try sample.sheets())
    }
}
