import SwiftUI

/// A linear time diagram. The marker is located at the solved instant, not the
/// arithmetic midpoint. The line is deliberately not a fabricated elevation curve.
struct DutyWindowMarker: View {
    let window: DutyGlobeAccess.Window
    let instant: Date
    let tint: Color
    var body: some View {
        let span = window.end.timeIntervalSince(window.start)
        let ratio = span > 0 ? min(1,max(0,instant.timeIntervalSince(window.start)/span)) : 0
        GeometryReader { geo in
            let width = max(0,geo.size.width-12)
            HStack(spacing:0) {
                Circle().fill(window.clippedStart ? DS.Palette.warning : tint).frame(width:6,height:6)
                Capsule().fill(tint.opacity(0.32)).frame(height:3)
                Circle().fill(window.clippedEnd ? DS.Palette.warning : tint).frame(width:6,height:6)
            }
            .frame(height:14)
            .overlay(alignment:.leading) {
                Circle().fill(tint).frame(width:10,height:10)
                    .overlay(Circle().stroke(tint.opacity(0.18),lineWidth:4))
                    .offset(x:CGFloat(ratio)*width)
            }
        }.frame(height:14).accessibilityHidden(true)
    }
}

struct DutyRollGauge: View {
    let budget: DutyImaging.Candidate.RollBudget
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing:7) {
            GeometryReader { geo in
                let mid = geo.size.width/2
                let reach = max(mid-6,0)*CGFloat(budget.ratio)
                ZStack(alignment:.leading) {
                    Capsule().fill(.white.opacity(0.22)).frame(height:5)
                    Capsule().fill(budget.within ? Color.mint : Color.orange)
                        .frame(width:abs(reach),height:5).offset(x:mid+min(0,reach))
                    Rectangle().fill(.white.opacity(0.7)).frame(width:1,height:18).offset(x:mid)
                    Circle().fill(.white).frame(width:11,height:11).offset(x:mid+reach-5.5)
                }.frame(height:18)
            }.frame(height:18).accessibilityHidden(true)
            let stack = size >= .xxLarge ? AnyLayout(VStackLayout(spacing:5)) : AnyLayout(HStackLayout())
            stack {
                Text(String(format:"左限 %.1f°",budget.left))
                if size < .xxLarge { Spacer(minLength:2) }
                Text((budget.within ? "余量 " : "超出 ") + String(format:"%.3f°",abs(budget.margin)))
                    .foregroundStyle(budget.within ? Color.mint : Color.orange).fontWeight(.semibold)
                if size < .xxLarge { Spacer(minLength:2) }
                Text(String(format:"右限 %.1f°",budget.right))
            }.font(.footnote.monospacedDigit())
            if budget.calibrated {
                Text(String(format:"扣除安装偏角后侧摆 %+.3f° · 右正",budget.required))
                    .font(.footnote.monospacedDigit())
            }
        }
        .accessibilityElement(children:.combine)
        .accessibilityIdentifier("duty.imaging.rollBudget")
    }
}
