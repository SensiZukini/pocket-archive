import Foundation
import SwiftData
import Security
import SwiftUI

enum AccountID {
    static let guest = "guest"
}

// MARK: - Configuration

/// Supabase project URL + anon (publishable) key. The anon key is designed to be public: all
/// protection comes from row-level security on the server. No service-role key ever ships here.
enum SupabaseConfig {
    static var url: URL? {
        let s = UserDefaults.standard.string(forKey: "supabase.url") ?? (Bundle.main.object(forInfoDictionaryKey: "PASupabaseURL") as? String) ?? ""
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("https://"), let u = URL(string: t) else { return nil }
        return u
    }
    static var anonKey: String {
        let s = UserDefaults.standard.string(forKey: "supabase.anonKey") ?? (Bundle.main.object(forInfoDictionaryKey: "PASupabaseAnonKey") as? String) ?? ""
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var isConfigured: Bool { url != nil && !anonKey.isEmpty && !anonKey.hasPrefix("$(") }

    static func set(url: String, anonKey: String) {
        UserDefaults.standard.set(url, forKey: "supabase.url")
        UserDefaults.standard.set(anonKey, forKey: "supabase.anonKey")
    }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "app.pocketarchive.session"

    static func save(_ data: Data, account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func delete(account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Auth + REST client

struct AuthSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String
}

enum SupabaseError: LocalizedError {
    case notConfigured, http(Int, String), noSession, decode
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Accounts aren't set up yet. Add your Supabase project in Settings → Account."
        case .http(let c, let m): return m.isEmpty ? "Server error (HTTP \(c))." : m
        case .noSession: return "You're signed out."
        case .decode: return "Unexpected response from the server."
        }
    }
}

actor SupabaseClient {
    static let shared = SupabaseClient()
    private let session = URLSession(configuration: .ephemeral)

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static let isoPlain = ISO8601DateFormatter()

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let x = iso.date(from: s) ?? isoPlain.date(from: s) { return x }
            // Postgres "date" columns
            let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
            if let x = f.date(from: String(s.prefix(10))) { return x }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "bad date"))
        }
        return d
    }
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer(); try c.encode(iso.string(from: date))
        }
        return e
    }

    private func base() throws -> (URL, String) {
        guard let u = SupabaseConfig.url, SupabaseConfig.isConfigured else { throw SupabaseError.notConfigured }
        return (u, SupabaseConfig.anonKey)
    }

    private func send(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw SupabaseError.decode }
        if !(200..<300).contains(http.statusCode) {
            // Surface the server's message, never the request (which may carry tokens).
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let msg = (obj?["msg"] ?? obj?["message"] ?? obj?["error_description"] ?? obj?["error"]) as? String ?? ""
            throw SupabaseError.http(http.statusCode, msg)
        }
        return (data, http)
    }

    private struct TokenResponse: Decodable {
        var accessToken: String; var refreshToken: String; var expiresIn: Double
        var user: User
        struct User: Decodable { var id: String; var email: String? }
    }

    private func tokenRequest(_ query: String, body: [String: String]) async throws -> AuthSession {
        let (u, key) = try base()
        var req = URLRequest(url: u.appendingPathComponent("auth/v1/token").appending(queryItems: [URLQueryItem(name: "grant_type", value: query)]))
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await send(req)
        guard let t = try? Self.decoder.decode(TokenResponse.self, from: data) else { throw SupabaseError.decode }
        return AuthSession(accessToken: t.accessToken, refreshToken: t.refreshToken, expiresAt: Date().addingTimeInterval(t.expiresIn - 60),
                           userId: t.user.id.lowercased(), email: t.user.email ?? "")
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        try await tokenRequest("password", body: ["email": email, "password": password])
    }

    /// Returns a session when the project doesn't require email confirmation; nil when the user
    /// must confirm their email first.
    func signUp(email: String, password: String) async throws -> AuthSession? {
        let (u, key) = try base()
        var req = URLRequest(url: u.appendingPathComponent("auth/v1/signup"))
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        let (data, _) = try await send(req)
        if let t = try? Self.decoder.decode(TokenResponse.self, from: data) {
            return AuthSession(accessToken: t.accessToken, refreshToken: t.refreshToken, expiresAt: Date().addingTimeInterval(t.expiresIn - 60),
                               userId: t.user.id.lowercased(), email: t.user.email ?? email)
        }
        return nil
    }

    func refresh(_ s: AuthSession) async throws -> AuthSession {
        try await tokenRequest("refresh_token", body: ["refresh_token": s.refreshToken])
    }

    func signOut(_ s: AuthSession) async {
        guard let (u, key) = try? base() else { return }
        var req = URLRequest(url: u.appendingPathComponent("auth/v1/logout"))
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(s.accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await send(req)
    }

    /// PostgREST call as the signed-in user.
    func rest(_ s: AuthSession, _ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil, prefer: String? = nil) async throws -> Data {
        let (u, key) = try base()
        var url = u.appendingPathComponent("rest/v1/\(path)")
        if !query.isEmpty { url = url.appending(queryItems: query) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(s.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        req.httpBody = body
        return try await send(req).0
    }

    /// Public (anon) read, used for catalog status and price history.
    func publicGet(_ path: String, query: [URLQueryItem]) async throws -> Data {
        let (u, key) = try base()
        var req = URLRequest(url: u.appendingPathComponent("rest/v1/\(path)").appending(queryItems: query))
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return try await send(req).0
    }

    func upload(_ s: AuthSession, bucket: String, path: String, data: Data, contentType: String) async throws {
        let (u, key) = try base()
        var req = URLRequest(url: u.appendingPathComponent("storage/v1/object/\(bucket)/\(path)"))
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(s.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        req.httpBody = data
        _ = try await send(req)
    }

    func deleteObject(_ s: AuthSession, bucket: String, path: String) async throws {
        let (u, key) = try base()
        var req = URLRequest(url: u.appendingPathComponent("storage/v1/object/\(bucket)/\(path)"))
        req.httpMethod = "DELETE"
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(s.accessToken)", forHTTPHeaderField: "Authorization")
        _ = try await send(req)
    }
}

// MARK: - Account manager (one local store per account)

@Observable
@MainActor
final class AccountManager {
    static let shared = AccountManager()
    /// Read by code that runs outside SwiftUI (tombstones). Updated on every switch.
    nonisolated(unsafe) static var currentID: String = AccountID.guest

    private(set) var accountID: String = AccountID.guest
    private(set) var session: AuthSession?
    private(set) var container: ModelContainer
    private(set) var storeError: String?
    var lastSync: Date?
    var syncMessage: String?
    var syncing = false
    /// Guest data that can be copied into the signed-in account.
    var pendingGuestImport = false

    var isSignedIn: Bool { session != nil }
    var email: String { session?.email ?? "" }

    private init() {
        let (c, err) = Self.openStore(account: AccountID.guest)
        container = c
        storeError = err
        if let data = Keychain.load(account: "current"), let s = try? JSONDecoder().decode(AuthSession.self, from: data) {
            activate(session: s, announce: false)
        }
    }

    static func storeURL(account: String) -> URL? {
        guard account != AccountID.guest else { return nil }
        let dir = URL.applicationSupportDirectory.appendingPathComponent("Accounts/\(account)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("PocketArchive.store")
    }

    nonisolated static func accountDirectory(_ account: String) -> URL {
        let dir = URL.applicationSupportDirectory.appendingPathComponent(account == AccountID.guest ? "Guest" : "Accounts/\(account)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Guest keeps the store used by the single-user version, so existing collections and lists
    /// are preserved. Each signed-in account gets its own file; nothing is shared between them.
    static func openStore(account: String) -> (ModelContainer, String?) {
        let schema = Schema(Schema1.models)
        let config: ModelConfiguration
        if let url = storeURL(account: account) {
            config = ModelConfiguration(schema: schema, url: url)
        } else {
            config = ModelConfiguration("PocketArchive", schema: schema)
        }
        do {
            return (try ModelContainer(for: schema, configurations: [config]), nil)
        } catch {
            // Never silently wipe a collection: open an empty in-memory store and say so.
            let mem = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
            return (mem, error.localizedDescription)
        }
    }

    private func activate(session s: AuthSession, announce: Bool) {
        session = s
        let id = s.userId
        let (c, err) = Self.openStore(account: id)
        container = c
        storeError = err
        accountID = id
        Self.currentID = id
        if let data = try? JSONEncoder().encode(s) { Keychain.save(data, account: "current") }
        pendingGuestImport = GuestImport.guestHasData() && !GuestImport.alreadyOffered(account: id)
    }

    func signIn(email: String, password: String) async throws {
        let s = try await SupabaseClient.shared.signIn(email: email, password: password)
        activate(session: s, announce: true)
        await sync()
    }

    /// Returns false when the user must confirm their email before signing in.
    func signUp(email: String, password: String) async throws -> Bool {
        guard let s = try await SupabaseClient.shared.signUp(email: email, password: password) else { return false }
        activate(session: s, announce: true)
        await sync()
        return true
    }

    /// Signs out and switches to the guest store. The previous account's local file stays on
    /// this device (so offline edits aren't lost) but nothing from it is shown or readable
    /// through the app until that account signs in again.
    func signOut() async {
        if let s = session { await SupabaseClient.shared.signOut(s) }
        Keychain.delete(account: "current")
        session = nil
        let (c, err) = Self.openStore(account: AccountID.guest)
        container = c
        storeError = err
        accountID = AccountID.guest
        Self.currentID = AccountID.guest
        lastSync = nil
        syncMessage = nil
        pendingGuestImport = false
    }

    /// Removes this device's local copy of the signed-in account's data, then signs out.
    func signOutAndForgetDevice() async {
        let id = accountID
        await signOut()
        if id != AccountID.guest {
            try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appendingPathComponent("Accounts/\(id)", isDirectory: true))
            UserDefaults.standard.removeObject(forKey: SettingsStore.key(id))
            UserDefaults.standard.removeObject(forKey: SyncTombstones.key(id))
        }
    }

    func validSession() async throws -> AuthSession {
        guard var s = session else { throw SupabaseError.noSession }
        if s.expiresAt < Date() {
            s = try await SupabaseClient.shared.refresh(s)
            session = s
            if let data = try? JSONEncoder().encode(s) { Keychain.save(data, account: "current") }
        }
        return s
    }

    func sync() async {
        guard isSignedIn, !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            let s = try await validSession()
            let msg = try await SyncService.run(session: s, context: ModelContext(container))
            lastSync = Date()
            syncMessage = msg
        } catch {
            syncMessage = "Sync failed: \(error.localizedDescription) Your changes are kept on this device and will sync next time."
        }
    }
}

// MARK: - Tombstones (deletions to push)

enum SyncTombstones {
    static func key(_ account: String) -> String { "tomb.v1.\(account)" }

    static func record(holding uid: UUID) { add("holdings", uid) }
    static func record(list uid: UUID) { add("lists", uid) }
    static func record(binder uid: UUID) { add("binders", uid) }

    private static func add(_ table: String, _ uid: UUID) {
        let account = AccountManager.currentID
        guard account != AccountID.guest else { return }
        var all = load(account)
        all[table, default: []].append(uid.uuidString.lowercased())
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: key(account)) }
    }

    static func load(_ account: String) -> [String: [String]] {
        guard let d = UserDefaults.standard.data(forKey: key(account)) else { return [:] }
        return (try? JSONDecoder().decode([String: [String]].self, from: d)) ?? [:]
    }

    static func clear(_ account: String) { UserDefaults.standard.removeObject(forKey: key(account)) }
}

// MARK: - Sync

/// Two-way sync of the user's private data with Supabase. The server enforces ownership with RLS;
/// the client only ever sends the signed-in user's own rows. Last-writer-wins by updated_at.
@MainActor
enum SyncService {
    struct HoldingRow: Codable {
        var id: UUID; var userId: String; var cardId: String; var variantKey: String; var quantity: Int; var condition: String
        var graded: Bool; var gradingCompany: String?; var grade: String?; var certNumber: String?
        var purchaseMinor: Int?; var purchaseCurrency: String?; var acquiredAt: Date?; var seller: String?; var location: String?
        var notes: String?; var disposed: Bool; var upgradeWanted: Bool; var createdAt: Date; var updatedAt: Date; var deletedAt: Date?
    }
    struct ListRow: Codable {
        var id: UUID; var userId: String; var name: String; var kind: String; var rule: Rule; var favorite: Bool; var notes: String?
        var createdAt: Date; var updatedAt: Date; var deletedAt: Date?
        struct Rule: Codable { var dexId: Int?; var langs: String?; var illustrator: String?; var excluded: String?; var cover: String? }
    }
    struct EntryRow: Codable {
        var id: UUID; var userId: String; var listId: UUID; var cardId: String; var desiredQuantity: Int; var targetMinor: Int?
        var targetCurrency: String?; var priority: Int; var notes: String?; var cardRef: CardRef?
        // Wishlist targets (optional so older rows and servers without the column still work).
        var variantKey: String? = nil; var target: ListEntry.SyncTarget? = nil
    }
    struct BinderRow: Codable {
        var id: UUID; var userId: String; var name: String; var layout: Layout; var createdAt: Date; var updatedAt: Date; var deletedAt: Date?
        struct Layout: Codable {
            var columns: Int; var rows: Int; var slots: String; var source: String; var scope: String
            // Binder Studio (optional so older rows and clients still decode).
            var pages: String? = nil; var mode: String? = nil; var unplaced: String? = nil
            var representative: String? = nil; var options: String? = nil; var rule: String? = nil
        }
    }
    struct ProfileRow: Codable {
        var userId: String; var displayName: String; var bio: String?; var preferredLanguage: String; var avatarPath: String?; var settings: SettingsData?
    }

    static func run(session s: AuthSession, context ctx: ModelContext) async throws -> String {
        let enc = SupabaseClient.encoder
        let dec = SupabaseClient.decoder
        let uid = s.userId
        let client = SupabaseClient.shared
        let upsert = "resolution=merge-duplicates,return=minimal"

        // 1. Push deletions.
        let tomb = SyncTombstones.load(uid)
        let now = SupabaseClient.iso.string(from: Date())
        for (table, ids) in tomb where !ids.isEmpty {
            let body = try JSONSerialization.data(withJSONObject: ["deleted_at": now])
            for chunk in stride(from: 0, to: ids.count, by: 50).map({ Array(ids[$0..<min($0 + 50, ids.count)]) }) {
                _ = try await client.rest(s, "PATCH", table, query: [URLQueryItem(name: "id", value: "in.(\(chunk.joined(separator: ",")))")], body: body)
            }
        }
        SyncTombstones.clear(uid)

        // 2. Pull remote rows and merge (newer wins).
        let remoteH = try dec.decode([HoldingRow].self, from: try await client.rest(s, "GET", "holdings", query: [URLQueryItem(name: "select", value: "*")]))
        let localH = try ctx.fetch(FetchDescriptor<Holding>())
        var byId = Dictionary(localH.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        var pulled = 0
        for r in remoteH {
            if let l = byId[r.id] {
                if r.deletedAt != nil { ctx.delete(l); byId[r.id] = nil; continue }
                guard r.updatedAt > l.updatedAt.addingTimeInterval(0.5) else { continue }
                apply(r, to: l)
                pulled += 1
            } else if r.deletedAt == nil {
                let h = Holding(cardKey: r.cardId, variantKey: r.variantKey, quantity: r.quantity, condition: Condition(rawValue: r.condition) ?? .unknown)
                h.uid = r.id
                apply(r, to: h)
                ctx.insert(h)
                byId[r.id] = h
                pulled += 1
            }
        }
        let remoteL = try dec.decode([ListRow].self, from: try await client.rest(s, "GET", "lists", query: [URLQueryItem(name: "select", value: "*")]))
        let localL = try ctx.fetch(FetchDescriptor<CardList>())
        var listById = Dictionary(localL.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        for r in remoteL {
            if let l = listById[r.id] {
                if r.deletedAt != nil { ctx.delete(l); listById[r.id] = nil; continue }
                guard r.updatedAt > l.updatedAt.addingTimeInterval(0.5) else { continue }
                apply(r, to: l)
            } else if r.deletedAt == nil {
                let l = CardList(name: r.name, kind: ListKind(rawValue: r.kind) ?? .manual)
                l.uid = r.id
                apply(r, to: l)
                ctx.insert(l)
                listById[r.id] = l
            }
        }
        let remoteE = try dec.decode([EntryRow].self, from: try await client.rest(s, "GET", "list_entries", query: [URLQueryItem(name: "select", value: "*")]))
        let localE = try ctx.fetch(FetchDescriptor<ListEntry>())
        let localEIds = Set(localE.map(\.uid))
        for r in remoteE where !localEIds.contains(r.id) && listById[r.listId] != nil {
            guard let ref = r.cardRef else { continue }
            let e = ListEntry(listId: r.listId, ref: ref)
            e.uid = r.id; e.desiredQuantity = r.desiredQuantity; e.targetCents = r.targetMinor
            e.targetCurrency = r.targetCurrency ?? "USD"; e.priority = r.priority; e.notes = r.notes ?? ""
            e.variantKey = r.variantKey ?? ""
            e.apply(r.target)
            ctx.insert(e)
        }
        let remoteB = try dec.decode([BinderRow].self, from: try await client.rest(s, "GET", "binders", query: [URLQueryItem(name: "select", value: "*")]))
        let localB = try ctx.fetch(FetchDescriptor<Binder>())
        var binderById = Dictionary(localB.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        for r in remoteB {
            if let b = binderById[r.id] {
                if r.deletedAt != nil { ctx.delete(b); binderById[r.id] = nil; continue }
                guard r.updatedAt > b.updatedAt.addingTimeInterval(0.5) else { continue }
                b.name = r.name; b.columns = r.layout.columns; b.rows = r.layout.rows; b.slotsJSON = r.layout.slots; b.updatedAt = r.updatedAt
                r.layout.applyStudio(to: b)
            } else if r.deletedAt == nil {
                let b = Binder(name: r.name, source: r.layout.source, scope: LangScope(rawValue: r.layout.scope) ?? .both, columns: r.layout.columns, rows: r.layout.rows, refs: [])
                b.uid = r.id; b.slotsJSON = r.layout.slots; b.createdAt = r.createdAt; b.updatedAt = r.updatedAt
                r.layout.applyStudio(to: b)
                ctx.insert(b)
                binderById[r.id] = b
            }
        }
        try ctx.save()

        // 3. Push local state (idempotent upserts keyed by id).
        let hRows = try ctx.fetch(FetchDescriptor<Holding>()).map { h in
            HoldingRow(id: h.uid, userId: uid, cardId: h.cardKey, variantKey: h.variantRaw, quantity: h.quantity, condition: h.conditionRaw,
                       graded: h.graded, gradingCompany: h.gradingCompany, grade: h.grade, certNumber: h.certNumber,
                       purchaseMinor: h.purchaseCents, purchaseCurrency: h.purchaseCurrency, acquiredAt: h.acquiredAt, seller: h.seller,
                       location: h.location, notes: h.notes, disposed: h.disposed, upgradeWanted: h.upgradeWanted,
                       createdAt: h.createdAt, updatedAt: h.updatedAt, deletedAt: nil)
        }
        for chunk in stride(from: 0, to: hRows.count, by: 200).map({ Array(hRows[$0..<min($0 + 200, hRows.count)]) }) {
            _ = try await client.rest(s, "POST", "holdings", query: [URLQueryItem(name: "on_conflict", value: "id")], body: try enc.encode(chunk), prefer: upsert)
        }
        let lists = try ctx.fetch(FetchDescriptor<CardList>())
        let lRows = lists.map { l in
            ListRow(id: l.uid, userId: uid, name: l.name, kind: l.kindRaw,
                    rule: .init(dexId: l.ruleDexId, langs: l.ruleLangsCSV, illustrator: l.ruleIllustrator, excluded: l.excludedKeysCSV, cover: l.coverImage),
                    favorite: l.favorite, notes: l.notes, createdAt: l.createdAt, updatedAt: l.updatedAt, deletedAt: nil)
        }
        if !lRows.isEmpty {
            _ = try await client.rest(s, "POST", "lists", query: [URLQueryItem(name: "on_conflict", value: "id")], body: try enc.encode(lRows), prefer: upsert)
        }
        let listIds = Set(lists.map(\.uid))
        let eRows = try ctx.fetch(FetchDescriptor<ListEntry>()).filter { listIds.contains($0.listId) }.map { e in
            EntryRow(id: e.uid, userId: uid, listId: e.listId, cardId: e.cardKey, desiredQuantity: e.desiredQuantity, targetMinor: e.targetCents,
                     targetCurrency: e.targetCurrency, priority: e.priority, notes: e.notes, cardRef: e.ref,
                     variantKey: e.variantKey.isEmpty ? nil : e.variantKey, target: e.syncTarget)
        }
        for chunk in stride(from: 0, to: eRows.count, by: 200).map({ Array(eRows[$0..<min($0 + 200, eRows.count)]) }) {
            do {
                _ = try await client.rest(s, "POST", "list_entries", query: [URLQueryItem(name: "on_conflict", value: "id")], body: try enc.encode(chunk), prefer: upsert)
            } catch {
                // A server without the `target` column (migration 20261216000002 not applied yet): push the
                // basic fields so nothing is lost; wishlist target details stay on this device until then.
                let basic = chunk.map { r -> EntryRow in var r = r; r.target = nil; return r }
                _ = try await client.rest(s, "POST", "list_entries", query: [URLQueryItem(name: "on_conflict", value: "id")], body: try enc.encode(basic), prefer: upsert)
            }
        }
        let bRows = try ctx.fetch(FetchDescriptor<Binder>()).map { b in
            BinderRow(id: b.uid, userId: uid, name: b.name, layout: .init(columns: b.columns, rows: b.rows, slots: b.slotsJSON, source: b.source, scope: b.langScopeRaw,
                                                                       pages: b.pagesJSON, mode: b.modeRaw, unplaced: b.unplacedJSON,
                                                                       representative: b.representativeRaw, options: b.optionsJSON, rule: b.ruleJSON),
                      createdAt: b.createdAt, updatedAt: b.updatedAt, deletedAt: nil)
        }
        if !bRows.isEmpty {
            _ = try await client.rest(s, "POST", "binders", query: [URLQueryItem(name: "on_conflict", value: "id")], body: try enc.encode(bRows), prefer: upsert)
        }

        // 4. Card facts for holdings that arrived from another device (bounded).
        let known = Set(try ctx.fetch(FetchDescriptor<CardSnapshot>()).map(\.cardKey))
        let missing = Array(Set(try ctx.fetch(FetchDescriptor<Holding>()).map(\.cardKey)).subtracting(known)).prefix(150)
        for key in missing {
            guard let (lang, id) = CardRef.parse(key: key), let d = try? await CatalogAPI.shared.card(lang, id) else { continue }
            _ = CollectionOps.snapshot(for: CardRef(lang: lang, detail: d), detail: d, in: ctx)
        }
        try ctx.save()
        return "Synced \(hRows.count) copies, \(lRows.count) lists and \(bRows.count) binders\(pulled > 0 ? " · \(pulled) updates from other devices" : "")."
    }

    private static func apply(_ r: HoldingRow, to h: Holding) {
        h.cardKey = r.cardId; h.variantRaw = r.variantKey; h.quantity = r.quantity; h.conditionRaw = r.condition
        h.graded = r.graded; h.gradingCompany = r.gradingCompany ?? ""; h.grade = r.grade ?? ""; h.certNumber = r.certNumber ?? ""
        h.purchaseCents = r.purchaseMinor; h.purchaseCurrency = r.purchaseCurrency ?? "USD"; h.acquiredAt = r.acquiredAt
        h.seller = r.seller ?? ""; h.location = r.location ?? ""; h.notes = r.notes ?? ""; h.disposed = r.disposed
        h.upgradeWanted = r.upgradeWanted; h.createdAt = r.createdAt; h.updatedAt = r.updatedAt
    }

    private static func apply(_ r: ListRow, to l: CardList) {
        l.name = r.name; l.kindRaw = r.kind; l.favorite = r.favorite; l.notes = r.notes ?? ""
        l.ruleDexId = r.rule.dexId; l.ruleLangsCSV = r.rule.langs ?? "en,ja"; l.ruleIllustrator = r.rule.illustrator ?? ""
        l.excludedKeysCSV = r.rule.excluded ?? ""; l.coverImage = r.rule.cover; l.createdAt = r.createdAt; l.updatedAt = r.updatedAt
    }

    static func pushProfile(_ p: ProfileRecord, settings: SettingsData, avatarPath: String?) async throws {
        let s = try await AccountManager.shared.validSession()
        let row = ProfileRow(userId: s.userId, displayName: String(p.displayName.prefix(60)), bio: String(p.bio.prefix(280)),
                             preferredLanguage: p.language, avatarPath: avatarPath, settings: settings)
        _ = try await SupabaseClient.shared.rest(s, "POST", "profiles", query: [URLQueryItem(name: "on_conflict", value: "user_id")],
                                                 body: try SupabaseClient.encoder.encode([row]), prefer: "resolution=merge-duplicates,return=minimal")
    }
}

// MARK: - Guest → account import

@MainActor
enum GuestImport {
    static func offeredKey(_ account: String) -> String { "guestImportOffered.\(account)" }
    static func alreadyOffered(account: String) -> Bool { UserDefaults.standard.bool(forKey: offeredKey(account)) }
    static func markOffered(account: String) { UserDefaults.standard.set(true, forKey: offeredKey(account)) }

    static func guestHasData() -> Bool {
        let (c, _) = AccountManager.openStore(account: AccountID.guest)
        let ctx = ModelContext(c)
        let h = (try? ctx.fetchCount(FetchDescriptor<Holding>())) ?? 0
        let l = (try? ctx.fetchCount(FetchDescriptor<CardList>())) ?? 0
        let b = (try? ctx.fetchCount(FetchDescriptor<Binder>())) ?? 0
        return h + l + b > 0
    }

    /// Copies guest holdings, lists, binders, notes and card facts into the account store.
    /// Idempotent: records keep their ids, so importing twice adds nothing. A backup of the
    /// guest data is written first. Guest data itself is left untouched.
    static func run(into target: ModelContext) throws -> String {
        let (gc, _) = AccountManager.openStore(account: AccountID.guest)
        let guest = ModelContext(gc)
        _ = try? Backup.writeBackup(guest, folder: "Backups", prefix: "guest-before-import")
        let haveH = Set(try target.fetch(FetchDescriptor<Holding>()).map(\.uid))
        let haveL = Set(try target.fetch(FetchDescriptor<CardList>()).map(\.uid))
        let haveE = Set(try target.fetch(FetchDescriptor<ListEntry>()).map(\.uid))
        let haveB = Set(try target.fetch(FetchDescriptor<Binder>()).map(\.uid))
        let haveS = Set(try target.fetch(FetchDescriptor<CardSnapshot>()).map(\.cardKey))
        let haveN = Set(try target.fetch(FetchDescriptor<CardNote>()).map(\.uid))
        var n = (h: 0, l: 0, b: 0)
        for g in try guest.fetch(FetchDescriptor<Holding>()) where !haveH.contains(g.uid) {
            let h = Holding(cardKey: g.cardKey, variantKey: g.variantRaw, quantity: g.quantity, condition: g.condition)
            h.uid = g.uid; h.graded = g.graded; h.gradingCompany = g.gradingCompany; h.grade = g.grade; h.certNumber = g.certNumber
            h.purchaseCents = g.purchaseCents; h.purchaseCurrency = g.purchaseCurrency; h.acquiredAt = g.acquiredAt; h.seller = g.seller
            h.location = g.location; h.notes = g.notes; h.disposed = g.disposed; h.createdAt = g.createdAt; h.updatedAt = Date()
            h.upgradeWanted = g.upgradeWanted; h.upgradeTarget = g.upgradeTarget
            target.insert(h); n.h += 1
        }
        for g in try guest.fetch(FetchDescriptor<CardSnapshot>()) where !haveS.contains(g.cardKey) {
            let sn = CardSnapshot(ref: g.ref)
            sn.dexIdsCSV = g.dexIdsCSV; sn.rarity = g.rarity; sn.illustrator = g.illustrator
            sn.usdPricesJSON = g.usdPricesJSON; sn.eurPricesJSON = g.eurPricesJSON; sn.priceUpdated = g.priceUpdated
            target.insert(sn)
        }
        for g in try guest.fetch(FetchDescriptor<CardList>()) where !haveL.contains(g.uid) {
            let l = CardList(name: g.name, kind: g.kind)
            l.uid = g.uid; l.favorite = g.favorite; l.notes = g.notes; l.ruleDexId = g.ruleDexId; l.ruleIllustrator = g.ruleIllustrator
            l.ruleLangsCSV = g.ruleLangsCSV; l.excludedKeysCSV = g.excludedKeysCSV; l.coverImage = g.coverImage
            l.createdAt = g.createdAt; l.updatedAt = Date()
            target.insert(l); n.l += 1
        }
        for g in try guest.fetch(FetchDescriptor<ListEntry>()) where !haveE.contains(g.uid) {
            guard let ref = g.ref else { continue }
            let e = ListEntry(listId: g.listId, ref: ref)
            e.uid = g.uid; e.desiredQuantity = g.desiredQuantity; e.targetCents = g.targetCents; e.targetCurrency = g.targetCurrency
            e.priority = g.priority; e.notes = g.notes; e.addedAt = g.addedAt
            e.variantKey = g.variantKey; e.apply(g.syncTarget)
            target.insert(e)
        }
        for g in try guest.fetch(FetchDescriptor<Binder>()) where !haveB.contains(g.uid) {
            let b = Binder(name: g.name, source: g.source, scope: g.scope, columns: g.columns, rows: g.rows, refs: [])
            b.uid = g.uid; b.slotsJSON = g.slotsJSON; b.createdAt = g.createdAt; b.updatedAt = Date()
            b.pagesJSON = g.pagesJSON; b.modeRaw = g.modeRaw; b.unplacedJSON = g.unplacedJSON
            b.representativeRaw = g.representativeRaw; b.optionsJSON = g.optionsJSON; b.ruleJSON = g.ruleJSON
            target.insert(b); n.b += 1
        }
        for g in try guest.fetch(FetchDescriptor<CardNote>()) where !haveN.contains(g.uid) {
            let note = CardNote(cardKey: g.cardKey); note.uid = g.uid; note.body = g.body; note.updatedAt = g.updatedAt
            target.insert(note)
        }
        try target.save()
        return "Imported \(n.h) copies, \(n.l) lists and \(n.b) binders from this device's guest collection."
    }
}

extension SyncService.BinderRow.Layout {
    func applyStudio(to b: Binder) {
        if let pages { b.pagesJSON = pages }
        if let mode { b.modeRaw = mode }
        if let unplaced { b.unplacedJSON = unplaced }
        if let representative { b.representativeRaw = representative }
        if let options { b.optionsJSON = options }
        if let rule { b.ruleJSON = rule }
    }
}
