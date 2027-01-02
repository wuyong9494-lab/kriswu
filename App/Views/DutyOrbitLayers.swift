import SwiftUI

struct DutyOrbitReplay {
    let id = UUID()
    let candidate: DutyImaging.Candidate
    let region: DutyImagingRegion?
    var wholePass = false
    var attitude: DutyImagingAttitude?
    var window: DutyGlobeAccess.Window { wholePass ? candidate.pass : candidate.window }
    var interval: ClosedRange<Date> {
        let first = window.start, last = window.end
        guard let strip = candidate.swath else { return first...last }
        return min(first,strip.start)...max(last,strip.end)
    }
}

struct DutyOrbitLayers {
    enum Camera: String, CaseIterable {
        case free = "地球总览"
        case chase = "后方跟飞"
        case nadir = "星下俯视"
        case sensor = "成像相机"
        case payload = "载荷侧视"
        case observer = "地面仰观"
        case constellation = "星座全景"
        case site = "聚焦选点"

        var code: String {
            switch self {
            case .free: return "free"
            case .chase: return "chase"
            case .nadir: return "nadir"
            case .sensor: return "sensor"
            case .payload: return "payload"
            case .observer: return "observer"
            case .constellation: return "constellation"
            case .site: return "site"
            }
        }

        var symbol: String {
            switch self {
            case .free: return "globe.asia.australia"
            case .chase: return "airplane.departure"
            case .nadir: return "arrow.down.to.line"
            case .sensor: return "viewfinder"
            case .payload: return "cone"
            case .observer: return "binoculars"
            case .constellation: return "circle.hexagongrid"
            case .site: return "mappin.and.ellipse"
            }
        }
    }
    var camera = Camera.free
    var grid = false
    var terminator = false
    var stations = true
    var links = true
    var ground = true
    var showImaging = true
    var useAttitude = false
    var opacity: Double = 0.45
    var lights = true
    var enhanced = true
    var terrain: DutyWorldTerrain?
    var showTerrain = true
}

extension DutyOrbitSurvey {
    var summary: String {
        guard let last = points.last else { return "长按地图添加第一个点，再长按添加下一点" }
        if points.count == 1 { return "起点 " + last.orbitLabel + " · 长按添加下一点" }
        let loop = closed ? points + Array(points.prefix(1)) : points
        let legs = zip(loop, loop.dropFirst()).map { DutySurfaceSurvey.leg($0, $1) }
        let length = legs.reduce(0.0) { $0 + $1.distance }
        var result = (closed ? "周长 " : "距离 ") + String(format: "%.3f km", length)
        if legs.contains(where: { $0.approximate }) { result += " · 含球面估算" }
        if let region {
            result += String(format: " · 面积约 %.3f km²", region.ellipsoidAreaKM2)
        } else if let heading = legs.last?.bearing {
            result += String(format: " · 末段方位 %.1f°", heading)
        }
        return result
    }
}

/// Renderers share the same WGS84 vertices, including the antimeridian.
/// Keys above 15 are separate from the satellite colour and phase keys.
enum DutyOrbitLine: Int, CaseIterable {
    case grid = 16, day, measure, area, swath, swept, relief

    var color: UIColor {
        switch self {
        case .grid: return UIColor(white: 1, alpha: 0.34)
        case .day: return .systemYellow
        case .measure: return .systemMint
        case .area: return .systemOrange
        case .swath: return .cyan.withAlphaComponent(0.66)
        case .swept: return .systemMint
        case .relief: return .systemPink
        }
    }

    var width: CGFloat { self == .grid ? 0.8 : self == .day ? 1.5 : 2.5 }

    static let gridLines: [[DutyGlobe.Point]] = {
        var lines = [[DutyGlobe.Point]]()
        for lat in stride(from: -75, through: 75, by: 15) {
            lines.append(stride(from: -180, through: 180, by: 2).map {
                DutyGlobe.Point(latitude: Double(lat), longitude: Double($0))
            })
        }
        for lon in stride(from: -180, to: 180, by: 15) {
            lines.append(stride(from: -90, through: 90, by: 2).map {
                DutyGlobe.Point(latitude: Double($0), longitude: Double(lon))
            })
        }
        return lines
    }()
}

extension DutyGlobeFrame {
    struct OverlayKey: Equatable {
        let grid: Bool
        let terminatorMinute: Int?
        let survey: UUID
        let replay: UUID?
        let recorded: Bool
        let progress: Int?
        let relief: UUID?
    }

    var overlayKey: OverlayKey {
        OverlayKey(grid: layers.grid,
                   terminatorMinute: layers.terminator ? Int(date.timeIntervalSince1970/60) : nil,
                   survey: survey.revision, replay: layers.showImaging ? replay?.id : nil,
                   recorded: layers.useAttitude, progress: sweepStep,
                   relief: layers.showTerrain ? layers.terrain?.id : nil)
    }

    private var sweepStep: Int? {
        guard layers.showImaging, !layers.useAttitude, let swath = replay?.candidate.swath else { return nil }
        if date < swath.start { return -1 }
        if date >= swath.end { return Int.max }
        return Int(date.timeIntervalSince(swath.start) * 8)
    }

    var groundLines: [DutyOrbitLine: [[DutyGlobe.Point]]] {
        var result: [DutyOrbitLine: [[DutyGlobe.Point]]] = [:]
        if layers.grid { result[.grid] = DutyOrbitLine.gridLines }
        if layers.terminator { result[.day] = [sunlight.circle(angle: .pi/2, segments: 240).map { $0.coordinate() }] }
        if survey.active { result[.measure] = survey.lines }
        if let terrain = layers.terrain, layers.showTerrain { result[.relief] = [terrain.perimeter] }
        if layers.showImaging, let replay {
            // Long chords can otherwise dip below the 3D surface even when
            // both endpoints are visible. Do not extrapolate missing geometry.
            func boundary(_ points: [DutyGlobe.Point]) -> [[DutyGlobe.Point]] {
                guard let first = points.first else { return [] }
                let closed = points + [first]
                var ring: [DutyGlobe.Point] = [first]
                for (a, b) in zip(closed, closed.dropFirst()) {
                    let arc = DutySurfaceSurvey.arc(a, b)
                    guard !arc.isEmpty else { return [] }
                    ring.append(contentsOf: arc.dropFirst())
                }
                return [ring]
            }
            if let shape = replay.region?.vertices { result[.area] = boundary(shape) }
            if !layers.useAttitude, let strip = replay.candidate.swath {
                result[.swath] = boundary(strip.boundary)
                let progress = strip.boundary(until: date)
                if progress.count > 2 { result[.swept] = boundary(progress) }
            }
        }
        return result
    }

    // Instantaneous paths update independently so that playing the camera
    // does not regenerate every static grid and satellite overlay.
    var payloadTint: UIColor { layers.useAttitude ? .systemYellow : .systemMint }
    var payloadPath: [DutyGlobe.Point] { layers.showImaging ? projection?.path ?? [] : [] }
    var payloadAim: DutyGlobe.Point? {
        if replay != nil { return projection?.center }
        return visibleFromTarget ? targetPoint : nil
    }

    func shows(_ contact: Contact) -> Bool {
        if layers.stations { return true }
        guard let targetPoint else { return false }
        let point = contact.station.point
        return targetPoint.latitude == point.latitude && targetPoint.longitude == point.longitude
    }
}
