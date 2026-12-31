import Foundation

/// NOAA/NESDIS GMGSI longwave mosaic. The WMS request uses fixed worldwide
/// CRS:84 bounds (longitude first), independent of the viewed map or orbit time.
struct DutySatelliteWeatherData: Sendable {
    static let width = 1_024, height = 512
    static let maximumBytes = 3 * 1_024 * 1_024
    static let maximumAge: TimeInterval = 4 * 3_600
    static let refreshInterval: TimeInterval = 3_600
    static let mapURL = "https://nowcoast.noaa.gov/geoserver/satellite/wms?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap"
        + "&LAYERS=global_longwave_imagery_mosaic&STYLES=&CRS=CRS:84&BBOX=-180,-90,180,90"
        + "&WIDTH=\(width)&HEIGHT=\(height)&FORMAT=image/png&TRANSPARENT=TRUE"

    enum Issue: String, LocalizedError {
        case timestamp = "无法确认红外云图的观测时间，已隐藏图层。"
        case stale = "没有近 4 小时内的红外云图，已隐藏图层。"
        case image = "红外云图缺失或格式不符，已隐藏图层。"
        case offline = "暂时无法获取 NOAA 红外云图，请稍后再试。"
        case limited = "红外云图每小时最多请求一次，请稍后再试。"
        var errorDescription: String? { rawValue }
    }

    let png: Data
    let observed: Date

    init(png: Data, warning: String?, now: Date) throws {
        // With TIME omitted GeoServer reports the actual frame it selected.
        // The HTTP Date, download time and the globe's simulation clock are not observations.
        let prefix = "99 Default value used: time="
        let suffix = " ISO8601 (satellite:global_longwave_imagery_mosaic)"
        guard let warning, warning.utf8.count <= 256,
              warning.hasPrefix(prefix), warning.hasSuffix(suffix) else { throw Issue.timestamp }
        let stamp = String(warning.dropFirst(prefix.count).dropLast(suffix.count))
        let iso = ISO8601DateFormatter()
        if stamp.contains(".") { iso.formatOptions.insert(.withFractionalSeconds) }
        guard let time = iso.date(from: stamp), iso.string(from: time) == stamp else { throw Issue.timestamp }
        guard Self.usable(time, at: now) else { throw Issue.stale }

        // Require one fixed-size, 8-bit grayscale+alpha or RGBA raster, even before ImageIO runs.
        let header: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]
        let end: [UInt8] = [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]
        guard (57...Self.maximumBytes).contains(png.count), png.starts(with: header),
              png.suffix(12).elementsEqual(end) else { throw Issue.image }
        let info = Array(png.dropFirst(16).prefix(13))
        guard info[0..<4].reduce(0, { $0 * 256 + Int($1) }) == Self.width,
              info[4..<8].reduce(0, { $0 * 256 + Int($1) }) == Self.height,
              info[8] == 8, info[9] == 4 || info[9] == 6,
              info[10...12].allSatisfy({ $0 == 0 }) else { throw Issue.image }
        self.png = png
        observed = time
    }

    static func usable(_ observation: Date, at now: Date) -> Bool {
        (0..<maximumAge).contains(now.timeIntervalSince(observation))
    }
}
