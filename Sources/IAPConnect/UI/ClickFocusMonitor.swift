import AppKit

/// Поведінка фокусу в головному вікні, як у звичайних програм macOS:
/// - клік поза полем вводу (пошук, ID проєкту) знімає з нього фокус;
/// - клік поза списком знімає фокус зі списку (рядок ВМ перестає бути синім);
/// - клік на порожнє місце списку нічого не вибирає і не робить список активним.
@MainActor
enum ClickFocusMonitor {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            let swallow = MainActor.assumeIsolated { shouldSwallow(event) }
            return swallow ? nil : event
        }
    }

    /// `true` — подію поглинути (клік на порожнє місце списку).
    private static func shouldSwallow(_ event: NSEvent) -> Bool {
        // Аркуші (вікно входу) і панелі не чіпаємо — там фокусом керують самі поля.
        guard let window = event.window,
              window.sheetParent == nil,
              window.attachedSheet == nil,
              !(window is NSPanel),
              let frameView = window.contentView?.superview,
              let hit = frameView.hitTest(frameView.convert(event.locationInWindow, from: nil))
        else { return false }

        if let table = enclosing(NSTableView.self, of: hit) {
            let point = table.convert(event.locationInWindow, from: nil)
            if table.row(at: point) < 0 {
                // Порожнє місце списку: не знімати вибір ВМ і не активувати список.
                window.makeFirstResponder(nil)
                return true
            }
            return false
        }

        switch window.firstResponder {
        case let editor as NSText:
            // Поле вводу редагується через спільний field editor; його delegate — саме поле.
            if let field = editor.delegate as? NSView, !hit.isDescendant(of: field) {
                window.makeFirstResponder(nil)
            }
        case let table as NSTableView:
            if !hit.isDescendant(of: table) {
                window.makeFirstResponder(nil)
            }
        default:
            break
        }
        return false
    }

    /// Знімає фокус із поля вводу в головному вікні (використовується при запуску).
    static func clearTextFocusInMainWindow() {
        for window in NSApp.windows where window.isVisible && window.sheetParent == nil && !(window is NSPanel) {
            if window.firstResponder is NSText {
                window.makeFirstResponder(nil)
            }
        }
    }

    private static func enclosing<T: NSView>(_ type: T.Type, of view: NSView) -> T? {
        var current: NSView? = view
        while let candidate = current {
            if let match = candidate as? T { return match }
            current = candidate.superview
        }
        return nil
    }
}
