import SwiftUI
import SwiftData

@main
struct PocketArchiveApp: App {
    @State private var accounts = AccountManager.shared

    var body: some Scene {
        WindowGroup {
            AccountRoot()
                .environment(accounts)
        }
    }
}

/// Rebuilds the whole UI (state, queries, caches) whenever the account changes, so nothing
/// from a previous account can stay on screen after sign-out or a switch.
struct AccountRoot: View {
    @Environment(AccountManager.self) private var accounts

    var body: some View {
        AccountScoped(accountID: accounts.accountID)
            .modelContainer(accounts.container)
            .id(accounts.accountID)
    }
}

private struct AccountScoped: View {
    let accountID: String
    @State private var app: AppState

    init(accountID: String) {
        self.accountID = accountID
        _app = State(initialValue: AppState(account: accountID))
    }

    var body: some View {
        RootView()
            .environment(app)
            .preferredColorScheme(app.settings.appearance.scheme)
            .tint(Theme.accent)
            .task { await PhysicalPolicy.refresh() }
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case explore, collection, scan, artists, lists, profile
    var id: String { rawValue }
    var label: String {
        switch self {
        case .explore: return "Explore"; case .collection: return "Collection"; case .scan: return "Scan"
        case .artists: return "Artists"; case .lists: return "Lists"; case .profile: return "Profile"
        }
    }
    var icon: String {
        switch self {
        case .explore: return "safari.fill"; case .collection: return "square.stack.3d.up.fill"
        case .scan: return "camera.viewfinder"; case .artists: return "paintpalette.fill"
        case .lists: return "list.bullet.rectangle.portrait.fill"; case .profile: return "person.crop.circle.fill"
        }
    }
}

/// Per-account UI state. Settings are stored per account.
@Observable
final class AppState {
    let account: String
    var tab: AppTab = .explore
    var presentedCard: CardRef?
    var explorePath = NavigationPath()
    var settings: SettingsData {
        didSet {
            SettingsStore.save(settings, account: account)
            if settings.themeStyle != Theme.style { Theme.style = settings.themeStyle }
        }
    }

    init(account: String) {
        self.account = account
        let s = SettingsStore.load(account: account)
        settings = s
        Theme.style = s.themeStyle
    }

    var scope: LangScope {
        get { settings.scope }
        set { settings.scope = newValue }
    }
    var hideValues: Bool {
        get { settings.hideValues }
        set { settings.hideValues = newValue }
    }
    var quickCondition: Condition {
        get { settings.quickCondition }
        set { settings.quickCondition = newValue }
    }

    func open(_ ref: CardRef) { presentedCard = ref }

    /// Opens a printing by key ("en/base1-4"): deep links and UI-test launch arguments share this path.
    func open(key: String) {
        guard let (lang, id) = CardRef.parse(key: key) else { return }
        Task { @MainActor in
            if let d = try? await CatalogAPI.shared.card(lang, id) { self.open(CardRef(lang: lang, detail: d)) }
        }
    }

    /// UI-test hooks: `-openSet en/mep` pushes that set's grid; `-openCard en/base1-4` presents a card.
    func applyLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let s = value("-openSet"), let (lang, id) = CardRef.parse(key: s) {
            tab = .explore
            explorePath.append(Route.set(lang, id))
        }
        if let c = value("-openCard") { open(key: c) }
        if value("-openRoute") == "imageReview" {
            tab = .explore
            explorePath.append(Route.imageReview)
        }
    }
}

struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(AccountManager.self) private var accounts
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @Query private var profiles: [ProfileRecord]
    @State private var importMessage: String?

    var body: some View {
        @Bindable var app = app
        ZStack(alignment: .bottom) {
            ZStack {
                ForEach(AppTab.allCases) { tab in
                    Group {
                        if tab == .explore {
                            NavigationStack(path: $app.explorePath) { rootView(for: tab) }
                        } else {
                            NavigationStack { rootView(for: tab) }
                        }
                    }
                        .opacity(app.tab == tab ? 1 : 0)
                        .allowsHitTesting(app.tab == tab)
                        .accessibilityHidden(app.tab != tab)
                }
            }
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 62) }

            BottomBar(selection: $app.tab, ownership: Ownership(holdings), avatar: profiles.first.flatMap { ProfileImages.avatar($0, account: app.account) })
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onOpenURL { url in
            // pocketarchive://card/en/base1-4 opens that printing (shareable links, UI tests).
            guard url.scheme == "pocketarchive", url.host == "card" else { return }
            app.open(key: String(url.path.dropFirst()))
        }
        .task { app.applyLaunchArguments() }
        .sheet(item: $app.presentedCard) { ref in
            CardDetailSheet(ref: ref)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
        }
        .overlay(alignment: .top) {
            if let err = accounts.storeError {
                Text("Storage couldn't open (\(err)). Changes this session won't be saved. Export a backup from Settings once fixed.")
                    .font(.footnote).foregroundStyle(.white).padding(10).background(Theme.coral, in: RoundedRectangle(cornerRadius: 10)).padding()
            }
        }
        .alert("Bring your guest collection?", isPresented: Binding(get: { accounts.pendingGuestImport }, set: { accounts.pendingGuestImport = $0 })) {
            Button("Import") {
                GuestImport.markOffered(account: app.account)
                do { importMessage = try GuestImport.run(into: ctx); Task { await accounts.sync() } }
                catch { importMessage = "Import failed, nothing changed: \(error.localizedDescription)" }
            }
            Button("Not now", role: .cancel) { GuestImport.markOffered(account: app.account) }
        } message: {
            Text("This device has cards, lists or binders saved without an account. Copy them into \(accounts.email)? A backup is made first and the guest copy stays on this device. You can also do this later from Settings → Account.")
        }
        .alert("Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK") { importMessage = nil }
        } message: { Text(importMessage ?? "") }
        .task {
            ensureProfile()
            PortfolioRecorder.recordToday(in: ctx, currency: app.settings.currency)
            if accounts.isSignedIn { await accounts.sync() }
        }
    }

    private func ensureProfile() {
        if profiles.isEmpty {
            let p = ProfileRecord()
            p.displayName = app.settings.displayName
            if app.account == AccountID.guest, let j = UserDefaults.standard.object(forKey: "joined") as? Date { p.joined = j }
            ctx.insert(p)
            try? ctx.save()
        }
    }
}

extension RootView {
    @ViewBuilder func rootView(for tab: AppTab) -> some View {
        switch tab {
        case .explore: ExploreView()
        case .collection: CollectionView()
        case .scan: ScanHomeView()
        case .artists: ArtistsView()
        case .lists: ListsHomeView()
        case .profile: ProfileView()
        }
    }
}

struct BottomBar: View {
    @Binding var selection: AppTab
    let ownership: Ownership
    let avatar: UIImage?

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    selection = tab
                } label: {
                    if tab == .scan {
                        scanButton
                    } else if tab == .profile {
                        avatarView
                    } else {
                        VStack(spacing: 4) {
                            Capsule().fill(selection == tab ? Theme.accent : .clear).frame(width: 18, height: 3)
                            Image(systemName: tab.icon).font(.pa(19, .semibold))
                            Text(tab.label).font(.pa(10, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(selection == tab ? Theme.text : Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.label)
                .accessibilityIdentifier("tab-\(tab.rawValue)")
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
        .background(
            Theme.panel
                .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .top)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var scanButton: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Theme.accent, Theme.accent2], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 50, height: 50)
                    .shadow(color: Theme.accent.opacity(0.35), radius: 8, y: 3)
                Image(systemName: "camera.viewfinder").font(.pa(21, .bold)).foregroundStyle(Theme.onAccent)
            }
            Text("Scan").font(.pa(10, .semibold)).foregroundStyle(selection == .scan ? Theme.text : Theme.secondary)
        }
        .offset(y: -8)
        .frame(maxWidth: .infinity)
    }

    private var avatarView: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .trim(from: 0, to: max(0.02, ownership.levelProgress))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 34, height: 34)
                Group {
                    if let avatar {
                        Image(uiImage: avatar).resizable().scaledToFill()
                    } else {
                        Image(systemName: "person.fill").font(.pa(14)).foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.selected)
                    }
                }
                .frame(width: 27, height: 27).clipShape(Circle())
            }
            Text("Lv \(ownership.level)").font(.pa(10, .semibold)).monospacedDigit()
                .foregroundStyle(selection == .profile ? Theme.text : Theme.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 54)
        .accessibilityValue("Level \(ownership.level)")
    }
}
