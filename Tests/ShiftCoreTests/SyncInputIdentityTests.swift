import XCTest
@testable import ShiftCore

final class SyncInputIdentityTests: XCTestCase {
    private let original = SyncInputIdentity(aliases: ["张三"], sourceURL: "https://example.invalid/a",
                                             sourceUsername: "account-a", syncViaWeb: true)

    func testUnchangedInputCanCommitACompletedResult() {
        XCTAssertTrue(original.canCommit(current: original, isCancelled: false))
    }

    func testEachFetchInputChangeRejectsTheOldResultAndRequiresANewRun() {
        let changed = [
            SyncInputIdentity(aliases: ["李四"], sourceURL: original.sourceURL,
                              sourceUsername: original.sourceUsername, syncViaWeb: original.syncViaWeb),
            SyncInputIdentity(aliases: original.aliases, sourceURL: "https://example.invalid/b",
                              sourceUsername: original.sourceUsername, syncViaWeb: original.syncViaWeb),
            SyncInputIdentity(aliases: original.aliases, sourceURL: original.sourceURL,
                              sourceUsername: "account-b", syncViaWeb: original.syncViaWeb),
            SyncInputIdentity(aliases: original.aliases, sourceURL: original.sourceURL,
                              sourceUsername: original.sourceUsername, syncViaWeb: false),
        ]
        for current in changed {
            XCTAssertFalse(original.canCommit(current: current, isCancelled: false))
            XCTAssertTrue(current.requiresNewRun(after: original, previousCancelled: false,
                                                 userInitiated: false, previousUserInitiated: false))
        }
    }

    func testRestoreCancellationRejectsResultsEvenForTheSameAccountAndSource() {
        XCTAssertFalse(original.canCommit(current: original, isCancelled: true))
        XCTAssertTrue(original.requiresNewRun(after: original, previousCancelled: true,
                                              userInitiated: true, previousUserInitiated: true))
    }

    func testReplacementRunCanBeReusedInsteadOfRetryingTheCancelledRunForever() {
        // 等到已取消的旧任务要重新开始；新的同输入任务结束后可直接复用，不再继续重启。
        XCTAssertTrue(original.requiresNewRun(after: original, previousCancelled: true,
                                              userInitiated: true, previousUserInitiated: true))
        XCTAssertFalse(original.requiresNewRun(after: original, previousCancelled: false,
                                               userInitiated: true, previousUserInitiated: true))
    }

    func testManualRefreshRetriesAnAutomaticRunButAutomaticWaitersReuseIt() {
        XCTAssertTrue(original.requiresNewRun(after: original, previousCancelled: false,
                                              userInitiated: true, previousUserInitiated: false))
        XCTAssertFalse(original.requiresNewRun(after: original, previousCancelled: false,
                                               userInitiated: false, previousUserInitiated: false))
        XCTAssertFalse(original.requiresNewRun(after: original, previousCancelled: false,
                                               userInitiated: false, previousUserInitiated: true))
    }

    func testFirstBindingIsUniqueAndReusableWithoutAuthorizingAnAccountChange() throws {
        let unbound = SyncInputIdentity(aliases: [], sourceURL: original.sourceURL,
                                        sourceUsername: original.sourceUsername, syncViaWeb: true)
        let matcher = ShiftMatcher(types: ShiftType.defaults)
        func day(_ index: Int) -> DayKey { DayKey(year: 2027, month: 1, day: index) }
        var mine: [DayKey: String] = [:]
        for i in 1...6 { mine[day(i)] = i.isMultiple(of: 2) ? "遥测" : "组A" }
        let matching = mine
        mine[day(7)] = "出差" // Personal-only dates are not grounds to drop the binding.
        let bound = try XCTUnwrap(unbound.identifyingFirstUser(mine: mine, roster: ["张三": matching], matcher: matcher))
        XCTAssertEqual(bound, original)
        XCTAssertTrue(bound.canCommit(current: original, isCancelled: false))
        XCTAssertFalse(original.requiresNewRun(after: bound, previousCancelled: false,
                                               userInitiated: false, previousUserInitiated: false))
        XCTAssertFalse(unbound.canCommit(current: original, isCancelled: false))
        XCTAssertNil(bound.identifyingFirstUser(mine: mine, roster: ["李四": matching], matcher: matcher))
        XCTAssertNil(unbound.identifyingFirstUser(mine: mine, roster: ["张三": matching, "李四": matching], matcher: matcher))
        XCTAssertNil(unbound.identifyingFirstUser(mine: [day(1): "组A"], roster: ["张三": matching], matcher: matcher))
    }

    func testDesktopReadCannotCommitIntoAnotherUserOnTheSameSite() {
        let page = "https://example.invalid/roster"
        func accepts(_ current: SyncInputIdentity, _ currentPage: String,
                     cancelled: Bool = false, restricted: Bool = false) -> Bool {
            original.canCommitDesktop(current: current, requestedPage: page, currentPage: currentPage,
                                      isCancelled: cancelled, restricted: restricted)
        }
        XCTAssertTrue(accepts(original, page))
        XCTAssertFalse(accepts(original, page + "/new"))
        XCTAssertFalse(accepts(original, page, cancelled: true))
        XCTAssertFalse(accepts(original, page, restricted: true))
        XCTAssertFalse(accepts(.init(aliases: original.aliases, sourceURL: original.sourceURL,
                                     sourceUsername: "account-b", syncViaWeb: true), page))
        XCTAssertFalse(accepts(.init(aliases: ["李四"], sourceURL: original.sourceURL,
                                     sourceUsername: original.sourceUsername, syncViaWeb: true), page))
    }

    func testMissingPreviousIdentityCannotStandInForTheCurrentRequest() {
        XCTAssertTrue(original.requiresNewRun(after: nil, previousCancelled: false,
                                              userInitiated: false, previousUserInitiated: false))
    }
}

final class DutySiteMigrationTests: XCTestCase {
    func testOnlyExactLegacyRoutesAndEmptySettingsUseNewEntry() {
        let expected = "https://cgtelemetrymobile.jl1.cn/duty/"
        for raw in ["", " \n", "http://1.92.90.60:58961", "http://1.92.90.60:58961/#/mine", " http://1.92.90.60:58961/#/duty "] {
            XCTAssertEqual(DutySite.effectiveAddress(raw), expected)
        }
        for raw in ["http://1.92.90.60:58961/export.ics", "http://1.92.90.60:58961/#/custom",
                    "http://1.92.90.60:58961/?source=custom", "http://1.92.90.60:58962/#/duty",
                    "http://satops.jl1.cn/", "https://custom.test/mobile/#/mine", "webcal://custom.test/roster.ics"] {
            XCTAssertEqual(DutySite.effectiveAddress(raw), raw)
        }
    }

    func testDesktopRouteKeepsAppSubdirectoryAndSeparatesLoginOrigins() {
        let expected = "https://cgtelemetrymobile.jl1.cn/duty/"
        XCTAssertEqual(DutySite.desktopURL(expected)?.absoluteString, expected)
        XCTAssertEqual(DutySite.desktopURL(expected + "#/mine")?.absoluteString, expected)
        XCTAssertEqual(DutySite.desktopURL("https://custom.test/mobile/#/mine")?.absoluteString,
                       "https://custom.test/mobile/#/duty")
        XCTAssertTrue(DutySite.sameOrigin(URL(string: "https://CGTELEMETRYMOBILE.jl1.cn:443/duty/login"), as: expected))
        for raw in ["http://1.92.90.60:58961/#/duty", "http://cgtelemetrymobile.jl1.cn/duty/",
                    "https://cgtelemetrymobile.jl1.cn.evil.test/", "https://user@cgtelemetrymobile.jl1.cn/",
                    "https://cgtelemetrymobile.jl1.cn:9443/", "https://satops.jl1.cn/", "file:///tmp/sample"] {
            XCTAssertFalse(DutySite.sameOrigin(URL(string: raw), as: expected))
        }
    }
}
