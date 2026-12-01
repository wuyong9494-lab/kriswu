import XCTest
@testable import ShiftCore

final class WuMindPlatformUpgradeTests: XCTestCase {
    // MARK: - P1.1 Adaptive Stream Pacer

    func testStreamPacerWidensSmoothIntervalMonotonically() {
        let tiny = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 0, smoothMode: true)
        let small = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 2_048, smoothMode: true)
        let medium = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 10_000, smoothMode: true)
        let large = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 32_000, smoothMode: true)
        let mega = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 80_000, smoothMode: true)

        XCTAssertEqual(tiny, 45_000_000)
        XCTAssertEqual(small, 45_000_000)
        XCTAssertGreaterThan(medium, small)
        XCTAssertGreaterThan(large, medium)
        XCTAssertGreaterThan(mega, large)
        XCTAssertEqual(mega, 160_000_000)
    }

    func testStreamPacerEcoModeUsesSlowerCadenceAndClampsNegative() {
        let neg = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: -100, smoothMode: false)
        let ecoSmall = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 500, smoothMode: false)
        let smoothSmall = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 500, smoothMode: true)
        let ecoLarge = WuMindStreamPacer.flushIntervalNanoseconds(answerByteCount: 64_000, smoothMode: false)

        XCTAssertEqual(neg, ecoSmall)
        XCTAssertGreaterThan(ecoSmall, smoothSmall)
        XCTAssertEqual(ecoLarge, 200_000_000)
    }

    // MARK: - P1.2 SQLite WAL + FTS5 Search & Per-Account Isolation

    func testSearchTokenizerProducesCJKBigramAndLatinTokens() {
        let indexed = WuMindSearchTokenizer.indexTokens(for: "二号星遥测异常 gemini-3.1-flash-image")
        XCTAssertTrue(indexed.contains("遥测"))
        XCTAssertTrue(indexed.contains("测异"))
        XCTAssertTrue(indexed.contains("异常"))
        XCTAssertTrue(indexed.contains("gemini-3"))

        let queryTerms = WuMindSearchTokenizer.queryTerms(for: "遥测异常")
        XCTAssertEqual(queryTerms, ["遥测", "测异", "异常"])
    }

    func testSearchDatabaseConversationsArchiveFilterDeleteAndIsolation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WuMindSearchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let accountAURL = tempDir.appendingPathComponent("account_a.sqlite")
        let accountBURL = tempDir.appendingPathComponent("account_b.sqlite")
        let dbA = WuMindSearchDatabase(databaseURL: accountAURL)
        let dbB = WuMindSearchDatabase(databaseURL: accountBURL)

        #if canImport(SQLite3)
        XCTAssertTrue(dbA.isUsingNativeSQLiteFTS5, "Apple platforms should run native SQLite3 WAL + FTS5")
        #endif

        let id1 = UUID()
        let id2 = UUID()
        let idArchived = UUID()

        dbA.replaceAllConversations([
            .init(
                id: id1,
                title: "一号星数传交班总结",
                modelName: "DeepSeek Reasoner",
                bodyText: "二号星遥测帧计数偶有跳变，已通知值班长排查 AIHubMix 网关日志。",
                updatedAt: 200,
                isArchived: false
            ),
            .init(
                id: id2,
                title: "Shader Metal 优化",
                modelName: "GPT-5",
                bodyText: "使用 StoreKit2 与 MetricKit 监控帧率掉帧。",
                updatedAt: 300,
                isArchived: false
            ),
            .init(
                id: idArchived,
                title: "历史遥测故障复盘",
                modelName: "Claude",
                bodyText: "去年遥测接收链路中断的复盘记录。",
                updatedAt: 100,
                isArchived: true
            ),
        ])

        // Chinese substring search excludes archived by default, includes when requested
        let activeHits = dbA.searchConversationIDs(query: "遥测", includeArchived: false)
        XCTAssertEqual(activeHits, [id1])

        let allHits = dbA.searchConversationIDs(query: "遥测", includeArchived: true)
        XCTAssertEqual(Set(allHits), Set([id1, idArchived]))

        // Case-insensitive English technical query
        XCTAssertEqual(dbA.searchConversationIDs(query: "aihubmix", includeArchived: false), [id1])
        XCTAssertEqual(dbA.searchConversationIDs(query: "metrickit", includeArchived: false), [id2])

        // Delete removes from search immediately
        dbA.deleteConversation(id: id1)
        XCTAssertTrue(dbA.searchConversationIDs(query: "AIHubMix", includeArchived: true).isEmpty)

        // Separate per-account DB has zero leakage from Account A
        XCTAssertTrue(dbB.searchConversationIDs(query: "MetricKit", includeArchived: true).isEmpty)
        let idB = UUID()
        dbB.replaceAllConversations([
            .init(id: idB, title: "账号B专属笔记", modelName: "WuMind", bodyText: "仅账号B可见的私密测试内容", updatedAt: 400, isArchived: false)
        ])
        XCTAssertEqual(dbB.searchConversationIDs(query: "账号B", includeArchived: false), [idB])
        XCTAssertTrue(dbA.searchConversationIDs(query: "账号B", includeArchived: true).isEmpty)
    }

    func testSearchDatabaseWorkLogSearch() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkLogSearchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = WuMindSearchDatabase(databaseURL: tempDir.appendingPathComponent("worklog.sqlite"))
        let noteID = UUID()
        let audioID = UUID()
        db.replaceAllWorkLogs([
            .init(id: noteID, dayKey: "2026-11-30", title: "文字 遥测", bodyText: "08:30 交班：过境数传任务正常完成", updatedAt: 500),
            .init(id: audioID, dayKey: "2026-11-29", title: "通话录音 组A", bodyText: "调度电话确认明早天线校准窗口", updatedAt: 400),
        ])

        XCTAssertEqual(db.searchWorkLogIDs(query: "天线校准"), [audioID])
        XCTAssertEqual(db.searchWorkLogIDs(query: "过境数传"), [noteID])
        XCTAssertTrue(db.searchWorkLogIDs(query: "不存在的关键词").isEmpty)
    }

    // MARK: - P2.1 3D Asset On-Demand Pack Manifest & SHA-256 Integrity

    func testSHA256MatchesNISTStandardVectors() {
        XCTAssertEqual(
            DuelOnDemandPackManifest.sha256Hex(of: Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            DuelOnDemandPackManifest.sha256Hex(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            DuelOnDemandPackManifest.sha256Hex(of: Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    func testManifestRejectsUnsafeFilenamesAndTampering() throws {
        XCTAssertFalse(DuelOnDemandPackManifest.isSafeFilename(""))
        XCTAssertFalse(DuelOnDemandPackManifest.isSafeFilename("../escape.glb"))
        XCTAssertFalse(DuelOnDemandPackManifest.isSafeFilename("sub/file.glb"))
        XCTAssertFalse(DuelOnDemandPackManifest.isSafeFilename(".hidden.glb"))
        XCTAssertTrue(DuelOnDemandPackManifest.isSafeFilename("DuelChar_wuYong.glb"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuelODRPackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let payload = Data("glTF-valid-hero-payload".utf8)
        let heroURL = tempDir.appendingPathComponent("DuelChar_wuYong.glb")
        try payload.write(to: heroURL)

        let digest = DuelOnDemandPackManifest.sha256Hex(of: payload)
        let validManifest = DuelOnDemandPackManifest(
            version: "1.2.0",
            entries: [.init(filename: "DuelChar_wuYong.glb", sha256: digest, byteSize: payload.count)]
        )
        XCTAssertEqual(validManifest.verifyDirectory(at: tempDir), .success(payload.count))

        // Tamper 1 byte keeping identical file size -> must fail SHA-256 verification
        let tampered = Data("glTF-valid-hero-payloaX".utf8)
        XCTAssertEqual(tampered.count, payload.count)
        try tampered.write(to: heroURL)
        if case .failure(.sha256Mismatch(let filename, let expected, _)) = validManifest.verifyDirectory(at: tempDir) {
            XCTAssertEqual(filename, "DuelChar_wuYong.glb")
            XCTAssertEqual(expected, digest)
        } else {
            XCTFail("Expected sha256Mismatch on tampered file")
        }

        // Unsafe traversal entry -> must reject before filesystem touch
        let unsafeManifest = DuelOnDemandPackManifest(
            version: "1.2.0",
            entries: [.init(filename: "../secret.glb", sha256: digest, byteSize: payload.count)]
        )
        XCTAssertEqual(unsafeManifest.verifyDirectory(at: tempDir), .failure(.unsafeFilename("../secret.glb")))
    }

    func testAssetResolverPrefersCachedPackAndFallsBackToBundle() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuelAssetResolve-\(UUID().uuidString)", isDirectory: true)
        let cachedDir = tempDir.appendingPathComponent("cached", isDirectory: true)
        let bundledDir = tempDir.appendingPathComponent("bundled", isDirectory: true)
        try FileManager.default.createDirectory(at: cachedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundledDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cachedHero = cachedDir.appendingPathComponent("DuelChar_wuYong.glb")
        let bundledHero = bundledDir.appendingPathComponent("DuelChar_wuYong.glb")
        let bundledStage = bundledDir.appendingPathComponent("DuelStage_Sanctuary.glb")
        try Data("cached".utf8).write(to: cachedHero)
        try Data("bundled".utf8).write(to: bundledHero)
        try Data("stage".utf8).write(to: bundledStage)

        // Hero present in cached pack -> returns cached URL
        let resolvedHero = DuelOnDemandPackManifest.resolveAssetFile(
            name: "DuelChar_wuYong",
            ext: "glb",
            cachedDirectory: cachedDir,
            fallbackURL: { bundledHero }
        )
        XCTAssertEqual(resolvedHero, cachedHero)

        // Stage missing from cached pack -> gracefully falls back to bundled URL
        let resolvedStage = DuelOnDemandPackManifest.resolveAssetFile(
            name: "DuelStage_Sanctuary",
            ext: "glb",
            cachedDirectory: cachedDir,
            fallbackURL: { bundledStage }
        )
        XCTAssertEqual(resolvedStage, bundledStage)
    }

    // MARK: - Batch A: Per-Account Module Storage & Defaults Isolation

    func testAccountStorageScopeSeparatesModuleDirectoriesAndDefaultsKeys() {
        let base = URL(fileURLWithPath: "/tmp/wumind-test-base", isDirectory: true)
        let dirA = WuMindAccountStorageScope.moduleDirectoryURL(baseFolder: base, ownerID: "WM-ALPHA1", moduleName: "ShortDrama")
        let dirB = WuMindAccountStorageScope.moduleDirectoryURL(baseFolder: base, ownerID: "WM-BETA2", moduleName: "ShortDrama")
        let dirLocal = WuMindAccountStorageScope.moduleDirectoryURL(baseFolder: base, ownerID: "", moduleName: "ShortDrama")
        let dirUnsafe = WuMindAccountStorageScope.moduleDirectoryURL(baseFolder: base, ownerID: "../../escape", moduleName: "ShortDrama")

        XCTAssertNotEqual(dirA, dirB)
        XCTAssertNotEqual(dirA, dirLocal)
        XCTAssertTrue(dirA.path.contains("/Accounts/WM-ALPHA1/ShortDrama"))
        XCTAssertTrue(dirB.path.contains("/Accounts/WM-BETA2/ShortDrama"))
        XCTAssertTrue(dirLocal.path.contains("/Accounts/local/ShortDrama"))
        XCTAssertFalse(dirUnsafe.path.contains(".."))

        let keyA = WuMindAccountStorageScope.scopedDefaultsKey(prefix: "wumind.chat.draft", ownerID: "WM-ALPHA1")
        let keyB = WuMindAccountStorageScope.scopedDefaultsKey(prefix: "wumind.chat.draft", ownerID: "WM-BETA2")
        let keyLocal = WuMindAccountStorageScope.scopedDefaultsKey(prefix: "wumind.chat.draft", ownerID: "")
        XCTAssertNotEqual(keyA, keyB)
        XCTAssertEqual(keyA, "wumind.chat.draft.WM-ALPHA1")
        XCTAssertEqual(keyLocal, "wumind.chat.draft.local")
    }

    // MARK: - Batch D: Cross-Module Unified Global Search & External Boundary

    func testGlobalSearchEngineRanksAcrossDomainsAndStrictlyBlocksDutyForExternalUsers() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_100)
        let t2 = Date(timeIntervalSince1970: 1_700_000_200)
        let t3 = Date(timeIntervalSince1970: 1_700_000_300)

        let items: [WuMindGlobalSearchItem] = [
            WuMindGlobalSearchItem(
                domain: .conversation,
                targetID: "conv-1",
                title: "赤河镇 3D 地图方案",
                body: "讨论主街、木桥、火车站和酒馆的可玩碰撞路线与 GLB 导出验证。",
                badge: "DeepSeek V4",
                timestamp: t2
            ),
            WuMindGlobalSearchItem(
                domain: .work,
                targetID: "work-1",
                title: "赤河镇",
                body: "Western town bridge and saloon GLB scene generated via spatial studio.",
                badge: "3D 场景 · 已完成",
                timestamp: t1
            ),
            WuMindGlobalSearchItem(
                domain: .workLog,
                targetID: "log-1",
                title: "文字 · 遥测 · 2026-12-01",
                body: "今天交班时顺手测了赤河镇 3D 场景导出与数传计划核对。",
                badge: "遥测",
                timestamp: t3
            ),
        ]

        // Internal account: receives all 3 domains, exact title match ("赤河镇") ranks #1
        let internalHits = WuMindGlobalSearchEngine.search(
            query: "赤河镇",
            items: items,
            allowedDomains: Set(WuMindGlobalSearchDomain.allCases),
            allowDutyData: true
        )
        XCTAssertEqual(internalHits.count, 3)
        XCTAssertEqual(internalHits.first?.domain, .work)
        XCTAssertEqual(internalHits.first?.targetID, "work-1")
        XCTAssertTrue(internalHits.contains(where: { $0.domain == .workLog }))

        // External account: even if .workLog is passed in allowedDomains, WorkLog MUST be stripped
        let externalHits = WuMindGlobalSearchEngine.search(
            query: "赤河镇",
            items: items,
            allowedDomains: Set(WuMindGlobalSearchDomain.allCases),
            allowDutyData: false
        )
        XCTAssertEqual(externalHits.count, 2)
        XCTAssertFalse(externalHits.contains(where: { $0.domain == .workLog }))

        // External account explicitly querying ONLY .workLog gets empty results
        let externalWorkLogOnly = WuMindGlobalSearchEngine.search(
            query: "遥测",
            items: items,
            allowedDomains: [.workLog],
            allowDutyData: false
        )
        XCTAssertTrue(externalWorkLogOnly.isEmpty)

        // Multi-token AND query matches only the conversation containing both tokens
        let multiToken = WuMindGlobalSearchEngine.search(
            query: "赤河镇 碰撞路线",
            items: items,
            allowedDomains: Set(WuMindGlobalSearchDomain.allCases),
            allowDutyData: true
        )
        XCTAssertEqual(multiToken.map(\.targetID), ["conv-1"])
        XCTAssertTrue(multiToken.first?.snippet.contains("碰撞路线") == true)
    }
}
