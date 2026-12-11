import Foundation
#if canImport(SwiftUI)
import SwiftUI

struct DuelFrameMeterOverlay: View {
    let p1Cells: String
    let p2Cells: String
    let palette: DuelColorblindPalette

    static func fromMoveProfile(
        startup: Int,
        active: Int,
        recovery: Int,
        advantage: Int,
        palette: DuelColorblindPalette
    ) -> DuelFrameMeterOverlay {
        let s = max(0, min(40, startup))
        let a = max(0, min(40 - s, active))
        let r = max(0, min(40 - s - a, recovery))
        let p1Pad = max(0, 40 - s - a - r)
        let p1 = String(repeating: "1", count: s)
            + String(repeating: "2", count: a)
            + String(repeating: "3", count: r)
            + String(repeating: "0", count: p1Pad)

        let stunLen = max(0, min(40 - s, a + r + advantage))
        let p2Pad = max(0, 40 - s - stunLen)
        let p2 = String(repeating: "0", count: s)
            + String(repeating: "4", count: stunLen)
            + String(repeating: "0", count: p2Pad)

        return DuelFrameMeterOverlay(p1Cells: p1, p2Cells: p2, palette: palette)
    }

    var body: some View {
        VStack(spacing: 3) {
            DuelFrameMeterRibbonRow(label: "P1", cells: p1Cells, palette: palette)
            DuelFrameMeterRibbonRow(label: "P2", cells: p2Cells, palette: palette)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.64)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.7))
        .frame(width: 224)
    }
}

private struct DuelFrameMeterRibbonRow: View {
    let label: String
    let cells: String
    let palette: DuelColorblindPalette

    var body: some View {
        let chars = Array(cells.prefix(40))
        HStack(spacing: 1.5) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.75))
                .frame(width: 14, alignment: .leading)
            ForEach(0..<chars.count, id: \.self) { idx in
                Rectangle()
                    .fill(palette.color(forFrameDigit: chars[idx]))
                    .frame(height: 6)
            }
        }
    }
}
#endif
    let palette: DuelColorblindPalette


