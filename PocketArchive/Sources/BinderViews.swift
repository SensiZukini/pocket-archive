import SwiftUI
import SwiftData

struct BindersView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Binder.updatedAt, order: .reverse) private var binders: [Binder]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TitlePill(title: "Binders", systemImage: "book.closed")
                Text("Create binders from a set page, a Pokémon page or any list. Each binder keeps its own arrangement and language scope.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                if binders.isEmpty {
                    EmptyState(icon: "book.closed", title: "No binders yet", message: "Open a set or Pokémon and tap Create binder.")
                }
                ForEach(binders) { b in
                    NavigationLink(value: Route.binder(b.uid)) {
                        let slots = b.slots
                        HStack(spacing: 12) {
                            Image(systemName: "book.closed.fill").font(.system(size: 26)).foregroundStyle(Theme.accent)
                                .frame(width: 50, height: 50).background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(b.name).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                                Text("\(slots.filter { $0.ref != nil }.count) cards · \(Int(ceil(Double(slots.count) / Double(b.pocketsPerPage)))) pages · \(b.columns)×\(b.rows) · \(b.scope.label)")
                                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                        }
                        .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("Delete binder", role: .destructive) { ctx.delete(b); try? ctx.save() } }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Binders")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BinderDetailView: View {
    let binderId: UUID
    @Environment(\.modelContext) private var ctx
    @Environment(AppState.self) private var app
    @Query private var binders: [Binder]
    @Query private var holdings: [Holding]
    @State private var page = 0
    @State private var selected: Int?
    @State private var showPDF = false
    @State private var undoStack: [String] = []
    @State private var overview = false
    @State private var pending: BinderChange?

    var body: some View {
        if let b = binders.first(where: { $0.uid == binderId }) {
            content(b)
        } else {
            EmptyState(icon: "trash", title: "Binder deleted", message: "")
        }
    }

    @ViewBuilder
    private func content(_ b: Binder) -> some View {
        let slots = b.slots
        let per = b.pocketsPerPage
        let pages = max(1, Int(ceil(Double(slots.count) / Double(per))))
        let own = Ownership(holdings)
        let owned = slots.compactMap(\.ref).filter { own.owns($0.key) }.count
        let total = slots.compactMap(\.ref).count

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(b.name).font(.system(size: 24, weight: .heavy)).foregroundStyle(Theme.text)
                Text("\(owned)/\(total) owned · \(pages) pages · \(b.scope.label) · \(b.source)").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                ProgressLine(value: total == 0 ? 0 : Double(owned) / Double(total), gradient: [Theme.green, Theme.green])

                HStack(spacing: 8) {
                    Button { showPDF = true } label: { Label("Print PDF", systemImage: "printer") }.buttonStyle(PrimaryButtonStyle())
                    Menu {
                        Picker("Layout", selection: Binding(get: { "\(b.columns)x\(b.rows)" }, set: { v in
                            let p = v.split(separator: "x").compactMap { Int($0) }
                            if p.count == 2 { b.columns = p[0]; b.rows = p[1]; b.updatedAt = Date(); try? ctx.save(); page = 0 }
                        })) {
                            Text("9-pocket (3×3)").tag("3x3")
                            Text("4-pocket (2×2)").tag("2x2")
                            Text("12-pocket (4×3)").tag("4x3")
                        }
                        Button("Insert blank page here") { mutate(b) { s in s.insert(contentsOf: (0..<per).map { _ in BinderSlot(ref: nil) }, at: min(s.count, page * per)) } }
                        Button("Remove blank pockets (compact)") { propose(b, "Remove blank pockets") { s in s.removeAll { $0.ref == nil } } }
                        Button("Sort by set & number") { propose(b, "Sort by set & number") { s in s.sort { a, c in
                            guard let x = a.ref, let y = c.ref else { return a.ref != nil }
                            if x.lang != y.lang { return x.lang == .en }
                            return x.setId == y.setId ? naturalLess(x.localId, y.localId) : naturalLess(x.setId, y.setId)
                        } } }
                        Button("Pair English/Japanese by number") { propose(b, "Pair English/Japanese by number") { s in s.sort { a, c in
                            guard let x = a.ref, let y = c.ref else { return a.ref != nil }
                            return x.localId == y.localId ? x.lang == .en : naturalLess(x.localId, y.localId)
                        } } }
                        if !undoStack.isEmpty { Button("Undo last change") { if let last = undoStack.popLast() { b.slotsJSON = last; try? ctx.save() } } }
                    } label: {
                        Label("Arrange", systemImage: "square.grid.3x3")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Theme.deep, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
                    }
                }

                Text(selected == nil ? "Tap a pocket to select it, then tap another pocket to swap them." : "Pocket \((selected ?? 0) + 1) selected — tap another pocket to swap, or use the buttons.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                if let sel = selected {
                    HStack(spacing: 8) {
                        Button("Insert blank before") { mutate(b) { s in s.insert(BinderSlot(ref: nil), at: min(sel, s.count)) }; selected = nil }
                        Button("Clear pocket") { mutate(b) { s in if sel < s.count { s[sel] = BinderSlot(ref: nil) } }; selected = nil }
                        Button("Open card") { if sel < slots.count, let r = slots[sel].ref { app.open(r) } }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .buttonStyle(.bordered)
                }

                Segmented(items: [(false, "Page view"), (true, "Overview")], selection: $overview, compact: true)

                if overview {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                        ForEach(0..<pages, id: \.self) { p in
                            Button { page = p; overview = false } label: {
                                VStack(spacing: 4) {
                                    pageGrid(b, slots: slots, page: p, own: own, mini: true)
                                    Text("Page \(p + 1)").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    TabView(selection: $page) {
                        ForEach(0..<pages, id: \.self) { p in
                            pageGrid(b, slots: slots, page: p, own: own, mini: false)
                                .padding(.horizontal, 2)
                                .tag(p)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: CGFloat(b.rows) * 160 + 30)
                    HStack {
                        Button { page = max(0, page - 1) } label: { Image(systemName: "chevron.left") }.disabled(page == 0)
                        Spacer()
                        Text("Page \(page + 1) of \(pages)").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        Spacer()
                        Button { page = min(pages - 1, page + 1) } label: { Image(systemName: "chevron.right") }.disabled(page >= pages - 1)
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 8)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Binder")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPDF) { BinderPrintSheet(binder: b, own: own) }
        .sheet(item: $pending) { change in
            BinderChangePreview(change: change, per: b.pocketsPerPage) {
                mutate(b) { s in s = change.after }
                pending = nil
            } cancel: { pending = nil }
            .presentationDetents([.medium, .large])
        }
    }

    private func pageGrid(_ b: Binder, slots: [BinderSlot], page p: Int, own: Ownership, mini: Bool) -> some View {
        let per = b.pocketsPerPage
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: mini ? 3 : 8), count: b.columns), spacing: mini ? 3 : 8) {
            ForEach(0..<per, id: \.self) { i in
                let idx = p * per + i
                let slot = idx < slots.count ? slots[idx] : nil
                pocket(slot, index: idx, own: own, mini: mini)
                    .onTapGesture {
                        guard !mini else { return }
                        if let s = selected {
                            if s != idx { swap(b, s, idx) }
                            selected = nil
                        } else if idx < slots.count {
                            selected = idx
                        }
                    }
            }
        }
        .padding(mini ? 4 : 10)
        .background(Theme.deep, in: RoundedRectangle(cornerRadius: mini ? 6 : 14))
    }

    private func pocket(_ slot: BinderSlot?, index: Int, own: Ownership, mini: Bool) -> some View {
        let isOwned = slot?.ref.map { own.owns($0.key) } ?? false
        return ZStack {
            RoundedRectangle(cornerRadius: mini ? 2 : 6).fill(Theme.panel)
                .aspectRatio(63.0 / 88.0, contentMode: .fit)
            if let r = slot?.ref {
                CardImage(ref: r, dimmed: !isOwned)
                if !mini && !isOwned {
                    VStack { Spacer(); Text("Missing").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).background(Theme.deep.opacity(0.8), in: Capsule()) }
                        .foregroundStyle(Theme.text).padding(3)
                }
            } else if !mini {
                Text(slot == nil ? "" : "Blank").font(.system(size: 10)).foregroundStyle(Theme.secondary)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: mini ? 2 : 6).stroke(selected == index && !mini ? Theme.blue : .clear, lineWidth: 3))
        .accessibilityElement()
        .accessibilityLabel(slot?.ref.map { "\($0.name) \($0.localId), \(isOwned ? "owned" : "missing")" } ?? "Empty pocket")
        .accessibilityHint("Pocket \(index + 1). Select, then select another pocket to swap.")
    }

    /// Bulk rearrangements are previewed before they are applied (Binder Change Preview).
    private func propose(_ b: Binder, _ title: String, _ change: (inout [BinderSlot]) -> Void) {
        var s = b.slots
        change(&s)
        pending = BinderChange(title: title, before: b.slots, after: s)
    }

    private func mutate(_ b: Binder, _ change: (inout [BinderSlot]) -> Void) {
        undoStack.append(b.slotsJSON)
        var s = b.slots
        change(&s)
        b.slots = s
        try? ctx.save()
    }

    private func swap(_ b: Binder, _ i: Int, _ j: Int) {
        mutate(b) { s in
            let need = max(i, j) + 1
            while s.count < need { s.append(BinderSlot(ref: nil)) }
            s.swapAt(i, j)
        }
    }
}

struct BinderChange: Identifiable {
    let id = UUID()
    let title: String
    let before: [BinderSlot]
    let after: [BinderSlot]
}

struct BinderChangePreview: View {
    let change: BinderChange
    let per: Int
    let apply: () -> Void
    let cancel: () -> Void

    var body: some View {
        let n = max(change.before.count, change.after.count)
        let moved = (0..<n).filter { i in
            let a = i < change.before.count ? change.before[i].ref?.key : nil
            let c = i < change.after.count ? change.after[i].ref?.key : nil
            return a != c
        }
        let pagesBefore = max(1, Int(ceil(Double(change.before.count) / Double(per))))
        let pagesAfter = max(1, Int(ceil(Double(change.after.count) / Double(per))))
        let touchedPages = Set(moved.map { $0 / per + 1 }).sorted()
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(change.title).font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.text)
                    Panel {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(moved.count) pockets change").font(.system(size: 16, weight: .bold)).foregroundStyle(moved.isEmpty ? Theme.green : Theme.accent)
                            Text("Pages: \(pagesBefore) → \(pagesAfter)").font(.system(size: 14)).foregroundStyle(Theme.text)
                            if !touchedPages.isEmpty {
                                Text("Pages to re-sleeve: \(touchedPages.prefix(30).map(String.init).joined(separator: ", "))\(touchedPages.count > 30 ? "…" : "")")
                                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            }
                            Text("You can undo this from Arrange afterwards.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                    }
                    ForEach(moved.prefix(40), id: \.self) { i in
                        HStack {
                            Text("Pocket \(i + 1) (p.\(i / per + 1))").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary).frame(width: 110, alignment: .leading)
                            Text(i < change.before.count ? (change.before[i].ref?.name ?? "empty") : "—").font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1)
                            Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                            Text(i < change.after.count ? (change.after[i].ref?.name ?? "empty") : "removed").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        }
                    }
                    if moved.count > 40 { Text("and \(moved.count - 40) more").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                }
                .padding(16)
            }
            .screenBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Apply", action: apply).disabled(moved.isEmpty) }
            }
        }
    }
}
