import SwiftUI
import SwiftData

@main
struct PocketArchiveApp: App {
    @State private var app = AppState()
    let container: ModelContainer

    init() {
        let schema = Schema(Schema1.models)
        let config = ModelConfiguration("PocketArchive", schema: schema)
        do {
            container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            // Never silently wipe a collection. Fall back to an in-memory store and tell the user.
            container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
            storeOpenError = error.localizedDescription
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .preferredColorScheme(.dark)
                .tint(Theme.yellow)
        }
        .modelContainer(container)
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case sets, pokedex, profile, lists, search
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sets: return "Sets"; case .pokedex: return "Pokédex"; case .profile: return "Profile"
        case .lists: return "Lists"; case .search: return "Search"
        }
    }
    var icon: String {
        switch self {
        case .sets: return "rectangle.stack.fill"; case .pokedex: return "circle.circle"
        case .profile: return "person.fill"; case .lists: return "list.bullet.rectangle.portrait.fill"
        case .search: return "magnifyingglass"
        }
    }
}

var storeOpenError: String?

@Observable
final class AppState {
    var tab: AppTab = .sets
    var presentedCard: CardRef?
    var scope: LangScope {
        didSet { UserDefaults.standard.set(scope.rawValue, forKey: "langScope") }
    }
    var displayName: String {
        didSet { UserDefaults.standard.set(displayName, forKey: "displayName") }
    }
    var hideValues: Bool {
        didSet { UserDefaults.standard.set(hideValues, forKey: "hideValues") }
    }
    var quickCondition: Condition {
        didSet { UserDefaults.standard.set(quickCondition.rawValue, forKey: "quickCondition") }
    }
    let joined: Date

    init() {
        let d = UserDefaults.standard
        scope = LangScope(rawValue: d.string(forKey: "langScope") ?? "") ?? .both
        displayName = d.string(forKey: "displayName") ?? "Collector"
        hideValues = d.bool(forKey: "hideValues")
        quickCondition = Condition(rawValue: d.string(forKey: "quickCondition") ?? "") ?? .nm
        if let j = d.object(forKey: "joined") as? Date {
            joined = j
        } else {
            joined = Date()
            d.set(joined, forKey: "joined")
        }
    }

    func open(_ ref: CardRef) { presentedCard = ref }
}

struct RootView: View {
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]

    var body: some View {
        @Bindable var app = app
        ZStack(alignment: .bottom) {
            ZStack {
                ForEach(AppTab.allCases) { tab in
                    NavigationStack { rootView(for: tab) }
                        .opacity(app.tab == tab ? 1 : 0)
                        .allowsHitTesting(app.tab == tab)
                        .accessibilityHidden(app.tab != tab)
                }
            }
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 62) }

            BottomBar(selection: $app.tab, ownership: Ownership(holdings))
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(item: $app.presentedCard) { ref in
            CardDetailSheet(ref: ref)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
        }
        .overlay(alignment: .top) {
            if let err = storeOpenError {
                Text("Storage couldn't open (\(err)). Changes this session won't be saved. Export a backup from Settings once fixed.")
                    .font(.footnote).padding(10).background(Theme.coral, in: RoundedRectangle(cornerRadius: 10)).padding()
            }
        }
    }
}

extension RootView {
    @ViewBuilder func rootView(for tab: AppTab) -> some View {
        switch tab {
        case .sets: CategoryLandingView()
        case .pokedex: PokedexView()
        case .profile: ProfileView()
        case .lists: ListsHomeView()
        case .search: SearchView()
        }
    }
}

struct BottomBar: View {
    @Binding var selection: AppTab
    let ownership: Ownership

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    selection = tab
                } label: {
                    if tab == .profile {
                        avatar
                    } else {
                        VStack(spacing: 4) {
                            Capsule().fill(selection == tab ? Theme.yellow : .clear).frame(width: 18, height: 3)
                            Image(systemName: tab.icon).font(.system(size: 20, weight: .semibold))
                            Text(tab.label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                        }
                        .foregroundStyle(selection == tab ? Theme.text : Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.label)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 2)
        .background(
            Theme.deep
                .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .top)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(Theme.panel).frame(width: 62, height: 62)
            Circle()
                .trim(from: 0, to: max(0.02, ownership.levelProgress))
                .stroke(Theme.yellow, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [6, 3]))
                .rotationEffect(.degrees(-90))
                .frame(width: 56, height: 56)
            Circle().fill(Theme.selected).frame(width: 46, height: 46)
                .overlay(Image(systemName: "moon.stars.fill").font(.system(size: 20)).foregroundStyle(Theme.text))
            Text("\(ownership.level)")
                .font(.system(size: 11, weight: .heavy)).monospacedDigit()
                .foregroundStyle(Theme.deep)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Theme.yellow, in: Capsule())
                .offset(y: 29)
        }
        .overlay(Circle().stroke(selection == .profile ? Theme.yellow : Theme.border, lineWidth: 1.5).frame(width: 62, height: 62))
        .offset(y: -14)
        .frame(maxWidth: .infinity)
        .accessibilityValue("Level \(ownership.level)")
    }
}
