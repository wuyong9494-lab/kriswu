import SwiftUI

@MainActor
struct DutyRevisitLink: View {
    let report: DutyImaging.Report
    let tracks: [DutyGlobe.Track]
    let source: String
    @State private var presented = false
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Button { presented = true } label: {
            HStack {
                Label(report.region == nil ? "重访与贡献" : "区域重访与贡献",systemImage:"chart.bar.xaxis")
                Spacer()
                Image(systemName:"chevron.right").font(.footnote.weight(.semibold))
            }.font(.subheadline.weight(.medium)).frame(minHeight:44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("duty.revisit.open")
        .sheet(isPresented:$presented) {
            DutyRevisitView(report:report,tracks:tracks,source:source).orbitPageSize(width == .regular)
        }
    }
}

@MainActor
private struct DutyRevisitView: View {
    let report: DutyImaging.Report
    let tracks: [DutyGlobe.Track]
    let source: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var account = AppAccountManager.shared
    @State private var result: DutyRevisit.Result?
    @State private var selected = 0
    @State private var error: String?
    @State private var attempt = 0
    @State private var pending: String?
    @State private var removal: DutyRevisit.Removal?
    @State private var removalError: String?

    private var demo: Bool {
        AppStore.isDemo || ["模拟","示例","演示"].contains(where:{ source.contains($0) })
            || tracks.contains(where:{ $0.simulation != nil && report.trackNames.contains($0.name) })
    }
    var body: some View {
        NavigationStack {
            Group {
                if account.isExternalRestricted {
                    Label("当前身份无法查看分析",systemImage:"lock")
                } else if let result {
                    dashboard(result)
                } else if let error {
                    VStack(spacing:16) {
                        Label(error,systemImage:"exclamationmark.triangle")
                        Button("重试") { self.error = nil; attempt += 1 }.buttonStyle(.bordered)
                    }.padding()
                } else {
                    ProgressView("复核几何窗口与重访间隔")
                }
            }
            .navigationTitle("重访与贡献")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("duty.revisit.close")
                }
            }
        }
        .privacySensitive()
        .task(id:attempt) { await analyze() }
        .task(id:pending) { if let pending { await recalculate(pending) } }
        .onChange(of:account.isExternalRestricted) { if $0 { dismiss() } }
    }

    private func dashboard(_ result: DutyRevisit.Result) -> some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:14) {
                Text((demo ? "演示 · " : "") + source)
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Text(imagingDate(report.interval.lowerBound) + " – " + imagingDate(report.interval.upperBound) + " · 本机时间")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if result.incomplete {
                    Label("无星历 \(result.missing.count) 颗，部分覆盖 \(result.partial.count) 颗，\(result.unverified) 次无法判定。只统计已知窗口，缺测可能拉长等待。",systemImage:"exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                if result.sites.count > 1 {
                    Picker("分析点",selection:$selected) {
                        ForEach(result.sites.indices,id:\.self) { i in Text(result.sites[i].id).tag(i) }
                    }.pickerStyle(.menu).accessibilityIdentifier("duty.revisit.site")
                }
                if result.sites.indices.contains(selected) {
                    let site = result.sites[selected]
                    summary(site)
                    calendar(site)
                    if let region = report.region, let grid = result.geometric {
                        DutyRevisitMap(region:region,geometric:grid,projected:result.projected,total:report.candidates.count)
                        if let coverage = report.combined { areaLoss(coverage) }
                    }
                    changes(site)
                }
                if !demo {
                    OrbitSave(title:"导出重访与贡献",name:"Revisit-UTC",formats:["xlsx","csv"]) { [report,source,removal] format in
                        let sheets = DutyRevisit.sheets(result,report:report,source:source,removed:removal)
                        if format == "csv" { return DutyOrbitExchange.csv(sheets[0]) }
                        return WuMindXLSXExporter.makeWorkbook(sheets:sheets)
                    }
                    Text("Excel 含每日、空档、逐星统计与最近一次区域复算。CSV 仅含重访摘要。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:DS.readableWidth).padding().frame(maxWidth:.infinity)
        }.background(AppBackground())
    }

    private func summary(_ site: DutyRevisit.Site) -> some View {
        let t = site.timeline
        return VStack(alignment:.leading,spacing:10) {
            Text(site.id).font(.headline)
            Text("\(site.stars) 颗卫星 · \(t.visits.count) 段 · 累计 \(imagingDuration(site.available))")
                .font(.subheadline.monospacedDigit())
            LabeledContent("平均重访",value:t.meanPeriod.map(imagingDuration) ?? (site.count == 0 ? "无窗口" : "仅一次"))
                .accessibilityIdentifier("duty.revisit.mean")
            LabeledContent("最短重访",value:t.minPeriod.map(imagingDuration) ?? "—")
            LabeledContent("最长等待",value:imagingDuration(t.maxWait))
            if !t.gaps.isEmpty {
                DisclosureGroup("空档 · 按时长") {
                    LazyVStack(spacing:10) {
                        ForEach(Array(t.gaps.enumerated()),id:\.offset) { _, gap in
                            VStack(alignment:.leading,spacing:4) {
                                Text(imagingDuration(gap.upperBound.timeIntervalSince(gap.lowerBound)))
                                    .font(.subheadline.weight(.medium))
                                Text(imagingDate(gap.lowerBound) + " – " + imagingDate(gap.upperBound))
                                    .font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }.padding(.vertical,6)
                }
            }
            Text("按本次完整计算条件统计。重叠机会合并，重访按相邻起点差，等待含查询两端。几何机会未核实实际拍摄。")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline.monospacedDigit()).card()
    }

    private func calendar(_ site: DutyRevisit.Site) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text("逐日机会").font(.headline)
            Grid(alignment:.leading,horizontalSpacing:20,verticalSpacing:10) {
                GridRow {
                    Text("UTC 日期")
                    Text("可见过境")
                    Text("成像机会")
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(site.days) { day in
                    GridRow {
                        Text(String(DutySTK.stamp(day.id).prefix(10)))
                        Text("\(day.passes)").gridColumnAlignment(.trailing)
                        Text("\(day.candidates)").fontWeight(.semibold).foregroundStyle(DS.Palette.info)
                            .gridColumnAlignment(.trailing)
                    }
                }
            }.font(.subheadline.monospacedDigit())
            Text("按窗口在查询范围内的 UTC 起始日归类。仰角 ≥ 0° 计过境，一次过境可有多个机会。")
                .font(.caption).foregroundStyle(.secondary)
        }.card()
    }

    private func changes(_ site: DutyRevisit.Site) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text("逐星移除 · " + site.id).font(.headline)
            Text("依次排除一颗星，比较该点损失的独占时间和移除后的最长等待。原有选星不变。")
                .font(.caption).foregroundStyle(.secondary)
            LazyVStack(alignment:.leading,spacing:10) {
                ForEach(site.changes) { change in
                    Divider()
                    Text(change.id).font(.subheadline.weight(.semibold))
                    LabeledContent("机会 \(change.candidates) 次",value:"独占 " + imagingDuration(change.lostSeconds))
                    LabeledContent("移除后最长等待",value:imagingDuration(change.waitWithout))
                        .foregroundStyle(.secondary)
                }
            }.font(.footnote.monospacedDigit())
        }.card()
    }

    private func areaLoss(_ coverage: DutyImagingCoverage) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text("移除单星后的区域覆盖").font(.headline)
            Text("仅对成功投影的 \(coverage.scenes) 景重新求并集。结果不改变已选卫星或原始报告。")
                .font(.caption).foregroundStyle(.secondary)
            if let pending {
                ProgressView("正在移除 " + pending)
                Button("取消计算") { self.pending = nil }.frame(minHeight:44)
            } else {
                Menu {
                    ForEach(Set(coverage.trackNames).sorted(),id:\.self) { name in
                        Button(name) { removal = nil; removalError = nil; pending = name }
                    }
                } label: {
                    Label("选一颗卫星复算",systemImage:"minus.circle").frame(minHeight:44)
                }.accessibilityIdentifier("duty.revisit.exclude")
            }
            if let removal {
                Text(removal.satellite).font(.headline)
                LabeledContent("覆盖率",value:String(format:"%.3f%% → %.3f%%",removal.before,removal.after))
                if removal.loss < -1e-8 {
                    Text("面积差小于当前积分可靠范围，请缩小分析范围复核。").foregroundStyle(DS.Palette.warning)
                } else {
                    LabeledContent("独有覆盖",value:String(format:"%.3f 个百分点",max(0,removal.loss)))
                }
                if removal.dense { Text("高密度场景使用分层积分估算。").font(.caption).foregroundStyle(.secondary) }
            }
            if let removalError { Text(removalError).foregroundStyle(DS.Palette.warning) }
        }.font(.subheadline.monospacedDigit()).card()
    }

    private func analyze() async {
        guard result == nil, !account.isExternalRestricted else { return }
        let job = Task.detached(priority:.userInitiated) { [report,tracks] in
            try DutyRevisit.analyze(report,tracks:tracks)
        }
        do {
            let response = try await withTaskCancellationHandler(operation:{ try await job.value },onCancel:{ job.cancel() })
            guard !Task.isCancelled, !account.isExternalRestricted else { return }
            result = response
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func recalculate(_ name: String) async {
        guard !account.isExternalRestricted else { return }
        let job = Task.detached(priority:.userInitiated) { [report] in try DutyRevisit.remove(name,from:report) }
        do {
            let response = try await withTaskCancellationHandler(operation:{ try await job.value },onCancel:{ job.cancel() })
            guard !Task.isCancelled, !account.isExternalRestricted else { return }
            removal = response
        } catch { if !Task.isCancelled { removalError = error.localizedDescription } }
        if !Task.isCancelled { pending = nil }
    }
}
