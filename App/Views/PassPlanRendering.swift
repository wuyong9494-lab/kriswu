import SwiftUI
import UIKit

/// 离屏高性能 CoreGraphics 表格图渲染器（线程安全、零主线程阻塞、8-bit sRGB + 微信扩展安全像素上限）。
enum PassPlanSheetRenderer {
    /// 像素面积上限（~12MP = 48MB RGBA），确保 50~100 行超长表交给微信 Share Extension 时零 OOM 且清晰锐利。
    private static let maxTotalPixels: CGFloat = 12_000_000

    static func render(name: String, rows: [PassPlanRow], layout: PassPlan.Layout?, caption: String) -> UIImage? {
        let table = PassPlan.table(rows, layout: layout)
        guard !table.headers.isEmpty, !table.cells.isEmpty else { return nil }
        let title = PassPlan.title(name: name, rows: rows)
        let urgentColumn = table.headers.firstIndex { $0.contains("应急") }

        let outerPad: CGFloat = 24
        let colPadX: CGFloat = 14
        let rowPadY: CGFloat = 10
        let titleFont = UIFont.systemFont(ofSize: 21, weight: .bold)
        let headerFont = UIFont.systemFont(ofSize: 14, weight: .semibold)
        let cellFont = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        let urgentFont = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold)
        let captionFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

        let colCount = table.headers.count
        var colWidths = Array(repeating: CGFloat(56), count: colCount)
        for c in 0..<colCount {
            let w = (table.headers[c] as NSString).size(withAttributes: [.font: headerFont]).width
            colWidths[c] = max(colWidths[c], ceil(w) + colPadX * 2)
        }
        for rowCells in table.cells {
            for c in 0..<min(colCount, rowCells.count) {
                let text = rowCells[c]
                guard !text.isEmpty else { continue }
                let w = (text as NSString).size(withAttributes: [.font: cellFont]).width
                colWidths[c] = max(colWidths[c], ceil(w) + colPadX * 2)
            }
        }

        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: titleFont]).width)
        let tableWidth = colWidths.reduce(0, +)
        let contentWidth = max(tableWidth, titleWidth)
        let totalWidth = ceil(contentWidth + outerPad * 2)

        let titleHeight = ceil(titleFont.lineHeight)
        let headerRowHeight = ceil(headerFont.lineHeight) + rowPadY * 2
        let dataRowHeight = ceil(cellFont.lineHeight) + rowPadY * 2

        let captionHeight: CGFloat
        if caption.isEmpty {
            captionHeight = 0
        } else {
            let box = (caption as NSString).boundingRect(
                with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: captionFont],
                context: nil
            )
            captionHeight = ceil(box.height) + 14
        }

        let tableHeight = headerRowHeight + CGFloat(table.cells.count) * dataRowHeight
        let totalHeight = ceil(outerPad + titleHeight + 14 + tableHeight + captionHeight + outerPad)
        guard totalWidth > 0, totalHeight > 0 else { return nil }

        let area = totalWidth * totalHeight
        let safeScale = min(CGFloat(2.0), max(CGFloat(1.0), sqrt(maxTotalPixels / max(1, area))))

        let format = UIGraphicsImageRendererFormat()
        format.scale = safeScale
        format.opaque = true
        format.preferredRange = .standard

        let centerParagraph = NSMutableParagraphStyle()
        centerParagraph.alignment = .center
        centerParagraph.lineBreakMode = .byTruncatingTail

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: headerFont,
            .foregroundColor: UIColor(white: 0.12, alpha: 1),
            .paragraphStyle: centerParagraph
        ]
        let cellAttrs: [NSAttributedString.Key: Any] = [
            .font: cellFont,
            .foregroundColor: UIColor.black,
            .paragraphStyle: centerParagraph
        ]
        let urgentAttrs: [NSAttributedString.Key: Any] = [
            .font: urgentFont,
            .foregroundColor: UIColor(red: 0.85, green: 0.12, blue: 0.12, alpha: 1),
            .paragraphStyle: centerParagraph
        ]
        let headerBg = UIColor(red: 0.945, green: 0.96, blue: 0.98, alpha: 1)
        let zebraBg = UIColor(red: 0.98, green: 0.986, blue: 0.994, alpha: 1)
        let dividerColor = UIColor(white: 0.85, alpha: 1)

        return UIGraphicsImageRenderer(size: CGSize(width: totalWidth, height: totalHeight), format: format).image { ctx in
            let cg = ctx.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight))

            // Title
            (title as NSString).draw(
                at: CGPoint(x: outerPad, y: outerPad),
                withAttributes: [.font: titleFont, .foregroundColor: UIColor.black]
            )

            var y = outerPad + titleHeight + 14

            // Header row background & text
            headerBg.setFill()
            cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: headerRowHeight))

            var x = outerPad
            for c in 0..<colCount {
                let colW = colWidths[c]
                let textY = y + (headerRowHeight - headerFont.lineHeight) / 2
                let rect = CGRect(x: x + 4, y: textY, width: max(1, colW - 8), height: ceil(headerFont.lineHeight) + 2)
                (table.headers[c] as NSString).draw(in: rect, withAttributes: headerAttrs)
                x += colW
            }

            dividerColor.setFill()
            cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: 1))
            y += headerRowHeight
            cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: 1))

            // Data rows
            for (rowIdx, cells) in table.cells.enumerated() {
                if rowIdx % 2 == 1 {
                    zebraBg.setFill()
                    cg.fill(CGRect(x: outerPad, y: y + 1, width: tableWidth, height: max(0, dataRowHeight - 1)))
                }
                var cx = outerPad
                for c in 0..<min(colCount, cells.count) {
                    let colW = colWidths[c]
                    let cell = cells[c]
                    if !cell.isEmpty {
                        let compact = cell.filter { !$0.isWhitespace }
                        let isUrgent = (c == urgentColumn) && (compact == "是" || compact == "应急")
                        let font = isUrgent ? urgentFont : cellFont
                        let textY = y + (dataRowHeight - font.lineHeight) / 2
                        let rect = CGRect(x: cx + 4, y: textY, width: max(1, colW - 8), height: ceil(font.lineHeight) + 2)
                        (cell as NSString).draw(in: rect, withAttributes: isUrgent ? urgentAttrs : cellAttrs)
                    }
                    cx += colW
                }
                y += dataRowHeight
                dividerColor.setFill()
                cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: 1))
            }

            // Footer caption
            if !caption.isEmpty {
                let captionRect = CGRect(x: outerPad, y: y + 14, width: contentWidth, height: captionHeight)
                (caption as NSString).draw(
                    with: captionRect,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: captionFont, .foregroundColor: UIColor.black],
                    context: nil
                )
            }
        }
    }
}

/// 发到群里的那张图：白底表格，深色模式下也是白底（群里大家看着一样）
struct PassPlanSheet: View {
    let name: String
    let rows: [PassPlanRow]
    var layout: PassPlan.Layout?
    var caption = ""

    var body: some View {
        let table = PassPlan.table(rows, layout: layout)
        let urgentColumn = table.headers.firstIndex { $0.contains("应急") }
        VStack(alignment: .leading, spacing: 12) {
            Text(PassPlan.title(name: name, rows: rows)).font(.system(size: 20, weight: .bold))
            Grid(alignment: .center, horizontalSpacing: 18, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { _, header in
                        Text(header).font(.system(size: 14, weight: .semibold)).padding(.vertical, 10)
                    }
                }
                ForEach(Array(table.cells.enumerated()), id: \.offset) { _, cells in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(Array(cells.enumerated()), id: \.offset) { c, cell in
                            let value = cell.filter { !$0.isWhitespace }
                            let urgent = c == urgentColumn && (value == "是" || value == "应急")
                            Text(cell).font(.system(size: 14, weight: urgent ? .bold : .regular)).monospacedDigit()
                                .foregroundStyle(urgent ? Color.red : Color.black)
                                .padding(.vertical, 10)
                        }
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
            }
            if !caption.isEmpty {
                Text(caption).font(.system(size: 18, weight: .semibold)).padding(.top, 4)
            }
        }
        .foregroundStyle(Color.black)
        .padding(20)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}

/// 发原图：把从照片上裁下来的几条（表头、这一家的每一行）上下拼成一张，上面标题、下面那句话（线程安全，可后台执行）
enum PassPlanOriginal {
    /// 所有原图出口共用过滤：test 行连原照片切片也不能带入任何一家的图片。
    static func image(name: String, rows: [PassPlanRow], header: PassPlan.Region?,
                      strips: [PassPlan.Region: Data], caption: String) -> UIImage? {
        let included = PassPlan.sendableRows(rows)
        guard !included.isEmpty, let header, let top = strips[header].flatMap(UIImage.init(data:)) else { return nil }
        var pieces = [top]
        for row in included {
            guard let region = row.region, let strip = strips[region].flatMap(UIImage.init(data:)) else { return nil }
            pieces.append(strip)
        }
        return compose(title: PassPlan.originalImageTitle(name: name, rows: included), caption: caption, strips: pieces)
    }

    private static let maxTotalPixels: CGFloat = 12_000_000

    static func compose(title: String, caption: String, strips: [UIImage]) -> UIImage? {
        let width = strips.map(\.size.width).max() ?? 0
        guard width > 0 else { return nil }
        let pad = (width / 50).rounded()
        let titleFont = UIFont.boldSystemFont(ofSize: max(28, width / 36))
        let captionFont = UIFont.systemFont(ofSize: max(26, width / 40), weight: .semibold)
        let heights = strips.map { ($0.size.height * width / max($0.size.width, 1)).rounded() }
        let titleHeight = ceil(titleFont.lineHeight)
        let captionBox = (caption as NSString).boundingRect(with: CGSize(width: width - pad * 2, height: .greatestFiniteMagnitude),
                                                            options: .usesLineFragmentOrigin,
                                                            attributes: [.font: captionFont], context: nil)
        let captionHeight = caption.isEmpty ? 0 : ceil(captionBox.height) + pad
        let total = pad + titleHeight + pad + heights.reduce(0, +) + captionHeight + pad
        guard total > 0 else { return nil }
        let area = width * total
        let safeScale = area > maxTotalPixels ? max(0.35, sqrt(maxTotalPixels / area)) : 1.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = safeScale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: total), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: width, height: total))
            (title as NSString).draw(at: CGPoint(x: pad, y: pad), withAttributes: [.font: titleFont, .foregroundColor: UIColor.black])
            var y = pad + titleHeight + pad
            for (strip, height) in zip(strips, heights) {
                strip.draw(in: CGRect(x: 0, y: y, width: width, height: height))
                y += height
            }
            if !caption.isEmpty {
                (caption as NSString).draw(with: CGRect(x: pad, y: y + pad, width: width - pad * 2, height: ceil(captionBox.height) + 2),
                                           options: .usesLineFragmentOrigin,
                                           attributes: [.font: captionFont, .foregroundColor: UIColor.black], context: nil)
            }
        }
    }
}
