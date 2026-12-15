import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ProfileView: View {
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]
    @Query(sort: \ActivityEvent.date, order: .reverse) private var activity: [ActivityEvent]
    @Query private var binders: [Binder]
    @State private var tab = 0

    var body: some View {
        let own = Ownership(holdings)
        let snapByKey = Dictionary(snapshots.map { ($0.cardKey, $0) }, uniquingKeysWith: { a, _ in a })
        let value = valuation(own: own, snaps: snapByKey)
        let caught = Set(snapshots.filter { own.owns($0.cardKey) }.flatMap(\.dexIds)).count
        let ownedSnaps = snapshots.filter { own.owns($0.cardKey) }

        ScrollView {
            VStack(spacing: 16) {
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [Theme.blue.opacity(0.5), Theme.panel], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                    ZStack {
                        Circle().fill(Theme.bg).frame(width: 104, height: 104)
                        Circle().trim(from: 0, to: max(0.02, own.levelProgress))
                            .stroke(Theme.yellow, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [9, 4]))
                            .rotationEffect(.degrees(-90)).frame(width: 96, height: 96)
                        Circle().fill(Theme.selected).frame(width: 82, height: 82)
                            .overlay(Image(systemName: "moon.stars.fill").font(.system(size: 34)).foregroundStyle(Theme.text))
                        Text("Lv \(own.level)").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.deep)
                            .padding(.horizontal, 8).padding(.vertical, 2).background(Theme.yellow, in: Capsule()).offset(y: 50)
                    }
                    .offset(y: 52)
                }
                .padding(.bottom, 52)

                Text(app.displayName).font(.system(size: 26, weight: .heavy)).foregroundStyle(Theme.text)
                HStack {
                    summary("Joined", app.joined.formatted(date: .abbreviated, time: .omitted))
                    summary("Unique", "\(own.uniqueCards)")
                    summary("Value", app.hideValues ? "••••" : (value.priced == 0 ? "—" : Money.format(cents: value.cents, currency: "USD")))
                }

                Segmented(items: [(0, "Profile"), (1, "Collection"), (2, "More")], selection: $tab)

                switch tab {
                case 0:
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        stat("square.stack.3d.up.fill", "\(own.totalCards)", "Total cards", "physical copies")
                        stat("checkmark.seal.fill", "\(own.uniqueCards)", "Unique printings", "\(own.uniqueVariants) printing+variant")
                        stat("circle.circle", "\(caught)", "Pokédex caught", "of \(SpeciesDB.shared.all.count)")
                        stat("book.closed.fill", "\(binders.count)", "Binders", "saved layouts")
                    }
                    insights(value: value, ownedSnaps: ownedSnaps, own: own)
                    recent
                case 1:
                    if ownedSnaps.isEmpty {
                        EmptyState(icon: "tray", title: "Empty collection", message: "Open any card and tap + to add it. Nothing is added automatically.")
                    } else {
                        CardGridSection(refs: ownedSnaps.map(\.ref))
                    }
                default:
                    moreMenu
                }
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .appDestinations()
    }

    private func valuation(own: Ownership, snaps: [String: CardSnapshot]) -> (cents: Int, priced: Int, total: Int) {
        var cents = 0, priced = 0, total = 0
        for h in holdings where !h.disposed && !h.graded {
            total += 1
            if let c = snaps[h.cardKey]?.usdPrices[h.variantRaw] {
                cents += c * h.quantity
                priced += 1
            }
        }
        total += holdings.filter { !$0.disposed && $0.graded }.count
        return (cents, priced, total)
    }

    private func summary(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 16, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ icon: String, _ value: String, _ label: String, _ sub: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(Theme.yellow).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 20, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text(sub).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func insights(value: (cents: Int, priced: Int, total: Int), ownedSnaps: [CardSnapshot], own: Ownership) -> some View {
        let top = ownedSnaps.compactMap { s -> (CardSnapshot, Int)? in
            guard let c = s.usdPrices.values.max() else { return nil }
            return (s, c)
        }.max { $0.1 < $1.1 }
        VStack(alignment: .leading, spacing: 10) {
            Label("Collection Insights", systemImage: "waveform.path.ecg").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Estimated value").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            Text(app.hideValues ? "••••" : (value.priced == 0 ? "Unavailable" : Money.format(cents: value.cents, currency: "USD")))
                                .font(.system(size: 24, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.green)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text("Priced lots").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            Text("\(value.priced) of \(value.total)").font(.system(size: 16, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
                        }
                    }
                    Text("TCGplayer market prices for raw cards, saved when you add or open a card. Japanese and graded cards have no price source, so they're excluded rather than guessed. No history yet, so no change over time is shown.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    if let topPair = top {
                        let snap = topPair.0
                        let cents = topPair.1
                        Divider().overlay(Theme.border)
                        Text("Highest priced card").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
                        Button { app.open(snap.ref) } label: {
                            HStack(spacing: 12) {
                                CardImage(base: snap.image).frame(width: 60)
                                VStack(alignment: .leading) {
                                    Text(snap.name).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                                    Text("\(snap.setName) · \(snap.localId)").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                                Text(app.hideValues ? "••••" : Money.format(cents: cents, currency: "USD")).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.green)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Recent Activity", systemImage: "clock").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
            Panel(padding: 10) {
                VStack(spacing: 8) {
                    if activity.isEmpty { Text("No activity yet.").foregroundStyle(Theme.secondary).frame(maxWidth: .infinity) }
                    ForEach(activity.prefix(6)) { e in ActivityRow(event: e) }
                    if activity.count > 6 {
                        NavigationLink("View More", value: Route.activity).font(.system(size: 15, weight: .semibold)).padding(.top, 4)
                    }
                }
            }
        }
    }

    private var moreMenu: some View {
        VStack(spacing: 8) {
            moreRow("book.closed.fill", "Binders", .binders)
            moreRow("clock.arrow.circlepath", "Activity log", .activity)
            moreRow("stethoscope", "Catalog health", .catalogHealth)
            moreRow("gearshape.fill", "Settings, backup & data", .settings)
        }
    }

    private func moreRow(_ icon: String, _ title: String, _ route: Route) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(Theme.secondary).frame(width: 30)
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 16).frame(minHeight: 58)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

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
                CardImage(base: event.image).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.action).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(event.cardName).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer()
                Text(event.date, style: .relative).font(.system(size: 12)).foregroundStyle(Theme.secondary)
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
    struct EntryDTO: Codable { var listId: UUID; var cardKey, ref: String; var desired: Int; var targetCents: Int?; var notes: String }
    struct BinderDTO: Codable { var uid: UUID; var name, source, scope: String; var columns, rows: Int; var slots: String }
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
            entries: e.map { .init(listId: $0.listId, cardKey: $0.cardKey, ref: $0.refJSON, desired: $0.desiredQuantity, targetCents: $0.targetCents, notes: $0.notes) },
            binders: b.map { .init(uid: $0.uid, name: $0.name, source: $0.source, scope: $0.langScopeRaw, columns: $0.columns, rows: $0.rows, slots: $0.slotsJSON) })
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PocketArchive-backup-\(stamp).json")
        try enc.encode(file).write(to: url, options: .atomic)
        UserDefaults.standard.set(Date(), forKey: "lastBackup")
        return url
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
            rows.append([x.cardKey, sn?.lang.label ?? "", sn?.name ?? "", sn?.setName ?? "", sn?.localId ?? "", x.variant.label, "\(x.quantity)",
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
            let h = Holding(cardKey: d.cardKey, variant: VariantKind(rawValue: d.variant) ?? .normal, quantity: d.quantity, condition: Condition(rawValue: d.condition) ?? .unknown)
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
            ctx.insert(e)
        }
        for d in file.binders where !existingB.contains(d.uid) {
            let b = Binder(name: d.name, source: d.source, scope: LangScope(rawValue: d.scope) ?? .both, columns: d.columns, rows: d.rows, refs: [])
            b.uid = d.uid; b.slotsJSON = d.slots
            ctx.insert(b)
        }
        try ctx.save()
        return "Restored \(added) holdings, \(newLists.count) lists and \(file.binders.filter { !existingB.contains($0.uid) }.count) binders."
    }
}

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var ctx
    @State private var exportURL: URL?
    @State private var csvURL: URL?
    @State private var importing = false
    @State private var replace = false
    @State private var message: String?
    @State private var cacheBytes: Int64 = 0
    @State private var confirmClear = false

    var body: some View {
        @Bindable var app = app
        Form {
            Section("Profile") {
                TextField("Display name", text: $app.displayName)
                Toggle("Hide monetary values", isOn: $app.hideValues)
            }
            Section("Defaults") {
                Picker("Language", selection: $app.scope) { ForEach(LangScope.allCases) { Text($0.label).tag($0) } }
                Picker("Quick-add condition", selection: $app.quickCondition) { ForEach(Condition.allCases) { Text($0.rawValue).tag($0) } }
            }
            Section("Backup (JSON)") {
                Button("Create backup file") {
                    do { exportURL = try Backup.export(ctx); message = nil } catch { message = "Backup failed: \(error.localizedDescription)" }
                }
                if let exportURL { ShareLink(item: exportURL) { Label("Save \(exportURL.lastPathComponent)", systemImage: "square.and.arrow.up") } }
                if let last = UserDefaults.standard.object(forKey: "lastBackup") as? Date {
                    Text("Last backup created \(last.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundStyle(.secondary)
                }
                Toggle("Replace current data when restoring", isOn: $replace)
                Button("Restore from backup…") { importing = true }
                Text(replace ? "Replace removes current holdings, lists and binders first (a safety backup is written to temporary storage)." : "Merge adds records that aren't already here; restoring the same file twice won't double anything.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Spreadsheet") {
                Button("Export collection as CSV") {
                    do { csvURL = try Backup.exportCSV(ctx) } catch { message = "CSV export failed: \(error.localizedDescription)" }
                }
                if let csvURL { ShareLink(item: csvURL) { Label("Save CSV", systemImage: "tablecells") } }
            }
            Section("Storage") {
                Text("Catalog cache: \(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))")
                Button("Clear catalog cache (keeps your collection)") {
                    Task { await CatalogAPI.shared.clearCache(); cacheBytes = await CatalogAPI.shared.cacheSize() }
                }
                Button("Delete ALL collection data…", role: .destructive) { confirmClear = true }
            }
            Section("About") {
                Text("Pocket Archive keeps your collection on this device only. No account, no ads, no tracking.")
                Text("Card data & prices: TCGdex (tcgdex.dev). Pokédex data & sprites: PokéAPI. Pokémon and card images are © their respective owners; this is an unofficial fan app.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let message { Section { Text(message) } }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Settings")
        .task { cacheBytes = await CatalogAPI.shared.cacheSize() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    message = try Backup.restore(data, replace: replace, in: ctx)
                } catch {
                    message = "Restore failed, nothing was changed: \(error.localizedDescription)"
                    ctx.rollback()
                }
            case .failure(let e):
                message = e.localizedDescription
            }
        }
        .confirmationDialog("Delete all holdings, lists, binders and activity on this device? Export a backup first. The catalog cache is not affected.", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) {
                try? ctx.delete(model: Holding.self)
                try? ctx.delete(model: CardList.self)
                try? ctx.delete(model: ListEntry.self)
                try? ctx.delete(model: Binder.self)
                try? ctx.delete(model: ActivityEvent.self)
                try? ctx.delete(model: CardSnapshot.self)
                try? ctx.save()
                message = "All collection data deleted."
            }
        }
    }
}

struct CatalogHealthView: View {
    @State private var rows: [(String, String)] = []
    @State private var loading = true

    var body: some View {
        List {
            Section("Sources") {
                Text("Cards, sets, images and prices: TCGdex API v2 (open data). English and Japanese catalogs are separate; card keys include the language so they're never merged.")
                Text("Species: \(SpeciesDB.shared.all.count) Pokémon bundled from PokéAPI, generations \(SpeciesDB.shared.generations.first ?? 0)–\(SpeciesDB.shared.generations.last ?? 0).")
            }
            Section("Coverage reported by the provider") {
                if loading { ProgressView() }
                ForEach(rows, id: \.0) { r in
                    HStack { Text(r.0); Spacer(); Text(r.1).foregroundStyle(.secondary).monospacedDigit() }
                }
            }
            Section("Known limits") {
                Text("\"All provider records\" is not the same as \"every release verified\": some Japanese promos, old products and variants may be missing or lack images.")
                Text("Japanese cards have no market price source here. English prices come from TCGplayer and Cardmarket via TCGdex.")
                Text("Variants follow the provider's normal/holo/reverse/1st edition/W promo flags. Stamps and other distribution variants may not be listed.")
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Catalog health")
        .task {
            var out: [(String, String)] = []
            for lang in CardLang.allCases {
                if let series = try? await CatalogAPI.shared.series(lang) {
                    out.append(("\(lang.label) series", "\(series.count)"))
                } else {
                    out.append(("\(lang.label) series", "unavailable offline"))
                }
            }
            let bytes = await CatalogAPI.shared.cacheSize()
            out.append(("Cached catalog data", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))
            rows = out
            loading = false
        }
    }
}
