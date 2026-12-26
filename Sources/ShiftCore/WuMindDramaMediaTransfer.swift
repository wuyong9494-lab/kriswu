import Foundation

/// Copy only the selected local media. Requests and prior charges remain with the source shot.
public enum WuMindDramaMediaTransfer {
    public enum Failure: LocalizedError {
        case invalidMedia, emptyProject, invalidTimeline

        public var errorDescription: String? {
            switch self {
            case .invalidMedia: return "找不到可用的本地视频。请先在原剧集恢复镜头。"
            case .emptyProject: return "请先添加至少一个镜头。"
            case .invalidTimeline: return "剪辑时间无效，请检查镜头时长和裁切范围。"
            }
        }
    }

    private static func source(_ name: String, in folder: URL) throws -> URL {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              name != ".", name != ".." else { throw Failure.invalidMedia }
        let url = folder.appendingPathComponent(name)
        guard let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              (attributes.fileSize ?? 0) > 0 else { throw Failure.invalidMedia }
        return url
    }

    private static func suffix(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        return ["mp4", "m4v", "mov", "webm"].contains(ext) ? ext : "mp4"
    }

    public static func clone(_ shot: WuMindDramaShot, from sourceFolder: URL, into destination: URL) throws -> WuMindDramaShot {
        var copy = shot
        copy.id = UUID()
        copy.isLocked = false
        copy.clearPendingVideo()
        copy.qaReport = nil
        copy.localizedTracks.removeAll()
        copy.activeTakeID = nil
        copy.takes = []
        guard var take = shot.activeTake else { return copy }
        let url = try source(take.videoFilename, in: sourceFolder)
        take.id = UUID()
        take.takeNumber = 1
        take.videoFilename = "reused_\(take.id.uuidString).\(suffix(for: url))"
        take.originalVideoFilename = nil
        take.previousSound = nil
        take.gatewayJobID = nil
        take.upstreamRoute = nil
        take.billedSeconds = 0
        take.actualCostYuan = 0
        take.estimatedCostYuan = 0
        let target = destination.appendingPathComponent(take.videoFilename)
        do {
            try FileManager.default.copyItem(at: url, to: target)
            _ = try source(take.videoFilename, in: destination)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        copy.takes = [take]
        copy.activeTakeID = take.id
        return copy
    }

    /// The caller owns the returned temporary folder. A failed export never leaves a partial package.
    public static func stage(_ project: WuMindShortDramaProject, media: URL, temporary: URL) throws -> URL {
        guard !project.shots.isEmpty else { throw Failure.emptyProject }
        let dir = temporary.appendingPathComponent("YongNLE_\(UUID().uuidString)", isDirectory: true)
        let clips = dir.appendingPathComponent("media", isDirectory: true)
        let manager = FileManager.default
        var edited = project
        var names: [String: String] = [:]
        do {
            try manager.createDirectory(at: clips, withIntermediateDirectories: true)
            for (idx, shot) in project.shots.enumerated() {
                try Task.checkCancellation()
                guard shot.effectiveClipDuration.isFinite, shot.effectiveClipDuration < 86400,
                      shot.trimStartSeconds.isFinite, shot.trimEndSeconds.isFinite else { throw Failure.invalidTimeline }
                guard var take = shot.activeTake else { continue } // A storyboard-only shot is an explicit gap.
                let name = take.videoFilename
                if let saved = names[name] {
                    take.videoFilename = saved
                } else {
                    let url = try source(name, in: media)
                    let safeName = "shot_\(idx + 1).\(suffix(for: url))"
                    try manager.copyItem(at: url, to: clips.appendingPathComponent(safeName))
                    names[name] = safeName
                    take.videoFilename = safeName
                }
                edited.shots[idx].takes = [take]
                edited.shots[idx].activeTakeID = take.id
            }
            let manifest = WuMindProductionIntelligence.exportUniversalTimelineJSON(project: edited)
            guard manifest != "{}" else { throw Failure.invalidTimeline }
            let xml = WuMindProductionIntelligence.exportFCPXML(project: edited)
            for (name, text) in [("project.fcpxml", xml), ("timeline_manifest.json", manifest), ("subtitles.srt", subtitles(edited))] {
                try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            return dir
        } catch {
            try? manager.removeItem(at: dir)
            throw error
        }
    }

    private static func subtitles(_ project: WuMindShortDramaProject) -> String {
        guard project.globalSubtitlesEnabled else { return "" }
        func time(_ seconds: Double) -> String {
            let ms = Int((seconds * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
        }
        var cursor = 0.0
        var cues: [String] = []
        for shot in project.shots {
            let end = cursor + shot.effectiveExportDuration
            let text = shot.subtitleText.trimmingCharacters(in: .whitespacesAndNewlines)
            if shot.subtitleEnabled && !text.isEmpty {
                cues.append("\(cues.count + 1)\n\(time(cursor)) --> \(time(end))\n\(text)\n")
            }
            cursor = end
        }
        return cues.joined(separator: "\n")
    }
}
