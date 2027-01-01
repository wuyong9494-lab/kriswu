import XCTest
@testable import ShiftCore

final class DutyImagingFileTests: XCTestCase {
    private func read(_ text: String, _ suffix: String) throws -> DutyImagingImport {
        try DutyImagingImport.read(Data(text.utf8), extension: suffix)
    }

    func testCSVHeadersDefineOrderAndAltitude() throws {
        let text = "\u{feff}longitude,latitude,height_m\r\n\"129.1\",-12.7,420\r\n-90,26,0"
        guard case .points(let points) = try read(text,"CSV") else { return XCTFail() }
        XCTAssertEqual(points.count,2)
        XCTAssertEqual(points.first?.longitude,129.1)
        XCTAssertEqual(points.first?.latitude,-12.7)
        XCTAssertEqual(points.first?.altitude,0.42)
        guard case .points(let pair) = try read("latitude,longitude\n-3,106\n","csv") else { return XCTFail() }
        XCTAssertEqual(pair.first?.altitude,0)
    }

    func testCSVRejectsAmbiguityAndPartialImports() {
        for invalid in ["0,0","latitude,latitude\n1,2","longitude,latitude,height_m\n1,2,",
                        "latitude,longitude\n1,2\n92,180","latitude,longitude\nNaN,3",
                        "latitude,longitude\n1,2,3","latitude,longitude\n"+String(repeating: "1,2\n",count:65)] {
            XCTAssertThrowsError(try read(invalid,"csv"))
        }
        XCTAssertThrowsError(try DutyImagingImport.read(Data(count: 262145), extension: "csv"))
    }

    func testKMLNamespacePointsAndClosedPolygon() throws {
        let xml = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><Placemark><MultiGeometry>
        <Point><coordinates>-3.4,10.2,0</coordinates></Point><Point><coordinates>2,1</coordinates></Point>
        </MultiGeometry></Placemark></Document></kml>
        """
        guard case let .points(pts) = try read(xml,"kml") else { return XCTFail() }
        XCTAssertEqual(pts.count,2)
        XCTAssertEqual(pts.first?.latitude,10.2)
        XCTAssertEqual(pts.first?.longitude,-3.4)
        let polygon = """
        <kml><Placemark><Polygon><outerBoundaryIs><LinearRing>
        <coordinates>
            179.9,0,0 -179.9,0,0 -179.9,1,0 179.9,1,0 179.9,0,0
        </coordinates></LinearRing></outerBoundaryIs></Polygon></Placemark></kml>
        """
        guard case let .polygon(region) = try read(polygon,"KML") else { return XCTFail() }
        XCTAssertEqual(region.vertices.count,4)
        XCTAssertEqual(abs(region.center.point.longitude),180,accuracy:1e-8)
    }

    func testKMLRejectsUnspecifiedHeightModeAndRemoteLinks() {
        let point = "<Point><coordinates>1,2</coordinates></Point>"
        for invalid in [
            "<!DOCTYPE kml><kml>\(point)</kml>",
            "<kml>\(point)<NetworkLink/></kml>",
            "<kml>\(point)<Point/></kml>",
            "<kml><Point><coordinates>1,2,44</coordinates></Point></kml>",
            "<kml><Point><coordinates>1,2</coordinates><altitudeMode>absolute</altitudeMode></Point></kml>",
            "<kml><Point><coordinates>1,2 2,4</coordinates></Point></kml>",
            "<kml>\(point)<LineString/></kml>",
            "<kml><Point><coordinates>175,100</coordinates></Point></kml>",
            "<kml><Point><coordinates>1,2</coordinates><coordinates>3,4</coordinates></Point></kml>",
            "<kml><Polygon><innerBoundaryIs/></Polygon></kml>"] {
            XCTAssertThrowsError(try read(invalid,"kml"),invalid)
        }
    }

    func testStoredKMZAndCorruptionChecks() throws {
        // Stored doc.kml containing one public fixture coordinate (11, 22).
        let fixture = "UEsDBBQAAAAAABl7IV6Bk4XLUwAAAFMAAAAHAAAAZG9jLmttbDxrbWw+PFBsYWNlbWFyaz48UG9pbnQ+PGNvb3JkaW5hdGVzPjExLDIyLDA8L2Nvb3JkaW5hdGVzPjwvUG9pbnQ+PC9QbGFjZW1hcms+PC9rbWw+UEsBAhQDFAAAAAAAGXshXoGThctTAAAAUwAAAAcAAAAAAAAAAAAAAIABAAAAAGRvYy5rbWxQSwUGAAAAAAEAAQA1AAAAeAAAAAAA"
        let data = try XCTUnwrap(Data(base64Encoded: fixture))
        guard case let .points(sites) = try DutyImagingImport.read(data,extension:"kmz") else { return XCTFail() }
        XCTAssertEqual(sites.first?.longitude,11)
        XCTAssertEqual(sites.first?.latitude,22)
        for index in [0,14,29,76,data.count-8] {
            var broken = data
            broken[index] ^= 1
            XCTAssertThrowsError(try DutyImagingImport.read(broken,extension:"kmz"))
        }
        for n in [0,3,22,59,120] { XCTAssertThrowsError(try DutyImagingImport.read(data.prefix(n),extension:"kmz")) }
    }

    #if canImport(Compression)
    func testDeflatedKMZOnApplePlatforms() throws {
        let fixture = "UEsDBBQAAAAIABl7IV6Bk4XLOgAAAFMAAAAHAAAAZG9jLmttbLPJzs2xswnISUxOzU0sygYy8zPzSuxskvPzi1Iy8xJLUovtDA11jIx0DGz0kQVt9KEq9ZE064NMAwBQSwECFAMUAAAACAAZeyFegZOFyzoAAABTAAAABwAAAAAAAAAAAAAAgAEAAAAAZG9jLmttbFBLBQYAAAAAAQABADUAAABfAAAAAAA="
        let data = try XCTUnwrap(Data(base64Encoded: fixture))
        guard case let .points(sites) = try DutyImagingImport.read(data,extension:"kmz") else { return XCTFail() }
        XCTAssertEqual(sites.first?.longitude,11)
    }
    #endif
}
