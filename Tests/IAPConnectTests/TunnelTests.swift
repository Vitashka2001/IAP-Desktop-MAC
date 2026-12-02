import Darwin
import Foundation
import Testing
@testable import IAPConnect

@Suite("Тунель: розбір виводу та порти")
struct TunnelTests {
    @Test func parsesListeningLine() {
        #expect(TunnelOutputParser.parse(line: "Listening on port [13389].") == .listening(port: 13389))
        #expect(TunnelOutputParser.parse(line: "  Listening on port [65000].\r") == .listening(port: 65000))
    }

    @Test func parsesErrorLine() {
        let line = "ERROR: (gcloud.compute.start-iap-tunnel) Error while connecting [4003: 'failed to connect to backend']."
        #expect(TunnelOutputParser.parse(line: line) == .error("Error while connecting [4003: 'failed to connect to backend']."))
    }

    @Test func ignoresEmptyLinesAndKeepsOthers() {
        #expect(TunnelOutputParser.parse(line: "   ") == nil)
        #expect(TunnelOutputParser.parse(line: "Testing if tunnel connection works.") == .other("Testing if tunnel connection works."))
    }

    @Test func lineBufferJoinsChunks() {
        var buffer = LineBuffer()
        #expect(buffer.append("Testing if tun") == [])
        #expect(buffer.append("nel connection works.\nListening on ") == ["Testing if tunnel connection works."])
        #expect(buffer.append("port [13389].\r\nrest") == ["Listening on port [13389]."])
        #expect(buffer.flush() == "rest")
        #expect(buffer.flush() == nil)
    }

    @Test func portAllocatorSkipsBusyAndExcludedPorts() throws {
        // Займаємо порт власним слухачем.
        let start = try #require(PortAllocator.findFree(startingAt: 23389))
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = start.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(bound == 0)
        try #require(listen(fd, 1) == 0)

        #expect(!PortAllocator.isFree(start))
        #expect(PortAllocator.isListening(port: start))

        let next = try #require(PortAllocator.findFree(startingAt: start))
        #expect(next > start)

        let afterExcluded = try #require(PortAllocator.findFree(startingAt: start, excluding: [next]))
        #expect(afterExcluded != next && afterExcluded != start)
    }
}
