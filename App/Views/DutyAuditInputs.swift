import SwiftUI

/// Optional evidence is attached to the selected report only. A matching
/// label is evidence about a supplied field, never a certification of accuracy.
struct DutyInputGuide: View {
    var body: some View {
        DisclosureGroup {
            VStack(alignment:.leading,spacing:10) {
                Text("保留原有表头和单位。可在同一报告中附下列英文列，同组只填一次即可。空白保留为未提供，组内不同版本请分开导入。")
                Text("采样指纹取自对应的分析快照，仅比较同一采样网格。方法和地球定向按版本文本比对。时标仅支持 UTC 或 UTCG，输出坐标为 Fixed 或 ECEF，侧摆正向填 Left 或 Right。")
                ForEach(DutySTK.InputKey.allCases) { key in
                    LabeledContent(key.title,value:key.rawValue)
                }
            }.font(.footnote).textSelection(.enabled).padding(.vertical,8)
        } label: {
            Label("对账输入与可选列",systemImage:"list.bullet.clipboard").font(.subheadline.weight(.medium))
                .frame(minHeight:44)
        }
    }
}

struct DutyAuditInputs: View {
    let pairs: [DutySTK.InputPair]
    private var different: [DutySTK.InputPair] { pairs.filter { $0.state == .different } }
    private var missing: Int { pairs.filter { $0.state == .unverified }.count }
    @Environment(\.dynamicTypeSize) private var size
    @State private var onlyDiff = false

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            DisclosureGroup {
                if !different.isEmpty { Toggle("仅查看有差异项",isOn:$onlyDiff) }
                ForEach(onlyDiff ? different : pairs) { item in
                    VStack(alignment:.leading,spacing:6) {
                        HStack {
                            Text(item.id.title).font(.subheadline.weight(.medium))
                            Spacer()
                            Text(item.state.rawValue).font(.footnote)
                                .foregroundStyle(item.state == .different ? DS.Palette.warning : DS.Palette.textSecondary)
                        }
                        let layout = size >= .xxLarge || item.id == .samples
                            ? AnyLayout(VStackLayout(alignment:.leading,spacing:5))
                            : AnyLayout(HStackLayout(alignment:.top,spacing:12))
                        layout {
                            value("本机",item.local)
                            value("参考",item.reference)
                        }
                    }.padding(.vertical,6)
                }
                Text("仅比较已提供的字段。未提供的版本、姿态或载荷条件需要额外证据，不能按一致处理。").font(.footnote).foregroundStyle(.secondary)
            } label: {
                VStack(alignment:.leading,spacing:5) {
                    Label("输入核对",systemImage:"rectangle.split.2x1").font(.headline)
                    Text("\(different.count) 项不同 · \(missing) 项缺依据")
                        .font(.footnote).foregroundStyle(.secondary)
                }.frame(minHeight:44)
            }
            if !different.isEmpty {
                Text(different.map { $0.id.title }.joined(separator:"、") + " 有差异。仅供排查，不能据此判断算法误差。")
                    .font(.footnote.weight(.medium)).foregroundStyle(DS.Palette.warning)
            } else if missing > 0 {
                Text("部分条件未验证。数值在阈值内也不能证明场景相同。").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("duty.audit.conditions")
    }

    private func value(_ title:String,_ content:String?) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(content ?? "未提供").font(.footnote.monospacedDigit()).textSelection(.enabled)
                .fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct DutyAuditInstants: View {
    let row: DutySTK.Difference
    let seek: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Label("窗口对照 · UTC",systemImage:"clock").font(.headline)
            if let local = row.localWindow { instants("本机",local) }
            if let reference = row.referenceWindow { instants("参考",reference) }
            ForEach(DutySTK.Metric.allCases.filter { row.residuals[$0] != nil }) { key in
                let diff = DutyOrbitExchange.n(row.residuals[key])
                let limit = DutyOrbitExchange.n(key.tolerance)
                LabeledContent(key.rawValue,value:diff+" / ±"+limit+" "+key.unit)
                    .foregroundStyle(row.outliers.contains(key) ? DS.Palette.warning : DS.Palette.textPrimary)
            }
            Text("上方数值为本机减参考及允许偏差。点时间，查看本机轨道在该时刻的位置。")
                .font(.footnote).foregroundStyle(.secondary)
        }.font(.subheadline.monospacedDigit())
    }

    private func instants(_ name:String,_ window:DutySTK.WindowInstants) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(name).font(.subheadline.weight(.semibold))
            let layout = size >= .xLarge ? AnyLayout(VStackLayout(spacing:6)) : AnyLayout(HStackLayout(spacing:6))
            layout {
                time("起点",window.start)
                if let peak = window.peak { time("峰值",peak) }
                time("终点",window.end)
            }
        }
    }

    private func time(_ label:String,_ date:Date) -> some View {
        let stamp = DutySTK.stamp(date)
        return Button { seek(date) } label: {
            VStack(spacing:3) {
                Text(label + " · " + String(stamp.dropFirst(5).prefix(5))).font(.caption)
                Text(String(stamp.dropFirst(11).prefix(12))).font(.footnote.monospacedDigit().weight(.medium))
            }.frame(maxWidth:.infinity,minHeight:50)
                .background(DS.Palette.accentSoft,in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.borderless).accessibilityLabel(label+" "+stamp)
    }
}
