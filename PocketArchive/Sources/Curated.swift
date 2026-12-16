import Foundation
import SwiftUI

/// Bundled curated data built by `python -m pa_sync curated` from the CardCorpus dataset (CC BY 4.0)
/// and the reviewed files in data/curation. Every value names its source; nothing here is guessed.
enum CuratedData {
    static let attribution = "Card data from CardCorpus (cardcorpus.com), CC BY 4.0"

    static func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func loadObject(_ name: String) -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func picture(_ id: String, width: Int = 480) -> URL? {
        guard id.count == 32, id.allSatisfy(\.isHexDigit) else { return nil }
        return URL(string: "https://img.cardcorpus.com/s1/\(width)/\(id).avif")
    }
}

// MARK: - Names (English first for Japanese cards)

enum NameBasis: String {
    case catalog        // English card: the catalog's own name
    case curated        // CardCorpus englishName for this exact Japanese card
    case corrected      // verified catalog correction (data/curation/catalog_corrections.json)
    case pokedex        // Japanese name is exactly a species name (+ a Latin suffix such as ex, GX, V)
    case none           // no reviewed English name: the Japanese name is shown alone

    var note: String {
        switch self {
        case .catalog: return "Catalog name"
        case .curated: return "English name from CardCorpus's card record"
        case .corrected: return "Verified correction"
        case .pokedex: return "English Pokédex name (the Japanese name is that species' name)"
        case .none: return "No reviewed English name yet"
        }
    }
}

struct CardDisplayName: Equatable {
    var primary: String
    var secondary: String?
    var basis: NameBasis
}

enum CardNames {
    private struct File: Decodable { let names: [String: String] }
    static let curated: [String: String] = CuratedData.load("curated_names", as: File.self)?.names ?? [:]

    /// English name for a Japanese card from a reviewed source, or nil.
    static func english(key: String, name: String) -> (String, NameBasis)? {
        guard key.hasPrefix("ja/") else { return nil }
        if let c = curated[key], !c.isEmpty { return (c, .curated) }
        if let d = derived(fromJapanese: name) { return (d, .pokedex) }
        return nil
    }

    /// Display name: English largest, the original Japanese directly beneath. Display only; the
    /// stored catalog name, the card key and its image never change.
    static func display(key: String, name: String) -> CardDisplayName {
        let original = CatalogCorrections.correctedName(key) ?? name
        guard key.hasPrefix("ja/") else {
            return CardDisplayName(primary: original, secondary: nil, basis: CatalogCorrections.correctedName(key) != nil ? .corrected : .catalog)
        }
        if let (en, basis) = english(key: key, name: original) {
            return CardDisplayName(primary: en, secondary: original, basis: basis)
        }
        return CardDisplayName(primary: original, secondary: nil, basis: .none)
    }

    static func display(_ ref: CardRef) -> CardDisplayName { display(key: ref.key, name: ref.name) }

    /// Japanese cards whose reviewed English name contains the query (search by English name).
    static func keys(matchingEnglish q: String, limit: Int) -> [String] {
        let n = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard n.count >= 3 else { return [] }
        return Array(curated.filter { $0.value.lowercased().contains(n) }.map(\.key).sorted().prefix(limit))
    }

    /// Text used by search so either name finds the card.
    static func searchable(_ ref: CardRef) -> String {
        let d = display(ref)
        return [ref.name, d.primary, d.secondary ?? ""].joined(separator: " ")
    }

    /// "ピカチュウex" -> "Pikachu ex" only when the Japanese name is exactly a species name followed
    /// by nothing or by Latin letters/symbols (ex, GX, V, VMAX, VSTAR, LV.X…). Owner's Pokémon,
    /// Trainers and other names are left alone.
    static func derived(fromJapanese name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard let s = SpeciesDB.shared.all.first(where: { !$0.ja.isEmpty && n.hasPrefix($0.ja) && isLatinSuffix(String(n.dropFirst($0.ja.count))) })
        else { return nil }
        let rest = String(n.dropFirst(s.ja.count)).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? s.en : "\(s.en) \(rest)"
    }

    private static func isLatinSuffix(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { $0.isASCII || $0 == "☆" || $0 == "δ" || $0.value == 0x3000 }
    }
}

/// Two-line card title: English (or catalog) name first, the Japanese original beneath.
struct CardTitle: View {
    let ref: CardRef
    var size: CGFloat = 14
    var lines = 1
    var body: some View {
        let d = CardNames.display(ref)
        VStack(alignment: .leading, spacing: 1) {
            Text(d.primary).font(.pa(size, .bold)).foregroundStyle(Theme.text).lineLimit(lines)
            if let s = d.secondary {
                Text(s).font(.pa(max(10, size - 3))).foregroundStyle(Theme.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(d.secondary.map { "\(d.primary), Japanese name \($0)" } ?? d.primary)
    }
}

// MARK: - Verified catalog corrections

enum CatalogCorrections {
    struct Field: Identifiable { let name: String; let original: String; let corrected: String; var id: String { name } }
    struct Entry { let fields: [Field]; let evidence: String; let status: String; let reviewed: String }

    private static let cards: [String: [String: Any]] = (CuratedData.loadObject("catalog_corrections")?["cards"] as? [String: [String: Any]]) ?? [:]

    private static func text(_ v: Any?) -> String {
        switch v {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let a as [Any]: return a.map { text($0) }.joined(separator: ", ")
        default: return "—"
        }
    }

    static func entry(_ key: String) -> Entry? {
        guard let c = cards[key] else { return nil }
        let f = (c["fields"] as? [String: [String: Any]]) ?? [:]
        let fields = f.keys.sorted().map { k in Field(name: k, original: text(f[k]?["original"]), corrected: text(f[k]?["corrected"])) }
        return Entry(fields: fields, evidence: c["evidence"] as? String ?? "", status: c["status"] as? String ?? "", reviewed: c["reviewed"] as? String ?? "")
    }

    private static func corrected(_ key: String, _ field: String) -> Any? {
        ((cards[key]?["fields"] as? [String: [String: Any]])?[field])?["corrected"]
    }

    static func correctedName(_ key: String) -> String? {
        guard let s = corrected(key, "name") as? String, !s.contains("synthetic") else { return nil }
        return s
    }
    static func printedNumber(_ key: String) -> String? { corrected(key, "printed") as? String }
    static func dexIds(_ key: String) -> [Int]? { (corrected(key, "dexId") as? [NSNumber])?.map(\.intValue) }
}

// MARK: - Artwork identity (Unique Artwork mode)

/// Cards share an artwork only when CardCorpus lists them as prints of the same painting. Every other
/// card is its own artwork, so uncertain equivalence always stays separate.
enum ArtworkIndex {
    private struct File: Decodable { let artwork: [String: String] }
    static let map: [String: String] = CuratedData.load("artwork_index", as: File.self)?.artwork ?? [:]
    private static let members: [String: [String]] = Dictionary(grouping: map.keys, by: { map[$0]! })

    static func id(_ key: String) -> String { map[key] ?? "card:\(key)" }
    static func isShared(_ key: String) -> Bool { map[key] != nil }
    /// Every catalog card printing this artwork (English and Japanese), the card itself included.
    static func prints(of key: String) -> [String] {
        guard let a = map[key] else { return [key] }
        return (members[a] ?? [key]).sorted()
    }
}

// MARK: - Documented printings (Every Printing mode)

enum PrintingIndex {
    private struct File: Decodable { let vocab: [String]; let cards: [String: [Int]] }
    private static let file = CuratedData.load("printings", as: File.self)

    /// The catalog's own variant keys for a card (TCGdex variants_detailed), or nil when unknown offline.
    static func variantKeys(_ key: String) -> [String]? {
        guard let f = file, let ids = f.cards[key] else { return nil }
        return ids.compactMap { $0 < f.vocab.count ? f.vocab[$0] : nil }
    }
}

// MARK: - Connecting art

struct ConnectingGroup: Decodable, Identifiable, Hashable {
    struct Member: Decodable, Hashable { let key: String; let col: Int; let row: Int }
    let id: String
    let type: String        // "adjoining" (one picture split over cards)
    let format: String      // legend | v_union
    let title: String
    let lang: String
    let set: String
    let columns: Int
    let rows: Int
    let rotation: Int?
    let cards: [Member]
    let evidence: String
    let status: String

    var lang_: CardLang { CardLang(rawValue: lang) ?? .en }
    var formatLabel: String { format == "legend" ? "LEGEND (2 halves)" : "V-UNION (4 pieces)" }
    var arrangementNote: String {
        format == "legend"
            ? "Sleeve the halves side by side, top half on the left; the picture reads with the spread turned 90° clockwise."
            : "Sleeve the four pieces as a 2 × 2 block in the order shown."
    }
}

enum ConnectingArt {
    private struct File: Decodable { let groups: [ConnectingGroup] }
    static let groups: [ConnectingGroup] = CuratedData.load("connecting_art", as: File.self)?.groups ?? []
    static func group(id: String) -> ConnectingGroup? { groups.first { $0.id == id } }
    static func groups(containing key: String) -> [ConnectingGroup] { groups.filter { $0.cards.contains { $0.key == key } } }
}

// MARK: - Cameos

struct CameoRecord: Decodable, Identifiable, Hashable {
    let id: String
    let card: String
    let artwork: String
    let dex: Int
    let species: String
    let box: [Double]       // x, y, w, h as fractions of the full card image
    let evidence: String
    let status: String
    let reviewed: String
    let prints: [String]
}

enum Cameos {
    private struct File: Decodable { let records: [CameoRecord] }
    static let records: [CameoRecord] = (CuratedData.load("cameos", as: File.self)?.records ?? []).filter { $0.status == "verified" }
    static func forSpecies(_ dex: Int) -> [CameoRecord] { records.filter { $0.dex == dex } }
    /// True when the species has a verified cameo printed in at least one of the languages.
    static func hasCameo(_ dex: Int, langs: [CardLang]) -> Bool {
        forSpecies(dex).contains { r in r.prints.contains { k in langs.contains { k.hasPrefix($0.rawValue + "/") } } }
    }
    static func forCard(_ key: String) -> [CameoRecord] { records.filter { $0.prints.contains(key) } }
}

// MARK: - Set logos and symbols

enum SetAssets {
    private struct Entry: Decodable { let logo: String?; let symbol: String?; let cc: String? }
    private struct File: Decodable { let sets: [String: Entry]; let series: [String: [String]]? }
    private static let file = CuratedData.load("set_assets", as: File.self)
    private static var sets: [String: Entry] { file?.sets ?? [:] }

    static func logo(_ lang: CardLang, _ setId: String) -> URL? {
        sets["\(lang.rawValue)/\(setId)"]?.logo.flatMap { CuratedData.picture($0, width: 480) }
    }
    static func symbol(_ lang: CardLang, _ setId: String) -> URL? {
        sets["\(lang.rawValue)/\(setId)"]?.symbol.flatMap { CuratedData.picture($0, width: 240) }
    }
    static func setsOfSeries(_ lang: CardLang, _ serie: String) -> [String] { file?.series?["\(lang.rawValue)/\(serie)"] ?? [] }
    static var count: Int { sets.count }
}

/// One registry for series and set imagery, keyed by language and catalog id. Official logos come from
/// the catalog (TCGdex) or CardCorpus's record of the same set; anything else is a labelled, deliberate
/// fallback and is never presented as an official logo.
enum LogoAsset: Equatable {
    case official(URL, source: String)
    case setStrip([URL])          // series without its own logo: logos of its own sets, newest first
    case symbol(URL)              // set without a logo: its set symbol
    case none                     // no imagery: the title below the panel is the label

    var isOfficial: Bool { if case .official = self { return true }; return false }
}

enum LogoRegistry {
    static func set(_ lang: CardLang, _ setId: String, catalogLogo: String?) -> LogoAsset {
        if let u = logoURL(catalogLogo) { return .official(u, source: "TCGdex") }
        if let u = SetAssets.logo(lang, setId) { return .official(u, source: "CardCorpus") }
        if let u = SetAssets.symbol(lang, setId) { return .symbol(u) }
        return .none
    }

    static func serie(_ lang: CardLang, _ serieId: String, catalogLogo: String?) -> LogoAsset {
        if let u = logoURL(catalogLogo) { return .official(u, source: "TCGdex") }
        let urls = SetAssets.setsOfSeries(lang, serieId).reversed().compactMap { SetAssets.logo(lang, $0) }
        return urls.isEmpty ? .none : .setStrip(Array(urls.prefix(3)))
    }
}

/// Renders a LogoAsset with contain-style fitting and padding; never stretched or cropped.
struct LogoView: View {
    let asset: LogoAsset
    var height: CGFloat = 120

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.selected.opacity(0.6), Theme.panel], startPoint: .topLeading, endPoint: .bottom)
            switch asset {
            case .official(let u, _):
                fitted(u).padding(.horizontal, 22).padding(.vertical, 16)
            case .setStrip(let urls):
                VStack(spacing: 4) {
                    HStack(spacing: 10) { ForEach(urls, id: \.self) { fitted($0) } }
                        .padding(.horizontal, 16)
                    Text("Logos of sets in this series").font(.pa(10, .semibold)).foregroundStyle(Theme.secondary)
                }
                .padding(.vertical, 10)
            case .symbol(let u):
                fitted(u).frame(width: height * 0.42, height: height * 0.42)
            case .none:
                Image(systemName: "rectangle.stack").font(.pa(26)).foregroundStyle(Theme.secondary.opacity(0.6))
            }
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }

    private func fitted(_ u: URL) -> some View {
        AsyncImage(url: u) { phase in
            switch phase {
            case .success(let img): img.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            case .failure: Image(systemName: "photo").foregroundStyle(Theme.secondary.opacity(0.5)).onAppear { ImageFailureLog.shared.record(u) }
            default: Color.clear
            }
        }
    }
}

// MARK: - Artist representatives

struct ArtistRep: Decodable, Hashable {
    let name: String
    let key: String
    let picture: String
    let cards: Int
}

enum ArtistReps {
    private struct File: Decodable { let artists: [String: ArtistRep] }
    static let byId: [String: ArtistRep] = CuratedData.load("artist_reps", as: File.self)?.artists ?? [:]
    private static let byName: [String: (String, ArtistRep)] = {
        var m: [String: (String, ArtistRep)] = [:]
        for (id, r) in byId { m[ArtistDirectory.key(r.name)] = (id, r) }
        return m
    }()

    /// Canonical CardCorpus artist matched by an exact normalized credit (never by similarity).
    static func match(_ credit: String) -> (id: String, rep: ArtistRep)? {
        byName[ArtistDirectory.key(credit)].map { (id: $0.0, rep: $0.1) }
    }
}

/// Fixed-geometry crop of the illustration box of a standard full-card picture, used only as an artist
/// thumbnail. It is labelled as a crop and never shown as a card scan.
struct ArtworkCropThumb: View {
    let picture: String?
    let fallback: String
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            if let id = picture, let url = CuratedData.picture(id, width: 480) {
                AsyncImage(url: url) { phase in
                    if case .success(let img) = phase {
                        GeometryReader { geo in
                            // The art box of a standard card sits at about x 8–92 %, y 11–51 % of the picture:
                            // scale so the art box height fills the square, centred horizontally.
                            let side = geo.size.width
                            let h = side / 0.40
                            let w = h * 63 / 88
                            img.resizable().frame(width: w, height: h)
                                .offset(x: -(w - side) / 2, y: -h * 0.11)
                        }
                    } else {
                        initials
                    }
                }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).stroke(Theme.border))
    }

    private var initials: some View {
        Text(fallback).font(.pa(size * 0.4, .heavy)).foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.accent.opacity(0.85))
    }
}
