import SwiftUI

extension DutyGlobeFrame {
    var visibleFromTarget: Bool {
        guard let focus, let targetPoint, focus.altitude > targetPoint.altitude else { return false }
        return DutyGlobeAccess.Observer(targetPoint).look(at:focus.ecef).elevation >= 0
    }

    /// Fit the projected field to the short edge, including split view.
    func verticalAngle(aspect: Double) -> Double {
        guard layers.camera == .sensor, projection?.hasFrame == true,
              let cone = replay?.candidate.sensor?.halfAngle else { return 44 }
        let fraction = 0.70*min(1,max(0.25,aspect))
        return max(0.1,atan(tan(cone*DutyGlobe.radians)/fraction)*2/DutyGlobe.radians)
    }

    var angleLabel: String? {
        if let projection {
            guard let roll = projection.roll, let pitch = projection.pitch else { return nil }
            let side = abs(roll) < 0.0005 ? "无侧摆 " : roll > 0 ? "右摆 " : "左摆 "
            return side + String(format:"%.3f° · 俯仰 %+.3f°",abs(roll),pitch)
        }
        guard let track, let targetPoint,
              let g = DutyImaging.geometry(track:track,target:targetPoint,at:date) else { return nil }
        return g.rollText + " · " + g.pitchText
    }

    var payloadStatus: String {
        guard let projection else { return "该时刻无有效指向解" }
        if let limit = projection.limit { return limit.rawValue }
        var facts = [String]()
        if let width = projection.width {
            facts.append(String(format:projection.line ? "推扫线 %.2f km" : "横向 %.2f km",width))
        }
        if projection.imported, let offset = projection.offset {
            facts.append(String(format:"偏离目标 %.3f°",offset))
        }
        if let inside = projection.inside { facts.append(inside ? "目标在视场内" : "目标在视场外") }
        return facts.joined(separator:" · ")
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
        if camera == .payload || (camera == .sensor && frame.replay != nil) {
            guard frame.payloadAim != nil else { return frame.payloadStatus + " · 总览" }
            return frame.angleLabel ?? frame.payloadStatus
        }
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
            if (camera == .sensor || camera == .payload) && frame.payloadAim != nil {
                if let view = frame.projection, let limit = view.limit {
                    Text(view.source.rawValue + " · " + limit.rawValue).foregroundStyle(.yellow)
                } else if let view = frame.projection, let degrees = frame.replay?.candidate.sensor?.halfAngle {
                    let kind = view.line ? "推扫" : "圆锥"
                    Text(view.source.rawValue + " · " + kind + String(format:"半角 %.3f°",degrees))
                        .foregroundStyle(view.imported ? Color.yellow : Color.mint)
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
    var body: some View {
        // Only a reticle. The boundary is drawn by SceneKit from the same
        // projected rays as both maps, never a screen-space placeholder.
        Image(systemName:"viewfinder").font(.system(size:38,weight:.light))
            .foregroundStyle(.white).shadow(radius:2)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
