import SwiftUI
import UIKit

/// هوية «أزهلني»: حبر بنفسجي عميق + شفق (بنفسجي ← وردي ← كهرماني)
/// وبطاقات زجاجية. ألوان المنصات من هوياتها الحقيقية.
enum Theme {
    static let background = Color(red: 0.05, green: 0.03, blue: 0.13)
    static let card = Color.white.opacity(0.06)
    static let cardStroke = Color.white.opacity(0.10)
    static let violet = Color(red: 0.55, green: 0.30, blue: 0.98)
    static let magenta = Color(red: 0.92, green: 0.20, blue: 0.55)
    static let amber = Color(red: 0.98, green: 0.65, blue: 0.10)
    static let accentStart = violet
    static let accentEnd = magenta
    static let pasteBlue = Color(red: 0.25, green: 0.60, blue: 1.0)

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [violet, magenta, amber],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// خلفية شفقية ناعمة للشاشات الرئيسية.
    static var auroraBackground: some View {
        ZStack {
            background
            RadialGradient(colors: [violet.opacity(0.35), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [magenta.opacity(0.28), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 560)
            RadialGradient(colors: [amber.opacity(0.14), .clear],
                           center: .bottomLeading, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            )
    }
}

extension View {
    func cardStyle() -> some View { modifier(CardBackground()) }

    func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// زر رجوع واضح يعود للرئيسية من أي تبويب.
struct BackToHomeButton: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Button {
            hideKeyboard()
            store.selectedTab = 0
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.backward")
                Text(store.tr("رجوع", "Back"))
            }
            .font(.subheadline.bold())
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                enabled ? AnyShapeStyle(Theme.accentGradient)
                        : AnyShapeStyle(Color.gray.opacity(0.4))
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.magenta.opacity(enabled ? 0.40 : 0), radius: 16, y: 6)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.99 : 1)
    }
}

/// شارة حالة العلامة المائية لصيغة معينة.
struct WatermarkBadge: View {
    let state: WatermarkState

    var body: some View {
        Text(state.arabicBadge)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(backgroundColor.opacity(0.18))
            .foregroundStyle(backgroundColor)
            .clipShape(Capsule())
    }

    private var backgroundColor: Color {
        switch state {
        case .clean: return .green
        case .watermarked: return .orange
        case .unknown: return .gray
        }
    }
}

/// بلاطة أيقونة ملونة بهوية المنصة/الميزة — شبكة مرتبة كتطبيقات المستقبل.
struct IconTile: View {
    let title: String
    let symbol: String
    let colors: [Color]
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: colors,
                                         startPoint: .topLeading,
                                         endPoint: .bottomTrailing))
                    .frame(width: 58, height: 58)
                    .shadow(color: (colors.last ?? .purple).opacity(0.45),
                            radius: 10, y: 5)
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(spacing: 1) {
                Text(title)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }
}
