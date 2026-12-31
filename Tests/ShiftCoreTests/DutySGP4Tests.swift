import XCTest
@testable import ShiftCore

/// Public Vallado SGP4-VER.TLE cases. TEME vectors checked with python-sgp4 2.27,
/// WGS-72 at offsets in minutes from the TLE epoch. No network or current catalog needed.
final class DutySGP4Tests: XCTestCase {
    private let line1 = "1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753"
    private let line2 = "2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667"

    private func check(_ model: DutySGP4, minutes: Double, r: SIMD3<Double>, v: SIMD3<Double>,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let state = try model.position(at: model.epoch.addingTimeInterval(minutes * 60))
        for i in 0..<3 {
            XCTAssertEqual(state.position[i], r[i], accuracy: 1e-6, file: file, line: line)
            XCTAssertEqual(state.velocity[i], v[i], accuracy: 1e-9, file: file, line: line)
        }
    }

    func testVanguardTEMEEpochAndUnorderedPropagation() throws {
        let satellite = try DutySGP4(line1: line1, line2: line2)
        XCTAssertEqual(satellite.catalogID, "00005")
        XCTAssertEqual(satellite.epoch.timeIntervalSince1970, 962_131_819.733568, accuracy: 1e-6)
        try check(satellite, minutes: 0,
                  r: .init(7022.46529266, -1400.08296755, 0.03995155),
                  v: .init(1.893841015, 6.405893759, 4.534807250))
        try check(satellite, minutes: 4320,
                  r: .init(-9060.47373569, 4658.70952502, 813.68673153),
                  v: .init(-2.232832783, -4.110453490, -3.157345433))
        try check(satellite, minutes: -1440,
                  r: .init(3758.79747126, 6348.44465201, 4644.59925172),
                  v: .init(-5.404561380, 3.546685070, 1.866218313))
        XCTAssertThrowsError(try satellite.position(at: Date(timeIntervalSince1970: .nan)))
    }

    func testNormalDragAndNearlyCircularOrbit() throws {
        let delta = try DutySGP4(
            line1: "1 06251U 62025E   06176.82412014  .00008885  00000-0  12808-3 0  3985",
            line2: "2 06251  58.0579  54.0425 0030035 139.1568 221.1854 15.56387291  6774")
        try check(delta, minutes: 1440,
                  r: .init(-2777.14682335, -5663.16031708, -2462.54889123),
                  v: .init(4.915493146, 0.123328992, -5.896495091))
        let cbers = try DutySGP4(
            line1: "1 28057U 03049A   06177.78615833  .00000060  00000-0  35940-4 0  1836",
            line2: "2 28057  98.4283 247.6961 0000884  88.1964 271.9322 14.35478080140550")
        try check(cbers, minutes: 1440,
                  r: .init(688.16056594, 4124.87618964, 5794.55994449),
                  v: .init(2.810973665, 5.479585563, -4.224866316))
    }

    func testLowPerigeeAtmosphereAndDecay() throws {
        let cosmos = try DutySGP4(
            line1: "1 28350U 04020A   06167.21788666  .16154492  76267-5  18678-3 0  8894",
            line2: "2 28350  64.9977 345.6130 0024870 260.7578  99.9590 16.47856722116490")
        try check(cosmos, minutes: 720,
                  r: .init(-446.42460916, 2932.28872588, 5759.19389757),
                  v: .init(-7.561000245, 1.550975493, -1.374970885))
        let reentry = try DutySGP4(
            line1: "1 28872U 05037B   05333.02012661  .25992681  00000-0  24476-3 0  1534",
            line2: "2 28872  96.4736 157.9986 0303955 244.0492 110.6523 16.46015938 10708")
        try check(reentry, minutes: 30,
                  r: .init(2896.99663534, -440.04738594, 5954.92675486),
                  v: .init(6.211488246, -2.926949815, -3.433959806))
        XCTAssertThrowsError(try reentry.position(at: reentry.epoch.addingTimeInterval(86_400)))
    }

    func testDeepSpaceIsExplicitlyUnsupported() {
        XCTAssertThrowsError(try DutySGP4(
            line1: "1 04632U 70093B   04031.91070959 -.00000084  00000-0  10000-3 0  9955",
            line2: "2 04632  11.4628 273.1101 1450506 207.6000 143.9350  1.20231981 44145"
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("深空"))
        }
    }

    /// Recompute the checksum after deliberately changing individual fixed columns.
    private func replacing(_ line: String, at offset: Int, with text: String) -> String {
        var bytes = Array(line.utf8.prefix(68))
        bytes.replaceSubrange(offset..<(offset + text.utf8.count), with: text.utf8)
        var sum = 0
        for byte in bytes {
            if byte == 45 { sum += 1 }
            if (48...57).contains(byte) { sum += Int(byte - 48) }
        }
        return String(decoding: bytes, as: UTF8.self) + String(sum % 10)
    }

    func testEpochCenturyPivotLeapDayAndAlpha5() throws {
        let first = replacing(line1, at: 2, with: "A0001")
        let second = replacing(line2, at: 2, with: "A0001")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        for (stamp, year) in [("56366.00000000", 2056), ("57001.00000000", 1957), ("00366.50000000", 2000)] {
            let satellite = try DutySGP4(line1: replacing(first, at: 18, with: stamp), line2: second + "\r\n")
            XCTAssertEqual(satellite.catalogID, "A0001")
            XCTAssertEqual(utc.component(.year, from: satellite.epoch), year)
            XCTAssertEqual(utc.component(.hour, from: satellite.epoch), year == 2000 ? 12 : 0)
        }
    }

    func testRejectInvalidLinesAndChecksummedInvalidFields() {
        XCTAssertThrowsError(try DutySGP4(line1: line2, line2: line1))
        XCTAssertThrowsError(try DutySGP4(line1: line1 + "X", line2: line2))
        XCTAssertThrowsError(try DutySGP4(line1: String(line1.dropLast()), line2: line2))
        XCTAssertThrowsError(try DutySGP4(line1: String(line1.dropLast()) + "1", line2: line2))
        XCTAssertThrowsError(try DutySGP4(line1: line1, line2: String(line2.dropLast()) + "1"))
        for (offset, invalid) in [(2, "00006"), (18, "01366"), (20, "000"), (23, ","), (33, "x"),
                                  (44, "A"), (59, "0"), (60, "-"), (62, "4")] {
            XCTAssertThrowsError(try DutySGP4(line1: replacing(line1, at: offset, with: invalid), line2: line2))
        }
        for (offset, invalid) in [(0, "1"), (8, "181"), (17, "360"), (26, "-"), (34, "370"),
                                  (43, "361"), (52, " 0.00000000"), (52, "20"), (54, "e")] {
            XCTAssertThrowsError(try DutySGP4(line1: line1, line2: replacing(line2, at: offset, with: invalid)))
        }
    }
}
