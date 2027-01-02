import SwiftUI

extension DutyGlobeFrame {
    var visibleFromTarget: Bool {
        guard let focus, let targetPoint, focus.altitude > targetPoint.altitude else { return false }
        return DutyGlobeAccess.Observer(targetPoint).look(at:focus.ecef).elevation >= 0
    }

    /// SceneKit's vertical field of view; solve the circular projection using
    /// the sensor half-angle only when supplied on the selected opportunity.
    var verticalAngle: Double {
        guard layers.camera == .sensor, visibleFromTarget,
              let cone = replay?.candidate.sensor?.halfAngle else { return 44 }
        return max(8,atan(tan(cone*DutyGlobe.radians)/0.6)*2/DutyGlobe.radians)
    }

    var angleLabel: String? {
        guard let track, let targetPoint,
              let g = DutyImaging.geometry(track:track,target:targetPoint,at:date) else { return nil }
        return g.rollText + " · " + g.pitchText
    }
}

@MainActor
struct DutyWorldHUD: View {
    let frame: DutyGlobeFrame
    private var camera: DutyOrbitLayers.Camera { frame.layers.camera }

    private var detail: String {
        if camera == .constellation {
            return "当前有位置 \(frame.vehicles.count) / \(frame.tracks.count) 颗"
        }
        if camera == .site {
            if let point = frame.targetPoint, let z = frame.layers.terrain?.grid.heightMetres(at:point) {
                return String(format:"网格椭球高 %.1f m",z)
            }
            return frame.targetPoint?.orbitLabel ?? "长按地表选点"
        }
        guard let focus = frame.focus else { return "当前无有效星历" }
        if camera == .sensor || camera == .observer {
            guard let site = frame.targetPoint else { return "长按地表选点" }
            let station = DutyGlobeAccess.Observer(site)
            let look = station.look(at:focus.ecef)
            guard frame.visibleFromTarget else { return "目标不可见 · 已切回总览" }
            if camera == .observer {
                if look.elevation > 89.99999 { return "天顶 · 方位未定义" }
                let azimuth = station.azimuth(focus.ecef)
                return String(format:"方位 %.1f°  仰角 %.1f°",azimuth,look.elevation)
            }
            return frame.angleLabel ?? "当前无有效指向解"
        }
        guard let track = frame.track else { return "无主星" }
        if camera == .chase, frame.vehicles.first(where:{ $0.palette == 0 })?.forward == nil { return "航向不可用" }
        let illumination = DutyWorldNavigation.inShadow(focus,sun:frame.sunlight) ? "地影内" : "光照区"
        if let speed = DutyWorldNavigation.groundSpeed(track:track, at:frame.date) {
            return illumination + String(format:" · 地速 %.2f km/s",speed)
        }
        return illumination
    }

    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:7) {
                Image(systemName:camera.symbol).foregroundStyle(.cyan)
                Text(camera.rawValue)
                Text(detail).foregroundStyle(.white.opacity(0.92))
            }
            if camera == .sensor && frame.visibleFromTarget {
                if let degrees = frame.replay?.candidate.sensor?.halfAngle {
                    Text(String(format:"理想视锥预览 · 半角 %.3f°",degrees)).foregroundStyle(.mint)
                } else {
                    Text("仅预览指向 · 缺少视场参数").foregroundStyle(.yellow)
                }
            }
        }
        .font(.caption.weight(.medium).monospacedDigit())
        .padding(.horizontal,10).padding(.vertical,7)
        .background(.black.opacity(0.64),in:RoundedRectangle(cornerRadius:12))
        .accessibilityElement(children:.combine)
        .accessibilityIdentifier("duty.world.hud")
    }
}

struct DutyWorldFinder: View {
    let frame: DutyGlobeFrame
    var body: some View {
        GeometryReader { bounds in
            ZStack {
                if let half = frame.replay?.candidate.sensor?.halfAngle {
                    let ratio = tan(half*DutyGlobe.radians)/tan(frame.verticalAngle*0.5*DutyGlobe.radians)
                    let diameter = bounds.size.height * CGFloat(ratio)
                    Circle().stroke(Color.mint,style:StrokeStyle(lineWidth:1.5,dash:[6,4]))
                        .frame(width:diameter,height:diameter)
                }
                Image(systemName:"viewfinder").font(.system(size:44,weight:.light))
                    .foregroundStyle(.white).shadow(radius:2)
            }
            .frame(width:bounds.size.width,height:bounds.size.height)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
