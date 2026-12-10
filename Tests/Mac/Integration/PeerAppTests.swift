import Darwin
import Foundation
import Testing
@testable import KDDownloadManager

/// Köprüye bağlanan süreci bulmak (PeerApp): eklentinin bildirdiği marka her tarayıcıyı ayırt etmediği için
/// tarayıcının adı isteği gönderen süreçten alınıyor.
@Suite("Bağlanan süreç")
struct PeerAppTests {
    @Test("Yerel bir TCP bağlantısının karşı ucundaki süreç ve dosyası bulunur")
    func findsConnectingProcess() throws {
        let server = socket(AF_INET, SOCK_STREAM, 0)
        #expect(server >= 0)
        defer { close(server) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, length) } }
        #expect(bound == 0)
        #expect(listen(server, 1) == 0)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &length) } }
        let serverPort = UInt16(bigEndian: address.sin_port)

        // Başka bir süreç bağlansın (kendi sürecimiz aramada atlanıyor).
        let nc = Process()
        nc.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        nc.arguments = ["127.0.0.1", String(serverPort)]
        nc.standardInput = Pipe()
        nc.standardOutput = FileHandle.nullDevice
        try nc.run()
        defer { nc.terminate() }

        var peer = sockaddr_in()
        var peerLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let client = withUnsafeMutablePointer(to: &peer) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(server, $0, &peerLength) } }
        #expect(client >= 0)
        defer { close(client) }
        let clientPort = UInt16(bigEndian: peer.sin_port)

        #expect(PeerApp.pid(clientPort: clientPort, serverPort: serverPort) == nc.processIdentifier)
        #expect(PeerApp.path(of: nc.processIdentifier) == "/usr/bin/nc")
        #expect(PeerApp.pid(clientPort: clientPort &+ 1, serverPort: serverPort) == nil)
        // Paket dışındaki bir program tarayıcı sayılmaz; eklentinin bildirdiği ad kullanılır.
        #expect(BrowserExtension.connectingBrowser(clientPort: clientPort, serverPort: serverPort) == nil)
    }
}
