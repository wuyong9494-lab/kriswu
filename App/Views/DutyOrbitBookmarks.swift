import SwiftUI
import CryptoKit

/// Only stable references are kept. Never save coordinates, ephemerides, names or online search terms.
@MainActor
final class DutyOrbitBookmarks: ObservableObject {
    @Published private var values = Set<String>()
    private let owner: String?
    private let url: URL?
    private var stationCache = [String: String]()
    var enabled: Bool { url != nil }
    var hasPlaces: Bool { values.contains { $0.hasPrefix("place.") } }

    init(owner: String?) {
        self.owner = owner
        guard let owner, let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            url = nil
            return
        }
        let file = folder.appendingPathComponent("dutyOrbitPins-" + owner + ".json")
        url = file
        if let data = try? Data(contentsOf: file), data.count <= 65536,
           let saved = try? JSONDecoder().decode(Set<String>.self, from: data) {
            values = saved
        }
    }
    func contains(_ key: String) -> Bool { values.contains(key) }
    func stationID(_ name: String) -> String {
        if let cached = stationCache[name] { return cached }
        let key = "site." + SHA256.hash(data: Data(((owner ?? "") + name).utf8)).map { String(format: "%02x", $0) }.joined()
        stationCache[name] = key
        return key
    }
    func sorted(_ contacts: [DutyGlobeFrame.Contact]) -> [DutyGlobeFrame.Contact] {
        guard values.contains(where: { $0.hasPrefix("site.") }) else { return contacts }
        return contacts.sorted { contains(stationID($0.id)) && !contains(stationID($1.id)) }
    }
    func toggle(_ key: String, store: AppStore) {
        guard var url, owner == DutyPlannerDrafts.scope(store), UIApplication.shared.isProtectedDataAvailable else { return }
        var next = values
        if !next.insert(key).inserted { next.remove(key) }
        guard next.count <= 500 else {
            ToastCenter.shared.show("收藏已达 500 项，请先移除其他收藏。", style: .warning)
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: url, options: [.atomic, .completeFileProtection])
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try url.setResourceValues(options)
            values = next
        } catch {
            ToastCenter.shared.show("无法保存本机收藏", style: .warning)
        }
    }
}

struct DutyOrbitStar: View {
    let id: String
    let name: String
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var bookmarks: DutyOrbitBookmarks

    var body: some View {
        if bookmarks.enabled {
            Button { bookmarks.toggle(id, store: store) } label: {
                Image(systemName: bookmarks.contains(id) ? "star.fill" : "star")
                    .foregroundStyle(bookmarks.contains(id) ? DS.Palette.warning : DS.Palette.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel((bookmarks.contains(id) ? "取消收藏 " : "收藏 ") + name)
        }
    }
}

extension DutyOrbitBookmarks {
    func orbitKey(_ name: String, publicCatalog: Bool) -> String {
        if publicCatalog, let tail = name.split(separator: " ").last, tail.allSatisfy(\.isNumber) {
            return "norad." + tail
        }
        return "orbit." + stationID(name).dropFirst(5)
    }

    private var groupFile: URL? {
        url?.deletingPathExtension().appendingPathExtension("groups.json")
    }

    func groups(_ store: AppStore) -> [String: Set<String>] {
        guard let file = groupFile, owner == DutyPlannerDrafts.scope(store),
              UIApplication.shared.isProtectedDataAvailable, let data = try? Data(contentsOf: file),
              data.count <= 512_000 else { return [:] }
        return (try? JSONDecoder().decode([String: Set<String>].self, from: data)) ?? [:]
    }

    func writeGroup(slot: String, keys: Set<String>?, store: AppStore) -> Bool {
        guard var file = groupFile, owner == DutyPlannerDrafts.scope(store),
              UIApplication.shared.isProtectedDataAvailable else { return false }
        var next = groups(store)
        if next.isEmpty && FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file), data.count <= 512_000,
                  (try? JSONDecoder().decode([String: Set<String>].self, from: data)) != nil else { return false }
        }
        next[slot] = keys
        do {
            let encoded = try JSONEncoder().encode(next)
            guard encoded.count <= 512_000 else { return false }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded.write(to: file, options: [.atomic, .completeFileProtection])
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try file.setResourceValues(options)
            return true
        } catch { return false }
    }
}
