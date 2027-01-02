import Foundation
import XCTest
@testable import ShiftCore

/// Engineering test vectors only. No mock ephemerides or force coefficients are
/// placed in the app target or in the user's live data.
final class DutyPrecisionUpgradeTests: XCTestCase {
    typealias V = SIMD3<Double>
    typealias Gravity = DutyPrecision.Gravity
    typealias Plan = DutyPrecision.Plan
    typealias Forces = DutyDynamicsInput
    let epoch = Date(timeIntervalSince1970:1_704_067_200)

    private func compare(_ actual: V, _ expected: V, _ tolerance: Double, line: UInt = #line) {
        let delta = actual-expected
        XCTAssertLessThan(sqrt((delta*delta).sum()), tolerance, line:line)
    }

    private func orientation() throws -> DutyPrecision.Table {
        let text = DutyPrecision.Table.header + "\n60310,0,0,0,0\n60311,0,0,0,0"
        return try DutyPrecision.Table.parse(Data(text.utf8))
    }
    private func field() throws -> Gravity {
        var source = """
        product_type gravity_field
        modelname FIXTURE
        earth_gravity_constant 3.986004418D+14
        radius 6378137
        max_degree 71
        norm fully_normalized
        tide_system zero_tide
        end_of_head

        """
        for n in 2...71 {
            for m in 0...n {
                let c = 1e-8*cos(Double(n)*0.3 + Double(m)*0.2)/Double(n+1)
                let s = 1e-8*sin(0.8*Double(m))/Double(n+1)
                source += "gfc \(n) \(m) \(c) \(s)\n"
            }
        }
        return try Gravity.parse(Data(source.utf8))
    }
    func testIndependentSciPyGradientAndTruncation() throws {
        // Independent five-point Cartesian gradient of a normalized lpmv
        // scalar potential in SciPy 1.17, h=0.02 km. Include sectorial,
        // tesseral and zonal coefficients from n=2...70 and both hemispheres.
        let high = try field()
        XCTAssertEqual(high.originalDegree,71)
        XCTAssertEqual(high.degree,70)
        XCTAssertEqual(high.order,70)
        let a = V(6512.43,-1432.21,2013.134), b = V(-3000.5,6330.25,-345.135)
        var work = [SIMD2<Double>]()
        compare(high.perturbation(at:a,workspace:&work), V(1.548190179043928e-10,-1.778021571610736e-10,5.201798673937348e-11),1e-18)
        let narrow = try high.selecting(degree:60,order:5)
        compare(narrow.perturbation(at:b,workspace:&work),V(-1.05860104791096e-10,2.816298655847e-11,-3.9561952462597e-11),1e-18)
        let zonal = try narrow.selecting(degree:20,order:0)
        compare(zonal.perturbation(at:a,workspace:&work),V(5.502668686e-11,-1.2101438512e-11,1.470994274e-12),1e-18)
        compare(high.perturbation(at:b,workspace:&work),V(-9.203535242485e-11,7.732775191688e-11,-5.857409796953e-11),1e-18)
        for p in [V(0,0,6470),V(0,0,-6470)] {
            let force = high.perturbation(at:p,workspace:&work)
            XCTAssertTrue((force*force).sum().isFinite)
        }
        XCTAssertThrowsError(try high.selecting(degree:71,order:70))
        XCTAssertThrowsError(try high.selecting(degree:5,order:6))
        XCTAssertThrowsError(try high.selecting(degree:5,order:-1))
        XCTAssertEqual(try zonal.selecting(degree:70,order:70).summary, high.summary)
    }

    func testEighthOrderStepAndEmbeddedEstimator() {
        // y'=y, y(0)=1. Halving h should improve the one-step high-order
        // result by approximately 2^9, the embedded difference by 2^8.
        var errors = [Double](), estimates = [Double]()
        for h in [0.5,0.25] {
            var calls = 0
            let pair = DutyPrecision.fehlbergStep(.init(repeating:1), at:0, step:h) { _,y in
                calls += 1
                return y
            }
            XCTAssertEqual(calls,13)
            errors.append(abs(pair.0[0]-exp(h)))
            estimates.append(abs(pair.1[0]))
            XCTAssertLessThan(errors.last!, estimates.last!)
        }
        XCTAssertGreaterThan(errors[0]/errors[1],400)
        XCTAssertGreaterThan(estimates[0]/estimates[1],180)
    }
    func testAdaptive8AgainstIndependentDOP853AfterADay() throws {
        // Same two independent reference states as the 5(4) regression suite.
        let plan = Plan(model:.zonal, solver:.fehlberg,tolerance:.tight)
        let track = try DutyClassicalOrbit.track(name:"TEST",epoch:epoch,positionKM:V(7000,0,0),
                                                 velocityKMPS:V(0,-1,7.49),plan:plan)
        let last = try XCTUnwrap(track.state(at:epoch.addingTimeInterval(86400)))
        let dense = try XCTUnwrap(track.state(at:epoch.addingTimeInterval(1729.25)))
        compare(last.position,V(729.796008641403,-1137.514168001383,-6878.400294271464),1e-5)
        compare(dense.position,V(-248.783265211854,2189.721042666019,6662.842010773915),1e-6)
        compare(last.velocity,V(-1.543509556751,-7.368400755659,1.070646515644),1e-8)
        XCTAssertTrue(track.precision?.method.contains("Fehlberg") == true)
        XCTAssertTrue(track.precision?.notes.contains { $0.contains("自适应重试") } == true)
    }

    private func input(drag: Bool = false, radiation: Bool = false, third: Bool = false) -> String {
        var rows = [String]()
        for i in 0...12 {
            let time = Double(300*i)
            var cols = [#""utc":"\#(epoch.addingTimeInterval(time).ISO8601Format())""#]
            if drag { cols.append(#""density_kg_m3":1e-12,"height_km":621.863,"scale_height_km":200"#) }
            if radiation || third {
                cols.append(#""sun_km":[149597870.7,\#(30*time),0],"sun_km_s":[0,30,0]"#)
            }
            if third { cols.append(#""moon_km":[384400,\#(time),0],"moon_km_s":[0,1,0]"#) }
            rows.append("{"+cols.joined(separator:",")+"}")
        }
        let pressure = radiation ? #""cr":1.3,"srp_area_m2":2,"# : ""
        let atmosphere = drag ? #""density_source":"test","drag_area_m2":2,"cd":2,"# : ""
        return """
        {"object":"TEST","source":"test","frame":"GCRF","mass_kg":100,"third_body":\(third),
        \(pressure)\(atmosphere)"rows":[\(rows.joined(separator:","))]}
        """
    }
    private func forces(drag: Bool = false, radiation: Bool = false, third: Bool = false) throws -> Forces {
        try Forces.parse(Data(input(drag:drag,radiation:radiation,third:third).utf8))
    }
    func testThirdBodyDifferentialAndSolarEclipse() throws {
        let p = V(7000,0,0), sun = V(149_597_870.7,0,0), axis = V(0,0,1)
        let radiation = try forces(radiation:true)
        let day = try radiation.acceleration(at:epoch,position:p,velocity:.zero,pole:axis,spin:0)
        let ratio = sun.x / (sun.x-p.x)
        compare(day,V(-4.56e-9*1.3*2/100*ratio*ratio,0,0),1e-20)
        let night = try radiation.acceleration(at:epoch,position:-p,velocity:.zero,pole:axis,spin:0)
        XCTAssertEqual(night,.zero)
        let q = V(-sqrt(7000*7000 - 6378.137*6378.137),6378.137,0)
        XCTAssertTrue((0.45...0.55).contains(Forces.sunlight(at:q,sun:sun)))
        let third = try forces(third:true)
        let output = try third.acceleration(at:epoch, position:p, velocity:.zero,pole:axis,spin:0)
        func reference(_ distance: Double, _ gm: Double) -> Double {
            gm / pow(distance-7000,2) - gm / pow(distance,2)
        }
        let expected = reference(sun.x,132_712_440_041.27942) + reference(384400,4902.800118)
        compare(output,V(expected,0,0),1e-20)
        XCTAssertEqual(Forces.thirdBodyAcceleration(.zero,body:sun,mu:132_712_440_041.2),.zero)
    }

    func testDragUsesCorotationAndEllipsoidalHeight() throws {
        let drag = try forces(drag:true)
        let p = V(7000,0,0), pole = V(0,0,1), spin = 7.292115e-5
        let v = V(0,spin*7000,0)
        XCTAssertEqual(try drag.acceleration(at:epoch, position:p,velocity:v,pole:pole,spin:spin),.zero)
        let a = try drag.acceleration(at:epoch.addingTimeInterval(150),position:p,velocity:v+V(0,7,0),pole:pole,spin:spin)
        compare(a,V(0,-9.8e-10,0),1e-20)
        XCTAssertThrowsError(try drag.acceleration(at:epoch,position:V(7300,0,0),velocity:v,pole:pole,spin:spin))
        XCTAssertThrowsError(try drag.acceleration(at:epoch.addingTimeInterval(-1),position:p,velocity:v,pole:pole,spin:spin))
    }

    func testExternalInputsFailClosedOnMismatchOrMissingFields() throws {
        let text = input(drag:true,radiation:true,third:true)
        let data = try Forces.parse(Data(text.utf8))
        XCTAssertEqual(data.count,13)
        XCTAssertThrowsError(try data.validate(for:"Other",frame:.gcrf,epoch:epoch,duration:3600))
        XCTAssertThrowsError(try data.validate(for:"TEST",frame:.eme2000,epoch:epoch,duration:3600))
        XCTAssertThrowsError(try data.validate(for:"TEST",frame:.gcrf,epoch:epoch,duration:3601))
        for (a,b) in [("GCRF","TEME"),("1e-12","-1"),("149597870.7","0"),("density_source","note"),
                      ("sun_km_s","wrong"),("00:05:00Z","00:00:00Z"),("mass_kg","mass_g"),("scale_height_km","scale")] {
            XCTAssertThrowsError(try Forces.parse(Data(text.replacingOccurrences(of:a,with:b).utf8)),a)
        }
        XCTAssertThrowsError(try forces())
        XCTAssertThrowsError(try Plan(model:.kepler,frame:.gcrf,orientation:orientation(),environment:data).validate(at:epoch))
        XCTAssertThrowsError(try Plan(model:.j2,frame:.gcrf,environment:data).validate(at:epoch))
    }
    func testExternalTermsAffectOnlyExplicitForecast() throws {
        let eop = try orientation()
        XCTAssertTrue(eop.status(at:epoch).contains("有效"))
        XCTAssertEqual(eop.status(at:epoch.addingTimeInterval(90_000)),"超出有效期")
        var plan = Plan(model:.j2,frame:.gcrf,orientation:eop,hours:1,solver:.fehlberg)
        func solve(_ p: Plan) throws -> DutyGlobe.Track {
            try DutyClassicalOrbit.track(name:"TEST",epoch:epoch,positionKM:V(7000,0,0),velocityKMPS:V(0,0,7.546),plan:p)
        }
        let base = try solve(plan)
        plan.environment = try forces(drag:true,radiation:true,third:true)
        let changed = try solve(plan)
        XCTAssertNotEqual(changed.samples.last?.state?.position,base.samples.last?.state?.position)
        XCTAssertEqual(changed.samples.first?.state?.position,base.samples.first?.state?.position)
        XCTAssertTrue(changed.precision?.notes.contains { $0.contains("日月引力") && $0.contains("太阳光压") } == true)
        XCTAssertNil(changed.state(at:epoch.addingTimeInterval(3601)))
    }
}
