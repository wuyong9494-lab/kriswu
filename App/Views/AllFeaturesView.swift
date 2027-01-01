import SwiftUI

/// 全部功能：所有页面按用途排好，能搜（搜名字，也搜「请假」「欠班」这类说法），点了直接打开
struct AllFeaturesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var query = ""
    @State private var opened: Set<Folder> = []

    private enum Folder: String {
        case annual, transfer, handover
        var label: String {
            switch self {
            case .annual: return "年度分析"
            case .transfer: return "数传工作区"
            case .handover: return "交接班"
            }
        }

        var icon: String {
            switch self {
            case .annual: return "calendar.badge.clock"
            case .transfer: return "antenna.radiowaves.left.and.right"
            case .handover: return "list.clipboard"
            }
        }

        static func containing(_ title: String) -> Self? {
            switch title {
            case "全年统计", "年度总结", "历年统计": return .annual
            case "发数传计划", "数传执行", "数传历史与词库": return .transfer
            case "交接班报告", "交接稿": return .handover
            default: return nil
            }
        }
    }

    private struct DirectoryRow: Identifiable {
        let folder: Folder?
        var features: [Feature]
        let id: String
    }

    /// 一个功能：名字、一句话说明、搜索用的别的说法、图标、谁能用、打开哪一页
    struct Feature: Identifiable {
        enum Access { case everyone, manager, admin }
        var id: String { title }
        var title: String
        var note: String
        var keywords: String
        var icon: String
        var access: Access = .everyone
        var open: () -> AnyView
    }

    struct FeatureGroup: Identifiable {
        var id: String { title }
        var title: String
        var features: [Feature]
    }

    private func feature<V: View>(_ title: String, _ note: String, _ icon: String, keywords: String = "", access: Feature.Access = .everyone,
                                  @ViewBuilder open: @escaping () -> V) -> Feature {
        Feature(title: title, note: note, keywords: keywords, icon: icon, access: access, open: { AnyView(open()) })
    }

    private var groups: [FeatureGroup] {
        let today = DayKey.today
        return [
            FeatureGroup(title: "排班", features: [
                feature("本周全员", "这一周每个人每天排的什么", "tablecells", keywords: "全员 一周 排班表") { WeekRosterView() },
                feature("值班推演", "查看班次时间线，试算换班影响", "calendar.badge.clock", keywords: "时间线 换班推演 问班表") { DutyPlannerView() },
                feature("按日查看", "某一天全员分工、谁值遥测", "calendar", keywords: "全员 今天 明天 分工") { DayRosterView(day: today) },
                feature("搜索成员", "看某个人的排班、和他都休息的日子", "magnifyingglass", keywords: "同事 找人 一起休") { MemberSearchView() },
                feature("下次遥测", "按排班规律推算每个人下次值遥测", "antenna.radiowaves.left.and.right", keywords: "推算 预测 值班") { DutyForecastView() },
                feature("节假日值班", "节假日谁值班、备班", "flag", keywords: "国庆 春节 假期 备班") { HolidayDutyView() },
                feature("排班预览", "网站还没发布的日子按规律先排一版看看", "calendar.badge.plus", keywords: "预排 以后") { RosterPreviewView() },
                feature("排班变动记录", "网站上的排班什么时候改过", "clock.arrow.circlepath", keywords: "改动 历史 变化") { RosterLogView() },
                feature("换班记录", "全员里谁和谁换了班", "arrow.left.arrow.right", keywords: "对换 调班") { TeamChangesView() },
            ]),
            FeatureGroup(title: "换班和请假", features: [
                feature("找人换班", "那天谁有空替你，一键发请求", "person.2", keywords: "替班 调班 有空") { NextWorkSwapView(today: today) },
                feature("换班账本", "谁欠你班、你欠谁班", "book.closed", keywords: "欠班 还班") { SwapLedgerView() },
                feature("请假规划", "请哪几天假最划算", "calendar.badge.minus", keywords: "休假 年假 连休") { LeavePlannerView() },
                feature("待休变化", "待休天数怎么变过来的", "chart.line.uptrend.xyaxis", keywords: "调休 休息 余额") { RestTrendView() },
            ]),
            FeatureGroup(title: "统计", features: [
                feature("工作档案", "按周、月、年查看与导出报告", "chart.bar.doc.horizontal", keywords: "报表 对比 Word Excel PPT 周报 月报 年报") { DutyReportCenterView() },
                feature("工作量", "这个月每个人上了几天、算不算工作量", "chart.bar", keywords: "上班天数 统计 加班") { WorkloadView() },
                feature("全年统计", "一年的工作量、节假日上班", "calendar.badge.clock", keywords: "年度 一年") { YearStatsView() },
                feature("年度总结", "这一年值了几次遥测、休了几天", "sparkles", keywords: "总结 回顾") { YearSummaryView(year: today.year) },
                feature("历年统计", "每年过完存一份，和往年比", "chart.bar.xaxis", keywords: "往年 去年 历年 对比 存档") { MultiYearStatsView() },
                feature("均衡分析", "大家的活多活少是不是均衡", "scalemass", keywords: "公平 均衡 多少") { FairnessView() },
                feature("数据核对", "网站数据有没有漏读、对不上", "checkmark.seal", keywords: "核对 检查 漏") { DataCheckView() },
                feature("排班规律", "网站怎么排遥测、推算准不准", "wand.and.stars", keywords: "规律 推法", access: .manager) { SchedulePatternsView() },
            ]),
            FeatureGroup(title: "工作", features: [
                feature("发数传计划", "原相机拍计划，支持手动改错与按顺序依次发送", "paperplane", keywords: "数传 计划 运营商 微信 拍照 原相机 顺序 地面站") { PassPlanView() },
                feature("数传执行", "核对导入批次、逐条登记结果与交接", "antenna.radiowaves.left.and.right", keywords: "计划 轨道 手动 过站") { DutyExecutionView() },
                feature("数传历史与词库", "历次批次对比、增量重发变更与自动纠偏词库", "clock.arrow.2.circlepath", keywords: "数传 历史 变更 对比 增量 词库 纠偏 批次") { PassPlanHistoryDiffView() },
                feature("跨设备清单", "加密传送自建事项，核对勾选变化", "ipad.and.iphone", keywords: "同步 设备 本班自建") { DutyDeviceView() },
                feature("部门周工作台", "我的工作、部门看板与周例会", "rectangle.3.group.bubble", keywords: "周会 周报 周工作台 计划 看板 例会 部门 satops") { DepartmentPlannerView() },
                feature("工作留痕", "拍照、录音、记一笔，按天存", "camera", keywords: "照片 录音 笔记 记录") { WorkLogView() },
                feature("交接稿", "查看本人交接内容与本机草稿", "doc.text", keywords: "交班 接班 交接班") { DutyPlannerView(start: .handover) },
                feature("交接班报告", "汇总清单、留痕、数传计划与未完顺延", "list.clipboard", keywords: "交班 接班 交接 报告 顺延") {
                    let now = Date()
                    let window = DutyWorkbench.current(now: now, schedule: store.mySchedule, matcher: store.matcher,
                                                       handover: store.settings.dutyStart, calendar: .app)
                        ?? DutyWorkbench.Window(day: today, label: "值班",
                                                start: today.date(calendar: .app, hour: store.settings.dutyStart.hour, minute: store.settings.dutyStart.minute),
                                                end: today.adding(days: 1).date(calendar: .app, hour: store.settings.dutyStart.hour, minute: store.settings.dutyStart.minute))
                    DutyHandoffView(window: window, personScope: store.myRosterName ?? store.settings.aliases.first ?? "")
                },
                feature("故障速记与知识库", "语音/拍屏速记设备告警，沉淀可搜处置方案", "wrench.and.screwdriver", keywords: "故障 应急 处置 知识库 排障 速记 报错 告警") { IncidentKnowledgeView() },
                feature("各组工作内容", "组A–组E 各干什么", "list.bullet.rectangle", keywords: "组别 说明 分工") { GroupNotesView() },
                feature("网站公告", "值班网站上的公告", "pin", keywords: "通知 公告") { SiteNoticesView() },
            ]),
            FeatureGroup(title: "休息一下", features: [
                feature("小游戏", "勇者乱斗、星了个星：练习、闯关与联机对战", "gamecontroller",
                        keywords: "游戏 乱斗 射击 团战 抢星星 大乱斗 占点 星了个星 叠叠消 星轨 试炼 消除 三消 对战 多人 挑战 今日挑战 Game Center") { GamesHomeView() },
            ]),
            FeatureGroup(title: "设置和帮助", features: [
                feature("规则说明", "工作量、换班与轮转都是怎么算的", "text.book.closed", keywords: "规则 怎么算 口径") { RulesExplainView() },
                feature("自检与诊断", "哪条连接不通，出问题先看这里", "stethoscope", keywords: "诊断 故障 同步失败 不通") { DiagnosticsView() },
                feature("自动同步设置向导", "让 App 在后台自己同步", "arrow.triangle.2.circlepath", keywords: "后台 快捷指令 自动化") { AutomationGuideView() },
                feature("身份", "普通用户、管理者、管理员", "person.badge.key", keywords: "角色 管理员 权限") { RoleView() },
                feature("备份与恢复", "换手机、重装前备份", "externaldrive", keywords: "备份 恢复 换手机") { BackupView() },
                feature("今天页的卡片", "调顺序、关掉用不着的卡片", "rectangle.stack", keywords: "首页 排序 隐藏 布局") { TodayLayoutView() },
                feature("工作量规则", "周六算不算工作日、没排岗位算不算上班", "slider.horizontal.3", keywords: "规则 设置 周六", access: .admin) { WorkloadRulesView() },
                feature("人员档案", "谁是调度、谁轮组别、什么时候来走的", "person.text.rectangle", keywords: "档案 角色", access: .admin) { PeopleProfilesView() },
                feature("法定节假日", "补录、改节假日安排", "calendar.badge.exclamationmark", keywords: "放假 调休上班", access: .admin) { HolidaysView() },
                feature("导入排班表", "粘贴或从文件导入", "square.and.arrow.down", keywords: "导入 Excel", access: .admin) { ImportView() },
            ]),
        ]
    }

    private func allowed(_ f: Feature) -> Bool {
        if ["数传执行", "跨设备清单", "交接稿"].contains(f.title),
           store.role == .manager || AppAccountManager.shared.isExternalRestricted { return false }
        if f.title == "值班推演" && AppAccountManager.shared.isExternalRestricted { return false }
        switch f.access {
        case .everyone: return true
        case .manager: return store.role != .user
        case .admin: return store.canEdit
        }
    }

    // Group after role filtering. Searches intentionally return individual destinations.
    private func rows(_ features: [Feature], searching: Bool) -> [DirectoryRow] {
        var rows: [DirectoryRow] = []
        for item in features {
            let folder = searching ? nil : Folder.containing(item.title)
            if let folder, let index = rows.firstIndex(where: { $0.folder == folder }) {
                rows[index].features.append(item)
            } else {
                rows.append(DirectoryRow(folder: folder, features: [item], id: folder?.rawValue ?? item.id))
            }
        }
        return rows
    }

    @ViewBuilder private func directoryRow(_ row: DirectoryRow) -> some View {
        if let folder = row.folder, row.features.count > 1 {
            let expanded = opened.contains(folder)
            Button {
                if expanded { opened.remove(folder) } else { opened.insert(folder) }
            } label: {
                HStack(spacing: DS.Space.s) {
                    IconBadge(icon: folder.icon, size: 34)
                    Text(folder.label).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Spacer(minLength: 6)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("duty.group." + folder.rawValue)
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityHint(row.features.map(\.title).joined(separator: "、"))
            if expanded {
                ForEach(row.features) { item in featureLink(item, nested: true) }
            }
        } else if let first = row.features.first {
            featureLink(first, nested: false)
        }
    }

    private func featureLink(_ feature: Feature, nested: Bool) -> some View {
        NavigationLink {
            feature.open()
        } label: {
            HStack(spacing: DS.Space.s) {
                if nested {
                    Image(systemName: feature.icon).font(.subheadline)
                        .foregroundStyle(DS.Palette.accent)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                } else {
                    IconBadge(icon: feature.icon, size: 34)
                }
                Text(feature.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, nested ? DS.Space.m : 0)
            .frame(minHeight: 44)
        }
        .accessibilityHint(feature.note)
        .accessibilityIdentifier("duty.feature.\(feature.id)")
    }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let showWuMind = q.isEmpty || "打开 WuMind".localizedCaseInsensitiveContains(q)
        let visible = groups.map { g in
            FeatureGroup(title: g.title, features: g.features.filter { f in
                allowed(f) && (q.isEmpty || [g.title, f.title, f.note, f.keywords, Folder.containing(f.title)?.label ?? ""].contains { $0.localizedCaseInsensitiveContains(q) }
                    || PinyinMatcher.matches(name: f.title, query: q))
            })
        }.filter { !$0.features.isEmpty }
        List {
            if !q.isEmpty {
                DutyLocalMatches(query: q)
                let matchingNames = store.roster.keys.filter { PinyinMatcher.matches(name: $0, query: q) }.sorted()
                if !matchingNames.isEmpty && !AppAccountManager.shared.isExternalRestricted {
                    Section("成员排班") {
                        ForEach(matchingNames.prefix(12), id: \.self) { name in
                            NavigationLink { MemberScheduleView(name: name) } label: { Label(name, systemImage: "person") }
                        }
                    }
                }
            }
            if showWuMind {
                Section {
                    Button {
                        Haptics.tap()
                        withAnimation(DS.Motion.snappy) {
                            store.settings.wumindStandaloneMode = true
                        }
                    } label: {
                        Label("打开 WuMind", systemImage: "sparkles")
                            .font(.body.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("duty.features.wumind")
                }
            }
            if visible.isEmpty && !showWuMind {
                Section {
                    EmptyState(icon: "magnifyingglass", title: "未找到名称匹配的功能",
                               message: "账号、提醒、微信推送、外观显示这些设置可以在「设置」页找到。")
                    Button("浏览全部功能") { query = "" }
                }
            }
            ForEach(visible) { group in
                Section(group.title) {
                    ForEach(rows(group.features, searching: !q.isEmpty)) { row in
                        directoryRow(row)
                    }
                }
            }

        }
        .appList()
        .hidesFloatingTabBar()
        .navigationTitle("全部功能")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜功能、成员、岗位、自建事项或日期")
    }
}
