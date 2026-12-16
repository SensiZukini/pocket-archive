import SwiftUI

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var scheme: ColorScheme? {
        switch self { case .system: return nil; case .light: return .light; case .dark: return .dark }
    }
}

enum PriceCurrencyPref: String, Codable, CaseIterable, Identifiable {
    case usd, eur
    var id: String { rawValue }
    var label: String { self == .usd ? "USD · TCGplayer" : "EUR · Cardmarket" }
}

enum PaperPref: String, Codable, CaseIterable, Identifiable {
    case a4, letter
    var id: String { rawValue }
    var label: String { self == .a4 ? "A4" : "US Letter" }
}

/// Every preference the user can change. Stored per account (guest and each signed-in user
/// have separate settings), synced to profiles.settings when signed in.
struct SettingsData: Codable, Equatable {
    // Appearance
    var appearance: AppearanceMode = .system
    var palette: AccentPalette = .cobalt
    var colorful = true
    var compact = false
    var reduceMotion = false
    // Collection
    var scope: LangScope = .both
    var quickCondition: Condition = .nm
    var hideValues = false
    var confirmRemovals = true
    // Scanner
    var scanAutoCapture = false   // retired: the scanner is manual-only; kept so older settings files decode
    var scanHaptics = true
    var scanDefaultLanguage: LangScope = .both
    var scanReviewBeforeCommit = true
    // Binder / printing
    var paper: PaperPref = .a4
    var cutLines = true
    var binderColumns = 3
    var binderRows = 3
    // Pricing
    var currency: PriceCurrencyPref = .usd
    var showPriceAge = true
    // Profile basics (mirrors profile when signed out)
    var displayName = "Collector"

    init() {}

    // Tolerant decoding so adding settings never resets the rest.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SettingsData.defaults
        appearance = (try? c.decode(AppearanceMode.self, forKey: .appearance)) ?? d.appearance
        palette = (try? c.decode(AccentPalette.self, forKey: .palette)) ?? d.palette
        colorful = (try? c.decode(Bool.self, forKey: .colorful)) ?? d.colorful
        compact = (try? c.decode(Bool.self, forKey: .compact)) ?? d.compact
        reduceMotion = (try? c.decode(Bool.self, forKey: .reduceMotion)) ?? d.reduceMotion
        scope = (try? c.decode(LangScope.self, forKey: .scope)) ?? d.scope
        quickCondition = (try? c.decode(Condition.self, forKey: .quickCondition)) ?? d.quickCondition
        hideValues = (try? c.decode(Bool.self, forKey: .hideValues)) ?? d.hideValues
        confirmRemovals = (try? c.decode(Bool.self, forKey: .confirmRemovals)) ?? d.confirmRemovals
        scanAutoCapture = (try? c.decode(Bool.self, forKey: .scanAutoCapture)) ?? d.scanAutoCapture
        scanHaptics = (try? c.decode(Bool.self, forKey: .scanHaptics)) ?? d.scanHaptics
        scanDefaultLanguage = (try? c.decode(LangScope.self, forKey: .scanDefaultLanguage)) ?? d.scanDefaultLanguage
        scanReviewBeforeCommit = (try? c.decode(Bool.self, forKey: .scanReviewBeforeCommit)) ?? d.scanReviewBeforeCommit
        paper = (try? c.decode(PaperPref.self, forKey: .paper)) ?? d.paper
        cutLines = (try? c.decode(Bool.self, forKey: .cutLines)) ?? d.cutLines
        binderColumns = (try? c.decode(Int.self, forKey: .binderColumns)) ?? d.binderColumns
        binderRows = (try? c.decode(Int.self, forKey: .binderRows)) ?? d.binderRows
        currency = (try? c.decode(PriceCurrencyPref.self, forKey: .currency)) ?? d.currency
        showPriceAge = (try? c.decode(Bool.self, forKey: .showPriceAge)) ?? d.showPriceAge
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? d.displayName
    }

    static let defaults = SettingsData()

    var themeStyle: ThemeStyle {
        ThemeStyle(palette: palette, colorful: colorful, compact: compact, reduceMotion: reduceMotion)
    }
}

extension LangScope: Codable {}

/// Loads/saves SettingsData for one account id.
enum SettingsStore {
    static func key(_ account: String) -> String { "settings.v2.\(account)" }

    static func load(account: String) -> SettingsData {
        let d = UserDefaults.standard
        if let raw = d.data(forKey: key(account)), let s = try? JSONDecoder().decode(SettingsData.self, from: raw) {
            return s
        }
        var s = SettingsData()
        if account == AccountID.guest {
            // Carry over preferences from the single-user version.
            if let v = d.string(forKey: "langScope"), let sc = LangScope(rawValue: v) { s.scope = sc }
            if let v = d.string(forKey: "displayName") { s.displayName = v }
            s.hideValues = d.bool(forKey: "hideValues")
            if let v = d.string(forKey: "quickCondition"), let c = Condition(rawValue: v) { s.quickCondition = c }
        }
        return s
    }

    static func save(_ s: SettingsData, account: String) {
        if let raw = try? JSONEncoder().encode(s) { UserDefaults.standard.set(raw, forKey: key(account)) }
    }
}
