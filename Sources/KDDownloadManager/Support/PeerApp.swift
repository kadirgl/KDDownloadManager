import Darwin
import Foundation

/// Köprüye bağlanan uygulama. Eklentinin bildirdiği marka (navigator.userAgentData) her tarayıcıyı ayırt etmiyor:
/// Vivaldi, Arc ve Dia varsayılan ayarlarında kendini Chrome gibi tanıtıyor, Chrome Beta da Chrome'la aynı adı
/// bildiriyor. Eklentinin isteği tarayıcının ağ sürecinden (ör. "Vivaldi Helper") gelir; soketin sahibi süreç
/// bulunup içinde durduğu en dıştaki .app paketine bakılır (Windows: PeerProcess).
enum PeerApp {
    /// 127.0.0.1'de yerel portu `clientPort`, karşı ucu `serverPort` olan TCP bağlantısının sahibi süreç.
    nonisolated static func pid(clientPort: UInt16, serverPort: UInt16) -> pid_t? {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return nil }
        let me = getpid()
        return pids.prefix(Int(count)).first { pid in
            pid > 0 && pid != me && hasConnection(pid: pid, clientPort: clientPort, serverPort: serverPort)
        }
    }

    private nonisolated static func hasConnection(pid: pid_t, clientPort: UInt16, serverPort: UInt16) -> Bool {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return false }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let filled = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return false }
        for fd in fds.prefix(Int(filled) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let read = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, Int32(MemoryLayout<socket_fdinfo>.size))
            guard read == MemoryLayout<socket_fdinfo>.size, Int(info.psi.soi_kind) == SOCKINFO_TCP else { continue }
            let endpoints = info.psi.soi_proto.pri_tcp.tcpsi_ini
            if port(endpoints.insi_lport) == clientPort, port(endpoints.insi_fport) == serverPort { return true }
        }
        return false
    }

    /// Çekirdek portu ağ bayt sırasıyla saklıyor.
    private nonisolated static func port(_ value: Int32) -> UInt16 { UInt16(bigEndian: UInt16(truncatingIfNeeded: value)) }

    /// Sürecin çalıştırılabilir dosyası.
    nonisolated static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Yolun içinde durduğu en dıştaki uygulama paketi: tarayıcının yardımcı süreçleri kendi paketinin içinde
    /// (".../Vivaldi.app/Contents/Frameworks/.../Vivaldi Helper.app/..."). Paket dışındaki programlar için nil.
    nonisolated static func appBundle(containing path: String) -> URL? {
        guard let range = path.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app", isDirectory: true)
    }
}
