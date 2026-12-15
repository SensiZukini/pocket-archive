import Foundation

// MARK: - TCGdex variants_detailed decoding

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// TCGplayer block keyed by sub-product ("normal", "holofoil", "reverse-holofoil",
/// "1st-edition-holofoil"…). Keys vary, so they're decoded dynamically.
struct VariantTCGPlayer: Codable, Hashable {
    var updated: String?
    var unit: String?
    var blocks: [String: TCGPlayerPrice] = [:]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        for k in c.allKeys {
            switch k.stringValue {
            case "updated": updated = try? c.decode(String.self, forKey: k)
            case "unit": unit = try? c.decode(String.self, forKey: k)
            default: if let p = try? c.decode(TCGPlayerPrice.self, forKey: k) { blocks[k.stringValue] = p }
            }
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encodeIfPresent(updated, forKey: AnyKey(stringValue: "updated"))
        try c.encodeIfPresent(unit, forKey: AnyKey(stringValue: "unit"))
        for (k, v) in blocks { try c.encode(v, forKey: AnyKey(stringValue: k)) }
    }

    /// Market price of the single block, or nil when several blocks make it ambiguous.
    var marketCents: Int? {
        let vals = blocks.values.compactMap { $0.marketPrice ?? $0.midPrice }.filter { $0 > 0 }
        guard vals.count == 1, let v = vals.first else { return nil }
        return Int((v * 100).rounded())
    }
}

struct VariantPricing: Codable, Hashable {
    var cardmarket: CardmarketPricing?
    var tcgplayer: VariantTCGPlayer?
}

struct VariantDetailed: Codable, Hashable {
    var type: String?
    var subtype: String?
    var size: String?
    var stamp: [String]?
    var foil: String?
    var thirdParty: ThirdParty?
    var pricing: VariantPricing?
}

// MARK: - App-level variant

/// One collectible version of a printing. Only combinations the catalog supplies become variants;
/// nothing is generated as an edition × finish cross product.
struct CardVariant: Identifiable, Hashable {
    var key: String
    var finish: String
    var subtype: String?
    var stamps: [String]
    var foil: String?
    var size: String?
    var fromDetailed: Bool
    var usdCents: Int?
    var eurCents: Int?
    var usdUpdated: String?
    var eurUpdated: String?
    var tcgplayerId: Int?
    var cardmarketId: Int?
    /// True when Cardmarket lists this variant together with another one (same product id).
    var sharedCardmarket = false
    var id: String { key }

    static func canonicalKey(_ v: VariantDetailed) -> String {
        let stamps = (v.stamp ?? []).sorted().joined(separator: ",")
        return "\(v.type ?? "unknown")|\(v.subtype ?? "-")|\(stamps.isEmpty ? "-" : stamps)|\(v.foil ?? "-")|\(v.size ?? "standard")"
    }

    var isFirstEdition: Bool { stamps.contains("1st-edition") || key == VariantKind.firstEdition.rawValue }

    var editionLabel: String {
        if isFirstEdition { return "1st Edition" }
        switch subtype {
        case "unlimited": return "Unlimited"
        case "shadowless": return "Shadowless"
        case "1999-2000-copyright": return "Unlimited · 1999–2000 ©"
        case let s?: return s.replacingOccurrences(of: "-", with: " ").capitalized
        case nil: return "—"
        }
    }

    var finishLabel: String {
        switch finish {
        case "normal": return "Non-holo"
        case "holo": return "Holofoil"
        case "reverse": return "Reverse holo"
        case "unknown": return "Not specified"
        default: return finish.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    var distributionLabel: String {
        var parts: [String] = stamps.filter { $0 != "1st-edition" }.map { Self.stampLabel($0) }
        if let size, size != "standard" { parts.append(size.capitalized) }
        if let foil { parts.append(foil.replacingOccurrences(of: "-", with: " ").capitalized + " foil") }
        return parts.isEmpty ? "Standard" : parts.joined(separator: " · ")
    }

    static func stampLabel(_ s: String) -> String {
        switch s {
        case "w-promo": return "W promo stamp"
        case "pre-release", "prerelease": return "Prerelease stamp"
        case "staff": return "Staff stamp"
        default: return s.replacingOccurrences(of: "-", with: " ").capitalized + " stamp"
        }
    }

    var summary: String {
        [editionLabel == "—" ? nil : editionLabel, finishLabel, distributionLabel == "Standard" ? nil : distributionLabel]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Whether the catalog image can be assumed to show this finish. TCGdex supplies one image
    /// per printing (the base print), so foil-only variants are flagged.
    var imageShowsFinish: Bool { finish == "normal" || finish == "unknown" }
}

extension CardDetail {
    /// The card's variants, from variants_detailed when present, otherwise from the legacy flags.
    var cardVariants: [CardVariant] {
        if let det = variants_detailed, !det.isEmpty {
            var seen = Set<String>()
            var out: [CardVariant] = []
            let cmCounts = Dictionary(det.compactMap { $0.thirdParty?.cardmarket }.map { ($0, 1) }, uniquingKeysWith: +)
            for v in det {
                let k = CardVariant.canonicalKey(v)
                if !seen.insert(k).inserted { continue }
                let cm = v.pricing?.cardmarket
                let trend = (v.type == "normal" ? (cm?.trend ?? cm?.avg) : (cm?.trendHolo ?? cm?.trend ?? cm?.avg))
                out.append(CardVariant(
                    key: k, finish: v.type ?? "unknown", subtype: v.subtype, stamps: (v.stamp ?? []).sorted(),
                    foil: v.foil, size: v.size, fromDetailed: true,
                    usdCents: v.pricing?.tcgplayer?.marketCents,
                    eurCents: trend.flatMap { $0 > 0 ? Int(($0 * 100).rounded()) : nil },
                    usdUpdated: v.pricing?.tcgplayer?.updated, eurUpdated: cm?.updated,
                    tcgplayerId: v.thirdParty?.tcgplayer, cardmarketId: v.thirdParty?.cardmarket,
                    sharedCardmarket: (v.thirdParty?.cardmarket).map { (cmCounts[$0] ?? 0) > 1 } ?? false))
            }
            return out
        }
        return variantKinds.map { k in
            CardVariant(key: k.rawValue, finish: k == .firstEdition || k == .wPromo ? "unknown" : k.rawValue,
                        subtype: nil, stamps: k == .firstEdition ? ["1st-edition"] : (k == .wPromo ? ["w-promo"] : []),
                        foil: nil, size: nil, fromDetailed: false,
                        usdCents: usdCents(for: k), eurCents: eurCents(for: k),
                        usdUpdated: pricing?.tcgplayer?.updated, eurUpdated: pricing?.cardmarket?.updated,
                        tcgplayerId: thirdParty?.tcgplayer, cardmarketId: thirdParty?.cardmarket)
        }
    }
}

enum VariantMigration {
    /// Maps a legacy variant flag ("holo", "firstEdition"…) to exactly one detailed variant.
    /// Returns nil when zero or several variants fit — those holdings are flagged for review,
    /// never guessed.
    static func match(legacy: String, in variants: [CardVariant]) -> CardVariant? {
        guard let kind = VariantKind(rawValue: legacy) else { return nil }
        let detailed = variants.filter(\.fromDetailed)
        guard !detailed.isEmpty else { return nil }
        let fits: [CardVariant]
        switch kind {
        case .normal: fits = detailed.filter { $0.finish == "normal" && !$0.isFirstEdition }
        case .holo: fits = detailed.filter { $0.finish == "holo" && !$0.isFirstEdition }
        case .reverse: fits = detailed.filter { $0.finish == "reverse" }
        case .firstEdition: fits = detailed.filter(\.isFirstEdition)
        case .wPromo: fits = detailed.filter { $0.stamps.contains("w-promo") }
        }
        return fits.count == 1 ? fits[0] : nil
    }

    static func isLegacy(_ key: String) -> Bool { !key.contains("|") }
}
