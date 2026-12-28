import Combine
import Foundation

/// Native weekly screens share the same operations. WorkBuddy retains its old
/// persistent store. A SatOps login has separate in-memory data and edit queues.
@MainActor
final class WeeklyPlannerWorkspace: ObservableObject {
    unowned let app: AppStore
    let client: any WeeklyPlannerService
    var isSatOps: Bool { client is SatOpsPlannerClient }
    var settings: AppSettings { app.settings }
    private var observation: AnyCancellable?
    @Published private var departmentState: WeeklyPlannerState?
    @Published private(set) var reloadNeeded = false

    var weeklyPlanner: WeeklyPlannerState {
        get { isSatOps ? (departmentState ?? WeeklyPlannerState()) : app.weeklyPlanner }
        set {
            if isSatOps { departmentState = newValue }
            else { app.weeklyPlanner = newValue }
        }
    }

    init(workBuddy app: AppStore) {
        self.app = app
        client = WorkBuddyPlannerClient.shared
        weeklyPlannerSignedIn = WorkBuddySessionCredentials.loadFromKeychain()?.isUsable == true
        observation = app.$weeklyPlanner.dropFirst().sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    init(app: AppStore, satOps: SatOpsPlannerClient, snapshot: WeeklyPlannerSnapshot) {
        self.app = app
        client = satOps
        weeklyPlannerSignedIn = true
        departmentState = WeeklyPlannerState(snapshot: snapshot, lastSync: Date())
    }

    func invalidateDepartment() {
        guard isSatOps else { return }
        weeklyPlannerSessionEpoch &+= 1
        weeklyMutationGeneration &+= 1
        weeklyWorkMutationTail.values.forEach { $0.cancel() }
        weeklyWorkMutationTail.removeAll()
        weeklyWorkMutationSeq.removeAll()
        weeklyWorkBaseline.removeAll()
        weeklyPlannerSignedIn = false
        departmentState = WeeklyPlannerState()
    }

    /// 部门周工作台正在同步或写入云端
    @Published var isSyncingWeeklyPlanner = false
    /// 并发同步/写入计数，防止一个先结束的请求把正在运行的同步指示器误置为 false
    var weeklyPlannerSyncCount: Int = 0
    /// 单条工作项的递增变更序号，防止连点 +20% 与后台拉取乱序互相覆盖或误回滚
    var weeklyWorkMutationSeq: [Int: Int] = [:]
    /// 单条工作项在连续乐观更新前的最近服务端确认基线，确保连点离线全部失败时回滚到真实服务端值
    var weeklyWorkBaseline: [Int: WeeklyWork] = [:]
    /// 单条工作项的串行写入队列尾任务，保证连点 +20% 的 PATCH 严格按点击顺序落库
    var weeklyWorkMutationTail: [Int: Task<Void, Never>] = [:]
    /// 全局工作台写入代际：任意本地写入递增，丢弃早于本次写入发起的陈旧快照拉取
    var weeklyMutationGeneration: Int = 0
    /// WorkBuddy 会话已过期，需要重新登录
    @Published var weeklyPlannerNeedsRelogin = false
    /// WorkBuddy 是否存在可用本机登录态（由 Keychain 同步驱动，避免每次视图刷新同步读钥匙串）
    @Published var weeklyPlannerSignedIn: Bool
    /// WorkBuddy 会话代际：登录/登出时递增，彻底隔离旧的在途刷新请求覆盖新登录态
    var weeklyPlannerSessionEpoch: Int = 0
    /// 登录弹窗是否正处于打开态：防止从微信/短信切回前台时静默同步旧失效凭证抢占状态
    var isWeeklyPlannerLoginPresented: Bool = false

}

extension WeeklyPlannerWorkspace {
    /// 是否已登录 WorkBuddy 工作台（演示模式默认已登录）
    var isWeeklyPlannerSignedIn: Bool {
        if AppStore.isDemo { return true }
        return weeklyPlannerSignedIn
    }

    /// 当前登录人的档案（未完善资料时为 nil）
    var weeklyPlannerMe: WeeklyProfile? {
        weeklyPlanner.snapshot.currentProfile
    }

    /// 首页卡片是否优先展示部门周工作台（已登录、有本地缓存、或处于演示模式且尚未切到旧表）
    var prefersWeeklyPlannerCard: Bool {
        AppStore.isDemo || isWeeklyPlannerSignedIn || !weeklyPlanner.snapshot.works.isEmpty || !weeklyPlanner.snapshot.profiles.isEmpty
    }

    /// 我的本周待推进工作（按延期/超期优先，再按进度升序）
    func myPendingWeeklyWorks(weekKey: String = WeeklyWeek.weekKey(of: Date()),
                              todayISO: String = WeeklyWeek.todayISO()) -> [WeeklyWork] {
        let snap = weeklyPlanner.snapshot
        let weekWorks = snap.works.filter { $0.weekKey == weekKey && WeeklyPlannerAnalytics.isPending($0) }
        let mine: [WeeklyWork]
        if let me = snap.currentProfile {
            mine = weekWorks.filter { $0.ownerID == me.userID }
        } else if !settings.aliases.isEmpty {
            let names = Set(settings.aliases.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            mine = weekWorks.filter { w in
                let owner = (w.ownerName ?? snap.profile(for: w.ownerID)?.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return names.contains(owner)
            }
        } else {
            mine = []
        }
        return mine.sorted { a, b in
            let ao = WeeklyPlannerAnalytics.isOverdue(a, todayISO: todayISO)
            let bo = WeeklyPlannerAnalytics.isOverdue(b, todayISO: todayISO)
            if ao != bo { return ao }
            if a.priority != b.priority {
                let rank: (WeeklyPriority) -> Int = { $0 == .high ? 0 : ($0 == .normal ? 1 : 2) }
                return rank(a.priority) < rank(b.priority)
            }
            return a.progress < b.progress
        }
    }

    /// 下一个周一早上 9 点提醒我在「部门周工作台」待推进事项（单次触发，避免旧任务每周循环播报）
    func scheduleMeetingReminder() async {
        guard !isSatOps else { return }
        guard settings.meetingMineReminder, !AppStore.isDemo else {
            await NotificationService.scheduleMeetingReminder([])
            return
        }
        let now = Date()
        let nextMonday = NotificationService.nextMondayMorning(after: now)
        let targetWeek = WeeklyWeek.weekKey(of: nextMonday)
        let targetISO = WeeklyWeek.todayISO(nextMonday)
        var pending = myPendingWeeklyWorks(weekKey: targetWeek, todayISO: targetISO)
        if pending.isEmpty {
            let currentWeek = WeeklyWeek.weekKey(of: now)
            if currentWeek != targetWeek {
                pending = myPendingWeeklyWorks(weekKey: currentWeek, todayISO: WeeklyWeek.todayISO(now))
            }
        }
        await NotificationService.scheduleMeetingReminder(pending.map(\.title), fireDate: nextMonday)
    }

    // MARK: - 会话与链接配置

    func completeWeeklyPlannerSignIn(_ creds: WorkBuddySessionCredentials) async {
        guard !isSatOps, creds.isUsable else {
            ToastCenter.shared.show("未能确认 WorkBuddy 登录，请重试", style: .error)
            return
        }
        weeklyPlannerSessionEpoch &+= 1
        weeklyMutationGeneration &+= 1
        weeklyWorkBaseline.removeAll()
        weeklyWorkMutationSeq.removeAll()
        weeklyWorkMutationTail.removeAll()
        let saved = await WorkBuddyPlannerClient.shared.setCredentials(creds)
        weeklyPlannerSignedIn = creds.isUsable
        weeklyPlannerNeedsRelogin = false
        weeklyPlanner.lastError = nil
        if !saved {
            ToastCenter.shared.show("登录态已生效（本机钥匙串写入受限，下次冷启可能需要重新登录）", style: .info)
        }
        let targetURL = WeeklyPlannerEndpoint(origin: creds.origin, sharecode: creds.sharecode).shareURLString
        if weeklyPlanner.plannerURL != targetURL {
            weeklyPlanner.plannerURL = targetURL
        }
        _ = await refreshWeeklyPlanner(silent: false, force: true)
    }

    func signOutWeeklyPlanner() async {
        if isSatOps {
            app.department.disconnect(self)
            return
        }
        weeklyPlannerSessionEpoch &+= 1
        weeklyMutationGeneration &+= 1
        weeklyWorkBaseline.removeAll()
        weeklyWorkMutationSeq.removeAll()
        weeklyWorkMutationTail.removeAll()
        let origin = WeeklyPlannerEndpoint.workBuddyEndpoint(weeklyPlanner.nativeConnectionURL)?.origin
        await WorkBuddyPlannerClient.shared.signOutRemoteBestEffort()
        _ = await WorkBuddyPlannerClient.shared.setCredentials(nil)
        if let origin {
            await WorkBuddyWebAuthModel.clearHostAuthStorage(origin: origin)
        }
        weeklyPlannerSignedIn = false
        weeklyPlannerNeedsRelogin = false
        weeklyPlanner.snapshot = WeeklyPlannerSnapshot()
        weeklyPlanner.lastSync = nil
        weeklyPlanner.lastError = nil
        ToastCenter.shared.show("已退出部门周工作台登录", style: .info)
    }

    @discardableResult
    func updateWeeklyReportURL(_ raw: String) -> Bool {
        guard !isSatOps, let url = WeeklyPlannerEndpoint.reportURL(raw) else {
            ToastCenter.shared.show("请使用默认周报网址，或不含账号和查询参数的 HTTPS 地址", style: .error)
            return false
        }
        weeklyPlanner.reportURLOverride = url.absoluteString == WeeklyPlannerEndpoint.defaultURLString
            ? nil : url.absoluteString
        ToastCenter.shared.show("已保存周报网址", style: .success)
        return true
    }

    @discardableResult
    func updateWeeklyPlannerURL(_ raw: String) -> Bool {
        guard !isSatOps, let parsed = WeeklyPlannerEndpoint.workBuddyEndpoint(raw) else {
            ToastCenter.shared.show("请填写 WorkBuddy 同步地址。周报网址请在上方设置", style: .error)
            return false
        }
        weeklyPlanner.plannerURL = parsed.shareURLString
        ToastCenter.shared.show("已保存工作台地址", style: .success)
        return true
    }

    // MARK: - 同步拉取

    /// 专供 SwiftUI `.refreshable` 调用：使用非结构化任务执行拉取，避免下拉手势回弹或切换标签时被系统取消而误报「网络连接失败：已取消」。
    func refreshWeeklyPlannerDetached(silent: Bool = false) async {
        let task = Task { @MainActor in
            _ = await self.refreshWeeklyPlanner(silent: silent, force: true)
        }
        _ = await task.value
    }

    private func beginWeeklyPlannerSync() {
        weeklyPlannerSyncCount += 1
        isSyncingWeeklyPlanner = true
    }

    private func endWeeklyPlannerSync() {
        weeklyPlannerSyncCount = max(0, weeklyPlannerSyncCount - 1)
        isSyncingWeeklyPlanner = weeklyPlannerSyncCount > 0
    }

    // A successful write must not be re-submitted just because the follow-up
    // read failed. Mark the dashboard stale and allow only a read on retry.
    private func snapshotAfterWrite(epoch: Int, generation: Int) async -> WeeklyPlannerSnapshot? {
        guard weeklyPlannerSessionEpoch == epoch, weeklyMutationGeneration == generation else { return nil }
        do {
            let snapshot = try await client.fetchSnapshot()
            guard weeklyPlannerSessionEpoch == epoch, weeklyMutationGeneration == generation else { return nil }
            reloadNeeded = false
            return snapshot
        } catch {
            guard isSatOps, weeklyPlannerSessionEpoch == epoch, weeklyMutationGeneration == generation else { return nil }
            if error as? SatOpsPayloadError == .passwordChangeRequired {
                app.department.requirePasswordChange(self)
            } else if let reason = error as? WorkBuddyPlannerError, case .sessionExpired = reason {
                app.department.disconnect(self, expired: true)
            } else {
                reloadNeeded = true
            }
            return nil
        }
    }

    /// 合并服务端最新快照与仍在途的本地乐观进度（校验会话代际与全局写入代际，防止旧请求复活刚删除或已修改的工作项）
    private func mergeWeeklySnapshot(_ incoming: WeeklyPlannerSnapshot, startEpoch: Int, expectedGeneration: Int) -> WeeklyPlannerSnapshot? {
        guard weeklyPlannerSessionEpoch == startEpoch, weeklyMutationGeneration == expectedGeneration else { return nil }
        guard !weeklyWorkBaseline.isEmpty else { return incoming }
        var merged = incoming
        let localByID = Dictionary(uniqueKeysWithValues: weeklyPlanner.snapshot.works.map { ($0.id, $0) })
        for workID in weeklyWorkBaseline.keys {
            guard let localWork = localByID[workID] else { continue }
            if let idx = merged.works.firstIndex(where: { $0.id == workID }) {
                merged.works[idx] = localWork
            }
        }
        return merged
    }

    @discardableResult
    func refreshWeeklyPlanner(silent: Bool = false, force: Bool = false) async -> Bool {
        if AppStore.isDemo {
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            weeklyPlanner.lastError = nil
            if !silent {
                Haptics.success()
                ToastCenter.shared.show("已刷新同步（共 \(weeklyPlanner.snapshot.works.count) 项工作）", style: .success)
            }
            return true
        }
        if !isSatOps, !weeklyPlannerSignedIn, WorkBuddySessionCredentials.loadFromKeychain()?.isUsable == true {
            weeklyPlannerSignedIn = true
        }
        guard isWeeklyPlannerSignedIn else {
            if !silent {
                weeklyPlannerNeedsRelogin = true
                ToastCenter.shared.show("尚未登录部门周工作台，请先登录", style: .error)
            }
            return false
        }
        if !force && isSyncingWeeklyPlanner { return false }
        let startEpoch = weeklyPlannerSessionEpoch
        let startGen = weeklyMutationGeneration
        beginWeeklyPlannerSync()
        defer { endWeeklyPlannerSync() }

        do {
            let snap = try await self.client.fetchSnapshot()
            guard let mergedSnap = mergeWeeklySnapshot(snap, startEpoch: startEpoch, expectedGeneration: startGen) else { return false }
            var next = weeklyPlanner
            next.snapshot = mergedSnap
            next.lastSync = Date()
            next.lastError = nil
            weeklyPlanner = next
            reloadNeeded = false
            weeklyPlannerNeedsRelogin = false
            if !silent {
                Haptics.success()
                ToastCenter.shared.show("已刷新同步（共 \(weeklyPlanner.snapshot.works.count) 项工作）", style: .success)
            }
            if !isSatOps { await pushWeeklyPlannerToWeChatIfDue(force: false) }
            return true
        } catch is CancellationError {
            return false
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            return false
        } catch SatOpsPayloadError.passwordChangeRequired {
            guard isSatOps, weeklyPlannerSessionEpoch == startEpoch else { return false }
            app.department.requirePasswordChange(self)
            return false
        } catch let err as WorkBuddyPlannerError {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastError = err.localizedDescription
            if case .sessionExpired = err {
                weeklyPlannerNeedsRelogin = true
                if isSatOps { app.department.disconnect(self, expired: true) }
                if !silent {
                    ToastCenter.shared.show(err.localizedDescription, style: .error)
                }
            } else if !silent {
                ToastCenter.shared.show(err.localizedDescription, style: .error)
            }
            return false
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastError = error.localizedDescription
            if !silent {
                ToastCenter.shared.show("同步失败：\(error.localizedDescription)", style: .error)
            }
            return false
        }
    }

    /// 回到前台时若超过 10 分钟未同步，静默刷新一次
    func refreshWeeklyPlannerIfDue() async {
        guard !AppStore.isDemo, isWeeklyPlannerSignedIn, !weeklyPlannerNeedsRelogin, !isWeeklyPlannerLoginPresented else { return }
        if let last = weeklyPlanner.lastSync, Date().timeIntervalSince(last) < 600 { return }
        _ = await refreshWeeklyPlanner(silent: true)
    }

    // MARK: - 工作项增删改查

    @discardableResult
    func saveWeeklyWork(editingID: Int?, payload: WorkBuddyWorkWritePayload) async -> Bool {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            let nowISO = ISO8601DateFormatter().string(from: Date())
            if let editingID, let idx = snap.works.firstIndex(where: { $0.id == editingID }) {
                var w = snap.works[idx]
                w.ownerID = payload.ownerID
                w.ownerName = payload.ownerName
                w.groupID = payload.groupID
                w.weekKey = payload.weekKey
                w.itemType = payload.itemType
                w.title = payload.title
                w.description = payload.description
                w.status = payload.status
                w.plannedDate = payload.plannedDate
                w.completedDate = payload.completedDate
                w.progress = payload.progress
                w.priority = payload.priority
                w.updatedAt = nowISO
                snap.works[idx] = w
                appendDemoLog(&snap, action: "更新工作", target: payload.title, detail: "\(payload.status.label) \(payload.progress)%")
            } else {
                let nextID = (snap.works.map(\.id).max() ?? 100) + 1
                let created = WeeklyWork(
                    id: nextID, ownerID: payload.ownerID, ownerName: payload.ownerName,
                    groupID: payload.groupID, weekKey: payload.weekKey, itemType: payload.itemType,
                    title: payload.title, description: payload.description, meetingNote: nil,
                    status: payload.status, plannedDate: payload.plannedDate, completedDate: payload.completedDate,
                    progress: payload.progress, priority: payload.priority, carriedFrom: nil, meetingID: nil,
                    createdBy: payload.createdBy, createdAt: nowISO, updatedAt: nowISO
                )
                snap.works.insert(created, at: 0)
                appendDemoLog(&snap, action: "新增工作", target: payload.title, detail: payload.weekKey)
            }
            weeklyPlanner.snapshot = snap
            ToastCenter.shared.show(editingID == nil ? "已新增工作项" : "已保存修改", style: .success)
            return true
        }

        let startEpoch = weeklyPlannerSessionEpoch
        beginWeeklyPlannerSync()
        defer { endWeeklyPlannerSync() }
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            if let editingID {
                try await self.client.updateWork(id: editingID, payload: payload)
                await self.client.logAction(action: "更新工作", target: payload.title, detail: "\(payload.status.label) \(payload.progress)%")
            } else {
                try await self.client.addWork(payload)
                await self.client.logAction(action: "新增工作", target: payload.title, detail: payload.weekKey)
            }
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            weeklyPlanner.lastError = nil
            ToastCenter.shared.show(editingID == nil ? "已同步新增到工作台" : "已同步修改到工作台", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func quickUpdateWeeklyWork(_ work: WeeklyWork, status: WeeklyWorkStatus? = nil, progress: Int? = nil) async -> Bool {
        let currentWork = weeklyPlanner.snapshot.works.first(where: { $0.id == work.id }) ?? work
        let newStatus = status ?? currentWork.status
        var newProgress = progress ?? currentWork.progress
        var completedDatePatch: String?? = nil

        if let status {
            if status == .completed {
                newProgress = 100
                completedDatePatch = .some(currentWork.completedDate ?? WeeklyWeek.todayISO())
            } else if currentWork.status == .completed {
                if newProgress == 100 && progress == nil { newProgress = 50 }
                completedDatePatch = .some(nil)
            }
        } else if let progress {
            if progress >= 100 && currentWork.status != .completed {
                completedDatePatch = .some(currentWork.completedDate ?? WeeklyWeek.todayISO())
            }
        }
        let clampedProgress = max(0, min(100, newProgress))
        let effectiveStatus: WeeklyWorkStatus = (status == nil && clampedProgress >= 100) ? .completed : newStatus
        let nowISO = ISO8601DateFormatter().string(from: Date())

        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.works.firstIndex(where: { $0.id == currentWork.id }) {
                snap.works[idx].status = effectiveStatus
                snap.works[idx].progress = clampedProgress
                if let patchedDate = completedDatePatch {
                    snap.works[idx].completedDate = patchedDate
                }
                snap.works[idx].updatedAt = nowISO
                appendDemoLog(&snap, action: "更新进度", target: currentWork.title, detail: "\(effectiveStatus.label) \(clampedProgress)%")
                weeklyPlanner.snapshot = snap
            }
            Haptics.success()
            ToastCenter.shared.show(
                effectiveStatus == .completed ? "已完成（100%），看板已更新" : "已更新：\(effectiveStatus.label) · \(clampedProgress)%",
                style: .success
            )
            return true
        }

        // 按单条工作项递增序号并严格串行落库：连点 +20% 绝不乱序覆盖服务端、绝不错误回退、绝不跨退出登录污染快照！
        let workID = currentWork.id
        let startEpoch = weeklyPlannerSessionEpoch
        if weeklyWorkBaseline[workID] == nil {
            weeklyWorkBaseline[workID] = currentWork
        }
        let nextSeq = (weeklyWorkMutationSeq[workID] ?? 0) &+ 1
        weeklyWorkMutationSeq[workID] = nextSeq
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration

        var optimistic = weeklyPlanner.snapshot
        if let idx = optimistic.works.firstIndex(where: { $0.id == workID }) {
            optimistic.works[idx].status = effectiveStatus
            optimistic.works[idx].progress = clampedProgress
            if let patchedDate = completedDatePatch {
                optimistic.works[idx].completedDate = patchedDate
            }
            optimistic.works[idx].updatedAt = nowISO
            weeklyPlanner.snapshot = optimistic
        }
        Haptics.tap()

        let priorTail = weeklyWorkMutationTail[workID]
        let workTask = Task<Bool, Never> { @MainActor [weak self] in
            if let priorTail {
                _ = await priorTail.value
            }
            guard let self, self.weeklyPlannerSessionEpoch == startEpoch else { return false }

            let patch = WorkBuddyWorkPatch(
                status: effectiveStatus,
                progress: clampedProgress,
                completedDate: completedDatePatch
            )
            do {
                let confirmed = try await self.client.updateWork(id: workID, patch: patch)
                guard self.weeklyPlannerSessionEpoch == startEpoch else { return false }
                let isLatest = self.weeklyWorkMutationSeq[workID] == nextSeq
                if isLatest {
                    self.weeklyWorkBaseline.removeValue(forKey: workID)
                    if let confirmed {
                        var merged = self.weeklyPlanner.snapshot
                        if let idx = merged.works.firstIndex(where: { $0.id == confirmed.id }) {
                            merged.works[idx] = confirmed
                            self.weeklyPlanner.snapshot = merged
                        }
                    }
                    self.weeklyPlanner.lastSync = Date()
                    self.weeklyPlanner.lastError = nil
                    Haptics.success()
                    ToastCenter.shared.show(
                        effectiveStatus == .completed ? "已同步：已完成（100%），看板已更新" : "已同步：\(effectiveStatus.label) · \(clampedProgress)%",
                        style: .success
                    )
                } else if let confirmed {
                    // 前一次连点已落库成功：推进确认基线，若后续连点离线失败只回滚到此真实服务端状态
                    self.weeklyWorkBaseline[workID] = confirmed
                }
                await self.client.logAction(action: "更新进度", target: currentWork.title, detail: "\(effectiveStatus.label) \(clampedProgress)%")
                if isLatest,
                   self.weeklyPlannerSessionEpoch == startEpoch,
                   self.weeklyMutationGeneration == myGen,
                   let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
                   let mergedSnap = self.mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                    self.weeklyPlanner.snapshot = mergedSnap
                    self.weeklyPlanner.lastSync = Date()
                }
                return true
            } catch {
                guard self.weeklyPlannerSessionEpoch == startEpoch else { return false }
                // 仅当本次失败请求仍是最新点击时才回滚并提示错误，避免先点失败误盖后点成功
                if self.weeklyWorkMutationSeq[workID] == nextSeq {
                    let baseline = self.weeklyWorkBaseline.removeValue(forKey: workID) ?? currentWork
                    var restored = self.weeklyPlanner.snapshot
                    if let idx = restored.works.firstIndex(where: { $0.id == workID }) {
                        restored.works[idx] = baseline
                        self.weeklyPlanner.snapshot = restored
                    }
                    self.handleWeeklyMutationError(error)
                }
                return false
            }
        }
        weeklyWorkMutationTail[workID] = Task { @MainActor [weak self] in
            _ = await workTask.value
            guard let self, self.weeklyPlannerSessionEpoch == startEpoch,
                  self.weeklyWorkMutationSeq[workID] == nextSeq else { return }
            self.weeklyWorkMutationTail.removeValue(forKey: workID)
        }
        return await workTask.value
    }

    @discardableResult
    func saveWeeklyWorkMeetingNote(_ work: WeeklyWork, note: String) async -> Bool {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: String? = trimmed.isEmpty ? nil : trimmed

        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.works.firstIndex(where: { $0.id == work.id }) {
                snap.works[idx].meetingNote = value
                snap.works[idx].updatedAt = ISO8601DateFormatter().string(from: Date())
                appendDemoLog(&snap, action: "周会备注", target: work.title, detail: value ?? "清空")
                weeklyPlanner.snapshot = snap
            }
            ToastCenter.shared.show("已保存例会备注", style: .success)
            return true
        }

        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.updateWork(
                id: work.id,
                patch: WorkBuddyWorkPatch(meetingNote: .some(value))
            )
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            var patched = weeklyPlanner.snapshot
            if let idx = patched.works.firstIndex(where: { $0.id == work.id }) {
                patched.works[idx].meetingNote = value
                weeklyPlanner.snapshot = patched
            }
            await self.client.logAction(action: "周会备注", target: work.title, detail: value ?? "清空")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已同步例会备注", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func deleteWeeklyWork(_ work: WeeklyWork) async -> Bool {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            snap.works.removeAll { $0.id == work.id }
            appendDemoLog(&snap, action: "删除工作", target: work.title, detail: work.weekKey)
            weeklyPlanner.snapshot = snap
            ToastCenter.shared.show("已删除工作项", style: .info)
            return true
        }

        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.deleteWork(id: work.id)
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyWorkBaseline.removeValue(forKey: work.id)
            var patched = weeklyPlanner.snapshot
            patched.works.removeAll { $0.id == work.id }
            weeklyPlanner.snapshot = patched
            await self.client.logAction(action: "删除工作", target: work.title, detail: work.weekKey)
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已删除工作项", style: .info)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    // MARK: - 顺延、周例会与资料建档

    func carryOverWeeklyWorks(fromWeek: String, toWeek: String) async -> Int? {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            let candidates = snap.works.filter {
                $0.weekKey == fromWeek && ($0.status == .inProgress || $0.status == .delayed)
            }
            let existingCarried = Set(snap.works.filter { $0.weekKey == toWeek }.compactMap(\.carriedFrom))
            var added = 0
            var nextID = (snap.works.map(\.id).max() ?? 100) + 1
            let nowISO = ISO8601DateFormatter().string(from: Date())
            for w in candidates where !existingCarried.contains(w.id) {
                var copy = w
                copy.id = nextID
                nextID += 1
                copy.weekKey = toWeek
                copy.carriedFrom = w.id
                copy.createdAt = nowISO
                copy.updatedAt = nowISO
                snap.works.insert(copy, at: 0)
                added += 1
            }
            if added > 0 {
                appendDemoLog(&snap, action: "顺延工作", target: toWeek, detail: "从 \(fromWeek) 顺延 \(added) 项")
                weeklyPlanner.snapshot = snap
            }
            ToastCenter.shared.show(added > 0 ? "已顺延 \(added) 项未完成工作到 \(toWeek)" : "\(fromWeek) 没有需要顺延的未完成项", style: added > 0 ? .success : .info)
            return added
        }

        let startEpoch = weeklyPlannerSessionEpoch
        beginWeeklyPlannerSync()
        defer { endWeeklyPlannerSync() }
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            let count = try await self.client.carryOverWorks(fromWeek: fromWeek, toWeek: toWeek)
            if count > 0 {
                await self.client.logAction(action: "顺延工作", target: toWeek, detail: "从 \(fromWeek) 顺延 \(count) 项")
            }
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return nil }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show(count > 0 ? "已顺延 \(count) 项工作到 \(toWeek)" : "\(fromWeek) 没有需要顺延的未完成项", style: count > 0 ? .success : .info)
            return count
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return nil }
            handleWeeklyMutationError(error)
            return nil
        }
    }

    @discardableResult
    func saveWeeklyMeeting(weekKey: String, meetingDate: String?, location: String?,
                           hostUserID: String?, notes: String?) async -> Bool {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.meetings.firstIndex(where: { $0.weekKey == weekKey }) {
                snap.meetings[idx].meetingDate = meetingDate
                snap.meetings[idx].location = location
                snap.meetings[idx].hostUserID = hostUserID
                snap.meetings[idx].notes = notes
            } else {
                let nextID = (snap.meetings.map(\.id).max() ?? 0) + 1
                snap.meetings.insert(WeeklyMeeting(id: nextID, weekKey: weekKey, meetingDate: meetingDate,
                                                   location: location, hostUserID: hostUserID, notes: notes), at: 0)
            }
            appendDemoLog(&snap, action: "保存周会信息", target: weekKey, detail: location ?? "")
            weeklyPlanner.snapshot = snap
            ToastCenter.shared.show("已保存周例会信息", style: .success)
            return true
        }

        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.saveMeeting(
                weekKey: weekKey, meetingDate: meetingDate, location: location,
                hostUserID: hostUserID, notes: notes
            )
            await self.client.logAction(action: "保存周会信息", target: weekKey, detail: location ?? "")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已同步周例会信息", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func bootstrapWeeklyProfile(displayName: String, groupID: String?) async -> Bool {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            ToastCenter.shared.show("请先填写您的姓名", style: .error)
            return false
        }
        if AppStore.isDemo {
            ToastCenter.shared.show("演示模式下已登录为吴庸", style: .info)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.bootstrapProfile(displayName: name, groupID: groupID)
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("资料已提交，等待管理员审批或直接进入", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    // MARK: - 组织管理（成员审批 / 角色 / 分组）

    @discardableResult
    func approveWeeklyMember(_ profile: WeeklyProfile, pass: Bool) async -> Bool {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.profiles.firstIndex(where: { $0.userID == profile.userID }) {
                if pass {
                    snap.profiles[idx].approved = true
                } else {
                    snap.profiles.remove(at: idx)
                }
                appendDemoLog(&snap, action: pass ? "批准成员" : "拒绝成员", target: profile.displayName, detail: "")
                weeklyPlanner.snapshot = snap
            }
            ToastCenter.shared.show(pass ? "已批准 \(profile.displayName) 加入" : "已拒绝 \(profile.displayName)", style: .success)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.approveMember(targetUID: profile.userID, pass: pass)
            await self.client.logAction(action: pass ? "批准成员" : "拒绝成员", target: profile.displayName, detail: "")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show(pass ? "已批准 \(profile.displayName) 加入" : "已拒绝 \(profile.displayName)", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func updateWeeklyMember(_ profile: WeeklyProfile, displayName: String, role: WeeklyRole,
                            groupID: String?, managedGroupIDs: [String]) async -> Bool {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.profiles.firstIndex(where: { $0.userID == profile.userID }) {
                snap.profiles[idx].displayName = trimmedName
                snap.profiles[idx].role = role
                snap.profiles[idx].groupID = groupID
                snap.profiles[idx].managedGroupIDs = managedGroupIDs
                appendDemoLog(&snap, action: "修改成员", target: trimmedName, detail: role.label)
                weeklyPlanner.snapshot = snap
            }
            ToastCenter.shared.show("已更新成员资料", style: .success)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            if trimmedName != profile.displayName {
                try await self.client.renameMember(targetUID: profile.userID, newName: trimmedName)
            }
            try await self.client.setMemberProfile(
                targetUID: profile.userID, role: role, groupID: groupID, managedGroupIDs: managedGroupIDs
            )
            await self.client.logAction(action: "修改成员", target: trimmedName, detail: role.label)
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已同步成员设置", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func deleteWeeklyMember(_ profile: WeeklyProfile) async -> Bool {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.profiles.firstIndex(where: { $0.userID == profile.userID }) {
                snap.profiles[idx].deleted = true
                appendDemoLog(&snap, action: "移出成员", target: profile.displayName, detail: "")
                weeklyPlanner.snapshot = snap
            }
            ToastCenter.shared.show("已将 \(profile.displayName) 移出（可在已移出列表恢复）", style: .info)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.deleteMember(targetUID: profile.userID)
            await self.client.logAction(action: "移出成员", target: profile.displayName, detail: "")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已移出 \(profile.displayName)", style: .info)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func restoreWeeklyMember(_ profile: WeeklyProfile) async -> Bool {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.profiles.firstIndex(where: { $0.userID == profile.userID }) {
                snap.profiles[idx].deleted = false
                appendDemoLog(&snap, action: "恢复成员", target: profile.displayName, detail: "")
                weeklyPlanner.snapshot = snap
            }
            ToastCenter.shared.show("已恢复 \(profile.displayName)", style: .success)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.restoreMember(targetUID: profile.userID)
            await self.client.logAction(action: "恢复成员", target: profile.displayName, detail: "")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已恢复 \(profile.displayName)", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func addWeeklyGroup(name: String, description: String?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            let nextID = (snap.groups.map(\.id).max() ?? 0) + 1
            snap.groups.append(WeeklyGroup(id: nextID, name: trimmed, description: description))
            appendDemoLog(&snap, action: "新建分组", target: trimmed, detail: "")
            weeklyPlanner.snapshot = snap
            ToastCenter.shared.show("已新建分组「\(trimmed)」", style: .success)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.addGroup(name: trimmed, description: description)
            await self.client.logAction(action: "新建分组", target: trimmed, detail: "")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已新建分组「\(trimmed)」", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func updateWeeklyGroup(_ group: WeeklyGroup, name: String, description: String?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            if let idx = snap.groups.firstIndex(where: { $0.id == group.id }) {
                snap.groups[idx].name = trimmed
                snap.groups[idx].description = description
                appendDemoLog(&snap, action: "修改分组", target: trimmed, detail: "")
                weeklyPlanner.snapshot = snap
            }
            ToastCenter.shared.show("已保存分组修改", style: .success)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.updateGroup(id: group.id, name: trimmed, description: description)
            await self.client.logAction(action: "修改分组", target: trimmed, detail: "")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已同步分组修改", style: .success)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    @discardableResult
    func deleteWeeklyGroup(_ group: WeeklyGroup) async -> Bool {
        if AppStore.isDemo {
            var snap = weeklyPlanner.snapshot
            snap.groups.removeAll { $0.id == group.id }
            appendDemoLog(&snap, action: "删除分组", target: group.name, detail: "")
            weeklyPlanner.snapshot = snap
            ToastCenter.shared.show("已删除分组「\(group.name)」", style: .info)
            return true
        }
        let startEpoch = weeklyPlannerSessionEpoch
        weeklyMutationGeneration &+= 1
        let myGen = weeklyMutationGeneration
        do {
            try await self.client.deleteGroup(id: group.id)
            await self.client.logAction(action: "删除分组", target: group.name, detail: "")
            if let fresh = await self.snapshotAfterWrite(epoch: startEpoch, generation: myGen),
               let mergedSnap = mergeWeeklySnapshot(fresh, startEpoch: startEpoch, expectedGeneration: myGen) {
                weeklyPlanner.snapshot = mergedSnap
            }
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            weeklyPlanner.lastSync = reloadNeeded ? nil : Date()
            ToastCenter.shared.show("已删除分组「\(group.name)」", style: .info)
            return true
        } catch {
            guard weeklyPlannerSessionEpoch == startEpoch else { return false }
            handleWeeklyMutationError(error)
            return false
        }
    }

    // MARK: - 工作留痕一键转为周工作项

    @discardableResult
    func createWeeklyWorkFromWorkLog(_ entry: WorkLogEntry,
                                     weekKey: String = WeeklyWeek.weekKey(of: Date()),
                                     itemType: WeeklyItemType = .work,
                                     priority: WeeklyPriority = .normal) async -> Bool {
        guard isWeeklyPlannerSignedIn, let me = weeklyPlannerMe, me.approved else {
            ToastCenter.shared.show("请先在「部门周工作台」完成登录并审批后再转为周报", style: .warning)
            return false
        }
        let rawTitle = !entry.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            : (entry.transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? entry.transcript!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "\(entry.kind.title)记录（\(entry.date.formatted(date: .abbreviated, time: .shortened))）")
        let title = String(rawTitle.prefix(60))
        var descParts: [String] = []
        if rawTitle.count > 60 { descParts.append(rawTitle) }
        if let transcript = entry.transcript?.trimmingCharacters(in: .whitespacesAndNewlines),
           !transcript.isEmpty, transcript != rawTitle {
            descParts.append("录音转写：\(transcript)")
        }
        if let shift = entry.shift, !shift.isEmpty {
            descParts.append("来源：工作留痕 · \(entry.date.formatted(date: .abbreviated, time: .shortened))（\(shift)）")
        } else {
            descParts.append("来源：工作留痕 · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
        }
        let payload = WorkBuddyWorkWritePayload(
            ownerID: me.userID,
            ownerName: me.displayName,
            groupID: me.groupID,
            weekKey: weekKey,
            itemType: itemType,
            title: title,
            description: descParts.joined(separator: "\n"),
            status: .inProgress,
            plannedDate: WeeklyWeek.range(of: weekKey)?.end,
            completedDate: nil,
            progress: 20,
            priority: priority,
            createdBy: me.userID
        )
        return await saveWeeklyWork(editingID: nil, payload: payload)
    }

    // MARK: - 微信周报摘要推送

    @discardableResult
    func pushWeeklyPlannerToWeChatIfDue(force: Bool = false, weekKey: String? = nil) async -> Bool {
        guard !isSatOps else { return false }
        let targetWeek = weekKey ?? WeeklyWeek.weekKey(of: Date())
        let snap = weeklyPlanner.snapshot
        let weekWorks = snap.works.filter { $0.weekKey == targetWeek }
        guard !weekWorks.isEmpty else {
            if force { ToastCenter.shared.show("本周工作台暂无工作项可推送", style: .warning) }
            return false
        }
        guard !AppStore.isDemo else {
            if force { ToastCenter.shared.show("演示模式下不发送真实微信消息", style: .info) }
            return false
        }
        guard settings.weChatEnabled else {
            if force { ToastCenter.shared.show("请先在「设置 › 微信推送」开启并配置 Token", style: .warning) }
            return false
        }
        if !force {
            // 周工作台摘要含全员姓名与工作项，自动推送必须同时满足 weChatTeam 隐私开关
            guard settings.meetingWeChat, settings.weChatTeam, weeklyPlanner.pushedWeekKey != targetWeek else { return false }
        }
        let prev = weeklyPlanner.pushedWeekKey
        weeklyPlanner.pushedWeekKey = targetWeek
        let digest = WeeklyPlannerFormatter.wechatDigest(snapshot: snap, weekKey: targetWeek, todayISO: WeeklyWeek.todayISO())
        let sent = await app.pushToWeChat(title: "📋 部门周工作台摘要（\(targetWeek)）", content: digest, force: force)
        if !sent {
            weeklyPlanner.pushedWeekKey = prev
            if force { ToastCenter.shared.show("微信推送失败，请检查 Token", style: .error) }
        } else if force {
            ToastCenter.shared.show("已将本周摘要推送到微信", style: .success)
        }
        return sent
    }

    // MARK: - Helpers

    private func handleWeeklyMutationError(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return
        }
        if isSatOps, error as? SatOpsPayloadError == .passwordChangeRequired {
            app.department.requirePasswordChange(self)
            return
        }
        if let err = error as? WorkBuddyPlannerError {
            weeklyPlanner.lastError = err.localizedDescription
            if case .sessionExpired = err {
                weeklyPlannerNeedsRelogin = true
                if isSatOps { app.department.disconnect(self, expired: true) }
            }
            ToastCenter.shared.show(err.localizedDescription, style: .error)
        } else {
            weeklyPlanner.lastError = error.localizedDescription
            ToastCenter.shared.show("操作失败：\(error.localizedDescription)", style: .error)
        }
    }

    private func appendDemoLog(_ snap: inout WeeklyPlannerSnapshot, action: String, target: String, detail: String) {
        let nextID = (snap.logs.map(\.id).max() ?? 0) + 1
        let me = snap.currentProfile
        snap.logs.insert(WeeklyAuditLog(
            id: nextID,
            actorID: me?.userID ?? "u-wu",
            actorName: me?.displayName ?? "吴庸",
            action: action,
            target: target,
            detail: detail,
            createdAt: ISO8601DateFormatter().string(from: Date())
        ), at: 0)
    }
}
