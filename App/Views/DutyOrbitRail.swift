import SwiftUI

/// Landscape inspector. Uses the exact same selection and clock as the compact controls.
struct DutyOrbitRail: View {
    let data: DutyGlobe.Dataset
    let selected: String
    let report: DutyOrbitResult?
    let choose: (String) -> Void
    let jump: (DutyGlobeAccess.Window) -> Void
    @State private var windows = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let report, !report.report.windows.isEmpty {
                Picker("查看", selection: $windows) {
                    Text("过境窗口").tag(true)
                    Text("卫星").tag(false)
                }.pickerStyle(.segmented)
            } else {
                Text("卫星 · \(data.tracks.count)").font(.headline)
            }
            if data.tracks.isEmpty {
                Label("等待导入轨道", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if let report, windows, !report.report.windows.isEmpty {
                            ForEach(report.report.windows) { item in
                                Button { jump(item) } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.peak, format: .dateTime.month().day().hour().minute().second())
                                            .font(.headline.monospacedDigit())
                                        Text(item.track).font(.subheadline)
                                        Text(item.station.name + String(format: " · %.1f°", item.elevation))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }
                                Divider()
                            }
                        } else {
                            ForEach(data.tracks) { track in
                                Button { choose(track.id) } label: {
                                    Label(track.name, systemImage: track.id == selected ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline.weight(.medium))
                                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityAddTraits(track.id == selected ? .isSelected : [])
                                Divider()
                            }
                        }
                    }
                }
                .frame(height: 405)
            }
        }.buttonStyle(.plain).card().accessibilityIdentifier("duty.orbit.rail")
    }
}

struct DutyPointInspector: View {
    let frame: DutyGlobeFrame
    let site: DutyGlobe.Station
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("选点 · 当前时刻", systemImage: "scope").font(.headline)
            Text(site.point.orbitLabel).font(.caption.monospacedDigit())
            if let p = frame.focus {
                let look = DutyGlobeAccess.Observer(site.point).look(at: p.ecef)
                LabeledContent("几何仰角", value: String(format: "%.2f°", look.elevation))
                LabeledContent("斜距", value: String(format: "%.1f km", look.rangeKM))
                Text(look.elevation >= frame.minimum ? "达到统一仰角门限" : "低于统一仰角门限")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("当前时刻没有可用星历").foregroundStyle(.secondary)
            }
        }.card()
    }
}
