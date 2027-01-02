import SwiftUI

/// Local equirectangular context only. The orbital trace follows the same
/// continuous ephemeris segments as the globe, without stitching data gaps.
struct DutyOpportunityPreview: View {
    let row: DutyImaging.Candidate
    let track: DutyGlobe.Track?
    let role: String
    let time: String
    @State private var trace: [[DutyGlobe.Point]] = []
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(alignment:.firstTextBaseline) {
                Text(role).font(.headline.bold()).padding(.horizontal,8)
                    .background(Color.cyan.opacity(0.28),in:Capsule())
                Text(row.track).font(.headline)
                Spacer(minLength:0)
            }.padding(.horizontal,14).padding(.top,12)
            let base = DutyGlobeTexture.daylight
            Canvas { context, bounds in
                draw(&context,bounds:bounds,base:base)
            }
            .frame(height:size.isAccessibilitySize ? 132 : 155)
            .clipped()
            .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:5) {
                Label(row.target.name,systemImage:"scope").font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.yellow)
                Text(time + " · " + row.best.rollText).font(.footnote.monospacedDigit())
            }.padding(.horizontal,14).padding(.bottom,12)
        }
        .foregroundStyle(Color.white)
        .background(Color(red:0.035,green:0.085,blue:0.15))
        .clipShape(RoundedRectangle(cornerRadius:20))
        .accessibilityElement(children:.combine)
        .accessibilityIdentifier("duty.imaging.compare.orbit")
        .task(id:row.id) {
            trace = []
            guard let track else { return }
            let at = row.instant
            let work = Task.detached(priority:.userInitiated) { track.path(around:at,span:480) }
            let result = await withTaskCancellationHandler(operation:{ await work.value },onCancel:{ work.cancel() })
            if !Task.isCancelled { trace = result }
        }
    }

    private func draw(_ context:inout GraphicsContext,bounds:CGSize,base:Image) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let target = row.target.point, satellite = row.best.satellite
        let dx = (satellite.longitude - target.longitude).remainder(dividingBy:360)
        let center = target.longitude + dx / 2
        let latitude = (satellite.latitude + target.latitude) / 2
        let scale = min(bounds.width / max(38,abs(dx)*1.6),
                        bounds.height / max(12,abs(satellite.latitude-target.latitude)*1.9))
        func project(_ point:DutyGlobe.Point) -> CGPoint {
            CGPoint(x:bounds.width/2 + scale*(point.longitude-center).remainder(dividingBy:360),
                    y:bounds.height/2 - scale*(point.latitude-latitude))
        }
        let width = 360*scale, height = width/2
        let image = context.resolve(base)
        let origin = bounds.width/2 - (180 + center)*scale
        let start = origin.truncatingRemainder(dividingBy:width)
        let left = start > 0 ? start-width : start
        context.opacity = 0.68
        for x in stride(from:left,to:bounds.width,by:width) {
            context.draw(image,in:CGRect(x:x,y:bounds.height/2-(90-latitude)*scale,width:width,height:height))
        }
        context.opacity = 1
        var path = Path()
        for section in trace {
            var previous: CGPoint?
            for sample in section {
                let p = project(sample)
                if let previous, abs(previous.x-p.x) < width/2 {
                    path.addLine(to:p)
                } else {
                    path.move(to:p)
                }
                previous = p
            }
        }
        context.stroke(path,with:.color(.black.opacity(0.5)),lineWidth:4)
        context.stroke(path,with:.color(.cyan),lineWidth:2)
        let point = project(target), subpoint = project(satellite)
        var link = Path()
        link.move(to:point)
        link.addLine(to:subpoint)
        context.stroke(link,with:.color(.white),style:StrokeStyle(lineWidth:1.5,dash:[3,3]))
        let badge = Path(ellipseIn:CGRect(x:subpoint.x-4,y:subpoint.y-4,width:8,height:8))
        context.fill(badge,with:.color(.cyan))
        // Offset the pictogram so even nadir opportunities retain a visible target.
        let offset = subpoint.y <= point.y ? -19.0 : 19.0
        context.draw(Text("🛰️").font(.title2),at:CGPoint(x:subpoint.x,y:subpoint.y+offset))
        let ring = Path(ellipseIn:CGRect(x:point.x-8,y:point.y-8,width:16,height:16))
        context.stroke(ring,with:.color(.black.opacity(0.52)),lineWidth:5)
        context.stroke(ring,with:.color(.yellow),lineWidth:2.5)
    }
}
