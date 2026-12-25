import Foundation

/// High-frequency progress state store isolated from `WuMindShortDramaStore`
/// so 1-second render polling updates only progress badges instead of re-rendering the entire timeline.
@MainActor
final class WuMindDramaProgressStore: ObservableObject {
    static let shared = WuMindDramaProgressStore()

    @Published var activeShotProgressByID: [UUID: AIVideoTool.ProgressUpdate] = [:]
    @Published var activeShotProgress: AIVideoTool.ProgressUpdate?
    @Published var batchProgressText: String = ""
    @Published var storyboardStatus: String = ""
    @Published var exportStatus: String = ""
    @Published var keyframeBatchProgressText: String = ""

    private init() {}

    func updateShotProgress(_ update: AIVideoTool.ProgressUpdate?, for shotID: UUID) {
        if let update {
            activeShotProgressByID[shotID] = update
        } else {
            activeShotProgressByID.removeValue(forKey: shotID)
        }
    }

    func clearAllShots() {
        activeShotProgressByID.removeAll()
        activeShotProgress = nil
        batchProgressText = ""
    }
}
