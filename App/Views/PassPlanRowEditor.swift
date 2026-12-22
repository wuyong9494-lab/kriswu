import SwiftUI
import UIKit

/// 改一条（自动定位本条原图并逐项裁剪对照，支持一键「已核对」或修改后「保存修改」）
struct PassPlanRowEditor: View {
    private struct ZoomedFieldCrop: Identifiable {
        let id = UUID()
        let title: String
        let image: UIImage
    }

    @State private var row: PassPlanRow
    @State private var emergencyConfirmed = false
    @State private var loadedSourcePage: UIImage?
    @State private var visualEvidence: PassPlanRowVisualEvidence?
    @State private var locatingEvidence = false
    @State private var showingFullPagePreview = false
    @State private var zoomedCrop: ZoomedFieldCrop?
    private let sourceID: UUID
    private let layout: PassPlan.Layout?
    private let rules: [PassPlan.OperatorRule]
    private let sourceImage: UIImage?
    private let sourceHeader: UIImage?
    private let sourcePageData: Data?
    private let sourcePages: [Data]
    private let sourcePageCacheKey: String
    private let sendsOriginal: Bool
    private let sortedRuleNames: [String]
    private let canBatchRoute: Bool
    private let onBatchRoute: ((String) -> Void)?
    private let originalRow: PassPlanRow
    private let originalStatus: String
    private let originalTestStatusDetected: Bool?
    let isNew: Bool
    let reviewProgress: (current: Int, total: Int)?
    var onConfirmAndNext: ((PassPlanRow) -> Void)?
    var onDone: (PassPlanRow?) -> Void
    @Environment(\.dismiss) private var dismiss

    init(sourceID: UUID = UUID(), row: PassPlanRow, layout: PassPlan.Layout?, rules: [PassPlan.OperatorRule] = [], isNew: Bool,
         sourceImage: UIImage? = nil, sourceHeader: UIImage? = nil,
         sourcePageData: Data? = nil, sourcePages: [Data] = [], sourcePageCacheKey: String = "",
         sendsOriginal: Bool = false,
         sortedRuleNames: [String] = [],
         canBatchRoute: Bool = false,
         onBatchRoute: ((String) -> Void)? = nil,
         reviewProgress: (current: Int, total: Int)? = nil,
         onConfirmAndNext: ((PassPlanRow) -> Void)? = nil,
         onDone: @escaping (PassPlanRow?) -> Void) {
        var r = row
        if let layout, r.cells.count < layout.slots.count {
            r.cells += Array(repeating: "", count: layout.slots.count - r.cells.count)
        }
        _row = State(initialValue: r)
        self.sourceID = sourceID
        self.layout = layout
        self.rules = rules
        self.sourceImage = sourceImage
        self.sourceHeader = sourceHeader
        self.sourcePageData = sourcePageData
        self.sourcePages = !sourcePages.isEmpty ? sourcePages : (sourcePageData.map { [$0] } ?? [])
        self.sourcePageCacheKey = sourcePageCacheKey
        self.sendsOriginal = sendsOriginal
        self.sortedRuleNames = sortedRuleNames
        self.canBatchRoute = canBatchRoute
        self.onBatchRoute = onBatchRoute
        self.originalRow = r
        self.originalStatus = row.status
        self.originalTestStatusDetected = row.testStatusDetected
        self.isNew = isNew
        self.reviewProgress = reviewProgress
        self.onConfirmAndNext = onConfirmAndNext
        self.onDone = onDone
    }

    private var otherColumns: [Int] {
        guard let layout else { return [] }
        return layout.slots.indices.filter { layout.slots[$0].column == nil && $0 != layout.emergencyIndex }
    }

    private var statusBinding: Binding<String> {
        Binding(get: { row.status }, set: { value in
            row.status = value
            let same = value.filter { !$0.isWhitespace }.lowercased() == originalStatus.filter { !$0.isWhitespace }.lowercased()
            row.testStatusDetected = same ? originalTestStatusDetected : nil
        })
    }

    private var emergencySelection: Binding<Int> {
        Binding(get: {
            if emergencyNeedsChoice { return -1 }
            if let value = PassPlan.emergency(row, layout: layout) { return value ? 1 : 0 }
            return layout?.emergencyIndex == nil ? 0 : -1
        }, set: { choice in
            emergencyConfirmed = choice >= 0
            row.emergencyBadge = choice < 0 ? nil : choice == 1
            if let index = layout?.emergencyIndex, row.cells.indices.contains(index) {
                row.cells[index] = choice < 0 ? "" : (choice == 1 ? "是" : "不是")
            }
        })
    }

    private var emergencyNeedsChoice: Bool {
        if emergencyConfirmed { return false }
        return (layout?.emergencyIndex != nil && PassPlan.emergency(row, layout: layout) == nil)
            || row.recognitionIssues?.contains(where: { $0.contains("应急") }) == true
    }

    private var editedTextManually: Bool {
        row.orbit != originalRow.orbit || row.satelliteID != originalRow.satelliteID || row.satellite != originalRow.satellite
            || row.start != originalRow.start || row.end != originalRow.end || row.info != originalRow.info
            || row.station != originalRow.station || row.cells != originalRow.cells
    }

    private var canConfirmRow: Bool {
        !row.station.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(row.satellite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 && row.satelliteID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !emergencyNeedsChoice
    }

    private var deliveryFormat: PassPlan.DeliveryFormat {
        (sendsOriginal && !editedTextManually) ? .originalImage : .recognizedContent
    }

    private var evidenceTaskKey: String {
        "\(sourceID.uuidString)-\(originalRow.start)-\(originalRow.station)-\(originalRow.orbit)-\(sourcePages.count)"
    }

    private var activePageIndex: Int {
        if let located = visualEvidence?.pageIndex, sourcePages.indices.contains(located) {
            return located
        }
        if let regionPage = row.region?.page, sourcePages.indices.contains(regionPage) {
            return regionPage
        }
        return 0
    }

    private var activePageData: Data? {
        sourcePages.indices.contains(activePageIndex) ? sourcePages[activePageIndex] : sourcePageData
    }

    private var activePageCacheKey: String {
        guard let data = activePageData else { return sourcePageCacheKey }
        return "passplan-page-\(sourceID.uuidString)-\(activePageIndex)-\(data.count)"
    }

    private func crop(for key: PassPlanFieldLocator.FieldKey) -> UIImage? {
        visualEvidence?.fieldCrops[key]
    }

    private func fieldHasIssue(_ keywords: [String], in issues: [String]) -> Bool {
        issues.contains { issue in
            keywords.contains { issue.contains($0) }
        }
    }

    private func commitConfirmedRow(advance: Bool = false) {
        row.start = PassPlan.normalizedTime(row.start)
        row.end = PassPlan.normalizedTime(row.end)
        row = PassPlan.confirmedDeliveryReview(row, format: .recognizedContent)
        if advance, let onConfirmAndNext {
            onConfirmAndNext(row)
        } else {
            onDone(row)
            dismiss()
        }
    }

    @ViewBuilder
    private func fieldCropBar(title: String, crop: UIImage, highlighted: Bool) -> some View {
        Button {
            Haptics.tap()
            zoomedCrop = ZoomedFieldCrop(title: title, image: crop)
        } label: {
            HStack(spacing: 6) {
                Text("原图")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(highlighted ? DS.Palette.warning : DS.Palette.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (highlighted ? DS.Palette.warning : DS.Palette.accent).opacity(0.14),
                        in: Capsule()
                    )
                Image(uiImage: crop)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 40, alignment: .leading)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2)
                    .foregroundStyle(Color.black.opacity(0.45))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(highlighted ? DS.Palette.warning : Color.black.opacity(0.12),
                                  lineWidth: highlighted ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)对应的原图切片，点按放大查看")
    }

    private func labeledField(_ title: String, placeholder: String, text: Binding<String>,
                              keyboard: UIKeyboardType = .default,
                              crop: UIImage? = nil,
                              highlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let crop {
                fieldCropBar(title: title, crop: crop, highlighted: highlighted)
            }
            HStack(spacing: DS.Space.s) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(highlighted ? DS.Palette.warning : .secondary)
                    .frame(width: 72, alignment: .leading)
                TextField(placeholder, text: text)
                    .keyboardType(keyboard)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.vertical, crop == nil ? 0 : 2)
    }

    private func applyStationPrefix(for rule: PassPlan.OperatorRule) {
        let prefix = rule.prefixes.first ?? rule.name
        guard !prefix.isEmpty else { return }
        if let dash = row.station.firstIndex(of: "-") {
            let suffix = row.station[dash...]
            row.station = prefix + suffix
        } else if row.station.isEmpty {
            row.station = "\(prefix)-"
        } else {
            row.station = "\(prefix)-\(row.station)"
        }
    }

    private func sendingRulesSection(issues: [String]) -> some View {
        Section {
            if let emCrop = crop(for: .emergency) {
                fieldCropBar(title: "计划类型/应急", crop: emCrop, highlighted: emergencyNeedsChoice || fieldHasIssue(["应急"], in: issues))
            }
            Picker("计划类型", selection: emergencySelection) {
                if emergencyNeedsChoice { Text("待核对").tag(-1) }
                Text("普通计划").tag(0)
                Text("应急计划").tag(1)
            }
            .pickerStyle(.segmented)

            if emergencyNeedsChoice {
                Text("请对照原图选择「普通计划」或「应急计划」。")
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.warning)
            }
            if PassPlan.isExcludedFromSending(row) {
                Label("当前状态为 test：自动排除，不发送给任何一家", systemImage: "nosign")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if row.testStatusDetected == true, row.status.filter({ !$0.isWhitespace }).lowercased() != "test" {
                    Button("已核对原图，状态不是 test") { row.testStatusDetected = nil }
                }
            }
        } header: {
            Text("计划类型与发送规则")
        }
    }

    var body: some View {
        let issues = PassPlan.deliveryProblems(row, format: deliveryFormat, rules: rules, layout: layout)
        let rowStrip = visualEvidence?.rowStrip ?? sourceImage
        Form {
            if let p = reviewProgress {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "checklist.checked")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DS.Palette.accent)
                        Text("连续核对模式")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("第 \(p.current) / \(p.total) 条")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(DS.Palette.accentSoft, in: Capsule())
                            .foregroundStyle(DS.Palette.accent)
                    }
                }
            }
            if let rowStrip {
                Section {
                    let width = max(900, rowStrip.size.width)
                    let headerHeight = sourceHeader.map { width * $0.size.height / max($0.size.width, 1) } ?? 0
                    let rowHeight = width * rowStrip.size.height / max(rowStrip.size.width, 1)
                    ScrollView([.horizontal, .vertical]) {
                        VStack(spacing: 2) {
                            if let sourceHeader {
                                Image(uiImage: sourceHeader).resizable().scaledToFit().frame(width: width)
                            }
                            Image(uiImage: rowStrip).resizable().scaledToFit().frame(width: width)
                        }
                    }
                    .frame(height: min(220, max(64, headerHeight + rowHeight + 4)))
                    .accessibilityLabel("这一条计划的原照片，左右滑动查看各列")

                    if !sourcePages.isEmpty {
                        Button {
                            withAnimation(DS.Motion.snappy) { showingFullPagePreview.toggle() }
                        } label: {
                            HStack {
                                Label(showingFullPagePreview ? "收起完整原页" : "查看完整原页",
                                      systemImage: showingFullPagePreview ? "chevron.up.circle" : "doc.text.image")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(DS.Palette.accent)
                                Spacer()
                                if sourcePages.count > 1 {
                                    Text("第 \(activePageIndex + 1)/\(sourcePages.count) 张")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        if showingFullPagePreview {
                            if let page = loadedSourcePage {
                                ScrollView([.horizontal, .vertical]) {
                                    Image(uiImage: page).resizable().scaledToFit()
                                        .frame(width: min(1400, max(900, page.size.width)))
                                }
                                .frame(height: 240)
                            } else {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("正在后台载入完整原页…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 80)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("本条原图对照（左右拖动查看）")
                        Spacer()
                        if sourcePages.count > 1 {
                            Text("第 \(activePageIndex + 1) 张原图")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else if locatingEvidence {
                Section("本条原图对照") {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在从原图定位本条计划并逐项裁剪…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 68)
                }
            } else if !sourcePages.isEmpty {
                Section("对照整页输入图（拖动查看）") {
                    if let page = loadedSourcePage {
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: page).resizable().scaledToFit()
                                .frame(width: min(1400, max(900, page.size.width)))
                        }
                        .frame(height: 240)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在后台载入原图预览…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 96)
                    }
                }
            }

            if !issues.isEmpty {
                Section("识别存疑提醒") {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(DS.Palette.warning)
                    }
                    Text("请核对下方每项上方对应的原图切片；无误可直接点「已核对」，有误改完点「保存修改」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !isNew {
                        let willAdvance = onConfirmAndNext != nil
                        Button {
                            Haptics.success()
                            commitConfirmedRow(advance: willAdvance)
                        } label: {
                            Label(willAdvance ? "核对无误 · 下一条" : "核对无误 · 标为已核对", systemImage: willAdvance ? "arrow.right.circle.fill" : "checkmark.seal.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(canConfirmRow ? DS.Palette.success : Color.gray.opacity(0.45),
                                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canConfirmRow)
                        .accessibilityIdentifier("passplan.editor.confirmReviewedTop")
                    }
                }
            }

            Section("卫星与地面站") {
                labeledField("卫星名称", placeholder: "例如：试验一号", text: $row.satellite,
                             crop: crop(for: .satellite),
                             highlighted: fieldHasIssue(["卫星名称", "卫星代号"], in: issues))
                labeledField("卫星 ID", placeholder: "例如：SAT-A1", text: $row.satelliteID,
                             crop: crop(for: .satelliteID),
                             highlighted: fieldHasIssue(["卫星编号", "卫星ID", "卫星 ID", "编号"], in: issues))
                labeledField("圈号", placeholder: "例如：1201", text: $row.orbit, keyboard: .asciiCapable,
                             crop: crop(for: .orbit),
                             highlighted: fieldHasIssue(["圈号", "圈次"], in: issues))
                labeledField("地面站", placeholder: "运营商-站名", text: $row.station,
                             crop: crop(for: .station),
                             highlighted: fieldHasIssue(["地面站", "站名", "运营商"], in: issues))

                if !rules.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("快捷改站前缀:")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(rules, id: \.name) { rule in
                                Button(rule.name) { applyStationPrefix(for: rule) }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(DS.Palette.accentSoft, in: Capsule())
                                    .foregroundStyle(DS.Palette.accent)
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if !isNew, canBatchRoute, !sortedRuleNames.isEmpty, let onBatchRoute {
                    Menu {
                        ForEach(sortedRuleNames, id: \.self) { name in
                            Button(name) {
                                onBatchRoute(name)
                                dismiss()
                            }
                        }
                    } label: {
                        Label("仅本批改归属（不改对照表）", systemImage: "arrow.turn.down.right")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(DS.Palette.accent)
                    }
                }
            }

            Section {
                labeledField("开始时间", placeholder: "2026-10-27 22:57:51", text: $row.start,
                             crop: crop(for: .start),
                             highlighted: fieldHasIssue(["开始时间", "开始"], in: issues))
                labeledField("结束时间", placeholder: "2026-10-27 23:05:12", text: $row.end,
                             crop: crop(for: .end),
                             highlighted: fieldHasIssue(["结束时间", "结束比开始"], in: issues))
                labeledField("数传信息", placeholder: "通道1：900M", text: $row.info,
                             crop: crop(for: .info),
                             highlighted: fieldHasIssue(["数传信息", "通道"], in: issues))
                labeledField("状态", placeholder: "等待数传", text: statusBinding,
                             crop: crop(for: .status),
                             highlighted: fieldHasIssue(["状态", "test"], in: issues))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["等待数传", "待执行", "已完成", "test"], id: \.self) { preset in
                            Button(preset) { statusBinding.wrappedValue = preset }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(row.status == preset ? DS.Palette.accentSoft : DS.Palette.surfaceSunken, in: Capsule())
                                .foregroundStyle(row.status == preset ? DS.Palette.accent : .primary)
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("时间、通道与状态")
            } footer: {
                Text("时间格式支持 2026-10-27 22:57:51，保存时自动规范格式。")
            }

            sendingRulesSection(issues: issues)

            if let layout, !otherColumns.isEmpty {
                Section("原表其他列") {
                    ForEach(otherColumns, id: \.self) { i in
                        labeledField(layout.slots[i].label, placeholder: "填写内容", text: $row.cells[i],
                                     crop: crop(for: .otherCell(i)),
                                     highlighted: fieldHasIssue([layout.slots[i].label], in: issues))
                    }
                }
            }

            if !isNew {
                Section {
                    let willAdvance = onConfirmAndNext != nil
                    if !editedTextManually {
                        Button {
                            Haptics.success()
                            commitConfirmedRow(advance: willAdvance)
                        } label: {
                            Label(willAdvance ? "已核对 · 下一条" : "已核对，无误", systemImage: willAdvance ? "arrow.right.circle.fill" : "checkmark.seal.fill")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(canConfirmRow ? DS.Palette.success : Color.gray.opacity(0.45),
                                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canConfirmRow)
                        .accessibilityIdentifier("passplan.editor.confirmReviewed")
                    } else {
                        Button {
                            Haptics.success()
                            commitConfirmedRow(advance: willAdvance)
                        } label: {
                            Label(willAdvance ? "保存并下一条" : "保存修改并标为已核对", systemImage: willAdvance ? "arrow.right.circle.fill" : "checkmark.circle.fill")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(canConfirmRow ? DS.Palette.accentFill : Color.gray.opacity(0.45),
                                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canConfirmRow)
                        .accessibilityIdentifier("passplan.editor.saveAndConfirm")
                    }
                }

                Section {
                    Button(role: .destructive) {
                        onDone(nil)
                        dismiss()
                    } label: {
                        Label("删除这一条计划", systemImage: "trash")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: evidenceTaskKey) {
            guard !isNew else { return }
            let hasStrip = sourceImage != nil
            let hasPages = !sourcePages.isEmpty
            guard hasStrip || hasPages else { return }
            locatingEvidence = true
            defer { locatingEvidence = false }
            let found = await PassPlanPhotoLocator.extractEvidence(
                sourceID: sourceID,
                row: originalRow,
                layout: layout,
                sourceImage: sourceImage,
                sourcePages: sourcePages
            )
            if !Task.isCancelled {
                visualEvidence = found
            }
        }
        .task(id: "\(activePageCacheKey)-\(showingFullPagePreview)-\(visualEvidence?.rowStrip != nil)") {
            let needFullPage = showingFullPagePreview || (visualEvidence?.rowStrip == nil && sourceImage == nil && !locatingEvidence)
            guard needFullPage, let data = activePageData, !activePageCacheKey.isEmpty else { return }
            if let img = await WuMindThumbnailCache.shared.load(cacheKey: activePageCacheKey, data: data, maxPixelSize: 1800),
               !Task.isCancelled {
                loadedSourcePage = img
            }
        }
        .sheet(item: $zoomedCrop) { item in
            NavigationStack {
                ZStack {
                    Color.white.ignoresSafeArea()
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: item.image)
                            .resizable()
                            .scaledToFit()
                            .frame(minWidth: 320, maxWidth: 1200)
                            .padding(16)
                    }
                }
                .navigationTitle("\(item.title) · 原图")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { zoomedCrop = nil }
                    }
                }
            }
            .presentationDetents([.height(260), .medium, .large])
            .presentationDragIndicator(.visible)
        }
        .navigationTitle(isNew ? "手动补一条" : (reviewProgress.map { "核对（\($0.current)/\($0.total)）" } ?? "核对与修改计划"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                let willAdvance = !isNew && onConfirmAndNext != nil
                Button(isNew ? "添加" : (willAdvance ? (editedTextManually ? "保存并下一条" : "已核对·下一条") : (editedTextManually ? "保存修改" : "已核对"))) {
                    commitConfirmedRow(advance: willAdvance)
                }
                .fontWeight(.semibold)
                .disabled(!canConfirmRow)
                .accessibilityIdentifier("passplan.editor.primaryAction")
            }
        }
    }
}
