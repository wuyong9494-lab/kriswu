import XCTest
@testable import ShiftCore

final class DutySkyPlotTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let origin = DutyGlobe.Point(latitude: 0, longitude: 0)

    private func track(_ name: String, _ latitude: Double, _ longitude: Double) -> DutyGlobe.Track {
        .init(name: name, samples: [0.0, 60.0].map {
            DutyGlobe.Sample(date: date.addingTimeInterval($0),
                             point: .init(latitude: latitude, longitude: longitude, altitude: 550))
        })
    }

    func testPolarProjectionAndZenith() throws {
        let sky = DutySkyPlot(tracks: [track("N", 1, 0), track("E", 0, 1), track("S", -1, 0),
                                       track("W", 0, -1), track("Z", 0, 0)], site: origin, date: date, minimum: 89)
        let overhead = try XCTUnwrap(sky.above.first)
        XCTAssertNil(overhead.azimuth)
        XCTAssertEqual(overhead.offset.x, 0, accuracy: 1e-9)
        XCTAssertEqual(overhead.offset.y, 0, accuracy: 1e-9)
        XCTAssertEqual(overhead.rangeKM, 550, accuracy: 1e-6)
        XCTAssertEqual(sky.above.filter(\.clearsMinimum).map(\.id), ["Z"])
        for (i, id) in ["N","E","S","W"].enumerated() {
            let sight = try XCTUnwrap(sky.above.first { $0.id == id })
            XCTAssertEqual(try XCTUnwrap(sight.azimuth), 90 * Double(i), accuracy: 1e-6)
            XCTAssertGreaterThan([ -sight.offset.y, sight.offset.x, sight.offset.y, -sight.offset.x ][i], 0)
        }
    }

    func testMissingIsNotBelowHorizonAndNoExtrapolation() {
        let old = track("old", 2, 1)
        let now = date.addingTimeInterval(1000)
        let demo = DutyGlobe.Dataset.demo(epoch: now)
        let sky = DutySkyPlot(tracks: [old] + demo.tracks, site: demo.stations[0].point, date: now, minimum: 5)
        XCTAssertEqual(sky.unavailable, 1)
        XCTAssertEqual(sky.above.count + sky.belowCount, 3)
        XCTAssertEqual(DutySkyPlot(tracks: [track("far",0,178)], site: origin, date: date, minimum: 0).belowCount, 1)
    }

    func testEmbeddedAndFullScreenRestartWithinLoadedSpan() {
        var clock = DutyGlobe.Clock(at: date)
        let span = date.addingTimeInterval(300)...date.addingTimeInterval(1200)
        clock.preparePlayback(interval: span)
        XCTAssertEqual(clock.date, span.lowerBound)
        clock.seek(span.upperBound)
        clock.preparePlayback(interval: span)
        XCTAssertEqual(clock.date, span.lowerBound)
        clock.seek(date.addingTimeInterval(600))
        clock.preparePlayback(interval: span)
        XCTAssertEqual(clock.date, date.addingTimeInterval(600))
        clock.seek(clock.end)
        clock.preparePlayback(interval: nil)
        XCTAssertEqual(clock.date, clock.start)
    }

    func testLocalNextPassReplaysHighestKnownElevation() throws {
        let demo = DutyGlobe.Dataset.demo(epoch: date)
        let station = demo.stations[0]
        let report = try DutyGlobeAccess.solve(tracks: demo.tracks, stations: [station],
                                               interval: DutySkyPlot.interval(from: date), minimum: 10)
        let w = try XCTUnwrap(report.windows.min { $0.start < $1.start })
        let sky = DutySkyPlot(tracks: demo.tracks, site: station.point, date: w.peak, minimum: 10)
        let atPeak = try XCTUnwrap(sky.above.first { $0.id == w.track })
        XCTAssertEqual(atPeak.elevation, w.elevation, accuracy: 0.0001)
        XCTAssertEqual(atPeak.rangeKM, w.rangeKM, accuracy: 0.001)
        XCTAssertTrue(atPeak.clearsMinimum)
    }
}
