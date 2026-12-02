import SwiftUI

/// "数据与诊断 › 本机存储" — shows re-creatable cache usage and lets the user reclaim it.
///
/// Only system caches (`Library/Caches`), stale temporary files and the in-memory thumbnail
/// cache are cleared. Conversations, projects, works, drafts and unsynced media are never touched.
struct WuMindStorageCacheSection: View {
    @State private var reclaimableBytes: Int64?
    @State private var isWorking = false
    @State private var lastFreedBytes: Int64?

    private static var cacheDirectories: [URL] {
        let fm = FileManager.default
        var dirs = fm.urls(for: .cachesDirectory, in: .userDomainMask)
        dirs.append(fm.temporaryDirectory)
        return dirs
    }

    var body: some View {
        Section {
            HStack {
                Label("可清理缓存", systemImage: "internaldrive")
                Spacer()
                if let reclaimableBytes {
                    Text(WuMindStorageGovernance.formattedBytes(reclaimableBytes))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .accessibilityElement(children: .combine)

            Button {
                Task { await purge() }
            } label: {
                Label(isWorking ? "正在清理…" : "清理本地缓存", systemImage: "trash")
            }
            .disabled(isWorking || (reclaimableBytes ?? 0) == 0)

            if let lastFreedBytes {
                Text("已释放 \(WuMindStorageGovernance.formattedBytes(lastFreedBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("本机存储")
        } footer: {
            Text("只清理可重新下载或重新生成的缓存与临时文件；对话、项目、作品与未同步的素材不会被删除。搜索索引、3D 资源包和已同步到云端的作品素材不会计入 iCloud 备份。")
        }
        .task { await refresh() }
    }

    private func refresh() async {
        let dirs = Self.cacheDirectories
        let bytes = await Task.detached(priority: .utility) {
            WuMindStorageGovernance.reclaimableBytes(in: dirs)
        }.value
        reclaimableBytes = bytes
    }

    private func purge() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        WuMindThumbnailCache.shared.clear()
        URLCache.shared.removeAllCachedResponses()
        let dirs = Self.cacheDirectories
        // Keep entries touched in the last 10 minutes so in-flight downloads / exports never break.
        let freed = await Task.detached(priority: .utility) {
            WuMindStorageGovernance.purgeContents(of: dirs, minimumAge: 600)
        }.value
        lastFreedBytes = freed
        await refresh()
    }
}
