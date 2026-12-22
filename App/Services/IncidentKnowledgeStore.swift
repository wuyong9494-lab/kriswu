import UIKit

/// 本机值班故障速记与知识库存储（单独存于 Application Support/incidents.json + IncidentPhotos/）。
@MainActor
final class IncidentKnowledgeStore: ObservableObject {
    static let shared = IncidentKnowledgeStore()

    @Published private(set) var incidents: [DutyIncident] = []
    private var blocked = false

    private static let fileURL: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("incidents.json")
    }()

    private static let photosDir: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IncidentPhotos", isDirectory: true)
    }()

    private init() {
        load()
    }

    var openIncidents: [DutyIncident] {
        incidents.filter { $0.status == .open }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func reloadIfNeeded() {
        if blocked || incidents.isEmpty {
            load()
        }
    }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.fileURL.path) else {
            incidents = []
            blocked = false
            return
        }
        guard let data = try? Data(contentsOf: Self.fileURL) else {
            blocked = true
            return
        }
        incidents = (try? JSONDecoder().decode([DutyIncident].self, from: data)) ?? []
        blocked = false
    }

    private func persist() {
        guard !AppStore.isDemo, !blocked else { return }
        let snapshot = incidents
        StateWriter.shared.write(to: Self.fileURL) {
            try? JSONEncoder().encode(snapshot)
        }
    }

    func add(_ incident: DutyIncident) {
        var copy = incident
        copy.updatedAt = Date()
        incidents.insert(copy, at: 0)
        persist()
    }

    func update(_ incident: DutyIncident) {
        guard let idx = incidents.firstIndex(where: { $0.id == incident.id }) else {
            add(incident)
            return
        }
        let oldPhoto = incidents[idx].photoFileName
        var copy = incident
        copy.updatedAt = Date()
        incidents[idx] = copy
        incidents.sort { $0.updatedAt > $1.updatedAt }
        if let oldPhoto, oldPhoto != copy.photoFileName {
            removePhotoFileIfUnused(oldPhoto)
        }
        persist()
    }

    func toggleStatus(id: UUID) {
        guard let idx = incidents.firstIndex(where: { $0.id == id }) else { return }
        incidents[idx].status = incidents[idx].status == .open ? .resolved : .open
        incidents[idx].updatedAt = Date()
        incidents.sort { $0.updatedAt > $1.updatedAt }
        persist()
    }

    func delete(id: UUID) {
        guard let idx = incidents.firstIndex(where: { $0.id == id }) else { return }
        let removed = incidents.remove(at: idx)
        if let photo = removed.photoFileName {
            removePhotoFileIfUnused(photo)
        }
        persist()
    }

    func savePhoto(_ image: UIImage) -> String? {
        guard !AppStore.isDemo, let data = image.jpegData(compressionQuality: 0.78) else { return nil }
        do {
            try FileManager.default.createDirectory(at: Self.photosDir, withIntermediateDirectories: true)
            let name = "\(UUID().uuidString).jpg"
            let url = Self.photosDir.appendingPathComponent(name)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return name
        } catch {
            return nil
        }
    }

    func loadPhoto(_ fileName: String) -> UIImage? {
        let url = Self.photosDir.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func removePhotoFileIfUnused(_ fileName: String) {
        guard !incidents.contains(where: { $0.photoFileName == fileName }) else { return }
        let url = Self.photosDir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
    }
}
