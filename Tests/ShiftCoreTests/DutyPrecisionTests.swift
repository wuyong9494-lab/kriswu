import Foundation
import XCTest
@testable import ShiftCore

/// All parameters here are synthetic regression fixtures, not operational EOP,
/// gravity or satellite products. Reference calculations are identified per case.
final class DutyPrecisionTests: XCTestCase {
    typealias V = SIMD3<Double>
    typealias Table = DutyPrecision.Table
    typealias State = DutyGlobeOEM.State
    typealias Frame = DutyPrecision.Frame
    private let epoch = Date(timeIntervalSince1970: 1_704_067_200) // MJD 60310
    private var noon: Date { epoch.addingTimeInterval(43_200) }
    private let raw = State(segment: 1, position: V(6512.43,-1432.21,2013.134), velocity: V(-0.9922,7.0391,1.102))

    private func compare(_ actual: V, _ expected: V, tolerance: Double, file: StaticString = #filePath, line: UInt = #line) {
        let difference = actual - expected
        XCTAssertLessThan(sqrt((difference*difference).sum()), tolerance, file: file, line: line)
    }

    private func orientation(_ extra: String = "") throws -> Table {
        let header = extra.isEmpty ? Table.header : Table.longHeader
        let rows = [60310,60311].map { "\($0),-0.123456,0.14321,0.3421,0.321\(extra)" }
        return try Table.parse(Data(([header] + rows).joined(separator: "\r\n").utf8))
    }

    func testEOPInputRejectsGapsInvalidUnitsAndExtrapolation() throws {
        let table = try orientation()
        XCTAssertEqual(table.first,epoch)
        XCTAssertEqual(table.last,epoch.addingTimeInterval(86400))
        XCTAssertTrue(table.inferredLeap)
        XCTAssertEqual(table.value(at: epoch)?.leap,37)
        XCTAssertNil(table.value(at: epoch.addingTimeInterval(-0.001)))
        XCTAssertNil(table.value(at: table.last.addingTimeInterval(0.001)))
        XCTAssertThrowsError(try table.verify(from: noon, to: noon.addingTimeInterval(86400)))
        let prefix = Table.header + "\n60310,-0.1,0,0,1\n"
        for bad in ["60311,nan,0,0,1", "60312,-0.1,0,0,1", "60310,-0.1,0,0,1", "60311,-0.1,0,0,",
                    "60311,-0.1,333,0,1", "60311,0.4,0,0,1", "60311,-0.1,0,0,1,0"] {
            XCTAssertThrowsError(try Table.parse(Data((prefix+bad).utf8)))
        }
        XCTAssertThrowsError(try Table.parse(Data(count: Table.byteLimit+1)))
        XCTAssertThrowsError(try Frame.gcrf.check(nil, from: epoch, to: noon))
        XCTAssertNil(Frame.eme2000.fixed(raw, at: epoch, table: nil))
        XCTAssertNil(Frame.teme.fixed(raw, at: epoch.addingTimeInterval(-1), table: table))
    }

    func testLeapDayInterpolatesUT1TAIWithoutSmearingAndRefusesCrossing() throws {
        let csv = Table.header + "\n57753,-0.4,0.1,0.3,1\n57754,0.59,0.3,0.1,2\n"
        let table = try Table.parse(Data(csv.utf8))
        let mid = try XCTUnwrap(table.value(at: table.first.addingTimeInterval(43200.5)))
        XCTAssertEqual(mid.dut1, -0.405, accuracy: 1e-12)
        XCTAssertEqual(mid.xp, 0.2, accuracy: 1e-12)
        XCTAssertEqual(mid.leap, 36)
        XCTAssertEqual(table.value(at: table.last)?.leap, 37)
        XCTAssertThrowsError(try table.verify(from: table.first, to: table.last))
    }

    func testIERSFixedColumnsOptionalOffsetsAndPrediction() throws {
        func row(_ day: Int, prediction: Bool) -> String {
            var chars = [UInt8](repeating: 32, count: 187)
            func put(_ start: Int, _ text: String) {
                chars.replaceSubrange((start-1)..<(start-1+text.utf8.count), with: text.utf8)
            }
            put(8,"\(day).00")
            let flag = prediction ? "P" : "I"
            put(17,flag)
            put(19," 0.143210")
            put(38," 0.342100")
            put(58,flag)
            put(59,"-0.1234560")
            if !prediction {
                put(80," 0.3210")
                put(96,flag)
                put(98,"    0.500")
                put(117,"   -0.300")
            }
            return String(decoding: chars, as: UTF8.self)
        }
        let text = row(60310,prediction:false) + "\n" + row(60311,prediction:true) + "\n24 1 3 60312.00   "
        let table = try Table.parse(Data(text.utf8))
        XCTAssertTrue(table.includesPrediction)
        XCTAssertTrue(table.missingLOD)
        XCTAssertTrue(table.missingPole)
        XCTAssertEqual(table.value(at: epoch)?.dx,0.5)
        XCTAssertEqual(table.value(at: epoch)?.dy,-0.3)
        XCTAssertEqual(table.value(at: epoch)?.lod,0.321)
        XCTAssertEqual(table.value(at: noon)?.dut1,-0.123456)
        XCTAssertNil(table.value(at: noon)?.lod)
        XCTAssertTrue(table.value(at: noon)?.predicted == true)
    }

    func testFrameAgainstIndependentERFAAndFullNutation() throws {
        // pyerfa 2.0.1.5. gmst82, pom00; pfw06 + nut00b + nut06 scaling, s06,
        // c2ixys, era00 and pom00. Full c2t06a provides a separate model check.
        let eop = try orientation()
        let teme = try XCTUnwrap(Frame.teme.fixed(raw, at: noon, table: eop))
        compare(teme.position, V(2610.554709608406,6135.791751794728,2013.1423639934555), tolerance: 1e-7)
        compare(teme.velocity, V(-6.6538139022095,0.1347868096474,1.1020048433062), tolerance: 1e-9)
        let gcrf = try XCTUnwrap(Frame.gcrf.fixed(raw, at: noon, table: eop))
        compare(gcrf.position, V(2576.809193792891,6145.087506386591,2028.209162929668), tolerance: 1e-7)
        compare(gcrf.velocity, V(-6.6552018744226,0.0966085468376,1.0999302508825), tolerance: 2e-8)
        compare(gcrf.position, V(2576.809194149232,6145.0875065104165,2028.2091621017805), tolerance: 2e-6)
        let withPole = try XCTUnwrap(Frame.gcrf.fixed(raw, at: noon, table: orientation(",0.5,-0.3,37")))
        compare(withPole.position, V(2576.809190019266,6145.087502074746,2028.209180788071), tolerance: 1e-7)
        let eme = try XCTUnwrap(Frame.eme2000.fixed(raw, at: noon, table: eop))
        compare(eme.position, V(2576.809665279674,6145.087151350163,2028.20963960543), tolerance: 1e-7)
    }

    func testIndependentDOP853ChecksAdaptiveIntegrationThroughOneDay() throws {
        // SciPy solve_ivp(DOP853, rtol=2.3e-14, atol=1e-15) with eval_legendre
        // and dPn/ds = n(Pn−1 − sPn)/(1 − s²). pyerfa gmst82 with UT1=UTC.
        for higher in [false,true] {
            let plan = DutyPrecision.Plan(model: higher ? .zonal : .j2)
            let track = try DutyClassicalOrbit.track(name: "test", epoch: epoch, positionKM: V(7000,0,0),
                                                     velocityKMPS: V(0,-1,7.49), plan: plan)
            let dense = try XCTUnwrap(track.state(at: epoch.addingTimeInterval(1729.25)))
            let last = try XCTUnwrap(track.state(at: epoch.addingTimeInterval(86400)))
            if higher {
                compare(dense.position, V(-248.783265211854,2189.721042666019,6662.842010773915), tolerance: 1e-6)
                compare(dense.velocity, V(2.583534772679,6.820960815752,-2.125890931492), tolerance: 1e-9)
                compare(last.position, V(729.796008641403,-1137.514168001383,-6878.400294271464), tolerance: 1e-5)
                compare(last.velocity, V(-1.543509556751,-7.368400755659,1.070646515644), tolerance: 1e-8)
            } else {
                compare(dense.position, V(-248.791270593808,2189.719937528858,6662.851508485966), tolerance: 1e-6)
                compare(dense.velocity, V(2.583511348233,6.820958730774,-2.125850711433), tolerance: 1e-9)
                compare(last.position, V(730.262503516205,-1135.312967834,-6878.650899194922), tolerance: 1e-5)
                compare(last.velocity, V(-1.542888582925,-7.36888017034,1.06875875946), tolerance: 1e-8)
            }
            XCTAssertNil(track.state(at: epoch.addingTimeInterval(86400.001)))
            XCTAssertNil(track.state(at: epoch.addingTimeInterval(-1)))
        }
    }

    private var gfc: String {
        """
        product_type gravity_field
        modelname TEST
        earth_gravity_constant 3.986004418D+14
        radius 6378137
        max_degree 3
        norm fully_normalized
        tide_system tide_free
        end_of_head
        gfc 0 0 1 0
        gfc 2 0 -.0004841 0
        gfc 2 1 -1.22e-9 1.56e-9
        gfc 2 2 2.04e-6 -.92e-6
        gfc 3 0 .68e-6 0
        gfc 3 1 1.01e-6 1.19e-6
        gfc 3 2 .21e-6 -.13e-6
        gfc 3 3 -.56e-6 1.44e-6
        """
    }

    func testSolidHarmonicsAgainstPotentialGradientAndImportLimits() throws {
        // Independent central difference of normalized SciPy lpmv scalar potential, h=.01 km.
        let field = try DutyPrecision.Gravity.parse(Data(gfc.utf8))
        compare(field.perturbation(at: raw.position), V(-6.086060673482496e-6,1.3600649353268102e-6,-8.333578309024925e-6),
                tolerance: 1e-14)
        XCTAssertTrue(field.perturbation(at: V(0,0,6900)).x.isFinite)
        for pair in [("gfc 3 3","gfc 3 2"),("gfc 3 3","gfct 3 3"),("fully_normalized","unnormalized"),
                     ("-.56e-6","nan"),("6378137","6378"),("max_degree 3","max_degree 12")] {
            let invalid = gfc.replacingOccurrences(of: pair.0, with: pair.1)
            XCTAssertThrowsError(try DutyPrecision.Gravity.parse(Data(invalid.utf8)))
        }
        var plan = DutyPrecision.Plan(model: .harmonics, frame: .gcrf, orientation: try orientation(), hours: 1)
        XCTAssertThrowsError(try plan.validate(at: epoch))
        plan.gravity = field
        let track = try DutyClassicalOrbit.track(name: "test", epoch: epoch, semiMajorKM: 7000, eccentricity: 0,
                                               inclination: 98, raan: 90, argument: 0, anomaly: 0, meanAnomaly: false, plan: plan)
        XCTAssertTrue(track.precisionLabel.contains("六根数"))
        XCTAssertTrue(track.precision?.method.contains("TEST") == true)
        XCTAssertEqual(track.samples.count,121)
        XCTAssertNil(track.state(at: epoch.addingTimeInterval(3600.01)))
        plan.frame = .teme
        XCTAssertThrowsError(try plan.validate(at: epoch))
    }

    private func oem(frame: String, degree: Int) -> Data {
        // y = 5t + 1e−7 t⁵, a polynomial reproduced exactly by quintic Hermite.
        let text = """
        CCSDS_OEM_VERS = 2.0
        META_START
        OBJECT_NAME = FIXTURE
        OBJECT_ID = TEST
        CENTER_NAME = EARTH
        REF_FRAME = \(frame)
        TIME_SYSTEM = UTC
        START_TIME = 2024-001T00:00:00
        STOP_TIME = 2024-001T00:00:40
        INTERPOLATION = HERMITE
        INTERPOLATION_DEGREE = \(degree)
        META_STOP
        2024-001T00:00:00 7000 0 0 0 5 0
        2024-001T00:00:20 7000 100.32 0 0 5.08 0
        2024-001T00:00:40 7000 210.24 0 0 6.28 0
        """
        return Data(text.utf8)
    }

    func testOEMInterpolatesInNativeFrameBeforeEarthRotation() throws {
        let eop = try orientation()
        let time = epoch.addingTimeInterval(15)
        let native = State(segment: 0, position: V(7000,75.0759375,0), velocity: V(0,5.0253125,0))
        for frame in Frame.allCases {
            let file = oem(frame: frame.rawValue, degree: 5)
            XCTAssertThrowsError(try DutyGlobeCSV.parse(file))
            let parsed = try DutyGlobeCSV.parse(file, orientation: eop)
            let track = try XCTUnwrap(parsed.tracks.first)
            let expected = try XCTUnwrap(frame.fixed(native, at: time, table: eop))
            let actual = try XCTUnwrap(track.state(at: time))
            compare(actual.position,expected.position,tolerance: 1e-9)
            compare(actual.velocity,expected.velocity,tolerance: 1e-9)
            let point = try XCTUnwrap(track.position(at: time))
            compare(point.ecef,actual.position,tolerance: 1e-8)
            XCTAssertTrue(track.precisionLabel.contains(frame.rawValue))
            XCTAssertNil(track.state(at: epoch.addingTimeInterval(-1)))
            XCTAssertNil(track.state(at: epoch.addingTimeInterval(41)))
        }
        let fixed = try DutyGlobeCSV.parse(oem(frame: "ITRF2014", degree: 5))
        compare(try XCTUnwrap(fixed.tracks.first?.state(at: time)).position,native.position,tolerance: 1e-9)
    }

    func testOEMUnsupportedOrUndersampledOrderDisclosesFallback() throws {
        let time = epoch.addingTimeInterval(10)
        func track(_ order: Int) throws -> DutyGlobe.Track {
            try XCTUnwrap(DutyGlobeCSV.parse(oem(frame: "ITRF", degree: order)).tracks.first)
        }
        let base = try XCTUnwrap(track(3).state(at: time))
        for order in [9, 10] {
            let candidate = try track(order)
            let state = try XCTUnwrap(candidate.state(at: time))
            XCTAssertEqual(state.position,base.position)
            XCTAssertEqual(state.velocity,base.velocity)
            XCTAssertFalse(candidate.precision?.notes.isEmpty ?? true)
        }
    }

    func testRawPVTAndElementValidationAndKeplerConsistency() throws {
        let plan = DutyPrecision.Plan(hours: 1)
        func pvt(_ v: V) throws -> DutyGlobe.Track {
            try DutyClassicalOrbit.track(name: "test", epoch: epoch, positionKM: V(7000,0,0),
                                         velocityKMPS: v, plan: plan)
        }
        for bad in [V(0,0,0), V(-7.4,0,0), V(0,7000,0), V(0,.nan,0)] { XCTAssertThrowsError(try pvt(bad)) }
        let integrated = try pvt(V(0,sqrt(plan.mu/7000),0))
        let analytic = try DutyClassicalOrbit.track(name: "test", epoch: epoch, semiMajorKM: 7000, eccentricity: 0,
                                                   inclination: 0, raan: 0, argument: 0, anomaly: 0, meanAnomaly: true, plan: plan)
        for t in [0.0,1e-4,134.555,3403.2,3599.9999,3600] {
            let date = epoch.addingTimeInterval(t)
            let first = try XCTUnwrap(integrated.state(at: date)), second = try XCTUnwrap(analytic.state(at: date))
            compare(first.position,second.position,tolerance: 1e-6)
            compare(first.velocity,second.velocity,tolerance: 1e-9)
        }
        XCTAssertThrowsError(try DutyPrecision.Plan(hours: 0).validate(at: epoch))
        XCTAssertThrowsError(try DutyPrecision.Plan(hours: 25).validate(at: epoch))
    }

    func testTLEUsesDirectSGP4AtFractionalTimesAndHonorsEOP() throws {
        // Standard public SGP4 verification case 00005.
        let tle = """
        1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753
        2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667
        """
        let snapshot = try DutySatelliteCatalog.parse(Data(tle.utf8), publicOnly: false, received: epoch)
        let item = try XCTUnwrap(snapshot.items.first)
        let day = Int(floor(item.epoch.timeIntervalSince1970/86400))+40587
        let rows = (day...day+2).map { "\($0),0.2,0.1,0.4,0.3" }
        let eop = try Table.parse(Data(([Table.header]+rows).joined(separator: "\n").utf8))
        let dataset = try DutySatelliteCatalog.forecast([item],from: item.epoch,orientation: eop)
        let track = try XCTUnwrap(dataset.tracks.first)
        let t = item.epoch.addingTimeInterval(1831.471)
        let model = try item.model.position(at: t)
        let state = State(segment: 0,position: model.position,velocity: model.velocity)
        let expected = try XCTUnwrap(Frame.teme.fixed(state,at: t,table: eop))
        let computed = try XCTUnwrap(track.state(at: t))
        XCTAssertEqual(computed.position,expected.position)
        XCTAssertEqual(computed.velocity,expected.velocity)
        XCTAssertEqual(track.precision?.epoch,item.epoch)
        XCTAssertThrowsError(try DutySatelliteCatalog.forecast([item],from: item.epoch,orientation: orientation()))
    }

    func testCannotInventStatesFromCSVOrSyntheticTracks() throws {
        let example = DutyGlobe.Dataset.demo(epoch: epoch)
        let csv = try DutyGlobeCSV.parse(DutyGlobeCSV.example(epoch: epoch))
        XCTAssertNil(example.tracks.first?.state(at: epoch))
        XCTAssertNil(csv.tracks.first?.state(at: epoch.addingTimeInterval(30)))
        XCTAssertTrue(csv.tracks.first?.precisionLabel.contains("仅位置") == true)
    }

    func testExternalForceIsOptInAndFailsClosed() throws {
        var plan = DutyPrecision.Plan(model: .j2, hours: 1)
        XCTAssertNil(plan.external)
        let full = epoch...epoch.addingTimeInterval(3600)
        plan.external = .init(components: [.drag], frame: .gcrf, validUTC: full, accelerationKMPS2: { _,_,_ in nil })
        XCTAssertThrowsError(try plan.validate(at: epoch))
        plan.external = .init(components: [.drag], frame: .teme, validUTC: full, accelerationKMPS2: { _,_,_ in nil })
        XCTAssertThrowsError(try plan.validate(at: epoch.addingTimeInterval(1)))
        XCTAssertNoThrow(try plan.validate(at: epoch))
        XCTAssertThrowsError(try DutyClassicalOrbit.track(name: "test", epoch: epoch, positionKM: V(7000,0,0),
                                                          velocityKMPS: V(0,-1,7.49), plan: plan))
    }
}
