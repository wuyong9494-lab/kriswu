import SwiftUI

@MainActor
struct DutyStudyView: View {
    typealias Library = DutyStudyLibrary
    let owner: String
    let tracks: [DutyGlobe.Track]
    let scope: DutyImagingScope
    let attitude: DutyImagingAttitude?
    let shared: DutyImaging.Sensor?
    let sensors: [String:DutyImaging.Sensor]
    let report: DutyImaging.Report?
    let restore: (DutyStudy,DutyStudy.Recipe) -> Void

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var catalog: Library.Index?
    @State private var current: DutyStudy?
    @State private var data: Data?
    @State private var error: String?
    @State private var saving = false
    @State private var saved = false
    @State private var removing: DutyStudy?
    @State private var generation = UUID()

    private var allowed: Bool { !account.isExternalRestricted && DutyPlannerDrafts.scope(store) == owner }
    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(DS.Palette.warning) }
                if allowed, let catalog {
                    if report != nil {
                        Section("本次计算") {
                            if let current {
                                Text(summary(current))
                                Button { saving = true } label: {
                                    Label(saved ? "已保存在本机" : "保存条件和窗口",systemImage:saved ? "checkmark.circle" : "square.and.arrow.down")
                                }.disabled(saved || data == nil).accessibilityIdentifier("duty.study.save")
                            } else if error == nil { ProgressView("核对轨道采样") }
                        }
                    }
                    Section {
                        if catalog.items.isEmpty {
                            Text("完成计算后，可以在此保存一份快照。").foregroundStyle(.secondary)
                        }
                        ForEach(catalog.items) { item in
                            NavigationLink {
                                DutyStudyDetail(study:item,current:current) {
                                    guard allowed, UIApplication.shared.isProtectedDataAvailable else { dismiss(); return }
                                    let recipe = try item.restore(available:tracks.map(\.name),grid:scope.elevation,axis:attitude)
                                    restore(item,recipe)
                                    dismiss()
                                }
                            } label: {
                                VStack(alignment:.leading,spacing:6) {
                                    Text(item.title).font(.headline)
                                    Text(summary(item)).font(.subheadline)
                                    Text(item.saved.formatted(date:.abbreviated,time:.standard)).font(.caption).foregroundStyle(.secondary)
                                }
                            }.swipeActions(allowsFullSwipe:false) {
                                Button("删除",role:.destructive) { removing = item }
                            }
                        }
                        if catalog.unreadable > 0 { Text("有 \(catalog.unreadable) 份记录无法读取，保留了原文件。") }
                    } header: { Text("本机快照 · \(catalog.items.count) / \(Library.limit)") }
                    footer: { Text("左滑删除。选中一份快照可恢复条件，复算后再打开原快照查看差异。") }
                } else if error == nil { ProgressView("读取本机记录") }
            }.navigationTitle("分析记录").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .privacySensitive()
        .task(id:generation) { await load() }
        .onChange(of:allowed) { if !$0 { dismiss() } }
        .onChange(of:phase) { if $0 == .background { dismiss() } }
        .alert("保存到当前账号的本机空间？",isPresented:$saving) {
            Button("取消",role:.cancel) {}
            Button("保存") {
                guard let data, let current else { return }
                do {
                    try Library.save(data,id:current.id,owner:owner,store:store)
                    saved = true
                    generation = UUID()
                } catch { self.error = error.localizedDescription }
            }
        } message: {
            Text("含目标名称和坐标、卫星标识、载荷配置、文件指纹和几何窗口。受系统文件保护，不备份，不保存原始星历、指向、高程或云量文件。")
        }
        .alert("删除这份本机快照？",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),presenting:removing) { item in
            Button("取消",role:.cancel) {}
            Button("删除",role:.destructive) {
                do {
                    try Library.remove(item.id,owner:owner,store:store)
                    if item.id == current?.id { saved = false }
                    generation = UUID()
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func summary(_ item:DutyStudy) -> String {
        "\(item.orbits.count) 颗 · \(item.targets.count) 个目标 · \(item.windows.count) 个窗口" + (item.incomplete ? " · 覆盖不全" : "")
    }
    private func load() async {
        error = nil
        do {
            let url = try Library.folder(owner:owner,store:store)
            let index = try await Task.detached { try Library.index(url) }.value
            guard !Task.isCancelled, allowed else { return }
            catalog = index
            guard current == nil, let report else { return }
            let action = Task.detached(priority:.userInitiated) { [tracks,points=scope.points,shared,sensors] in
                let study = try DutyStudy(report:report,tracks:tracks,points:points,shared:shared,sensors:sensors,
                                          fingerprint:Library.fingerprint)
                return (study,try JSONEncoder().encode(study))
            }
            let result = try await withTaskCancellationHandler(operation:{ try await action.value },onCancel:{action.cancel()})
            guard !Task.isCancelled, allowed else { return }
            current = result.0
            data = result.1
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

@MainActor
private struct DutyStudyDetail: View {
    let study: DutyStudy
    let current: DutyStudy?
    let restore: () throws -> Void
    @State private var confirming = false
    @State private var message: String?
    @State private var comparison: [DutyWindowChange.Event]?
    @State private var issue: String?
    @State private var limit = 24
    var body: some View {
        List {
            Section(study.title) {
                Text(DutySTK.stamp(study.start)+"\n"+DutySTK.stamp(study.end)+" UTC").monospacedDigit()
                let l = study.limits
                Text(String(format:"左 %.2f° · 右 %.2f° · 俯仰 ±%.2f°",l.left,l.right,l.pitch))
                Text(l.sun == -90 ? "太阳高度不限" : String(format:"太阳高度 ≥ %.2f°",l.sun))
                Text(String(format:"最短 %.3g 秒 · 稳定 %.3g 秒",l.duration,l.settle))
                if let g = l.maxGSD { Text(String(format:"地面采样距离 ≤ %.3g m",g)) }
                if study.incomplete { Label("采样或时段不完整，仅供回看",systemImage:"exclamationmark.triangle") }
                if study.terrain != nil { Label("需原高程网格",systemImage:"mountain.2") }
                if study.attitude != nil { Label("需原指向文件",systemImage:"scope") }
                Button("恢复条件并检查") { confirming = true }.accessibilityIdentifier("duty.study.restore")
                if let message { Text(message).foregroundStyle(DS.Palette.warning) }
            }
            if let current, current.id != study.id {
                if let comparison {
                    DutyEphemerisChangeRows(events:comparison,title:"A 快照 → B 本次计算")
                } else if let issue { Section("与本次计算对比") { Text(issue) } }
                else { ProgressView("对齐轨道与窗口") }
            }
            Section("输入与采样指纹") {
                DisclosureGroup("地面目标 · \(study.targets.count)") {
                    ForEach(study.targets,id:\.name) { target in
                        Text(target.name + String(format:"\n%.6f°, %.6f° · %.1f m",target.latitude,target.longitude,target.altitude*1000))
                    }
                }
                ForEach(study.orbits,id:\.name) { orbit in
                    DisclosureGroup(orbit.name) {
                        Text(orbit.label)
                        if let epoch = orbit.epoch { Text("历元 "+DutySTK.stamp(epoch)+" UTC") }
                        if let frame = orbit.frame { Text(frame) }
                        if let method = orbit.method { Text(method) }
                        if let eop = orbit.orientation { Text(eop) }
                        Text("轨道采样 \(orbit.samples) 条 · SHA-256\n" + orbit.fingerprint)
                            .font(.caption.monospaced()).textSelection(.enabled)
                        if let other = current?.orbits.first(where: { $0.key == orbit.key }) {
                            Text(other.fingerprint == orbit.fingerprint ? "采样未变" : "采样已有变化")
                        }
                    }
                }
            }
            Section("快照窗口 · \(study.windows.count)") {
                ForEach(0..<min(limit,study.windows.count),id:\.self) { i in
                    let w = study.windows[i]
                    VStack(alignment:.leading,spacing:6) {
                        Text(w.track+" · "+w.target).fontWeight(.medium)
                        Text(DutySTK.stamp(w.start)+"\n"+DutySTK.stamp(w.end)+" UTC")
                        if let roll = w.roll {
                            Text(String(format:"中心侧摆 %+.3f°",roll))
                        }
                        if w.clippedStart || w.clippedEnd { Text("边界截断").foregroundStyle(DS.Palette.warning) }
                    }.font(.subheadline.monospacedDigit())
                }
                if study.windows.count > limit { Button("显示更多窗口") { limit += 24 } }
            }
        }
        .navigationTitle("分析快照").navigationBarTitleDisplayMode(.inline)
        .alert("替换当前分析条件？",isPresented:$confirming) {
            Button("取消",role:.cancel) {}
            Button("恢复") { do { try restore() } catch { message = error.localizedDescription } }
        } message: { Text("使用当前已加载的轨道。未保存的条件和结果将被替换，请核对后手动计算。") }
        .task(id:current?.id) {
            guard let current, current.id != study.id else { return }
            let task = Task.detached(priority:.userInitiated) { [study] in try study.changes(to:current) }
            do {
                comparison = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{task.cancel()})
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}
