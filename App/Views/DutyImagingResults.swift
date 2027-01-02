import SwiftUI

@MainActor
struct DutyImagingResults: View {
    typealias Candidate = DutyImaging.Candidate
    let report: DutyImaging.Report
    let tracks: [DutyGlobe.Track]
    let source: String
    let replay: (String, DutyGlobe.Station, Date, DutyOrbitReplay) -> Void
    typealias Rank = DutyImagingRank
    @State private var rank = Rank()
    @State private var editRanking = false
    @State private var weather = Rank.Weather()
    @State private var revision = 0
    @State private var matches: [Rank.Match]?
    @State private var active: Query?
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var account = AppAccountManager.shared
    @State private var detail: Candidate?
    // Forecasts can age out while the user compares two candidates. Keep the
    // selected row set stable until the comparison sheet is dismissed.
    private struct Comparison: Identifiable {
        let id = UUID()
        let rows: [Candidate]
    }
    @State private var comparing: Comparison?
    @State private var comparePick: Candidate?
    @State private var keyword = ""
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width

    private struct Query: Equatable {
        let rank: Rank
        let keyword: String
        let revision: Int
    }

    private var canLink: Bool {
        #if DEBUG || DUTY_CLOUD_TESTING
        return !account.isExternalRestricted && !AppStore.isDemo &&
            !source.contains("模拟") && !source.contains("示例") && !source.contains("演示") &&
            !tracks.contains(where:{ $0.simulation != nil })
        #else
        return false
        #endif
    }

    private func forecast(for point: DutyGlobe.Point) -> Binding<DutyCloudCover.Snapshot?> {
        let key = Rank.Location(point)
        return Binding(get:{ canLink ? weather[key] : nil },set:{ value in
            if let value {
                guard phase == .active, canLink, value.age(at:Date()) == .fresh else { return }
            }
            weather[key] = value
            revision += 1
        })
    }

    private func discardWeather() {
        guard !weather.isEmpty else { return }
        weather.removeAll()
        matches = nil
        revision += 1
    }

    private func refresh(_ query: Query) async {
        if query.keyword != active?.keyword || query.rank != active?.rank {
            matches = nil
        }
        if !query.keyword.isEmpty {
            do { try await Task.sleep(nanoseconds:175_000_000) } catch { return }
        }
        let input = canLink ? weather : [:]
        let work = Task.detached(priority:.userInitiated) { [report] in
            query.rank.matches(report,query:query.keyword,weather:input,now:Date())
        }
        let result = await withTaskCancellationHandler(operation:{ await work.value },onCancel:{ work.cancel() })
        guard !Task.isCancelled, query == Query(rank:rank, keyword:keyword, revision:revision) else { return }
        matches = result
        active = query
    }

    var body: some View {
        let query = Query(rank:rank,keyword:keyword,revision:revision)
        let rows = matches ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                header
                HStack(spacing: 12) {
                    DutyReportExport(report: report, source: source)
                    Spacer(minLength: 4)
                    DutyImagingAuditButton(report: report, source: source, tracks:tracks)
                }.font(.callout.weight(.medium)).frame(minHeight: 44)
                if let region = report.region {
                    ImagingRegionSummary(region:region,report:report) { detail = $0 }
                }
                if let route = report.route {
                    ImagingRouteSummary(route:route,report:report) { detail = $0 }
                }
                if report.candidates.isEmpty {
                    empty
                } else {
                    controls(count:rows.count)
                    if matches == nil {
                        ProgressView("整理成像机会")
                    } else if rows.isEmpty {
                        Text("没有匹配的机会，请调整筛选或关键词。").foregroundStyle(.secondary)
                        Button("查看全部机会") { keyword = ""; rank = Rank() }
                    } else {
                        if rank.order == .weighted {
                            Text("按个人偏好评分 · \(rows.filter { $0.score != nil }.count) 项具备完整指标")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(rows) { item in result(item) }
                    }
                }
                if !report.missing.isEmpty || !report.partial.isEmpty {
                    DisclosureGroup("核对星历覆盖") {
                        issue("无覆盖", report.missing)
                        issue("仅部分覆盖", report.partial)
                    }.font(.footnote).card()
                }
                Text("本机时间 · \(TimeZone.current.identifier) · 窗口依据所选几何条件。候选时刻取可行范围内最小离轴点，未校验实际任务冲突。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: DS.readableWidth)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .task(id:query) { await refresh(query) }
        .task(id:!weather.isEmpty && phase == .active) {
            while !Task.isCancelled && !weather.isEmpty && phase == .active {
                do { try await Task.sleep(nanoseconds:15_000_000_000) } catch { return }
                let now = Date()
                weather = weather.filter { $0.value.age(at:now) == .fresh }
                revision += 1
            }
        }
        .onChange(of:phase) { if $0 == .background { discardWeather() } }
        .onChange(of:canLink) { if !$0 { discardWeather() } }
        .sheet(isPresented:$editRanking) {
            DutyImagingRankEditor(report:report,current:rank,hasWeather:!weather.isEmpty,canLink:canLink) { next,clear in
                if clear { discardWeather() }
                rank = next
            }
        }
        .sheet(item:$comparing,onDismiss:{
            if let selected = comparePick {
                comparePick = nil
                detail = selected
            }
        }) { sheet in
            ImagingComparison(rows:sheet.rows,tracks:tracks,report:report,source:source) { comparePick = $0 }
                .orbitPageSize(width == .regular)
        }
        .navigationDestination(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } })) {
            if let item = detail, let track = tracks.first(where: { $0.id == item.track }) {
                DutyImagingDetail(row: item, track: track, source: source, report: report, replay: replay,
                                  ranking:rank,rankedForecast:forecast(for:item.target.point))
            }
        }
    }

    private func controls(count: Int) -> some View {
        VStack(alignment:.leading,spacing:4) {
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) :
                                           AnyLayout(HStackLayout(spacing:10))
            layout {
                Text("\(count) 次机会").font(.headline).frame(maxWidth:.infinity,alignment:.leading)
                Button { editRanking = true } label: {
                    Label("筛选与评分",systemImage:rank.constrained ? "line.3.horizontal.decrease.circle.fill" :
                          "line.3.horizontal.decrease.circle").frame(minHeight:44)
                }.accessibilityIdentifier("duty.imaging.rank")
                if count > 1 {
                    Button {
                        if let matches, matches.count > 1 { comparing = Comparison(rows:matches.map(\.row)) }
                    } label: {
                        Label("对比 A/B",systemImage:"rectangle.split.2x1")
                            .padding(.horizontal,10).padding(.vertical,7)
                            .background(Color.accentColor.opacity(0.12),in:Capsule())
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.accessibilityIdentifier("duty.imaging.compare")
                }
            }.font(.subheadline.weight(.semibold))
            layout {
                Picker("排序",selection:$rank.order) {
                    ForEach(Rank.Order.allCases,id:\.self) { item in
                        if item != .area || report.combined != nil { Text(item.rawValue).tag(item) }
                    }
                }.pickerStyle(.menu).accessibilityIdentifier("duty.imaging.sort")
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var summary: String {
        switch rank.order {
        case .balance: return "太阳高度减离轴角，从高到低"
        case .opening: return "按窗口开启时间，越早越靠前"
        case .resolution: return "按估算采样距离，未知置后"
        case .cloud: return "同点整点预报，缺测置后。可在「筛选与评分」查看用法"
        case .weighted: return "点开机会查看各项得分"
        case .roll: return "按实际所需几何角度的绝对值"
        case .time: return "按窗口内最小离轴时刻"
        case .light: return "太阳高度从高到低"
        case .area: return "估算覆盖比例从高到低"
        case .span: return "可用时长从长到短"
        case .name: return "同一卫星按候选时刻排列"
        }
    }

    @ViewBuilder private func issue(_ title: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            Text("\(title) · " + names.joined(separator: "、"))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(source, systemImage: "scope").font(.subheadline.weight(.medium))
                Spacer()
                Text("\(report.passes) 次可见过境").font(.subheadline)
            }.foregroundStyle(DS.Palette.textSecondary)
            if !report.candidates.isEmpty {
                ImagingIntervalChart(report: report)
            }
            DutyRevisitLink(report:report,tracks:tracks,source:source)
            DisclosureGroup("过境筛选明细") {
                VStack(spacing: 6) {
                    LabeledContent("侧摆超限", value: String(report.rejectedByRoll))
                    LabeledContent("俯仰超限", value: String(report.rejectedByPitch))
                    LabeledContent("光照不足", value: String(report.rejectedBySun))
                    LabeledContent("跟踪速率或 GSD 不满足", value: String(report.rejectedBySensor))
                    LabeledContent("扣除稳定时间后过短", value: String(report.rejectedByTime))
                    Text("按以上顺序统计排除原因，同一过境可产生多个独立窗口。")
                        .font(.caption).foregroundStyle(.secondary)
                }.monospacedDigit().padding(.vertical, 6)
            }.font(.subheadline.weight(.medium)).padding(.vertical, 4)
            if report.indeterminate > 0 {
                Text("\(report.indeterminate) 次过境缺少有效运动方向，无法判定侧摆。")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            if !report.missing.isEmpty || !report.partial.isEmpty {
                Text("\(report.missing.count) 颗无星历，\(report.partial.count) 颗仅部分覆盖。")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            if report.candidates.count > 4 {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索卫星或目标", text: $keyword)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if !keyword.isEmpty {
                        Button { keyword = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("清除关键词")
                    }
                }.frame(minHeight: 44)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "scope").font(.largeTitle).foregroundStyle(.secondary)
            Text("本次没有符合条件的机会").font(.headline)
            Text(report.passes == 0 ? "请核对目标和星历覆盖，或调整查询时间。" : "请检查上方原因，点「改条件」调整筛选。")
                .font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.vertical, 36)
    }

    private func result(_ item: Rank.Match) -> some View {
        let row = item.row
        let layout = type >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return Button { detail = row } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("🛰️  " + row.track).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.textPrimary)
                    Spacer(minLength: 5)
                    if rank.order == .weighted {
                        Text(item.score.map { String(format:"%.1f 分",$0) } ?? "未评分")
                            .font(.callout.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(DS.Palette.info)
                    }
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                }
                layout {
                    Text(row.best.rollText).font(.title3.bold()).foregroundStyle(Color(light:0x006451,dark:0x82F5CF))
                    if type < .xLarge { Spacer(minLength:2) }
                    Text(imagingDate(row.instant)).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.textPrimary)
                }.monospacedDigit()
                Label(row.evidenceSummary,systemImage:DutyOpportunity.conflicted(row) ? "exclamationmark.triangle" : "viewfinder")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(DutyOpportunity.conflicted(row) ? DS.Palette.warning : DS.Palette.textSecondary)
                Text(row.target.name + "  ·  " + row.best.direction + "  ·  " + imagingDuration(row.duration))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                DutyWindowMarker(window:row.window,instant:row.instant,tint:Color(light:0x006451,dark:0x82F5CF))
                Text(imagingDate(row.window.start) + " – " + imagingDate(row.window.end))
                    .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(DS.Palette.textPrimary)
                Text(String(format: "太阳 %.1f°   ·   离轴 %.1f°   ·   斜距 %.1f km",
                            row.best.sunElevation, row.best.offNadir, row.best.range))
                    .font(.footnote.monospacedDigit()).foregroundStyle(DS.Palette.textSecondary)
                Text(String(format:"入射 %.1f°   ·   ",row.best.incidence) + row.best.pitchText)
                    .font(.footnote.monospacedDigit()).foregroundStyle(DS.Palette.textSecondary)
                if let forecast = item.forecast, let cloud = forecast.total {
                    Label("点位预报 \(cloud)% · " + imagingDate(forecast.time),systemImage:"cloud.sun")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                } else if rank.order == .cloud {
                    Text("暂无有效预报").font(.footnote).foregroundStyle(.secondary)
                }
                if let proportion = row.swath?.coveragePercent {
                    Text(String(format: "本景估算覆盖约 %.2f%%", proportion)).font(.footnote).foregroundStyle(DS.Palette.info)
                }
                if let gsd = row.groundSampleM {
                    Text(String(format: "最差方向 GSD 约 %.3f m", gsd)).font(.footnote).foregroundStyle(.secondary)
                }
                else if rank.order == .resolution {
                    Text("缺少有效 GSD").font(.footnote).foregroundStyle(.secondary)
                }
                if row.window.clippedStart || row.window.clippedEnd {
                    Text("起止受星历或查询时段限制").font(.caption).foregroundStyle(DS.Palette.warning)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).card()
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(.plain)
        .accessibilityIdentifier("duty.imaging.result")
    }
}

func imagingDuration(_ seconds: Double) -> String {
    if seconds < 60 { return String(format: "%.3f 秒", seconds) }
    let total = Int(seconds.rounded())
    if total < 3600 { return "\(total / 60) 分 \(total % 60) 秒" }
    return "\(total / 3600) 小时 \(total / 60 % 60) 分"
}

private struct ImagingIntervalChart: View {
    let report: DutyImaging.Report

    var body: some View {
        let start = report.interval.lowerBound, end = report.interval.upperBound
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("成像窗口").font(.headline)
                Spacer()
                Text("左摆").foregroundStyle(DS.Palette.info)
                Text("右摆").foregroundStyle(.orange)
            }.font(.caption.weight(.medium))
            Canvas { context, size in
                let half = size.height / 2
                guard end > start, size.width > 0 else { return }
                let scale = size.width / CGFloat(end.timeIntervalSince(start))
                for i in 0...8 {
                    let x = CGFloat(i) * size.width / 8
                    let line = CGRect(x: x, y: 0, width: 1, height: size.height)
                    context.fill(Path(line), with: .color(.secondary.opacity(0.15)))
                }
                for row in report.candidates {
                    let x = CGFloat(row.window.start.timeIntervalSince(start)) * scale
                    let width = max(2, CGFloat(row.duration) * scale)
                    let left = row.best.roll <= -0.0005
                    let neutral = abs(row.best.roll) < 0.0005
                    let y = neutral ? half/2 : (left ? CGFloat(0) : half)
                    let rect = CGRect(x: min(x, size.width-width), y: y+1, width: width, height: half-2)
                    let color: Color = neutral ? .secondary : (left ? DS.Palette.info : .orange)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
                }
            }.frame(height: 38).accessibilityHidden(true)
            HStack {
                Text(imagingDate(start))
                Spacer()
                Text(imagingDate(end))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(.vertical, 5)
    }
}
