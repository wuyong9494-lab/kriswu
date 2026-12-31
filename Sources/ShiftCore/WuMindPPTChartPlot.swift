import Foundation

/// One sanitized chart for the editable workbook, the on-device preview and the PDF.
/// Missing values never shift the remaining categories and never become a measured zero.
struct WuMindPPTChartPlot: Sendable {
    let chart: WuMindPPTDeck.ChartData
    let minimum: Double
    let maximum: Double

    init(_ source: WuMindPPTDeck.ChartData) {
        var model = source
        model.categories = source.categories.enumerated().map { index, text in
            let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? "项 \(index + 1)" : label
        }
        model.series = source.series.map { series in
            var item = series
            item.values = source.categories.indices.map { index -> Double? in
                guard series.values.indices.contains(index), let value = series.values[index], value.isFinite else { return nil }
                return value
            }
            return item
        }
        let values = model.series.flatMap { $0.values.compactMap { $0 } }
        let low = min(0, values.min() ?? 0)
        let high = max(0, values.max() ?? 0)
        minimum = low
        maximum = high > low ? high : 1
        // Negative or all-zero data has no valid share of a pie. Preserve it as editable columns.
        if model.kind == .pie && (model.series.count != 1 || low < 0 || high == 0) { model.kind = .bar }
        chart = model
    }

    /// Zero at the top, one at the bottom. Scale first so a huge mixed-sign range stays finite.
    func y(_ value: Double) -> Double {
        let scale = max(abs(minimum), maximum)
        return (maximum / scale - value / scale) / (maximum / scale - minimum / scale)
    }

    func valueLabel(_ series: Int, _ index: Int) -> String {
        let data = chart.series[series]
        guard let value = data.values[index] else { return "—" }
        return WuMindPPTEngine.formatChartValue(value, isPercentage: data.isPercentage == true)
    }

    var pieShares: [Double] {
        guard chart.kind == .pie, let series = chart.series.first else { return [] }
        let weights = series.values.map { ($0 ?? 0) / maximum }
        let total = weights.reduce(0, +)
        return weights.map { $0 / total }
    }
}
