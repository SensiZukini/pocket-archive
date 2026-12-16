import Foundation
import SwiftData

/// Loads the cards for a binder starting point from the catalog. Only verified curated records are
/// used for cameo and connecting-art sources.
enum BinderSourceLoader {
    struct Result {
        var refs: [CardRef]
        var errors: [String]
        /// For connecting-art binders: one page per group with its own layout, pieces in position.
        var pages: [(BinderPage, [CardRef?])] = []
    }

    @MainActor
    static func load(_ rule: BinderRule, ctx: ModelContext) async -> Result {
        let langs = rule.langs.compactMap(CardLang.init(rawValue:))
        var refs: [CardRef] = []
        var errors: [String] = []
        var seen = Set<String>()
        func add(_ r: CardRef) { if langs.contains(r.lang), PhysicalPolicy.isPhysical(r), seen.insert(r.key).inserted { refs.append(r) } }

        switch rule.kind {
        case .blank:
            break
        case .species:
            for lang in langs {
                for dex in rule.dexIds ?? [] {
                    do { try await CatalogAPI.shared.cards(lang, dexId: dex).map { CardRef(lang: lang, brief: $0) }.forEach(add) }
                    catch { errors.append("\(lang.label): \(error.localizedDescription)") }
                }
            }
            refs = sortedBySetNumber(refs)
        case .artist:
            for lang in langs {
                for credit in rule.credits ?? [] {
                    do { try await CatalogAPI.shared.cards(lang, illustrator: credit).map { CardRef(lang: lang, brief: $0) }.forEach(add) }
                    catch { errors.append("\(lang.label) · \(credit): \(error.localizedDescription)") }
                }
            }
            refs = sortedBySetNumber(refs)
        case .set:
            if let l = rule.setLang.flatMap(CardLang.init(rawValue:)), let id = rule.setId {
                do {
                    let s = try await CatalogAPI.shared.set(l, id)
                    (s.cards ?? []).map { CardRef(lang: l, brief: $0, setName: s.name) }.sorted { naturalLess($0.localId, $1.localId) }.forEach(add)
                } catch { errors.append(error.localizedDescription) }
            }
        case .cameo:
            let records = (rule.dexIds ?? []).flatMap { Cameos.forSpecies($0) }
            let keys = Array(Set(records.flatMap(\.prints))).sorted()
            let r = await fetch(keys: keys, langs: langs)
            r.0.forEach(add); errors += r.1
        case .connecting:
            let groups = rule.groupId.flatMap { ConnectingArt.group(id: $0) }.map { [$0] }
                ?? ConnectingArt.groups.filter { langs.contains($0.lang_) }
            var pages: [(BinderPage, [CardRef?])] = []
            for g in groups where langs.contains(g.lang_) {
                let r = await fetch(keys: g.cards.map(\.key), langs: langs)
                errors += r.1
                let byKey = Dictionary(r.0.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
                var cells = [CardRef?](repeating: nil, count: g.columns * g.rows)
                for m in g.cards where m.row * g.columns + m.col < cells.count { cells[m.row * g.columns + m.col] = byKey[m.key] }
                r.0.forEach(add)
                pages.append((BinderPage(name: g.title, columns: g.columns, rows: g.rows), cells))
            }
            return Result(refs: refs, errors: errors, pages: pages)
        case .wishlist:
            let w = CollectionOps.wishlist(in: ctx)
            let id = w.uid
            let entries = (try? ctx.fetch(FetchDescriptor<ListEntry>(predicate: #Predicate { $0.listId == id }, sortBy: [SortDescriptor(\.addedAt)]))) ?? []
            entries.compactMap(\.ref).forEach(add)
        case .list:
            if let id = rule.listId {
                let entries = (try? ctx.fetch(FetchDescriptor<ListEntry>(predicate: #Predicate { $0.listId == id }, sortBy: [SortDescriptor(\.addedAt)]))) ?? []
                entries.compactMap(\.ref).forEach(add)
            }
        }
        return Result(refs: refs, errors: errors)
    }

    static func fetch(keys: [String], langs: [CardLang]) async -> ([CardRef], [String]) {
        var out: [CardRef] = []
        var errors: [String] = []
        for k in keys {
            guard let (lang, id) = CardRef.parse(key: k), langs.contains(lang) else { continue }
            do { out.append(CardRef(lang: lang, detail: try await CatalogAPI.shared.card(lang, id))) }
            catch { errors.append("\(k): \(error.localizedDescription)") }
        }
        return (out, errors)
    }

    static func sortedBySetNumber(_ refs: [CardRef]) -> [CardRef] {
        // Catalog order within a language (set id then number), English before Japanese.
        refs.sorted { a, b in
            if a.lang != b.lang { return a.lang == .en }
            return a.setId == b.setId ? naturalLess(a.localId, b.localId) : naturalLess(a.setId, b.setId)
        }
    }
}

/// Plan for a new binder, shown as a preview before anything is created.
struct BinderPlan {
    var name: String
    var rule: BinderRule
    var mode: BinderMode
    var scope: LangScope
    var columns: Int
    var rows: Int
    var pref: RepresentativePref
    var printing: PrintingScope
    var slots: [BinderSlot]
    var excluded: [BinderSlot]
    var pages: [BinderPage]

    var cardCount: Int { Set(BinderGenerator.pool(slots: slots, unplaced: []).map(\.key)).count }
    var pocketCount: Int { slots.filter { $0.ref != nil }.count }
    var pageCount: Int { BinderLayout.resolve(stored: pages, columns: columns, rows: rows, slotCount: slots.count).count }

    static func make(name: String, rule: BinderRule, mode: BinderMode, scope: LangScope, columns: Int, rows: Int,
                     pref: RepresentativePref, printing: PrintingScope, source: BinderSourceLoader.Result, own: Ownership) -> BinderPlan {
        let refs = source.refs.filter { scope.langs.contains($0.lang) }
        var slots: [BinderSlot] = []
        var excluded: [BinderSlot] = []
        var pages: [BinderPage] = []
        if !source.pages.isEmpty && mode == .custom {
            for (page, cells) in source.pages {
                pages.append(page)
                slots += cells.map { BinderSlot(ref: $0) }
            }
        } else {
            switch mode {
            case .custom: slots = refs.map { BinderSlot(ref: $0) }
            case .artwork: slots = BinderGenerator.artworkSlots(refs, pref: pref, owned: { own.owns($0) })
            case .printing:
                let r = BinderGenerator.printingSlots(refs, scope: printing)
                slots = r.slots; excluded = r.excluded
            }
        }
        return BinderPlan(name: name, rule: rule, mode: mode, scope: scope, columns: columns, rows: rows, pref: pref,
                          printing: printing, slots: slots, excluded: excluded, pages: pages)
    }

    @MainActor
    func create(in ctx: ModelContext) -> Binder {
        let b = Binder(name: name.isEmpty ? "New binder" : name, source: rule.label, scope: scope, columns: columns, rows: rows, refs: [])
        b.slots = slots
        b.mode = mode
        b.representative = pref
        b.printingScope = printing
        b.rule = rule
        if !pages.isEmpty { b.storedPages = pages }
        ctx.insert(b)
        try? ctx.save()
        return b
    }
}
