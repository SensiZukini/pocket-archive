import SwiftUI
import UIKit

/// Design tokens. See DESIGN.md (source of truth). Neutrals adapt to light/dark through dynamic
/// UIColors; the accent pair comes from the user's palette in Settings → Appearance.
enum Theme {
    /// Reading `style` inside a view body registers an Observation dependency, so palette and
    /// density changes re-render exactly the views that use them.
    static var style: ThemeStyle {
        get { ThemeStore.shared.style }
        set { ThemeStore.shared.style = newValue }
    }

    static let bg = dyn(light: 0xF4F5FB, dark: 0x12132B)
    static let panel = dyn(light: 0xFFFFFF, dark: 0x1C1E3D)
    static let deep = dyn(light: 0xE8EAF6, dark: 0x0B0C1F)
    static let border = dyn(light: 0xD8DBEE, dark: 0x2D3058)
    static let selected = dyn(light: 0xDCE1FF, dark: 0x363A7C)
    static let text = dyn(light: 0x15173A, dark: 0xF4F5FF)
    static let secondary = dyn(light: 0x575C88, dark: 0xA4A9D3)
    /// Positive / owned.
    static let green = dyn(light: 0x0E9F74, dark: 0x34D8A6)
    /// Informational.
    static let blue = dyn(light: 0x2F5BEA, dark: 0x6E92FF)
    /// Warnings and destructive emphasis.
    static let coral = dyn(light: 0xD9473A, dark: 0xFF7A6B)

    static var accent: Color { style.palette.accent }
    static var accent2: Color { style.palette.accent2 }
    /// Text/icons placed on top of `accent`.
    static var onAccent: Color { style.palette.onAccent }
    /// Legacy name kept so older call sites read naturally; it is the accent.
    static var yellow: Color { accent }

    static var colorful: Bool { style.colorful }
    static var compact: Bool { style.compact }
    static var reduceMotion: Bool { style.reduceMotion }
    static var gridMin: CGFloat { style.compact ? 118 : 150 }

    /// Hero wash used at the top of primary screens (flat in Subtle mode).
    static var hero: LinearGradient {
        style.colorful
        ? LinearGradient(colors: [accent.opacity(0.55), accent2.opacity(0.28), bg], startPoint: .topLeading, endPoint: .bottom)
        : LinearGradient(colors: [panel, bg], startPoint: .top, endPoint: .bottom)
    }

    static func anim(_ a: Animation = .easeOut(duration: 0.18)) -> Animation? { style.reduceMotion ? nil : a }

    static func dyn(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    static func typeColor(_ type: String) -> Color {
        switch type.lowercased() {
        case "fire": return Color(hex: 0xF08030)
        case "water": return Color(hex: 0x4F92F0)
        case "grass": return Color(hex: 0x5DBE62)
        case "electric", "lightning": return Color(hex: 0xF4D23C)
        case "psychic": return Color(hex: 0xF85888)
        case "fighting": return Color(hex: 0xCE4069)
        case "dark", "darkness": return Color(hex: 0x6E5A8C)
        case "steel", "metal": return Color(hex: 0x5A8EA2)
        case "dragon": return Color(hex: 0x0B6DC3)
        case "fairy": return Color(hex: 0xEC8FE6)
        case "ice": return Color(hex: 0x73CEC0)
        case "ghost": return Color(hex: 0x5269AD)
        case "poison": return Color(hex: 0xAB6AC8)
        case "ground": return Color(hex: 0xD97845)
        case "rock": return Color(hex: 0xC5B78C)
        case "bug": return Color(hex: 0x91C12F)
        case "flying": return Color(hex: 0x89AAE3)
        case "colorless", "normal": return Color(hex: 0xA0A29F)
        default: return Color(hex: 0x7A8499)
        }
    }
}

enum AccentPalette: String, CaseIterable, Identifiable, Codable {
    case cobalt, coral, mint, sunflower, violet
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var accent: Color {
        switch self {
        case .cobalt: return Theme.dyn(light: 0x3159F0, dark: 0x5B82FF)
        case .coral: return Theme.dyn(light: 0xE5533F, dark: 0xFF7A63)
        case .mint: return Theme.dyn(light: 0x0E9F74, dark: 0x3EE0AE)
        case .sunflower: return Theme.dyn(light: 0xD99A00, dark: 0xFFCB3D)
        case .violet: return Theme.dyn(light: 0x7447E8, dark: 0xA483FF)
        }
    }
    var accent2: Color {
        switch self {
        case .cobalt: return Theme.dyn(light: 0xE5533F, dark: 0xFF7A63)
        case .coral: return Theme.dyn(light: 0x0E9F74, dark: 0x3EE0AE)
        case .mint: return Theme.dyn(light: 0x3159F0, dark: 0x5B82FF)
        case .sunflower: return Theme.dyn(light: 0x7447E8, dark: 0xA483FF)
        case .violet: return Theme.dyn(light: 0xD99A00, dark: 0xFFCB3D)
        }
    }
    var onAccent: Color {
        switch self {
        case .sunflower, .mint: return Color(hex: 0x14163A)
        default: return .white
        }
    }
}

@Observable
final class ThemeStore {
    static let shared = ThemeStore()
    var style = ThemeStyle()
}

struct ThemeStyle: Equatable {
    var palette: AccentPalette = .cobalt
    var colorful = true
    var compact = false
    var reduceMotion = false
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

// MARK: - Reusable components

struct Panel<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}

struct TitlePill: View {
    let title: String
    var systemImage: String = "circle.grid.2x2"
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).font(.pa(14, .semibold))
            Text(title).font(.pa(15, .semibold))
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1.5))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.pa(17, .bold))
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.pa(15, .semibold))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Theme.deep.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}

/// Segmented control matching the app look (lighter neutral fill on the selected item).
struct Segmented<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    var compact = false
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                Button {
                    withAnimation(Theme.anim()) { selection = item.0 }
                } label: {
                    Text(item.1)
                        .font(.pa(compact ? 13 : 14, .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(selection == item.0 ? Theme.text : Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: compact ? 32 : 38)
                        .background(selection == item.0 ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == item.0 ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.deep, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}

struct SearchField: View {
    let placeholder: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary).font(.pa(18, .semibold))
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Theme.secondary))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(Theme.text)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background(Theme.deep, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}

struct ProgressLine: View {
    let value: Double
    var gradient: [Color] = [Theme.accent2, Theme.accent]
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.deep)
                Capsule()
                    .fill(LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(value > 0 ? height : 0, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}

struct Chip: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.pa(12, .medium)).foregroundStyle(Theme.secondary)
            Text(value)
                .font(.pa(14, .semibold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.pa(38, .regular)).foregroundStyle(Theme.secondary)
            Text(title).font(.pa(18, .bold)).foregroundStyle(Theme.text)
            Text(message).font(.pa(15)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                Label("Couldn't load", systemImage: "wifi.exclamationmark").font(.pa(16, .bold)).foregroundStyle(Theme.coral)
                Text(message).font(.pa(14)).foregroundStyle(Theme.secondary)
                if let retry {
                    Button("Try again", action: retry).buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }
}

extension View {
    func screenBackground() -> some View {
        self.background(Theme.bg.ignoresSafeArea())
    }
}

extension Font {
    /// The DESIGN.md type scale, scaled with the user's Dynamic Type setting (capped so fixed-size
    /// chrome such as avatars and badges stays intact). Text set this way still uses SF / Hiragino.
    static func pa(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let scaled = UIFontMetrics.default.scaledValue(for: size)
        return .system(size: min(max(scaled, size * 0.9), size * 1.4), weight: weight)
    }
}
