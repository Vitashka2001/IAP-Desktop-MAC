import Darwin
import Foundation

/// Пошук вільного локального порту і TCP-перевірка готовності. Тільки 127.0.0.1.
enum PortAllocator {
    static let defaultStartPort: UInt16 = 13389

    /// Порт вільний, якщо на нього вдається зробити bind на 127.0.0.1.
    /// SO_REUSEADDR свідомо не ставимо: так ловимо й процеси, що слухають на 0.0.0.0 / [::].
    static func isFree(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = loopbackAddress(port: port)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    static func findFree(
        startingAt start: UInt16 = defaultStartPort,
        excluding excluded: Set<UInt16> = [],
        attempts: Int = 500
    ) -> UInt16? {
        var port = start
        for _ in 0..<attempts {
            if !excluded.contains(port), isFree(port) { return port }
            guard port < UInt16.max else { return nil }
            port += 1
        }
        return nil
    }

    /// Чи хтось приймає TCP-з'єднання на 127.0.0.1:port.
    static func isListening(port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = loopbackAddress(port: port)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    private static func loopbackAddress(port: UInt16) -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return addr
    }
}
