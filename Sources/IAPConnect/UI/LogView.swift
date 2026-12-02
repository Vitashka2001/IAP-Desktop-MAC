import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LogView: View {
    @Environment(AppState.self) private var state

    enum Filter: String, CaseIterable, Identifiable {
        case events, all, problems

        var id: String { rawValue }

        var title: String {
            switch self {
            case .events: return String(localized: "Події")
            case .all: return String(localized: "Усе (з виводом gcloud)")
            case .problems: return String(localized: "Тільки проблеми")
            }
        }

        var levels: Set<LogLevel> {
            switch self {
            case .events: return [.info, .success, .warning, .error]
            case .all: return Set(LogLevel.allCases)
            case .problems: return [.warning, .error]
            }
        }
    }

    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let filterState = State(initialValue: Filter.events)
    private var filter: Filter {
        get { filterState.wrappedValue }
        nonmutating set { filterState.wrappedValue = newValue }
    }

    private static let timeFormat: Date.FormatStyle = .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()

    private var visibleEntries: [LogEntry] {
        let levels = filter.levels
        return state.log.entries.filter { levels.contains($0.level) }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 10)
                .padding(.vertical, 5)

            Divider()

            ScrollViewReader { proxy in
                let entries = visibleEntries
                List(entries) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(entry.date, format: Self.timeFormat)
                            .foregroundStyle(.secondary)
                        Image(systemName: entry.level.symbol)
                            .foregroundStyle(entry.level.color)
                            .frame(width: 14)
                        Text(entry.message)
                            .foregroundStyle(entry.level == .gcloud ? .secondary : .primary)
                            .textSelection(.enabled)
                    }
                    .font(.system(.caption, design: .monospaced))
                    .id(entry.id)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .overlay {
                    if entries.isEmpty {
                        Text(String(localized: "Записів немає")).foregroundStyle(.secondary)
                    }
                }
                .onChange(of: entries.last?.id) { _, last in
                    if let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Text(String(localized: "Журнал подій")).font(.headline)

            Picker(String(localized: "Фільтр"), selection: filterState.projectedValue) {
                ForEach(Filter.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            // Фіксована ширина: з .fixedSize() під час запуску (коли панель ще нульової ширини)
            // меню іноді стискалося до однієї літери.
            .frame(width: 210)

            let problems = state.log.entries.lazy.filter { $0.level == .error }.count
            if problems > 0 {
                Label("\(problems)", systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                    .help(String(localized: "Помилок у журналі"))
            }

            Spacer()

            Group {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.log.plainText(levels: filter.levels), forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .hoverHighlight()
                .help(String(localized: "Скопіювати видимі записи"))

                Button(action: saveToFile) {
                    Image(systemName: "square.and.arrow.down")
                }
                .hoverHighlight()
                .help(String(localized: "Зберегти журнал у файл…"))

                if let fileURL = state.log.fileURL {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .hoverHighlight()
                    .help(String(localized: "Показати файл журналу у Finder (\(fileURL.path))"))
                }

                Button {
                    state.log.clear()
                } label: {
                    Image(systemName: "trash")
                }
                .hoverHighlight()
                .help(String(localized: "Очистити журнал у вікні (файл журналу не змінюється)"))
            }
            .buttonStyle(.borderless)
        }
    }

    private func saveToFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText, .log]
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        panel.nameFieldStringValue = "iapconnect-\(stamp).log"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try state.log.plainText(levels: filter.levels).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            state.log.error(String(localized: "Не вдалося зберегти журнал: \(error.localizedDescription)"))
        }
    }
}

extension LogLevel {
    var symbol: String {
        switch self {
        case .info: return "info.circle"
        case .success: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        case .gcloud: return "terminal"
        }
    }

    var color: Color {
        switch self {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        case .gcloud: return .secondary
        }
    }
}
