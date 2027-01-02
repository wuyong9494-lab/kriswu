import SwiftUI

/// Kept only while a report is open. The archive intentionally lacks spatial data.
struct DutyAuditMapContext {
    let track: DutyGlobe.Track
    let site: DutyGlobe.Station?
    let minimum: Double
    let imaging: DutyImaging.Report?

    func candidate(for row:DutySTK.Difference) -> DutyImaging.Candidate? {
        guard let time = row.localTime, let site, let imaging else { return nil }
        let matches = imaging.candidates.lazy.filter {
            $0.track == track.id && $0.target.name == site.name && $0.window.start == time
        }.prefix(2)
        return matches.count == 1 ? matches.first : nil
    }
}

@MainActor
struct DutyAuditMapLink: View {
    let context: DutyAuditMapContext?
    let row: DutySTK.Difference
    var pairs: [DutySTK.InputPair] = []

    var body: some View {
        if let context, context.track.simulation == nil, row.localTime != nil || row.referenceLine != nil {
            NavigationLink {
                DutyAuditMap(context:context,row:row,candidate:context.candidate(for:row),pairs:pairs)
            } label: {
                Label("在地球定位此行",systemImage:"globe.asia.australia")
            }.accessibilityIdentifier("duty.audit.map.open")
        }
    }
}

@MainActor
private struct DutyAuditMap: View {
    let context: DutyAuditMapContext
    let row: DutySTK.Difference
    let candidate: DutyImaging.Candidate?
    let pairs: [DutySTK.InputPair]
    @State private var mode = 0
    @State private var flat = false
    @State private var follow = true
    @State private var revision = 0
    @State private var freeTime: Date?
    @State private var useAxis = true
    @ObservedObject private var account = AppAccountManager.shared

    private var instant: Date {
        if let freeTime { return freeTime }
        if mode == 2, let candidate { return candidate.instant }
        if mode == 1 { return row.time }
        return row.localTime ?? row.time
    }

    private var frame: DutyGlobeFrame {
        let track = context.track
        var layers = DutyOrbitLayers()
        let replay = candidate.map {
            DutyOrbitReplay(candidate:$0,region:context.imaging?.region,attitude:context.imaging?.attitude)
        }
        layers.useAttitude = useAxis && replay?.attitude != nil
        layers.links = false
        let sites = context.site.map { [$0] } ?? []
        return DutyGlobeFrame(data:.init(tracks:[track],stations:sites),name:track.name,date:instant,
                              minimum:context.minimum,layers:layers,survey:DutyOrbitSurvey(),replay:replay,
                              target:context.site?.point)
    }

    var body: some View {
        Group {
            if AppStore.isDemo || account.isExternalRestricted { Text("当前身份无法回看这份报告。") }
            else {
                let view = frame
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        Text(context.track.name).font(.headline)
                        Text(DutySTK.stamp(instant)+" UTC").font(.subheadline.monospacedDigit())
                        Picker("核对时刻",selection:$mode) {
                            if let local = row.localTime {
                                Text("本机").tag(0)
                                if row.referenceLine != nil, row.time != local { Text("参考").tag(1) }
                            } else { Text("参考").tag(0) }
                            if candidate != nil { Text("最小离轴").tag(2) }
                            if freeTime != nil { Text("轨迹").tag(3) }
                        }.pickerStyle(.segmented)
                            .onChange(of:mode) { if $0 != 3 { freeTime = nil; center() } }
                        if let focus = view.focus {
                            DutyGlobeCanvas(frame:view,following:$follow,center:focus,centerRevision:revision,
                                            select:{ _ in center() },pickGround:{ _ in },seek:{ time in
                                guard context.track.position(at:time) != nil else { return }
                                freeTime = time; mode = 3; center()
                            }, releaseCamera:{ follow = false },showPlaces:false,clouds:nil,flat:flat)
                            .id(flat).frame(height:320).clipShape(RoundedRectangle(cornerRadius:18))
                            HStack {
                                Button("居中") { center() }
                                Spacer()
                                if DutyGlobeCanvas.hasGPU {
                                    Button(flat ? "三维地球" : "二维地图") { flat.toggle(); center() }
                                }
                            }.frame(minHeight:44)
                            Text(String(format:"星下点 %.5f°, %.5f° · 星高 %.2f km",focus.latitude,focus.longitude,focus.altitude))
                            if let site = context.site {
                                Text("地面点 · "+site.name)
                                if let g = DutyImaging.geometry(track:context.track,target:site.point,at:instant) {
                                    Text(g.rollText + String(format:" · 离轴 %.3f°",g.offNadir))
                                }
                            }
                            if candidate != nil {
                                if context.imaging?.attitude != nil { Toggle("使用导入姿态",isOn:$useAxis) }
                                Text(view.payloadStatus)
                            }
                        } else {
                            Label("此时刻缺少轨道数据，无法定位。",systemImage:"exclamationmark.triangle")
                        }
                        if row.localWindow != nil || row.referenceWindow != nil {
                            DutyAuditInstants(row:row) { time in
                                freeTime = time; mode = 3; center()
                            }.card()
                        } else {
                            Text(row.status).font(.callout.weight(.medium))
                            ForEach(DutySTK.Metric.allCases.filter { row.residuals[$0] != nil }) { key in
                                LabeledContent(key.rawValue,value:DutyOrbitExchange.n(row.residuals[key])+" "+key.unit)
                                    .foregroundStyle(row.outliers.contains(key) ? DS.Palette.warning : DS.Palette.textPrimary)
                            }
                        }
                        if !pairs.isEmpty { DutyAuditInputs(pairs:pairs).card() }
                        Text("显示本机轨道在所选 UTC 的位置。参考时刻仅用于切换时间，不代表导入了参考轨迹。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.frame(maxWidth:DS.readableWidth).padding().frame(maxWidth:.infinity)
                }
            }
        }.navigationTitle("对账定位").navigationBarTitleDisplayMode(.inline).privacySensitive()
    }

    private func center() { follow = true; revision += 1 }
}
