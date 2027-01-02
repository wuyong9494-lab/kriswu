import XCTest
@testable import ShiftCore

final class DutyImagingRankTests: XCTestCase {
    private typealias Rank = DutyImagingRank
    private typealias Point = DutyGlobe.Point
    private typealias Report = DutyImaging.Report
    private let epoch = Date(timeIntervalSince1970:1_767_225_600) // 2026-01-01 00:00 UTC
    private let a = "JL-1 GAOFEN 01"
    private let b = "JL-1 KUANFU 02"

    private func track(_ name: String, offset: Double) -> DutyGlobe.Track {
        .init(name:name,samples:[
            .init(date:epoch.addingTimeInterval(offset-100),point:.init(latitude:0,longitude:-5,altitude:500)),
            .init(date:epoch.addingTimeInterval(offset+100),point:.init(latitude:0,longitude:5,altitude:500))
        ])
    }

    private func fixture() throws -> Report {
        let targets = [
            DutyGlobe.Station(name:"北",point:Point(latitude:1,longitude:0)),
            DutyGlobe.Station(name:"南",point:Point(latitude:-1,longitude:0))
        ]
        let span = epoch.addingTimeInterval(-200)...epoch.addingTimeInterval(4_000)
        let limits = DutyImaging.Limits(left:40,right:40,pitch:20,sun:-90)
        return try DutyImaging.solve(tracks:[track(a,offset:0),track(b,offset:3600)],
                                     targets:targets,interval:span,limits:limits,
                                     sensors:[b:.init(focalMM:2_000,pixelMicrons:4)])
    }

    private func weather(_ point: Point, minute: Int = 0) -> Rank.Weather {
        let stamp = Int(epoch.timeIntervalSince1970)
        let received = epoch.addingTimeInterval(-120)
        let list: [Int:DutyCloudCover.Forecast] = [
            stamp:.init(time:epoch.addingTimeInterval(Double(minute)*60),total:80,low:nil,mid:nil,high:nil),
            stamp+3600:.init(time:epoch.addingTimeInterval(3600),total:0,low:nil,mid:nil,high:nil)
        ]
        return [Rank.Location(point):.init(received:received,grid:point,forecasts:list,time:received,
                                            intervalMinutes:15,total:100,low:nil,mid:nil,high:nil)]
    }

    func testExistingSortModesPreserveAllWindowsAndConsistentOrder() throws {
        let report = try fixture()
        XCTAssertEqual(report.candidates.count,4)
        let original = report.candidates.map(\.id)
        let baseline: [(Rank.Order,DutyImaging.Order)] = [
            (.time,.time),(.roll,.roll),(.span,.span),(.light,.light),(.balance,.balance),(.name,.name)
        ]
        for (order,old) in baseline {
            let values = Rank(order:order).matches(report,query:"",weather:[:],now:epoch)
            XCTAssertEqual(values.map(\.id),old.ordered(report.candidates).map(\.id))
        }
        for option in Rank.Order.allCases {
            let values = Rank(order:option).matches(report,query:"",weather:[:],now:epoch)
            XCTAssertEqual(Set(values.map(\.id)),Set(original))
        }
        XCTAssertEqual(report.candidates.map(\.id),original)
    }

    func testSideSeriesTargetAndSearchComposeWithoutRecomputingGeometry() throws {
        let report = try fixture()
        var rank = Rank(order:.opening,side:.left,series:.gaofen,target:"北")
        let matches = rank.matches(report,query:"gaofen",weather:[:],now:epoch)
        XCTAssertEqual(matches.count,1)
        XCTAssertEqual(matches.first?.row.track,a)
        XCTAssertLessThan(try XCTUnwrap(matches.first?.row.best.roll),0)
        rank.minLight = 90
        XCTAssertTrue(rank.matches(report,query:"",weather:[:],now:epoch).isEmpty)
        rank.minLight = nil
        rank.target = "南"
        XCTAssertTrue(rank.matches(report,query:"",weather:[:],now:epoch).isEmpty)
        rank.side = .right
        XCTAssertEqual(rank.matches(report,query:"",weather:[:],now:epoch).count,1)
        XCTAssertTrue(Rank.Side.left.accepts(-0.0005))
        XCTAssertTrue(Rank.Side.right.accepts(0.0005))
        XCTAssertTrue(Rank.Side.zero.accepts(0))
        XCTAssertFalse(Rank.Side.left.accepts(-0.000499))
    }

    func testUnknownOpticsAlwaysFollowMeasuredInputs() throws {
        let report = try fixture()
        var rank = Rank(order:.resolution)
        let values = rank.matches(report,query:"",weather:[:],now:epoch)
        XCTAssertEqual(values.map(\.row.track),[b,b,a,a])
        rank.order = .weighted
        rank.weights = [.resolution:1]
        let scores = rank.matches(report,query:"",weather:[:],now:epoch)
        let first = try XCTUnwrap(scores.first)
        let gsd = try XCTUnwrap(first.row.groundSampleM)
        XCTAssertEqual(try XCTUnwrap(first.score),100/(1+gsd),accuracy:1e-8)
        XCTAssertNil(scores.last?.score)
        rank.weights = [.resolution:0]
        XCTAssertTrue(rank.matches(report,query:"",weather:[:],now:epoch).allSatisfy { $0.score == nil })
    }

    func testOnlySamePointFreshForecastsContributeEvenWhenThresholdIs100() throws {
        let report = try fixture(), point = try XCTUnwrap(report.targets.first?.point)
        let now = epoch.addingTimeInterval(-60), inputs = weather(point)
        var rank = Rank(order:.cloud)
        let values = rank.matches(report,query:"",weather:inputs,now:now)
        XCTAssertEqual(values.map(\.forecast?.total),[0,80,nil,nil])
        XCTAssertEqual(values.first?.row.target.name,"北")
        rank.maxCloud = 100
        XCTAssertEqual(rank.matches(report,query:"",weather:inputs,now:now).count,2)
        rank.maxCloud = 0
        XCTAssertEqual(rank.matches(report,query:"",weather:inputs,now:now).map(\.row.track),[b])
        XCTAssertTrue(rank.matches(report,query:"",weather:[:],now:now).isEmpty)
        XCTAssertTrue(rank.matches(report,query:"",weather:inputs,now:epoch.addingTimeInterval(1800)).isEmpty)
        var wrong = point
        wrong.altitude = 0.5
        XCTAssertTrue(rank.matches(report,query:"",weather:weather(wrong),now:now).isEmpty)
        rank.maxCloud = 100
        XCTAssertEqual(rank.matches(report,query:"",weather:weather(point,minute:31),now:now).count,1)
    }

    func testWeightsDiscloseScoresAndExcludeKnownConflicts() throws {
        let report = try fixture(), point = try XCTUnwrap(report.targets.first?.point)
        let now = epoch.addingTimeInterval(-60), inputs = weather(point)
        var rank = Rank(order:.weighted)
        rank.weights = [.early:1,.cloud:4]
        let rows = rank.matches(report,query:"",weather:inputs,now:now)
        let top = try XCTUnwrap(rows.first)
        XCTAssertEqual(top.row.track,b)
        XCTAssertEqual(rows.compactMap(\.score).count,2)
        var row = top.row
        let parts = try XCTUnwrap(rank.contributions(for:row,interval:report.interval,cloud:0))
        XCTAssertEqual(try XCTUnwrap(parts[.cloud]),80,accuracy:1e-8)
        XCTAssertEqual(try XCTUnwrap(top.score),parts.values.reduce(0,+),accuracy:1e-8)
        let narrowed = rank.matches(report,query:b,weather:inputs,now:now)
        XCTAssertEqual(narrowed.first?.score,top.score)
        row.pointing = .init(offset:12,inside:false,gap:0,intersection:nil,missKM:nil)
        XCTAssertNil(rank.contributions(for:row,interval:report.interval,cloud:0))
    }

    func testSelectedTrackBoundsDoNotUseAnUnselectedEpoch() throws {
        let tracks = [track(a,offset:0),track(b,offset:3600)]
        XCTAssertNil(DutyImagingDates.bounds(tracks,selected:[]))
        let span = try XCTUnwrap(DutyImagingDates.bounds(tracks,selected:[b]))
        XCTAssertEqual(span.lowerBound,epoch.addingTimeInterval(3500))
        XCTAssertEqual(span.upperBound,epoch.addingTimeInterval(3700))
    }

    func testCustomUTCUsesExactOriginalAndValidatesDuration() throws {
        let start = epoch.addingTimeInterval(0.00000024)
        let span = start...start.addingTimeInterval(25)
        let from = DutySTK.stamp(start), to = DutySTK.stamp(span.upperBound)
        XCTAssertEqual(DutyImagingDates.resolve(from,to,original:span),span)
        let changed = DutyImagingDates.resolve(from,"1 Jan 2026 00:00:10.125",original:span)
        XCTAssertEqual(changed?.lowerBound,start)
        XCTAssertEqual(changed?.upperBound,epoch.addingTimeInterval(10.125))
        XCTAssertNil(DutyImagingDates.resolve(to,from,original:span))
        XCTAssertNil(DutyImagingDates.resolve(from,"2026-01-08T00:00:01Z",original:nil))
        XCTAssertNil(DutyImagingDates.resolve("bogus",to,original:span))
    }
}
