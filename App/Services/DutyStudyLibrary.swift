import Foundation
import CryptoKit
import UIKit

enum DutyStudyLibrary {
    typealias Issue = DutyImaging.Issue
    static let capacity = 16 * 1024 * 1024
    static let limit = 24

    /// Hash only the supplied sampling grid. This is explicitly not a claim
    /// about two propagation functions being identical between samples.
    static func fingerprint(_ track:DutyGlobe.Track) throws -> String {
        var hash = SHA256()
        var block = Data()
        func append(_ bits: UInt64) {
            var value = bits.littleEndian
            withUnsafeBytes(of:&value) { block.append(contentsOf:$0) }
        }
        for (i,s) in track.samples.enumerated() {
            if i.isMultiple(of:128) {
                try Task.checkCancellation()
                hash.update(data:block)
                block.removeAll(keepingCapacity:true)
            }
            append(s.date.timeIntervalSinceReferenceDate.bitPattern)
            append(s.point.latitude.bitPattern)
            append(s.point.longitude.bitPattern)
            append(s.point.altitude.bitPattern)
            if let state = s.state {
                append(1)
                append(UInt64(bitPattern:Int64(state.segment)))
                for v in [state.position,state.velocity] {
                    append(v.x.bitPattern)
                    append(v.y.bitPattern)
                    append(v.z.bitPattern)
                }
            } else { append(0) }
        }
        hash.update(data:block)
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }

    @MainActor static func folder(owner:String,store:AppStore) throws -> URL {
        guard UIApplication.shared.isProtectedDataAvailable, owner == DutyPlannerDrafts.scope(store) else {
            throw Issue("设备已锁定或当前身份已变化，请重新打开分析记录。")
        }
        let fm = FileManager.default
        var url = try fm.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("DutyStudies",isDirectory:true).appendingPathComponent(owner,isDirectory:true)
        try fm.createDirectory(at:url,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }
    static func files(_ url: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:[.fileSizeKey],
                                                     options:[.skipsHiddenFiles]).filter { $0.pathExtension == "json" }
    }
    static func bytes(_ file:URL) throws -> Int {
        try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? capacity + 1
    }

    struct Index: Sendable {
        var items = [DutyStudy]()
        var unreadable = 0
        var size = 0
    }
    static func index(_ url:URL) throws -> Index {
        var result = Index()
        for file in try files(url) {
            try Task.checkCancellation()
            do {
                let size = try bytes(file)
                guard size <= capacity-result.size, result.items.count < limit else { throw Issue("超限") }
                result.size += size
                let item = try JSONDecoder().decode(DutyStudy.self,from:Data(contentsOf:file))
                guard file.lastPathComponent == item.id.uuidString+".json" else { throw Issue("编号不一致") }
                try item.validate()
                result.items.append(item)
            } catch { result.unreadable += 1 }
        }
        result.items.sort { $0.saved > $1.saved }
        return result
    }

    @MainActor static func save(_ data:Data, id:UUID, owner:String,store:AppStore) throws {
        let url = try folder(owner:owner,store:store)
        let stored = try files(url)
        var remaining = capacity
        for file in stored { remaining -= min(remaining,try bytes(file)) }
        guard stored.count < limit, remaining >= data.count else {
            throw Issue("本机分析记录上限为 24 份、共 16 MB。请先删除不需要的快照或缩短计算时段。")
        }
        let file = url.appendingPathComponent(id.uuidString+".json")
        guard !FileManager.default.fileExists(atPath:file.path) else { throw Issue("该快照已保存。") }
        try data.write(to:file,options:[.atomic,.completeFileProtection])
    }
    @MainActor static func remove(_ id:UUID, owner:String,store:AppStore) throws {
        let url = try folder(owner:owner,store:store)
        try FileManager.default.removeItem(at:url.appendingPathComponent(id.uuidString+".json"))
    }
}
