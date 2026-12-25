import SwiftUI
import UIKit

/// هوية «نزّلها Pro»: كحلي/أسود فاخر + تدرج أحمر-وردي.
enum Theme {
    static let background = Color(red: 0.03, green: 0.04, blue: 0.09)
    static let card = Color(red: 0.08, green: 0.09, blue: 0.16)
    static let cardStroke = Color.white.opacity(0.08)
    static let accentStart = Color(red: 0.85, green: 0.05, blue: 0.35)
    static let accentEnd = Color(red: 1.0, green: 0.15, blue: 0.25)
    static let pasteBlue = Color(red: 0.20, green: 0.55, blue: 1.0)

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accentStart, accentEnd],
                       startPoint: .leading, endPoint: .trailing)
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            )
    }
}

extension View {
    func cardStyle() -> some View { modifier(CardBackground()) }

    /// إخفاء الكيبورد فورًا من أي مكان.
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
            .shadow(color: Theme.accentEnd.opacity(enabled ? 0.35 : 0), radius: 14, y: 6)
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
