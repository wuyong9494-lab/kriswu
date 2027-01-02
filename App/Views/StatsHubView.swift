import SwiftUI

struct StatsHubExport: Equatable {
    var text: String?
    var csvFile: DutyCSVFile?
    var isEmpty: Bool { text == nil && csvFile == nil }
}

/// 统计中心（Tab 4 根页面）：四段式顶部导航（工作量 · 均衡负担 · 遥测雷达 · 待休账本）
/// + 右上角直达全年统计、历年对比、节假日值班、排班规律、排班预演、请假拼假、数据核对等全套深度分析工具。
struct StatsHubView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onReturnHome: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var segment: Segment = .workload
    @State private var activeTool: MoreTool?
    @State private var activeExport = StatsHubExport()

    enum Segment: String, CaseIterable, Identifiable {
        case workload = "工作量"
        case balance = "均衡负担"
        case radar = "遥测雷达"
        case rest = "待休账本"
        var id: String { rawValue }
    }

    enum MoreTool: String, Identifiable {
        case reports, shiftReview, yearStats, burden, holidayDuty, patterns, preview, leave, check, teamChanges, profiles
        var id: String { rawValue }
    }

    private var segmentBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ForEach(Segment.allCases) { value in
                    Button { segment = value } label: {
                        DutySectionLabel(title: value.rawValue, selected: segment == value)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("stats.section." + value.id)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            Picker("统计视图", selection: $segment) {
                ForEach(Segment.allCases) { value in Text(value.rawValue).tag(value) }
            }
            .pickerStyle(.menu).font(.body.weight(.semibold))
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .background(DS.Palette.cardSurface)
        .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                segmentBar

                Group {
                    switch segment {
                    case .workload:
                        WorkloadView(embedded: true, onExportChange: { if segment == .workload { activeExport = $0 } })
                    case .balance:
                        FairnessView(embedded: true, onExportChange: { if segment == .balance { activeExport = $0 } })
                    case .radar:
                        DutyForecastView(embedded: true)
                    case .rest:
                        RestTrendView(embedded: true)
                    }
                }
            }
            .onChange(of: segment) { _ in
                activeExport = StatsHubExport()
            }
            .navigationTitle("统计与洞察")
            .navigationBarTitleDisplayMode(.inline)
            .observeTabRootNavigationDepth(tabID: "stats")
            .navigationDestination(isPresented: Binding(
                get: { activeTool != nil },
                set: { if !$0 { activeTool = nil } }
            )) {
                if let tool = activeTool {
                    toolView(tool)
                }
            }
            .toolbar {
                if let onReturnHome {
                    ToolbarItem(placement: .navigationBarLeading) {
                        WorkspaceHomeButton(action: onReturnHome)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { activeTool = .reports } label: { Label("工作档案", systemImage: "doc.text.magnifyingglass") }
                        .accessibilityIdentifier("stats.toolbar.reports")
                }
                if !activeExport.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            if let text = activeExport.text, !text.isEmpty {
                                ShareLink(item: text) { Label("分享文字", systemImage: "text.alignleft") }
                            }
                            if let csvFile = activeExport.csvFile {
                                ShareLink(item: csvFile, preview: SharePreview(csvFile.name)) { Label("导出表格（Excel 能打开）", systemImage: "tablecells") }
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("分享与导出")
                        .accessibilityIdentifier("stats.toolbar.share")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Section("统计报告") {
                            if DutyPlannerDrafts.scope(store) != nil {
                                Button { activeTool = .shiftReview } label: {
                                    Label("整班复盘", systemImage: "clock.arrow.2.circlepath")
                                }.accessibilityIdentifier("stats.shiftReview")
                            }
                            Button { activeTool = .yearStats } label: { Label("全年统计", systemImage: "calendar") }
                            Button { activeTool = .burden } label: { Label("近 30 天值班负担", systemImage: "waveform.path.ecg") }
                            Button { activeTool = .holidayDuty } label: { Label("节假日值班", systemImage: "flag.fill") }
                        }
                        Section("排班与请假") {
                            Button { activeTool = .patterns } label: { Label("排班规律", systemImage: "wand.and.stars") }
                            Button { activeTool = .preview } label: { Label("排班预演", systemImage: "sparkles.rectangle.stack") }
                            Button { activeTool = .leave } label: { Label("请假与智能拼假", systemImage: "calendar.badge.minus") }
                        }
                        Section("核对与管理") {
                            Button { activeTool = .check } label: { Label("数据核对", systemImage: "checkmark.shield") }
                            Button { activeTool = .teamChanges } label: { Label("全员换班记录", systemImage: "arrow.left.arrow.right") }
                            Button { activeTool = .profiles } label: { Label("人员档案", systemImage: "person.text.rectangle") }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("更多统计工具")
                    .accessibilityIdentifier("stats.toolbar.more")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dutyTabReselected)) { note in
                if (note.object as? String) == "stats" {
                    withAnimation(reduceMotion ? nil : DS.Motion.snappy) { segment = .workload }
                }
            }
        }
    }

    @ViewBuilder
    private func toolView(_ tool: MoreTool) -> some View {
        switch tool {
        case .reports: DutyReportCenterView()
        case .shiftReview: DutyShiftReviewView()
        case .yearStats: YearStatsView()
        case .burden: DutyBurdenView()
        case .holidayDuty: HolidayDutyView()
        case .patterns: SchedulePatternsView()
        case .preview: RosterPreviewView()
        case .leave: LeavePlannerView()
        case .check: DataCheckView()
        case .teamChanges: TeamChangesView()
        case .profiles: PeopleProfilesView()
        }
    }
}
