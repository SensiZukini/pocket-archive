import SwiftUI

/// Internal image review (Settings › Image review). Lists every candidate image from a non-TCGdex source with the
/// evidence that matched it, so a person can compare the picture with the catalog record and accept or reject it.
/// Decisions and wrong-image reports stay on this device (never in a public file) and export as JSON in the
/// `data/curation/image_corrections.json` format, which the image-repair job applies and never overwrites.
struct ImageReviewFile: Decodable {
    struct Item: Decodable, Identifiable, Hashable {
        let key: String
        let status: String          // accepted | review | unresolved
        let set: String
        let serie: String?
        let number: String?
        let name: String?
        let picture: String
        let ccSet: String?
        let ccSetName: String?
        let ccCard: String?
        let ccName: String?
        let ccEnglish: String?
        let printed: String?
        let photoVariant: String?
        let rule: String?
        let evidence: [String]
        let conflicts: [String]
        let nameCorrection: Bool
        var id: String { key }
        var lang: String { String(key.prefix(2)) }
    }
    let generated: String
    let rules: String
    let attribution: String
    let items: [Item]

    static func bundled() -> ImageReviewFile? {
        guard let u = Bundle.main.url(forResource: "image_review", withExtension: "json"),
              let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(ImageReviewFile.self, from: d)
    }
}

struct ImageDecision: Codable, Hashable {
    enum Verdict: String, Codable { case accept, reject }
    let verdict: Verdict
    let reason: String
    let at: Date
}

struct WrongImageReport: Codable, Hashable, Identifiable {
    let key: String
    let imageURL: String?
    let problem: String
    let note: String
    let at: Date
    var id: String { "\(key)-\(at.timeIntervalSince1970)" }
}

/// Device-local store. Every decision is kept (history), the newest one counts.
@MainActor
final class ImageReviewStore: ObservableObject {
    static let shared = ImageReviewStore()
    @Published private(set) var decisions: [String: [ImageDecision]] = [:]
    @Published private(set) var reports: [WrongImageReport] = []
    private let dKey = "imageReview.decisions.v1", rKey = "imageReview.reports.v1"

    init() {
        let ud = UserDefaults.standard
        if let d = ud.data(forKey: dKey), let v = try? JSONDecoder().decode([String: [ImageDecision]].self, from: d) { decisions = v }
        if let d = ud.data(forKey: rKey), let v = try? JSONDecoder().decode([WrongImageReport].self, from: d) { reports = v }
    }
    func latest(_ key: String) -> ImageDecision? { decisions[key]?.last }
    func decide(_ key: String, _ verdict: ImageDecision.Verdict, reason: String) {
        decisions[key, default: []].append(ImageDecision(verdict: verdict, reason: reason, at: Date()))
        save()
    }
    func report(_ r: WrongImageReport) { reports.append(r); save() }
    private func save() {
        let ud = UserDefaults.standard
        ud.set(try? JSONEncoder().encode(decisions), forKey: dKey)
        ud.set(try? JSONEncoder().encode(reports), forKey: rKey)
    }

    /// JSON in the image_corrections.json format: accepted -> {url, source_id, note}; rejected -> {unresolved}.
    func exportCorrections(items: [ImageReviewFile.Item]) -> String {
        var out: [String: [String: String]] = [:]
        let byKey = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for (key, list) in decisions {
            guard let d = list.last else { continue }
            switch d.verdict {
            case .accept:
                guard let it = byKey[key], let u = CardImageURL.cardcorpus(it.picture, .high) else { continue }
                out[key] = ["url": u.absoluteString, "source_id": "cardcorpus:\(it.ccSet ?? "")/\(it.ccCard ?? "")",
                            "note": "Reviewed in app: \(d.reason)"]
            case .reject:
                out[key] = ["unresolved": "Reviewed in app: \(d.reason)"]
            }
        }
        for r in reports where out[r.key] == nil {
            out[r.key] = ["unresolved": "Reported wrong image (\(r.problem)): \(r.note)"]
        }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(data: (try? enc.encode(out)) ?? Data(), encoding: .utf8) ?? "{}"
    }
}

struct ImageReviewView: View {
    @StateObject private var store = ImageReviewStore.shared
    @State private var file = ImageReviewFile.bundled()
    @State private var lang = "ja"
    @State private var status = "review"
    @State private var era = "All"
    @State private var setQuery = ""
    @State private var deciding: (ImageReviewFile.Item, ImageDecision.Verdict)?
    @State private var reason = ""
    @State private var limit = 60

    private var items: [ImageReviewFile.Item] {
        (file?.items ?? []).filter { it in
            it.lang == lang && (status == "all" || it.status == status) && (era == "All" || it.serie == era)
                && (setQuery.isEmpty || it.set.localizedCaseInsensitiveContains(setQuery)
                    || (it.ccSetName ?? "").localizedCaseInsensitiveContains(setQuery))
        }
    }
    private var eras: [String] {
        ["All"] + Array(Set((file?.items ?? []).filter { $0.lang == lang }.compactMap(\.serie))).sorted()
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Internal tool. Candidates from CardCorpus are accepted automatically only when the rules below corroborate them; anything else waits here. Decisions stay on this device and export as image corrections for the catalog maintainers.")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
                if let file {
                    DisclosureGroup("Matching rules") { Text(file.rules).font(.system(size: 11, design: .monospaced)) }
                        .font(.pa(13, .semibold))
                    Segmented(items: [("ja", "Japanese"), ("en", "English")], selection: $lang, compact: true)
                    Segmented(items: [("review", "Awaiting review"), ("accepted", "Accepted"), ("unresolved", "Not accepted"), ("all", "All")],
                              selection: $status, compact: true)
                    HStack {
                        Menu("Era: \(era)") { ForEach(eras, id: \.self) { e in Button(e) { era = e } } }
                            .font(.pa(13, .semibold))
                        SearchField(placeholder: "Set", text: $setQuery)
                    }
                    Text("\(items.count) cards").font(.pa(12)).foregroundStyle(Theme.secondary)
                        .accessibilityIdentifier("review-count")
                    ForEach(items.prefix(limit)) { it in row(it) }
                    if items.count > limit {
                        Button("Show more") { limit += 60 }.font(.pa(14, .semibold)).frame(maxWidth: .infinity)
                    }
                    reportsSection
                    ShareLink(item: store.exportCorrections(items: file.items),
                              preview: SharePreview("image_corrections.json")) {
                        Label("Export decisions as image corrections", systemImage: "square.and.arrow.up")
                    }.font(.pa(14, .semibold))
                    Text(file.attribution).font(.pa(11)).foregroundStyle(Theme.secondary)
                } else {
                    Text("No review file is bundled with this build.").foregroundStyle(Theme.secondary)
                }
            }
            .padding()
        }
        .screenBackground()
        .navigationTitle("Image review")
        .onChange(of: lang) { era = "All" }
        .alert(Text(deciding?.1 == .accept ? "Accept this image?" : "Reject this image?"),
               isPresented: Binding(get: { deciding != nil }, set: { if !$0 { deciding = nil } })) {
            TextField("Reason", text: $reason)
            Button("Save") {
                if let d = deciding { store.decide(d.0.key, d.1, reason: reason.isEmpty ? "(no reason given)" : reason) }
                reason = ""; deciding = nil
            }
            Button("Cancel", role: .cancel) { reason = ""; deciding = nil }
        }
    }

    private func row(_ it: ImageReviewFile.Item) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: CardImageURL.cardcorpus(it.picture, .low)) { phase in
                if case .success(let img) = phase { img.resizable().aspectRatio(contentMode: .fit) }
                else { RoundedRectangle(cornerRadius: 6).fill(Theme.deep) }
            }
            .frame(width: 110, height: 154)
            VStack(alignment: .leading, spacing: 4) {
                Text(it.key).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary)
                field("Catalog", "\(it.set) · \(it.number ?? "?") · \(it.name ?? "?")")
                field("Source", "\(it.ccSetName ?? it.ccSet ?? "?") · \(it.printed ?? it.ccCard ?? "?") · \(it.ccName ?? "?")"
                      + ((it.ccEnglish).map { $0 == it.ccName ? "" : " (\($0))" } ?? ""))
                if let v = it.photoVariant { field("Picture of", v) }
                if let r = it.rule { field("Rule", r + (it.evidence.isEmpty ? "" : " · " + it.evidence.joined(separator: ", "))) }
                if it.nameCorrection {
                    Label("Catalog name differs from the printed name", systemImage: "character.book.closed")
                        .font(.pa(11, .semibold)).foregroundStyle(Theme.blue)
                }
                ForEach(it.conflicts, id: \.self) { c in
                    Label(c, systemImage: "exclamationmark.triangle").font(.pa(11, .semibold)).foregroundStyle(Theme.coral)
                }
                if let d = store.latest(it.key) {
                    Text("\(d.verdict == .accept ? "Accepted" : "Rejected") \(d.at.formatted(date: .abbreviated, time: .omitted)): \(d.reason)")
                        .font(.pa(11)).foregroundStyle(d.verdict == .accept ? Theme.green : Theme.coral)
                }
                HStack {
                    Button("Accept") { deciding = (it, .accept) }.buttonStyle(.bordered).tint(Theme.green)
                    Button("Reject") { deciding = (it, .reject) }.buttonStyle(.bordered).tint(Theme.coral)
                }.font(.pa(12, .semibold))
            }
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private func field(_ label: String, _ value: String) -> some View {
        (Text(label + ": ").font(.pa(11, .semibold)).foregroundColor(Theme.secondary)
         + Text(value).font(.pa(12)).foregroundColor(Theme.text))
    }

    @ViewBuilder private var reportsSection: some View {
        if !store.reports.isEmpty {
            Text("Wrong-image reports (\(store.reports.count))").font(.pa(15, .bold)).foregroundStyle(Theme.text)
            ForEach(store.reports) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.key) · \(r.problem)").font(.pa(12, .semibold))
                    if !r.note.isEmpty { Text(r.note).font(.pa(12)).foregroundStyle(Theme.secondary) }
                }
            }
        }
    }
}

/// Sheet opened from a card page's "Report wrong image" menu item.
struct ReportWrongImageSheet: View {
    let key: String
    let imageURL: URL?
    @Environment(\.dismiss) private var dismiss
    @State private var problem = "Wrong card"
    @State private var note = ""
    static let problems = ["Wrong card", "Wrong language", "Wrong set or number", "Wrong edition or stamp",
                           "Wrong finish", "Damaged or cropped image", "Other"]

    var body: some View {
        NavigationStack {
            Form {
                Section("What is wrong?") {
                    Picker("Problem", selection: $problem) { ForEach(Self.problems, id: \.self) { Text($0) } }
                    TextField("Details (optional)", text: $note, axis: .vertical)
                }
                Section {
                    Text("The report is saved on this device and appears in Settings › Image review, where it can be exported for the catalog maintainers. The image stays until it is reviewed.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Report wrong image")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Report") {
                        ImageReviewStore.shared.report(WrongImageReport(key: key, imageURL: imageURL?.absoluteString,
                                                                        problem: problem, note: note, at: Date()))
                        dismiss()
                    }
                }
            }
        }
    }
}
