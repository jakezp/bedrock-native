import AppKit
import SwiftUI

enum Theme {
    static let canvas = Color(red: 0.045, green: 0.055, blue: 0.072)
    static let sidebar = Color(red: 0.062, green: 0.076, blue: 0.098)
    static let cardFill = Color(red: 0.095, green: 0.115, blue: 0.145)
    static let cardElevated = Color(red: 0.125, green: 0.150, blue: 0.190)
    static let border = Color.white.opacity(0.085)
    static let borderStrong = Color.white.opacity(0.15)

    static let emerald = Color(red: 0.16, green: 0.84, blue: 0.49)
    static let emeraldDeep = Color(red: 0.05, green: 0.62, blue: 0.37)
    static let metalCyan = Color(red: 0.25, green: 0.78, blue: 0.98)
    static let amber = Color(red: 0.98, green: 0.73, blue: 0.24)
    static let coral = Color(red: 0.96, green: 0.33, blue: 0.38)

    static let playGradient = LinearGradient(
        colors: [Color(red: 0.20, green: 0.88, blue: 0.52), Color(red: 0.05, green: 0.64, blue: 0.39)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let metalGradient = LinearGradient(
        colors: [metalCyan, Color(red: 0.24, green: 0.52, blue: 0.98)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

enum AssetLoader {
    static func image(named name: String, ext: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext),
           let img = NSImage(contentsOf: url) {
            return img
        }
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: name, withExtension: ext),
           let img = NSImage(contentsOf: url) {
            return img
        }
        #endif
        return nil
    }
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.cardFill.opacity(0.86))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.14), Color.white.opacity(0.04)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
            )
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var pulsing: Bool = false
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                if pulsing {
                    Circle()
                        .fill(color.opacity(0.45))
                        .frame(width: 12, height: 12)
                        .scaleEffect(pulse ? 1.5 : 0.85)
                        .opacity(pulse ? 0.0 : 0.8)
                        .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: pulse)
                }
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.95))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.16))
                .overlay(Capsule(style: .continuous).strokeBorder(color.opacity(0.42), lineWidth: 1))
        )
        .onAppear { pulse = true }
    }
}

struct PrimaryPlayButtonStyle: ButtonStyle {
    var gradient: LinearGradient = Theme.playGradient
    var glowColor: Color = Theme.emerald

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 26)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(gradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                    )
                    .shadow(color: glowColor.opacity(configuration.isPressed ? 0.2 : 0.45), radius: 14, y: 5)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct SecondaryGlassButtonStyle: ButtonStyle {
    var tint: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(tint == .white ? Color.white.opacity(0.92) : tint)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint == .white ? Color.white.opacity(configuration.isPressed ? 0.14 : 0.08) : tint.opacity(configuration.isPressed ? 0.24 : 0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tint.opacity(0.22), lineWidth: 1)
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

func formatDuration(_ interval: TimeInterval) -> String {
    let total = max(Int(interval), 0)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}
