import SwiftUI

// Ефекти наведення курсора: лише м'яка тінь, щоб було видно, що елемент можна натиснути.
// Без зміни розміру — інакше кнопки «стрибають», а меню тремтять.
// Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.

/// Debug-збірка: `IAPCONNECT_DEBUG_FORCE_HOVER=1` показує всі ефекти наведення одразу (для скріншотів).
private enum HoverDebug {
    #if DEBUG
    static let forced = ProcessInfo.processInfo.environment["IAPCONNECT_DEBUG_FORCE_HOVER"] == "1"
    #else
    static let forced = false
    #endif
}

/// Кнопка з рамкою: при наведенні з'являється м'яка тінь.
/// У темній темі чорна тінь на темному фоні майже не видна, тож тінь густіша,
/// а кнопка ще й трохи світлішає.
private struct HoverShadowModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    private let hoveringState = State(initialValue: false)

    func body(content: Content) -> some View {
        let active = (hoveringState.wrappedValue || HoverDebug.forced) && isEnabled
        let dark = colorScheme == .dark
        content
            .brightness(active && dark ? 0.12 : 0)
            .shadow(
                color: .black.opacity(active ? (dark ? 0.6 : 0.18) : 0),
                radius: active ? (dark ? 6 : 4) : 0,
                x: 0,
                y: active ? 2 : 0
            )
            .animation(.easeOut(duration: 0.15), value: active)
            .onHover { hoveringState.wrappedValue = $0 }
    }
}

/// Кнопка-іконка без рамки: при наведенні — ледь помітна підкладка з тінню.
/// Модифікатор треба ставити на кожну кнопку окремо (не на Group), інакше стан наведення спільний.
private struct HoverBackdropModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    private let hoveringState = State(initialValue: false)

    func body(content: Content) -> some View {
        let active = (hoveringState.wrappedValue || HoverDebug.forced) && isEnabled
        let dark = colorScheme == .dark
        content
            .padding(3)
            .background {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(active ? (dark ? 0.12 : 0.05) : 0))
                    .shadow(color: .black.opacity(active ? (dark ? 0.5 : 0.15) : 0), radius: active ? 3 : 0, y: active ? 1 : 0)
            }
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: active)
            .onHover { hoveringState.wrappedValue = $0 }
    }
}

extension View {
    /// М'яка тінь при наведенні — для кнопок із рамкою.
    func hoverLift() -> some View { modifier(HoverShadowModifier()) }

    /// Ледь помітна підкладка при наведенні — для кнопок-іконок без рамки.
    func hoverHighlight() -> some View { modifier(HoverBackdropModifier()) }
}
