import SwiftUI
import UIKit

/// Use the very same vector drawing instructions on the slide canvas and in the PDF.
/// PowerPoint still receives native series backed by an editable Excel workbook.
@MainActor
struct WuMindPPTChartView: View {
    let chart: WuMindPPTDeck.ChartData
    let theme: WuMindPPTTheme
    @State private var expanded = false

    var body: some View {
        Button {
            expanded = true
        } label: {
            ChartSurface(chart: chart, theme: theme)
                .aspectRatio(1020.0 / 640, contentMode: .fit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("展开图表与数字，" + chart.title)
        .sheet(isPresented: $expanded) { detail }
    }

    private var detail: some View {
        let plot = WuMindPPTChartPlot(chart)
        let data = plot.chart
        return NavigationStack {
            List {
                Section {
                    ChartSurface(chart: data, theme: theme)
                        .aspectRatio(1020.0 / 640, contentMode: .fit)
                        .background(WuMindPPTPDFRenderer.palette(for: theme).bgStart,
                                    in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                } footer: {
                    if chart.kind != data.kind { Text("占比数据不适合饼图，已保留全部数值并改用柱状图。") }
                    Text("横线表示缺报，零值保留。")
                }
                ForEach(data.categories.indices, id: \.self) { i in
                    Section(data.categories[i]) {
                        ForEach(data.series.indices, id: \.self) { j in
                            let value = plot.valueLabel(j, i)
                            LabeledContent(data.series[j].name, value: value == "—" ? "缺报" : value)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .appList()
            .navigationTitle(data.title + (data.unit.map { "（" + $0 + "）" } ?? ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { expanded = false } }
            }
        }
    }

    private struct ChartSurface: UIViewRepresentable {
        let chart: WuMindPPTDeck.ChartData
        let theme: WuMindPPTTheme
        func makeUIView(context: Context) -> Surface {
            let view = Surface()
            view.contentMode = .redraw
            view.isOpaque = false
            view.isUserInteractionEnabled = false
            return view
        }
        func updateUIView(_ view: Surface, context: Context) {
            guard view.chart != chart || view.theme != theme else { return }
            view.chart = chart
            view.theme = theme
            view.setNeedsDisplay()
        }
    }

    private final class Surface: UIView {
        var chart: WuMindPPTDeck.ChartData?
        var theme: WuMindPPTTheme = .executiveBlue
        override func draw(_ rect: CGRect) {
            if let chart { WuMindPPTChartView.draw(chart, in: bounds, theme: theme) }
        }
    }

    static func draw(_ chart: WuMindPPTDeck.ChartData, in rect: CGRect, theme: WuMindPPTTheme) {
        guard !chart.series.isEmpty, !chart.categories.isEmpty,
              let cg = UIGraphicsGetCurrentContext(), rect.width > 0, rect.height > 0 else { return }
        let plot = WuMindPPTChartPlot(chart)
        let data = plot.chart
        let palette = WuMindPPTPDFRenderer.palette(for: theme)
        let colors = WuMindPPTXExporter.chartColors(for: theme).map { hex -> UIColor in
            let rgb = UInt32(hex, radix: 16) ?? 0
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        func color(_ index: Int) -> UIColor { colors[index % colors.count] }
        func text(_ string: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat = 23, bold: Bool = false) {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: palette.uiText, .font: UIFont.systemFont(ofSize: size, weight: bold ? .bold : .medium),
                .paragraphStyle: style
            ]
            (string as NSString).draw(in: CGRect(x: x, y: y, width: max(width, 1), height: size * 1.5), withAttributes: attributes)
        }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.clip(to: rect)
        cg.translateBy(x: rect.minX, y: rect.minY)
        cg.scaleBy(x: rect.width / 1020, y: rect.height / 640)
        palette.uiText.withAlphaComponent(0.06).setFill()
        UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 1020, height: 640), cornerRadius: 24).fill()
        let title = data.title + (data.unit.map { "（" + $0 + "）" } ?? "")
        text(title, x: 30, y: 20, width: 960, size: 32, bold: true)
        if data.kind == .pie {
            let center = CGPoint(x: 274, y: 345)
            var start = -CGFloat.pi / 2
            let step = min(60, 480 / CGFloat(data.categories.count))
            for (i, share) in plot.pieShares.enumerated() {
                let end = start + 2 * CGFloat.pi * CGFloat(share)
                color(i).setFill()
                if share > 0 {
                    let path = UIBezierPath()
                    path.move(to: center)
                    path.addArc(withCenter: center, radius: 205, startAngle: start, endAngle: end, clockwise: true)
                    path.close()
                    path.fill()
                }
                let y: CGFloat = 345 + (CGFloat(i) - CGFloat(data.categories.count) / 2) * step
                UIBezierPath(ovalIn: CGRect(x: 538, y: y + 8, width: 18, height: 18)).fill()
                text(data.categories[i], x: 568, y: y, width: 244)
                text(plot.valueLabel(0, i), x: 816, y: y, width: 160, bold: true)
                start = end
            }
            return
        }

        let groupCount = CGFloat(data.categories.count)
        let seriesCount = CGFloat(data.series.count)
        let slot = 750 / groupCount
        let seriesStep = min(46, 180 / seriesCount)
        let headerY = 590 - seriesStep * seriesCount
        let plotHeight = headerY - 112
        func y(_ value: Double) -> CGFloat { 82 + CGFloat(plot.y(value)) * plotHeight }
        let zero = y(0)
        cg.setStrokeColor(palette.uiText.withAlphaComponent(0.45).cgColor)
        cg.setLineWidth(2)
        cg.move(to: CGPoint(x: 228, y: zero))
        cg.addLine(to: CGPoint(x: 986, y: zero))
        cg.strokePath()
        text("0", x: 137, y: zero - 17, width: 80)
        for i in data.categories.indices {
            let x = 230 + CGFloat(i) * slot
            text(data.categories[i], x: x, y: headerY, width: slot - 2, size: 22, bold: true)
        }
        for (j, item) in data.series.enumerated() {
            let tone = color(j)
            let rowY = headerY + 40 + CGFloat(j) * seriesStep
            tone.setFill()
            UIBezierPath(ovalIn: CGRect(x: 24, y: rowY + 7, width: 18, height: 18)).fill()
            text(item.name, x: 49, y: rowY, width: 174, size: min(22, seriesStep * 0.75))
            var previous: CGPoint?
            for (i, value) in item.values.enumerated() {
                let x = 230 + CGFloat(i) * slot
                text(plot.valueLabel(j, i), x: x, y: rowY, width: slot - 2, size: min(23, seriesStep * 0.75))
                guard let value else { previous = nil; continue }
                tone.setFill()
                let valueY = y(value)
                if data.kind == .line {
                    let point = CGPoint(x: x + slot / 2, y: valueY)
                    if let previous {
                        cg.setStrokeColor(tone.cgColor)
                        cg.setLineWidth(5)
                        cg.move(to: previous)
                        cg.addLine(to: point)
                        cg.strokePath()
                    }
                    cg.fillEllipse(in: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14))
                    previous = point
                } else if value != 0 {
                    let unit = min(108, slot * 0.78 / seriesCount)
                    let origin = x + slot / 2 + (CGFloat(j) - seriesCount / 2 + 0.06) * unit
                    cg.fill(CGRect(x: origin, y: min(valueY, zero), width: unit * 0.88, height: abs(valueY - zero)))
                }
            }
        }
    }
}
