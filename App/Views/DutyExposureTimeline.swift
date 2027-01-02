import SwiftUI

@MainActor
struct DutyExposureTimeline: View {
    typealias Series = DutyImagingTimeline
    typealias Layer = Series.Layer
    let row: DutyImaging.Candidate
    let track: DutyGlobe.Track
    let report: DutyImaging.Report
    let wholePass: Bool
    let instant: Date
    @Binding var weather: DutyCloudCover.Snapshot?
    let canExport: Bool
    let seek: (Date) -> Void

    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.scenePhase) private var phase
    @State private var series: Series?
    @State private var failure: String?
    @State private var detail = false
    @State private var forecasts = [Series.Evidence]()

    private var labels: [Layer] {
        Layer.allCases.filter { key in
            if detail { return true }
            switch key {
            case .sun,.angles: return true
            case .terrain,.light: return report.elevation != nil
            case .sensor: return report.limits.maxGSD != nil || row.sensor?.trackingRate != nil
            case .axis: return report.hasPointing
            case .cloud: return weather != nil
            }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("约束时间轴",systemImage:"chart.bar.xaxis").font(.headline)
                Spacer()
                Button(detail ? "收起" : "全部约束") { detail.toggle() }
                    .frame(minHeight:44).accessibilityIdentifier("duty.exposure.expand")
            }
            if let series {
                plot(series)
                if weather != nil {
                    Button("移除本次点位云量") { weather = nil; forecasts = [] }
                }
                if detail && canExport && !AppStore.isDemo && !account.isExternalRestricted {
                    OrbitSave(title:"导出采样明细（不含云量）",name:"Geometry-UTC",formats:["csv"]) { [series] _ in
                        DutyOrbitExchange.csv(series.table())
                    }
                }
            } else if let failure { Text(failure).foregroundStyle(DS.Palette.warning) }
            else { ProgressView("核对当前时段") }
        }.font(.subheadline).card()
        .task(id:wholePass) {
            series = nil; failure = nil; forecasts = []
            let action = Task.detached(priority:.userInitiated) { [track,row,report,wholePass] in
                try Series.measure(track:track,row:row,report:report,wholePass:wholePass)
            }
            do {
                let values = try await withTaskCancellationHandler(operation:{try await action.value},onCancel:{action.cancel()})
                guard !Task.isCancelled else { return }
                series = values
                refreshModel()
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
        .task(id:weather?.received) {
            refreshModel()
            while weather != nil && !Task.isCancelled {
                do { try await Task.sleep(nanoseconds:15_000_000_000) } catch { return }
                refreshModel()
            }
        }
        .onChange(of:phase) { if $0 == .background { forecasts = []; weather = nil } }
        .onChange(of:account.isExternalRestricted) { if $0 { forecasts = []; weather = nil } }
    }

    private func refreshModel() {
        guard let series,let weather, !AppStore.isDemo,!account.isExternalRestricted else { forecasts = []; return }
        let now = Date()
        forecasts = series.steps.map { point in
            guard let hour = weather.forecast(at:point.date,now:now),let cloud = hour.total else {
                return Series.Evidence(.missing,"缺测或已过期")
            }
            return Series.Evidence(.reference,"\(cloud)% · " + hour.time.formatted(date:.omitted,time:.shortened))
        }
    }

    @ViewBuilder private func plot(_ s: Series) -> some View {
        let idx = s.nearest(instant)
        let keys = labels
        let n = s.steps.count
        Text("最近采样  " + DutySTK.stamp(s.steps[idx].date) + " UTC")
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        ForEach(keys,id:\.rawValue) { key in
            let value = reading(s,key,idx)
            VStack(alignment:.leading,spacing:3) {
                HStack(alignment:.firstTextBaseline) {
                    Text(key.rawValue).fontWeight(.medium)
                    Spacer()
                    Text(value.text).multilineTextAlignment(.trailing)
                        .foregroundStyle(value.status == .excluded ? DS.Palette.warning : Color.secondary)
                }
                GeometryReader { geo in
                    Canvas { context,size in
                        let unit = size.width/CGFloat(n)
                        for i in 0..<n {
                            let rect = CGRect(x:unit*CGFloat(i),y:4,width:unit+0.25,height:8)
                            context.fill(Path(rect),with:.color(color(reading(s,key,i).status)))
                        }
                        let x = max(1,min(size.width-2,unit*(CGFloat(idx)+0.5)))
                        context.fill(Path(CGRect(x:x-1,y:0,width:3,height:size.height)),with:.color(.primary))
                    }.contentShape(Rectangle()).simultaneousGesture(DragGesture(minimumDistance:0).onChanged { value in
                        guard abs(value.translation.height) < max(4,abs(value.translation.width)) else { return }
                        let i = min(n-1,max(0,Int(value.location.x/max(geo.size.width,1)*CGFloat(n))))
                        seek(s.steps[i].date)
                    })
                }.frame(height:16)
            }.font(.footnote.monospacedDigit()).frame(minHeight:44)
                .accessibilityElement(children:.combine)
                .accessibilityAdjustableAction { direction in
                    seek(s.steps[min(n-1,max(0,idx + (direction == .increment ? 1 : -1)))].date)
                }
        }
        VStack(alignment:.leading,spacing:4) {
            Text("绿为满足，橙为不满足，蓝为参考，灰为未知。")
            Text(String(format:"拖动色带定位 · 间隔 %.3g 秒 · 仅采样点，未判定连续曝光。",s.spacing))
            if keys.contains(.cloud) {
                Text(weather == nil ? "从点位云量页主动带回预报。":"点位预报来自 Open-Meteo，取相差不超过 30 分钟的整点。")
            }
        }.foregroundStyle(.secondary).font(.caption)
    }
    private func reading(_ s: Series,_ key: Layer,_ i: Int) -> Series.Evidence {
        if key == .cloud { return forecasts.indices.contains(i) ? forecasts[i] : .init(.missing,"无有效预报") }
        return s.steps[i][key]
    }
    private func color(_ state: Series.Status) -> Color {
        switch state {
        case .missing: return Color.secondary.opacity(0.3)
        case .within: return .green
        case .excluded: return .orange
        case .reference: return .blue
        }
    }
}
