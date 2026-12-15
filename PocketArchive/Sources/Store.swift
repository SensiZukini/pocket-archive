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

    init(cardKey: String, variant: VariantKind, quantity: Int = 1, condition: Condition = .nm) {
        self.uid = UUID()
        self.cardKey = cardKey
        self.variantRaw = variant.rawValue
        self.quantity = quantity
        self.conditionRaw = condition.rawValue
    }

    var variant: VariantKind { VariantKind(rawValue: variantRaw) ?? .normal }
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
    var priceUpdated: String = ""
    var savedAt: Date = Date()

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
        for v in VariantKind.allCases { if let c = d.usdCents(for: v) { prices[v.rawValue] = c } }
        usdPricesJSON = (try? String(data: JSONEncoder().encode(prices), encoding: .utf8)) ?? "{}"
        priceUpdated = d.pricing?.tcgplayer?.updated ?? ""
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

    init(listId: UUID, ref: CardRef) {
        self.uid = UUID()
        self.listId = listId
        self.cardKey = ref.key
        self.refJSON = (try? String(data: JSONEncoder().encode(ref), encoding: .utf8)) ?? ""
    }

    var ref: CardRef? { try? JSONDecoder().decode(CardRef.self, from: Data(refJSON.utf8)) }
}

/// One binder pocket. An empty `cardKey` is an intentional blank pocket.
struct BinderSlot: Codable, Hashable, Identifiable {
    var id = UUID()
    var ref: CardRef?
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
        [Holding.self, CardSnapshot.self, CardList.self, ListEntry.self, Binder.self, ActivityEvent.self]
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
        return h
    }

    static func decrement(_ h: Holding, ref: CardRef?, in ctx: ModelContext) {
        if h.quantity > 1 {
            h.quantity -= 1
            h.updatedAt = Date()
        } else {
            ctx.delete(h)
        }
        log("Removed \(h.variant.label)", ref: ref, in: ctx)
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
