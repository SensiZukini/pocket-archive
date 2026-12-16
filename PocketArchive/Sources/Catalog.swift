import Foundation

/// Catalog language. Card keys are always "<lang>/<tcgdex card id>" so English and Japanese
/// printings can never be merged by accident.
enum CardLang: String, Codable, CaseIterable, Identifiable {
    case en, ja
    var id: String { rawValue }
    var label: String { self == .en ? "English" : "Japanese" }
    var short: String { self == .en ? "EN" : "JP" }
}

enum LangScope: String, CaseIterable, Identifiable {
    case en, ja, both
    var id: String { rawValue }
    var label: String {
        switch self { case .en: return "English"; case .ja: return "Japanese"; case .both: return "Both" }
    }
    var langs: [CardLang] {
        switch self { case .en: return [.en]; case .ja: return [.ja]; case .both: return [.en, .ja] }
    }
}

// MARK: - TCGdex models (https://tcgdex.dev, open data, v2 API)

struct CardCount: Codable, Hashable {
    var total: Int?
    var official: Int?
}

struct SerieBrief: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var logo: String?
}

struct SetBrief: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var logo: String?
    var symbol: String?
    var cardCount: CardCount?
}

struct SerieDetail: Codable, Hashable {
    var id: String
    var name: String
    var logo: String?
    var releaseDate: String?
    var sets: [SetBrief]?
}

struct Legality: Codable, Hashable {
    var standard: Bool?
    var expanded: Bool?
}

struct CardBrief: Codable, Hashable, Identifiable {
    var id: String
    var localId: String
    var name: String
    var image: String?
}

struct SetDetail: Codable, Hashable {
    var id: String
    var name: String
    var logo: String?
    var symbol: String?
    var releaseDate: String?
    var cardCount: CardCount?
    var serie: SerieBrief?
    var legal: Legality?
    var cards: [CardBrief]?
}

struct Variants: Codable, Hashable {
    var normal: Bool?
    var reverse: Bool?
    var holo: Bool?
    var firstEdition: Bool?
    var wPromo: Bool?
}

struct Attack: Codable, Hashable {
    var cost: [String]?
    var name: String
    var effect: String?
    var damage: FlexibleString?
}

struct Ability: Codable, Hashable {
    var type: String?
    var name: String
    var effect: String?
}

struct TypeValue: Codable, Hashable {
    var type: String
    var value: String?
}

struct ThirdParty: Codable, Hashable {
    var cardmarket: Int?
    var tcgplayer: Int?
}

struct TCGPlayerPrice: Codable, Hashable {
    var lowPrice: Double?
    var midPrice: Double?
    var highPrice: Double?
    var marketPrice: Double?
    var directLowPrice: Double?
}

struct TCGPlayerPricing: Codable, Hashable {
    var updated: String?
    var unit: String?
    var normal: TCGPlayerPrice?
    var holofoil: TCGPlayerPrice?
    var reverseHolofoil: TCGPlayerPrice?
    var firstEditionHolofoil: TCGPlayerPrice?
    var firstEditionNormal: TCGPlayerPrice?
    enum CodingKeys: String, CodingKey {
        case updated, unit, normal, holofoil
        case reverseHolofoil = "reverse-holofoil"
        case firstEditionHolofoil = "1st-edition-holofoil"
        case firstEditionNormal = "1st-edition-normal"
    }
}

struct CardmarketPricing: Codable, Hashable {
    var updated: String?
    var unit: String?
    var avg: Double?
    var low: Double?
    var trend: Double?
    var avgHolo: Double?
    var trendHolo: Double?
    enum CodingKeys: String, CodingKey {
        case updated, unit, avg, low, trend
        case avgHolo = "avg-holo"
        case trendHolo = "trend-holo"
    }
}

struct Pricing: Codable, Hashable {
    var cardmarket: CardmarketPricing?
    var tcgplayer: TCGPlayerPricing?
}

struct CardDetail: Codable, Hashable, Identifiable {
    var id: String
    var localId: String
    var name: String
    var image: String?
    var category: String?
    var illustrator: String?
    var rarity: String?
    var set: SetBrief?
    var variants: Variants?
    var dexId: [Int]?
    var hp: Int?
    var types: [String]?
    var evolveFrom: String?
    var description: String?
    var stage: String?
    var suffix: String?
    var abilities: [Ability]?
    var attacks: [Attack]?
    var weaknesses: [TypeValue]?
    var resistances: [TypeValue]?
    var retreat: Int?
    var effect: String?
    var trainerType: String?
    var energyType: String?
    var regulationMark: String?
    var legal: Legality?
    var updated: String?
    var thirdParty: ThirdParty?
    var pricing: Pricing?
    /// Per-variant records (edition, finish, stamps, pricing). Snake case matches the API.
    var variants_detailed: [VariantDetailed]?
}

/// Decodes either a JSON string or number into a string (attack damage is either "30+" or 30).
struct FlexibleString: Codable, Hashable {
    var value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let d = try? c.decode(Double.self) { value = String(d) }
        else { value = "" }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

// MARK: - Variants and prices

/// One collectible version of a printing. Ownership is tracked per variant.
enum VariantKind: String, Codable, CaseIterable, Identifiable {
    case normal, holo, reverse, firstEdition, wPromo
    var id: String { rawValue }
    var label: String {
        switch self {
        case .normal: return "Normal"
        case .holo: return "Holofoil"
        case .reverse: return "Reverse Holo"
        case .firstEdition: return "1st Edition"
        case .wPromo: return "W Promo Stamp"
        }
    }
    var detail: String {
        switch self {
        case .normal: return "Non-foil print"
        case .holo: return "Holographic artwork"
        case .reverse: return "Foil outside the artwork"
        case .firstEdition: return "1st Edition stamp"
        case .wPromo: return "Black Star \"W\" promo stamp"
        }
    }
    var marker: String {
        switch self {
        case .normal: return "N"; case .holo: return "H"; case .reverse: return "R"; case .firstEdition: return "1"; case .wPromo: return "W"
        }
    }
}

extension CardDetail {
    /// Variants listed by the catalog. If the catalog lists none we fall back to a single Normal entry
    /// and say so in the UI.
    var variantKinds: [VariantKind] {
        guard let v = variants else { return [.normal] }
        var out: [VariantKind] = []
        if v.normal == true { out.append(.normal) }
        if v.holo == true { out.append(.holo) }
        if v.reverse == true { out.append(.reverse) }
        if v.firstEdition == true { out.append(.firstEdition) }
        if v.wPromo == true { out.append(.wPromo) }
        return out.isEmpty ? [.normal] : out
    }

    /// TCGplayer market price in USD cents for an exact variant. Nil means unavailable (never zero).
    func usdCents(for variant: VariantKind) -> Int? {
        guard let tp = pricing?.tcgplayer else { return nil }
        let p: TCGPlayerPrice?
        switch variant {
        case .normal: p = tp.normal
        case .holo: p = tp.holofoil
        case .reverse: p = tp.reverseHolofoil
        case .firstEdition: p = tp.firstEditionHolofoil ?? tp.firstEditionNormal
        case .wPromo: p = nil
        }
        guard let v = p?.marketPrice ?? p?.midPrice, v > 0 else { return nil }
        return Int((v * 100).rounded())
    }

    func eurCents(for variant: VariantKind) -> Int? {
        guard let cm = pricing?.cardmarket else { return nil }
        let v: Double?
        switch variant {
        case .holo, .reverse: v = cm.trendHolo ?? cm.avgHolo
        case .normal: v = cm.trend ?? cm.avg
        default: v = nil
        }
        guard let value = v, value > 0 else { return nil }
        return Int((value * 100).rounded())
    }

    var setId: String { self.set?.id ?? CardBrief.setId(fromCardId: id, localId: localId) }
}

extension CardBrief {
    static func setId(fromCardId id: String, localId: String) -> String {
        let suffix = "-" + localId
        if id.hasSuffix(suffix) { return String(id.dropLast(suffix.count)) }
        if let r = id.range(of: "-", options: .backwards) { return String(id[..<r.lowerBound]) }
        return id
    }
    var setId: String { CardBrief.setId(fromCardId: id, localId: localId) }
}

enum ImageQuality: String { case low, high }

/// Central image-URL rules (mirrors sync/pa_sync/image_urls.py).
/// TCGdex card images: `{base}/{quality}.{ext}`; logos and symbols: `{base}.png`.
/// A URL that already names a file is returned unchanged, so nothing is ever double-suffixed.
enum CardImageURL {
    static func isComplete(_ s: String) -> Bool {
        let path = s.split(separator: "?", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        return [".png", ".webp", ".jpg", ".jpeg", ".gif", ".avif"].contains { path.hasSuffix($0) }
    }
    static func card(_ base: String?, _ q: ImageQuality, ext: String = "png") -> URL? {
        guard let raw = base?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if isComplete(raw) { return URL(string: raw) }
        let b = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        return URL(string: "\(b)/\(q.rawValue).\(ext)")
    }
    /// CardCorpus serves one picture id at fixed widths (AVIF): 480 px for grids, 960 px for detail and print.
    static func cardcorpus(_ id: String, _ q: ImageQuality) -> URL? {
        guard id.count == 32, id.allSatisfy(\.isHexDigit) else { return nil }
        return URL(string: "https://img.cardcorpus.com/s1/\(q == .high ? 960 : 480)/\(id).avif")
    }
    static func asset(_ base: String?) -> URL? {
        guard let raw = base?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        return URL(string: isComplete(raw) ? raw : "\(raw).png")
    }
}

func cardImageURL(_ base: String?, _ q: ImageQuality = .low) -> URL? { CardImageURL.card(base, q) }
func logoURL(_ base: String?) -> URL? { CardImageURL.asset(base) }

enum Money {
    static func format(cents: Int, currency: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        if currency == "JPY" { f.maximumFractionDigits = 0 }
        let major = currency == "JPY" ? Decimal(cents) : Decimal(cents) / 100
        return f.string(from: major as NSDecimalNumber) ?? "\(currency) \(major)"
    }
}

/// Natural ordering for collector numbers ("2" < "10" < "SV10" < "TG01").
func naturalLess(_ a: String, _ b: String) -> Bool {
    a.compare(b, options: [.numeric, .caseInsensitive]) == .orderedAscending
}

// MARK: - API client with offline disk cache

enum CatalogError: LocalizedError {
    case offlineNoCache, http(Int), decode(String)
    var errorDescription: String? {
        switch self {
        case .offlineNoCache: return "You're offline and this page hasn't been cached yet."
        case .http(let code): return "The catalog server responded with HTTP \(code)."
        case .decode(let m): return "Unexpected catalog data: \(m)"
        }
    }
}

actor CatalogAPI {
    static let shared = CatalogAPI()
    private let base = "https://api.tcgdex.net/v2"
    private let session: URLSession
    private let cacheDir: URL
    private var memory: [String: Data] = [:]

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.urlCache = URLCache(memoryCapacity: 30 << 20, diskCapacity: 300 << 20)
        session = URLSession(configuration: cfg)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheDir = caches.appendingPathComponent("catalog", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    private func cacheFile(_ key: String) -> URL {
        let safe = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
        return cacheDir.appendingPathComponent(String(safe.suffix(200)) + ".json")
    }

    /// Fetches JSON. Fresh cache (younger than `maxAge`) is served without a request; on network
    /// failure any cached copy is served so browsing works offline.
    private func data(_ path: String, maxAge: TimeInterval) async throws -> Data {
        if let m = memory[path] { return m }
        let file = cacheFile(path)
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
        let modified = attrs?[.modificationDate] as? Date
        if let modified, Date().timeIntervalSince(modified) < maxAge, let d = try? Data(contentsOf: file) {
            memory[path] = d
            return d
        }
        guard let url = URL(string: base + path) else { throw CatalogError.decode("bad URL") }
        do {
            let (d, resp) = try await session.data(from: url)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw CatalogError.http(http.statusCode)
            }
            try? d.write(to: file, options: .atomic)
            memory[path] = d
            return d
        } catch {
            if let d = try? Data(contentsOf: file) { memory[path] = d; return d }
            if (error as? URLError) != nil { throw CatalogError.offlineNoCache }
            throw error
        }
    }

    private func get<T: Decodable>(_ path: String, maxAge: TimeInterval = 60 * 60 * 24) async throws -> T {
        let d = try await data(path, maxAge: maxAge)
        do { return try JSONDecoder().decode(T.self, from: d) }
        catch { throw CatalogError.decode(String(describing: error).prefix(160).description) }
    }

    func series(_ lang: CardLang) async throws -> [SerieBrief] {
        try await get("/\(lang.rawValue)/series")
    }

    func serie(_ lang: CardLang, _ id: String) async throws -> SerieDetail {
        try await get("/\(lang.rawValue)/series/\(enc(id))")
    }

    func set(_ lang: CardLang, _ id: String) async throws -> SetDetail {
        try await get("/\(lang.rawValue)/sets/\(enc(id))")
    }

    func card(_ lang: CardLang, _ id: String) async throws -> CardDetail {
        try await get("/\(lang.rawValue)/cards/\(enc(id))", maxAge: 60 * 60 * 12)
    }

    func cards(_ lang: CardLang, dexId: Int) async throws -> [CardBrief] {
        try await get("/\(lang.rawValue)/cards?dexId=eq:\(dexId)")
    }

    func cards(_ lang: CardLang, name: String) async throws -> [CardBrief] {
        let q = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+:"))) ?? name
        return try await get("/\(lang.rawValue)/cards?name=\(q)", maxAge: 60 * 60 * 6)
    }

    func cards(_ lang: CardLang, illustrator: String) async throws -> [CardBrief] {
        let q = illustrator.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+:"))) ?? illustrator
        return try await get("/\(lang.rawValue)/cards?illustrator=eq:\(q)")
    }

    /// Illustrator names as the catalog lists them (unnormalized; see ArtistDirectory).
    func illustrators(_ lang: CardLang) async throws -> [String] {
        try await get("/\(lang.rawValue)/illustrators")
    }

    func clearCache() {
        memory.removeAll()
        try? FileManager.default.removeItem(at: cacheDir)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    func cacheSize() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }
}

/// A card reference that is enough to render a tile anywhere (also offline once stored).
struct CardRef: Codable, Hashable, Identifiable {
    var lang: CardLang
    var cardId: String
    var name: String
    var localId: String
    var image: String?
    var setId: String
    var setName: String?
    var key: String { "\(lang.rawValue)/\(cardId)" }
    var id: String { key }

    init(lang: CardLang, cardId: String, name: String, localId: String, image: String?, setId: String, setName: String?) {
        self.lang = lang; self.cardId = cardId; self.name = name; self.localId = localId
        self.image = image; self.setId = setId; self.setName = setName
    }

    init(lang: CardLang, brief: CardBrief, setName: String? = nil) {
        self.init(lang: lang, cardId: brief.id, name: brief.name, localId: brief.localId, image: brief.image, setId: brief.setId, setName: setName)
    }

    init(lang: CardLang, detail: CardDetail) {
        self.init(lang: lang, cardId: detail.id, name: detail.name, localId: detail.localId, image: detail.image, setId: detail.setId, setName: detail.set?.name)
    }

    static func parse(key: String) -> (CardLang, String)? {
        guard let slash = key.firstIndex(of: "/") else { return nil }
        guard let lang = CardLang(rawValue: String(key[..<slash])) else { return nil }
        return (lang, String(key[key.index(after: slash)...]))
    }
}
