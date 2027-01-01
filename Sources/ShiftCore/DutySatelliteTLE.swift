import Foundation

extension DutySatelliteCatalog {
    /// Optional display/export only. GP propagation always uses the original
    /// mean elements. Never truncate a catalog number, guess metadata, or
    /// silently round a higher-precision OMM to fit the legacy field widths.
    static func legacyTLE(_ row: [String: String], model: DutySGP4) -> String? {
        func integer(_ field: String, width: Int) -> String? {
            guard let value = row[field], let number = Int(value), number >= 0,
                  String(number).count <= width else { return nil }
            return String(format: "%*d", width, number)
        }
        func decimal(_ key: String, _ format: String) -> String? {
            guard let raw = row[key], let value = Double(raw), value.isFinite else { return nil }
            let fixed = String(format: format, value)
            return Double(fixed.trimmingCharacters(in: .whitespaces)) == value ? fixed : nil
        }
        func exponent(_ key: String) -> String? {
            guard let raw = row[key], let value = Double(raw), value.isFinite else { return nil }
            if value == 0 { return " 00000+0" }
            let parts = String(format: "%.4e", abs(value)).split(separator: "e")
            guard parts.count == 2, let power = Int(parts[1]), abs(power + 1) <= 9,
                  Double(parts.joined(separator: "e")) == abs(value) else { return nil }
            let digits = parts[0].filter(\.isNumber)
            return (value < 0 ? "-" : " ") + digits + String(format: "%+d", power + 1)
        }
        func checksum(_ line: String) -> String {
            let sum = line.reduce(0) { $0 + ($1.wholeNumberValue ?? ($1 == "-" ? 1 : 0)) }
            return line + String(sum % 10)
        }

        let id = model.catalogID
        guard id.count == 5, let object = row["OBJECT_ID"],
              object.range(of: #"^[0-9]{4}-[0-9]{3}[A-Z]{1,3}$"#, options: .regularExpression) != nil,
              let year = Int(object.prefix(4)), (1957...2056).contains(year),
              let classification = row["CLASSIFICATION_TYPE"], ["U", "C", "S"].contains(classification),
              let type = row["EPHEMERIS_TYPE"], ["0", "2"].contains(type),
              let set = integer("ELEMENT_SET_NO", width: 4),
              let revolutions = integer("REV_AT_EPOCH", width: 5),
              let first = decimal("MEAN_MOTION_DOT", "%.8f"), let dot = Double(first), abs(dot) < 1,
              let ddot = exponent("MEAN_MOTION_DDOT"), let bstar = exponent("BSTAR"),
              let inclination = decimal("INCLINATION", "%8.4f"),
              let node = decimal("RA_OF_ASC_NODE", "%8.4f"),
              let eccentricity = decimal("ECCENTRICITY", "%.7f"),
              let perigee = decimal("ARG_OF_PERICENTER", "%8.4f"),
              let anomaly = decimal("MEAN_ANOMALY", "%8.4f"),
              let motion = decimal("MEAN_MOTION", "%11.8f") else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let yyyy = utc.component(.year, from: model.epoch)
        guard (1957...2056).contains(yyyy),
              let start = utc.date(from: DateComponents(year: yyyy, month: 1, day: 1)) else { return nil }
        let epoch = String(format: "%02d%012.8f", yyyy % 100, model.epoch.timeIntervalSince(start) / day + 1)
        let designator = (String(format: "%02d", year % 100) + object.dropFirst(5))
            .padding(toLength: 8, withPad: " ", startingAt: 0)
        let ndot = (dot < 0 ? "-" : " ") + first.suffix(9)
        let one = checksum("1 \(id)\(classification) \(designator) \(epoch) \(ndot) \(ddot) \(bstar) \(type) \(set)")
        let two = checksum("2 \(id) \(inclination) \(node) \(eccentricity.suffix(7)) \(perigee) \(anomaly) \(motion)\(revolutions)")
        guard let check = try? DutySGP4(line1: one, line2: two), check.catalogID == id,
              abs(check.epoch.timeIntervalSince(model.epoch)) < 0.000001 else { return nil }
        return one + "\n" + two
    }
}
