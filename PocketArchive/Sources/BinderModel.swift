import Foundation

// MARK: - Binder Studio model
//
// A binder is an ordered, flat list of pockets (`Binder.slots`, kept flat for sync and backup
// compatibility) cut into pages. Every page has its own layout (1–4 columns × 1–4 rows). Pockets
// reference cards; nothing here reads or writes Holding, so arranging a binder never changes inventory.

enum BinderMode: String, CaseIterable, Identifiable, Codable {
    case custom, artwork, printing
    var id: String { rawValue }
    var label: String {
        switch self {
        case .custom: return "Custom"
        case .artwork: return "Unique Artwork"
        case .printing: return "Every Printing"
        }
    }
    var explainer: String {
        switch self {
        case .custom: return "Pockets hold exactly what you place."
        case .artwork: return "One pocket per verified artwork. Any printing of that artwork fills the pocket. Cards are grouped only when CardCorpus lists them as the same painting; anything uncertain keeps its own pocket."
        case .printing: return "Master set: one pocket per documented printing and variant in the catalog. Regular holo and reverse holo are separate pockets. Nothing is combined that the catalog doesn't list."
        }
    }
}

enum RepresentativePref: String, CaseIterable, Identifiable, Codable {
    case owned, japanese, english
    var id: String { rawValue }
    var label: String {
        switch self {
        case .owned: return "Show an owned printing first"
        case .japanese: return "Prefer the Japanese printing"
        case .english: return "Prefer the English printing"
        }
    }
}

/// Which documented printings an Every Printing binder includes.
struct PrintingScope: Codable, Equatable {
    var worlds = false
    var jumbo = false
    var errors = false
}

enum PrintingCategory {
    /// World Championship deck player signatures as recorded in TCGdex variants_detailed.
    static let worldsDeckPlayers: Set<String> = [
        "akira-miyazaki", "chase-moloney", "chris-fulop", "christopher-kan", "curran-hill", "david-cohen",
        "dylan-lefavour", "gabriel-fernandez", "gustavo-wada", "hiroki-yano", "igor-costa", "jason-klaczynski",
        "jason-martinez", "jeremy-maron", "jeremy-scharff-kim", "jesse-parker", "jimmy-ballard",
        "jose-cruz-galindo-resendiz", "jun-hasebe", "kevin-nguyen", "liao-fu-guan", "michael-gonzalez",
        "michael-pramawat", "miska-saari", "mychael-bryan", "paul-atanassov", "reed-weichler", "ross-cawthorn",
        "sakuya-ota", "shao-tong-yen", "shuto-itagaki", "stephen-silvestro", "takashi-yoneda", "tom-roos",
        "tristan-robinson", "tsubasa-nakamura", "tsuguyoshi-yamato", "yuka-furusawa", "yuta-komatsuda", "zachary-bokhari"
    ]

    private static func parts(_ key: String) -> [String] { key.split(separator: "|", omittingEmptySubsequences: false).map(String.init) }

    static func isJumbo(_ key: String) -> Bool { parts(key).count == 5 && parts(key)[4] == "jumbo" }

    static func isError(_ key: String) -> Bool {
        let p = parts(key)
        guard p.count == 5 else { return false }
        let fields = [p[1]] + p[2].split(separator: ",").map(String.init)
        return fields.contains { $0.contains("error") || $0.hasPrefix("missing-") || $0 == "shifted-energy-cost" }
    }

    static func isWorlds(_ key: String) -> Bool {
        let p = parts(key)
        guard p.count == 5 else { return false }
        if p[1] == "gold-border" { return true }
        return p[2].split(separator: ",").map(String.init).contains { $0.hasPrefix("worlds-") || worldsDeckPlayers.contains($0) }
    }

    static func included(_ key: String, in scope: PrintingScope) -> Bool {
        if isJumbo(key) && !scope.jumbo { return false }
        if isError(key) && !scope.errors { return false }
        if isWorlds(key) && !scope.worlds { return false }
        return true
    }
}

struct BinderPage: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String = ""
    var columns: Int
    var rows: Int
    var capacity: Int { max(1, columns) * max(1, rows) }
    var layoutLabel: String { "\(columns)×\(rows)" }

    /// All 16 supported layouts, 1–4 columns × 1–4 rows.
    static let layouts: [(Int, Int)] = (1...4).flatMap { r in (1...4).map { c in (c, r) } }
}

/// Saved source of a binder, used to check for newly catalogued cards ("saved filter").
struct BinderRule: Codable, Hashable {
    enum Kind: String, Codable { case blank, species, artist, cameo, connecting, wishlist, set, list }
    var kind: Kind
    var dexIds: [Int]? = nil
    var credits: [String]? = nil
    var artistId: String? = nil
    var groupId: String? = nil
    var setLang: String? = nil
    var setId: String? = nil
    var listId: UUID? = nil
    var langs: [String] = ["en", "ja"]

    var label: String {
        switch kind {
        case .blank: return "Blank binder"
        case .species: return "Pokémon #\((dexIds ?? []).map(String.init).joined(separator: ", "))"
        case .artist: return "Artist: \((credits ?? []).first ?? "")"
        case .cameo: return "Cameo appearances"
        case .connecting: return "Connecting art"
        case .wishlist: return "Wishlist"
        case .set: return "Set \(setId ?? "")"
        case .list: return "List"
        }
    }
}

extension Binder {
    var mode: BinderMode {
        get { BinderMode(rawValue: modeRaw) ?? .custom }
        set { modeRaw = newValue.rawValue }
    }
    var representative: RepresentativePref {
        get { RepresentativePref(rawValue: representativeRaw) ?? .owned }
        set { representativeRaw = newValue.rawValue }
    }
    var printingScope: PrintingScope {
        get { (try? JSONDecoder().decode(PrintingScope.self, from: Data(optionsJSON.utf8))) ?? PrintingScope() }
        set { optionsJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "" }
    }
    var rule: BinderRule? {
        get { ruleJSON.isEmpty ? nil : try? JSONDecoder().decode(BinderRule.self, from: Data(ruleJSON.utf8)) }
        set { ruleJSON = newValue.flatMap { try? String(data: JSONEncoder().encode($0), encoding: .utf8) } ?? "" }
    }
    var unplaced: [BinderSlot] {
        get { (try? JSONDecoder().decode([BinderSlot].self, from: Data(unplacedJSON.utf8))) ?? [] }
        set { unplacedJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]"; updatedAt = Date() }
    }
    var storedPages: [BinderPage] {
        get { pagesJSON.isEmpty ? [] : (try? JSONDecoder().decode([BinderPage].self, from: Data(pagesJSON.utf8))) ?? [] }
        set { pagesJSON = newValue.isEmpty ? "" : (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? ""; updatedAt = Date() }
    }
    /// Pages covering every pocket: the stored pages, then pages in the binder's default layout.
    var pages: [BinderPage] { BinderLayout.resolve(stored: storedPages, columns: columns, rows: rows, slotCount: slots.count) }

    /// Snapshot of everything the studio can change (undo/redo).
    var studioState: BinderState {
        get { BinderState(slots: slotsJSON, pages: pagesJSON, unplaced: unplacedJSON, mode: modeRaw) }
        set { slotsJSON = newValue.slots; pagesJSON = newValue.pages; unplacedJSON = newValue.unplaced; modeRaw = newValue.mode; updatedAt = Date() }
    }
}

struct BinderState: Equatable {
    var slots: String
    var pages: String
    var unplaced: String
    var mode: String
}

// MARK: - Layout arithmetic

enum BinderLayout {
    static func resolve(stored: [BinderPage], columns: Int, rows: Int, slotCount: Int) -> [BinderPage] {
        var p = stored
        var cap = p.reduce(0) { $0 + $1.capacity }
        while cap < slotCount || p.isEmpty {
            let np = BinderPage(columns: min(4, max(1, columns)), rows: min(4, max(1, rows)))
            p.append(np)
            cap += np.capacity
        }
        return p
    }

    /// Index of the first pocket of each page.
    static func offsets(_ pages: [BinderPage]) -> [Int] {
        var out: [Int] = []
        var o = 0
        for p in pages { out.append(o); o += p.capacity }
        return out
    }

    static func locate(_ index: Int, in pages: [BinderPage]) -> (page: Int, pocket: Int)? {
        var o = 0
        for (i, p) in pages.enumerated() {
            if index < o + p.capacity { return (i, index - o) }
            o += p.capacity
        }
        return nil
    }

    static func pad(_ slots: inout [BinderSlot], to n: Int) {
        while slots.count < n { slots.append(BinderSlot(ref: nil)) }
    }

    static func trimTrailingBlanks(_ slots: inout [BinderSlot]) {
        while let last = slots.last, last.ref == nil, !last.isLocked { slots.removeLast() }
    }
}

// MARK: - Page and pocket operations (pure; the studio applies them with undo)

struct BinderEdit {
    var pages: [BinderPage]
    var slots: [BinderSlot]
    var unplaced: [BinderSlot]
    var message: String? = nil

    init(pages: [BinderPage], slots: [BinderSlot], unplaced: [BinderSlot]) {
        self.pages = pages; self.slots = slots; self.unplaced = unplaced
    }

    private var offsets: [Int] { BinderLayout.offsets(pages) }

    mutating func insertPage(at i: Int, columns: Int, rows: Int) {
        let at = min(max(0, i), pages.count)
        let start = at < pages.count ? offsets[at] : pages.reduce(0) { $0 + $1.capacity }
        let page = BinderPage(columns: columns, rows: rows)
        BinderLayout.pad(&slots, to: start)
        slots.insert(contentsOf: (0..<page.capacity).map { _ in BinderSlot(ref: nil) }, at: start)
        pages.insert(page, at: at)
    }

    mutating func duplicatePage(_ i: Int) {
        guard pages.indices.contains(i) else { return }
        let start = offsets[i], cap = pages[i].capacity
        BinderLayout.pad(&slots, to: start + cap)
        let copy = slots[start..<start + cap].map { s -> BinderSlot in var c = s; c.id = UUID(); c.locked = nil; return c }
        var page = pages[i]
        page.id = UUID()
        page.name = page.name.isEmpty ? "" : page.name + " (copy)"
        slots.insert(contentsOf: copy, at: start + cap)
        pages.insert(page, at: i + 1)
    }

    /// Deleting a page never deletes cards: its cards move to the unplaced tray.
    mutating func deletePage(_ i: Int) {
        guard pages.indices.contains(i), pages.count > 1 else { message = "A binder keeps at least one page."; return }
        let start = offsets[i], cap = pages[i].capacity
        BinderLayout.pad(&slots, to: start + cap)
        let removed = slots[start..<start + cap]
        unplaced += removed.filter { $0.ref != nil }.map { var s = $0; s.locked = nil; return s }
        slots.removeSubrange(start..<start + cap)
        pages.remove(at: i)
        let moved = removed.filter { $0.ref != nil }.count
        message = moved == 0 ? "Page deleted." : "Page deleted. \(moved) card\(moved == 1 ? "" : "s") moved to the unplaced tray."
    }

    mutating func movePage(_ from: Int, to: Int) {
        guard pages.indices.contains(from), pages.indices.contains(to), from != to else { return }
        let start = offsets[from], cap = pages[from].capacity
        BinderLayout.pad(&slots, to: pages.reduce(0) { $0 + $1.capacity })
        let block = Array(slots[start..<start + cap])
        slots.removeSubrange(start..<start + cap)
        let page = pages.remove(at: from)
        pages.insert(page, at: to)
        let newStart = BinderLayout.offsets(pages)[to]
        slots.insert(contentsOf: block, at: newStart)
    }

    mutating func renamePage(_ i: Int, _ name: String) {
        guard pages.indices.contains(i) else { return }
        pages[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Changes one page's layout. `shift` = later pockets flow forward/back so no card leaves the
    /// binder; otherwise later pages stay fixed and pockets that no longer fit go to the tray.
    mutating func setLayout(_ i: Int, columns: Int, rows: Int, shift: Bool) {
        guard pages.indices.contains(i) else { return }
        let start = offsets[i], old = pages[i].capacity
        let newCap = max(1, columns) * max(1, rows)
        pages[i].columns = columns
        pages[i].rows = rows
        guard !shift else { return }
        BinderLayout.pad(&slots, to: start + old)
        if newCap < old {
            let overflow = Array(slots[start + newCap..<start + old])
            unplaced += overflow.filter { $0.ref != nil }
            slots.removeSubrange(start + newCap..<start + old)
            let n = overflow.filter { $0.ref != nil }.count
            if n > 0 { message = "\(n) card\(n == 1 ? "" : "s") moved to the unplaced tray." }
        } else if newCap > old {
            slots.insert(contentsOf: (0..<(newCap - old)).map { _ in BinderSlot(ref: nil) }, at: start + old)
        }
    }

    /// Preview of what `setLayout` would do, for the confirmation text.
    func layoutChangeSummary(_ i: Int, columns: Int, rows: Int, shift: Bool) -> String {
        guard pages.indices.contains(i) else { return "" }
        let old = pages[i].capacity, new = columns * rows
        if new == old { return "Same number of pockets; cards keep their order." }
        let start = offsets[i]
        if shift {
            let laterCards = slots.indices.filter { $0 >= start + min(old, new) && slots[$0].ref != nil }.count
            return new < old
                ? "\(old - new) pockets fewer: \(laterCards) card\(laterCards == 1 ? "" : "s") after this point shift onto later pages."
                : "\(new - old) pockets more: \(laterCards) card\(laterCards == 1 ? "" : "s") after this point shift back onto this page."
        } else {
            let overflow = (start + new..<start + old).filter { $0 < slots.count && slots[$0].ref != nil }.count
            return new < old
                ? "\(old - new) pockets fewer on this page; \(overflow) card\(overflow == 1 ? "" : "s") go to the unplaced tray. Other pages don't move."
                : "\(new - old) blank pockets added to this page. Other pages don't move."
        }
    }

    mutating func swap(_ i: Int, _ j: Int) {
        guard i != j else { return }
        BinderLayout.pad(&slots, to: max(i, j) + 1)
        if slots[i].isLocked || slots[j].isLocked { message = "Unlock the pocket first."; return }
        slots.swapAt(i, j)
    }

    /// Moves pocket `from` to `to` and shifts the pockets in between. Locked pockets stay put.
    mutating func moveShifting(from: Int, to: Int) {
        guard from != to else { return }
        BinderLayout.pad(&slots, to: max(from, to) + 1)
        if slots[from].isLocked || slots[to].isLocked { message = "Unlock the pocket first."; return }
        let free = slots.indices.filter { !slots[$0].isLocked }
        guard let a = free.firstIndex(of: from), let b = free.firstIndex(of: to) else { return }
        var values = free.map { slots[$0] }
        let v = values.remove(at: a)
        values.insert(v, at: b)
        for (k, idx) in free.enumerated() { slots[idx] = values[k] }
    }

    /// Clears a pocket. The card reference is dropped from the arrangement only; inventory is untouched.
    mutating func remove(_ i: Int) {
        guard slots.indices.contains(i) else { return }
        if slots[i].isLocked { message = "Unlock the pocket first."; return }
        slots[i] = BinderSlot(ref: nil)
    }

    mutating func sendToTray(_ i: Int) {
        guard slots.indices.contains(i), slots[i].ref != nil else { return }
        if slots[i].isLocked { message = "Unlock the pocket first."; return }
        var s = slots[i]; s.locked = nil
        unplaced.append(s)
        slots[i] = BinderSlot(ref: nil)
    }

    /// Places a tray card into a pocket; a card already there goes back to the tray.
    mutating func place(trayIndex t: Int, at i: Int) {
        guard unplaced.indices.contains(t) else { return }
        BinderLayout.pad(&slots, to: i + 1)
        if slots[i].isLocked { message = "Unlock the pocket first."; return }
        let incoming = unplaced.remove(at: t)
        if slots[i].ref != nil { unplaced.append(slots[i]) }
        slots[i] = incoming
    }

    mutating func place(_ ref: CardRef, variantKey: String? = nil, at i: Int?) {
        let slot = BinderSlot(ref: ref, variantKey: variantKey)
        if let i {
            BinderLayout.pad(&slots, to: i + 1)
            if slots[i].isLocked { message = "Unlock the pocket first."; return }
            if slots[i].ref != nil { unplaced.append(slots[i]) }
            slots[i] = slot
        } else if let empty = slots.firstIndex(where: { $0.ref == nil && !$0.isLocked }) {
            slots[empty] = slot
        } else {
            slots.append(slot)
        }
    }

    mutating func drop(_ from: Int, _ to: Int, swap doSwap: Bool) {
        if doSwap { swap(from, to) } else { moveShifting(from: from, to: to) }
    }

    /// Unique Artwork: shows another printing of the same artwork in the pocket.
    mutating func setRepresentative(_ i: Int, _ newRep: CardRef) {
        guard slots.indices.contains(i), let old = slots[i].ref, old.key != newRep.key else { return }
        var alts = (slots[i].alts ?? []).filter { $0.key != newRep.key }
        alts.append(old)
        slots[i].ref = newRep
        slots[i].alts = alts
    }

    mutating func toggleLock(_ i: Int) {
        BinderLayout.pad(&slots, to: i + 1)
        slots[i].locked = slots[i].isLocked ? nil : true
    }

    /// Applies a bulk rearrangement to unlocked pockets only; locked pockets keep their index.
    mutating func rearrange(_ transform: ([BinderSlot]) -> [BinderSlot]) {
        let lockedIdx = slots.indices.filter { slots[$0].isLocked }
        let lockedSet = Set(lockedIdx)
        let free = slots.enumerated().filter { !lockedSet.contains($0.offset) }.map(\.element)
        var out = transform(free)
        var result: [BinderSlot] = []
        var k = 0
        let total = max(slots.count, out.count + lockedIdx.count)
        for i in 0..<total {
            if lockedSet.contains(i) { result.append(slots[i]) }
            else if k < out.count { result.append(out[k]); k += 1 }
            else if i < slots.count { result.append(BinderSlot(ref: nil)) }
        }
        out.removeFirst(min(k, out.count))
        result += out
        slots = result
        BinderLayout.trimTrailingBlanks(&slots)
    }
}

// MARK: - Generation for the two collector modes

enum BinderGenerator {
    /// Unique Artwork: one pocket per verified artwork. `artworkId` returns a shared id only for
    /// verified same-painting prints, so every uncertain card keeps its own pocket.
    static func artworkSlots(_ refs: [CardRef], pref: RepresentativePref, owned: (String) -> Bool,
                             artworkId: (String) -> String = ArtworkIndex.id) -> [BinderSlot] {
        var order: [String] = []
        var groups: [String: [CardRef]] = [:]
        for r in refs {
            let a = artworkId(r.key)
            if groups[a] == nil { order.append(a) }
            if !(groups[a]?.contains(where: { $0.key == r.key }) ?? false) { groups[a, default: []].append(r) }
        }
        return order.map { a in
            let members = groups[a] ?? []
            let rep = representative(members, pref: pref, owned: owned)
            let alts = members.filter { $0.key != rep.key }
            return BinderSlot(ref: rep, artwork: a.hasPrefix("card:") ? nil : a, alts: alts.isEmpty ? nil : alts)
        }
    }

    static func representative(_ members: [CardRef], pref: RepresentativePref, owned: (String) -> Bool) -> CardRef {
        let langOrder: (CardRef) -> Int = { r in
            switch pref {
            case .japanese: return r.lang == .ja ? 0 : 1
            case .english: return r.lang == .en ? 0 : 1
            case .owned: return 0
            }
        }
        if pref == .owned, let o = members.first(where: { owned($0.key) }) { return o }
        return members.enumerated().min { a, b in
            let x = langOrder(a.element), y = langOrder(b.element)
            return x == y ? a.offset < b.offset : x < y
        }!.element
    }

    /// Every Printing: one pocket per documented variant. Cards with no offline variant record get a
    /// single pocket for the card itself (labelled as such) rather than invented variants.
    static func printingSlots(_ refs: [CardRef], scope: PrintingScope,
                              variants: (String) -> [String]? = PrintingIndex.variantKeys) -> (slots: [BinderSlot], excluded: [BinderSlot]) {
        var out: [BinderSlot] = []
        var excluded: [BinderSlot] = []
        var seen = Set<String>()
        for r in refs where seen.insert(r.key).inserted {
            guard let keys = variants(r.key), !keys.isEmpty else { out.append(BinderSlot(ref: r)); continue }
            for k in orderedVariants(keys) {
                let s = BinderSlot(ref: r, variantKey: k)
                if PrintingCategory.included(k, in: scope) { out.append(s) } else { excluded.append(s) }
            }
        }
        return (out, excluded)
    }

    /// Base printing first, then finishes; standard size before jumbo.
    static func orderedVariants(_ keys: [String]) -> [String] {
        let rank: [String: Int] = ["normal": 0, "holo": 1, "reverse": 2]
        return keys.enumerated().sorted { a, b in
            let pa = a.element.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let pb = b.element.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let ja = pa.count == 5 && pa[4] == "jumbo" ? 1 : 0, jb = pb.count == 5 && pb[4] == "jumbo" ? 1 : 0
            if ja != jb { return ja < jb }
            let fa = rank[pa.first ?? ""] ?? 3, fb = rank[pb.first ?? ""] ?? 3
            if fa != fb { return fa < fb }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Every card a binder currently references (pockets, artwork alternatives and the tray).
    static func pool(slots: [BinderSlot], unplaced: [BinderSlot]) -> [CardRef] {
        var seen = Set<String>()
        var out: [CardRef] = []
        for s in slots + unplaced {
            for r in [s.ref].compactMap({ $0 }) + (s.alts ?? []) where seen.insert(r.key).inserted { out.append(r) }
        }
        return out
    }

    struct ModeChange {
        var slots: [BinderSlot]
        var toTray: [BinderSlot]
        var before: Int
        var after: Int
    }

    /// Converts the cards a binder already references to another mode. Locked pockets stay where
    /// they are; printings the chosen scope leaves out go to the unplaced tray, never away.
    static func convert(slots: [BinderSlot], unplaced: [BinderSlot], to mode: BinderMode, pref: RepresentativePref,
                        scope: PrintingScope, owned: (String) -> Bool,
                        artworkId: (String) -> String = ArtworkIndex.id,
                        variants: (String) -> [String]? = PrintingIndex.variantKeys) -> ModeChange {
        let lockedKeys = Set(slots.filter(\.isLocked).compactMap { $0.ref?.key })
        let refs = pool(slots: slots, unplaced: unplaced).filter { !lockedKeys.contains($0.key) }
        var generated: [BinderSlot]
        var tray: [BinderSlot] = []
        switch mode {
        case .custom:
            generated = refs.map { BinderSlot(ref: $0) }
        case .artwork:
            generated = artworkSlots(refs, pref: pref, owned: owned, artworkId: artworkId)
        case .printing:
            let r = printingSlots(refs, scope: scope, variants: variants)
            generated = r.slots
            tray = r.excluded
        }
        var edit = BinderEdit(pages: [], slots: slots, unplaced: [])
        edit.rearrange { _ in generated }
        return ModeChange(slots: edit.slots, toTray: tray, before: slots.filter { $0.ref != nil }.count, after: edit.slots.filter { $0.ref != nil }.count)
    }

    /// Cards from a fresh source query that the binder doesn't reference yet (update preview).
    static func newCards(_ fresh: [CardRef], slots: [BinderSlot], unplaced: [BinderSlot]) -> [CardRef] {
        let have = Set(pool(slots: slots, unplaced: unplaced).map(\.key))
        var seen = Set<String>()
        return fresh.filter { !have.contains($0.key) && seen.insert($0.key).inserted }
    }
}

// MARK: - Ownership of a pocket

enum PocketState: Equatable {
    case empty, owned, missing
}

extension BinderSlot {
    /// The printing that fills this pocket: the exact variant for Every Printing, any printing of the
    /// artwork for Unique Artwork, the card itself otherwise.
    func satisfying(_ own: Ownership) -> CardRef? {
        guard let r = ref else { return nil }
        if let v = variantKey { return own.qty(r.key, variantKey: v) > 0 ? r : nil }
        if own.owns(r.key) { return r }
        return (alts ?? []).first { own.owns($0.key) }
    }

    func state(_ own: Ownership) -> PocketState {
        guard ref != nil else { return .empty }
        return satisfying(own) == nil ? .missing : .owned
    }

    var variantLabel: String? { variantKey.map(VariantLabel.describe) }

    var printingCount: Int { ref == nil ? 0 : 1 + (alts?.count ?? 0) }
}
