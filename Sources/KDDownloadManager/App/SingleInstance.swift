import AppKit

/// Uygulamanın aynı anda tek kopyası çalışır. Uygulamalar'daki kopya açıkken kurulum diskindeki ya da İndirilenler'deki
/// ikinci bir kopya da açılabiliyordu (macOS farklı yerdeki aynı uygulamayı ayrıca başlatıyor). İki kopya aynı listeyi
/// yükleyip aynı dosyaları aynı anda indiriyor, listeyi de birbirinin üzerine yazıyordu: birine eklenen indirme listeden
/// kayboluyordu. İkinci kopya, kendisine gelen linkleri açık olana iletip kapanır.
enum SingleInstance {
    /// Bu süreç dışında çalışan aynı kimlikli kopya. Paketsiz geliştirme sürümünün (swift run, testler) kimliği yok.
    nonisolated static func otherCopy(bundleID: String?, me: pid_t, running: [(pid: pid_t, terminated: Bool)]) -> pid_t? {
        guard bundleID?.isEmpty == false else { return nil }
        return running.first { $0.pid != me && !$0.terminated }?.pid
    }

    @MainActor
    static var other: NSRunningApplication? {
        let id = Bundle.main.bundleIdentifier
        let running = id.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? []
        let pid = otherCopy(bundleID: id, me: ProcessInfo.processInfo.processIdentifier,
                            running: running.map { ($0.processIdentifier, $0.isTerminated) })
        return running.first { $0.processIdentifier == pid }
    }

    /// Linkleri (magnet, .torrent) açık kopyaya iletir; link yoksa onu öne getirir (paneli açar).
    @MainActor
    static func handOver(_ urls: [URL], to app: NSRunningApplication) {
        guard let bundle = app.bundleURL else { app.activate(); return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if urls.isEmpty {
            NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
        } else {
            NSWorkspace.shared.open(urls, withApplicationAt: bundle, configuration: configuration)
        }
    }
}
