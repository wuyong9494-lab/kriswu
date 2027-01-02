import Foundation
import XCTest
@testable import ShiftCore

/// Analytic test vectors only. These exercise the comparison code, not the
/// accuracy of an operational orbit or a particular STK configuration.
final class DutySTKBatchTests: XCTestCase {
    typealias B = DutySTKBatch
    typealias S = DutySTK
    typealias V = SIMD3<Double>
    typealias Site = DutyGlobe.Station
    let t = Date(timeIntervalSince1970: 1_767_225_600)
    let a = "Flight A · 00042", b = "Flight B · A1234"

    private func utc(_ seconds: Double = 0) -> String { S.stamp(t.addingTimeInterval(seconds)) }
    private func track(_ name: String, p: V = V(7000,0,0), v: V = V(0,7,0)) -> DutyGlobe.Track {
        let samples = [-10.0,0,1,10].map { dt -> DutyGlobe.Sample in
            let xyz = p + v * dt
            let state = DutyGlobeOEM.State(segment: 1, position: xyz, velocity: v)
            return .init(date: t.addingTimeInterval(dt), point: DutyGlobeOEM.State.geodetic(xyz), state: state)
        }
        return .init(name: name, samples: samples)
    }

    private func file(_ text: String, _ filename: String = "reference.csv") -> (String,Data) {
        (filename,Data(text.utf8))
    }

    func testInterleavedPairsUnitsAndPhysicalLineNumbers() throws {
        let origin = Site(name: "Origin",point:.init(latitude:0,longitude:0))
        let far = Site(name: "Far, West",point:.init(latitude:0,longitude:180))
        let scope = B.Scope(tracks:[track(a),track(b)],sites:[far,origin])
        let slant = hypot(621.863,7.0)
        let csv = """
        # analytic
        NORAD,Facility,Revolution,Time (UTCG),Range (km)
        42,origin,7,\(utc(1)),\(slant)
        A1234,"Far, West",5,\(utc()),13378.137
        42,"Far, West",6,\(utc()),13378.137
        42,origin,6,\(utc()),621.863
        """
        XCTAssertThrowsError(try S.parse(Data(csv.utf8)))
        let items = try B.read([file(csv)],scope:scope)
        XCTAssertEqual(items.map(\.id),[0,1,2])
        XCTAssertEqual(items.map(\.track),[a,b,a])
        XCTAssertEqual(items.map(\.site),[origin.name,far.name,far.name])
        XCTAssertEqual(items.first?.report.rows.map(\.line),[6,3])
        let output = try B.execute(items,scope:scope,context:.init())
        XCTAssertTrue(output.valid)
        XCTAssertEqual(output.successes,3)
        XCTAssertEqual(output.rows,4)
        let result = try XCTUnwrap(output.entries.first?.result)
        XCTAssertEqual(result.rows.map(\.revolution),[6,7])
        XCTAssertEqual(try XCTUnwrap(result.summary.first?.maximum),0,accuracy:1e-7)
        XCTAssertThrowsError(try B.read([file(csv+"\n42,origin,7,\(utc()),621.863")],scope:scope))
    }

    func testOnlyUniqueIdentitiesResolveAndManualMismatchStaysFlagged() throws {
        XCTAssertEqual(B.catalogID(" NORAD 42 "), "00042")
        XCTAssertEqual(B.catalogID("Flight B · a1234"), "A1234")
        XCTAssertTrue(B.equivalent("101234",b))
        XCTAssertTrue(B.equivalent("J0000","180000"))
        XCTAssertTrue(B.equivalent("P0000","230000"))
        XCTAssertTrue(B.equivalent("Z9999","339999"))
        XCTAssertFalse(B.equivalent("O1234","231234"))
        for label in ["0","I1234","O1234","42A","-22","0000000001","x · 123-extra"] {
            XCTAssertNil(B.catalogID(label))
        }
        XCTAssertFalse(B.equivalent("Flight A", "Flight AB · 00042"))
        XCTAssertFalse(B.equivalent("Flight A · 00043",a))
        let scope = B.Scope(tracks:[track(a),track("Duplicate · 00042"),track(b)],sites:[])
        let known = "Satellite,UTC,x (km),y (km),z (km)\n42,\(utc()),7000,0,0\nFlight B,\(utc()),7000,0,0"
        let unknown = "UTC,x (km),y (km),z (km)\n\(utc()),7000,0,0"
        var items = try B.read([file(known),file(unknown,"Flight B.csv")],scope:scope)
        XCTAssertEqual(items.map(\.resolved),[false,true,false])
        let output = try B.execute(items,scope:scope,context:.init())
        XCTAssertEqual(output.skipped,2)
        XCTAssertEqual(output.successes,1)
        XCTAssertFalse(output.valid)
        XCTAssertNotNil(output.entries.first?.failure)
        items[0].track = b
        let forced = try B.execute(items,scope:scope,context:.init())
        let warning = try XCTUnwrap(forced.entries.first?.result)
        XCTAssertFalse(warning.warnings.isEmpty)
        XCTAssertFalse(warning.withinLimits)
        XCTAssertEqual(warning.failed,0)
    }

    func testMalformedGroupsAndOversizedBatchesFailBeforeSolving() throws {
        let scope = B.Scope(tracks:[],sites:[])
        let header = "Satellite,Target,Rev,UTC,Range (m)\n"
        let row = "A,Point,4,\(utc()),30"
        let ok = file(header+row)
        XCTAssertThrowsError(try B.read([],scope:scope))
        XCTAssertThrowsError(try B.execute([],scope:scope,context:.init()))
        XCTAssertThrowsError(try B.read(Array(repeating:ok,count:B.fileCount+1),scope:scope))
        let big = Data(repeating:0,count:S.maxBytes)
        XCTAssertThrowsError(try B.read([("a",big),("b",big),ok],scope:scope))
        let groups = (0..<B.groupLimit).map { "A\($0),Point,4,\(utc()),30" }.joined(separator:"\n")
        XCTAssertThrowsError(try B.read([file(header+groups),ok],scope:scope))
        for bad in ["A,,4","A,Point,-1","A,Point,1.2",",Point,3","A,Point,1000000000"] {
            XCTAssertThrowsError(try B.read([ok,file(header+bad+",\(utc()),30","broken.csv")],scope:scope)) {
                XCTAssertTrue($0.localizedDescription.contains("broken.csv"))
            }
        }
    }

    func testRTNUsesRotatingFrameCorrectionAndSignedReferenceAxes() throws {
        // Reference is on +X, moving north. A radial velocity must not tilt T.
        let csv = "UTC,x (m),y (m),z (m),vx (m/s),vy (m/s),vz (m/s)\n\(utc()),7000000,0,0,123,0,7500"
        let reference = try S.parse(Data(csv.utf8))
        let local = track(a,p:V(7000.0005,0.002,-0.003),v:V(0.123,0,7.5))
        let result = try S.compare(reference,track:local)
        let d = try XCTUnwrap(result.rows.first?.residuals)
        let earth = 7_000_000 * 7.2921150e-5
        let length = hypot(earth,7500)
        let along = try XCTUnwrap(d[.inTrack]), normal = try XCTUnwrap(d[.normal])
        XCTAssertEqual(along,(2*earth-3*7500)/length,accuracy:1e-9)
        XCTAssertEqual(normal,(-2*7500-3*earth)/length,accuracy:1e-9)
        XCTAssertEqual(try XCTUnwrap(d[.radial]),0.5,accuracy:1e-8)
        XCTAssertEqual(d[.along],-3)
        XCTAssertEqual(d[.cross],-2)
        XCTAssertEqual(try XCTUnwrap(d[.position]),sqrt(13.25),accuracy:1e-8)
        XCTAssertEqual(along*along+normal*normal,13,accuracy:1e-9)
        XCTAssertEqual(d[.velocity],0)
        let degenerate = csv.replacingOccurrences(of:"123,0,7500",with:"123,-\(earth),0")
        let invalid = try S.compare(S.parse(Data(degenerate.utf8)),track:local)
        XCTAssertEqual(invalid.flagged,1)
        XCTAssertNil(invalid.rows.first?.residuals[.normal])
        XCTAssertNil(invalid.rows.first?.residuals[.inTrack])
    }

    func testWindowLimitsAndUnavailableOrSimulatedTracksStayUnverified() throws {
        let far = Site(name:"Far",point:.init(latitude:0,longitude:179))
        let scope = B.Scope(tracks:[track(a),track("SIM-01")],sites:[far])
        let windows = """
        Satellite,Target,Start UTC,Stop UTC
        42,Far,\(utc()),\(utc(2))
        SIM-01,Far,\(utc()),\(utc(2))
        """
        let items = try B.read([file(windows)],scope:scope)
        let range = t...t.addingTimeInterval(5)
        XCTAssertThrowsError(try B.execute(items,scope:scope,context:.init()))
        XCTAssertThrowsError(try B.execute(items,scope:scope,context:.init(interval:range,elevation:91)))
        let long = t...t.addingTimeInterval(129 * 86400)
        XCTAssertThrowsError(try B.execute(items,scope:scope,context:.init(interval:long)))
        let output = try B.execute(items,scope:scope,context:.init(interval:range))
        XCTAssertFalse(output.valid)
        XCTAssertEqual(output.skipped,1)
        XCTAssertNotNil(output.entries.last?.failure)
        let unmatched = try XCTUnwrap(output.entries.first?.result)
        XCTAssertEqual(unmatched.missing,1)
        let empty = S.Trace(result:unmatched,metric:.start,epoch:nil)
        XCTAssertNil(empty.worst)
        XCTAssertNil(empty.bounds)
        XCTAssertTrue(empty.samples.isEmpty)
        XCTAssertFalse(empty.hints.isEmpty)
    }

    func testImagingUsesComputedPairsAndPerReportRollConvention() throws {
        let targets = [Site(name:"North",point:.init(latitude:1,longitude:0)),
                       Site(name:"South",point:.init(latitude:-1,longitude:0))]
        let imaging = try DutyImaging.solve(tracks:[track(a),track(b)],targets:targets,
                                          interval:t.addingTimeInterval(-10)...t.addingTimeInterval(10),maxRoll:40)
        let scope = B.Scope(tracks:[],sites:[],imaging:imaging)
        XCTAssertFalse(scope.needsInterval)
        XCTAssertEqual(imaging.candidates.count,4)
        var csv = "Satellite,Target,Rev,Start UTC,Stop UTC,Roll (deg)"
        for (i,candidate) in imaging.candidates.enumerated() {
            let start = S.stamp(candidate.window.start), end = S.stamp(candidate.window.end)
            let signed = i.isMultiple(of:2) ? -candidate.best.roll : candidate.best.roll
            csv += "\n\(candidate.track),\(candidate.target.name),\(i),\(start),\(end),\(signed)"
        }
        var items = try B.read([file(csv)],scope:scope)
        XCTAssertTrue(items.allSatisfy(\.resolved))
        let wrongSign = try B.execute(items,scope:scope,context:.init())
        XCTAssertEqual(wrongSign.entries.compactMap(\.result?.failed),[1,0,1,0])
        for i in items.indices { items[i].leftPositive = i.isMultiple(of:2) }
        let corrected = try B.execute(items,scope:scope,context:.init())
        XCTAssertEqual(corrected.skipped,0)
        XCTAssertEqual(corrected.entries.compactMap(\.result?.failed),[0,0,0,0])
        XCTAssertEqual(corrected.entries.compactMap(\.result?.rows.first?.revolution),[0,1,2,3])
        XCTAssertFalse(corrected.valid) // The deliberately short source interval clips both edges.
    }

    func testTraceSeparatesRevolutionsFromElapsedHours() throws {
        let seconds = [-1.0,0,120,3599,3600]
        var rows = seconds.enumerated().map { index, offset in
            S.Difference(id:index,time:t.addingTimeInterval(offset),residuals:[.roll:-0.02])
        }
        let elapsed = S.Trace(result:.init("Angles",rows,conditions:[]),metric:.roll,epoch:t)
        XCTAssertFalse(elapsed.byOrbit)
        XCTAssertEqual(elapsed.buckets.map(\.id),[-1,0,1])
        XCTAssertEqual(elapsed.buckets.map(\.failures),[1,3,1])
        XCTAssertEqual(elapsed.referenceEpoch,t)
        XCTAssertTrue(elapsed.hints.contains { $0.contains("同向") })
        rows[0].revolution = 27
        rows[1].revolution = 27
        rows[2].revolution = 28
        rows[3].revolution = 28
        rows[3].residuals[.roll] = 0.01
        let orbit = S.Trace(result:.init("Angles",rows,conditions:[]),metric:.roll,epoch:t)
        XCTAssertTrue(orbit.byOrbit)
        XCTAssertEqual(orbit.buckets.map(\.id),[-1,27,28])
        XCTAssertEqual(orbit.buckets.map(\.failures),[1,2,1])
        XCTAssertEqual(try XCTUnwrap(orbit.buckets.last?.rms),sqrt(0.00025),accuracy:1e-10)
    }

    func testTraceRetainsPositiveAndNegativeSpikesInOneDisplayBin() {
        var rows = [S.Difference]()
        for i in 0..<1200 {
            let value: Double = i == 401 ? -32 : (i == 402 ? 19 : 0)
            rows.append(.init(id:i,time:t.addingTimeInterval(Double(i)),residuals:[.normal:value]))
        }
        let trace = S.Trace(result:.init("RTN",rows,conditions:[]),metric:.normal,epoch:nil)
        XCTAssertLessThanOrEqual(trace.samples.count,600)
        XCTAssertEqual(trace.worst?.value,-32)
        XCTAssertTrue(trace.samples.contains { $0.value == 19 })
        XCTAssertTrue(trace.samples.contains { $0.value == -32 })
        XCTAssertTrue(zip(trace.samples,trace.samples.dropFirst()).allSatisfy { $0.id < $1.id })
        XCTAssertEqual(trace.bounds,t...t.addingTimeInterval(1199))
        XCTAssertEqual(trace.buckets.first?.count,1200)
        XCTAssertEqual(trace.buckets.first?.failures,2)
    }

    private func exportBatch() throws -> B.Output {
        let site = Site(name:"Private Station",point:.init(latitude:0,longitude:0))
        let scope = B.Scope(tracks:[track(a),track(b)],sites:[site])
        let fixed = """
        Satellite,UTC,Rev,x (m),y (m),z (m)
        42,\(utc()),12,6999997,0,0
        A1234,\(utc()),13,7000000,0,0
        A1234,\(utc(1)),13,7000000,7000,0
        Unknown,\(utc()),13,7000000,0,0
        """
        let ranges = "Satellite,Target,UTC,Range (m)\n42,Private Station,\(utc()),621843"
        let input = try B.read([file(fixed,"=PRIVATE(1,2).csv"),file(ranges,"@sensitive.tsv")],scope:scope)
        return try B.execute(input,scope:scope,context:.init())
    }

    func testBatchExportKeepsRowProvenanceMissingCellsAndSafeStrings() throws {
        let output = try exportBatch()
        XCTAssertEqual(output.skipped,1)
        XCTAssertEqual(output.successes,1)
        XCTAssertEqual(output.rows,4)
        // 3 m / 1 m is more severe than 20 m / 10 m.
        XCTAssertEqual(output.worst?.id,0)
        let summary = B.sheets(output,details:false)
        let all = B.sheets(output,details:true)
        XCTAssertEqual(summary.count,2)
        XCTAssertEqual(all.count,3)
        XCTAssertEqual(summary,Array(all.prefix(2)))
        for sheet in all {
            XCTAssertTrue(sheet.rows.allSatisfy { $0.count == sheet.headers.count },sheet.name)
        }
        let first = try XCTUnwrap(summary.first)
        XCTAssertEqual(first.rows.count,4)
        let csv = String(decoding:DutyOrbitExchange.csv(first),as:UTF8.self)
        XCTAssertTrue(csv.contains("\"'=PRIVATE(1,2).csv\""))
        XCTAssertTrue(csv.contains("'@sensitive.tsv"))
        let details = try XCTUnwrap(all.last)
        XCTAssertEqual(details.rows.count,4)
        let line = try XCTUnwrap(details.headers.firstIndex(of:"参考行"))
        let rev = try XCTUnwrap(details.headers.firstIndex(of:"报告圈次"))
        let range = try XCTUnwrap(details.headers.firstIndex(of:"斜距 Δ m"))
        XCTAssertEqual(details.rows.map { $0[line] },["2","3","4","2"])
        XCTAssertEqual(details.rows.map { $0[rev] },["12","13","13",""])
        XCTAssertEqual(details.rows.first?[range],"")
        XCTAssertEqual(try XCTUnwrap(details.rows.last.flatMap { Double($0[range]) }),20,accuracy:1e-6)
        let workbook = WuMindXLSXExporter.makeWorkbook(sheets:all)
        XCTAssertTrue(workbook.starts(with:[80,75]))
        XCTAssertNil(workbook.range(of:Data("<f>".utf8)))
    }

    func testHistoryIsRedactedAndRMSWeightedByPointCount() throws {
        let output = try exportBatch()
        let history = B.History(output,version:"2.0",date:t)
        let data = try JSONEncoder().encode(history)
        let text = String(decoding:data,as:UTF8.self).replacingOccurrences(of:history.id.uuidString,with:"")
        for secret in ["PRIVATE","sensitive",a,b,"Unknown","Private Station","621843","6999997",utc()] {
            XCTAssertFalse(text.contains(secret),secret)
        }
        let saved = try JSONDecoder().decode(B.History.self,from:data)
        XCTAssertEqual(saved.id,output.id)
        XCTAssertEqual(saved.total,4)
        XCTAssertEqual(saved.passed,1)
        XCTAssertEqual(saved.skipped,1)
        XCTAssertEqual(saved.catalogIDs,["00042","A1234"])
        let one = try XCTUnwrap(saved.forObject("42"))
        XCTAssertEqual(one.total,2)
        XCTAssertEqual(one.passed,0)
        XCTAssertEqual(one.metrics.first { $0.name == S.Metric.x.rawValue }?.rms ?? -1,3,accuracy:1e-10)
        let two = try XCTUnwrap(saved.forObject("101234"))
        XCTAssertEqual(two.total,1)
        XCTAssertEqual(two.passed,1)
        XCTAssertEqual(two.metrics.first { $0.name == S.Metric.x.rawValue }?.rms,0)
        XCTAssertNil(saved.forObject("99999"))
        let x = try XCTUnwrap(saved.metrics.first { $0.name == S.Metric.x.rawValue })
        XCTAssertEqual(x.count,3)
        XCTAssertEqual(x.failed,1)
        XCTAssertEqual(x.peak,3)
        XCTAssertEqual(x.rms,sqrt(3),accuracy:1e-10)
    }
}
