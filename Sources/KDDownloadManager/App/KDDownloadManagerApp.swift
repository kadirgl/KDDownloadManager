import SwiftUI
import AppKit

@main
struct KDDownloadManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Menü çubuğu ikonu ve paneli AppDelegate'teki StatusItemController kuruyor. SwiftUI bir sahne
    /// istediği için menü çubuğuna hiç eklenmeyen boş bir sahne veriliyor. (Boş bir Settings sahnesi
    /// ⌘, ile, bildirime tıklanınca ya da uygulama yeniden açılınca boş bir "Ayarlar" penceresi açıyordu.)
    var body: some Scene {
        MenuBarExtra("KD Download Manager", isInserted: .constant(false)) {
            EmptyView()
        }
    }
}

/// Liste ve Chrome köprüsü burada yaşıyor: panel hiç açılmasa da uygulama açılır açılmaz çalışmalılar.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Arayüz testlerinin kopyası (Tests/MacUI, KD_UI_TEST; yalnızca Debug): oturum açılış öğesi olarak kaydolmaz.
    static var isUITestCopy: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["KD_UI_TEST"] != nil
        #else
        false
        #endif
    }

    /// SwiftUI sahneyi açılış bildiriminden önce de kurabildiği için ayar taşıma burada, ilk erişimde yapılıyor.
    lazy var store: DownloadStore = {
        SettingsKey.applyFirstRunDefaults()
        SettingsKey.importDevelopmentSettings()
        #if DEBUG
        if DebugPanel.screen != nil {
            // KD_DEMO_URLS: örnekler yerine gerçek motorla bu adresleri indir (performans ölçümü).
            if let urls = ProcessInfo.processInfo.environment["KD_DEMO_URLS"] {
                let store = DownloadStore(engine: RoutingEngine(files: Aria2Engine(), videos: YtDlpEngine()))
                store.add(urls.split(separator: " ").map { DownloadRequest(url: String($0)) })
                DebugPanel.configure(store)
                return store
            }
            let store = DownloadStore(engine: MockDownloadEngine(), seedSamples: true)
            DebugPanel.configure(store)
            return store
        }
        #endif
        return DownloadStore(
            engine: RoutingEngine(files: Aria2Engine(), videos: YtDlpEngine()),
            archive: AppDelegate.archive
        )
    }()
    private var bridge: ExtensionBridge?
    private var statusController: StatusItemController?
    /// Açılış bitene kadar gelen linkler (magnet, .torrent): önce başka bir kopya açık mı bakılır.
    private var launchURLs: [URL]? = []
    /// Açık olan diğer kopya: bu kopya kapanırken gelen linkler de ona gider.
    private var handOverTarget: NSRunningApplication?

    private static var archive: DownloadArchive? {
        #if DEBUG
        // Geliştirme senaryoları kendi listeleriyle çalışır; gerçek listeye dokunmasınlar.
        if DebugHarness.isActive { return nil }
        #endif
        return .standard
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // .app paketinde Info.plist'teki LSUIElement bunu zaten sağlıyor;
        // `swift run` ile çalışırken de Dock ikonu çıkmasın diye burada da ayarlıyoruz.
        NSApp.setActivationPolicy(.accessory)
        #if DEBUG
        // Ekran denetimi araçları yalnızca Dock'ta görünen uygulamaları tanıyor (arayüz denemeleri için).
        if ProcessInfo.processInfo.environment["KD_DEMO_DOCK"] != nil { NSApp.setActivationPolicy(.regular) }
        #endif
        SettingsKey.applyFirstRunDefaults()
        SettingsKey.importDevelopmentSettings()
        // Kurulum diskinin içinden açıldıysa önce Uygulamalar'a taşımayı öner; taşınırsa oradaki kopya açılır.
        if ApplicationsMover.offerIfNeeded() { return }
        if let other = SingleInstance.other {
            // Liste hiç yüklenmeden linkler açık kopyaya gider, bu kopya kapanır. Açılışın linkleri (Finder'dan açılan
            // .torrent, tarayıcıdan magnet) bu bildirimden sonra da gelebildiği için kapanmadan kısa bir süre beklenir.
            handOverTarget = other
            SingleInstance.handOver(launchURLs ?? [], to: other)
            launchURLs = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
            return
        }
        // İlk kurulumda oturum açınca başlat; geçici (AppTranslocation) bir yoldan açıldıysa kayıt o yolu tutardı,
        // kalıcı yerden açılınca yapılır.
        if UserDefaults.standard.bool(forKey: SettingsKey.launchAtLoginPending), LaunchAtLogin.isAvailable, !Self.isUITestCopy,
           !Bundle.main.bundlePath.contains("/AppTranslocation/"), !Bundle.main.bundlePath.hasPrefix("/Volumes/") {
            try? LaunchAtLogin.set(true)
            UserDefaults.standard.removeObject(forKey: SettingsKey.launchAtLoginPending)
        }
        _ = AppLanguage.launchChoice
        Notifier.shared.setUp()
        AppTheme.apply()
        let statusController = StatusItemController(store: store)
        self.statusController = statusController
        if let urls = launchURLs, !urls.isEmpty { store.open(urls) }
        launchURLs = nil
        #if DEBUG
        DebugPanel.runIfRequested { statusController.open() }
        // Performans ölçümleri (QA Faz 6): paneli açık başlat; KD_DEMO'nun aksine liste ve köprü normal çalışır.
        // KD_OPEN_PANEL=completed: Tamamlanan sekmesinde.
        if let panel = ProcessInfo.processInfo.environment["KD_OPEN_PANEL"] {
            if panel == "completed" { store.tab = .completed }
            Task {
                try? await Task.sleep(for: .seconds(0.6))
                statusController.open()
                // KD_PERF_CYCLE=N: paneli N kez kapatıp açar, sonunda kapalı bırakır (sızıntı ölçümü, KDDM-W-008'in Mac karşılığı).
                if let cycles = ProcessInfo.processInfo.environment["KD_PERF_CYCLE"].flatMap(Int.init) {
                    try? await Task.sleep(for: .seconds(1))
                    for _ in 0..<cycles {
                        statusController.close()
                        try? await Task.sleep(for: .seconds(0.5))
                        statusController.open()
                        try? await Task.sleep(for: .seconds(1))
                    }
                    statusController.close()
                    print("KDPERF cycle: \(cycles) done")
                }
                if ProcessInfo.processInfo.environment["KD_PERF_SCROLL"] != nil {
                    try? await Task.sleep(for: .seconds(2))
                    // Eklenen indirmeler İnenler sekmesine geçirir; ölçülecek sekmeye dön.
                    if panel == "completed" { store.tab = .completed }
                    try? await Task.sleep(for: .seconds(0.5))
                    DebugScroll.run()
                }
            }
        }
        DebugSnapshot.runIfRequested()
        DebugEngineTest.runIfRequested()
        DebugPersistenceTest.runIfRequested()
        DebugLimitTest.runIfRequested()
        DebugTorrentTest.runIfRequested()
        DebugAppUpdateTest.runIfRequested()
        // Senaryolar çalışırken asıl uygulamanın portunu işgal etmesinler.
        if DebugHarness.isActive { return }
        #endif

        if UserDefaults.standard.bool(forKey: SettingsKey.welcomePending) {
            UserDefaults.standard.removeObject(forKey: SettingsKey.welcomePending)
            // Menü çubuğu ikonu yerine oturunca açılsın (panel ikonun altında konumlanıyor).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { statusController.open() }
        }

        let bridge = ExtensionBridge(
            onAdd: { [store] requests in store.add(requests) },
            onHello: { [store] browser, verified in store.extensionDidConnect(browser, verified: verified) }
        )
        bridge.start()
        self.bridge = bridge
        // yt-dlp yalnızca uygulamayla güncellenir; eski sürümlerin ayrıca indirdiği kopyalar silinir.
        Task.detached(priority: .utility) { YtDlp.removeDownloadedCopies() }
        VideoFormats.warmUp()
        // Uygulamanın yeni sürümü (GitHub Releases) günde bir denetlenir.
        AppUpdater.shared.startAutomaticChecks()
        // Kurulu tarayıcı eklentisi uygulamayla birlikte güncellensin (tarayıcı yeniden açılınca alır).
        if FileManager.default.fileExists(atPath: BrowserExtension.folder.path) {
            BrowserExtension.refreshFolder()
        }
    }

    /// Uygulama zaten açıkken yeniden açılırsa (Finder, Launchpad, Spotlight) paneli göster.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusController?.open()
        return false
    }

    /// Finder'dan açılan .torrent dosyaları ve tarayıcılardan gelen magnet: linkleri
    /// (Info.plist'teki dosya türü ve adres şeması kayıtları sayesinde).
    func application(_ application: NSApplication, open urls: [URL]) {
        if let target = handOverTarget {
            SingleInstance.handOver(urls, to: target)
            return
        }
        if launchURLs != nil {
            launchURLs?.append(contentsOf: urls)
            return
        }
        store.open(urls)
    }
}
