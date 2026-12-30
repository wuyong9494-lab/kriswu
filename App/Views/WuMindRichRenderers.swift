import SwiftUI
import UIKit
import WebKit

// MARK: - 1. Native 2D LaTeX Display Math Card (Zero-WebView, 60 FPS)

struct WuMindMathBlockView: View {
    let latex: String
    let pretty: String
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopy: (String) -> Void

    @State private var showRaw = false

    private var ast: WuMindMathNode {
        WuMindMathFormatter.parseStructured(latex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("公式", systemImage: "function")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DS.Palette.accent)
                Spacer()
                Button {
                    showRaw.toggle()
                } label: {
                    Text(showRaw ? "排版" : "源码")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showRaw ? "切换为公式排版" : "查看公式源码")
                Button {
                    onCopy(latex)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制公式源码")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                if showRaw {
                    Text(latex)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                } else {
                    WuMindMathNodeView(node: ast, fontSize: 17)
                        .foregroundStyle(.primary)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .accessibilityLabel(pretty)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(DS.Palette.accent.opacity(0.26), lineWidth: 1)
        )
        .accessibilityIdentifier("wumind.rich.math")
    }
}

private struct WuMindMathNodeView: View {
    let node: WuMindMathNode
    let fontSize: CGFloat

    var body: some View {
        render(node, size: fontSize)
    }

    private func render(_ current: WuMindMathNode, size: CGFloat) -> AnyView {
        switch current {
        case .text(let s):
            return AnyView(
                Text(s)
                    .font(.system(size: size, weight: .medium, design: .serif))
                    .fixedSize(horizontal: true, vertical: false)
            )
        case .row(let items):
            return AnyView(
                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        render(item, size: size)
                    }
                }
            )
        case .lines(let rows):
            return AnyView(
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .center, spacing: 2) {
                            ForEach(Array(line.enumerated()), id: \.offset) { _, item in
                                render(item, size: size)
                            }
                        }
                    }
                }
            )
        case .fraction(let num, let den):
            let subSize = max(10.5, size * 0.84)
            return AnyView(
                VStack(spacing: 2) {
                    render(num, size: subSize)
                        .padding(.horizontal, 4)
                    Rectangle()
                        .fill(Color.primary.opacity(0.75))
                        .frame(height: 1)
                    render(den, size: subSize)
                        .padding(.horizontal, 4)
                }
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, 2)
            )
        case .radical(let deg, let rad):
            return AnyView(
                HStack(alignment: .center, spacing: 1) {
                    if let deg {
                        render(deg, size: max(9.5, size * 0.58))
                            .offset(y: -size * 0.34)
                    }
                    Text("√")
                        .font(.system(size: size * 1.15, weight: .light, design: .serif))
                        .fixedSize()
                    VStack(spacing: 1) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.78))
                            .frame(height: 1)
                        render(rad, size: max(11, size * 0.96))
                            .padding(.horizontal, 3)
                    }
                    .fixedSize(horizontal: true, vertical: true)
                }
            )
        case .script(let base, let sub, let sup):
            let scriptSize = max(9.5, size * 0.68)
            return AnyView(
                HStack(alignment: .center, spacing: 1) {
                    render(base, size: size)
                    VStack(alignment: .leading, spacing: 0) {
                        if let sup {
                            render(sup, size: scriptSize)
                                .offset(y: -size * 0.16)
                        }
                        if let sub {
                            render(sub, size: scriptSize)
                                .offset(y: size * 0.12)
                        }
                    }
                }
            )
        case .bigOp(let symbol, let lower, let upper):
            let limitSize = max(9.5, size * 0.64)
            return AnyView(
                VStack(spacing: 1) {
                    if let upper {
                        render(upper, size: limitSize)
                    }
                    Text(symbol)
                        .font(.system(size: size * 1.42, weight: .regular, design: .serif))
                        .fixedSize()
                    if let lower {
                        render(lower, size: limitSize)
                    }
                }
                .padding(.horizontal, 2)
            )
        case .matrix(let kind, let rows):
            let cellSize = max(11.5, size * 0.88)
            let grid = Grid(horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            render(cell, size: cellSize)
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            return AnyView(
                HStack(spacing: 4) {
                    matrixDelimiter(kind: kind, isLeft: true)
                    grid
                    matrixDelimiter(kind: kind, isLeft: false)
                }
                .fixedSize(horizontal: true, vertical: true)
            )
        case .accented(let symbol, let inner):
            return AnyView(
                VStack(spacing: -2) {
                    Text(symbol)
                        .font(.system(size: max(9, size * 0.56), weight: .semibold, design: .serif))
                    render(inner, size: size)
                }
            )
        }
    }

    @ViewBuilder
    private func matrixDelimiter(kind: WuMindMathNode.MatrixKind, isLeft: Bool) -> some View {
        switch kind {
        case .plain:
            EmptyView()
        case .bar:
            Rectangle()
                .fill(Color.primary.opacity(0.75))
                .frame(width: 1.4)
        case .bracket:
            ZStack {
                RoundedRectangle(cornerRadius: 0)
                    .strokeBorder(Color.primary.opacity(0.75), lineWidth: 1.3)
                    .frame(width: 7)
                    .mask(
                        HStack(spacing: 0) {
                            if isLeft {
                                Rectangle()
                                Color.clear.frame(width: 3)
                            } else {
                                Color.clear.frame(width: 3)
                                Rectangle()
                            }
                        }
                    )
            }
            .frame(width: 7)
        case .paren:
            Text(isLeft ? "(" : ")")
                .font(.system(size: 38, weight: .ultraLight, design: .serif))
                .scaleEffect(x: 0.72, y: 1.15)
                .foregroundStyle(Color.primary.opacity(0.8))
        case .cases:
            if isLeft {
                Text("{")
                    .font(.system(size: 40, weight: .ultraLight, design: .serif))
                    .scaleEffect(x: 0.75, y: 1.2)
                    .foregroundStyle(Color.primary.opacity(0.85))
            } else {
                EmptyView()
            }
        }
    }
}

// MARK: - 2. Native Mermaid Diagram Renderer (8 Diagram Types — Offline & 60 FPS)

struct WuMindMermaidDiagramView: View {
    let source: String
    let diagram: WuMindMermaidDiagram
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopy: (String) -> Void

    @State private var showSource = false
    @State private var expandedFullScreen = false

    private var badgeTitle: String {
        switch diagram {
        case .flowchart(let dir, _, _): return dir == .leftRight ? "Mermaid 流程图（横向）" : "Mermaid 流程图"
        case .sequence: return "Mermaid 时序图"
        case .pie(let title, _): return "Mermaid 占比图 · \(title)"
        case .stateDiagram: return "Mermaid 状态图"
        case .classDiagram: return "Mermaid 类图"
        case .erDiagram: return "Mermaid 实体关系图"
        case .gantt(let title, _): return "Mermaid 甘特图 · \(title)"
        case .mindmap: return "Mermaid 思维导图"
        case .unsupported: return "Mermaid 图表源码"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(badgeTitle, systemImage: "point.3.connected.trianglepath.dotted")
                    .font(DS.Font.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer()
                Button {
                    showSource.toggle()
                } label: {
                    Text(showSource ? "图形" : "源码")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showSource ? "查看图形" : "查看源码")
                .accessibilityIdentifier("wumind.rich.diagram.toggle")
                if !showSource {
                    Button {
                        expandedFullScreen = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(DS.Font.caption.weight(.semibold))
                            .foregroundStyle(DS.Palette.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("全屏查看图表")
                    .accessibilityIdentifier("wumind.rich.diagram.expand")
                }
                Button {
                    onCopy(source)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制图表源码")
                .accessibilityIdentifier("wumind.rich.diagram.copy")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, DS.Space.xxs)
            .background(DS.Palette.surfaceSunken)

            if showSource {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(source)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("wumind.rich.diagram.source")
                        .padding(12)
                }
            } else {
                diagramBody
                    .padding(12)
            }
        }
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(subtleBorder, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .fullScreenCover(isPresented: $expandedFullScreen) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(badgeTitle).font(.headline).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("wumind.rich.diagram.fullTitle")
                    Spacer()
                    Button { expandedFullScreen = false } label: {
                        Text("完成").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("wumind.rich.diagram.done")
                }
                .padding(.horizontal, DS.Space.m)
                Divider()
                ScrollView(.vertical) {
                    diagramBody
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(DS.Space.m)
                }
                .accessibilityIdentifier("wumind.rich.diagram.fullCanvas")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .appBackground()
        }
        .accessibilityIdentifier("wumind.rich.mermaid")
    }

    @ViewBuilder
    private var diagramBody: some View {
        switch diagram {
        case .flowchart(let dir, let nodes, let edges):
            WuMindFlowchartView(direction: dir, nodes: nodes, edges: edges)
        case .stateDiagram(let nodes, let edges):
            WuMindFlowchartView(direction: .topDown, nodes: nodes, edges: edges)
        case .sequence(let actors, let messages):
            WuMindSequenceDiagramView(actors: actors, messages: messages)
        case .pie(_, let slices):
            WuMindPieDiagramView(slices: slices)
        case .classDiagram(let classes, let relations):
            WuMindClassDiagramView(classes: classes, relations: relations)
        case .erDiagram(let entities, let relations):
            WuMindERDiagramView(entities: entities, relations: relations)
        case .gantt(_, let sections):
            WuMindGanttDiagramView(sections: sections)
        case .mindmap(let root):
            WuMindMindmapDiagramView(root: root)
        case .unsupported:
            ScrollView(.horizontal, showsIndicators: false) {
                Text(source)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }
}

private struct WuMindFlowchartView: View {
    let direction: WuMindMermaidDiagram.Direction
    let nodes: [WuMindMermaidDiagram.FlowNode]
    let edges: [WuMindMermaidDiagram.FlowEdge]

    private var groupedLayers: [[WuMindMermaidDiagram.FlowNode]] {
        let maxLayer = nodes.map(\.layer).max() ?? 0
        return (0...maxLayer).compactMap { layer in
            let row = nodes.filter { $0.layer == layer }
            return row.isEmpty ? nil : row
        }
    }

    var body: some View {
        let layers = groupedLayers
        let boxW: CGFloat = 128
        let boxH: CGFloat = 46
        let hGap: CGFloat = 24
        let vGap: CGFloat = 42

        let maxBreadth = max(1, layers.map(\.count).max() ?? 1)
        let canvasW: CGFloat = direction == .leftRight
            ? CGFloat(layers.count) * (boxW + hGap) + 24
            : max(260, CGFloat(maxBreadth) * (boxW + hGap) + 24)
        let canvasH: CGFloat = direction == .leftRight
            ? max(140, CGFloat(maxBreadth) * (boxH + vGap) + 24)
            : CGFloat(layers.count) * (boxH + vGap) + 24

        let centers: [String: CGPoint] = {
            var map: [String: CGPoint] = [:]
            for (li, layerNodes) in layers.enumerated() {
                for (ni, node) in layerNodes.enumerated() {
                    if direction == .leftRight {
                        let x = 12 + boxW / 2 + CGFloat(li) * (boxW + hGap)
                        let totalH = CGFloat(layerNodes.count) * boxH + CGFloat(max(0, layerNodes.count - 1)) * vGap
                        let startY = (canvasH - totalH) / 2 + boxH / 2
                        let y = startY + CGFloat(ni) * (boxH + vGap)
                        map[node.id] = CGPoint(x: x, y: y)
                    } else {
                        let y = 12 + boxH / 2 + CGFloat(li) * (boxH + vGap)
                        let totalW = CGFloat(layerNodes.count) * boxW + CGFloat(max(0, layerNodes.count - 1)) * hGap
                        let startX = (canvasW - totalW) / 2 + boxW / 2
                        let x = startX + CGFloat(ni) * (boxW + hGap)
                        map[node.id] = CGPoint(x: x, y: y)
                    }
                }
            }
            return map
        }()

        ScrollView(.horizontal, showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for edge in edges {
                        guard let from = centers[edge.from], let to = centers[edge.to] else { continue }
                        let start: CGPoint
                        let end: CGPoint
                        if direction == .leftRight {
                            start = CGPoint(x: from.x + boxW / 2, y: from.y)
                            end = CGPoint(x: to.x - boxW / 2, y: to.y)
                        } else {
                            start = CGPoint(x: from.x, y: from.y + boxH / 2)
                            end = CGPoint(x: to.x, y: to.y - boxH / 2)
                        }
                        var path = Path()
                        path.move(to: start)
                        let midX = (start.x + end.x) / 2
                        let midY = (start.y + end.y) / 2
                        if direction == .leftRight {
                            path.addCurve(to: end, control1: CGPoint(x: midX, y: start.y), control2: CGPoint(x: midX, y: end.y))
                        } else {
                            path.addCurve(to: end, control1: CGPoint(x: start.x, y: midY), control2: CGPoint(x: end.x, y: midY))
                        }
                        let style = StrokeStyle(lineWidth: 1.6, dash: edge.dashed ? [5, 4] : [])
                        context.stroke(path, with: .color(.teal.opacity(0.75)), style: style)

                        // Arrowhead
                        let angle = atan2(end.y - start.y, end.x - start.x)
                        var arrow = Path()
                        let sz: CGFloat = 6.5
                        arrow.move(to: end)
                        arrow.addLine(to: CGPoint(x: end.x - sz * cos(angle - 0.5), y: end.y - sz * sin(angle - 0.5)))
                        arrow.addLine(to: CGPoint(x: end.x - sz * cos(angle + 0.5), y: end.y - sz * sin(angle + 0.5)))
                        arrow.closeSubpath()
                        context.fill(arrow, with: .color(.teal))
                    }
                }
                .frame(width: canvasW, height: canvasH)

                ForEach(edges) { edge in
                    if let label = edge.label, !label.isEmpty,
                       let from = centers[edge.from], let to = centers[edge.to] {
                        Text(label)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: Capsule())
                            .position(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                    }
                }

                ForEach(nodes) { node in
                    if let pt = centers[node.id] {
                        nodeCard(node)
                            .frame(width: boxW, height: boxH)
                            .position(pt)
                    }
                }
            }
            .frame(width: canvasW, height: canvasH)
        }
    }

    private func nodeCard(_ node: WuMindMermaidDiagram.FlowNode) -> some View {
        let radius: CGFloat = {
            switch node.shape {
            case .circle: return 23
            case .rounded: return 14
            case .diamond: return 6
            case .rect: return 9
            }
        }()
        let tint: Color = node.shape == .diamond ? .orange : (node.shape == .circle ? .purple : .indigo)
        return Text(node.label)
            .accessibilityIdentifier("wumind.rich.diagram.node." + node.id)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(tint.opacity(0.45), lineWidth: 1.2)
            )
    }
}

private struct WuMindSequenceDiagramView: View {
    let actors: [String]
    let messages: [WuMindMermaidDiagram.SequenceMessage]

    var body: some View {
        let colW: CGFloat = 104
        let topH: CGFloat = 38
        let rowH: CGFloat = 42
        let canvasW = max(260, CGFloat(actors.count) * colW + 24)
        let canvasH = topH + CGFloat(max(1, messages.count)) * rowH + 20

        ScrollView(.horizontal, showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for idx in actors.indices {
                        let x = 12 + colW * (CGFloat(idx) + 0.5)
                        var line = Path()
                        line.move(to: CGPoint(x: x, y: topH))
                        line.addLine(to: CGPoint(x: x, y: canvasH - 8))
                        context.stroke(line, with: .color(.secondary.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    for (mi, msg) in messages.enumerated() {
                        guard let fi = actors.firstIndex(of: msg.from),
                              let ti = actors.firstIndex(of: msg.to) else { continue }
                        let x1 = 12 + colW * (CGFloat(fi) + 0.5)
                        let x2 = 12 + colW * (CGFloat(ti) + 0.5)
                        let y = topH + 22 + CGFloat(mi) * rowH
                        var arrowLine = Path()
                        arrowLine.move(to: CGPoint(x: x1, y: y))
                        arrowLine.addLine(to: CGPoint(x: x2, y: y))
                        context.stroke(arrowLine, with: .color(.indigo), style: StrokeStyle(lineWidth: 1.6, dash: msg.dashed ? [5, 3] : []))
                        let dir: CGFloat = x2 >= x1 ? 1 : -1
                        var head = Path()
                        head.move(to: CGPoint(x: x2, y: y))
                        head.addLine(to: CGPoint(x: x2 - dir * 7, y: y - 4))
                        head.addLine(to: CGPoint(x: x2 - dir * 7, y: y + 4))
                        head.closeSubpath()
                        context.fill(head, with: .color(.indigo))
                    }
                }
                .frame(width: canvasW, height: canvasH)

                ForEach(Array(actors.enumerated()), id: \.offset) { idx, name in
                    Text(name)
                        .font(.caption2.weight(.bold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .position(x: 12 + colW * (CGFloat(idx) + 0.5), y: 18)
                }

                ForEach(Array(messages.enumerated()), id: \.element.id) { mi, msg in
                    if let fi = actors.firstIndex(of: msg.from),
                       let ti = actors.firstIndex(of: msg.to),
                       !msg.label.isEmpty {
                        let x1 = 12 + colW * (CGFloat(fi) + 0.5)
                        let x2 = 12 + colW * (CGFloat(ti) + 0.5)
                        let y = topH + 10 + CGFloat(mi) * rowH
                        Text(msg.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .position(x: (x1 + x2) / 2, y: y)
                    }
                }
            }
            .frame(width: canvasW, height: canvasH)
        }
    }
}

private struct WuMindPieDiagramView: View {
    let slices: [WuMindMermaidDiagram.PieSlice]

    private let palette: [Color] = [.indigo, .teal, .orange, .purple, .blue, .green, .pink, .yellow]

    var body: some View {
        let total = max(0.0001, slices.reduce(0) { $0 + $1.value })
        HStack(spacing: 16) {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 4
                var startAngle = Angle.degrees(-90)
                for (idx, slice) in slices.enumerated() {
                    let sweep = Angle.degrees(360.0 * (slice.value / total))
                    var path = Path()
                    path.move(to: center)
                    path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: startAngle + sweep, clockwise: false)
                    path.closeSubpath()
                    context.fill(path, with: .color(palette[idx % palette.count]))
                    startAngle += sweep
                }
            }
            .frame(width: 112, height: 112)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(slices.enumerated()), id: \.element.id) { idx, slice in
                    let pct = (slice.value / total) * 100
                    HStack(spacing: 6) {
                        Circle()
                            .fill(palette[idx % palette.count])
                            .frame(width: 8, height: 8)
                        Text(slice.label)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(String(format: "%.1f%%", pct))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - 3. Flagship Editorial Markdown Table Card (Scrollable, Zebra-Striped, 60 FPS)

struct WuMindMarkdownTableView: View {
    @Environment(\.dynamicTypeSize) private var tableSize
    let headers: [String]
    let rows: [[String]]
    let elevatedSurface: Color
    let subtleBorder: Color

    var body: some View {
        Group {
            if tableSize.isAccessibilitySize && !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows.indices, id: \.self) { rowIndex in
                        if rowIndex != 0 { Divider() }
                        Text("第 \(rowIndex + 1) 行")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 11)
                        ForEach(headers.indices, id: \.self) { column in
                            VStack(alignment: .leading, spacing: 0) {
                                tableCell(headers[column], isHeader: true)
                                tableCell(value(rowIndex, column), isHeader: false)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            } else {
                ScrollView(.horizontal) {
                    Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            ForEach(headers.indices, id: \.self) { column in
                                tableCell(headers[column], isHeader: true)
                                    .frame(minWidth: 104, maxWidth: 220, alignment: .leading)
                            }
                        }
                        .background(DS.Palette.accent.opacity(0.11))
                        ForEach(rows.indices, id: \.self) { rowIndex in
                            Divider().gridCellUnsizedAxes(.horizontal)
                            GridRow {
                                ForEach(headers.indices, id: \.self) { column in
                                    tableCell(value(rowIndex, column), isHeader: false)
                                        .frame(minWidth: 104, maxWidth: 220, alignment: .leading)
                                        .accessibilityLabel("\(headers[column])，\(value(rowIndex, column))")
                                }
                            }
                            .background(rowIndex.isMultiple(of: 2) ? Color.clear : Color.secondary.opacity(0.05))
                        }
                    }
                }
            }
        }
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(subtleBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityIdentifier("wumind.rich.table")
    }

    private func value(_ row: Int, _ column: Int) -> String {
        rows[row].indices.contains(column) ? rows[row][column] : ""
    }

    private func tableCell(_ raw: String, isHeader: Bool) -> some View {
        Group {
            if let attr = try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                Text(attr)
            } else {
                Text(raw)
            }
        }
        .font(isHeader ? .caption.weight(.bold) : .footnote)
        .foregroundStyle(isHeader ? Color.primary : Color.primary.opacity(0.92))
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 11)
        .padding(.vertical, isHeader ? 9 : 8)
    }
}

// MARK: - 4. Expanded Mermaid Diagram Renderers (Class / ER / Gantt / Mindmap)

private struct WuMindClassDiagramView: View {
    let classes: [WuMindMermaidDiagram.ClassBox]
    let relations: [WuMindMermaidDiagram.ClassRelation]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(classes) { box in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(box.name)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(DS.Palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(DS.Palette.accent.opacity(0.10))
                            if !box.members.isEmpty {
                                Divider()
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(box.members.enumerated()), id: \.offset) { _, m in
                                        Text(m)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(8)
                            }
                        }
                        .frame(minWidth: 132, maxWidth: 220, alignment: .leading)
                        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.Palette.accent.opacity(0.28), lineWidth: 1))
                    }
                }
            }
            if !relations.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(relations) { rel in
                        HStack(spacing: 6) {
                            Text(rel.from).font(.caption2.weight(.semibold))
                            Text(rel.kind).font(.system(.caption2, design: .monospaced)).foregroundStyle(DS.Palette.accent)
                            Text(rel.to).font(.caption2.weight(.semibold))
                            if let label = rel.label, !label.isEmpty {
                                Text("· \(label)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}

private struct WuMindERDiagramView: View {
    let entities: [WuMindMermaidDiagram.EREntity]
    let relations: [WuMindMermaidDiagram.ERRelation]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(entities) { ent in
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 4) {
                                Image(systemName: "tablecells")
                                    .font(.caption2)
                                Text(ent.name)
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(DS.Palette.info)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DS.Palette.info.opacity(0.11))
                            if !ent.attributes.isEmpty {
                                Divider()
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(ent.attributes.enumerated()), id: \.offset) { _, attr in
                                        let isKey = attr.contains("PK") || attr.contains("FK")
                                        Text(attr)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(isKey ? DS.Palette.warning : Color.primary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(8)
                            }
                        }
                        .frame(minWidth: 140, maxWidth: 230, alignment: .leading)
                        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.Palette.info.opacity(0.28), lineWidth: 1))
                    }
                }
            }
            if !relations.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(relations) { rel in
                        HStack(spacing: 6) {
                            Text(rel.from).font(.caption2.weight(.semibold))
                            Text(rel.cardinality).font(.system(.caption2, design: .monospaced)).foregroundStyle(DS.Palette.info)
                            Text(rel.to).font(.caption2.weight(.semibold))
                            Text("(\(rel.label))").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct WuMindGanttDiagramView: View {
    let sections: [WuMindMermaidDiagram.GanttSection]

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "done": return DS.Palette.success
        case "active": return DS.Palette.accent
        case "crit": return DS.Palette.danger
        case "milestone": return DS.Palette.warning
        default: return DS.Palette.info
        }
    }

    private func statusLabel(_ status: String) -> String {
        switch status {
        case "done": return "已完成"
        case "active": return "进行中"
        case "crit": return "关键"
        case "milestone": return "里程碑"
        default: return "待办"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.name)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    ForEach(section.tasks) { task in
                        let tint = statusColor(task.status)
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(tint)
                                .frame(width: 6, height: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(task.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(statusLabel(task.status))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(tint)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(tint.opacity(0.14), in: Capsule())
                                }
                                if !task.timing.isEmpty {
                                    Text(task.timing)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }
}

private struct WuMindMindmapDiagramView: View {
    let root: WuMindMermaidDiagram.MindmapNode

    private func branchColor(_ depth: Int) -> Color {
        let palette: [Color] = [DS.Palette.accent, DS.Palette.info, DS.Palette.success, DS.Palette.warning]
        return palette[depth % palette.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            renderBranch(root)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func renderBranch(_ node: WuMindMermaidDiagram.MindmapNode) -> AnyView {
        let tint = branchColor(node.depth)
        return AnyView(
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if node.depth > 0 {
                        Rectangle()
                            .fill(tint.opacity(0.55))
                            .frame(width: 10, height: 1.5)
                    }
                    Text(node.label)
                        .font(node.depth == 0 ? .caption.weight(.bold) : .caption)
                        .foregroundStyle(node.depth == 0 ? Color.white : Color.primary)
                        .padding(.horizontal, node.depth == 0 ? 10 : 8)
                        .padding(.vertical, node.depth == 0 ? 5 : 4)
                        .background(
                            node.depth == 0 ? tint : tint.opacity(0.11),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(tint.opacity(node.depth == 0 ? 0 : 0.25), lineWidth: 0.8)
                        )
                }
                if !node.children.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(node.children) { child in
                            renderBranch(child)
                        }
                    }
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(tint.opacity(0.28))
                            .frame(width: 1.5)
                            .padding(.vertical, 4)
                    }
                }
            }
        )
    }
}

// MARK: - 5. Pure-Swift Code Syntax Highlighter (Obsidian Theme, 60 FPS)

enum WuMindCodeSyntaxHighlighter {
    private static let keywordsPattern = #"\b(func|var|let|struct|class|enum|protocol|extension|import|return|if|else|guard|switch|case|default|for|while|repeat|do|try|catch|throw|throws|async|await|actor|public|private|internal|fileprivate|static|final|override|init|deinit|self|Self|nil|true|false|def|from|as|with|yield|lambda|None|True|False|function|const|export|new|typeof|interface|type|extends|implements|SELECT|FROM|WHERE|INSERT|UPDATE|DELETE|JOIN|GROUP|BY|ORDER|CREATE|TABLE|AND|OR|NOT|NULL)\b"#
    private static let stringPattern = #"("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`[^`]*`)"#
    private static let numberPattern = #"\b\d+(?:\.\d+)?\b"#
    private static let commentPattern = #"(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/)"#
    private static let typePattern = #"\b[A-Z][A-Za-z0-9_]*\b"#

    private static let keywordRegex = try? NSRegularExpression(pattern: keywordsPattern)
    private static let stringRegex = try? NSRegularExpression(pattern: stringPattern)
    private static let numberRegex = try? NSRegularExpression(pattern: numberPattern)
    private static let commentRegex = try? NSRegularExpression(pattern: commentPattern)
    private static let typeRegex = try? NSRegularExpression(pattern: typePattern)

    @MainActor private static var cache: [String: AttributedString] = [:]
    @MainActor private static var cacheOrder: [String] = []
    private static let maxCacheEntries = 96

    @MainActor
    static func highlight(_ code: String, language: String) -> AttributedString {
        let lowerLang = language.lowercased()
        let key = "\(lowerLang)|\(code.utf8.count)|\(code.hashValue)"
        if let hit = cache[key] {
            return hit
        }

        let baseColor = UIColor(red: 0.90, green: 0.93, blue: 0.98, alpha: 1)
        let nsAttr = NSMutableAttributedString(string: code, attributes: [.foregroundColor: baseColor])
        // Keep scrolling smooth on huge code snippets
        guard code.utf8.count <= 24_000 else { return AttributedString(nsAttr) }

        let nsRange = NSRange(code.startIndex..., in: code)

        func paint(_ regex: NSRegularExpression?, color: UIColor) {
            guard let regex else { return }
            let matches = regex.matches(in: code, range: nsRange)
            for match in matches {
                nsAttr.addAttribute(.foregroundColor, value: color, range: match.range)
            }
        }

        paint(typeRegex, color: UIColor(red: 0.50, green: 0.85, blue: 0.96, alpha: 1))
        paint(numberRegex, color: UIColor(red: 0.96, green: 0.74, blue: 0.42, alpha: 1))
        paint(keywordRegex, color: UIColor(red: 0.64, green: 0.76, blue: 1.0, alpha: 1))
        paint(stringRegex, color: UIColor(red: 0.62, green: 0.88, blue: 0.60, alpha: 1))
        if lowerLang != "css" && lowerLang != "html" && lowerLang != "xml" {
            paint(commentRegex, color: UIColor(red: 0.55, green: 0.61, blue: 0.70, alpha: 1))
        }

        let attributed = AttributedString(nsAttr)
        if cacheOrder.count >= maxCacheEntries, let oldest = cacheOrder.first {
            cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        cache[key] = attributed
        cacheOrder.append(key)
        return attributed
    }
}

// MARK: - 6. Interactive Code & Sandboxed HTML/SVG/CSS/JS Canvas Sheet

struct WuMindCodeCanvasSheet: View {
    let language: String
    let code: String
    let onCopy: (String) -> Void
    var onSaveToWorks: ((String, String) -> Void)? = nil

    enum CanvasTab: String, CaseIterable, Identifiable {
        case preview = "实时预览"
        case code = "源码"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: CanvasTab
    @State private var reloadToken = 0
    @State private var wrapLines = false

    private static let previewLanguages: Set<String> = ["html", "htm", "svg", "xml", "css", "js", "javascript"]

    private var normalizedLanguage: String {
        language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var isPreviewable: Bool {
        Self.previewLanguages.contains(normalizedLanguage)
    }

    init(
        language: String,
        code: String,
        onCopy: @escaping (String) -> Void,
        onSaveToWorks: ((String, String) -> Void)? = nil
    ) {
        self.language = language
        self.code = code
        self.onCopy = onCopy
        self.onSaveToWorks = onSaveToWorks
        let isPrev = Self.previewLanguages.contains(language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        _selectedTab = State(initialValue: isPrev ? .preview : .code)
    }

    private var previewDocumentHTML: String {
        switch normalizedLanguage {
        case "html", "htm":
            return code
        case "svg", "xml":
            return """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>html,body{margin:0;height:100%;display:flex;align-items:center;justify-content:center;background:#f7f8fb;padding:16px;box-sizing:border-box}svg{max-width:100%;max-height:100%;height:auto}</style>
            </head><body>\(code)</body></html>
            """
        case "css":
            return """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>body{font-family:-apple-system,sans-serif;padding:24px;background:#f6f7fb;color:#111827}</style>
            <style>\(code)</style></head><body>
            <div class="card container box"><h1>CSS 样式预览</h1><p>这是一段示例正文，用于观察配色、排版与留白效果。</p><button class="btn button primary">示例按钮</button></div>
            </body></html>
            """
        case "js", "javascript":
            let escaped = code.replacingOccurrences(of: "</script>", with: "<\\/script>")
            return """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>body{font-family:ui-monospace,Menlo,monospace;margin:0;padding:16px;background:#141821;color:#e8edf5;font-size:13px;line-height:1.5}.err{color:#ff7b72}.log{border-bottom:1px solid #262d3d;padding:6px 0;white-space:pre-wrap;word-break:break-word}</style>
            </head><body><div id="out"></div><script>
            const out=document.getElementById('out');
            const emit=(cls,args)=>{const d=document.createElement('div');d.className='log '+cls;d.textContent=args.map(a=>typeof a==='object'?JSON.stringify(a,null,2):String(a)).join(' ');out.appendChild(d);};
            console.log=(...a)=>emit('',a);console.warn=(...a)=>emit('',a);console.error=(...a)=>emit('err',a);
            try{\(escaped)}catch(e){emit('err',[e&&e.stack?e.stack:String(e)]);}
            if(!out.children.length){emit('',['（脚本已执行，无控制台输出）']);}
            </script></body></html>
            """
        default:
            return code
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isPreviewable {
                    Picker("视图", selection: $selectedTab) {
                        ForEach(CanvasTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .studioChoiceStyle()
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.xs)
                }

                if isPreviewable && selectedTab == .preview {
                    WuMindCanvasOfflineWebView(html: previewDocumentHTML, reloadToken: reloadToken)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("wumind.canvas.webview")
                } else {
                    codeViewer
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let onSaveToWorks {
                    Button {
                        onSaveToWorks(normalizedLanguage, code)
                    } label: {
                        Label("保存到作品库", systemImage: "square.and.arrow.down")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(code.isEmpty)
                    .accessibilityIdentifier("wumind.canvas.save")
                    .frame(maxWidth: DS.readableWidth)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.xs)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
                }
            }
            .background(DS.Palette.surface)
            .navigationTitle(normalizedLanguage.isEmpty ? "代码画布" : "\(normalizedLanguage.uppercased()) 画布")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("wumind.canvas.done")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if isPreviewable && selectedTab == .preview {
                        Button {
                            reloadToken += 1
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("刷新预览")
                    } else {
                        Button {
                            wrapLines.toggle()
                        } label: {
                            Image(systemName: wrapLines ? "arrow.right.to.line" : "text.wrap")
                        }
                        .accessibilityLabel(wrapLines ? "取消自动换行" : "自动换行")
                    }
                    Button {
                        onCopy(code)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel("复制源码")
                }
            }
        }
    }

    private var codeViewer: some View {
        let highlighted = WuMindCodeSyntaxHighlighter.highlight(code, language: language)
        return ScrollView([.vertical, wrapLines ? [] : .horizontal], showsIndicators: true) {
            HStack(alignment: .top, spacing: 12) {
                // Wrapped rows can span several visual lines. A fixed-height gutter would drift.
                if !wrapLines {
                    let count = code.reduce(1) { $1.isNewline ? $0 + 1 : $0 }
                    Text((1...count).map { String($0) }.joined(separator: "\n"))
                        .font(.system(.body, design: .monospaced))
                        .lineSpacing(4)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(Color.white.opacity(0.65))
                        .fixedSize()
                        .padding(.vertical, 14)
                        .accessibilityHidden(true)
                }
                Text(highlighted)
                    .font(.system(.body, design: .monospaced))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: !wrapLines, vertical: true)
                    .padding(.vertical, 14)
                    .padding(.trailing, 16)
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(red: 0.085, green: 0.098, blue: 0.13))
        .accessibilityIdentifier("wumind.canvas.code")
    }
}

private struct WuMindCanvasOfflineWebView: UIViewRepresentable {
    let html: String
    let reloadToken: Int

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedHTML: String?
        var loadedReloadToken = -1

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.scheme == "about" ? .allow : .cancel)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.loadedHTML != html || context.coordinator.loadedReloadToken != reloadToken else { return }
        context.coordinator.loadedHTML = html
        context.coordinator.loadedReloadToken = reloadToken
        view.loadHTMLString(WuMindChatBuild.offlinePreviewDocument(html), baseURL: nil)
    }
}

