import AppKit
import SwiftUI

struct LogView: View {
    @Environment(AppState.self) private var state

    private static let timeFormat: Date.FormatStyle = .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Журнал подій").font(.headline)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.log.plainText, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .help("Скопіювати журнал")
                Button {
                    state.log.clear()
                } label: {
                    Image(systemName: "trash")
                }
                .help("Очистити журнал")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            Divider()

            ScrollViewReader { proxy in
                List(state.log.entries) { entry in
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
                .onChange(of: state.log.entries.last?.id) { _, last in
                    if let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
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
