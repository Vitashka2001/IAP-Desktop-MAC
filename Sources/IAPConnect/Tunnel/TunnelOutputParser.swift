import Foundation

/// Розбір stderr `gcloud compute start-iap-tunnel`.
enum TunnelOutputParser {
    enum Event: Equatable {
        /// `Listening on port [13389].`
        case listening(port: UInt16)
        /// `ERROR: (gcloud.compute.start-iap-tunnel) ...`
        case error(String)
        /// Будь-який інший рядок (попередження, діагностика).
        case other(String)
    }

    static func parse(line rawLine: String) -> Event? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }

        if let range = line.range(of: "Listening on port [") {
            let digits = line[range.upperBound...].prefix { $0.isNumber }
            if let port = UInt16(digits) { return .listening(port: port) }
        }
        if line.hasPrefix("ERROR:") {
            return .error(GCloudErrorParser.stripErrorPrefix(line))
        }
        return .other(line)
    }
}

/// Накопичує байти, що приходять шматками, і віддає цілі рядки.
struct LineBuffer {
    private var pending = ""

    mutating func append(_ chunk: String) -> [String] {
        pending += chunk
        var lines: [String] = []
        while let newline = pending.firstIndex(where: \.isNewline) {
            lines.append(String(pending[..<newline]))
            pending = String(pending[pending.index(after: newline)...])
        }
        return lines
    }

    mutating func flush() -> String? {
        defer { pending = "" }
        return pending.isEmpty ? nil : pending
    }
}
