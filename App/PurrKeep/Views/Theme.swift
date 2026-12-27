import SwiftUI

enum Links {
    static let help = URL(string: "https://charlescreativecontent.github.io/purrkeep/")!
    static let privacy = URL(string: "https://charlescreativecontent.github.io/purrkeep/privacy.html")!
}

/// A black cat with green eyes, on pale sage by day and near-black by night.
enum Theme {
    static let background = dynamic(light: 0xEEF3EC, dark: 0x121613)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x1E2420)
    static let fur = dynamic(light: 0x232B26, dark: 0x3A453E)
    static let eyes = Color(red: 0.70, green: 0.92, blue: 0.45)
    static let nose = Color(red: 0.93, green: 0.62, blue: 0.62)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x10210F)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(isEnabled ? Theme.onAccent : Color.secondary)
            .background(isEnabled ? Color.accentColor : Color.secondary.opacity(0.18), in: .rect(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension View {
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 20))
    }
}

extension Int64 {
    var asFileSize: String { formatted(.byteCount(style: .file)) }
}
