import SwiftUI

/// "Find this card in Japan" block shown directly under the TCGplayer/eBay row on every Japanese
/// printing. It builds marketplace search URLs from the original Japanese card name, number and
/// release. None of these marketplaces offer a permitted public listings API, so in-app live
/// results are not shown; the block says so instead of faking a results grid.
struct JapanShoppingBlock: View {
    let ref: CardRef
    let detail: CardDetail?
    @State private var strategy: JapanQueryStrategy = .balanced
    @State private var editing = false
    @State private var custom: String = ""
    @State private var showMore = false

    private var autoQuery: String {
        MarketLinks.japanQuery(name: detail?.name ?? ref.name, localId: ref.localId,
                               official: detail?.set?.cardCount?.official,
                               setName: detail?.set?.name ?? ref.setName, strategy: strategy)
    }

    private var query: String {
        QueryOverrides.get(ref.key + "#" + strategy.rawValue) ?? autoQuery
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("🇯🇵 Find this card in Japan").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
            }
            Segmented(items: JapanQueryStrategy.allCases.map { ($0, $0.label) }, selection: $strategy, compact: true)

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "text.magnifyingglass").foregroundStyle(Theme.secondary)
                Text(query).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).textSelection(.enabled)
                Spacer()
                Button(editing ? "Done" : "Edit query") {
                    if editing {
                        let trimmed = custom.trimmingCharacters(in: .whitespaces)
                        QueryOverrides.set(ref.key + "#" + strategy.rawValue, trimmed.isEmpty || trimmed == autoQuery ? nil : trimmed)
                    } else {
                        custom = QueryOverrides.get(ref.key + "#" + strategy.rawValue) ?? autoQuery
                    }
                    editing.toggle()
                }
                .font(.system(size: 13, weight: .semibold))
            }
            .padding(12)
            .background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))

            if editing {
                TextField("Japanese search query", text: $custom)
                    .textFieldStyle(.roundedBorder)
                Text("Your correction is saved for this card and strategy. Clear it to return to the automatic query.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }

            VStack(spacing: 8) {
                ForEach(Market.japanPrimary) { m in marketButton(m) }
            }
            Button { withAnimation { showMore.toggle() } } label: {
                HStack {
                    Text("More markets & proxies").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Image(systemName: showMore ? "chevron.up" : "chevron.down")
                }.foregroundStyle(Theme.secondary)
            }
            .buttonStyle(.plain)
            if showMore {
                VStack(spacing: 8) { ForEach(Market.japanMore) { m in marketButton(m) } }
                Text("Proxies (Buyee) are routes to the same Mercari/Yahoo listings, not separate stock.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }

            Label {
                Text("Live in-app listings: unavailable. These marketplaces don't offer a public listings API that allows it, so Search opens their own results page. Opening a market never buys, bids or messages anyone.")
            } icon: { Image(systemName: "info.circle") }
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Text("Condition words in titles (美品, 未使用) are seller claims, not verified condition.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.yellow.opacity(0.35)))
    }

    private func marketButton(_ m: Market) -> some View {
        Group {
            if let url = m.build(query) {
                Link(destination: url) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Search \(m.name)").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                            Text(m.note).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundStyle(Theme.secondary)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 50)
                    .background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityLabel("Search \(m.name) for \(query)")
            }
        }
    }
}
