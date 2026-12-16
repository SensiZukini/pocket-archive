import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ActivityRow: View {
    let event: ActivityEvent
    @Environment(AppState.self) private var app
    var body: some View {
        Button {
            if let parsed = CardRef.parse(key: event.cardKey) {
                app.open(CardRef(lang: parsed.0, cardId: parsed.1, name: event.cardName, localId: "", image: event.image, setId: "", setName: nil))
            }
        } label: {
            HStack(spacing: 10) {
                CardImage(key: event.cardKey, base: event.image).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.action).font(.pa(14, .semibold)).foregroundStyle(Theme.text)
                    Text(event.cardName).font(.pa(13)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer()
                Text(event.date, style: .relative).font(.pa(12)).foregroundStyle(Theme.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct ActivityView: View {
    @Query(sort: \ActivityEvent.date, order: .reverse) private var activity: [ActivityEvent]
    var body: some View {
        List(activity) { e in ActivityRow(event: e).listRowBackground(Theme.panel) }
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("Activity")
    }
}

// MARK: - Settings, backup, catalog health

struct BackupFile: Codable {
    var format = "pocket-archive-backup"
    var version = 1
    var exportedAt = Date()
    var holdings: [HoldingDTO]
    var snapshots: [SnapshotDTO]
    var lists: [ListDTO]
    var entries: [EntryDTO]
    var binders: [BinderDTO]

    struct HoldingDTO: Codable { var uid: UUID; var cardKey, variant, condition: String; var quantity: Int; var graded: Bool; var company, grade, cert: String; var purchaseCents: Int?; var currency: String; var acquiredAt: Date?; var seller, location, notes: String; var disposed: Bool; var createdAt: Date }
    struct SnapshotDTO: Codable { var cardKey, name, localId, setId, setName: String; var image: String?; var dexIds: String }
    struct ListDTO: Codable { var uid: UUID; var name, kind: String; var favorite: Bool; var notes: String; var ruleDexId: Int?; var ruleLangs, excluded: String; var cover: String?; var createdAt: Date }
    struct EntryDTO: Codable {
        var listId: UUID; var cardKey, ref: String; var desired: Int; var targetCents: Int?; var notes: String
        var priority: Int? = nil; var currency: String? = nil; var variantKey: String? = nil; var target: ListEntry.SyncTarget? = nil
    }
    struct BinderDTO: Codable {
        var uid: UUID; var name, source, scope: String; var columns, rows: Int; var slots: String
        var pages: String? = nil; var mode: String? = nil; var unplaced: String? = nil
        var representative: String? = nil; var options: String? = nil; var rule: String? = nil
    }
}

@MainActor
enum Backup {
    static func export(_ ctx: ModelContext) throws -> URL {
        let h = try ctx.fetch(FetchDescriptor<Holding>())
        let s = try ctx.fetch(FetchDescriptor<CardSnapshot>())
        let l = try ctx.fetch(FetchDescriptor<CardList>())
        let e = try ctx.fetch(FetchDescriptor<ListEntry>())
        let b = try ctx.fetch(FetchDescriptor<Binder>())
        let file = BackupFile(
            holdings: h.map { .init(uid: $0.uid, cardKey: $0.cardKey, variant: $0.variantRaw, condition: $0.conditionRaw, quantity: $0.quantity, graded: $0.graded, company: $0.gradingCompany, grade: $0.grade, cert: $0.certNumber, purchaseCents: $0.purchaseCents, currency: $0.purchaseCurrency, acquiredAt: $0.acquiredAt, seller: $0.seller, location: $0.location, notes: $0.notes, disposed: $0.disposed, createdAt: $0.createdAt) },
            snapshots: s.map { .init(cardKey: $0.cardKey, name: $0.name, localId: $0.localId, setId: $0.setId, setName: $0.setName, image: $0.image, dexIds: $0.dexIdsCSV) },
            lists: l.map { .init(uid: $0.uid, name: $0.name, kind: $0.kindRaw, favorite: $0.favorite, notes: $0.notes, ruleDexId: $0.ruleDexId, ruleLangs: $0.ruleLangsCSV, excluded: $0.excludedKeysCSV, cover: $0.coverImage, createdAt: $0.createdAt) },
            entries: e.map { .init(listId: $0.listId, cardKey: $0.cardKey, ref: $0.refJSON, desired: $0.desiredQuantity, targetCents: $0.targetCents, notes: $0.notes, priority: $0.priority, currency: $0.targetCurrency, variantKey: $0.variantKey, target: $0.syncTarget) },
            binders: b.map { .init(uid: $0.uid, name: $0.name, source: $0.source, scope: $0.langScopeRaw, columns: $0.columns, rows: $0.rows, slots: $0.slotsJSON,
                                       pages: $0.pagesJSON, mode: $0.modeRaw, unplaced: $0.unplacedJSON,
                                       representative: $0.representativeRaw, options: $0.optionsJSON, rule: $0.ruleJSON) })
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PocketArchive-backup-\(stamp).json")
        try enc.encode(file).write(to: url, options: .atomic)
        UserDefaults.standard.set(Date(), forKey: "lastBackup")
        return url
    }

    /// Writes a backup into Application Support/<folder> (kept on device, listed in Settings).
    @discardableResult
    static func writeBackup(_ ctx: ModelContext, folder: String, prefix: String) throws -> URL {
        let tmp = try export(ctx)
        let dir = AccountManager.accountDirectory(AccountManager.currentID).appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = dir.appendingPathComponent("\(prefix)-\(stamp).json")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: tmp, to: dest)
        return dest
    }

    /// One recoverable backup before the first ownership migration of a given kind.
    static func safetyBackupOnce(_ ctx: ModelContext, reason: String) {
        let key = "safetyBackup.\(AccountManager.currentID).\(reason)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        if (try? writeBackup(ctx, folder: "Backups", prefix: "before-\(reason)")) != nil {
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    static func localBackups() -> [URL] {
        let dir = AccountManager.accountDirectory(AccountManager.currentID).appendingPathComponent("Backups", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func exportCSV(_ ctx: ModelContext) throws -> URL {
        let h = try ctx.fetch(FetchDescriptor<Holding>())
        let s = Dictionary(try ctx.fetch(FetchDescriptor<CardSnapshot>()).map { ($0.cardKey, $0) }, uniquingKeysWith: { a, _ in a })
        func cell(_ v: String) -> String {
            var t = v
            if let f = t.first, "=+-@".contains(f) { t = "'" + t } // spreadsheet formula safety
            return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var rows = ["card_key,language,name,set,number,variant,quantity,condition,graded,grader,grade,purchase_amount,currency,acquired,location,notes,status"]
        for x in h {
            let sn = s[x.cardKey]
            let amount = x.purchaseCents.map { x.purchaseCurrency == "JPY" ? "\($0)" : String(format: "%.2f", Double($0) / 100) } ?? ""
            rows.append([x.cardKey, sn?.lang.label ?? "", sn?.name ?? "", sn?.setName ?? "", sn?.localId ?? "", x.variantLabel, "\(x.quantity)",
                         x.condition.rawValue, x.graded ? "yes" : "no", x.gradingCompany, x.grade, amount, x.purchaseCurrency,
                         x.acquiredAt.map { ISO8601DateFormatter().string(from: $0) } ?? "", x.location, x.notes, x.disposed ? "sold/traded" : "owned"]
                .map(cell).joined(separator: ","))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PocketArchive-collection.csv")
        // UTF-8 BOM so spreadsheet apps read Japanese names correctly.
        try (Data([0xEF, 0xBB, 0xBF]) + Data(rows.joined(separator: "\r\n").utf8)).write(to: url, options: .atomic)
        return url
    }

    /// Restores a backup. Merge skips records whose IDs already exist (so importing the same file
    /// twice never doubles quantities); replace removes current data first.
    static func restore(_ data: Data, replace: Bool, in ctx: ModelContext) throws -> String {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let file = try dec.decode(BackupFile.self, from: data)
        guard file.format == "pocket-archive-backup" else { throw CocoaError(.fileReadCorruptFile) }
        if replace {
            _ = try? export(ctx) // safety copy in temporary storage
            try ctx.delete(model: Holding.self)
            try ctx.delete(model: CardList.self)
            try ctx.delete(model: ListEntry.self)
            try ctx.delete(model: Binder.self)
        }
        let existingH = Set(try ctx.fetch(FetchDescriptor<Holding>()).map(\.uid))
        let existingL = Set(try ctx.fetch(FetchDescriptor<CardList>()).map(\.uid))
        let existingB = Set(try ctx.fetch(FetchDescriptor<Binder>()).map(\.uid))
        let existingS = Set(try ctx.fetch(FetchDescriptor<CardSnapshot>()).map(\.cardKey))
        var added = 0
        for d in file.holdings where !existingH.contains(d.uid) {
            let h = Holding(cardKey: d.cardKey, variantKey: d.variant, quantity: d.quantity, condition: Condition(rawValue: d.condition) ?? .unknown)
            h.uid = d.uid; h.graded = d.graded; h.gradingCompany = d.company; h.grade = d.grade; h.certNumber = d.cert
            h.purchaseCents = d.purchaseCents; h.purchaseCurrency = d.currency; h.acquiredAt = d.acquiredAt
            h.seller = d.seller; h.location = d.location; h.notes = d.notes; h.disposed = d.disposed; h.createdAt = d.createdAt
            ctx.insert(h); added += 1
        }
        for d in file.snapshots where !existingS.contains(d.cardKey) {
            guard let parsed = CardRef.parse(key: d.cardKey) else { continue }
            let snap = CardSnapshot(ref: CardRef(lang: parsed.0, cardId: parsed.1, name: d.name, localId: d.localId, image: d.image, setId: d.setId, setName: d.setName))
            snap.dexIdsCSV = d.dexIds
            ctx.insert(snap)
        }
        var newLists: Set<UUID> = []
        for d in file.lists where !existingL.contains(d.uid) {
            let l = CardList(name: d.name, kind: ListKind(rawValue: d.kind) ?? .manual)
            l.uid = d.uid; l.favorite = d.favorite; l.notes = d.notes; l.ruleDexId = d.ruleDexId
            l.ruleLangsCSV = d.ruleLangs; l.excludedKeysCSV = d.excluded; l.coverImage = d.cover; l.createdAt = d.createdAt
            ctx.insert(l); newLists.insert(d.uid)
        }
        for d in file.entries where newLists.contains(d.listId) {
            guard let ref = try? JSONDecoder().decode(CardRef.self, from: Data(d.ref.utf8)) else { continue }
            let e = ListEntry(listId: d.listId, ref: ref)
            e.desiredQuantity = d.desired; e.targetCents = d.targetCents; e.notes = d.notes
            if let p = d.priority { e.priority = p }
            if let c = d.currency { e.targetCurrency = c }
            e.variantKey = d.variantKey ?? ""; e.apply(d.target)
            ctx.insert(e)
        }
        for d in file.binders where !existingB.contains(d.uid) {
            let b = Binder(name: d.name, source: d.source, scope: LangScope(rawValue: d.scope) ?? .both, columns: d.columns, rows: d.rows, refs: [])
            b.uid = d.uid; b.slotsJSON = d.slots
            b.pagesJSON = d.pages ?? ""; b.modeRaw = d.mode ?? "custom"; b.unplacedJSON = d.unplaced ?? "[]"
            b.representativeRaw = d.representative ?? "owned"; b.optionsJSON = d.options ?? ""; b.ruleJSON = d.rule ?? ""
            ctx.insert(b)
        }
        try ctx.save()
        return "Restored \(added) holdings, \(newLists.count) lists and \(file.binders.filter { !existingB.contains($0.uid) }.count) binders."
    }
}

