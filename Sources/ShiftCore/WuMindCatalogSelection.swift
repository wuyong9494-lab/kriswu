import Foundation

/// Selection is limited to the server's public list. Presence in the price
/// sheet alone never proves that a model can be selected or has been probed.
public enum WuMindCatalogSelection {
    public static func options(_ models: [WuMindCatalogModel]) -> [WuMindCatalogModel] {
        var seen = Set<String>()
        return models.filter { m in
            guard m.enabled, !m.isDeprecated, !m.isPendingPricing,
                  m.probeStatus == "verified" || m.probeStatus == "unverified",
                  !m.id.isEmpty, m.id == m.id.trimmingCharacters(in: .whitespacesAndNewlines),
                  !m.capabilities.isEmpty else { return false }
            if m.supportsChat && m.pricingMode != "token" { return false }
            return seen.insert(m.id).inserted
        }
    }

    /// A default is appropriate only when there has never been a selection.
    public static func current(_ selected: String, in models: [WuMindPricingItem]) -> WuMindPricingItem? {
        selected.isEmpty ? models.first : models.first { $0.id == selected }
    }

    public static func brand(_ id: String, vendor: String?) -> String {
        let lower = id.lowercased()
        if lower.contains("deepseek") { return "deepSeek" }
        if lower.contains("claude") { return "claude" }
        if lower.contains("gemini") { return "gemini" }
        if lower.contains("grok") { return "grok" }
        if lower.hasPrefix("gpt-") || lower.hasPrefix("o3") || lower.hasPrefix("o4") { return "openAI" }
        return vendor ?? "aihubmix"
    }
}
