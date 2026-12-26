import AVFoundation
import Foundation
import UIKit

@MainActor
extension WuMindShortDramaStore {

    // MARK: - 1. 虚拟摄影棚 CRUD & 180° 轴线防跳轴

    func ensureStageMap(forSceneID sceneID: UUID) {
        guard let idx = project.sceneLibrary.firstIndex(where: { $0.id == sceneID }) else { return }
        if project.sceneLibrary[idx].stageMap != nil { return }
        let cast = project.characters.prefix(4).enumerated().map { offset, c -> WuMindStageActorPlacement in
            let count = max(1, min(4, project.characters.count))
            let x = count == 1 ? 0.5 : (0.24 + (0.52 * Double(offset) / Double(max(1, count - 1))))
            let y = offset == 0 ? 0.32 : 0.52
            let facing: Double = offset == 0 ? 90 : (x < 0.5 ? 0 : 180)
            return WuMindStageActorPlacement(actorName: c.name, x: x, y: y, facingDegrees: facing)
        }
        let defaultRigA = WuMindStageCameraRig(label: "主机位A", x: 0.50, y: 0.88, lookAtX: 0.50, lookAtY: 0.36, lensMM: 50, anglePreset: .twoShot)
        let defaultRigB = WuMindStageCameraRig(label: "反打机位B", x: 0.25, y: 0.72, lookAtX: 0.65, lookAtY: 0.35, lensMM: 85, anglePreset: .overShoulder)
        project.sceneLibrary[idx].stageMap = WuMindSceneStageMap(
            actors: cast,
            props: [],
            cameraRigs: [defaultRigA, defaultRigB],
            keyLightDegrees: 45,
            lightingMood: "电影感侧逆光"
        )
        project.updatedAt = Date()
        persistProject()
    }

    func updateStageActor(sceneID: UUID, actorID: UUID, x: Double, y: Double, facingDegrees: Double? = nil, heightTier: WuMindStageHeightTier? = nil) {
        guard let sIdx = project.sceneLibrary.firstIndex(where: { $0.id == sceneID }),
              var map = project.sceneLibrary[sIdx].stageMap,
              let aIdx = map.actors.firstIndex(where: { $0.id == actorID }) else { return }
        map.actors[aIdx].x = max(0.05, min(0.95, x))
        map.actors[aIdx].y = max(0.05, min(0.95, y))
        if let facingDegrees { map.actors[aIdx].facingDegrees = facingDegrees.truncatingRemainder(dividingBy: 360) }
        if let heightTier { map.actors[aIdx].heightTier = heightTier }
        project.sceneLibrary[sIdx].stageMap = map
        project.updatedAt = Date()
        persistProject()
    }

    func updateShotCameraRig(shotID: UUID, rig: WuMindStageCameraRig) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].cameraRig = rig
        project.updatedAt = Date()
        persistProject()
    }

    func applyStageCameraPreset(shotID: UUID, sceneID: UUID, preset: WuMindCameraAnglePreset) {
        guard let sIdx = project.sceneLibrary.firstIndex(where: { $0.id == sceneID }),
              let map = project.sceneLibrary[sIdx].stageMap,
              let shotIdx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let baseX: Double
        let baseY: Double
        let lens: Int
        switch preset {
        case .twoShot: baseX = 0.50; baseY = 0.90; lens = 35
        case .eyeLevel: baseX = 0.50; baseY = 0.78; lens = 50
        case .lowAngle: baseX = 0.48; baseY = 0.74; lens = 28
        case .highAngle: baseX = 0.52; baseY = 0.85; lens = 35
        case .overShoulder: baseX = 0.28; baseY = 0.68; lens = 85
        case .birdsEye: baseX = 0.50; baseY = 0.50; lens = 24
        }
        let target = map.actors.first.map { ($0.x, $0.y) } ?? (0.5, 0.35)
        project.shots[shotIdx].cameraRig = WuMindStageCameraRig(
            label: "\(preset.rawValue)机位",
            x: baseX,
            y: baseY,
            lookAtX: target.0,
            lookAtY: target.1,
            lensMM: lens,
            anglePreset: preset
        )
        project.updatedAt = Date()
        persistProject()
    }

    func auditActiveSceneAxis(sceneID: UUID, shotID: UUID) -> WuMindAxisAuditResult {
        guard let map = project.sceneLibrary.first(where: { $0.id == sceneID })?.stageMap,
              let shotIdx = project.shots.firstIndex(where: { $0.id == shotID }),
              shotIdx > 0,
              let currRig = project.shots[shotIdx].cameraRig else {
            return WuMindAxisAuditResult(didCross180Axis: false)
        }
        let prevShot = project.shots[shotIdx - 1]
        guard WuMindShortDramaEngine.isSameScene(prevShot, project.shots[shotIdx]),
              let prevRig = prevShot.cameraRig else {
            return WuMindAxisAuditResult(didCross180Axis: false)
        }
        return WuMindProductionIntelligence.audit180DegreeAxis(previousRig: prevRig, currentRig: currRig, stageMap: map)
    }

    // MARK: - 2. 人物表演控制器

    func autoFillPerformanceCues(shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].performanceCues = WuMindProductionIntelligence.ensureReactionCuesForSilentActors(
            shot: project.shots[idx],
            characters: project.characters
        )
        project.updatedAt = Date()
        persistProject()
        Haptics.select()
    }

    func upsertPerformanceCue(shotID: UUID, cue: WuMindPerformanceCue) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        if let cIdx = project.shots[idx].performanceCues.firstIndex(where: { $0.id == cue.id }) {
            project.shots[idx].performanceCues[cIdx] = cue
        } else {
            project.shots[idx].performanceCues.append(cue)
        }
        project.shots[idx].performanceCues.sort { $0.startSeconds < $1.startSeconds }
        project.updatedAt = Date()
        persistProject()
    }

    func removePerformanceCue(shotID: UUID, cueID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].performanceCues.removeAll { $0.id == cueID }
        project.updatedAt = Date()
        persistProject()
    }

    // MARK: - 3. 剧情状态追踪（Story Bible）

    func auditLoreConflicts() -> [WuMindLoreConflict] {
        WuMindProductionIntelligence.auditLoreConsistency(project: project)
    }

    func upsertCharacterLore(_ state: WuMindCharacterLoreState) {
        if let idx = project.storyBible.characters.firstIndex(where: { $0.id == state.id || $0.actorName == state.actorName }) {
            project.storyBible.characters[idx] = state
        } else {
            project.storyBible.characters.append(state)
        }
        project.updatedAt = Date()
        persistProject()
    }

    func upsertPropOwnership(_ prop: WuMindPlotPropOwnership) {
        if let idx = project.storyBible.props.firstIndex(where: { $0.id == prop.id || $0.propName == prop.propName }) {
            project.storyBible.props[idx] = prop
        } else {
            project.storyBible.props.append(prop)
        }
        project.updatedAt = Date()
        persistProject()
    }

    func addForeshadow(title: String, note: String = "") {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        project.storyBible.foreshadows.append(WuMindStoryForeshadow(
            title: clean,
            introducedEpisode: project.episodeNumber,
            isResolved: false,
            note: note
        ))
        project.updatedAt = Date()
        persistProject()
    }

    func toggleForeshadowResolved(id: UUID) {
        guard let idx = project.storyBible.foreshadows.firstIndex(where: { $0.id == id }) else { return }
        project.storyBible.foreshadows[idx].isResolved.toggle()
        project.updatedAt = Date()
        persistProject()
    }

    func extractStoryBibleWithAI(using chatStore: WuMindStore) async {
        isRunningIntelligenceTask = true
        intelligenceStatusText = "正在提炼剧情状态账本…"
        defer {
            isRunningIntelligenceTask = false
            intelligenceStatusText = ""
        }
        let script = WuMindShortDramaEngine.exportScriptMarkdown(for: project)
        let prompt = """
        请分析以下短剧第 \(project.episodeNumber) 集剧本，提取连续剧事实账本（Story Bible）。仅输出严格 JSON（不要 markdown 代码块）：
        {
          "timelineSummary": "当前时间线简述",
          "characters": [
            { "actorName": "姓名", "status": "存活", "location": "当前位置", "relationshipsSummary": "人物关系", "knownFacts": ["已知情报"], "hiddenSecrets": ["隐藏秘密"] }
          ],
          "props": [
            { "propName": "关键道具", "ownerActorName": "持有人", "conditionNote": "状态" }
          ],
          "foreshadows": [
            { "title": "未收伏笔", "note": "说明" }
          ]
        }
        status 仅可取：存活 / 受伤 / 关押 / 已故 / 失踪。
        剧本：
        \(script)
        """
        do {
            let resp = try await runDramaChat(chatStore,
                messages: [AIProviderMessage(role: .user, text: prompt)],
                systemPrompt: "你是严谨的连续剧场记与剧情一致性监督，只输出合法 JSON。",
                deepThinking: false,
                overrideModelID: nil,
                includeWarningsInAnswer: false
            )
            let jsonStr = WuMindShortDramaEngine.extractJSONObject(from: resp.answer)
            guard !jsonStr.isEmpty,
                  let data = jsonStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                lastError = "未能解析 AI 返回的剧情账本 JSON。"
                return
            }
            project.storyBible.seriesTitle = project.seriesTitle
            if let tl = obj["timelineSummary"] as? String, !tl.isEmpty {
                project.storyBible.timelineSummary = tl
            }
            if let arr = obj["characters"] as? [[String: Any]] {
                for row in arr {
                    guard let name = row["actorName"] as? String, !name.isEmpty else { continue }
                    let status = WuMindCharacterLifeStatus(rawValue: (row["status"] as? String) ?? "存活") ?? .alive
                    upsertCharacterLore(WuMindCharacterLoreState(
                        actorName: name,
                        status: status,
                        location: (row["location"] as? String) ?? "",
                        relationshipsSummary: (row["relationshipsSummary"] as? String) ?? "",
                        knownFacts: (row["knownFacts"] as? [String]) ?? [],
                        hiddenSecrets: (row["hiddenSecrets"] as? [String]) ?? []
                    ))
                }
            }
            if let arr = obj["props"] as? [[String: Any]] {
                for row in arr {
                    guard let propName = row["propName"] as? String, !propName.isEmpty,
                          let owner = row["ownerActorName"] as? String else { continue }
                    upsertPropOwnership(WuMindPlotPropOwnership(
                        propName: propName,
                        ownerActorName: owner,
                        conditionNote: (row["conditionNote"] as? String) ?? "完好"
                    ))
                }
            }
            if let arr = obj["foreshadows"] as? [[String: Any]] {
                for row in arr {
                    guard let title = row["title"] as? String, !title.isEmpty else { continue }
                    if !project.storyBible.foreshadows.contains(where: { $0.title == title }) {
                        addForeshadow(title: title, note: (row["note"] as? String) ?? "")
                    }
                }
            }
            lastNotice = "已同步剧情状态账本（\(project.storyBible.characters.count) 位角色 / \(project.storyBible.props.count) 件道具 / \(project.storyBible.foreshadows.count) 条伏笔）。"
        } catch {
            lastError = "提炼剧情账本失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 4. 成本感知智能导演 & 合格成片成本排行榜

    func recordLocalLeaderboardSample(modelID: String, category: WuMindSceneCategory, passed: Bool, qaScore: Double, rawYuanPerSecond: Double) {
        if let idx = modelLeaderboard.firstIndex(where: { $0.modelID == modelID && $0.sceneCategory == category }) {
            let old = modelLeaderboard[idx]
            let n = old.attempts + 1
            let p = old.passedCount + (passed ? 1 : 0)
            let avgScore = (old.averageQAScore * Double(old.attempts) + qaScore) / Double(n)
            modelLeaderboard[idx] = WuMindModelQualityRecord(
                modelID: modelID,
                sceneCategory: category,
                attempts: n,
                passedCount: p,
                averageQAScore: avgScore,
                rawYuanPerSecond: rawYuanPerSecond > 0.05 ? rawYuanPerSecond : old.rawYuanPerSecond
            )
        } else {
            modelLeaderboard.append(WuMindModelQualityRecord(
                modelID: modelID,
                sceneCategory: category,
                attempts: 1,
                passedCount: passed ? 1 : 0,
                averageQAScore: qaScore,
                rawYuanPerSecond: max(0.05, rawYuanPerSecond)
            ))
        }
    }

    func syncModelLeaderboard(using chatStore: WuMindStore) async {
        guard chatStore.channel == .managed, chatStore.hasGatewayURL,
              let token = try? await chatStore.ensureManagedAccount(), !token.isEmpty else { return }
        do {
            let items = try await WuMindGatewayClient().fetchDramaModelLeaderboard(
                gatewayURL: chatStore.gatewayBaseURL,
                userToken: token
            )
            if !items.isEmpty {
                modelLeaderboard = items.map { $0.toQualityRecord() }
            }
        } catch {
            // Keep local cached leaderboard silently
        }
    }

    func candidateVideoModelSpecs(using chatStore: WuMindStore) -> [WuMindCandidateVideoModelSpec] {
        let managed = chatStore.managedCatalogModels.filter { $0.supportsVideo && $0.isCallable }
        if !managed.isEmpty {
            return managed.map { m in
                var prices: [WuMindDramaResolution: Double] = [:]
                prices[.sd480] = m.perSecondYuan(forResolution: "480p")
                prices[.hd720] = m.perSecondYuan(forResolution: "720p")
                prices[.fhd1080] = m.perSecondYuan(forResolution: "1080p")
                let allowed = (m.supportedParams?.seconds ?? [5, 6, 8, 10]).filter { $0 > 0 }
                let lower = m.id.lowercased()
                return WuMindCandidateVideoModelSpec(
                    modelID: m.id,
                    displayName: m.displayName,
                    yuanPerSecondByRes: prices,
                    allowedDurations: allowed.isEmpty ? [5, 6, 8, 10] : allowed,
                    supportsNativeAudio: !lower.contains("1-0-fast"),
                    supportsInputReference: (m.supportedParams?.supportsInputReference == true) || (m.supportsReferenceImage == true),
                    supportsV2V: lower.contains("kling"),
                    supportsRegionMaskEdit: false
                )
            }
        }
        return [
            WuMindCandidateVideoModelSpec(modelID: "doubao-seedance-2-6-flash", displayName: "即梦 2.6 Flash", yuanPerSecondByRes: [.sd480: 0.35, .hd720: 0.72, .fhd1080: 1.45], allowedDurations: [4, 5, 6, 8, 10, 12]),
            WuMindCandidateVideoModelSpec(modelID: "kling-v3-omni", displayName: "可灵 3.0 Omni", yuanPerSecondByRes: [.hd720: 0.90, .fhd1080: 1.35], allowedDurations: [5, 10], supportsV2V: true)
        ]
    }

    func autoOptimizeAllShotsWithSmartDirector(using chatStore: WuMindStore) -> [WuMindShotRoutingDecision] {
        saveProjectSnapshot(label: "智能选模优化前")
        let specs = candidateVideoModelSpecs(using: chatStore)
        let decisions = WuMindProductionIntelligence.recommendShotRouting(
            for: project,
            availableModels: specs,
            leaderboard: modelLeaderboard,
            budgetCapYuan: project.budgetCapYuan
        )
        for d in decisions {
            if let idx = project.shots.firstIndex(where: { $0.id == d.shotID }), !project.shots[idx].isLocked {
                project.shots[idx].preferredManagedModelID = d.recommendedModelID
                project.shots[idx].preferredResolution = d.recommendedResolution
            }
        }
        project.updatedAt = Date()
        persistProject()
        let totalEff = decisions.reduce(0.0) { $0 + $1.effectiveQualifiedYuan }
        lastNotice = "智能导演已按「每秒合格成片成本」规划 \(decisions.count) 镜（预估合格总成本 ¥\(String(format: "%.2f", totalEff))）。"
        return decisions
    }

    func compilePreflightReport(for shot: WuMindDramaShot, using chatStore: WuMindStore) -> WuMindCompiledModelInstruction {
        let modelID = shot.preferredManagedModelID ?? project.defaultManagedModelID ?? "doubao-seedance-2-6-flash"
        let res = shot.preferredResolution ?? project.resolution
        let klingDirect = chatStore.officialCapabilities?.officialChannels.klingDirect == true
        return WuMindProductionIntelligence.compileModelInstruction(
            shot: shot,
            project: project,
            modelID: modelID,
            resolution: res,
            durationSeconds: Int(shot.durationSeconds.rounded()),
            requiresV2V: shot.liveActionFusion != nil,
            requiresRegionMask: shot.regionEditSpec != nil,
            klingOfficialDirect: klingDirect
        )
    }

    // MARK: - 5. 非破坏性快照 & 分级修复

    func saveProjectSnapshot(label: String) {
        let encoder = JSONEncoder()
        var copy = project
        copy.snapshots = [] // avoid recursive snapshot bloat
        guard let data = try? encoder.encode(copy) else { return }
        let snap = WuMindProjectSnapshot(label: label, projectJSONData: data)
        project.snapshots.insert(snap, at: 0)
        if project.snapshots.count > 12 {
            project.snapshots = Array(project.snapshots.prefix(12))
        }
        project.updatedAt = Date()
        persistProject()
    }

    func restoreProjectSnapshot(id: UUID) {
        guard let snap = project.snapshots.first(where: { $0.id == id }),
              let restored = try? JSONDecoder().decode(WuMindShortDramaProject.self, from: snap.projectJSONData) else {
            lastError = "快照损坏或不存在，无法恢复。"
            return
        }
        guard installSafeSnapshot(restored) else { return }
        persistProject()
        lastNotice = "已回滚至快照「\(snap.label)」。"
        Haptics.select()
    }

    func analyzeShotEditImpact(oldShot: WuMindDramaShot, newShot: WuMindDramaShot) -> WuMindRepairComparison {
        WuMindProductionIntelligence.analyzeScriptEditImpact(oldShot: oldShot, newShot: newShot, project: project)
    }

    // MARK: - 6. 多风格剪辑 & 影视后期预设

    func applyDirectorCut(_ style: WuMindDirectorCutStyle) {
        saveProjectSnapshot(label: "切「\(style.rawValue)」前")
        project = WuMindProductionIntelligence.applyDirectorCutStyle(style, to: project)
        persistProject()
        lastNotice = "已切换为「\(style.rawValue)」无损剪辑方案（¥0 视频重拍费）。"
        Haptics.select()
    }

    func setPostGradePreset(_ preset: WuMindPostGradePreset) {
        project.postGradePreset = preset
        project.updatedAt = Date()
        persistProject()
        Haptics.select()
    }

    // MARK: - 7. 一句话自然语言导演台

    func previewNLDirectorEdit(_ instruction: String, using chatStore: WuMindStore) async -> WuMindNLDirectorCommandPlan {
        let localPlan = WuMindProductionIntelligence.parseNLDirectorCommand(instruction, project: project)
        if !localPlan.actions.isEmpty {
            return localPlan
        }
        let summaryLines = project.shots.enumerated().map { idx, s in
            "第\(idx + 1)镜「\(s.title)」(\(Int(s.durationSeconds))s): \(s.dialogue)"
        }.joined(separator: "\n")
        let prompt = """
        用户导演口令：「\(instruction)」
        当前分镜：
        \(summaryLines)
        请解析为最简确定性修改指令，仅输出严格 JSON：
        { "action": "extend|dialogue|swap|grade|cut|reshoot", "shotIndex": 1, "shotIndexB": 2, "deltaSeconds": 1.5, "newDialogue": "", "gradePreset": "冷峻悬疑", "cutStyle": "悬疑慢燃", "note": "" }
        """
        let shotIDs = project.shots.map(\.id)
        do {
            let resp = try await runDramaChat(chatStore,
                messages: [AIProviderMessage(role: .user, text: prompt)],
                systemPrompt: "你是影视剪辑指令解析器，只输出合法 JSON。",
                includeWarningsInAnswer: false
            )
            guard project.shots.map(\.id) == shotIDs else { return localPlan }
            let jsonStr = WuMindShortDramaEngine.extractJSONObject(from: resp.answer)
            if !jsonStr.isEmpty,
               let data = jsonStr.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let kind = obj["action"] as? String {
                let idx = max(1, (obj["shotIndex"] as? Int) ?? 1) - 1
                var actions: [WuMindNLDirectorAction] = []
                var repair: WuMindRepairLevel = .subtitleOnly
                var cost = 0.0
                switch kind {
                case "extend":
                    let delta = (obj["deltaSeconds"] as? Double) ?? 1.5
                    actions.append(.extendShot(shotIndex: idx, deltaSeconds: delta))
                case "dialogue":
                    let d = (obj["newDialogue"] as? String) ?? ""
                    if !d.isEmpty {
                        actions.append(.updateDialogue(shotIndex: idx, newDialogue: d))
                        repair = .audioAndLipSync
                        cost = 0.15
                    }
                case "swap":
                    let idxB = max(1, (obj["shotIndexB"] as? Int) ?? 2) - 1
                    if idx != idxB { actions.append(.swapShots(indexA: idx, indexB: idxB)) }
                case "grade":
                    if let g = WuMindPostGradePreset(rawValue: (obj["gradePreset"] as? String) ?? "") {
                        actions.append(.switchPostGrade(preset: g))
                        repair = .colorGradeOnly
                    }
                case "cut":
                    if let s = WuMindDirectorCutStyle(rawValue: (obj["cutStyle"] as? String) ?? "") {
                        actions.append(.switchCutStyle(style: s))
                    }
                case "reshoot":
                    actions.append(.flagShotForReshoot(shotIndex: idx, note: instruction))
                    repair = .fullShotReshoot
                    cost = project.shots.indices.contains(idx) ? project.shots[idx].durationSeconds * 0.85 : 4.5
                default: break
                }
                if !actions.isEmpty {
                    return WuMindNLDirectorCommandPlan(
                        originalInstruction: instruction,
                        summary: (obj["note"] as? String)?.isEmpty == false ? (obj["note"] as! String) : "AI 已解析导演改片方案",
                        repairLevel: repair,
                        estimatedCostYuan: cost,
                        actions: actions,
                        affectedShotIndices: [idx]
                    )
                }
            }
        } catch is CancellationError {
            return localPlan
        } catch {
            lastError = "未能解析改片指令。\(error.localizedDescription)"
        }
        return localPlan
    }

    func commitNLDirectorPlan(_ plan: WuMindNLDirectorCommandPlan) {
        guard !plan.actions.isEmpty else { return }
        saveProjectSnapshot(label: "导演口令前：\(plan.originalInstruction.prefix(12))")
        project = WuMindProductionIntelligence.applyNLDirectorCommand(plan, to: project)
        persistProject()
        lastNotice = "已应用导演口令：\(plan.summary)"
        Haptics.select()
    }

    // MARK: - 8. 跨集素材语义检索

    func searchAllEpisodesAssets(query: String) -> [WuMindAssetSearchHit] {
        let pool = [project] + episodes.filter { $0.id != project.id }
        return WuMindProductionIntelligence.searchSeriesAssets(query: query, across: pool)
    }

    func resetMediaTransfers() {
        mediaTransferID = nil
        if promoExportID != nil {
            promoExportID = nil
            isRunningIntelligenceTask = false
            intelligenceStatusText = ""
        }
        clearEditingPackage()
        lastPromoExportURL = nil
        lastPromoPosterImage = nil
    }

    func clearEditingPackage() {
        guard let url = exportedNLEPackageURL else { return }
        exportedNLEPackageURL = nil
        try? FileManager.default.removeItem(at: url)
    }

    func appendSearchedAssetToCurrentTimeline(_ hit: WuMindAssetSearchHit) async -> Bool {
        guard mediaTransferID == nil else { return false }
        guard let source = ([project] + episodes).first(where: { $0.id == hit.projectID }),
              let shot = source.shots.first(where: { $0.id == hit.shotID }) else {
            lastError = "原镜头已变更，请重新检索。"
            return false
        }
        let token = UUID()
        mediaTransferID = token
        defer { if mediaTransferID == token { mediaTransferID = nil } }
        let from = Self.projectMediaDir(projectID: source.id, create: false)
        let into = Self.projectMediaDir(projectID: project.id, create: true)
        do {
            let cloned = try await Task.detached(priority: .userInitiated) {
                try WuMindDramaMediaTransfer.clone(shot, from: from, into: into)
            }.value
            guard mediaTransferID == token, !Task.isCancelled else {
                if let name = cloned.activeTake?.videoFilename {
                    try? FileManager.default.removeItem(at: into.appendingPathComponent(name))
                }
                return false
            }
            project.shots.append(cloned)
            project.updatedAt = Date()
            persistProject()
            lastNotice = cloned.isRendered ? "已将「\(hit.shotTitle)」剪入本集。" : "已加入分镜草稿，原镜头尚未生成视频。"
            Haptics.select()
            return true
        } catch {
            if mediaTransferID == token {
                lastError = "素材未加入，请检查原视频和可用存储空间。"
            }
            return false
        }
    }

    // MARK: - 9. 专业工程导出（FCPXML + JSON + SRT + 选中的本地视频）

    func exportProNLEPackage() async -> Bool {
        guard mediaTransferID == nil else { return false }
        clearEditingPackage()
        let token = UUID()
        mediaTransferID = token
        defer { if mediaTransferID == token { mediaTransferID = nil } }
        let snapshot = project
        let media = Self.projectMediaDir(projectID: snapshot.id, create: false)
        do {
            let url = try await Task.detached(priority: .userInitiated) {
                try Self.compressedTimeline(snapshot, media: media)
            }.value
            guard mediaTransferID == token, !Task.isCancelled, snapshot == project else {
                try? FileManager.default.removeItem(at: url)
                if mediaTransferID == token { lastError = "剪辑内容已变化，请重新导出。" }
                return false
            }
            exportedNLEPackageURL = url
            let gaps = snapshot.shots.filter { !$0.isRendered }.count
            lastNotice = gaps == 0 ? "已打包剪辑工程、字幕和原视频。" : "已打包工程，\(gaps) 个未拍镜头保留为空位。"
            Haptics.select()
            return true
        } catch {
            if mediaTransferID == token {
                lastError = (error as? WuMindDramaMediaTransfer.Failure)?.errorDescription
                    ?? "工程未导出，请检查素材和可用存储空间。"
            }
            return false
        }
    }

    private nonisolated static func compressedTimeline(_ snapshot: WuMindShortDramaProject, media: URL) throws -> URL {
        let files = FileManager.default
        let dir = try WuMindDramaMediaTransfer.stage(snapshot, media: media, temporary: files.temporaryDirectory)
        defer { try? files.removeItem(at: dir) }
        let zip = files.temporaryDirectory.appendingPathComponent(dir.lastPathComponent + ".zip", isDirectory: false)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: dir, options: .forUploading, error: &coordinationError) { archive in
            do {
                try files.copyItem(at: archive, to: zip)
                try files.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: zip.path)
            } catch {
                copyError = error
            }
        }
        do {
            if let coordinationError { throw coordinationError }
            if let copyError { throw copyError }
            let values = try zip.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { throw CocoaError(.fileWriteUnknown) }
            return zip
        } catch {
            try? files.removeItem(at: zip)
            throw error
        }
    }

    // MARK: - Wave B.1：场次级长镜头合并

    func sceneMergeCandidates() -> [WuMindSceneMergeCandidate] {
        WuMindWaveBProduction.analyzeSceneMergeCandidates(
            project: project,
            modelLongTakePassRate: 0.74,
            yuanPerSecond: 0.72,
            allowedDurations: activeModelAllowedDurations()
        )
    }

    func applyLongTakePlaceholderNote(for candidate: WuMindSceneMergeCandidate) {
        let groupTag = "SCENE-MERGED-\(candidate.id.prefix(6))"
        for id in candidate.shotIDs {
            if let idx = project.shots.firstIndex(where: { $0.id == id }) {
                project.shots[idx].mergedSceneGroupID = groupTag
            }
        }
        project.updatedAt = Date()
        persistProject()
        lastNotice = "已将「\(candidate.sceneGroup)」连续 \(candidate.shotIDs.count) 镜（共 \(Int(candidate.totalDurationSeconds.rounded()))s）标记为场次长镜头试拍组。"
    }

    // MARK: - Wave B.2：实拍与生成融合（V2V）

    func attachLiveActionVideo(shotID: UUID, sourceURL: URL, mode: WuMindLiveActionFusionMode, preserveAudio: Bool = true) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let mediaDir = Self.projectMediaDir(projectID: project.id, create: true)
        let fileName = "v2v_\(shotID.uuidString.prefix(8))_\(sourceURL.lastPathComponent)"
        let dest = mediaDir.appendingPathComponent(fileName)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            let accessed = sourceURL.startAccessingSecurityScopedResource()
            defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
            try FileManager.default.copyItem(at: sourceURL, to: dest)
            project.shots[idx].liveActionFusion = WuMindLiveActionFusionSpec(
                localVideoFileName: fileName,
                mode: mode,
                preserveOriginalAudio: preserveAudio,
                stylePrompt: project.visualStyleAnchor
            )
            project.updatedAt = Date()
            persistProject()
            lastNotice = "已绑定实拍表演视频（\(mode.rawValue)）。"
            Haptics.select()
        } catch {
            lastError = "导入实拍视频失败：\(error.localizedDescription)"
        }
    }

    func removeLiveActionVideo(shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].liveActionFusion = nil
        project.updatedAt = Date()
        persistProject()
    }

    // MARK: - Wave B.3：参考视频智能拆片

    func deconstructReferenceVideo(url: URL, originalPremise: String, using chatStore: WuMindStore) async -> WuMindReferenceBreakdown? {
        isRunningIntelligenceTask = true
        intelligenceStatusText = "正在抽取参考视频关键帧并智能拉片…"
        defer {
            isRunningIntelligenceTask = false
            intelligenceStatusText = ""
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let pid = project.id, session = chatStore.managedSessionID
        let gateway = chatStore.gatewayBaseURL, channel = chatStore.channel
        var attachments: [AIProviderMessage.ImageAttachment] = []
        for frac in stride(from: 0.08, through: 0.92, by: 0.14) {
            if let b64 = await Self.extractVideoFrameBase64(url: url, atFraction: frac, maxSide: 512), !b64.isEmpty {
                attachments.append(AIProviderMessage.ImageAttachment(mimeType: "image/jpeg", base64Data: b64))
            }
        }
        guard !Task.isCancelled, pid == project.id, session == chatStore.managedSessionID,
              gateway == chatStore.gatewayBaseURL, channel == chatStore.channel else { return nil }
        guard !attachments.isEmpty else {
            lastError = "未能从所选视频中读取有效画面帧。"
            return nil
        }

        let prompt = WuMindWaveBProduction.referenceDeconstructSystemPrompt(
            originalPremise: originalPremise.isEmpty ? project.premise : originalPremise,
            genre: project.genre,
            targetDurationSeconds: project.targetDurationSeconds
        )
        do {
            let resp = try await runDramaChat(chatStore,
                messages: [AIProviderMessage(role: .user, text: prompt, images: attachments)],
                systemPrompt: "你是资深影视剪辑拉片导演，仅输出合法 JSON。",
                deepThinking: false,
                overrideModelID: nil,
                includeWarningsInAnswer: false
            )
            if let breakdown = WuMindWaveBProduction.parseReferenceBreakdown(from: resp.answer) {
                lastNotice = "拆片完成：共识别 \(breakdown.beats.count) 个节奏拍（均镜长 \(String(format: "%.1f", breakdown.avgShotLength))s）。"
                return breakdown
            }
            lastError = "拆片解析失败，请更换更清晰的视频片段重试。"
        } catch is CancellationError {
            return nil
        } catch {
            lastError = "参考视频拆片失败：\(error.localizedDescription)"
        }
        return nil
    }

    // MARK: - Wave B.4：多语言短剧发行

    func generateMultilingualDubbing(language: WuMindDistributionLanguage, using chatStore: WuMindStore) async -> Int {
        guard !isRunningIntelligenceTask else { return 0 }
        isRunningIntelligenceTask = true
        intelligenceStatusText = "正在生成 \(language.displayName) 本地化译制与配音…"
        defer {
            isRunningIntelligenceTask = false
            intelligenceStatusText = ""
        }
        let source = project, session = chatStore.managedSessionID
        let gateway = chatStore.gatewayBaseURL, channel = chatStore.channel
        let wantsSpeech = cloudAudioEnabled && channel == .managed
        let prompt = WuMindWaveBProduction.multilingualTranslationSystemPrompt(project: source, language: language)
        do {
            let resp = try await runDramaChat(chatStore,
                messages: [AIProviderMessage(role: .user, text: prompt)],
                systemPrompt: "你是专业短剧出海译制导演，仅输出合法 JSON。",
                deepThinking: false,
                overrideModelID: nil,
                includeWarningsInAnswer: false
            )
            guard source.shots == project.shots else {
                lastError = "分镜已变化，已停止译制。"
                return 0
            }
            let tracks = WuMindWaveBProduction.parseLocalizedDialogues(from: resp.answer, project: source, language: language)
            guard !tracks.isEmpty else {
                lastError = "未解析出有效译文，请重试。"
                return 0
            }
            let mediaDir = Self.projectMediaDir(projectID: source.id, create: true)
            let token = chatStore.managedSessionToken
            let voices = ["warmFemale": "nova", "brightFemale": "shimmer", "steadyMale": "onyx",
                          "deepMale": "echo", "narrator": "alloy"]
            var synthesized = 0, reused = 0
            var speechFailure: String?
            func current(_ idx: Int) -> Bool {
                !Task.isCancelled && project.id == source.id && session == chatStore.managedSessionID &&
                channel == chatStore.channel && gateway == chatStore.gatewayBaseURL &&
                project.shots.indices.contains(idx) && project.shots[idx] == source.shots[idx]
            }
            // Save translations even if a budget refusal stops further audio requests.
            for (idx, shot) in source.shots.enumerated() {
                guard var track = tracks[shot.id] else { continue }
                guard current(idx) else { throw CancellationError() }
                let name = "dub_\(language.rawValue)_\(shot.id.uuidString).mp3"
                let url = mediaDir.appendingPathComponent(name)
                if let previous = shot.localizedTracks[language.rawValue],
                   previous.translatedDialogue == track.translatedDialogue,
                   previous.voicePresetRaw == track.voicePresetRaw,
                   previous.localAudioFileName == name, FileManager.default.fileExists(atPath: url.path) {
                    track.localAudioFileName = name
                    reused += 1
                } else if wantsSpeech, speechFailure == nil {
                    do {
                        guard let token, cloudAudioEnabled, token == chatStore.managedSessionToken else {
                            throw AIVideoToolError.generationFailed("请检查云端配音开关和登录状态。")
                        }
                        let data = try await speech(gatewayURL: gateway, userToken: token, text: track.translatedDialogue,
                            voice: voices[track.voicePresetRaw] ?? "alloy", format: "mp3", speed: 1,
                            instructions: "以 \(language.displayName) 自然演绎这一句台词。")
                        guard current(idx) else { throw CancellationError() }
                        try data.write(to: url, options: [.atomic, .completeFileProtection])
                        track.localAudioFileName = name
                        synthesized += 1
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        speechFailure = error.localizedDescription
                    }
                }
                guard current(idx) else { throw CancellationError() }
                project.shots[idx].localizedTracks[language.rawValue] = track
            }
            project.updatedAt = Date()
            persistProject()
            lastNotice = "已译制 \(tracks.count) 镜 \(language.displayName) 台词，新增配音 \(synthesized) 条，复用 \(reused) 条。"
            if let speechFailure { lastError = "已暂停后续配音，译文已保留。\(speechFailure)" }
            return tracks.count
        } catch is CancellationError {
            return 0
        } catch {
            lastError = "多语言译制失败：\(error.localizedDescription)"
            return 0
        }
    }

    // MARK: - Wave B.5：自动宣发制作包

    func exportPromoKit(cutKind: WuMindPromoCutKind, focusActorName: String? = nil) async -> WuMindPromoPlan? {
        guard !isRunningIntelligenceTask, promoExportID == nil else { return nil }
        let token = UUID()
        let original = project
        lastPromoExportURL = nil
        lastPromoPosterImage = nil
        let plan = WuMindWaveBProduction.buildPromoPlan(project: project, cutKind: cutKind, focusActorName: focusActorName)
        let renderedShots = project.shots.filter { plan.selectedShotIDs.contains($0.id) && $0.isRendered }
        guard !renderedShots.isEmpty else {
            lastError = "当前所选高光镜头尚未成片，请先完成至少 1 个镜头的拍摄。"
            return plan
        }
        promoExportID = token
        isRunningIntelligenceTask = true
        intelligenceStatusText = "正在自动剪辑 \(cutKind.rawValue) 与宣发海报…"
        defer {
            if promoExportID == token {
                promoExportID = nil
                isRunningIntelligenceTask = false
                intelligenceStatusText = ""
            }
        }
        var promoProj = project
        promoProj.shots = renderedShots
        let mediaDir = Self.projectMediaDir(projectID: project.id, create: true)
        do {
            let summary = try await WuMindShortDramaComposer.exportVerticalMP4WithSummary(
                project: promoProj,
                mediaDirectory: mediaDir,
                filenamePrefix: "PROMO_\(cutKind.rawValue)"
            ) { _ in }
            guard promoExportID == token, !Task.isCancelled, original == project else {
                try? FileManager.default.removeItem(at: summary.url)
                if promoExportID == token { lastError = "剪辑内容已变化，请重新导出宣发片。" }
                return nil
            }
            lastPromoExportURL = summary.url
            let posterURL = FileManager.default.temporaryDirectory.appendingPathComponent("poster_\(UUID().uuidString.prefix(8)).png")
            defer { try? FileManager.default.removeItem(at: posterURL) }
            if var variant = WuMindMultiPlatformPublishEngine.buildVariants(
                from: project,
                douyinAccountName: douyinAccountName,
                douyinAuthorized: isDouyinAuthorized
            ).first(where: { $0.platform == .douyin }) {
                variant.coverHeadline = plan.hookHeadline
                variant.coverSubheadline = plan.subHeadline
                variant.title = plan.hookHeadline
                variant.caption = plan.posterTagline
                try? WuMindShortDramaComposer.renderPlatformCoverPNG(variant: variant, project: project, to: posterURL)
            }
            if let data = try? Data(contentsOf: posterURL) {
                lastPromoPosterImage = UIImage(data: data)
            }
            lastNotice = lastPromoPosterImage == nil ? "宣发片已生成，封面未生成。" : "宣发包已生成：\(cutKind.rawValue)（\(String(format: "%.1f", summary.verifiedDurationSeconds))s）+ 竖版封面海报。"
            return plan
        } catch {
            if promoExportID == token { lastError = "宣发片未生成，请检查本地素材和存储空间。" }
            return nil
        }
    }

    // MARK: - Wave B.6：视频内局部框选编辑

    func saveRegionEditSpec(shotID: UUID, spec: WuMindVideoRegionEditSpec?, using chatStore: WuMindStore) -> WuMindCapabilityValidationResult {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else {
            return WuMindCapabilityValidationResult(supported: false, reason: "找不到目标镜头。", alternativeHint: nil)
        }
        guard let spec else {
            project.shots[idx].regionEditSpec = nil
            project.updatedAt = Date()
            persistProject()
            return WuMindCapabilityValidationResult(supported: true, reason: nil, alternativeHint: nil)
        }
        let modelID = project.shots[idx].preferredManagedModelID ?? project.defaultManagedModelID ?? "doubao-seedance-2-6-flash"
        let klingDirect = chatStore.officialCapabilities?.officialChannels.klingDirect == true
        let check = WuMindWaveBProduction.validateRegionEditSupport(modelID: modelID, klingOfficialDirect: klingDirect)
        project.shots[idx].regionEditSpec = spec
        project.updatedAt = Date()
        persistProject()
        return check
    }
}
