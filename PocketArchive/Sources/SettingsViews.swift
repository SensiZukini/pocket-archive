import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(AccountManager.self) private var accounts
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
            Section {
                NavigationLink(value: Route.account) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(accounts.isSignedIn ? accounts.email : "Account")
                            Text(accounts.isSignedIn ? "Signed in · syncing" : (SupabaseConfig.isConfigured ? "Guest · sign in to sync" : "Guest · accounts need setup"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "person.crop.circle") }
                }
                .accessibilityIdentifier("settings-account")
            }
            Section("Appearance") {
                Picker("Theme", selection: $app.settings.appearance) { ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Accent palette")
                    HStack(spacing: 12) {
                        ForEach(AccentPalette.allCases) { p in
                            Button { app.settings.palette = p } label: {
                                Circle().fill(LinearGradient(colors: [p.accent, p.accent2], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 36, height: 36)
                                    .overlay(Circle().stroke(Theme.text, lineWidth: app.settings.palette == p ? 3 : 0).padding(-4))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(p.label) palette")
                            .accessibilityAddTraits(app.settings.palette == p ? .isSelected : [])
                        }
                    }
                }
                .padding(.vertical, 4)
                Picker("Style", selection: $app.settings.colorful) { Text("Colorful").tag(true); Text("Subtle").tag(false) }
                Picker("Density", selection: $app.settings.compact) { Text("Comfortable").tag(false); Text("Compact").tag(true) }
                Toggle("Reduce motion", isOn: $app.settings.reduceMotion)
            }
            Section("Collection") {
                Picker("Card languages", selection: $app.settings.scope) { ForEach(LangScope.allCases) { Text($0.label).tag($0) } }
                Picker("Quick-add condition", selection: $app.settings.quickCondition) { ForEach(Condition.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("Hide monetary values", isOn: $app.settings.hideValues)
                Toggle("Confirm before removing copies", isOn: $app.settings.confirmRemovals)
            }
            Section {
                Toggle("Haptics on capture", isOn: $app.settings.scanHaptics)
                Picker("Match languages", selection: $app.settings.scanDefaultLanguage) { ForEach(LangScope.allCases) { Text($0.label).tag($0) } }
                Toggle("Review before adding", isOn: $app.settings.scanReviewBeforeCommit)
            } header: { Text("Scanner") } footer: {
                Text("The scanner captures only when you tap the shutter. Only the card inside the outline is analyzed. Scans are drafts until you finish the review; photos stay on this device.")
            }
            Section("Binder & printing") {
                Picker("Paper", selection: $app.settings.paper) { ForEach(PaperPref.allCases) { Text($0.label).tag($0) } }
                Toggle("Cut lines on printouts", isOn: $app.settings.cutLines)
                Stepper("New binder: \(app.settings.binderColumns) columns", value: $app.settings.binderColumns, in: 2...4)
                Stepper("New binder: \(app.settings.binderRows) rows", value: $app.settings.binderRows, in: 2...4)
            }
            Section {
                Picker("Price source", selection: $app.settings.currency) { ForEach(PriceCurrencyPref.allCases) { Text($0.label).tag($0) } }
                Toggle("Show when prices were updated", isOn: $app.settings.showPriceAge)
            } header: { Text("Pricing") } footer: {
                Text("Prices are provider aggregates via TCGdex. Japanese-market prices aren't available from a permitted source.")
            }
            Section("Backup (JSON)") {
                Button("Create backup file") {
                    do { exportURL = try Backup.export(ctx); message = nil } catch { message = "Backup failed: \(error.localizedDescription)" }
                }
                if let exportURL { ShareLink(item: exportURL) { Label("Save \(exportURL.lastPathComponent)", systemImage: "square.and.arrow.up") } }
                Toggle("Replace current data when restoring", isOn: $replace)
                Button("Restore from backup…") { importing = true }
                Text(replace ? "Replace removes current holdings, lists and binders first (a safety backup is written first)." : "Merge adds records that aren't already here; restoring the same file twice won't double anything.")
                    .font(.footnote).foregroundStyle(.secondary)
                let local = Backup.localBackups()
                if !local.isEmpty {
                    DisclosureGroup("Automatic safety backups (\(local.count))") {
                        ForEach(local, id: \.self) { u in ShareLink(item: u) { Text(u.lastPathComponent).font(.footnote) } }
                    }
                }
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
                Button("Delete this account's collection on this device…", role: .destructive) { confirmClear = true }
            }
            Section("About") {
                Text("Card data & prices: TCGdex (tcgdex.dev). Extra English images: Pokémon TCG API image host, matched by set, number and name. Card data and pictures for cards TCGdex lacks: CardCorpus (cardcorpus.com, CC BY 4.0), each checked against the printed set, number and name. Pokédex data: PokéAPI. Pokémon and card images are © their owners; this is an unofficial fan app.")
                    .font(.footnote).foregroundStyle(.secondary)
                NavigationLink("About the catalog & sources", value: Route.about)
                NavigationLink("Data status", value: Route.dataStatus)
                NavigationLink("Image health", value: Route.imageHealth)
                NavigationLink("Image review (internal)", value: Route.imageReview)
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
                    if replace { Backup.safetyBackupOnce(ctx, reason: "restore-\(Int(Date().timeIntervalSince1970))") }
                    message = try Backup.restore(data, replace: replace, in: ctx)
                } catch {
                    message = "Restore failed, nothing was changed: \(error.localizedDescription)"
                    ctx.rollback()
                }
            case .failure(let e):
                message = e.localizedDescription
            }
        }
        .confirmationDialog("Delete all holdings, lists, binders and activity for this account on this device? Export a backup first.", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) {
                _ = try? Backup.writeBackup(ctx, folder: "Backups", prefix: "before-delete-all")
                if accounts.isSignedIn {
                    for h in (try? ctx.fetch(FetchDescriptor<Holding>())) ?? [] { SyncTombstones.record(holding: h.uid) }
                    for l in (try? ctx.fetch(FetchDescriptor<CardList>())) ?? [] { SyncTombstones.record(list: l.uid) }
                    for b in (try? ctx.fetch(FetchDescriptor<Binder>())) ?? [] { SyncTombstones.record(binder: b.uid) }
                }
                try? ctx.delete(model: Holding.self)
                try? ctx.delete(model: CardList.self)
                try? ctx.delete(model: ListEntry.self)
                try? ctx.delete(model: Binder.self)
                try? ctx.delete(model: ActivityEvent.self)
                try? ctx.delete(model: CardSnapshot.self)
                try? ctx.save()
                message = "Collection deleted. A backup was saved under Automatic safety backups."
            }
        }
    }
}

// MARK: - Account

struct AccountView: View {
    @Environment(AccountManager.self) private var accounts
    @Environment(\.modelContext) private var ctx
    @State private var email = ""
    @State private var password = ""
    @State private var creating = false
    @State private var busy = false
    @State private var message: String?
    @State private var serverURL = UserDefaults.standard.string(forKey: "supabase.url") ?? ""
    @State private var anonKey = UserDefaults.standard.string(forKey: "supabase.anonKey") ?? ""
    @State private var confirmForget = false

    var body: some View {
        Form {
            if accounts.isSignedIn {
                Section("Signed in") {
                    LabeledContent("Email", value: accounts.email)
                    Button(accounts.syncing ? "Syncing…" : "Sync now") { Task { await accounts.sync() } }.disabled(accounts.syncing)
                    if let d = accounts.lastSync { Text("Last sync \(d.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundStyle(.secondary) }
                    if let m = accounts.syncMessage { Text(m).font(.footnote) }
                }
                Section {
                    Button("Import this device's guest collection") {
                        do { message = try GuestImport.run(into: ctx); Task { await accounts.sync() } }
                        catch { message = "Import failed, nothing changed: \(error.localizedDescription)" }
                    }
                } footer: { Text("Copies cards, lists and binders saved without an account. Safe to run twice; nothing is duplicated.") }
                Section {
                    Button("Sign out") { Task { await accounts.signOut() } }
                        .accessibilityIdentifier("sign-out")
                    Button("Sign out and remove this account's data from this device", role: .destructive) { confirmForget = true }
                } footer: {
                    Text("Signing out switches to the guest collection. Your account data stays in your account.")
                }
            } else if SupabaseConfig.isConfigured {
                Section(creating ? "Create account" : "Sign in") {
                    TextField("Email", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password (8+ characters)", text: $password).textContentType(creating ? .newPassword : .password)
                    Button(busy ? "Please wait…" : (creating ? "Create account" : "Sign in")) { Task { await submit() } }
                        .disabled(busy || !email.contains("@") || password.count < 8)
                    Button(creating ? "I already have an account" : "Create a new account") { creating.toggle() }.font(.footnote)
                }
                Section {
                    Text("Your collection syncs to your own account and is private: the server only lets you read and change your own rows. Passwords are handled by Supabase Auth and never stored by the app.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Section("Accounts need setup") {
                    Text("This build isn't connected to a Supabase project yet, so the app runs as a private guest collection on this device. To enable accounts, follow docs/SETUP.md, then paste the project URL and the anon (public) key here.")
                        .font(.footnote)
                }
            }
            Section {
                TextField("https://YOUR-PROJECT.supabase.co", text: $serverURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("Anon public key", text: $anonKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Save server") {
                    SupabaseConfig.set(url: serverURL, anonKey: anonKey)
                    message = SupabaseConfig.isConfigured ? "Server saved." : "That doesn't look like a Supabase URL and key."
                }
            } header: { Text("Server") } footer: {
                Text("Only the public anon key belongs here. Never paste a service-role key into the app.")
            }
            if let message { Section { Text(message) } }
        }
        .navigationTitle("Account")
        .confirmationDialog("Remove this account's local copy from this device and sign out? Unsynced changes will be lost.", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Remove and sign out", role: .destructive) { Task { await accounts.signOutAndForgetDevice() } }
        }
    }

    @MainActor
    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            if creating {
                let signedIn = try await accounts.signUp(email: email, password: password)
                message = signedIn ? nil : "Check your email to confirm the account, then sign in."
            } else {
                try await accounts.signIn(email: email, password: password)
            }
            password = ""
        } catch {
            message = error.localizedDescription
        }
    }
}
