import SwiftUI

enum Theme {
    static let bg = Color(hex: 0x20242E)
    static let panel = Color(hex: 0x272D38)
    static let deep = Color(hex: 0x15191F)
    static let border = Color(hex: 0x343B48)
    static let selected = Color(hex: 0x495264)
    static let text = Color(hex: 0xF8F9FC)
    static let secondary = Color(hex: 0x9BA3B7)
    static let yellow = Color(hex: 0xFFDC48)
    static let green = Color(hex: 0x2DE39D)
    static let blue = Color(hex: 0x2EB6F6)
    static let coral = Color(hex: 0xFF6B6B)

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
            Image(systemName: systemImage).font(.system(size: 14, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1.5))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Theme.deep)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.yellow.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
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
                    withAnimation(.easeOut(duration: 0.15)) { selection = item.0 }
                } label: {
                    Text(item.1)
                        .font(.system(size: compact ? 13 : 14, weight: .semibold))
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
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary).font(.system(size: 18, weight: .semibold))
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
    var gradient: [Color] = [Theme.coral, Theme.yellow]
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
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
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
            Image(systemName: icon).font(.system(size: 38, weight: .regular)).foregroundStyle(Theme.secondary)
            Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
            Text(message).font(.system(size: 15)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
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
                Label("Couldn't load", systemImage: "wifi.exclamationmark").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.coral)
                Text(message).font(.system(size: 14)).foregroundStyle(Theme.secondary)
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
