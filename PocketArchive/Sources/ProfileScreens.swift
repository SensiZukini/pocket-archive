import SwiftUI
import SwiftData
import PhotosUI
import UIKit

// MARK: - Profile images (stored in the account's own folder)

enum ProfileImages {
    static func url(_ name: String, account: String) -> URL {
        AccountManager.accountDirectory(account).appendingPathComponent(name)
    }
    static func avatar(_ p: ProfileRecord, account: String) -> UIImage? {
        guard !p.avatarFile.isEmpty else { return nil }
        return UIImage(contentsOfFile: url(p.avatarFile, account: account).path)
    }
    static func banner(_ p: ProfileRecord, account: String) -> UIImage? {
        guard !p.bannerFile.isEmpty else { return nil }
        return UIImage(contentsOfFile: url(p.bannerFile, account: account).path)
    }
    /// Square crop around a normalised center with zoom, re-encoded as JPEG (strips metadata).
    static func crop(_ image: UIImage, zoom: CGFloat, center: CGPoint, aspect: CGFloat, maxSide: CGFloat) -> Data? {
        let img = image.normalizedUp()
        guard let cg = img.cgImage else { return nil }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        var cw = min(W, H * aspect) / max(zoom, 1)
        var ch = cw / aspect
        if ch > H { ch = H; cw = ch * aspect }
        let x = min(max(center.x * W - cw / 2, 0), W - cw)
        let y = min(max(center.y * H - ch / 2, 0), H - ch)
        guard let sub = cg.cropping(to: CGRect(x: x, y: y, width: cw, height: ch)) else { return nil }
        let scale = min(1, maxSide / max(cw, ch))
        let size = CGSize(width: cw * scale, height: ch * scale)
        let out = UIGraphicsImageRenderer(size: size).image { _ in UIImage(cgImage: sub).draw(in: CGRect(origin: .zero, size: size)) }
        return out.jpegData(compressionQuality: 0.85)
    }
}

extension UIImage {
    func normalizedUp() -> UIImage {
        guard imageOrientation != .up else { return self }
        return UIGraphicsImageRenderer(size: size).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }
}

// MARK: - Profile

struct ProfileView: View {
    @Environment(AppState.self) private var app
    @Environment(AccountManager.self) private var accounts
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]
    @Query private var profiles: [ProfileRecord]
    @Query(sort: \ActivityEvent.date, order: .reverse) private var activity: [ActivityEvent]
    @Query private var binders: [Binder]
    @State private var editing = false

    var body: some View {
        let own = Ownership(holdings)
        let profile = profiles.first
        let caught = Set(snapshots.filter { own.owns($0.cardKey) }.flatMap(\.dexIds)).count
        ScrollView {
            VStack(spacing: 16) {
                header(profile, own: own)
                if let bio = profile?.bio, !bio.isEmpty {
                    Text(bio).font(.system(size: 15)).foregroundStyle(Theme.text).multilineTextAlignment(.center).padding(.horizontal)
                }
                accountBadge
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    stat("square.stack.3d.up.fill", "\(own.totalCards)", "Total cards", "physical copies", Theme.accent)
                    stat("checkmark.seal.fill", "\(own.uniqueCards)", "Unique printings", "\(own.uniqueVariants) exact variants", Theme.green)
                    stat("circle.circle", "\(caught)", "Pokédex caught", "of \(SpeciesDB.shared.all.count)", Theme.accent2)
                    stat("book.closed.fill", "\(binders.count)", "Binders", "saved layouts", Theme.blue)
                }
                VStack(spacing: 8) {
                    row("pencil.circle.fill", "Edit profile", nil) { editing = true }
                    link("gearshape.fill", "Settings", .settings)
                    link("book.closed.fill", "Binders", .binders)
                    link("chart.xyaxis.line", "Data status", .dataStatus)
                    link("photo.stack", "Image health", .imageHealth)
                    link("clock.arrow.circlepath", "Activity log", .activity)
                }
                recent
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $editing) { EditProfileView() }
        .appDestinations()
    }

    @ViewBuilder
    private func header(_ p: ProfileRecord?, own: Ownership) -> some View {
        ZStack(alignment: .bottom) {
            Group {
                if let p, let img = ProfileImages.banner(p, account: app.account) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    let pal = AccentPalette(rawValue: p?.bannerPaletteRaw ?? "") ?? app.settings.palette
                    LinearGradient(colors: [pal.accent, pal.accent2.opacity(0.8), Theme.panel], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .frame(height: 140).frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            ZStack {
                Circle().fill(Theme.bg).frame(width: 108, height: 108)
                Circle().trim(from: 0, to: max(0.02, own.levelProgress))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 98, height: 98)
                Group {
                    if let p, let img = ProfileImages.avatar(p, account: app.account) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Text(initials(p?.displayName ?? "C")).font(.system(size: 32, weight: .heavy)).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.accent)
                    }
                }
                .frame(width: 86, height: 86).clipShape(Circle())
                Text("Lv \(own.level)").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 8).padding(.vertical, 2).background(Theme.accent, in: Capsule()).offset(y: 52)
            }
            .offset(y: 54)
        }
        .padding(.bottom, 56)
        Text(p?.displayName ?? "Collector").font(.system(size: 26, weight: .heavy)).foregroundStyle(Theme.text)
        Text("Collecting since \((p?.joined ?? Date()).formatted(date: .abbreviated, time: .omitted))")
            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
    }

    private var accountBadge: some View {
        HStack(spacing: 8) {
            Image(systemName: accounts.isSignedIn ? "checkmark.icloud.fill" : "iphone")
            Text(accounts.isSignedIn ? "Signed in · \(accounts.email)" : "Guest on this device · sign in from Settings to sync")
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(accounts.isSignedIn ? Theme.green : Theme.secondary)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Theme.panel, in: Capsule())
        .accessibilityIdentifier("account-badge")
    }

    private func initials(_ s: String) -> String {
        String(s.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }

    private func stat(_ icon: String, _ value: String, _ label: String, _ sub: String, _ tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 36, height: 36).background(tint.opacity(Theme.colorful ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 20, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text(sub).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border))
        .accessibilityElement(children: .combine)
    }

    private func link(_ icon: String, _ title: String, _ route: Route) -> some View {
        NavigationLink(value: route) { rowLabel(icon, title) }.buttonStyle(.plain)
    }
    private func row(_ icon: String, _ title: String, _ sub: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { rowLabel(icon, title) }.buttonStyle(.plain)
    }
    private func rowLabel(_ icon: String, _ title: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 19)).foregroundStyle(Theme.accent).frame(width: 30)
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Recent activity", systemImage: "clock").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
            Panel(padding: 10) {
                VStack(spacing: 8) {
                    if activity.isEmpty { Text("No activity yet.").foregroundStyle(Theme.secondary).frame(maxWidth: .infinity) }
                    ForEach(activity.prefix(5)) { e in ActivityRow(event: e) }
                }
            }
        }
    }
}

// MARK: - Edit profile

struct EditProfileView: View {
    @Environment(AppState.self) private var app
    @Environment(AccountManager.self) private var accounts
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [ProfileRecord]
    @State private var name = ""
    @State private var bio = ""
    @State private var language: LangScope = .both
    @State private var bannerPalette: AccentPalette = .cobalt
    @State private var avatarItem: PhotosPickerItem?
    @State private var bannerItem: PhotosPickerItem?
    @State private var cropping: CropRequest?
    @State private var avatarPreview: UIImage?
    @State private var bannerPreview: UIImage?
    @State private var removeAvatar = false
    @State private var removeBanner = false
    @State private var newAvatar: Data?
    @State private var newBanner: Data?
    @State private var saving = false
    @State private var message: String?

    struct CropRequest: Identifiable { let id = UUID(); let image: UIImage; let isAvatar: Bool }

    var body: some View {
        NavigationStack {
            Form {
                Section("Photo") {
                    HStack(spacing: 16) {
                        Group {
                            if let img = avatarPreview { Image(uiImage: img).resizable().scaledToFill() }
                            else { Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Theme.secondary) }
                        }
                        .frame(width: 72, height: 72).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 8) {
                            PhotosPicker("Choose photo", selection: $avatarItem, matching: .images)
                            if avatarPreview != nil { Button("Remove photo", role: .destructive) { avatarPreview = nil; newAvatar = nil; removeAvatar = true } }
                        }
                    }
                    Text("Photos are cropped and re-encoded on this device (location and camera metadata are removed). When signed in they're stored in your private folder; no one else can read them.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Banner") {
                    if let img = bannerPreview {
                        Image(uiImage: img).resizable().scaledToFill().frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 12))
                        Button("Use a color banner instead", role: .destructive) { bannerPreview = nil; newBanner = nil; removeBanner = true }
                    } else {
                        Picker("Colors", selection: $bannerPalette) { ForEach(AccentPalette.allCases) { Text($0.label).tag($0) } }
                        LinearGradient(colors: [bannerPalette.accent, bannerPalette.accent2], startPoint: .leading, endPoint: .trailing)
                            .frame(height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    PhotosPicker("Choose banner photo", selection: $bannerItem, matching: .images)
                }
                Section("About you") {
                    TextField("Display name", text: $name)
                    TextField("Bio (280 characters)", text: $bio, axis: .vertical).lineLimit(2...5)
                    Text("\(bio.count)/280").font(.caption).foregroundStyle(bio.count > 280 ? .red : .secondary)
                    Picker("Card language", selection: $language) { ForEach(LangScope.allCases) { Text($0.label).tag($0) } }
                }
                if let message { Section { Text(message) } }
            }
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty || bio.count > 280)
                }
            }
            .onAppear(perform: populate)
            .onChange(of: avatarItem) { _, item in load(item, avatar: true) }
            .onChange(of: bannerItem) { _, item in load(item, avatar: false) }
            .sheet(item: $cropping) { req in
                CropView(image: req.image, aspect: req.isAvatar ? 1 : 3) { data in
                    if let data, let img = UIImage(data: data) {
                        if req.isAvatar { avatarPreview = img; newAvatar = data; removeAvatar = false }
                        else { bannerPreview = img; newBanner = data; removeBanner = false }
                    }
                }
            }
        }
    }

    private func populate() {
        guard let p = profiles.first else { return }
        name = p.displayName
        bio = p.bio
        language = LangScope(rawValue: p.language) ?? .both
        bannerPalette = AccentPalette(rawValue: p.bannerPaletteRaw) ?? app.settings.palette
        avatarPreview = ProfileImages.avatar(p, account: app.account)
        bannerPreview = ProfileImages.banner(p, account: app.account)
    }

    private func load(_ item: PhotosPickerItem?, avatar: Bool) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                cropping = CropRequest(image: img, isAvatar: avatar)
            } else {
                message = "Couldn't read that photo."
            }
        }
    }

    @MainActor
    private func save() async {
        saving = true
        defer { saving = false }
        let p: ProfileRecord
        if let existing = profiles.first { p = existing } else { p = ProfileRecord(); ctx.insert(p) }
        p.displayName = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        p.bio = String(bio.prefix(280))
        p.language = language.rawValue
        p.bannerPaletteRaw = bannerPalette.rawValue
        let acct = app.account
        if let data = newAvatar {
            let file = "avatar-\(Int(Date().timeIntervalSince1970)).jpg"
            try? data.write(to: ProfileImages.url(file, account: acct), options: [.atomic, .completeFileProtection])
            if !p.avatarFile.isEmpty { try? FileManager.default.removeItem(at: ProfileImages.url(p.avatarFile, account: acct)) }
            p.avatarFile = file
        } else if removeAvatar, !p.avatarFile.isEmpty {
            try? FileManager.default.removeItem(at: ProfileImages.url(p.avatarFile, account: acct))
            p.avatarFile = ""
        }
        if let data = newBanner {
            let file = "banner-\(Int(Date().timeIntervalSince1970)).jpg"
            try? data.write(to: ProfileImages.url(file, account: acct), options: [.atomic, .completeFileProtection])
            if !p.bannerFile.isEmpty { try? FileManager.default.removeItem(at: ProfileImages.url(p.bannerFile, account: acct)) }
            p.bannerFile = file
        } else if removeBanner, !p.bannerFile.isEmpty {
            try? FileManager.default.removeItem(at: ProfileImages.url(p.bannerFile, account: acct))
            p.bannerFile = ""
        }
        p.updatedAt = Date()
        try? ctx.save()
        app.settings.displayName = p.displayName
        app.settings.scope = language

        if accounts.isSignedIn {
            do {
                let s = try await accounts.validSession()
                var avatarPath: String? = nil
                if let data = newAvatar {
                    avatarPath = "\(s.userId)/avatar.jpg"
                    try await SupabaseClient.shared.upload(s, bucket: "user-media", path: avatarPath!, data: data, contentType: "image/jpeg")
                } else if removeAvatar {
                    try? await SupabaseClient.shared.deleteObject(s, bucket: "user-media", path: "\(s.userId)/avatar.jpg")
                } else if !p.avatarFile.isEmpty {
                    avatarPath = "\(s.userId)/avatar.jpg"
                }
                try await SyncService.pushProfile(p, settings: app.settings, avatarPath: avatarPath)
            } catch {
                message = "Saved on this device. Couldn't update your account yet: \(error.localizedDescription)"
                return
            }
        }
        dismiss()
    }
}

/// Pan + zoom crop with a fixed aspect frame.
struct CropView: View {
    let image: UIImage
    let aspect: CGFloat
    let done: (Data?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var center = CGPoint(x: 0.5, y: 0.5)

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = w / aspect
                    ZStack {
                        Image(uiImage: image).resizable().scaledToFill()
                            .scaleEffect(zoom)
                            .offset(x: (0.5 - center.x) * w * zoom, y: (0.5 - center.y) * h * zoom)
                            .frame(width: w, height: h).clipped()
                        if aspect == 1 { Circle().stroke(.white.opacity(0.8), lineWidth: 2).frame(width: w, height: h) }
                    }
                    .frame(width: w, height: h)
                    .gesture(DragGesture().onChanged { v in
                        center.x = min(max(center.x - v.translation.width / (w * zoom * 20), 0), 1)
                        center.y = min(max(center.y - v.translation.height / (h * zoom * 20), 0), 1)
                    })
                }
                .aspectRatio(aspect, contentMode: .fit)
                .padding(.horizontal)
                VStack(alignment: .leading) {
                    Text("Zoom").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $zoom, in: 1...4)
                }.padding(.horizontal)
                Text("Drag to position").font(.footnote).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.top)
            .navigationTitle("Crop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        done(ProfileImages.crop(image, zoom: zoom, center: center, aspect: aspect, maxSide: aspect == 1 ? 512 : 1500))
                        dismiss()
                    }
                }
            }
        }
    }
}
