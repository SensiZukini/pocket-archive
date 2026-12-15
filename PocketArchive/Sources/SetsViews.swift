import SwiftUI
import SwiftData

enum Route: Hashable {
    case seriesList(CardLang)
    case serie(CardLang, String)
    case set(CardLang, String)
    case species(Int)
    case illustrator(String)
    case list(UUID)
    case binder(UUID)
    case binders
    case activity
    case settings
    case catalogHealth
    case search
    case pokedex
    case printingExplorer
    case finishGuide
    case cardShow
    case qualityCenter
    case upgrades
    case planner
    case account
    case dataStatus
    case imageHealth
    case family(name: String, dexIds: [Int])
    case artist(String, [String])
}

extension View {
    func appDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .seriesList(let l): SeriesListView(lang: l)
            case .serie(let l, let id): SerieDetailView(lang: l, serieId: id)
            case .set(let l, let id): SetDetailView(lang: l, setId: id)
            case .species(let id): SpeciesDetailView(dexId: id)
            case .illustrator(let n): ArtistDetailView(name: n, credits: [n])
            case .list(let id): ListDetailView(listId: id)
            case .binder(let id): BinderDetailView(binderId: id)
            case .binders: BindersView()
            case .activity: ActivityView()
            case .settings: SettingsView()
            case .catalogHealth, .imageHealth: ImageHealthView()
            case .search: SearchView()
            case .pokedex: PokedexView()
            case .printingExplorer: PrintingExplorerView()
            case .finishGuide: FinishGuideView()
            case .cardShow: CardShowView()
            case .qualityCenter: QualityCenterView()
            case .upgrades: UpgradesView()
            case .planner: MissingCardPlannerView()
            case .account: AccountView()
            case .dataStatus: DataStatusView()
            case .family(let n, let d): CardFamilyView(name: n, dexIds: d)
            case .artist(let n, let c): ArtistDetailView(name: n, credits: c)
            }
        }
    }
}

/// Generic async loader state.
enum Loadable<T> {
    case loading, loaded(T), failed(String)
}

struct SeriesListView: View {
    let lang: CardLang
    @State private var state: Loadable<[SerieBrief]> = .loading
    @State private var query = ""
    @State private var newestFirst = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SearchField(placeholder: "Series name", text: $query)
                Segmented(items: [(true, "Newest first"), (false, "Oldest first")], selection: $newestFirst, compact: true)
                switch state {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                case .failed(let m):
                    ErrorBanner(message: m) { Task { await load() } }
                case .loaded(let all):
                    // TCGdex returns series oldest → newest.
                    let ordered: [SerieBrief] = newestFirst ? Array(all.reversed()) : all
                    let physical = ordered.filter { PhysicalPolicy.status(series: $0.id, lang: lang) == .physical }
                    let hidden = ordered.count - physical.count
                    let filtered = physical.filter { query.isEmpty || normalize($0.name).contains(normalize(query)) }
                    Text("\(filtered.count) series").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    if hidden > 0 {
                        Text("\(hidden) catalog series hidden: digital-only (Pokémon TCG Pocket) or not yet reviewed as physical.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                    LazyVStack(spacing: 14) {
                        ForEach(filtered) { s in
                            NavigationLink(value: Route.serie(lang, s.id)) {
                                BannerPanel(logo: s.logo, title: s.name, subtitle: "Series · \(s.id.uppercased())")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(s.name), \(lang.label) series")
                        }
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("\(lang.label) series")
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .loading = state { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        do { state = .loaded(try await CatalogAPI.shared.series(lang)) }
        catch { state = .failed(error.localizedDescription) }
    }
}

struct BannerPanel: View {
    let logo: String?
    let title: String
    let subtitle: String
    var trailing: String? = nil
    var progress: Double? = nil
    var progressText: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                LinearGradient(colors: [Theme.selected, Theme.panel], startPoint: .topLeading, endPoint: .bottom)
                if let url = logoURL(logo) {
                    AsyncImage(url: url) { img in
                        img.resizable().aspectRatio(contentMode: .fit)
                    } placeholder: { Color.clear }
                    .padding(18)
                } else {
                    Text(title).font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.text.opacity(0.85))
                        .multilineTextAlignment(.center).padding()
                }
                if let trailing {
                    VStack { HStack { Spacer()
                        Text(trailing).font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.deep)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Theme.text, in: Capsule())
                    }; Spacer() }.padding(10)
                }
            }
            .frame(height: 120)
            .clipped()
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                if let progress {
                    HStack(spacing: 10) {
                        ProgressLine(value: progress, gradient: [Theme.green, Theme.green])
                        Text(progressText ?? "").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.secondary)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.border))
    }
}

struct SerieDetailView: View {
    let lang: CardLang
    let serieId: String
    @State private var state: Loadable<SerieDetail> = .loading
    @State private var query = ""
    @Query private var snapshots: [CardSnapshot]
    @Query private var holdings: [Holding]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch state {
                case .loading: ProgressView().frame(maxWidth: .infinity).padding(40)
                case .failed(let m): ErrorBanner(message: m) { Task { await load() } }
                case .loaded(let serie):
                    TitlePill(title: "\(lang.short) · \(serie.name)", systemImage: "rectangle.stack")
                    SearchField(placeholder: "Set name", text: $query)
                    let own = Ownership(holdings)
                    let ownedBySet = Dictionary(grouping: snapshots.filter { $0.lang == lang && own.owns($0.cardKey) }, by: \.setId)
                    let sets = (serie.sets ?? []).reversed().filter { !PhysicalPolicy.isDigital(setId: $0.id, lang: lang) }.filter { query.isEmpty || normalize($0.name).contains(normalize(query)) }
                    Text("\(sets.count) releases").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    LazyVStack(spacing: 14) {
                        ForEach(sets) { set in
                            let total = set.cardCount?.total ?? 0
                            let have = ownedBySet[set.id]?.count ?? 0
                            NavigationLink(value: Route.set(lang, set.id)) {
                                BannerPanel(logo: set.logo, title: set.name,
                                            subtitle: total > 0 ? "\(total) cards (\(set.cardCount?.official ?? total) numbered)" : "Card count unavailable",
                                            trailing: set.id.uppercased(),
                                            progress: total > 0 ? Double(have) / Double(total) : nil,
                                            progressText: "\(have)/\(total)")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Sets")
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .loading = state { await load() } }
    }

    private func load() async {
        do { state = .loaded(try await CatalogAPI.shared.serie(lang, serieId)) }
        catch { state = .failed(error.localizedDescription) }
    }
}

struct SetDetailView: View {
    let lang: CardLang
    let setId: String
    @State private var state: Loadable<SetDetail> = .loading
    @State private var binderMessage: String?
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch state {
                case .loading: ProgressView().frame(maxWidth: .infinity).padding(40)
                case .failed(let m): ErrorBanner(message: m) { Task { await load() } }
                case .loaded(let set):
                    let refs = (set.cards ?? []).map { CardRef(lang: lang, brief: $0, setName: set.name) }.physicalOnly()
                    let own = Ownership(holdings)
                    let have = refs.filter { own.owns($0.key) }.count
                    VStack(spacing: 12) {
                        if let url = logoURL(set.logo) {
                            AsyncImage(url: url) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                                .frame(height: 90)
                        }
                        Text(set.name).font(.system(size: 26, weight: .heavy)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                        Text([set.serie?.name, set.releaseDate.map { "Released \($0)" }, lang.label].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                        HStack {
                            Text("\(have)/\(refs.count) collected").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                            Spacer()
                            Text(refs.isEmpty ? "–" : "\(Int(Double(have) / Double(refs.count) * 100))%").font(.system(size: 14, weight: .bold)).monospacedDigit()
                        }.foregroundStyle(Theme.text)
                        ProgressLine(value: refs.isEmpty ? 0 : Double(have) / Double(refs.count), gradient: [Theme.green, Theme.green])
                        Text("Completion counts one of each catalog printing (any variant), including cards numbered beyond the set total.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        ReleaseStory(set: set, refs: refs)
                        if let official = set.cardCount?.official, let total = set.cardCount?.total, total != refs.count {
                            Text("Catalog lists \(refs.count) cards; set data says \(total) total / \(official) numbered. Some cards may be missing from the source.")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                        }
                        Button {
                            let b = Binder(name: set.name, source: "Set \(set.id) (\(lang.short))", scope: lang == .en ? .en : .ja, refs: refs.sorted { naturalLess($0.localId, $1.localId) })
                            ctx.insert(b)
                            try? ctx.save()
                            binderMessage = "Binder \"\(set.name)\" created with \(refs.count) pockets. Open it from Profile → Binders."
                        } label: { Label("Create binder from this set", systemImage: "book.closed") }
                            .buttonStyle(SecondaryButtonStyle())
                        if let binderMessage { Text(binderMessage).font(.system(size: 13)).foregroundStyle(Theme.green) }
                    }
                    .padding(16)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20))
                    CardGridSection(refs: refs, showSetSort: false)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Cards")
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .loading = state { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        do { state = .loaded(try await CatalogAPI.shared.set(lang, setId)) }
        catch { state = .failed(error.localizedDescription) }
    }
}

/// Release story: facts derived from the catalog only (no invented trivia).
struct ReleaseStory: View {
    let set: SetDetail
    let refs: [CardRef]
    var body: some View {
        let official = set.cardCount?.official ?? 0
        let beyond = official > 0 ? refs.filter { (Int($0.localId.filter(\.isNumber)) ?? 0) > official }.count : 0
        let names = Set(refs.map(\.name)).count
        var facts: [String] = []
        if let d = set.releaseDate { facts.append("Released \(d)\(set.serie.map { " in the \($0.name) series" } ?? "")") }
        if official > 0 { facts.append("\(official) numbered cards\(beyond > 0 ? ", plus \(beyond) numbered beyond the set total (secret rares)" : "")") }
        if names > 0 { facts.append("\(names) different card names") }
        if let l = set.legal { facts.append("Standard: \(l.standard == true ? "legal" : "not legal") · Expanded: \(l.expanded == true ? "legal" : "not legal")") }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Release story").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
            ForEach(facts, id: \.self) { f in
                Label(f, systemImage: "circle.fill").labelStyle(BulletLabel()).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            Text("From the catalog's set record.").font(.system(size: 11)).foregroundStyle(Theme.secondary.opacity(0.8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BulletLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(Theme.accent)
            configuration.title
        }
    }
}
