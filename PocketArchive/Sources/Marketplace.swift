import Foundation

/// Outbound marketplace search links. These open the marketplace's own search results page; they
/// are not live listings, never buy/bid anything, and carry no affiliate parameters.
struct Market: Identifiable, Hashable {
    let id: String
    let name: String
    let note: String
    let build: (String) -> URL?

    static func == (a: Market, b: Market) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    private static func q(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }

    // Primary Japanese markets
    static let mercari = Market(id: "mercari", name: "Mercari", note: "Mercari Japan · fixed price") {
        URL(string: "https://jp.mercari.com/search?keyword=\(Market.q($0))&status=on_sale")
    }
    static let yahooAuctions = Market(id: "yauc", name: "Yahoo Auctions", note: "Yahoo! JAPAN Auctions · bids & buy-now") {
        URL(string: "https://auctions.yahoo.co.jp/search/search?p=\(Market.q($0))")
    }
    static let yahooFlea = Market(id: "yflea", name: "Yahoo Flea Market", note: "Yahoo! JAPAN Flea Market (PayPay) · fixed price") {
        URL(string: "https://paypayfleamarket.yahoo.co.jp/search/\(Market.q($0))")
    }
    static let yahooSold = Market(id: "yauc-sold", name: "Yahoo Auctions · sold", note: "Ended auctions (realized prices)") {
        URL(string: "https://auctions.yahoo.co.jp/closedsearch/closedsearch?p=\(Market.q($0))")
    }

    // More markets (shops and proxy routes). Proxies are access routes to the markets above,
    // not separate inventory.
    static let rakuma = Market(id: "rakuma", name: "Rakuma", note: "Rakuten flea market") {
        URL(string: "https://fril.jp/s?query=\(Market.q($0))")
    }
    static let surugaya = Market(id: "surugaya", name: "Suruga-ya", note: "Shop inventory") {
        URL(string: "https://www.suruga-ya.jp/search?search_word=\(Market.q($0))")
    }
    static let mandarake = Market(id: "mandarake", name: "Mandarake", note: "Shop inventory") {
        URL(string: "https://order.mandarake.co.jp/order/listPage/list?keyword=\(Market.q($0))")
    }
    static let cardrush = Market(id: "cardrush", name: "Card Rush", note: "Singles shop") {
        URL(string: "https://www.cardrush-pokemon.jp/product-list?keyword=\(Market.q($0))")
    }
    static let buyeeMercari = Market(id: "buyee-mercari", name: "Buyee → Mercari", note: "Proxy route to Mercari listings") {
        URL(string: "https://buyee.jp/mercari/search?keyword=\(Market.q($0))")
    }
    static let buyeeYahoo = Market(id: "buyee-yahoo", name: "Buyee → Yahoo Auctions", note: "Proxy route to Yahoo Auctions") {
        URL(string: "https://buyee.jp/item/search/query/\(Market.q($0))")
    }

    static let japanPrimary: [Market] = [.mercari, .yahooAuctions, .yahooFlea]
    static let japanMore: [Market] = [.yahooSold, .rakuma, .surugaya, .mandarake, .cardrush, .buyeeMercari, .buyeeYahoo]
}

enum JapanQueryStrategy: String, CaseIterable, Identifiable {
    case exact, balanced, broad
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum MarketLinks {
    static func japanQuery(name: String, localId: String, official: Int?, setName: String?, strategy: JapanQueryStrategy) -> String {
        let number: String = {
            if let official, Int(localId) != nil { return "\(localId)/\(String(format: "%03d", official))" }
            return localId
        }()
        let numeric = Int(localId) != nil
        switch strategy {
        case .exact:
            return [name, number, setName ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        case .balanced:
            // Older numbers are ambiguous on their own, so pair the name with the release name
            // when the collector number isn't a plain number.
            return numeric ? "\(name) \(number)" : [name, setName ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        case .broad:
            return "\(name) ポケモンカード"
        }
    }

    static func englishQuery(name: String, localId: String, official: Int?, setName: String?) -> String {
        var parts = [name]
        if let setName { parts.append(setName) }
        if let official, Int(localId) != nil { parts.append("\(localId)/\(official)") } else { parts.append(localId) }
        return parts.joined(separator: " ")
    }

    static func ebay(_ query: String, sold: Bool) -> URL? {
        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        return URL(string: "https://www.ebay.com/sch/i.html?_nkw=\(q)" + (sold ? "&LH_Sold=1&LH_Complete=1" : ""))
    }

    /// Exact TCGplayer product when the catalog provides a mapping; otherwise a labeled search.
    static func tcgplayer(productId: Int?, query: String, japanese: Bool) -> (URL?, Bool) {
        if let productId { return (URL(string: "https://www.tcgplayer.com/product/\(productId)"), true) }
        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        let line = japanese ? "pokemon-japan" : "pokemon"
        return (URL(string: "https://www.tcgplayer.com/search/\(line)/product?q=\(q)"), false)
    }
}

/// Per-card query corrections saved locally so they don't have to be retyped.
enum QueryOverrides {
    private static let key = "jpQueryOverrides"
    static func get(_ cardKey: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[cardKey]
    }
    static func set(_ cardKey: String, _ value: String?) {
        var d = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        d[cardKey] = value
        UserDefaults.standard.set(d, forKey: key)
    }
}
