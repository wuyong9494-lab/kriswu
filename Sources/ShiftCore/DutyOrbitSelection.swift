import Foundation

/// Track identifiers are unique within one validated dataset. No saved slot may
/// silently substitute a different spacecraft after a catalog change.
struct DutyOrbitSelection: Sendable, Equatable {
    var display: Set<String>
    var analysis: Set<String>
    var focus: String
    var labels = true
    var trails = true

    init(ids: [String], focus: String) {
        let known = Set(ids)
        self.focus = known.contains(focus) ? focus : (ids.first ?? "")
        display = known
        analysis = known
    }

    var valid: Bool { !display.isEmpty && !analysis.isEmpty && display.contains(focus) }

    mutating func track(_ id: String) {
        guard !id.isEmpty else { return }
        focus = id
        display.insert(id)
    }

    mutating func show(_ ids: Set<String>, ordered: [String]) {
        display = ids.intersection(ordered)
        if !display.contains(focus) { focus = ordered.first(where: display.contains) ?? "" }
    }

    enum Group: String, CaseIterable, Identifiable {
        case all = "全部", selected = "已选", gaofen = "高分", kuanfu = "宽幅", favorite = "收藏"
        var id: Self { self }

        func includes(_ name: String, selected: Set<String>, favorite: Bool) -> Bool {
            let text = name.uppercased()
            switch self {
            case .all: return true
            case .selected: return selected.contains(name)
            case .gaofen: return text.contains("GAOFEN") || text.contains("高分") || text.contains("GF")
            case .kuanfu: return text.contains("KUANFU") || text.contains("宽幅") || text.contains("KF")
            case .favorite: return favorite
            }
        }
    }

    /// Restore only a full match. A partially loaded group would silently change a calculation.
    mutating func restore(_ keys: Set<String>, index: [String: String], ordered: [String], computing: Bool) -> Bool {
        let matches = Set(keys.compactMap { index[$0] }).intersection(ordered)
        guard !keys.isEmpty, matches.count == keys.count else { return false }
        if computing { analysis = matches } else { show(matches, ordered: ordered) }
        return true
    }
}
