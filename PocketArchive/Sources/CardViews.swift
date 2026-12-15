import SwiftUI
import SwiftData

/// Card front, never cropped (aspect fit inside a 63:88 frame). Resolves the image through
/// ImageResolver so every picture has provenance and missing images say why.
struct CardImage: View {
    let key: String?
    let base: String?
    var quality: ImageQuality = .low
    var dimmed = false

    init(base: String?, quality: ImageQuality = .low, dimmed: Bool = false) {
        self.key = nil; self.base = base; self.quality = quality; self.dimmed = dimmed
    }
    init(ref: CardRef, quality: ImageQuality = .low, dimmed: Bool = false) {
        self.key = ref.key; self.base = ref.image; self.quality = quality; self.dimmed = dimmed
    }
    init(key: String, base: String?, quality: ImageQuality = .low, dimmed: Bool = false) {
        self.key = key; self.base = base; self.quality = quality; self.dimmed = dimmed
    }

    var body: some View {
        Color.clear
            .aspectRatio(63.0 / 88.0, contentMode: .fit)
            .overlay {
                if let url = ImageResolver.url(key: key, base: base, quality: quality) {
                    AsyncImage(url: url, transaction: Transaction(animation: Theme.anim(.easeOut(duration: 0.2)))) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable().aspectRatio(contentMode: .fit)
                        case .failure:
                            placeholder(icon: "exclamationmark.triangle", text: "Image didn't load")
                                .onAppear { ImageFailureLog.shared.record(url) }
                        default:
                            RoundedRectangle(cornerRadius: 8).fill(Theme.panel)
                                .overlay(ProgressView().tint(Theme.secondary))
                        }
                    }
                } else {
                    placeholder(icon: "photo", text: key?.hasPrefix("ja/") == true ? "No image source yet" : "No image for this printing")
                }
            }
            .saturation(dimmed ? 0 : 1)
            .opacity(dimmed ? 0.45 : 1)
    }

    private func placeholder(icon: String, text: String) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Theme.panel)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .overlay(VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(text).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.center).padding(.horizontal, 6)
            }.foregroundStyle(Theme.secondary))
            .accessibilityLabel(text)
    }
}

extension Array where Element == CardRef {
    /// Removes digital-only (TCG Pocket) printings by catalog set id.
    func physicalOnly() -> [CardRef] { filter(PhysicalPolicy.isPhysical) }
}

enum OwnershipFilter: String, CaseIterable, Identifiable {
    case all, have, need, dupes
    var id: String { rawValue }
    var label: String {
        switch self { case .all: return "Show All"; case .have: return "Have"; case .need: return "Need"; case .dupes: return "Dupes" }
    }
}

enum CardSort: String, CaseIterable, Identifiable {
    case number, name, set
    var id: String { rawValue }
    var label: String {
        switch self { case .number: return "Number"; case .name: return "Name"; case .set: return "Set" }
    }
}

struct CardTile: View {
    let ref: CardRef
    let qty: Int
    let wished: Bool
    var price: String? = nil
    var onWish: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardImage(ref: ref)
                .overlay(alignment: .topTrailing) {
                    if let onWish {
                        Button(action: onWish) {
                            Image(systemName: wished ? "heart.fill" : "heart")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(wished ? Theme.coral : Theme.text)
                                .frame(width: 30, height: 30)
                                .background(Theme.deep.opacity(0.75), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(6)
                        .accessibilityLabel(wished ? "Remove from wishlist" : "Add to wishlist")
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if qty > 0 {
                        Label("\(qty)", systemImage: "checkmark.seal.fill")
                            .font(.system(size: 11, weight: .bold)).monospacedDigit()
                            .foregroundStyle(Theme.deep)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.green, in: Capsule())
                            .padding(6)
                            .accessibilityLabel("Owned, \(qty) copies")
                    }
                }
            HStack(alignment: .firstTextBaseline) {
                Text(ref.name).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 4)
                if let price {
                    Text(price).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.green)
                }
            }
            HStack(spacing: 6) {
                Text(ref.localId).font(.system(size: 12, weight: .medium)).monospacedDigit()
                Text(ref.lang.short)
                    .font(.system(size: 10, weight: .heavy))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(Capsule().stroke(Theme.border))
                if let s = ref.setName, !s.isEmpty { Text(s).font(.system(size: 12)).lineLimit(1) }
            }
            .foregroundStyle(Theme.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }
}

/// Grid of cards with Show All / Have / Need / Dupes, sort and a shared ownership source.
struct CardGridSection: View {
    let refs: [CardRef]
    var showSetSort = true
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @Query private var entries: [ListEntry]
    @Query private var lists: [CardList]
    @State private var filter: OwnershipFilter = .all
    @State private var sort: CardSort = .number
    @State private var listMode = false

    private var wishKeys: Set<String> {
        guard let w = lists.first(where: { $0.kind == .wishlist }) else { return [] }
        return Set(entries.filter { $0.listId == w.uid }.map(\.cardKey))
    }

    var body: some View {
        let own = Ownership(holdings)
        let wished = wishKeys
        let counts = (
            all: refs.count,
            have: refs.filter { own.owns($0.key) }.count,
            dupes: refs.filter { own.qty($0.key) > 1 }.count
        )
        let shown = sorted(refs.filter { r in
            switch filter {
            case .all: return true
            case .have: return own.owns(r.key)
            case .need: return !own.owns(r.key)
            case .dupes: return own.qty(r.key) > 1
            }
        })

        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(CardSort.allCases.filter { showSetSort || $0 != .set }) { Text($0.label).tag($0) }
                    }
                } label: {
                    Label(sort.label, systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                }
                Button { listMode.toggle() } label: {
                    Label(listMode ? "List" : "Grid", systemImage: listMode ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(Theme.text)

            Segmented(items: [
                (OwnershipFilter.all, "All \(counts.all)"),
                (OwnershipFilter.have, "Have \(counts.have)"),
                (OwnershipFilter.need, "Need \(counts.all - counts.have)"),
                (OwnershipFilter.dupes, "Dupes \(counts.dupes)")
            ], selection: $filter, compact: true)

            if shown.isEmpty {
                EmptyState(icon: "rectangle.on.rectangle.slash", title: "Nothing here", message: filter == .have ? "You don't own any of these yet." : "No cards match this filter.")
            } else if listMode {
                LazyVStack(spacing: 8) {
                    ForEach(shown) { r in
                        Button { app.open(r) } label: { CardRow(ref: r, qty: own.qty(r.key)) }
                            .buttonStyle(.plain)
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.gridMin, maximum: 220), spacing: 12)], spacing: 16) {
                    ForEach(shown) { r in
                        CardTile(ref: r, qty: own.qty(r.key), wished: wished.contains(r.key)) {
                            CollectionOps.toggleWishlist(r, in: ctx)
                        }
                        .onTapGesture { app.open(r) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction(named: "Open details") { app.open(r) }
                    }
                }
            }
        }
    }

    private func sorted(_ list: [CardRef]) -> [CardRef] {
        switch sort {
        case .number: return list.sorted { $0.setId == $1.setId ? naturalLess($0.localId, $1.localId) : naturalLess($0.setId, $1.setId) }
        case .name: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .set: return list.sorted { ($0.setName ?? $0.setId).localizedStandardCompare($1.setName ?? $1.setId) == .orderedAscending }
        }
    }
}

struct CardRow: View {
    let ref: CardRef
    let qty: Int
    var body: some View {
        HStack(spacing: 12) {
            CardImage(ref: ref).frame(width: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(ref.name).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(ref.lang.short) · \(ref.setName ?? ref.setId) · \(ref.localId)")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer()
            if qty > 0 {
                Text("×\(qty)").font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(Theme.green)
            }
            Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

/// Language scope picker shown on browsing screens so the current scope is always visible.
struct ScopePicker: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var app = app
        Segmented(items: LangScope.allCases.map { ($0, $0.label) }, selection: $app.scope, compact: true)
    }
}
