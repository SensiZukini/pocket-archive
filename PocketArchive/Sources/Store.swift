import Foundation
import SwiftData

enum Condition: String, Codable, CaseIterable, Identifiable {
    case nm = "NM", lp = "LP", mp = "MP", hp = "HP", damaged = "Damaged", unknown = "Unknown"
    var id: String { rawValue }
}

/// One physical lot of an exact collectible (printing + variant). Several holdings of the same
/// card can differ in condition, grading, cost or location.
@Model
final class Holding {
    var uid: UUID = UUID()
    var cardKey: String = ""
    var variantRaw: String = VariantKind.normal.rawValue
    var quantity: Int = 1
    var conditionRaw: String = Condition.nm.rawValue
    var graded: Bool = false
    var gradingCompany: String = ""
    var grade: String = ""
    var certNumber: String = ""
    var purchaseCents: Int? = nil
    var purchaseCurrency: String = "USD"
    var acquiredAt: Date? = nil
    var seller: String = ""
    var location: String = ""
    var notes: String = ""
    var disposed: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Wants a better copy (Upgrade Tracking).
    var upgradeWanted: Bool = false
    var upgradeTarget: String = ""
    /// Scan session that created this lot (for receipts and undo).
    var scanSessionId: UUID? = nil

    init(cardKey: String, variant: VariantKind, quantity: Int = 1, condition: Condition = .nm) {
        self.uid = UUID()
        self.cardKey = cardKey
        self.variantRaw = variant.rawValue
        self.quantity = quantity
        self.conditionRaw = condition.rawValue
    }

    init(cardKey: String, variantKey: String, quantity: Int = 1, condition: Condition = .nm) {
        self.uid = UUID()
        self.cardKey = cardKey
        self.variantRaw = variantKey
        self.quantity = quantity
        self.conditionRaw = condition.rawValue
    }

    /// Legacy flag view (only meaningful for legacy keys).
    var variant: VariantKind { VariantKind(rawValue: variantRaw) ?? .normal }
    var variantLabel: String { VariantLabel.describe(variantRaw) }
    var needsVariantReview: Bool { VariantMigration.isLegacy(variantRaw) }
    var condition: Condition { Condition(rawValue: conditionRaw) ?? .unknown }
}

/// Locally stored copy of the catalog facts needed to show owned/listed cards offline and to
/// compute stats (species caught, set completion, value) without network calls.
@Model
final class CardSnapshot {
    @Attribute(.unique) var cardKey: String = ""
    var langRaw: String = "en"
    var cardId: String = ""
    var name: String = ""
    var localId: String = ""
    var image: String? = nil
    var setId: String = ""
    var setName: String = ""
    var dexIdsCSV: String = ""
    var rarity: String = ""
    var illustrator: String = ""
    /// Variant raw value -> USD cents (TCGplayer market). Missing key = price unavailable.
    var usdPricesJSON: String = "{}"
    var eurPricesJSON: String = "{}"
    var priceUpdated: String = ""
    var savedAt: Date = Date()
    var hp: Int = 0
    var setOfficial: Int = 0

    init(ref: CardRef) {
        cardKey = ref.key
        langRaw = ref.lang.rawValue
        cardId = ref.cardId
        name = ref.name
        localId = ref.localId
        image = ref.image
        setId = ref.setId
        setName = ref.setName ?? ""
    }

    var lang: CardLang { CardLang(rawValue: langRaw) ?? .en }
    var dexIds: [Int] { dexIdsCSV.split(separator: ",").compactMap { Int($0) } }
    var ref: CardRef { CardRef(lang: lang, cardId: cardId, name: name, localId: localId, image: image, setId: setId, setName: setName) }

    var usdPrices: [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: Data(usdPricesJSON.utf8))) ?? [:]
    }
    var eurPrices: [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: Data(eurPricesJSON.utf8))) ?? [:]
    }
    func price(_ variantKey: String, currency: PriceCurrencyPref) -> Int? {
        currency == .usd ? usdPrices[variantKey] : eurPrices[variantKey]
    }

    func apply(detail d: CardDetail) {
        name = d.name
        localId = d.localId
        image = d.image
        setId = d.setId
        setName = d.set?.name ?? setName
        dexIdsCSV = (d.dexId ?? []).map(String.init).joined(separator: ",")
        rarity = d.rarity ?? ""
        illustrator = d.illustrator ?? ""
        var prices: [String: Int] = [:]
        var eur: [String: Int] = [:]
        // Legacy keys are only priced when the card has no detailed variants (unambiguous).
        if d.variants_detailed?.isEmpty ?? true {
            for v in VariantKind.allCases { if let c = d.usdCents(for: v) { prices[v.rawValue] = c } }
        }
        for v in d.cardVariants {
            if let c = v.usdCents { prices[v.key] = c }
            if let c = v.eurCents { eur[v.key] = c }
        }
        usdPricesJSON = (try? String(data: JSONEncoder().encode(prices), encoding: .utf8)) ?? "{}"
        eurPricesJSON = (try? String(data: JSONEncoder().encode(eur), encoding: .utf8)) ?? "{}"
        priceUpdated = d.pricing?.tcgplayer?.updated ?? ""
        hp = d.hp ?? 0
        setOfficial = d.set?.cardCount?.official ?? 0
        savedAt = Date()
    }
}

enum ListKind: String, Codable, CaseIterable {
    case manual, wishlist, dynamic
    var label: String {
        switch self { case .manual: return "Manual list"; case .wishlist: return "Wishlist"; case .dynamic: return "Master set (rule)" }
    }
}

/// A user list. Dynamic lists store a rule (species + languages) and include newly cataloged
/// matching cards automatically.
@Model
final class CardList {
    var uid: UUID = UUID()
    var name: String = ""
    var kindRaw: String = ListKind.manual.rawValue
    var favorite: Bool = false
    var notes: String = ""
    var ruleDexId: Int? = nil
    var ruleIllustrator: String = ""
    var ruleLangsCSV: String = "en,ja"
    var excludedKeysCSV: String = ""
    var coverImage: String? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(name: String, kind: ListKind) {
        self.uid = UUID()
        self.name = name
        self.kindRaw = kind.rawValue
    }

    var kind: ListKind { ListKind(rawValue: kindRaw) ?? .manual }
    var ruleLangs: [CardLang] { ruleLangsCSV.split(separator: ",").compactMap { CardLang(rawValue: String($0)) } }
    var excludedKeys: Set<String> { Set(excludedKeysCSV.split(separator: ",").map(String.init)) }
}

@Model
final class ListEntry {
    var uid: UUID = UUID()
    var listId: UUID = UUID()
    var cardKey: String = ""
    var refJSON: String = ""
    var desiredQuantity: Int = 1
    var targetCents: Int? = nil
    var targetCurrency: String = "USD"
    var priority: Int = 2
    var notes: String = ""
    var addedAt: Date = Date()
    /// Wishlist target (see Wishlist.swift). All defaulted for lightweight migration.
    var targetKindRaw: String = "printing"
    var variantKey: String = ""
    var artworkId: String = ""
    var languagesCSV: String = ""
    var conditionMin: String = ""
    var fulfilledQty: Int = 0
    var stateRaw: String = "open"
    var historyJSON: String = "[]"
    var updatedAt: Date = Date()

    init(listId: UUID, ref: CardRef) {
        self.uid = UUID()
        self.listId = listId
        self.cardKey = ref.key
        self.refJSON = (try? String(data: JSONEncoder().encode(ref), encoding: .utf8)) ?? ""
    }

    var ref: CardRef? { try? JSONDecoder().decode(CardRef.self, from: Data(refJSON.utf8)) }
}

/// One binder pocket. A nil `ref` is an intentional blank pocket. A pocket only references a card
/// (an exact printing, optionally an exact variant, or an artwork target); it never creates inventory.
struct BinderSlot: Codable, Hashable, Identifiable {
    var id = UUID()
    var ref: CardRef?
    /// Unique Artwork mode: verified shared-artwork id; `alts` are the other printings of it in scope.
    var artwork: String? = nil
    var alts: [CardRef]? = nil
    /// Every Printing mode: the catalog variant key this pocket is for (finish/stamp/edition).
    var variantKey: String? = nil
    /// Locked pockets keep their position through sorting, mode changes and updates.
    var locked: Bool? = nil

    var isLocked: Bool { locked == true }
}

@Model
final class Binder {
    var uid: UUID = UUID()
    var name: String = ""
    var source: String = ""
    var langScopeRaw: String = LangScope.both.rawValue
    var columns: Int = 3
    var rows: Int = 3
    var slotsJSON: String = "[]"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Binder Studio (all defaulted for lightweight migration; see BinderModel.swift).
    var modeRaw: String = "custom"
    var pagesJSON: String = ""
    var unplacedJSON: String = "[]"
    var representativeRaw: String = "owned"
    var optionsJSON: String = ""
    var ruleJSON: String = ""

    init(name: String, source: String, scope: LangScope, columns: Int = 3, rows: Int = 3, refs: [CardRef]) {
        self.uid = UUID()
        self.name = name
        self.source = source
        self.langScopeRaw = scope.rawValue
        self.columns = columns
        self.rows = rows
        self.slots = refs.map { BinderSlot(ref: $0) }
    }

    var pocketsPerPage: Int { max(1, columns * rows) }
    var scope: LangScope { LangScope(rawValue: langScopeRaw) ?? .both }

    var slots: [BinderSlot] {
        get { (try? JSONDecoder().decode([BinderSlot].self, from: Data(slotsJSON.utf8))) ?? [] }
        set {
            slotsJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]"
            updatedAt = Date()
        }
    }
}

@Model
final class ActivityEvent {
    var uid: UUID = UUID()
    var date: Date = Date()
    var action: String = ""
    var cardKey: String = ""
    var cardName: String = ""
    var image: String? = nil

    init(action: String, ref: CardRef?) {
        self.uid = UUID()
        self.action = action
        self.cardKey = ref?.key ?? ""
        self.cardName = ref?.name ?? ""
        self.image = ref?.image
    }
}

enum Schema1 {
    static var models: [any PersistentModel.Type] {
        [Holding.self, CardSnapshot.self, CardList.self, ListEntry.self, Binder.self, ActivityEvent.self,
         CardNote.self, PriceObservation.self, PortfolioSnapshot.self, ProfileRecord.self, ScanSessionRecord.self, ScanItemRecord.self]
    }
}

// MARK: - Collection operations (single place that mutates ownership)

@MainActor
enum CollectionOps {
    static func snapshot(for ref: CardRef, detail: CardDetail?, in ctx: ModelContext) -> CardSnapshot {
        let key = ref.key
        var fd = FetchDescriptor<CardSnapshot>(predicate: #Predicate { $0.cardKey == key })
        fd.fetchLimit = 1
        let snap: CardSnapshot
        if let existing = try? ctx.fetch(fd).first {
            snap = existing
        } else {
            snap = CardSnapshot(ref: ref)
            ctx.insert(snap)
        }
        if let detail { snap.apply(detail: detail) }
        return snap
    }

    @discardableResult
    static func add(_ ref: CardRef, detail: CardDetail?, variant: VariantKind, condition: Condition,
                    quantity: Int = 1, graded: Bool = false, company: String = "", grade: String = "",
                    purchaseCents: Int? = nil, currency: String = "USD", acquired: Date? = nil,
                    location: String = "", notes: String = "", in ctx: ModelContext) -> Holding {
        _ = snapshot(for: ref, detail: detail, in: ctx)
        let key = ref.key
        let vr = variant.rawValue
        let cr = condition.rawValue
        // Merge into an identical plain lot so quick adds don't create clutter.
        let fd = FetchDescriptor<Holding>(predicate: #Predicate {
            $0.cardKey == key && $0.variantRaw == vr && $0.conditionRaw == cr && $0.graded == false && $0.disposed == false
        })
        if !graded, purchaseCents == nil, location.isEmpty, notes.isEmpty,
           let lot = (try? ctx.fetch(fd))?.first(where: { $0.purchaseCents == nil && $0.location.isEmpty && $0.notes.isEmpty }) {
            lot.quantity += quantity
            lot.updatedAt = Date()
            log("Added \(variant.label)", ref: ref, in: ctx)
            try? ctx.save()
            notifyAdded(lot, ref: ref)
            return lot
        }
        let h = Holding(cardKey: key, variant: variant, quantity: quantity, condition: condition)
        h.graded = graded
        h.gradingCompany = company
        h.grade = grade
        h.purchaseCents = purchaseCents
        h.purchaseCurrency = currency
        h.acquiredAt = acquired
        h.location = location
        h.notes = notes
        ctx.insert(h)
        log(graded ? "Added graded \(company) \(grade)" : "Added \(variant.label)", ref: ref, in: ctx)
        try? ctx.save()
        notifyAdded(h, ref: ref)
        return h
    }

    /// Adds by exact variant key (detailed or legacy). Same merge rules as `add`.
    @discardableResult
    static func add(_ ref: CardRef, detail: CardDetail?, variantKey: String, condition: Condition,
                    quantity: Int = 1, scanSession: UUID? = nil, in ctx: ModelContext) -> Holding {
        _ = snapshot(for: ref, detail: detail, in: ctx)
        let key = ref.key
        let cr = condition.rawValue
        let vk = variantKey
        let fd = FetchDescriptor<Holding>(predicate: #Predicate {
            $0.cardKey == key && $0.variantRaw == vk && $0.conditionRaw == cr && $0.graded == false && $0.disposed == false
        })
        if scanSession == nil,
           let lot = (try? ctx.fetch(fd))?.first(where: { $0.purchaseCents == nil && $0.location.isEmpty && $0.notes.isEmpty }) {
            lot.quantity += quantity
            lot.updatedAt = Date()
            log("Added \(VariantLabel.describe(vk))", ref: ref, in: ctx)
            try? ctx.save()
            notifyAdded(lot, ref: ref)
            return lot
        }
        let h = Holding(cardKey: key, variantKey: vk, quantity: quantity, condition: condition)
        h.scanSessionId = scanSession
        ctx.insert(h)
        log(scanSession == nil ? "Added \(VariantLabel.describe(vk))" : "Added from scan", ref: ref, in: ctx)
        try? ctx.save()
        notifyAdded(h, ref: ref)
        return h
    }

    /// Lets the shell offer wishlist fulfillment for a matching copy (never applied automatically).
    static func notifyAdded(_ h: Holding, ref: CardRef) {
        NotificationCenter.default.post(name: .holdingAdded, object: nil, userInfo: [
            "holding": h.uid, "key": h.cardKey, "variant": h.variantRaw, "condition": h.conditionRaw, "name": CardNames.display(ref).primary
        ])
    }

    static func decrement(_ h: Holding, ref: CardRef?, in ctx: ModelContext) {
        if h.quantity > 1 {
            h.quantity -= 1
            h.updatedAt = Date()
        } else {
            ctx.delete(h)
        }
        log("Removed \(h.variantLabel)", ref: ref, in: ctx)
        try? ctx.save()
    }

    static func log(_ action: String, ref: CardRef?, in ctx: ModelContext) {
        ctx.insert(ActivityEvent(action: action, ref: ref))
    }

    static func wishlist(in ctx: ModelContext) -> CardList {
        let raw = ListKind.wishlist.rawValue
        let fd = FetchDescriptor<CardList>(predicate: #Predicate { $0.kindRaw == raw })
        if let w = try? ctx.fetch(fd).first { return w }
        let w = CardList(name: "Wishlist", kind: .wishlist)
        ctx.insert(w)
        try? ctx.save()
        return w
    }

    static func toggleWishlist(_ ref: CardRef, in ctx: ModelContext) {
        let w = wishlist(in: ctx)
        let id = w.uid
        let key = ref.key
        let fd = FetchDescriptor<ListEntry>(predicate: #Predicate { $0.listId == id && $0.cardKey == key })
        if let existing = try? ctx.fetch(fd), !existing.isEmpty {
            existing.forEach { ctx.delete($0) }
        } else {
            ctx.insert(ListEntry(listId: id, ref: ref))
            log("Wishlisted", ref: ref, in: ctx)
        }
        try? ctx.save()
    }

    static func add(_ ref: CardRef, to list: CardList, in ctx: ModelContext) {
        let id = list.uid
        let key = ref.key
        let fd = FetchDescriptor<ListEntry>(predicate: #Predicate { $0.listId == id && $0.cardKey == key })
        if let existing = try? ctx.fetch(fd), !existing.isEmpty { return }
        ctx.insert(ListEntry(listId: id, ref: ref))
        list.updatedAt = Date()
        if list.coverImage == nil { list.coverImage = ref.image }
        try? ctx.save()
    }
}

/// Aggregated read-only view of ownership, derived from holdings (one source of truth).
struct Ownership {
    var qtyByKey: [String: Int] = [:]
    var qtyByKeyVariant: [String: Int] = [:]

    init(_ holdings: [Holding]) {
        for h in holdings where !h.disposed {
            qtyByKey[h.cardKey, default: 0] += h.quantity
            qtyByKeyVariant[h.cardKey + "#" + h.variantRaw, default: 0] += h.quantity
        }
    }

    func qty(_ key: String) -> Int { qtyByKey[key] ?? 0 }
    func qty(_ key: String, _ v: VariantKind) -> Int { qtyByKeyVariant[key + "#" + v.rawValue] ?? 0 }
    func qty(_ key: String, variantKey: String) -> Int { qtyByKeyVariant[key + "#" + variantKey] ?? 0 }
    func owns(_ key: String) -> Bool { qty(key) > 0 }
    var totalCards: Int { qtyByKey.values.reduce(0, +) }
    var uniqueCards: Int { qtyByKey.count }
    var uniqueVariants: Int { qtyByKeyVariant.count }

    /// Collector level: derived only from unique owned card+variant targets, so removing and
    /// re-adding a copy can never farm progress. level = floor(sqrt(unique)) + 1, so level n
    /// needs (n-1)² unique targets.
    var level: Int { Int(Double(uniqueVariants).squareRoot()) + 1 }
    var levelProgress: Double {
        let l = Double(level - 1)
        let lo = l * l, hi = (l + 1) * (l + 1)
        return (Double(uniqueVariants) - lo) / max(1, hi - lo)
    }
}

// MARK: - Variant labels

enum VariantLabel {
    /// Human label for a stored variant key (legacy flag or canonical detailed key).
    static func describe(_ key: String) -> String {
        if let k = VariantKind(rawValue: key) { return k.label }
        let p = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 5 else { return key }
        let v = CardVariant(key: key, finish: p[0], subtype: p[1] == "-" ? nil : p[1],
                            stamps: p[2] == "-" ? [] : p[2].split(separator: ",").map(String.init),
                            foil: p[3] == "-" ? nil : p[3], size: p[4], fromDetailed: true)
        return v.summary
    }
}

// MARK: - Newer models (added in schema v2; all fields have defaults for lightweight migration)

/// Private note on a card (never shared).
@Model
final class CardNote {
    var uid: UUID = UUID()
    var cardKey: String = ""
    var body: String = ""
    var updatedAt: Date = Date()
    init(cardKey: String) { self.uid = UUID(); self.cardKey = cardKey }
}

/// A price quote seen by this device (provider aggregate, not a sale). Unique per
/// card+variant+provider+source update time, so re-opening a card never duplicates history.
@Model
final class PriceObservation {
    var cardKey: String = ""
    var variantKey: String = ""
    var provider: String = ""
    var currency: String = "USD"
    var amountCents: Int = 0
    var sourceUpdated: Date = Date()
    var retrievedAt: Date = Date()
    init(cardKey: String, variantKey: String, provider: String, currency: String, amountCents: Int, sourceUpdated: Date) {
        self.cardKey = cardKey; self.variantKey = variantKey; self.provider = provider
        self.currency = currency; self.amountCents = amountCents; self.sourceUpdated = sourceUpdated
    }
}

/// Daily collection value computed on device from stored prices.
@Model
final class PortfolioSnapshot {
    var day: String = ""
    var currency: String = "USD"
    var pricedCents: Int = 0
    var pricedLots: Int = 0
    var totalLots: Int = 0
    var takenAt: Date = Date()
    init(day: String, currency: String) { self.day = day; self.currency = currency }
}

/// Profile for this account's store.
@Model
final class ProfileRecord {
    var displayName: String = "Collector"
    var handle: String = ""
    var bio: String = ""
    var language: String = "both"
    var avatarFile: String = ""
    var bannerFile: String = ""
    var bannerPaletteRaw: String = ""
    var joined: Date = Date()
    var updatedAt: Date = Date()
    init() {}
}

enum ScanItemState: String, Codable {
    case pending, matched, needsReview, failed, retake, committed, discarded
    var label: String {
        switch self {
        case .pending: return "Processing"; case .matched: return "Strong match"; case .needsReview: return "Needs confirmation"
        case .failed: return "No reliable match"; case .retake: return "Retake recommended"
        case .committed: return "Added"; case .discarded: return "Removed"
        }
    }
}

@Model
final class ScanSessionRecord {
    var uid: UUID = UUID()
    var startedAt: Date = Date()
    var committedAt: Date? = nil
    var statusRaw: String = "open"
    var receiptJSON: String = ""
    init() { self.uid = UUID() }
}

/// One captured card in a scan session. The photo thumbnail stays on this device.
@Model
final class ScanItemRecord {
    var uid: UUID = UUID()
    var sessionId: UUID = UUID()
    var capturedAt: Date = Date()
    var stateRaw: String = ScanItemState.pending.rawValue
    @Attribute(.externalStorage) var thumbnail: Data? = nil
    var ocrText: String = ""
    /// Chosen draft match.
    var refJSON: String = ""
    var variantKey: String = ""
    var finishStatus: String = ""
    var conditionRaw: String = Condition.nm.rawValue
    var quantity: Int = 1
    /// Up to two alternatives (JSON [CardRef]) plus evidence lines.
    var alternativesJSON: String = "[]"
    var evidence: String = ""
    var failure: String = ""
    var committedHoldingId: UUID? = nil
    init(sessionId: UUID) { self.uid = UUID(); self.sessionId = sessionId }

    var state: ScanItemState {
        get { ScanItemState(rawValue: stateRaw) ?? .pending }
        set { stateRaw = newValue.rawValue }
    }
    var ref: CardRef? {
        get { try? JSONDecoder().decode(CardRef.self, from: Data(refJSON.utf8)) }
        set { refJSON = newValue.flatMap { try? String(data: JSONEncoder().encode($0), encoding: .utf8) } ?? "" }
    }
    var alternatives: [CardRef] {
        get { (try? JSONDecoder().decode([CardRef].self, from: Data(alternativesJSON.utf8))) ?? [] }
        set { alternativesJSON = (try? String(data: JSONEncoder().encode(Array(newValue.prefix(2))), encoding: .utf8)) ?? "[]" }
    }
}
