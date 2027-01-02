import Foundation

/// An explicit, device-local recipe and its geometric results. No raw orbit,
/// elevation, attitude or weather samples, credentials, or provider URLs.
struct DutyStudy: Identifiable, Codable, Sendable {
    typealias Issue = DutyImaging.Issue
    typealias Sensor = DutyImaging.Sensor
    struct Anchor: Codable, Sendable, Equatable {
        let name: String
        let latitude, longitude, altitude: Double
        init(_ station: DutyGlobe.Station) {
            name = station.name
            latitude = station.point.latitude
            longitude = station.point.longitude
            altitude = station.point.altitude
        }
        var station: DutyGlobe.Station {
            .init(name:name,point:.init(latitude:latitude,longitude:longitude,altitude:altitude))
        }
    }
    struct Orbit: Codable, Sendable {
        let name, label: String
        let epoch: Date?
        let frame, orientation, method: String?
        let start, end: Date?
        let samples: Int
        let fingerprint: String
        let sensor: Sensor?
        var key: String { DutyStudy.key(name) }
    }
    let id: UUID
    let saved: Date
    let version: Int
    let orbits: [Orbit]
    let start, end: Date
    let targets, vertices: [Anchor]
    let routeStep: Double?
    let area: Bool
    let shared: Sensor?
    let limits: DutyImaging.Limits
    let attitude, terrain: String?
    let windows: [DutyWindowChange.Window]
    let incomplete: Bool
    var title: String {
        if area { return "地面区域 · \(vertices.count) 个顶点" }
        if routeStep != nil { return "线路 · \(targets.count) 个采样点" }
        return targets.count == 1 ? targets[0].name : "\(targets.count) 个目标点"
    }
    static func key(_ name:String) -> String {
        let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
        if let code = DutySTKBatch.catalogID(trimmed) { return "#" + DutySTKBatch.decimalID(code) }
        return trimmed.uppercased()
    }
    init(report: DutyImaging.Report, tracks: [DutyGlobe.Track], points: [DutyGlobe.Station],
         shared: Sensor?, sensors: [String:Sensor],
         fingerprint: (DutyGlobe.Track) throws -> String) throws {
        let names = Set(report.trackNames)
        let selected = tracks.filter { names.contains($0.name) }
        guard !names.isEmpty, selected.count == names.count, Set(selected.map(\.name)) == names,
              selected.allSatisfy({ $0.simulation == nil }) else {
            throw Issue("仅可保存本次已加载真实轨道的分析。")
        }
        id = UUID()
        saved = Date()
        version = 1
        start = report.interval.lowerBound
        end = report.interval.upperBound
        limits = report.limits
        self.shared = shared
        targets = report.targets.map(Anchor.init)
        area = report.region != nil
        routeStep = report.route?.step
        if let region = report.region {
            vertices = region.vertices.map { Anchor(.init(name:"",point:$0)) }
        } else {
            vertices = (report.route?.vertices ?? points).map(Anchor.init)
        }
        terrain = report.elevation?.fileDigest
        attitude = report.attitude?.fileDigest
        guard (terrain != nil) == report.usedElevationGrid, (attitude != nil) == report.hasPointing else {
            throw Issue("无法核对高程或指向文件的指纹。")
        }
        incomplete = !report.missing.isEmpty || !report.partial.isEmpty || report.indeterminate > 0
        windows = report.candidates.map(DutyWindowChange.Window.init)
        orbits = try selected.map { track in
            try Task.checkCancellation()
            return Orbit(name:track.name,label:track.precisionLabel,epoch:track.precision?.epoch,
                         frame:track.precision?.frame,orientation:track.precision?.earthOrientation,
                         method:track.precision?.method,start:track.samples.first?.date,end:track.samples.last?.date,
                         samples:track.samples.count,fingerprint:try fingerprint(track),sensor:sensors[track.name])
        }
        try validate()
    }

    func validate() throws {
        let identities = Set(orbits.map(\.key))
        let sites = Set(targets.map { $0.name.trimmingCharacters(in:.whitespacesAndNewlines).uppercased() })
        func safe(_ time:Date) -> Bool { abs(time.timeIntervalSince1970) < 32_000_000_000 }
        guard version == 1, safe(start), safe(end), safe(saved),
              orbits.allSatisfy({ $0.epoch.map(safe) ?? true }),
              !orbits.isEmpty, identities.count == orbits.count, sites.count == targets.count,
              end > start, end.timeIntervalSince(start) <= 604800, (1...64).contains(targets.count),
              (1...64).contains(vertices.count), !area || (routeStep == nil && terrain == nil),
              (targets+vertices).allSatisfy({ DutyImagingRegion.valid($0.station.point) }),
              windows.count <= 10000, windows.allSatisfy({
                  $0.start >= start && $0.start <= $0.peak && $0.peak <= $0.end && $0.end <= end &&
                  identities.contains(Self.key($0.track)) && sites.contains($0.target.trimmingCharacters(in:.whitespacesAndNewlines).uppercased())
              }) else { throw Issue("快照格式、时间或目标有误，或同一编号重复。请重新分组计算。") }
        try limits.validate()
        try shared?.validate()
        for orbit in orbits { try orbit.sensor?.validate() }
    }

    struct Recipe {
        let names: Set<String>
        let profiles: [String:Sensor]
        let region: DutyImagingRegion?
        let route: DutyImagingRoute?
        let points: [DutyGlobe.Station]
    }
    func restore(available: [String], grid: DutyImagingElevation?, axis: DutyImagingAttitude?) throws -> Recipe {
        try validate()
        let matches = Dictionary(grouping:available,by:Self.key)
        var names = Set<String>(), profiles = [String:Sensor]()
        for orbit in orbits {
            guard let choices = matches[orbit.key], choices.count == 1, let name = choices.first else {
                throw Issue("请在地球中先加载唯一匹配轨道 · \(orbit.name)")
            }
            names.insert(name)
            profiles[name] = orbit.sensor
            if attitude != nil && name != orbit.name {
                throw Issue("指向文件按原卫星名称匹配，请先统一轨道名称。")
            }
        }
        if let terrain, terrain != grid?.fileDigest { throw Issue("请先在目标设置中重新导入原高程网格。") }
        if let attitude, attitude != axis?.fileDigest { throw Issue("请先在载荷设置中重新导入原光轴或四元数文件。") }
        let sites = vertices.map(\.station)
        let circle = targets.first.flatMap { $0.name == DutyImagingRegion.circleName ? $0.station.point : nil }
        let region = area ? try DutyImagingRegion(sites.map(\.point),circleCenter:circle) : nil
        let route = try routeStep.map { try DutyImagingRoute(sites,step:$0) }
        let requested = region.map { [$0.center] } ?? route?.targets ?? sites
        let resolved: [DutyGlobe.Station]
        if terrain != nil, let grid { resolved = try grid.applying(to:requested) }
        else { resolved = requested }
        guard resolved.map(Anchor.init) == targets else { throw Issue("目标坐标或线路采样发生变化，请重新确认目标。") }
        return .init(names:names, profiles:profiles, region:region, route:route,
                     points:area ? [] : requested)
    }

    func changes(to current: Self) throws -> [DutyWindowChange.Event] {
        try validate()
        try current.validate()
        guard !incomplete, !current.incomplete else {
            throw Issue("存在缺轨、时段覆盖不完整或未判定的窗口。仅可回看，请缩短时段后重新计算两次。")
        }
        guard start == current.start, end == current.end, targets == current.targets, vertices == current.vertices,
              area == current.area, routeStep == current.routeStep, limits == current.limits, shared == current.shared,
              attitude == current.attitude, terrain == current.terrain, current.orbits.count == orbits.count else {
            throw Issue("目标、时段、星组或分析条件不同。恢复本快照的条件后再计算。")
        }
        let now = Dictionary(uniqueKeysWithValues:current.orbits.map { ($0.key,$0) })
        for old in orbits {
            guard let new = now[old.key], new.sensor == old.sensor, old.frame == new.frame,
                  old.orientation == new.orientation, old.method == new.method, old.label == new.label,
                  attitude == nil || new.name == old.name else {
                throw Issue("轨道身份、坐标系、地球定向、传播方法或载荷不同 · \(old.name)")
            }
        }
        return try DutyWindowChange.compare(old:windows,new:current.windows,interval:start...end)
    }
}
