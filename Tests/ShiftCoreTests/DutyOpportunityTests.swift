import Foundation
import XCTest
@testable import ShiftCore

final class DutyOpportunityTests: XCTestCase {
    private typealias Board = DutyOpportunity
    private typealias Point = DutyGlobe.Point
    private typealias Candidate = DutyImaging.Candidate
    private typealias Site = DutyGlobe.Station
    private let zero = Date(timeIntervalSince1970:1_767_225_600)
    private func time(_ t:Double) -> Date { zero.addingTimeInterval(t) }
    private func arc(_ name:String,_ delay:Double) -> DutyGlobe.Track {
        .init(name:name,samples:[.init(date:time(delay-100),point:Point(latitude:0,longitude:-5,altitude:500)),
                                 .init(date:time(delay+100),point:Point(latitude:0,longitude:5,altitude:500))])
    }

    private func candidates() throws -> [Candidate] {
        let site = Site(name:"P",point:Point(latitude:1,longitude:0))
        let tracks = [arc("B",10),arc("A",0),arc("C",20)]
        let rows = try DutyImaging.solve(tracks:tracks,targets:[site],interval:time(-120)...time(130),maxRoll:45).candidates
        guard rows.count == 3 else { throw DutyImaging.Issue("expected 3 windows") }
        return rows
    }
    private func edit(_ row:Candidate, roll:Double, angle:Double, sun:Double) -> Candidate {
        let g = row.best
        let best = DutyImaging.Geometry(instant:g.instant,satellite:g.satellite,roll:roll,pitch:g.pitch,
                                        offNadir:angle,incidence:g.incidence,range:g.range,sunElevation:sun,
                                        sunAzimuth:g.sunAzimuth,direction:g.direction,basis:g.basis)
        return Candidate(pass:row.pass,window:row.window,sensor:row.sensor,best:best,footprint:nil)
    }

    func testGoalsAndDeltasStayOnTarget() throws {
        let source = try candidates()
        let rows = [edit(source[2],roll:-3,angle:7,sun:21),edit(source[0],roll:20,angle:20,sun:20),
                    edit(source[1],roll:2,angle:9,sun:45)]
        var q = Board.initial(rows)
        XCTAssertEqual(q.target,"P")
        func evaluate() throws -> Board { try Board.evaluate(rows,region:nil,query:q) }
        let result = try evaluate()
        XCTAssertEqual(result.matches,[1,2,0])
        XCTAssertEqual(result.a,1)
        XCTAssertEqual(result.b,0)
        let delta = try XCTUnwrap(result.delta)
        XCTAssertEqual(delta.rollMagnitude,-17)
        XCTAssertEqual(delta.offNadir,-13)
        XCTAssertTrue(delta.reverses)
        XCTAssertEqual(delta.seconds,20,accuracy:0.01)
        XCTAssertEqual(delta.sun,1)
        q.goal = .sunlight
        XCTAssertEqual(try evaluate().b,2)
        q.goal = .earliest
        XCTAssertTrue(try evaluate().anchorIsBest)
        XCTAssertEqual(try evaluate().b,2)
        q.manualA = 2
        q.manualB = 1
        XCTAssertEqual(try evaluate().delta?.seconds ?? 0,-10,accuracy:0.01)
        q.manualB = 2
        XCTAssertNotEqual(try evaluate().b,2)
        q.manualA = -1
        q.manualB = 40
        XCTAssertFalse(try evaluate().manualA)
        XCTAssertFalse(try evaluate().manualB)
    }

    func testCenterFilterPreservesOriginalTimesAndUnknownEvidence() throws {
        let raw = try candidates()
        var rows = raw.enumerated().map { edit($0.element,roll:0,angle:0,sun:Double($0.offset*10)) }
        rows[1].pointing = .init(offset:7,inside:false,gap:1,intersection:nil,missKM:nil)
        var q = Board.initial(rows)
        q.minimumSun = 10
        let result = try Board.evaluate(rows,region:nil,query:q)
        XCTAssertEqual(result.matches,[1,2])
        XCTAssertTrue(result.anchorIsBest)
        XCTAssertEqual(rows[1].window.start,raw[1].window.start)
        XCTAssertEqual(rows[1].window.end,raw[1].window.end)
        q.hideConflicts = true
        let only = try Board.evaluate(rows,region:nil,query:q)
        XCTAssertEqual(only.matches,[2])
        XCTAssertNil(only.b)
        XCTAssertNil(only.delta)
        q.minimumSun = 21
        XCTAssertNil(try Board.evaluate(rows,region:nil,query:q).a)
        q.minimumSun = .nan
        XCTAssertThrowsError(try Board.evaluate(rows,region:nil,query:q))
    }

    func testElementAgeExcludesUnknownAndDistinguishesOEMStart() throws {
        let rows = try candidates()
        var tracks = rows.enumerated().map { arc($0.element.track,Double($0.offset)*10) }
        for i in tracks.indices {
            let offset = [48.0,-49,0][i]
            tracks[i].precision = DutyPrecision.Info(label:"",epoch:rows[i].instant.addingTimeInterval(offset*3600),
                                                     frame:"TEME",earthOrientation:"",method:i == 2 ? "OEM" : "近地 SGP4")
        }
        let epochs = Board.elementEpochs(tracks)
        XCTAssertEqual(epochs.count,2)
        var q = Board.initial(rows)
        q.manualB = 1
        let unrestricted = try Board.evaluate(rows,region:nil,query:q,epochs:epochs)
        XCTAssertEqual(unrestricted.ageHoursA,48)
        XCTAssertEqual(unrestricted.ageHoursB,49)
        q.requireFreshElements = true
        let result = try Board.evaluate(rows,region:nil,query:q,epochs:epochs)
        XCTAssertEqual(result.matches,[0])
        XCTAssertNil(result.ageHoursB)
    }

    func testCrossTargetRequiresManualComparison() throws {
        let sites = [Site(name:"S",point:Point(latitude:-1,longitude:0)),Site(name:"N",point:Point(latitude:1,longitude:0))]
        let report = try DutyImaging.solve(tracks:[arc("A",0)],targets:sites,interval:time(-100)...time(100),maxRoll:45)
        let rows = report.candidates
        XCTAssertEqual(rows.count,2)
        var q = Board.initial(rows)
        XCTAssertNil(q.target)
        XCTAssertEqual(try Board.evaluate(rows,region:nil,query:q).delta?.sameTarget,false)
        q.target = "N"
        XCTAssertNil(try Board.evaluate(rows,region:nil,query:q).b)
        XCTAssertNil(try Board.evaluate([],region:nil,query:q).a)
    }

    func testContributionUsesUnionRelativeToAnchor() throws {
        func rect(_ west:Double,_ east:Double) -> [Point] {
            DutyImagingRegion.rectangle(.init(latitude:-1,longitude:west),.init(latitude:1,longitude:east))
        }
        let region = try DutyImagingRegion(rect(-1,1))
        let tracks = [arc("A",0),arc("B",20),arc("C",30),arc("D",40)]
        var rows = try DutyImaging.solve(tracks:tracks,targets:[],interval:time(-100)...time(140),
                                         maxRoll:45,region:region).candidates
        guard rows.count == 4 else { return XCTFail("expected 4 rows") }
        for (i,bounds) in [(-1.0,0.4),(-1.0,0.5),(0.2,1.0)].enumerated() {
            rows[i].swath = .init(boundary:rect(bounds.0,bounds.1),start:rows[i].instant,end:rows[i].instant)
        }
        var q = Board.initial(rows)
        q.goal = .contribution
        let board = try Board.evaluate(rows,region:region,query:q)
        XCTAssertEqual(board.b,2)
        XCTAssertEqual(board.comparablePairs,2)
        let areas = try XCTUnwrap(board.areas)
        XCTAssertEqual(areas.unionPercent,100,accuracy:1e-6)
        XCTAssertEqual(areas.overlapPercent,10,accuracy:1e-6)
        XCTAssertEqual(areas.addedPercent,30,accuracy:1e-6)
        XCTAssertEqual(areas.addedKM2,region.ellipsoidAreaKM2*0.3,accuracy:1e-4)
        q.manualA = 3
        let unknown = try Board.evaluate(rows,region:region,query:q)
        XCTAssertNil(unknown.b)
        XCTAssertNil(unknown.areas)
    }
}
