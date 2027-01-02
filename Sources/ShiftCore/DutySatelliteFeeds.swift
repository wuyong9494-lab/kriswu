import Foundation

extension DutySatelliteCatalog {
    /// CelesTrak GP is a compact OMM dialect. Earth, TEME, UTC and SGP4
    /// can be omitted there. Do not guess when a supplied frame differs.
    static func parseGP(_ lines: [Substring], publicOnly: Bool, received: Date) throws -> Snapshot {
        let mandatory: Set<String> = ["OBJECT_NAME", "NORAD_CAT_ID", "EPOCH", "MEAN_MOTION",
            "ECCENTRICITY", "INCLINATION", "RA_OF_ASC_NODE", "ARG_OF_PERICENTER", "MEAN_ANOMALY", "BSTAR"]
        guard let header = lines.first, let keys = cells(header),
              keys.count <= 48, Set(keys).count == keys.count, mandatory.isSubset(of: keys) else {
            throw Issue.invalid
        }
        var utc = DutyGlobeCSV.UTCParser()
        var byID = [String: Entry]()
        var rejected = 0
        for line in lines.dropFirst() {
            try Task.checkCancellation()
            guard let values = cells(line), values.count == keys.count else { rejected += 1; continue }
            let row = Dictionary(uniqueKeysWithValues: zip(keys, values))
            func number(_ key: String) -> Double? {
                guard let field = row[key], field.utf8.allSatisfy({ "0123456789eE+-.".utf8.contains($0) }),
                      let value = Double(field), value.isFinite else { return nil }
                return value
            }
            guard let name = row["OBJECT_NAME"], !name.isEmpty, name.count <= 64,
                  !publicOnly || publicName(name), let id = row["NORAD_CAT_ID"],
                  row["CENTER_NAME", default: "EARTH"] == "EARTH", row["REF_FRAME", default: "TEME"] == "TEME",
                  row["TIME_SYSTEM", default: "UTC"] == "UTC", row["MEAN_ELEMENT_THEORY", default: "SGP4"] == "SGP4",
                  ["0", "2"].contains(row["EPHEMERIS_TYPE", default: "0"]),
                  let stamp = row["EPOCH"], let epoch = gpEpoch(stamp, utc: &utc),
                  let motion = number("MEAN_MOTION"), let e = number("ECCENTRICITY"),
                  let inclination = number("INCLINATION"), let node = number("RA_OF_ASC_NODE"),
                  let perigee = number("ARG_OF_PERICENTER"), let anomaly = number("MEAN_ANOMALY"),
                  let bstar = number("BSTAR"),
                  let model = try? DutySGP4(ommID: id, epoch: epoch, bstar: bstar, inclination: inclination,
                                            node: node, eccentricity: e, perigee: perigee,
                                            anomaly: anomaly, meanMotion: motion) else {
                rejected += 1
                continue
            }
            let entry = Entry(name: name, original: String(header) + "\n" + line, format: "OMM CSV",
                              model: model, convertedTLE: legacyTLE(row, model: model),
                              internationalID: validInternationalID(row["OBJECT_ID"]))
            if let previous = byID[entry.id], previous.epoch >= entry.epoch { continue }
            byID[entry.id] = entry
        }
        return try snapshot(byID, rejected: rejected, received: received)
    }

    private static func gpEpoch(_ stamp: String, utc: inout DutyGlobeCSV.UTCParser) -> Date? {
        let value = stamp.hasSuffix("Z") ? stamp.dropLast() : stamp[...]
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = parts.first, whole.utf8.count == 19,
              let date = utc.date(whole + "Z") else { return nil }
        if parts.count == 1 { return date }
        guard parts.count == 2, (1...9).contains(parts[1].utf8.count),
              parts[1].utf8.allSatisfy({ (48...57).contains($0) }), let digits = Double(parts[1]) else { return nil }
        return date.addingTimeInterval(digits / pow(10, Double(parts[1].utf8.count)))
    }

    /// One record per line, permitting quoted names containing commas and "" escapes.
    /// A malformed field must not shift a numeric column.
    private static func cells(_ line: Substring) -> [String]? {
        guard line.utf8.count <= 2048, line.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        var list = [String]()
        var field = ""
        var quoted = false
        var closed = false
        for ch in line {
            if quoted {
                if ch == "\"" { quoted = false; closed = true }
                else { field.append(ch) }
            } else if ch == "," {
                list.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
                closed = false
            } else if ch == "\"" {
                if closed { field.append(ch) }
                else if !field.isEmpty { return nil }
                quoted = true
                closed = false
            } else if closed {
                if ch != " " { return nil }
            } else { field.append(ch) }
        }
        guard !quoted else { return nil }
        list.append(field.trimmingCharacters(in: .whitespaces))
        return list
    }

    /// SatNOGS DB (CC BY-SA 4.0). Its public API accepts numeric single-object
    /// queries only. Never transmit a selection. Discard unrelated rows on device.
    static func satNOGSText(_ bytes: Data) throws -> Data {
        guard bytes.count <= Origin.satNOGS.responseLimit else { throw Issue.oversize }
        struct Row: Decodable {
            let tle0, tle1, tle2: String?
            let norad_cat_id: Int?
        }
        guard let records = try? JSONDecoder().decode([Row].self, from: bytes) else { throw Issue.invalid }
        var text = ""
        for record in records {
            try Task.checkCancellation()
            guard let title = record.tle0, title.utf8.count <= 128 else { continue }
            let name = String(title.dropFirst(title.hasPrefix("0 ") ? 2 : 0)).trimmingCharacters(in: .whitespaces)
            guard publicName(name) else { continue }
            guard name.rangeOfCharacter(from: .controlCharacters) == nil,
                  let one = record.tle1, let two = record.tle2,
                  one.utf8.count == 69, two.utf8.count == 69, let id = record.norad_cat_id,
                  let number = Int(one.dropFirst(2).prefix(5)), id == number,
                  one.rangeOfCharacter(from: .controlCharacters) == nil,
                  two.rangeOfCharacter(from: .controlCharacters) == nil else { throw Issue.invalid }
            text += name + "\n" + one + "\n" + two + "\n"
        }
        guard !text.isEmpty else { throw Issue.invalid }
        return Data(text.utf8)
    }
}
