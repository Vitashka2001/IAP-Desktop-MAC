import Testing
@testable import IAPConnect

@Suite("RDPFileBuilder")
struct RDPFileBuilderTests {
    private func lines(_ settings: ConnectionSettings, port: UInt16 = 13389) -> [String] {
        RDPFileBuilder.build(host: "127.0.0.1", port: port, settings: settings)
            .split(separator: "\r\n")
            .map(String.init)
    }

    @Test func fullAddressPointsToLocalTunnel() {
        #expect(lines(ConnectionSettings(), port: 13390).contains("full address:s:127.0.0.1:13390"))
    }

    @Test func usesCRLFLineEndings() {
        let text = RDPFileBuilder.build(host: "127.0.0.1", port: 13389, settings: ConnectionSettings())
        #expect(text.hasSuffix("\r\n"))
        #expect(!text.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    @Test func neverContainsPassword() {
        var s = ConnectionSettings()
        s.username = "admin"
        let text = RDPFileBuilder.build(host: "127.0.0.1", port: 13389, settings: s).lowercased()
        #expect(!text.contains("password"))
    }

    @Test func usernameWithDomainWhenAutoLogon() {
        var s = ConnectionSettings()
        s.username = "admin"
        s.domain = "CORP"
        #expect(lines(s).contains("username:s:CORP\\admin"))
    }

    @Test func noUsernameWhenAutoLogonDisabled() {
        var s = ConnectionSettings()
        s.username = "admin"
        s.automaticLogon = false
        #expect(!lines(s).contains { $0.hasPrefix("username:") })
    }

    @Test func upnUsernameIsNotPrefixedWithDomain() {
        var s = ConnectionSettings()
        s.username = "admin@corp.local"
        s.domain = "CORP"
        #expect(s.qualifiedUsername == "admin@corp.local")
    }

    @Test func displayModes() {
        var s = ConnectionSettings()
        s.displayMode = .fullScreen
        #expect(lines(s).contains("screen mode id:i:2"))

        s.displayMode = .fitWindow
        #expect(lines(s).contains("screen mode id:i:1"))
        #expect(lines(s).contains("dynamic resolution:i:1"))

        s.displayMode = .fixed
        s.desktopWidth = 1600
        s.desktopHeight = 900
        let fixed = lines(s)
        #expect(fixed.contains("screen mode id:i:1"))
        #expect(fixed.contains("desktopwidth:i:1600"))
        #expect(fixed.contains("desktopheight:i:900"))
        #expect(fixed.contains("dynamic resolution:i:0"))
    }

    @Test func resourceRedirection() {
        var s = ConnectionSettings()
        s.colorDepth = .bits16
        s.audioPlayback = .off
        s.redirectMicrophone = true
        s.redirectClipboard = false
        s.redirectDrive = true
        s.drivePath = "/Users/me/Share"
        s.redirectPrinters = true
        s.windowsShortcuts = .always
        s.networkLevelAuthentication = false
        s.connectionBar = .autoHide
        let l = lines(s)
        #expect(l.contains("session bpp:i:16"))
        #expect(l.contains("audiomode:i:2"))
        #expect(l.contains("audiocapturemode:i:1"))
        #expect(l.contains("redirectclipboard:i:0"))
        #expect(l.contains("drivestoredirect:s:/Users/me/Share"))
        #expect(l.contains("redirectprinters:i:1"))
        #expect(l.contains("keyboardhook:i:1"))
        #expect(l.contains("enablecredsspsupport:i:0"))
        #expect(l.contains("pinconnectionbar:i:0"))
    }

    @Test func defaults() {
        let l = lines(ConnectionSettings())
        #expect(l.contains("session bpp:i:32"))
        #expect(l.contains("audiomode:i:0"))
        #expect(l.contains("redirectclipboard:i:1"))
        #expect(l.contains("drivestoredirect:s:"))
        #expect(l.contains("keyboardhook:i:2"))
        #expect(l.contains("enablecredsspsupport:i:1"))
        #expect(l.contains("autoreconnection enabled:i:1"))
    }
}
