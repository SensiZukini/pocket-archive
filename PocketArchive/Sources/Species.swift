import Foundation

/// National Pokédex species, bundled from PokeAPI's open data (names in English and Japanese,
/// generation, types, height in decimetres, weight in hectograms).
struct Species: Codable, Hashable, Identifiable {
    var id: Int
    var en: String
    var ja: String
    var kana: String
    var gen: Int
    var from: Int?
    var types: [String]
    var h: Int?
    var w: Int?

    var dexLabel: String { String(format: "#%04d", id) }
    var spriteURL: URL? { URL(string: "https://raw.githubusercontent.com/PokeAPI/sprites/master/sprites/pokemon/\(id).png") }
    var artworkURL: URL? { URL(string: "https://raw.githubusercontent.com/PokeAPI/sprites/master/sprites/pokemon/other/official-artwork/\(id).png") }

    var heightText: String? {
        guard let h else { return nil }
        let m = Double(h) / 10
        let inches = m * 39.3701
        return String(format: "%.1f m · %d′%02d″", m, Int(inches) / 12, Int(inches.rounded()) % 12)
    }
    var weightText: String? {
        guard let w else { return nil }
        let kg = Double(w) / 10
        return String(format: "%.1f kg · %.1f lb", kg, kg * 2.20462)
    }
}

final class SpeciesDB {
    static let shared = SpeciesDB()
    let all: [Species]
    private let byId: [Int: Species]
    let generations: [Int]

    private init() {
        var list: [Species] = []
        if let url = Bundle.main.url(forResource: "species", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([Species].self, from: data) {
            list = decoded
        }
        all = list
        byId = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        generations = Array(Set(list.map(\.gen))).sorted()
    }

    func species(_ id: Int) -> Species? { byId[id] }

    func evolutions(of s: Species) -> [Species] {
        all.filter { $0.from == s.id }
    }

    func search(_ q: String) -> [Species] {
        let n = normalize(q)
        guard !n.isEmpty else { return all }
        if let num = Int(n.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) {
            return all.filter { $0.id == num }
        }
        return all.filter { normalize($0.en).contains(n) || normalize($0.ja).contains(n) || normalize($0.kana).contains(n) }
    }

    /// Finds species whose English or Japanese name appears in a piece of text (used by the scanner).
    func speciesMentioned(in text: String) -> [Species] {
        let n = normalize(text)
        return all.filter { s in
            let en = normalize(s.en)
            let ja = normalize(s.ja)
            return (en.count >= 3 && n.contains(en)) || (ja.count >= 2 && n.contains(ja))
        }
        .sorted { max($0.en.count, $0.ja.count * 2) > max($1.en.count, $1.ja.count * 2) }
    }
}

/// Normalizes search text: width folding (full-width → half-width), diacritics, case, and
/// punctuation/space removal. Katakana and hiragana are preserved as typed except width.
func normalize(_ s: String) -> String {
    let lowered = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    let keep = lowered.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value) }
    return String(String.UnicodeScalarView(keep))
}
