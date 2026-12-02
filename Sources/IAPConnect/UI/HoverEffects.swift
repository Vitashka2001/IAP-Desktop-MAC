import SwiftUI

// Ефекти наведення курсора: показують, що елемент можна натиснути.
// Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.

/// Кнопка з рамкою: при наведенні трохи «піднімається» і відкидає тінь.
private struct HoverLiftModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    private let hoveringState = State(initialValue: false)

    func body(content: Content) -> some View {
        let active = hoveringState.wrappedValue && isEnabled
        content
            .shadow(
                color: .black.opacity(active ? 0.28 : 0),
                radius: active ? 6 : 0,
                x: 0,
                y: active ? 3 : 0
            )
            .scaleEffect(active ? 1.035 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: active)
            .onHover { hoveringState.wrappedValue = $0 }
    }
}

/// Кнопка-іконка без рамки: при наведенні з'являється напівпрозора підкладка з тінню.
private struct HoverHighlightModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    private let hoveringState = State(initialValue: false)

    func body(content: Content) -> some View {
        let active = hoveringState.wrappedValue && isEnabled
        content
            .padding(4)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(active ? 0.1 : 0))
                    .shadow(color: .black.opacity(active ? 0.2 : 0), radius: active ? 3 : 0, y: active ? 1 : 0)
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .scaleEffect(active ? 1.08 : 1)
            .animation(.easeOut(duration: 0.15), value: active)
            .onHover { hoveringState.wrappedValue = $0 }
    }
}

/// Рядок списку: легке підсвічування під курсором.
private struct HoverRowModifier: ViewModifier {
    private let hoveringState = State(initialValue: false)

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 4)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hoveringState.wrappedValue ? 0.07 : 0))
            }
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: hoveringState.wrappedValue)
            .onHover { hoveringState.wrappedValue = $0 }
    }
}

extension View {
    /// Тінь і легке збільшення при наведенні — для кнопок із рамкою.
    func hoverLift() -> some View { modifier(HoverLiftModifier()) }

    /// Підкладка при наведенні — для кнопок-іконок і меню без рамки.
    func hoverHighlight() -> some View { modifier(HoverHighlightModifier()) }

    /// Підсвічування рядка списку при наведенні.
    func hoverRow() -> some View { modifier(HoverRowModifier()) }
}
