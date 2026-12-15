import SwiftUI
import SwiftData
import Charts

// MARK: - Recording (device-side history, never invented)

@MainActor
enum PriceRecorder {
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        return iso.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    /// Stores each provider quote once per provider update time. Re-opening a card on the same
    /// day adds nothing; quotes whose provider timestamp moved by under an hour with the same
    /// amount are treated as the same observation.
    static func record(ref: CardRef, detail: CardDetail, in ctx: ModelContext) {
        let key = ref.key
        let existing = (try? ctx.fetch(FetchDescriptor<PriceObservation>(predicate: #Predicate { $0.cardKey == key }))) ?? []
        for v in detail.cardVariants {
            for (provider, currency, cents, updated) in [("tcgplayer", "USD", v.usdCents, v.usdUpdated), ("cardmarket", "EUR", v.eurCents, v.eurUpdated)] {
                guard let cents, let when = date(updated) else { continue }
                let dup = existing.contains {
                    $0.variantKey == v.key && $0.provider == provider && $0.amountCents == cents && abs($0.sourceUpdated.timeIntervalSince(when)) < 3600
                }
                if !dup {
                    ctx.insert(PriceObservation(cardKey: key, variantKey: v.key, provider: provider, currency: currency, amountCents: cents, sourceUpdated: when))
                }
            }
        }
        try? ctx.save()
    }
}

@MainActor
enum PortfolioRecorder {
    static func dayString(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func parseDay(_ s: String) -> Date? {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    /// One snapshot per day of the collection's priced value (raw copies with a stored price).
    static func recordToday(in ctx: ModelContext, currency: PriceCurrencyPref) {
        let holdings = (try? ctx.fetch(FetchDescriptor<Holding>())) ?? []
        let live = holdings.filter { !$0.disposed }
        guard !live.isEmpty else { return }
        let snaps = Dictionary(((try? ctx.fetch(FetchDescriptor<CardSnapshot>())) ?? []).map { ($0.cardKey, $0) }, uniquingKeysWith: { a, _ in a })
        var cents = 0, priced = 0
        for h in live where !h.graded {
            if let c = snaps[h.cardKey]?.price(h.variantRaw, currency: currency) { cents += c * h.quantity; priced += 1 }
        }
        let day = dayString()
        let cur = currency == .usd ? "USD" : "EUR"
        let fd = FetchDescriptor<PortfolioSnapshot>(predicate: #Predicate { $0.day == day && $0.currency == cur })
        let snap = (try? ctx.fetch(fd).first) ?? {
            let s = PortfolioSnapshot(day: day, currency: cur); ctx.insert(s); return s
        }()
        snap.pricedCents = cents
        snap.pricedLots = priced
        snap.totalLots = live.count
        snap.takenAt = Date()
        try? ctx.save()
    }
}

// MARK: - Price history chart

enum ChartRange: String, CaseIterable, Identifiable {
    case m1 = "1M", m3 = "3M", y1 = "1Y", all = "All"
    var id: String { rawValue }
    var days: Int? { switch self { case .m1: return 31; case .m3: return 92; case .y1: return 366; case .all: return nil } }
}

struct PricePoint: Identifiable, Hashable {
    var date: Date
    var cents: Int
    var source: String
    var id: String { "\(source)-\(date.timeIntervalSince1970)" }
}

struct PriceHistoryView: View {
    let cardKey: String
    let variantKey: String
    @Environment(AppState.self) private var app
    @Query private var observations: [PriceObservation]
    @State private var range: ChartRange = .m3
    @State private var server: [PricePoint] = []
    @State private var serverState = "idle"

    private var provider: String { app.settings.currency == .usd ? "tcgplayer" : "cardmarket" }
    private var currency: String { app.settings.currency == .usd ? "USD" : "EUR" }

    var body: some View {
        let local = observations
            .filter { $0.cardKey == cardKey && $0.variantKey == variantKey && $0.provider == provider }
            .map { PricePoint(date: $0.sourceUpdated, cents: $0.amountCents, source: "This device") }
        let all = merge(local: local, server: server)
        let cutoff = range.days.map { Date().addingTimeInterval(-Double($0) * 86400) }
        let shown = all.filter { cutoff == nil || $0.date >= cutoff! }
        VStack(alignment: .leading, spacing: 10) {
            Segmented(items: ChartRange.allCases.map { ($0, $0.rawValue) }, selection: $range, compact: true)
            if shown.count >= 2 {
                Chart(shown) { p in
                    LineMark(x: .value("Date", p.date), y: .value("Price", Double(p.cents) / 100))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.stepEnd)
                    PointMark(x: .value("Date", p.date), y: .value("Price", Double(p.cents) / 100))
                        .foregroundStyle(Theme.accent).symbolSize(18)
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 180)
                .accessibilityLabel("Price history, \(shown.count) points")
                if let first = shown.first, let last = shown.last, !app.settings.hideValues {
                    let delta = last.cents - first.cents
                    Text("\(Money.format(cents: first.cents, currency: currency)) → \(Money.format(cents: last.cents, currency: currency)) (\(delta >= 0 ? "+" : "")\(Money.format(cents: delta, currency: currency))) over the range shown")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(delta >= 0 ? Theme.green : Theme.coral)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Not enough history yet", systemImage: "chart.line.uptrend.xyaxis").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    Text(emptyText(count: all.count)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.deep, in: RoundedRectangle(cornerRadius: 14))
            }
            Text(sourceNote).font(.system(size: 11)).foregroundStyle(Theme.secondary)
        }
        .task(id: "\(variantKey)-\(provider)") { await loadServer() }
    }

    private func emptyText(count: Int) -> String {
        let base = "History starts the first time a provider quote is recorded, and nothing before that is reconstructed."
        if count == 1 { return base + " One quote recorded so far; a line appears once the provider publishes a new one." }
        return base + " No quote has been recorded for this variant from \(provider == "tcgplayer" ? "TCGplayer" : "Cardmarket") yet."
    }

    private var sourceNote: String {
        switch serverState {
        case "ok": return "Daily snapshots from Pocket Archive's price sync, plus quotes seen on this device."
        case "setup": return "Quotes seen on this device. Shared daily history appears once the price-sync backend is set up."
        case "error": return "Quotes seen on this device. Shared history couldn't be loaded right now."
        default: return "Quotes seen on this device."
        }
    }

    private func merge(local: [PricePoint], server: [PricePoint]) -> [PricePoint] {
        var byDay: [String: PricePoint] = [:]
        let f = PortfolioRecorder.dayString
        for p in server { byDay[f(p.date)] = p }
        for p in local where byDay[f(p.date)] == nil { byDay[f(p.date)] = p }
        return byDay.values.sorted { $0.date < $1.date }
    }

    private struct SnapRow: Decodable { var day: Date; var amountMinor: Int?; var carriedForward: Bool }

    private func loadServer() async {
        guard SupabaseConfig.isConfigured else { serverState = "setup"; return }
        let quote = provider == "tcgplayer" ? "like.market:*" : "eq.trend"
        do {
            let data = try await SupabaseClient.shared.publicGet("price_daily_snapshots", query: [
                URLQueryItem(name: "variant_id", value: "eq.\(cardKey)#\(variantKey)"),
                URLQueryItem(name: "provider", value: "eq.\(provider)"),
                URLQueryItem(name: "quote_type", value: quote),
                URLQueryItem(name: "select", value: "day,amount_minor,carried_forward"),
                URLQueryItem(name: "order", value: "day.asc"),
                URLQueryItem(name: "limit", value: "1000")])
            let rows = try SupabaseClient.decoder.decode([SnapRow].self, from: data)
            server = rows.compactMap { r in r.amountMinor.map { PricePoint(date: r.day, cents: $0, source: "Price sync") } }
            serverState = "ok"
        } catch {
            serverState = "error"
        }
    }
}

// MARK: - Collection value chart

struct CollectionValueChart: View {
    @Environment(AppState.self) private var app
    @Query(sort: \PortfolioSnapshot.day) private var snaps: [PortfolioSnapshot]
    @State private var range: ChartRange = .m3

    var body: some View {
        let cur = app.settings.currency == .usd ? "USD" : "EUR"
        let pts = snaps.filter { $0.currency == cur }.compactMap { s in PortfolioRecorder.parseDay(s.day).map { (date: $0, cents: s.pricedCents, s: s) } }
        let cutoff = range.days.map { Date().addingTimeInterval(-Double($0) * 86400) }
        let shown = pts.filter { cutoff == nil || $0.date >= cutoff! }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Priced value").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    Text(app.settings.hideValues ? "••••" : (pts.last.map { Money.format(cents: $0.cents, currency: cur) } ?? "—"))
                        .font(.system(size: 26, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                }
                Spacer()
                if let last = pts.last?.s {
                    Text("\(last.pricedLots) of \(last.totalLots) lots priced").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                }
            }
            Segmented(items: ChartRange.allCases.map { ($0, $0.rawValue) }, selection: $range, compact: true)
            if shown.count >= 2 && !app.settings.hideValues {
                Chart(shown, id: \.date) { p in
                    AreaMark(x: .value("Day", p.date), y: .value("Value", Double(p.cents) / 100))
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Day", p.date), y: .value("Value", Double(p.cents) / 100)).foregroundStyle(Theme.accent)
                }
                .frame(height: 150)
            } else {
                Text(app.settings.hideValues ? "Values are hidden in Settings." : "The chart fills in day by day: Pocket Archive records your collection's priced value once a day when you open the app. Nothing before your first snapshot is estimated.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Text("Raw copies with a stored \(app.settings.currency == .usd ? "TCGplayer market" : "Cardmarket trend") price. Graded and unpriced copies (most Japanese cards) are excluded, not guessed.")
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.border))
    }
}
