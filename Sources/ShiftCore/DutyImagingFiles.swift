import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(Compression)
import Compression
#endif

extension DutyImagingImport {
    static func read(_ data: Data, extension suffix: String) throws -> Self {
        guard data.count <= maxBytes else { throw Issue("目标文件上限 256 KB。") }
        switch suffix.lowercased() {
        case "csv": return try csv(data)
        case "kml": return try KML().decode(data)
        case "kmz": return try KML().decode(kmz(data))
        default: return try parse(data)
        }
    }

    /// Require explicit headers. Never infer longitude vs. latitude from ranges.
    private static func csv(_ data: Data) throws -> Self {
        guard let text = String(data: data, encoding: .utf8) else { throw Issue("请使用 UTF-8 编码的 CSV 文件。") }
        let lines = text.drop(while: { $0 == "\u{feff}" }).split(whereSeparator: \.isNewline)
        func fields(_ row: Substring) -> [String] {
            row.split(separator: ",", omittingEmptySubsequences: false).map {
                let f = $0.trimmingCharacters(in: .whitespaces)
                return f.count >= 2 && f.first == "\"" && f.last == "\"" ? String(f.dropFirst().dropLast()) : f
            }
        }
        guard (2...65).contains(lines.count), let header = lines.first else { throw Issue("请提供表头及 1 至 64 行坐标。") }
        let columns = fields(header).map { $0.lowercased() }
        let lat = columns.firstIndex(of: "latitude"), lon = columns.firstIndex(of: "longitude")
        let height = columns.firstIndex(of: "height_m")
        guard let lat, let lon, columns.count == (height == nil ? 2 : 3) else {
            throw Issue("CSV 表头为 latitude,longitude，可增加椭球高列 height_m。")
        }
        let points = try lines.dropFirst().enumerated().map { index, row -> Point in
            let values = fields(row)
            let issue = Issue("CSV 第 \(index+2) 行坐标无效。")
            guard values.count == columns.count, let y = Double(values[lat]), let x = Double(values[lon]) else { throw issue }
            var z = 0.0
            if let height {
                guard let value = Double(values[height]) else { throw issue }
                z = value / 1000
            }
            let point = Point(latitude: y, longitude: x, altitude: z)
            guard DutyImagingRegion.valid(point) else { throw issue }
            return point
        }
        return .points(points)
    }

    /// Restricted WGS84 geometry reader. Network links, external entities, mixed geometries,
    /// altitude relative to terrain and orthometric heights are never silently reinterpreted.
    private final class KML: NSObject, XMLParserDelegate {
        private var stack: [String] = []
        private var points: [Point] = []
        private var polygon: DutyImagingRegion?
        private var path: [Point]?
        private var raw = ""
        private var received = false
        private var problem: Issue?
        private let format = Issue("请使用 KML 单点、点集、一条线路或一个无孔多边形。坐标须为经度、纬度。")

        func decode(_ data: Data) throws -> DutyImagingImport {
            guard let xml = String(data: data, encoding: .utf8), !xml.utf8.contains(0),
                  !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { throw format }
            let parser = XMLParser(data: data)
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            parser.delegate = self
            guard parser.parse(), problem == nil, stack.isEmpty else { throw problem ?? format }
            if let path {
                guard polygon == nil, points.isEmpty else { throw format }
                return .line(path)
            }
            if let polygon, points.isEmpty { return .polygon(polygon) }
            guard polygon == nil, !points.isEmpty else { throw format }
            return .points(points)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String:String]) {
            guard stack.count < 48, !stack.isEmpty || name == "kml", stack.last != "coordinates",
                  !["Track","MultiTrack","Model","NetworkLink","innerBoundaryIs","GroundOverlay"].contains(name)
            else { problem = format; parser.abortParsing(); return }
            if name == "Point" || name == "Polygon" || name == "LineString" {
                guard !stack.contains("Point"), !stack.contains("Polygon") else {
                    problem = format; parser.abortParsing(); return
                }
                received = false
            }
            if name == "coordinates" || name == "altitudeMode" { raw = "" }
            stack.append(name)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if stack.last == "coordinates" || stack.last == "altitudeMode" { raw += string }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            if let value = String(data: data, encoding: .utf8) { self.parser(parser, foundCharacters: value) }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            do {
                guard stack.popLast() == name else { throw format }
                if name == "Point" || name == "Polygon" || name == "LineString" { guard received else { throw format } }
                if name == "altitudeMode", stack.contains("Point") || stack.contains("Polygon") || stack.contains("LineString"),
                   raw.trimmingCharacters(in: .whitespacesAndNewlines) != "clampToGround" {
                    throw Issue("KML 仅支持二维地面坐标。请用 CSV 或 GeoJSON 明确提供 WGS84 椭球高。")
                }
                if name == "coordinates" {
                    let parts = raw.split(whereSeparator: \.isWhitespace)
                    guard !received, (1...65).contains(parts.count) else { throw format }
                    let coordinates = try parts.map(decodePoint)
                    if stack.last == "Point", coordinates.count == 1, points.count < 64 {
                        points += coordinates
                    } else if stack.last == "LineString", path == nil, (2...64).contains(coordinates.count) {
                        path = coordinates
                    } else if stack.suffix(3).elementsEqual(["Polygon","outerBoundaryIs","LinearRing"]),
                              polygon == nil, coordinates.count >= 4, let a = coordinates.first, let b = coordinates.last,
                              a.latitude == b.latitude, a.longitude == b.longitude {
                        polygon = try DutyImagingRegion(Array(coordinates.dropLast()))
                    } else { throw format }
                    received = true
                }
            } catch {
                problem = error as? Issue ?? format
                parser.abortParsing()
            }
        }

        private func decodePoint(_ coordinate: Substring) throws -> Point {
            let tuple = coordinate.split(separator: ",", omittingEmptySubsequences: false)
            guard (2...3).contains(tuple.count), let lon = Double(tuple[0]), let lat = Double(tuple[1]) else { throw format }
            if tuple.count == 3, Double(tuple[2]) != 0 {
                throw Issue("KML 高程基准不明。请改用 CSV 或 GeoJSON 提供 WGS84 椭球高。")
            }
            let p = Point(latitude: lat, longitude: lon)
            guard DutyImagingRegion.valid(p) else { throw format }
            return p
        }
    }

    /// Read a single KML member in memory. No path extraction, encrypted or zip64 members.
    private static func kmz(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        let format = Issue("请检查 KMZ 文件，内部仅支持一个不超过 256 KB 的 KML。")
        func u16(_ i: Int) -> Int { Int(bytes[i]) | (Int(bytes[i+1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i+2) << 16) }
        guard bytes.count >= 22,
              let end = stride(from: bytes.count-22, through: max(0,bytes.count-65557), by: -1).first(where: {
                u32($0) == 0x06054b50 && $0 + u16($0+20) + 22 == bytes.count
              }),
              u32(end+4) == 0, (1...128).contains(u16(end+10)), u16(end+8) == u16(end+10),
              u32(end+16) + u32(end+12) == end else { throw format }
        let directory = u32(end+16)
        var entry = directory, result: Data?
        for _ in 0..<u16(end+10) {
            guard entry + 46 <= end, u32(entry) == 0x02014b50 else { throw format }
            let p = entry, n = u16(p+28), name = (p+46)..<(p+46+n)
            entry = name.upperBound + u16(p+30) + u16(p+32)
            guard entry <= end, let filename = String(bytes: bytes[name], encoding: .utf8) else { throw format }
            guard filename.lowercased().hasSuffix(".kml") else { continue }
            let local = u32(p+42), flags = u16(p+8), method = u16(p+10)
            let size = u32(p+24), compressed = u32(p+20)
            guard result == nil, flags & 1 == 0, method == 0 || method == 8, compressed > 0,
                  (1...maxBytes).contains(size), local+30+n <= directory, u32(local) == 0x04034b50,
                  u16(local+6) == flags, u16(local+8) == method, u16(local+26) == n,
                  bytes[(local+30)..<(local+30+n)].elementsEqual(bytes[name]) else { throw format }
            if flags & 8 == 0 {
                guard u32(local+14) == u32(p+16), u32(local+18) == compressed, u32(local+22) == size else { throw format }
            }
            let start = local + 30 + n + u16(local+28)
            guard start + compressed <= directory else { throw format }
            let content = Array(bytes[start..<(start+compressed)])
            let document: Data
            if method == 0 {
                guard content.count == size else { throw format }
                document = Data(content)
            } else {
                #if canImport(Compression)
                var output = [UInt8](repeating: 0, count: size+1)
                let count = content.withUnsafeBufferPointer { src in
                    output.withUnsafeMutableBufferPointer { dst in
                        compression_decode_buffer(dst.baseAddress!, dst.count, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
                    }
                }
                guard count == size else { throw format }
                document = Data(output.prefix(count))
                #else
                throw Issue("此平台不支持解压，请使用未压缩 KML。")
                #endif
            }
            var crc = UInt32.max
            for byte in document {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb88320) }
            }
            guard Int(~crc) == u32(p+16) else { throw format }
            result = document
        }
        guard entry == end, let result else { throw format }
        return result
    }
}
