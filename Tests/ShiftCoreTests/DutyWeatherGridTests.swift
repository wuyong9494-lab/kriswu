import XCTest
import Foundation
@testable import ShiftCore

final class DutyWeatherGridTests: XCTestCase {
    typealias G = DutyWeatherGrid
    let p = DutyImagingRegion.rectangle(.init(latitude:-1,longitude:179),.init(latitude:1,longitude:-179))
    func parse(_ body: String) throws -> G.Series {
        try G.parse(Data(("forecast,Test\n"+G.header+"\n"+body).utf8),polygon:p)
    }
    func testDateLineFilteringAndIncompleteLevels() throws {
        let series = try parse("""
        2026-01-01T00:00:00Z,0,179.5,10,5,,,0,30
        2026-01-01T00:00:00Z,0,-179.1,90,75,14,,1,10
        2026-01-01T00:00:00Z,0,0,90,85,,,1,10
        2026-01-01T01:00:00Z,1,179,0,,,,,
        """)
        XCTAssertEqual(series.frames.count,2)
        XCTAssertEqual(series.excluded,1)
        let a = series.frames[0]
        XCTAssertEqual(a.mean,50)
        XCTAssertEqual(a.average(\.visibility),20)
        XCTAssertNil(a.average(\.mid))
        XCTAssertEqual(series.closest(to:a.time.addingTimeInterval(-1800)),0)
        XCTAssertNil(series.closest(to:a.time.addingTimeInterval(-1801)))
        XCTAssertEqual(series.closest(to:a.time.addingTimeInterval(1801)),1)
    }
    func testSnowLayerAndCloudThresholdDoNotInferMissingData() throws {
        let body = """
        observation,Measured
        \(G.snowHeader)
        2026-01-01T00:00:00Z,0,179.5,25,0,,,0,30,0
        2026-01-01T00:00:00Z,0,-179.5,26,0,,,,,
        """
        let item = try XCTUnwrap(G.parse(Data(body.utf8),polygon:p).frames.first)
        XCTAssertEqual(item.passing(cloudAtMost:25),1)
        XCTAssertEqual(item.passing(cloudAtMost:26),2)
        XCTAssertEqual(G.Layer.snow.value(item.readings[0]),0)
        XCTAssertNil(G.Layer.snow.value(item.readings[1]))
        XCTAssertNil(item.average(\.snowDepth))
        XCTAssertThrowsError(try G.parse(Data((body+"-1").utf8),polygon:p))
    }
    func testRefusesInvalidOrMissingSamples() {
        for point in ["0,180,NaN,,,,,","0,0,50,,,,,","1,180,101,,,,,","1,180,10,,,,-1,","0,180,,,,,,"] {
            XCTAssertThrowsError(try parse("2026-01-01T00:00:00Z,"+point))
        }
        XCTAssertThrowsError(try parse("2026-01-01T00:00:00Z,0,180,60,,,,,\n2026-01-01T00:00:00Z,0,-180,50,,,,,"))
    }
}
