import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// MARK: - Binder list

struct BindersView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Binder.updatedAt, order: .reverse) private var binders: [Binder]
    @State private var showNew = false
    @State private var confirmDelete: Binder?
    @State private var openBinder: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TitlePill(title: "Binders", systemImage: "book.closed")
                Text("Binders arrange cards into pages. Arranging never changes your collection: a pocket only points at a card.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                Button { showNew = true } label: { Label("New binder", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("new-binder")
                if binders.isEmpty {
                    EmptyState(icon: "book.closed", title: "No binders yet", message: "Start blank, from a Pokémon, an artist, cameos, connecting art or your wishlist.")
                }
                ForEach(binders) { b in
                    NavigationLink(value: Route.binder(b.uid)) {
                        let slots = b.slots
                        HStack(spacing: 12) {
                            Image(systemName: "book.closed.fill").font(.pa(26)).foregroundStyle(Theme.accent)
                                .frame(width: 50, height: 50).background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(b.name).font(.pa(16, .bold)).foregroundStyle(Theme.text)
                                Text("\(slots.filter { $0.ref != nil }.count) pockets filled · \(b.pages.count) pages · \(b.mode.label) · \(b.scope.label)")
                                    .font(.pa(12)).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                        }
                        .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("Delete binder…", role: .destructive) { confirmDelete = b } }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Binders")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showNew) { BinderStartSheet(onCreate: { openBinder = $0 }) }
        .navigationDestination(item: $openBinder) { BinderDetailView(binderId: $0) }
        .confirmationDialog("Delete this binder?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Delete binder", role: .destructive) { if let b = confirmDelete { ctx.delete(b); try? ctx.save() }; confirmDelete = nil }
        } message: { Text("Only the arrangement is deleted. Cards in your collection are not affected.") }
    }
}

// MARK: - Starting points

enum BinderStart: String, CaseIterable, Identifiable {
    case blank, species, artist, cameo, connecting, wishlist
    var id: String { rawValue }
    var label: String {
        switch self {
        case .blank: return "Blank"
        case .species: return "Pokémon"
        case .artist: return "Artist"
        case .cameo: return "Cameo"
        case .connecting: return "Connecting art"
        case .wishlist: return "Wishlist"
        }
    }
    var icon: String {
        switch self {
        case .blank: return "square.dashed"
        case .species: return "hare"
        case .artist: return "paintbrush.pointed"
        case .cameo: return "eye"
        case .connecting: return "square.grid.2x2"
        case .wishlist: return "heart"
        }
    }
}

/// New-binder flow. Every start shows a count preview before the binder is created.
struct BinderStartSheet: View {
    var preset: BinderRule? = nil
    var presetName: String = ""
    var presetRefs: [CardRef]? = nil
    var presetMode: BinderMode? = nil
    var onCreate: ((UUID) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @State private var start: BinderStart = .blank
    @State private var name = ""
    @State private var mode: BinderMode = .artwork
    @State private var scope: LangScope = .both
    @State private var layout = "3x3"
    @State private var pref: RepresentativePref = .owned
    @State private var printing = PrintingScope()
    @State private var query = ""
    @State private var dex: Int?
    @State private var artist: String?
    @State private var groupId: String?
    @State private var source: BinderSourceLoader.Result?
    @State private var loading = false
    @State private var initialized = false

    private var rule: BinderRule? {
        if let preset { var r = preset; r.langs = scope.langs.map(\.rawValue); return r }
        let langs = scope.langs.map(\.rawValue)
        switch start {
        case .blank: return BinderRule(kind: .blank, langs: langs)
        case .species: return dex.map { BinderRule(kind: .species, dexIds: [$0], langs: langs) }
        case .artist: return artist.map { BinderRule(kind: .artist, credits: [$0], artistId: ArtistReps.match($0)?.id, langs: langs) }
        case .cameo: return dex.map { BinderRule(kind: .cameo, dexIds: [$0], langs: langs) }
        case .connecting: return BinderRule(kind: .connecting, groupId: groupId, langs: langs)
        case .wishlist: return BinderRule(kind: .wishlist, langs: langs)
        }
    }

    var body: some View {
        let own = Ownership(holdings)
        let dims = layout.split(separator: "x").compactMap { Int($0) }
        let plan: BinderPlan? = rule.flatMap { r -> BinderPlan? in
            guard let src = source ?? (r.kind == .blank ? BinderSourceLoader.Result(refs: [], errors: []) : nil) else { return nil }
            return BinderPlan.make(name: name, rule: r, mode: r.kind == .blank ? .custom : mode, scope: scope, columns: dims.first ?? 3, rows: dims.last ?? 3,
                                   pref: pref, printing: printing, source: src, own: own)
        }
        NavigationStack {
            Form {
                if preset == nil {
                    Section("Start from") {
                        Picker("Start", selection: $start) {
                            ForEach(BinderStart.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                        }
                        .pickerStyle(.navigationLink)
                        startDetails
                    }
                }
                Section("Name") { TextField("Binder name", text: $name) }
                Section("Language") {
                    Picker("Cards", selection: $scope) {
                        Text("English").tag(LangScope.en); Text("Japanese").tag(LangScope.ja); Text("English + Japanese").tag(LangScope.both)
                    }
                    .pickerStyle(.segmented)
                }
                if rule?.kind != .blank {
                    Section {
                        Picker("Mode", selection: $mode) { ForEach(BinderMode.allCases) { Text($0.label).tag($0) } }
                        Text(mode.explainer).font(.footnote).foregroundStyle(.secondary)
                        if mode == .artwork {
                            Picker("Pocket shows", selection: $pref) { ForEach(RepresentativePref.allCases) { Text($0.label).tag($0) } }
                        }
                        if mode == .printing {
                            Toggle("Include World Championship deck and Worlds-stamped printings", isOn: $printing.worlds)
                            Toggle("Include jumbo cards", isOn: $printing.jumbo)
                            Toggle("Include documented error printings", isOn: $printing.errors)
                        }
                    } header: { Text("Binder mode") }
                }
                Section("Default page layout") {
                    Picker("Layout", selection: $layout) {
                        ForEach(1...4, id: \.self) { r in
                            ForEach(1...4, id: \.self) { c in Text("\(c) × \(r) (\(c * r) pockets)").tag("\(c)x\(r)") }
                        }
                    }
                    Text("Each page can use its own layout later.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Preview") {
                    if loading { ProgressView("Loading cards…") }
                    if let errs = source?.errors, !errs.isEmpty {
                        ForEach(errs.prefix(3), id: \.self) { Text($0).font(.footnote).foregroundStyle(.red) }
                    }
                    if let plan {
                        LabeledContent("Cards found", value: "\(plan.cardCount)")
                        LabeledContent(plan.mode == .artwork ? "Artwork pockets" : "Pockets", value: "\(plan.pocketCount)")
                        LabeledContent("Pages", value: "\(plan.pageCount)")
                        if plan.mode == .artwork {
                            let shared = plan.slots.filter { ($0.alts?.count ?? 0) > 0 }.count
                            Text("\(shared) pockets have more than one printing of the same artwork.").font(.footnote)
                        }
                        if !plan.excluded.isEmpty {
                            Text("\(plan.excluded.count) printings left out by the options above.").font(.footnote).foregroundStyle(.secondary)
                        }
                        LabeledContent("Already owned", value: "\(plan.slots.filter { $0.state(own) == .owned }.count)")
                    } else if !loading && rule != nil && rule?.kind != .blank {
                        Button("Load preview") { Task { await loadSource() } }
                    } else if rule == nil {
                        Text("Choose what the binder starts from.").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("New binder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        guard let plan else { return }
                        let b = plan.create(in: ctx)
                        dismiss()
                        onCreate?(b.uid)
                    }
                    .disabled(plan == nil)
                    .accessibilityIdentifier("create-binder")
                }
            }
            .onChange(of: scope) { _, _ in if preset == nil { source = nil } }
            .onChange(of: start) { _, _ in source = nil }
            .onChange(of: dex) { _, _ in source = nil }
            .onChange(of: artist) { _, _ in source = nil }
            .onChange(of: groupId) { _, _ in source = nil }
            .task {
                guard !initialized else { return }
                initialized = true
                scope = app.scope
                name = presetName
                if let presetMode { mode = presetMode }
                if let presetRefs { source = BinderSourceLoader.Result(refs: presetRefs, errors: []) }
                else if preset != nil { await loadSource() }
            }
        }
    }

    @ViewBuilder
    private var startDetails: some View {
        switch start {
        case .blank:
            Text("An empty binder. Add pages and place cards yourself.").font(.footnote).foregroundStyle(.secondary)
        case .species:
            TextField("Search Pokémon (English or 日本語)", text: $query)
            ForEach(SpeciesDB.shared.search(query).prefix(query.count >= 2 ? 6 : 0)) { s in
                Button { dex = s.id; if name.isEmpty || name.hasSuffix(" binder") { name = "\(s.en) binder" } } label: {
                    HStack { Text("#\(s.id) \(s.en) · \(s.ja)"); Spacer(); if dex == s.id { Image(systemName: "checkmark") } }
                }
            }
            Text("Unique Artwork = one pocket per artwork. Every Printing = the master set.").font(.footnote).foregroundStyle(.secondary)
        case .artist:
            TextField("Artist name as credited", text: $query)
            let matches = ArtistReps.byId.values.filter { query.count >= 2 && $0.name.localizedCaseInsensitiveContains(query) }.sorted { $0.name < $1.name }.prefix(8)
            ForEach(Array(matches), id: \.self) { r in
                Button { artist = r.name; if name.isEmpty || name.hasSuffix(" binder") { name = "\(r.name) binder" } } label: {
                    HStack { Text(r.name); Spacer(); if artist == r.name { Image(systemName: "checkmark") } }
                }
            }
            if query.count >= 2 && !matches.contains(where: { $0.name == query }) {
                Button("Use “\(query)” exactly as credited") { artist = query; name = "\(query) binder" }
            }
            Text("Artists are matched by their exact credit. Similar-looking names are never merged.").font(.footnote).foregroundStyle(.secondary)
        case .cameo:
            let dexes = Array(Set(Cameos.records.map(\.dex))).sorted()
            ForEach(dexes, id: \.self) { d in
                let s = SpeciesDB.shared.species(d)
                Button { dex = d; name = "\(s?.en ?? "#\(d)") cameos" } label: {
                    HStack { Text("\(s?.en ?? "#\(d)") · \(Cameos.forSpecies(d).count) verified"); Spacer(); if dex == d { Image(systemName: "checkmark") } }
                }
            }
            Text("Only verified cameo records are used; coverage is incomplete.").font(.footnote).foregroundStyle(.secondary)
        case .connecting:
            Picker("Group", selection: $groupId) {
                Text("All verified groups").tag(String?.none)
                ForEach(ConnectingArt.groups) { g in Text("\(g.title) (\(g.lang_.short))").tag(Optional(g.id)) }
            }
            Text("Choose Custom mode to keep each group in its connecting arrangement, one group per page.").font(.footnote).foregroundStyle(.secondary)
        case .wishlist:
            Text("Every card on your wishlist, in the order you added them.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func loadSource() async {
        guard let r = rule, r.kind != .blank else { return }
        loading = true
        source = await BinderSourceLoader.load(r, ctx: ctx)
        loading = false
    }
}

// MARK: - Studio

enum PlacementMode: String, CaseIterable { case swap, insert }

struct BinderDetailView: View {
    let binderId: UUID
    @Environment(\.modelContext) private var ctx
    @Environment(AppState.self) private var app
    @Query private var binders: [Binder]
    @Query private var holdings: [Holding]
    @Query private var lists: [CardList]
    @Query private var entries: [ListEntry]
    @State private var page = 0
    @State private var selected: Int?
    @State private var selectedTray: Int?
    @State private var placement: PlacementMode = .swap
    @State private var undo: [BinderState] = []
    @State private var redo: [BinderState] = []
    @State private var message: String?
    @State private var showPDF = false
    @State private var showPicker = false
    @State private var showMode = false
    @State private var showUpdates = false
    @State private var showMoveTo: Int?
    @State private var detail: Int?
    @State private var pageMenu: PageSheet?
    @State private var pending: BinderChange?
    @State private var renaming = false
    @State private var newName = ""
    @State private var overview = false

    struct PageSheet: Identifiable { let index: Int; var id: Int { index } }

    var body: some View {
        if let b = binders.first(where: { $0.uid == binderId }) {
            content(b)
        } else {
            EmptyState(icon: "trash", title: "Binder deleted", message: "")
        }
    }

    private var wishedKeys: Set<String> {
        let wl = Set(lists.filter { $0.kind == .wishlist }.map(\.uid))
        return Set(entries.filter { wl.contains($0.listId) }.map(\.cardKey))
    }

    @ViewBuilder
    private func content(_ b: Binder) -> some View {
        let slots = b.slots
        let pages = b.pages
        let offsets = BinderLayout.offsets(pages)
        let own = Ownership(holdings)
        let filled = slots.filter { $0.ref != nil }
        let owned = filled.filter { $0.state(own) == .owned }.count
        let current = min(page, pages.count - 1)
        let tray = b.unplaced
        let wished = wishedKeys

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.name).font(.pa(24, .heavy)).foregroundStyle(Theme.text)
                    Text("\(owned) of \(filled.count) pockets filled from your collection · \(pages.count) pages · \(b.mode.label) · \(b.scope.label)")
                        .font(.pa(13)).foregroundStyle(Theme.secondary)
                    ProgressLine(value: filled.isEmpty ? 0 : Double(owned) / Double(filled.count), gradient: [Theme.green, Theme.green])
                    Label("Changes save automatically. Arranging never changes your collection.", systemImage: "checkmark.icloud")
                        .font(.pa(11)).foregroundStyle(Theme.secondary)
                }

                toolbarRow(b)

                if let message {
                    Text(message).font(.pa(13, .semibold)).foregroundStyle(Theme.text)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.selected, in: RoundedRectangle(cornerRadius: 10))
                        .onTapGesture { self.message = nil }
                }

                pageStrip(b, pages: pages, offsets: offsets, slots: slots, own: own, current: current)

                Segmented(items: [(false, "Page"), (true, "All pages")], selection: $overview, compact: true)

                if overview {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                        ForEach(pages.indices, id: \.self) { p in
                            Button { page = p; overview = false } label: {
                                VStack(spacing: 4) {
                                    miniPage(pages[p], start: offsets[p], slots: slots, own: own)
                                    Text(pageTitle(pages[p], p)).font(.pa(11)).foregroundStyle(Theme.secondary).lineLimit(1)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    pageHeader(b, pages: pages, current: current)
                    pageGrid(b, page: pages[current], start: offsets[current], slots: slots, own: own, wished: wished)
                    selectionBar(b, slots: slots)
                    Segmented(items: [(PlacementMode.swap, "Drop swaps cards"), (PlacementMode.insert, "Drop inserts & shifts")], selection: $placement, compact: true)
                        .accessibilityLabel("Placement mode")
                    Text(hint).font(.pa(12)).foregroundStyle(Theme.secondary)
                }

                trayView(b, tray: tray, own: own)
                legend
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Binder Studio")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { applyUndo(b) } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(undo.isEmpty).accessibilityLabel("Undo")
                Button { applyRedo(b) } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(redo.isEmpty).accessibilityLabel("Redo")
                Menu {
                    Button("Rename binder") { newName = b.name; renaming = true }
                    Button("Change mode…") { showMode = true }
                    if b.rule != nil && b.rule?.kind != .blank { Button("Check for new cards…") { showUpdates = true } }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("More binder actions")
            }
        }
        .alert("Rename binder", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { let n = newName.trimmingCharacters(in: .whitespaces); if !n.isEmpty { b.name = n; b.updatedAt = Date(); try? ctx.save() } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showPDF) { BinderPrintSheet(binder: b, own: own) }
        .sheet(isPresented: $showPicker) {
            BinderCardPicker(scope: b.scope, printingMode: b.mode == .printing) { ref, variant in
                edit(b) { $0.place(ref, variantKey: variant, at: selected) }
                selected = nil
            }
        }
        .sheet(isPresented: $showMode) {
            BinderModeSheet(binder: b, own: own) { change, mode, pref, scope in
                edit(b) { e in e.slots = change.slots; e.unplaced += change.toTray }
                b.mode = mode; b.representative = pref; b.printingScope = scope
                try? ctx.save()
                message = change.toTray.isEmpty ? "Switched to \(mode.label)." : "Switched to \(mode.label). \(change.toTray.count) printings left out by the options are in the unplaced tray."
            }
        }
        .sheet(isPresented: $showUpdates) {
            BinderUpdateSheet(binder: b) { newSlots, toTray in
                edit(b) { e in if toTray { e.unplaced += newSlots } else { e.slots += newSlots } }
                message = "\(newSlots.count) new pocket\(newSlots.count == 1 ? "" : "s") added \(toTray ? "to the unplaced tray" : "at the end")."
            }
        }
        .sheet(item: Binding(get: { showMoveTo.map { PageSheet(index: $0) } }, set: { showMoveTo = $0?.index })) { s in
            MovePocketSheet(pages: pages, slots: slots, from: s.index) { target in
                edit(b) { e in e.drop(s.index, target, swap: placement == .swap) }
                if let loc = BinderLayout.locate(target, in: pages) { page = loc.page }
                selected = nil
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { detail.map { PageSheet(index: $0) } }, set: { detail = $0?.index })) { s in
            if s.index < slots.count {
                PocketDetailSheet(slot: slots[s.index], index: s.index, own: own) { newRep in
                    edit(b) { e in e.setRepresentative(s.index, newRep) }
                }
            }
        }
        .sheet(item: $pageMenu) { s in
            PageSettingsSheet(binder: b, index: s.index) { change in
                edit(b, change)
            } onDelete: {
                edit(b) { $0.deletePage(s.index) }
                page = max(0, min(page, b.pages.count - 1))
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $pending) { change in
            BinderChangePreview(change: change, per: b.pocketsPerPage) {
                edit(b) { e in e.slots = change.after }
                pending = nil
            } cancel: { pending = nil }
            .presentationDetents([.medium, .large])
        }
    }

    private var hint: String {
        if selectedTray != nil { return "Tap a pocket to place the tray card there." }
        if let s = selected { return "Pocket \(s + 1) selected. Tap another pocket to \(placement == .swap ? "swap with it" : "move it there and shift the rest"), or use the buttons." }
        return "Tap a pocket to select it, long-press and drag to move it, or use Move to… for another page."
    }

    // MARK: Pieces

    private func toolbarRow(_ b: Binder) -> some View {
        HStack(spacing: 8) {
            Button { showPicker = true } label: { Label("Add cards", systemImage: "plus.rectangle.on.rectangle") }
                .buttonStyle(PrimaryButtonStyle())
            Button { showPDF = true } label: { Label("Print", systemImage: "printer") }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: 120)
            Menu {
                Button("Sort by set & number") { propose(b, "Sort by set & number") { s in s.sort { a, c in
                    guard let x = a.ref, let y = c.ref else { return a.ref != nil }
                    if x.lang != y.lang { return x.lang == .en }
                    return x.setId == y.setId ? naturalLess(x.localId, y.localId) : naturalLess(x.setId, y.setId)
                } } }
                Button("Pair English/Japanese by number") { propose(b, "Pair English/Japanese by number") { s in s.sort { a, c in
                    guard let x = a.ref, let y = c.ref else { return a.ref != nil }
                    return x.localId == y.localId ? x.lang == .en : naturalLess(x.localId, y.localId)
                } } }
                Button("Remove blank pockets") { propose(b, "Remove blank pockets") { s in s.removeAll { $0.ref == nil } } }
                Button("Change mode…") { showMode = true }
            } label: {
                Image(systemName: "arrow.up.arrow.down.square").font(.pa(20, .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 50, height: 50).background(Theme.deep, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
            }
            .accessibilityLabel("Arrange")
        }
    }

    private func pageTitle(_ p: BinderPage, _ i: Int) -> String {
        p.name.isEmpty ? "Page \(i + 1) · \(p.layoutLabel)" : "\(i + 1). \(p.name) · \(p.layoutLabel)"
    }

    private func pageStrip(_ b: Binder, pages: [BinderPage], offsets: [Int], slots: [BinderSlot], own: Ownership, current: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pages.indices, id: \.self) { p in
                        Button { page = p; selected = nil } label: {
                            VStack(spacing: 3) {
                                miniPage(pages[p], start: offsets[p], slots: slots, own: own).frame(width: 54)
                                Text("\(p + 1)").font(.pa(11, .bold)).monospacedDigit()
                            }
                            .padding(4)
                            .background(p == current ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.text)
                        .id(p)
                        .accessibilityLabel("Page \(p + 1)\(pages[p].name.isEmpty ? "" : ", \(pages[p].name)")")
                        .accessibilityAddTraits(p == current ? .isSelected : [])
                        .dropDestination(for: String.self) { items, _ in
                            // Dropping a pocket on a page thumbnail moves it to the first empty pocket there.
                            guard let src = items.first.flatMap(Int.init) else { return false }
                            let start = offsets[p], end = start + pages[p].capacity
                            let target = (start..<end).first { $0 >= slots.count || slots[$0].ref == nil } ?? start
                            edit(b) { e in e.drop(src, target, swap: placement == .swap) }
                            page = p
                            return true
                        }
                    }
                    Button { edit(b) { $0.insertPage(at: pages.count, columns: b.columns, rows: b.rows) }; page = pages.count } label: {
                        Image(systemName: "plus").font(.pa(18, .bold)).frame(width: 54, height: 76)
                            .background(Theme.deep, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.text)
                    .accessibilityLabel("Add page at the end")
                }
            }
            .onChange(of: page) { _, p in withAnimation(Theme.anim()) { proxy.scrollTo(p, anchor: .center) } }
        }
    }

    private func pageHeader(_ b: Binder, pages: [BinderPage], current: Int) -> some View {
        HStack {
            Button { page = max(0, current - 1); selected = nil } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .disabled(current == 0).accessibilityLabel("Previous page")
            Spacer()
            VStack(spacing: 2) {
                Text(pages[current].name.isEmpty ? "Page \(current + 1) of \(pages.count)" : pages[current].name).font(.pa(15, .bold))
                Text("\(pages[current].layoutLabel) · page \(current + 1) of \(pages.count)").font(.pa(11)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Button { pageMenu = PageSheet(index: current) } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                .accessibilityLabel("Page settings: layout, name, insert, duplicate, move, delete")
            Button { page = min(pages.count - 1, current + 1); selected = nil } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .disabled(current >= pages.count - 1).accessibilityLabel("Next page")
        }
        .foregroundStyle(Theme.text)
    }

    private func pageGrid(_ b: Binder, page p: BinderPage, start: Int, slots: [BinderSlot], own: Ownership, wished: Set<String>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: p.columns), spacing: 8) {
            ForEach(0..<p.capacity, id: \.self) { i in
                let idx = start + i
                let slot = idx < slots.count ? slots[idx] : nil
                PocketView(slot: slot, index: idx, own: own, wished: slot?.ref.map { wished.contains($0.key) } ?? false,
                           selected: selected == idx, compact: p.columns >= 4)
                    .onTapGesture { tap(b, idx, slots: slots) }
                    .draggable(String(idx)) {
                        PocketView(slot: slot, index: idx, own: own, wished: false, selected: true, compact: true).frame(width: 70)
                    }
                    .dropDestination(for: String.self) { items, _ in
                        if let t = items.first, t.hasPrefix("tray:"), let ti = Int(t.dropFirst(5)) {
                            edit(b) { $0.place(trayIndex: ti, at: idx) }
                            return true
                        }
                        guard let src = items.first.flatMap(Int.init), src != idx else { return false }
                        edit(b) { e in e.drop(src, idx, swap: placement == .swap) }
                        return true
                    }
                    .contextMenu { pocketMenu(b, idx, slot: slot) }
                    .accessibilityAction(named: "Move to another page") { showMoveTo = idx }
                    .accessibilityAction(named: "Details") { if slot?.ref != nil { detail = idx } }
            }
        }
        .padding(10)
        .background(Theme.deep, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func pocketMenu(_ b: Binder, _ idx: Int, slot: BinderSlot?) -> some View {
        if let r = slot?.ref {
            Button { detail = idx } label: { Label("Details & printings", systemImage: "rectangle.expand.vertical") }
            Button { app.open(r) } label: { Label("Open card", systemImage: "rectangle.portrait") }
            Button { showMoveTo = idx } label: { Label("Move to…", systemImage: "arrow.right.doc.on.clipboard") }
            Button { edit(b) { $0.sendToTray(idx) } } label: { Label("Send to unplaced tray", systemImage: "tray.and.arrow.down") }
            Button(role: .destructive) { edit(b) { $0.remove(idx) } } label: { Label("Remove from binder", systemImage: "minus.circle") }
        } else {
            Button { selected = idx; showPicker = true } label: { Label("Add a card here", systemImage: "plus") }
        }
        Button { edit(b) { $0.toggleLock(idx) } } label: {
            Label(slot?.isLocked == true ? "Unlock pocket" : "Lock pocket", systemImage: slot?.isLocked == true ? "lock.open" : "lock")
        }
        Button { edit(b) { e in e.slots.insert(BinderSlot(ref: nil), at: min(idx, e.slots.count)) } } label: { Label("Insert blank pocket before", systemImage: "arrow.right.to.line") }
    }

    @ViewBuilder
    private func selectionBar(_ b: Binder, slots: [BinderSlot]) -> some View {
        if let sel = selected {
            let slot = sel < slots.count ? slots[sel] : nil
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if slot?.ref != nil {
                        Button("Details") { detail = sel }
                        Button("Move to…") { showMoveTo = sel }
                        Button("To tray") { edit(b) { $0.sendToTray(sel) }; selected = nil }
                        Button("Remove") { edit(b) { $0.remove(sel) }; selected = nil }
                    } else {
                        Button("Add card here") { showPicker = true }
                    }
                    Button(slot?.isLocked == true ? "Unlock" : "Lock") { edit(b) { $0.toggleLock(sel) } }
                    Button("Deselect") { selected = nil }
                }
                .font(.pa(13, .semibold))
                .buttonStyle(.bordered)
            }
        }
    }

    private func trayView(_ b: Binder, tray: [BinderSlot], own: Ownership) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Unplaced tray", systemImage: "tray").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(tray.count)").font(.pa(13, .semibold)).foregroundStyle(Theme.secondary)
            }
            if tray.isEmpty {
                Text("Cards you take out of pockets, from deleted pages or left out by a mode change wait here. Nothing in the tray is deleted.")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tray.indices, id: \.self) { t in
                            PocketView(slot: tray[t], index: -1, own: own, wished: false, selected: selectedTray == t, compact: true)
                                .frame(width: 72)
                                .onTapGesture { selectedTray = selectedTray == t ? nil : t; selected = nil }
                                .draggable("tray:\(t)")
                                .contextMenu {
                                    Button("Place in first empty pocket") { edit(b) { e in
                                        let target = e.slots.firstIndex { $0.ref == nil && !$0.isLocked } ?? e.slots.count
                                        e.place(trayIndex: t, at: target)
                                    } }
                                    Button("Discard from tray", role: .destructive) { edit(b) { e in if e.unplaced.indices.contains(t) { e.unplaced.remove(at: t) } } }
                                }
                        }
                    }
                }
                Text("Tap a tray card, then tap a pocket. Discarding from the tray only removes the reference.")
                    .font(.pa(11)).foregroundStyle(Theme.secondary)
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pocket states").font(.pa(13, .bold)).foregroundStyle(Theme.text)
            HStack(spacing: 12) {
                Label("Owned", systemImage: "checkmark.seal.fill")
                Label("Need", systemImage: "circle.dashed")
                Label("Wanted", systemImage: "heart.fill")
            }
            HStack(spacing: 12) {
                Label("No image yet", systemImage: "photo")
                Label("Empty", systemImage: "square.dashed")
                Label("Locked", systemImage: "lock.fill")
            }
        }
        .font(.pa(11, .semibold)).foregroundStyle(Theme.secondary)
    }

    private func miniPage(_ p: BinderPage, start: Int, slots: [BinderSlot], own: Ownership) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: p.columns), spacing: 2) {
            ForEach(0..<p.capacity, id: \.self) { i in
                let idx = start + i
                let s = idx < slots.count ? slots[idx] : nil
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(s?.ref == nil ? Theme.panel : (s!.state(own) == .owned ? Theme.green : Theme.secondary.opacity(0.45)))
                    .aspectRatio(63.0 / 88.0, contentMode: .fit)
            }
        }
        .padding(3)
        .background(Theme.deep, in: RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
    }

    // MARK: Actions

    private func tap(_ b: Binder, _ idx: Int, slots: [BinderSlot]) {
        if let t = selectedTray {
            edit(b) { $0.place(trayIndex: t, at: idx) }
            selectedTray = nil
            return
        }
        if let s = selected {
            if s != idx { edit(b) { e in e.drop(s, idx, swap: placement == .swap) } }
            selected = nil
        } else {
            selected = idx
        }
    }

    /// Single entry point for every studio change: snapshot for undo, apply, autosave.
    private func edit(_ b: Binder, _ change: (inout BinderEdit) -> Void) {
        let before = b.studioState
        var e = BinderEdit(pages: b.pages, slots: b.slots, unplaced: b.unplaced)
        change(&e)
        BinderLayout.trimTrailingBlanks(&e.slots)
        b.storedPages = e.pages
        b.slots = e.slots
        b.unplaced = e.unplaced
        if b.studioState != before {
            undo.append(before)
            if undo.count > 100 { undo.removeFirst() }
            redo.removeAll()
            try? ctx.save()
        }
        message = e.message
    }

    private func applyUndo(_ b: Binder) {
        guard let last = undo.popLast() else { return }
        redo.append(b.studioState)
        b.studioState = last
        try? ctx.save()
        page = min(page, b.pages.count - 1)
        message = "Undone."
    }

    private func applyRedo(_ b: Binder) {
        guard let next = redo.popLast() else { return }
        undo.append(b.studioState)
        b.studioState = next
        try? ctx.save()
        message = "Redone."
    }

    /// Bulk rearrangements are previewed first and keep locked pockets in place.
    private func propose(_ b: Binder, _ title: String, _ change: @escaping (inout [BinderSlot]) -> Void) {
        var e = BinderEdit(pages: b.pages, slots: b.slots, unplaced: b.unplaced)
        e.rearrange { free in var s = free; change(&s); return s }
        pending = BinderChange(title: title, before: b.slots, after: e.slots)
    }
}

// MARK: - Pocket

struct PocketView: View {
    let slot: BinderSlot?
    let index: Int
    let own: Ownership
    var wished = false
    var selected = false
    var compact = false

    var body: some View {
        let state = slot?.state(own) ?? .empty
        VStack(spacing: 3) {
            ZStack {
                if let r = slot?.ref {
                    CardImage(ref: r, dimmed: state == .missing)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                        .background(Theme.panel.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                        .aspectRatio(63.0 / 88.0, contentMode: .fit)
                        .overlay(Image(systemName: "square.dashed").foregroundStyle(Theme.secondary.opacity(0.6)))
                }
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 2) {
                    if slot?.isLocked == true { badge("lock.fill", Theme.text) }
                    if wished { badge("heart.fill", Theme.coral) }
                }
                .padding(3)
            }
            .overlay(alignment: .topTrailing) {
                if let n = slot?.alts?.count, n > 0 {
                    Text("\(n + 1)×").font(.pa(9, .heavy)).padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Theme.deep.opacity(0.85), in: Capsule()).foregroundStyle(Theme.text).padding(3)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if slot?.ref != nil && !compact {
                    HStack(spacing: 2) {
                        Image(systemName: state == .owned ? "checkmark.seal.fill" : "circle.dashed")
                        Text(state == .owned ? "Owned" : "Need")
                    }
                    .font(.pa(9, .bold))
                    .foregroundStyle(state == .owned ? Theme.deep : Theme.text)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(state == .owned ? Theme.green : Theme.deep.opacity(0.85), in: Capsule())
                    .padding(3)
                } else if slot?.ref != nil && state == .owned {
                    badge("checkmark.seal.fill", Theme.green).padding(2)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Theme.blue : .clear, lineWidth: 3))
            if !compact, let r = slot?.ref {
                let d = CardNames.display(r)
                Text(slot?.variantLabel ?? d.primary).font(.pa(9, .semibold)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityLabel(label(state))
        .accessibilityHint(index >= 0 ? "Pocket \(index + 1). Tap to select, then tap another pocket to move." : "Tray card. Tap, then tap a pocket to place.")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private func badge(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon).font(.pa(9, .bold)).foregroundStyle(color)
            .frame(width: 16, height: 16).background(Theme.deep.opacity(0.85), in: Circle())
    }

    private func label(_ state: PocketState) -> String {
        guard let r = slot?.ref else { return "Empty pocket" }
        let d = CardNames.display(r)
        var parts = [d.primary, r.localId, r.lang.label]
        if let v = slot?.variantLabel { parts.append(v) }
        parts.append(state == .owned ? "owned" : "not in collection")
        if let n = slot?.alts?.count, n > 0 { parts.append("\(n + 1) printings of this artwork") }
        if wished { parts.append("on wishlist") }
        if slot?.isLocked == true { parts.append("locked") }
        return parts.joined(separator: ", ")
    }
}

/// Expanded pocket: the full card, which printing fills it, and the other printings of the artwork.
struct PocketDetailSheet: View {
    let slot: BinderSlot
    let index: Int
    let own: Ownership
    let setRepresentative: (CardRef) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let r = slot.ref {
                        CardImage(ref: r, quality: .high).frame(maxWidth: 320).frame(maxWidth: .infinity)
                        CardTitle(ref: r, size: 20, lines: 2)
                        Text("\(r.setName ?? r.setId) · \(CatalogCorrections.printedNumber(r.key) ?? r.localId) · \(r.lang.label)")
                            .font(.pa(13)).foregroundStyle(Theme.secondary)
                        if let v = slot.variantLabel {
                            Label("This pocket is for: \(v)", systemImage: "sparkles").font(.pa(14, .semibold)).foregroundStyle(Theme.text)
                            Text("Only that exact variant fills it; other finishes of the card don't.").font(.pa(12)).foregroundStyle(Theme.secondary)
                        }
                        if let s = slot.satisfying(own) {
                            Label("Filled by your \(s.lang.label) \(s.setName ?? s.setId) \(s.localId)", systemImage: "checkmark.seal.fill")
                                .font(.pa(14, .semibold)).foregroundStyle(Theme.green)
                        } else {
                            Label("Not in your collection yet", systemImage: "circle.dashed").font(.pa(14, .semibold)).foregroundStyle(Theme.text)
                        }
                        if let alts = slot.alts, !alts.isEmpty {
                            Text("Printings of this artwork (\(alts.count + 1))").font(.pa(16, .bold)).foregroundStyle(Theme.text).padding(.top, 6)
                            Text("Grouped because CardCorpus lists them as prints of the same painting. Any one of them fills the pocket.")
                                .font(.pa(12)).foregroundStyle(Theme.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                                ForEach([r] + alts) { a in
                                    VStack(alignment: .leading, spacing: 4) {
                                        CardImage(ref: a, dimmed: !own.owns(a.key))
                                        Text("\(a.lang.short) · \(a.localId)").font(.pa(11, .semibold)).foregroundStyle(Theme.text)
                                        Label(own.owns(a.key) ? "Owned" : "Need", systemImage: own.owns(a.key) ? "checkmark.seal.fill" : "circle.dashed")
                                            .font(.pa(10)).foregroundStyle(Theme.secondary)
                                        if a.key == r.key {
                                            Text("Shown in pocket").font(.pa(10, .bold)).foregroundStyle(Theme.accent)
                                        } else {
                                            Button("Show this one") { setRepresentative(a); dismiss() }.font(.pa(11, .semibold))
                                        }
                                    }
                                }
                            }
                        }
                        Button { app.open(r); dismiss() } label: { Label("Open card page", systemImage: "rectangle.portrait") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle("Pocket \(index + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Accessible alternative to dragging between pages: choose page and pocket from a list.
struct MovePocketSheet: View {
    let pages: [BinderPage]
    let slots: [BinderSlot]
    let from: Int
    let move: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var targetPage = 0

    var body: some View {
        let offsets = BinderLayout.offsets(pages)
        NavigationStack {
            Form {
                Picker("Page", selection: $targetPage) {
                    ForEach(pages.indices, id: \.self) { p in
                        Text(pages[p].name.isEmpty ? "Page \(p + 1) (\(pages[p].layoutLabel))" : "\(p + 1). \(pages[p].name)").tag(p)
                    }
                }
                Section("Pocket") {
                    ForEach(0..<pages[min(targetPage, pages.count - 1)].capacity, id: \.self) { i in
                        let idx = offsets[min(targetPage, pages.count - 1)] + i
                        let r = idx < slots.count ? slots[idx].ref : nil
                        Button {
                            move(idx); dismiss()
                        } label: {
                            HStack {
                                Text("Pocket \(i + 1)")
                                Spacer()
                                Text(r.map { CardNames.display($0).primary } ?? "empty").foregroundStyle(.secondary)
                                if idx < slots.count && slots[idx].isLocked { Image(systemName: "lock.fill") }
                            }
                        }
                        .disabled(idx == from || (idx < slots.count && slots[idx].isLocked))
                    }
                }
            }
            .navigationTitle("Move pocket \(from + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { targetPage = BinderLayout.locate(from, in: pages)?.page ?? 0 }
        }
    }
}

/// Page layout (16 options), name, insert, duplicate, reorder and delete, with a preview line.
struct PageSettingsSheet: View {
    let binder: Binder
    let index: Int
    let apply: ((inout BinderEdit) -> Void) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var cols = 3
    @State private var rows = 3
    @State private var shift = true
    @State private var confirmDelete = false

    var body: some View {
        let pages = binder.pages
        let edit = BinderEdit(pages: pages, slots: binder.slots, unplaced: binder.unplaced)
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Page name (optional)", text: $name)
                    Button("Save name") { apply { $0.renamePage(index, name) } }
                }
                Section {
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(1...4, id: \.self) { r in
                            GridRow {
                                ForEach(1...4, id: \.self) { c in
                                    Button { cols = c; rows = r } label: {
                                        Text("\(c)×\(r)").font(.pa(13, .semibold)).frame(maxWidth: .infinity, minHeight: 40)
                                            .background(cols == c && rows == r ? Theme.selected : Theme.deep, in: RoundedRectangle(cornerRadius: 8))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(c) columns by \(r) rows")
                                    .accessibilityAddTraits(cols == c && rows == r ? .isSelected : [])
                                }
                            }
                        }
                    }
                    Picker("Other pockets", selection: $shift) {
                        Text("Insert & shift").tag(true)
                        Text("Keep other pages fixed").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Text(edit.layoutChangeSummary(index, columns: cols, rows: rows, shift: shift)).font(.footnote).foregroundStyle(.secondary)
                    Button("Apply layout to this page") { apply { $0.setLayout(index, columns: cols, rows: rows, shift: shift) }; dismiss() }
                        .disabled(pages.indices.contains(index) && pages[index].columns == cols && pages[index].rows == rows)
                } header: { Text("Layout (columns × rows)") }
                Section("Pages") {
                    Button("Insert blank page before") { apply { $0.insertPage(at: index, columns: cols, rows: rows) }; dismiss() }
                    Button("Insert blank page after") { apply { $0.insertPage(at: index + 1, columns: cols, rows: rows) }; dismiss() }
                    Button("Duplicate page") { apply { $0.duplicatePage(index) }; dismiss() }
                    Button("Move page earlier") { apply { $0.movePage(index, to: index - 1) }; dismiss() }.disabled(index == 0)
                    Button("Move page later") { apply { $0.movePage(index, to: index + 1) }; dismiss() }.disabled(index >= pages.count - 1)
                    Button("Delete page…", role: .destructive) { confirmDelete = true }.disabled(pages.count <= 1)
                }
            }
            .navigationTitle("Page \(index + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                if pages.indices.contains(index) { name = pages[index].name; cols = pages[index].columns; rows = pages[index].rows }
            }
            .confirmationDialog("Delete page \(index + 1)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete page", role: .destructive) { onDelete(); dismiss() }
            } message: { Text("Its cards move to the unplaced tray. You can undo this.") }
        }
    }
}

/// Mode change with a before/after preview. Inventory is never touched.
struct BinderModeSheet: View {
    let binder: Binder
    let own: Ownership
    let apply: (BinderGenerator.ModeChange, BinderMode, RepresentativePref, PrintingScope) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: BinderMode = .artwork
    @State private var pref: RepresentativePref = .owned
    @State private var scope = PrintingScope()
    @State private var ready = false

    var body: some View {
        let change = BinderGenerator.convert(slots: binder.slots, unplaced: binder.unplaced, to: mode, pref: pref, scope: scope, owned: { own.owns($0) })
        NavigationStack {
            Form {
                Section {
                    Picker("Mode", selection: $mode) { ForEach(BinderMode.allCases) { Text($0.label).tag($0) } }
                    Text(mode.explainer).font(.footnote).foregroundStyle(.secondary)
                    if mode == .artwork { Picker("Pocket shows", selection: $pref) { ForEach(RepresentativePref.allCases) { Text($0.label).tag($0) } } }
                    if mode == .printing {
                        Toggle("Worlds / World Championship decks", isOn: $scope.worlds)
                        Toggle("Jumbo cards", isOn: $scope.jumbo)
                        Toggle("Documented errors", isOn: $scope.errors)
                    }
                }
                Section("Preview") {
                    LabeledContent("Filled pockets now", value: "\(change.before)")
                    LabeledContent("Filled pockets after", value: "\(change.after)")
                    LabeledContent("To unplaced tray", value: "\(change.toTray.count)")
                    LabeledContent("Locked pockets kept in place", value: "\(binder.slots.filter(\.isLocked).count)")
                    Text("Uses only the cards this binder already references. Your collection doesn't change, and you can undo.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Binder mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply(change, mode, pref, scope); dismiss() } }
            }
            .onAppear { if !ready { ready = true; mode = binder.mode == .custom ? .artwork : binder.mode; pref = binder.representative; scope = binder.printingScope } }
        }
    }
}

/// Saved-filter update: re-runs the binder's source and previews cards it doesn't reference yet.
struct BinderUpdateSheet: View {
    let binder: Binder
    let apply: ([BinderSlot], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @State private var fresh: [CardRef]?
    @State private var errors: [String] = []

    var body: some View {
        let own = Ownership(holdings)
        let newRefs = fresh.map { BinderGenerator.newCards($0, slots: binder.slots, unplaced: binder.unplaced) } ?? []
        let newSlots: [BinderSlot] = {
            switch binder.mode {
            case .custom: return newRefs.map { BinderSlot(ref: $0) }
            case .artwork:
                let existing = Set(binder.slots.compactMap(\.artwork))
                return BinderGenerator.artworkSlots(newRefs, pref: binder.representative, owned: { own.owns($0) })
                    .filter { $0.artwork == nil || !existing.contains($0.artwork!) }
            case .printing: return BinderGenerator.printingSlots(newRefs, scope: binder.printingScope).slots
            }
        }()
        NavigationStack {
            List {
                if fresh == nil { ProgressView("Checking the catalog…") }
                ForEach(errors, id: \.self) { Text($0).foregroundStyle(.red).font(.footnote) }
                if fresh != nil {
                    Section {
                        Text(newSlots.isEmpty ? "No new cards for \(binder.rule?.label ?? "this binder")." : "\(newSlots.count) new pocket\(newSlots.count == 1 ? "" : "s") for \(binder.rule?.label ?? "this binder").")
                    }
                    ForEach(newSlots) { s in
                        HStack {
                            if let r = s.ref { CardImage(ref: r).frame(width: 40) }
                            VStack(alignment: .leading) {
                                if let r = s.ref { CardTitle(ref: r) }
                                Text([s.ref.map { "\($0.lang.short) · \($0.setName ?? $0.setId) · \($0.localId)" }, s.variantLabel].compactMap { $0 }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("New cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Menu("Add") {
                        Button("Add at the end") { apply(newSlots, false); dismiss() }
                        Button("Add to unplaced tray") { apply(newSlots, true); dismiss() }
                    }
                    .disabled(newSlots.isEmpty)
                }
            }
            .task {
                guard let rule = binder.rule else { fresh = []; return }
                var r = rule
                r.langs = binder.scope.langs.map(\.rawValue)
                let res = await BinderSourceLoader.load(r, ctx: ctx)
                errors = res.errors
                fresh = res.refs
            }
        }
    }
}

/// Card picker with filters: catalog search, owned cards or wishlist.
struct BinderCardPicker: View {
    let scope: LangScope
    var printingMode = false
    let pick: (CardRef, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]
    @Query private var lists: [CardList]
    @Query private var entries: [ListEntry]
    @State private var source = 0
    @State private var query = ""
    @State private var lang: CardLang?
    @State private var onlyMissing = false
    @State private var results: [CardRef] = []
    @State private var searching = false
    @State private var variantFor: CardRef?

    var body: some View {
        let own = Ownership(holdings)
        let base: [CardRef] = {
            switch source {
            case 1: return snapshots.filter { own.owns($0.cardKey) }.map(\.ref)
            case 2:
                let wl = Set(lists.filter { $0.kind == .wishlist }.map(\.uid))
                return entries.filter { wl.contains($0.listId) }.compactMap(\.ref)
            default: return results
            }
        }()
        let shown = base.filter { r in
            scope.langs.contains(r.lang) && (lang == nil || r.lang == lang)
                && (!onlyMissing || !own.owns(r.key))
                && (source == 0 || query.isEmpty || CardNames.searchable(r).localizedCaseInsensitiveContains(query))
        }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Segmented(items: [(0, "Catalog"), (1, "Owned"), (2, "Wishlist")], selection: $source, compact: true)
                    SearchField(placeholder: source == 0 ? "Card name or 日本語名" : "Filter by name", text: $query)
                        .onSubmit { if source == 0 { Task { await search() } } }
                    HStack {
                        Menu {
                            Button("Any language") { lang = nil }
                            ForEach(scope.langs) { l in Button(l.label) { lang = l } }
                        } label: { Label(lang?.label ?? "Any language", systemImage: "globe") }
                        Spacer()
                        Toggle("Not owned only", isOn: $onlyMissing).fixedSize()
                    }
                    .font(.pa(13, .semibold))
                    if searching { ProgressView().frame(maxWidth: .infinity) }
                    if shown.isEmpty && !searching {
                        Text(source == 0 ? "Search the catalog, then tap a card to place it." : "Nothing matches these filters.")
                            .font(.pa(13)).foregroundStyle(Theme.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(shown) { r in
                            Button {
                                if printingMode, let v = PrintingIndex.variantKeys(r.key), v.count > 1 { variantFor = r }
                                else { pick(r, printingMode ? PrintingIndex.variantKeys(r.key)?.first : nil); dismiss() }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    CardImage(ref: r, dimmed: !own.owns(r.key))
                                    CardTitle(ref: r, size: 11)
                                    Text("\(r.lang.short) · \(r.localId)").font(.pa(10)).foregroundStyle(Theme.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle("Add a card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .confirmationDialog("Which printing?", isPresented: Binding(get: { variantFor != nil }, set: { if !$0 { variantFor = nil } }), titleVisibility: .visible) {
                if let r = variantFor {
                    ForEach(BinderGenerator.orderedVariants(PrintingIndex.variantKeys(r.key) ?? []), id: \.self) { v in
                        Button(VariantLabel.describe(v)) { pick(r, v); variantFor = nil; dismiss() }
                    }
                }
            }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        searching = true
        var out: [CardRef] = []
        for l in scope.langs {
            if let briefs = try? await CatalogAPI.shared.cards(l, name: q) { out += briefs.map { CardRef(lang: l, brief: $0) }.physicalOnly() }
            if let s = SpeciesDB.shared.search(q).first, let byDex = try? await CatalogAPI.shared.cards(l, dexId: s.id) {
                let known = Set(out.map(\.key))
                out += byDex.map { CardRef(lang: l, brief: $0) }.physicalOnly().filter { !known.contains($0.key) }
            }
        }
        results = out
        searching = false
    }
}

// MARK: - Bulk change preview

struct BinderChange: Identifiable {
    let id = UUID()
    let title: String
    let before: [BinderSlot]
    let after: [BinderSlot]
}

struct BinderChangePreview: View {
    let change: BinderChange
    let per: Int
    let apply: () -> Void
    let cancel: () -> Void

    var body: some View {
        let n = max(change.before.count, change.after.count)
        let moved = (0..<n).filter { i in
            let a = i < change.before.count ? change.before[i].ref?.key : nil
            let c = i < change.after.count ? change.after[i].ref?.key : nil
            return a != c
        }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(change.title).font(.pa(22, .heavy)).foregroundStyle(Theme.text)
                    Panel {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(moved.count) pockets change").font(.pa(16, .bold)).foregroundStyle(moved.isEmpty ? Theme.green : Theme.accent)
                            Text("Locked pockets stay where they are. You can undo this afterwards.").font(.pa(12)).foregroundStyle(Theme.secondary)
                        }
                    }
                    ForEach(moved.prefix(40), id: \.self) { i in
                        HStack {
                            Text("Pocket \(i + 1)").font(.pa(12, .semibold)).foregroundStyle(Theme.secondary).frame(width: 80, alignment: .leading)
                            Text(i < change.before.count ? (change.before[i].ref.map { CardNames.display($0).primary } ?? "empty") : "—").font(.pa(13)).foregroundStyle(Theme.secondary).lineLimit(1)
                            Image(systemName: "arrow.right").font(.pa(11)).foregroundStyle(Theme.secondary)
                            Text(i < change.after.count ? (change.after[i].ref.map { CardNames.display($0).primary } ?? "empty") : "removed").font(.pa(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        }
                    }
                    if moved.count > 40 { Text("and \(moved.count - 40) more").font(.pa(12)).foregroundStyle(Theme.secondary) }
                }
                .padding(16)
            }
            .screenBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Apply", action: apply).disabled(moved.isEmpty) }
            }
        }
    }
}
