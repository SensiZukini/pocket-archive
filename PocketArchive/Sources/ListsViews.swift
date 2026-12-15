import SwiftUI
import SwiftData

struct ListsHomeView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \CardList.updatedAt, order: .reverse) private var lists: [CardList]
    @Query private var entries: [ListEntry]
    @Query private var holdings: [Holding]
    @State private var query = ""
    @State private var showNew = false
    @State private var favoritesOnly = false
    @State private var path: [Route] = []

    var body: some View {
        let own = Ownership(holdings)
        let shown = lists.filter { (query.isEmpty || normalize($0.name).contains(normalize(query))) && (!favoritesOnly || $0.favorite) }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TitlePill(title: "My Lists", systemImage: "list.bullet.rectangle.portrait")
                HStack(spacing: 10) {
                    SearchField(placeholder: "Search lists", text: $query)
                    Button { showNew = true } label: {
                        Label("New List", systemImage: "plus").font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.deep).padding(.horizontal, 14).frame(minHeight: 50)
                            .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                Toggle("Favorites only", isOn: $favoritesOnly).tint(Theme.blue).foregroundStyle(Theme.text)

                if lists.isEmpty {
                    EmptyState(icon: "list.star", title: "No lists yet", message: "Start with a template below, or make your own list or wishlist.")
                }
                ForEach(shown) { list in
                    NavigationLink(value: Route.list(list.uid)) {
                        ListPanel(list: list, entries: entries.filter { $0.listId == list.uid }, own: own)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(list.favorite ? "Unfavorite" : "Favorite") { list.favorite.toggle(); try? ctx.save() }
                        Button("Duplicate") { duplicate(list) }
                        Button("Delete", role: .destructive) { delete(list) }
                    }
                }

                Text("Templates").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text).padding(.top, 8)
                template("Absol Master Set · EN + JP", "Every English and Japanese Absol printing", dex: 359, langs: "en,ja")
                template("Japanese Absol", "Japanese Absol printings only", dex: 359, langs: "ja")
                Button { showNew = true } label: {
                    templateLabel("Species, illustrator or custom list", "Pick any Pokémon from the Pokédex and tap Master Set list, or create a manual list")
                }.buttonStyle(.plain)
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showNew) { NewListSheet() }
        .appDestinations()
    }

    private func template(_ title: String, _ sub: String, dex: Int, langs: String) -> some View {
        Button {
            let l = CardList(name: title, kind: .dynamic)
            l.ruleDexId = dex
            l.ruleLangsCSV = langs
            ctx.insert(l)
            try? ctx.save()
        } label: { templateLabel(title, sub) }
        .buttonStyle(.plain)
    }

    private func templateLabel(_ title: String, _ sub: String) -> some View {
        HStack {
            Image(systemName: "wand.and.stars").foregroundStyle(Theme.yellow).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Image(systemName: "plus.circle").foregroundStyle(Theme.secondary)
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    private func duplicate(_ list: CardList) {
        let copy = CardList(name: list.name + " copy", kind: list.kind == .wishlist ? .manual : list.kind)
        copy.ruleDexId = list.ruleDexId
        copy.ruleLangsCSV = list.ruleLangsCSV
        copy.ruleIllustrator = list.ruleIllustrator
        copy.coverImage = list.coverImage
        ctx.insert(copy)
        for e in entries where e.listId == list.uid {
            if let r = e.ref { ctx.insert(ListEntry(listId: copy.uid, ref: r)) }
        }
        try? ctx.save()
    }

    private func delete(_ list: CardList) {
        for e in entries where e.listId == list.uid { ctx.delete(e) }
        ctx.delete(list)
        try? ctx.save()
    }
}

struct ListPanel: View {
    let list: CardList
    let entries: [ListEntry]
    let own: Ownership

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let img = list.coverImage ?? entries.first?.ref?.image {
                    CardImage(base: img)
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(Theme.deep)
                        .aspectRatio(63.0 / 88.0, contentMode: .fit)
                        .overlay(Image(systemName: "photo.on.rectangle").foregroundStyle(Theme.secondary))
                }
            }
            .frame(width: 64)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(list.name).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text).lineLimit(2)
                    Spacer()
                    Image(systemName: list.favorite ? "heart.fill" : "heart").foregroundStyle(list.favorite ? Theme.coral : Theme.secondary)
                }
                Divider().overlay(Theme.border)
                HStack(spacing: 8) {
                    Text(list.kind.label)
                    Text("·")
                    Image(systemName: "lock.fill").font(.system(size: 11))
                    Text("Private")
                    Spacer()
                    if list.kind == .dynamic {
                        Text(list.ruleLangs.map(\.short).joined(separator: "+"))
                    } else {
                        let have = entries.filter { own.owns($0.cardKey) }.count
                        Text("\(have)/\(entries.count)").monospacedDigit()
                    }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.border))
    }
}

struct NewListSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: ListKind = .manual
    @State private var speciesQuery = ""
    @State private var species: Species?
    @State private var scope: LangScope = .both

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("List name", text: $name)
                    Picker("Type", selection: $kind) {
                        Text("Manual list").tag(ListKind.manual)
                        Text("Master set (rule)").tag(ListKind.dynamic)
                    }
                    .pickerStyle(.segmented)
                }
                if kind == .dynamic {
                    Section("Rule: every printing of…") {
                        TextField("Pokémon name or #", text: $speciesQuery)
                        ForEach(SpeciesDB.shared.search(speciesQuery).prefix(speciesQuery.isEmpty ? 0 : 8)) { s in
                            Button {
                                species = s
                                if name.isEmpty { name = "\(s.en) Master Set" }
                            } label: {
                                HStack {
                                    Text("\(s.en) · \(s.ja) \(s.dexLabel)")
                                    Spacer()
                                    if species?.id == s.id { Image(systemName: "checkmark") }
                                }
                            }
                        }
                        Picker("Languages", selection: $scope) {
                            ForEach(LangScope.allCases) { Text($0.label).tag($0) }
                        }
                        Text("Goal: one of each printing (any variant). New catalog cards that match are included automatically, and you can exclude cards from the list.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        Text("Add cards from any card page with Add to List.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("New List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let l = CardList(name: name.isEmpty ? "Untitled list" : name, kind: kind)
                        if kind == .dynamic {
                            l.ruleDexId = species?.id
                            l.ruleLangsCSV = scope.langs.map(\.rawValue).joined(separator: ",")
                        }
                        ctx.insert(l)
                        try? ctx.save()
                        dismiss()
                    }
                    .disabled(kind == .dynamic && species == nil)
                }
            }
        }
    }
}

struct ListDetailView: View {
    let listId: UUID
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var lists: [CardList]
    @Query private var entries: [ListEntry]
    @State private var dynamicCards: [CardRef] = []
    @State private var loading = false
    @State private var errors: [String] = []
    @State private var renaming = false
    @State private var newName = ""
    @State private var message: String?

    var body: some View {
        let list = lists.first { $0.uid == listId }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let list {
                    let refs = refs(for: list)
                    TitlePill(title: list.name, systemImage: list.kind == .wishlist ? "heart" : "list.star")
                    Text(describe(list, count: refs.count)).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    HStack(spacing: 10) {
                        Button { makeBinder(list, refs) } label: { Label("Binder", systemImage: "book.closed") }
                            .buttonStyle(SecondaryButtonStyle())
                        Button { renaming = true; newName = list.name } label: { Label("Rename", systemImage: "pencil") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    if let message { Text(message).font(.system(size: 13)).foregroundStyle(Theme.green) }
                    ForEach(errors, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(Theme.coral) }
                    if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                    if refs.isEmpty && !loading {
                        EmptyState(icon: "rectangle.stack.badge.plus", title: "Empty list", message: list.kind == .dynamic ? "No catalog cards match this rule yet." : "Open any card and tap Add to List.")
                    } else {
                        CardGridSection(refs: refs)
                    }
                    if list.kind != .dynamic && !refs.isEmpty {
                        Text("To remove a card, long-press it below.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        ForEach(refs) { r in
                            Text("\(r.name) · \(r.lang.short) \(r.localId)").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                                .contextMenu { Button("Remove from list", role: .destructive) { remove(r, from: list) } }
                        }
                    }
                } else {
                    EmptyState(icon: "trash", title: "List deleted", message: "This list no longer exists.")
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("List")
        .navigationBarTitleDisplayMode(.inline)
        .task { if let list, list.kind == .dynamic { await loadDynamic(list) } }
        .alert("Rename list", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { list?.name = newName; list?.updatedAt = Date(); try? ctx.save() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func refs(for list: CardList) -> [CardRef] {
        if list.kind == .dynamic {
            let ex = list.excludedKeys
            return dynamicCards.filter { !ex.contains($0.key) }
        }
        return entries.filter { $0.listId == list.uid }.compactMap(\.ref)
    }

    private func describe(_ list: CardList, count: Int) -> String {
        switch list.kind {
        case .dynamic:
            let s = list.ruleDexId.flatMap { SpeciesDB.shared.species($0) }
            return "Rule: every \(list.ruleLangs.map(\.label).joined(separator: " + ")) printing featuring \(s?.en ?? "?") — \(count) cards in the current catalog. Newly cataloged cards join automatically."
        case .wishlist: return "\(count) wished cards. Opening a marketplace never marks a card as acquired."
        case .manual: return "\(count) cards chosen by you. Private on this device."
        }
    }

    private func loadDynamic(_ list: CardList) async {
        guard let dex = list.ruleDexId else { return }
        loading = true
        var out: [CardRef] = []
        var errs: [String] = []
        for lang in list.ruleLangs {
            do { out += try await CatalogAPI.shared.cards(lang, dexId: dex).map { CardRef(lang: lang, brief: $0) } }
            catch { errs.append("\(lang.label): \(error.localizedDescription)") }
        }
        dynamicCards = out.sorted { a, b in a.lang != b.lang ? a.lang == .en : (a.setId == b.setId ? naturalLess(a.localId, b.localId) : naturalLess(a.setId, b.setId)) }
        errors = errs
        loading = false
        if list.coverImage == nil { list.coverImage = out.first?.image; try? ctx.save() }
    }

    private func remove(_ r: CardRef, from list: CardList) {
        for e in entries where e.listId == list.uid && e.cardKey == r.key { ctx.delete(e) }
        try? ctx.save()
    }

    private func makeBinder(_ list: CardList, _ refs: [CardRef]) {
        let langs = Set(refs.map(\.lang))
        let scope: LangScope = langs.count > 1 ? .both : (langs.first == .ja ? .ja : .en)
        let b = Binder(name: list.name, source: "List: \(list.name)", scope: scope, refs: refs)
        ctx.insert(b)
        try? ctx.save()
        message = "Binder created with \(refs.count) pockets. Open it from Profile → Binders."
    }
}
