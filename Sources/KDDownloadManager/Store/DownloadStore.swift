import Foundation
import AppKit
import Observation

/// Uygulamanın tek durum kaynağı: liste, filtreler, ekran yönlendirmesi.
@MainActor
@Observable
final class DownloadStore {
    enum Route {
        case list, addLink, settings, onboarding
    }

    var items: [DownloadItem] = []
    var category: DownloadCategory = .all
    var tab: ListTab = .active
    var route: Route = .list
    /// Panel ekranda mı. Kapalıyken içerik hiç çizilmiyor; gizli pencerede de her ilerlemede yeniden
    /// hesaplanıp çiziliyordu (açık panelden fazla işlemci).
    var panelVisible = false
    /// Liste kayarken satırlardaki hover butonları açılıp kapanmasın (imleç altından geçen her satırda
    /// düzen değişiyor, kaydırma takılıyordu).
    var isScrolling = false
    /// Ayarlar'da "Kur"a basılan tarayıcı; kurulum ekranı onun için açılır (nil: Chrome ya da ilk bulunan).
    var onboardingBrowser: String?
    /// Klavyeyle gezinme, Quick Look ve satır kısayolları için seçili satır.
    var selection: UUID?
    /// Tamamlanan'daki arama (dosya adı ve kaynak site).
    var searchText = ""
    var completedSort: CompletedSort =
        UserDefaults.standard.string(forKey: SettingsKey.completedSort).flatMap(CompletedSort.init) ?? .newest {
        didSet { UserDefaults.standard.set(completedSort.rawValue, forKey: SettingsKey.completedSort) }
    }
    /// Silinen ama "Geri al" süresi dolmamış indirme; süre bitince dosyası ve parçaları gerçekten silinir.
    private(set) var pendingDeletion: PendingDeletion?
    /// Devam eden son indirmenin bittiği an (menü çubuğundaki 3 sn'lik onay işareti için).
    private(set) var finishedAt: Date?

    struct PendingDeletion {
        let item: DownloadItem
        let index: Int
        /// Silinirken iniyordu; geri alınınca devam eder.
        let wasRunning: Bool
        /// Tamamlanmış dosya çöpe taşınacak (devam edenlerde yarım dosya silinir).
        let trashesFile: Bool
        let deadline: Date
    }

    static let undoWindow: TimeInterval = 5
    @ObservationIgnored private var deletionTask: Task<Void, Never>?
    /// Tarayıcı eklentilerinin en son ne zaman bağlandığı (Ayarlar'daki durum için); kalıcı.
    /// İki haftadır sinyal vermeyenler (eski sürümlerin adsız "Tarayıcı" kaydı gibi) unutulur.
    private(set) var extensionSeen: [String: Date] = {
        let saved = UserDefaults.standard.dictionary(forKey: SettingsKey.extensionSeen) as? [String: Date] ?? [:]
        return saved.filter { Date().timeIntervalSince($0.value) < 14 * 86_400 }
    }()

    @ObservationIgnored private let engine: any DownloadEngine
    @ObservationIgnored private let archive: DownloadArchive?
    @ObservationIgnored private var lastSaved: Data?
    @ObservationIgnored private var autosave: Task<Void, Never>?
    /// "Devam eden vardı → kalmadı" geçişini yakalamak için.
    @ObservationIgnored private var hadActive = false
    /// Son kayıttan beri bir indirmenin durumu değişti mi (otomatik kayıt için).
    @ObservationIgnored private var statusChangedSinceSave = false
    @ObservationIgnored private var speedTicker: Task<Void, Never>?
    /// Bildirimler için her indirmenin son bilinen durumu (tamamlandı/başarısız geçişlerini yakalamak).
    @ObservationIgnored private var lastStatuses: [UUID: DownloadStatus] = [:]

    /// Menü çubuğunda ve alt şeritte gösterilen toplam hız: saniyede bir güncellenen, yumuşatılmış
    /// değer. Ham değer yarım saniyede bir zıplayıp durduğu için kullanıcıya "bir sorun var" hissi veriyordu.
    private(set) var displaySpeed: Int64 = 0
    /// Yeni ölçümün ağırlığı (üstel hareketli ortalama).
    private static let speedSmoothing = 0.35

    /// Liste değişikliklerini (ilerleme dahil) bu aralıkla diske yazar; değişmediyse yazmaz.
    private static let autosaveInterval = 2.0

    /// `archive` verilirse liste oradan yüklenir ve otomatik kaydedilir.
    init(engine: any DownloadEngine, seedSamples: Bool = false, archive: DownloadArchive? = nil) {
        self.engine = engine
        self.archive = archive
        engine.setGlobalSpeedLimit(Self.savedGlobalLimit)
        engine.setMaxConcurrent(Self.savedMaxConcurrent)
        if seedSamples {
            items = Self.sampleItems()
            items.filter { $0.status != .completed }.forEach(engine.start)
        }
        if let archive {
            items = archive.load()
            categorizeExtensionlessFiles()
            if archive.url.standardizedFileURL == DownloadArchive.defaultURL.standardizedFileURL, !Self.isHarness {
                // Geçici klasörler ortak; başka bir listeyle çalışan denemeler gerçek listenin yarım
                // videolarını silmesin diye yalnızca asıl listeyle.
                let ids = Set(items.map(\.id))
                Task.detached(priority: .utility) { YtDlpEngine.removeOrphanedTemporaryFolders(keeping: ids) }
            }
            lastSaved = archive.encode(items)
            // Kapanırken inmekte olanlar kaldığı yerden devam etsin; duraklatılan ve hatalılar beklesin.
            items.filter { $0.status == .queued }.forEach(engine.start)
            startAutosave()
            // Devam eden bir şey yoksa liste tamamlananlarla açılsın.
            showCompletedIfIdle()
            NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.commitPendingDeletion(terminating: true)
                    self?.save()
                }
            }
        }
        hadActive = hasActive
        updateActivityAssertion()
        lastStatuses = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.status) })
        watchActivity()
        startSpeedTicker()
    }

    private func startSpeedTicker() {
        speedTicker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.updateDisplaySpeed()
            }
        }
    }

    private func updateDisplaySpeed() {
        let raw = totalSpeed
        // İndirme yokken (ya da hepsi duraklatılınca) hemen sıfırla; yavaşça sönmesin.
        let next = raw == 0 ? 0 : Int64(Double(displaySpeed) * (1 - Self.speedSmoothing) + Double(raw) * Self.speedSmoothing)
        if next != displaySpeed { displaySpeed = next }
    }

    private var hasActive: Bool { items.contains { ListTab.active.includes($0.status) } }

    /// İlk açılış: hiçbir tarayıcı eklentisi bağlanmadıysa ve "Şimdilik geç" denmediyse kurulum ekranı.
    var needsOnboarding: Bool {
        !extensionEverConnected && !UserDefaults.standard.bool(forKey: SettingsKey.onboardingSkipped)
    }

    var extensionEverConnected: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.extensionEverConnected) || !extensionSeen.isEmpty
    }

    // MARK: - Tarayıcı eklentisi durumu

    enum ExtensionStatus: Equatable {
        case connected
        /// Tarayıcı kapalı; son sinyal zamanı.
        case browserClosed(Date?)
        /// Tarayıcı açık ama eklentiden sinyal gelmiyor.
        case notConnected(Date?)
        case disabled
        case notInstalled
    }

    /// Adı bağlanan süreçten bulunan sinyaller (PeerApp): hangi tarayıcıdan geldiği kesin, aynı adı bildiren
    /// sürümlerle (Chrome ve Chrome Beta) karışmıyor.
    private(set) var extensionSeenVerified: [String: Date] = [:]

    /// Eklenti dakikada bir sinyal gönderiyor; biraz pay bırakarak "bağlı" sayılma süresi.
    static let extensionConnectedWindow: TimeInterval = 150

    /// Eklentinin yeni sinyali kurulu ve açık olduğunu kanıtlar (kaldırılan ya da kapatılan eklenti sinyal göndermez);
    /// profil ayarları eklentiyi göstermese de (okunamayan profil, bilinmeyen klasör düzeni) "bağlı" sayılır. Aynı adı
    /// bildiren başka bir tarayıcı da kuruluysa (Chrome ve Chrome Beta) sinyalin hangisinden geldiği bilinmez; o zaman
    /// önce profil ayarlarına (kaldırılınca hemen yansır) bakılır.
    func extensionStatus(for browser: BrowserExtension.Browser, now: Date = Date(),
                         browsers: [BrowserExtension.Browser]? = nil) -> ExtensionStatus {
        if let verified = extensionSeenVerified[browser.name], now.timeIntervalSince(verified) < Self.extensionConnectedWindow {
            return .connected
        }
        let seen = lastSignal(from: browser)
        let recent = seen.map { now.timeIntervalSince($0) < Self.extensionConnectedWindow } ?? false
        let sharing = (browsers ?? BrowserExtension.installedBrowsers)
            .filter { $0.name != browser.name && !Set($0.signalNames).isDisjoint(with: browser.signalNames) }
        if recent, sharing.isEmpty { return .connected }
        let install = BrowserExtension.installInfo(in: browser)
        switch install.state {
        case .notInstalled, .disabled:
            // Yeni kurulmuş: tarayıcı ayarlarını henüz yazmadı ama eklenti sinyal verdi (dosyadan daha yeni).
            if recent, let seen, let written = install.written, seen > written { return .connected }
            return install.state == .disabled ? .disabled : .notInstalled
        case .unknown where seen == nil:
            return .notInstalled
        case .installed, .unknown:
            break
        }
        if recent { return .connected }
        return browser.isRunning ? .notConnected(seen) : .browserClosed(seen)
    }

    /// Tarayıcıdan gelen son sinyal: bildirdiği adlarla (markasını bildiremeyenlerde ortak adla) gelenlerin en yenisi.
    func lastSignal(from browser: BrowserExtension.Browser) -> Date? {
        ([browser.name] + browser.signalNames).compactMap { extensionSeen[$0] }.max()
    }

    enum ExtensionProblem {
        /// Hiçbir tarayıcıda kurulu (ya da açık) değil.
        case notInstalled
        /// Tarayıcı açık ama eklentiden sinyal gelmiyor.
        case notConnected
    }

    /// Listenin üstündeki hatırlatma bandı için. Bir tarayıcıda bağlıysa ya da tarayıcılar kapalıysa sorun yok.
    func extensionProblem(now: Date = Date()) -> ExtensionProblem? {
        // Herhangi bir tarayıcıdan (listede olmayanlar dahil: Dia, Comet…) yeni sinyal geldiyse eklenti çalışıyor.
        if extensionSeen.values.contains(where: { now.timeIntervalSince($0) < Self.extensionConnectedWindow }) { return nil }
        let statuses = BrowserExtension.installedBrowsers.map { extensionStatus(for: $0, now: now) }
        guard !statuses.isEmpty, !statuses.contains(.connected) else { return nil }
        if statuses.allSatisfy({ $0 == .notInstalled || $0 == .disabled }) { return .notInstalled }
        if statuses.contains(where: { if case .notConnected = $0 { true } else { false } }) { return .notConnected }
        return nil
    }

    /// Panel kapanınca Ayarlar'da kalınmaz: bir sonraki açılış listeyle başlar. (Ayarları kapatıp uygulamayı yeniden
    /// açan kullanıcı karşısında yine ayarları bulunca şaşırıyordu.) Satır seçimi de bırakılır: tıklanan satırın
    /// çerçevesi panel her açıldığında yeniden görünüyordu. Link ekle taslağı korunuyor: link kopyalamak için
    /// panelden çıkılıp geri gelinebiliyor.
    func panelDidClose() {
        panelVisible = false
        if route == .settings { route = .list }
        selection = nil
    }

    /// Panel açılırken: gerekiyorsa eklenti kurulumu, değilse boştayken "Tamamlanan".
    func panelWillOpen() {
        if route == .list, needsOnboarding, !Self.isHarness {
            route = .onboarding
        }
        // Menü çubuğundaki kırmızı nokta: tıklanınca hatalı indirmelerin olduğu liste açılır.
        if route == .list, hasFailures { tab = .active }
        showCompletedIfIdle()
    }

    func skipOnboarding() {
        UserDefaults.standard.set(true, forKey: SettingsKey.onboardingSkipped)
        route = .list
    }

    /// Geliştirme senaryolarında kurulum ekranı kendiliğinden açılmasın.
    private static var isHarness: Bool {
        #if DEBUG
        return DebugHarness.isActive
        #else
        return false
        #endif
    }

    /// Devam eden indirme yoksa ve tamamlanan varsa "Tamamlanan" sekmesine geçer (panel açılırken).
    func showCompletedIfIdle() {
        guard route == .list, !hasActive, items.contains(where: { $0.status == .completed }) else { return }
        tab = .completed
    }

    /// Devam eden son indirme bitince (ya da iptal edilince) "Tamamlanan" sekmesine geçer.
    /// Sadece geçiş anında; kullanıcı sonra "Devam Eden"e dönerse zorla geri götürülmez.
    private func watchActivity() {
        withObservationTracking {
            _ = items.map(\.status)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let active = self.hasActive
                self.updateActivityAssertion()
                if self.hadActive, !active {
                    self.showCompletedIfIdle()
                }
                self.hadActive = active
                self.statusChangedSinceSave = true
                self.notifyStatusChanges()
                self.watchActivity()
            }
        }
    }

    /// İndirme sürerken macOS uygulamayı App Nap'e almasın: menü çubuğu uygulamasının penceresi
    /// görünmediğinde zamanlayıcılar (aria2'den ilerleme okuma, hız göstergesi) yavaşlatılıyor.
    @ObservationIgnored private var activity: NSObjectProtocol?

    private func updateActivityAssertion() {
        let running = items.contains { [.downloading, .queued, .processing].contains($0.status) }
        if running, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep], reason: "İndirmeler sürüyor"
            )
        } else if !running, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }

    /// Tamamlanan ve (otomatik denemeler bittikten sonra) başarısız olan indirmeler için bildirim.
    private func notifyStatusChanges() {
        var current: [UUID: DownloadStatus] = [:]
        var finished = false
        var pages: [DownloadItem] = []
        var sharedFiles: [DownloadItem] = []
        for item in items {
            current[item.id] = item.status
            guard let previous = lastStatuses[item.id], previous != item.status else { continue }
            switch item.status {
            case .completed:
                if Self.videoPageInsteadOfFile(item) != nil {
                    // Dosya diye sayfa indi; yerine sayfadaki video indirilir (döngüden sonra, liste değişiyor).
                    pages.append(item)
                    continue
                }
                if sharesFile(item) {
                    sharedFiles.append(item)
                    continue
                }
                if let page = Self.webPageInsteadOfFile(item) {
                    // Sunucu dosya yerine giriş ya da hata sayfası verdi; "tamamlandı" görünmesin.
                    try? FileManager.default.removeItem(at: page)
                    item.destination = nil
                    item.status = .failed(String(localized: "Dosya yerine bir web sayfası indi; site giriş istiyor olabilir. Tarayıcıdan indirmeyi deneyin."))
                    current[item.id] = item.status
                    Notifier.shared.downloadFailed(item, message: String(localized: "Dosya yerine bir web sayfası indi"))
                    continue
                }
                addMissingExtension(to: item)
                if let destination = item.destination { Quarantine.mark(destination, origin: item.url) }
                if item.completedAt == nil { item.completedAt = Date() }
                finished = true
                Notifier.shared.downloadFinished(item)
            case .failed(let message):
                if case .failed = previous { break }
                Notifier.shared.downloadFailed(item, message: message)
            default:
                break
            }
        }
        lastStatuses = current
        pages.forEach(replaceWithVideo)
        sharedFiles.forEach(downloadUnderNewName)
        // Son indirme de bitti (iptal edilmedi, hata yok): menü çubuğunda kısa bir onay işareti.
        if finished, !hasActive, !hasFailures { finishedAt = Date() }
    }

    /// Sunucu adı uzantısız verdiyse (örn. "things-to-do-in-istanbul") dosyanın türü ilk baytlarından
    /// anlaşılır ve uzantı eklenir; kategori de ada göre düzelir. Aynı ad doluysa "(1)" eklenir.
    private func addMissingExtension(to item: DownloadItem) {
        guard item.source == .direct else { return }
        let file = item.destination ?? item.folder.appendingPathComponent(item.fileName)
        guard file.pathExtension.isEmpty, FileManager.default.fileExists(atPath: file.path),
              let ext = FileType.sniffExtension(of: file) else { return }
        let folder = file.deletingLastPathComponent()
        var name = file.lastPathComponent + "." + ext
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            name = freshName(for: name, in: folder)
        }
        let renamed = folder.appendingPathComponent(name)
        guard (try? FileManager.default.moveItem(at: file, to: renamed)) != nil else { return }
        item.destination = renamed
        item.fileName = name
    }

    /// Önceden inmiş uzantısız dosyaların kategorisi: adına dokunmadan türüne göre (açılışta bir kez).
    private func categorizeExtensionlessFiles() {
        for item in items where item.status == .completed && item.source == .direct && item.category == .other {
            let file = item.destination ?? item.folder.appendingPathComponent(item.fileName)
            guard file.pathExtension.isEmpty, let ext = FileType.sniffExtension(of: file) else { continue }
            item.category = DownloadCategory.forFile(named: "x." + ext)
        }
    }

    /// Adı bir dosya türü taşıyan (zip, pdf, mp4…) ama içi HTML olan küçük indirme: sunucunun giriş ya da
    /// hata sayfası. Uzantısız ya da zaten sayfa olan (html, php…) adlara dokunulmaz.
    static func webPageInsteadOfFile(_ item: DownloadItem) -> URL? {
        guard item.source == .direct else { return nil }
        let file = item.destination ?? item.folder.appendingPathComponent(item.fileName)
        let ext = file.pathExtension.lowercased()
        guard !ext.isEmpty, !["html", "htm", "xhtml", "php", "asp", "aspx", "jsp", "txt", "xml", "svg"].contains(ext),
              isWebPage(file) else { return nil }
        return file
    }

    /// Adresi bir sayfa olan indirme (adı uzantısız ya da php/aspx…, içi HTML): listede olmayan bir sitenin sayfası
    /// birden çok linkle, "Birlikte aç"la ya da sürükleyerek eklenince dosya diye sayfanın HTML'i iniyordu (TED, haber
    /// siteleri). Açıkça .html adlı dosyalara dokunulmaz.
    static func videoPageInsteadOfFile(_ item: DownloadItem) -> URL? {
        guard item.source == .direct, let scheme = URL(string: item.url)?.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        let file = item.destination ?? item.folder.appendingPathComponent(item.fileName)
        let ext = file.pathExtension.lowercased()
        guard ext.isEmpty || ["php", "asp", "aspx", "jsp", "cfm"].contains(ext), isWebPage(file) else { return nil }
        return file
    }

    /// Aynı video başka bir adresle (youtu.be ve youtube.com, sayfa ve gömülü oynatıcı) yeniden eklendi: yt-dlp aynı adlı
    /// dosyayı bulup indirmeden "tamamlandı" diyor, iki satır tek dosyayı gösteriyordu (birini dosyasıyla silmek
    /// diğerininkini de götürüyordu).
    private func sharesFile(_ item: DownloadItem) -> Bool {
        guard item.source == .video, let destination = item.destination?.standardizedFileURL.path.lowercased() else { return false }
        return items.contains { $0.id != item.id && $0.destination?.standardizedFileURL.path.lowercased() == destination }
    }

    /// Ayrı bir kopya olarak, "Başlık (1).mp4" adıyla yeniden indirilir (Link ekle'deki "Yine de indir" gibi).
    private func downloadUnderNewName(_ item: DownloadItem) {
        guard let destination = item.destination else { return }
        let name = freshName(for: destination.lastPathComponent, in: destination.deletingLastPathComponent(), keepExtension: false)
        item.preferredName = name
        item.fileName = name + (destination.pathExtension.isEmpty ? "" : "." + destination.pathExtension)
        item.destination = nil
        item.downloadedBytes = 0
        item.totalBytes = 0
        item.completedAt = nil
        engine.start(item)
        save()
    }

    /// Küçük (2 MB'tan az) ve "<!doctype html" ya da "<html" ile başlayan dosya.
    private static func isWebPage(_ file: URL) -> Bool {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64,
              size > 0, size < 2_000_000,
              let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 512)) ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
    }

    /// Dosya diye inen sayfanın yerine sayfadaki video (yt-dlp), listede aynı yerde. Sayfada video yoksa video
    /// indirmesi sebebiyle ("Bu sayfada indirilebilir video bulunamadı") başarısız olur.
    private func replaceWithVideo(_ page: DownloadItem) {
        guard let index = items.firstIndex(where: { $0.id == page.id }) else { return }
        if let file = Self.videoPageInsteadOfFile(page) { try? FileManager.default.removeItem(at: file) }
        engine.cancel(page)
        let video = DownloadItem(url: page.url, folder: page.folder, forceVideo: true)
        video.referrer = page.referrer
        video.userAgent = page.userAgent
        video.speedLimit = page.speedLimit
        items[index] = video
        if selection == page.id { selection = video.id }
        lastStatuses[page.id] = nil
        lastStatuses[video.id] = video.status
        engine.start(video)
        save()
    }

    /// Tamamlananlar araması: büyük/küçük harf ve aksan duyarsız (localizedStandardContains gibi), ayrıca I, İ, ı ve i
    /// aynı harf sayılıyor. Yalnızca sistemin diline göre karşılaştırınca Türkçe sistemde "install" "INSTALL.TXT"yi
    /// (I ↔ ı), İngilizcede "istanbul" "İstanbul.pdf"yi bulmuyordu (QA Faz 7, KDDM-S-013).
    nonisolated static func matchesSearch(_ text: String, _ query: String, locale: Locale = .current) -> Bool {
        foldI(text).range(of: foldI(query), options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale) != nil
    }

    /// Birleşik biçim (Mac dosya adlarında "İ", I + birleşen nokta olabilir), sonra her tür i → "i".
    private nonisolated static func foldI(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.map { $0 == "I" || $0 == "İ" || $0 == "ı" ? "i" : $0 })
    }

    var visibleItems: [DownloadItem] {
        let filtered = items.filter { tab.includes($0.status) && (category == .all || $0.category == category) }
        guard tab == .completed else { return filtered }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let found = query.isEmpty ? filtered : filtered.filter {
            Self.matchesSearch($0.fileName, query) || Self.matchesSearch(URL(string: $0.url)?.host() ?? "", query)
        }
        switch completedSort {
        // Liste en yeni eklenen başta tutuluyor; bitiş anı bilinmeyenler o sırada kalır.
        case .newest: return found.enumerated().sorted {
            ($0.element.completedAt ?? .distantPast, -$0.offset) > ($1.element.completedAt ?? .distantPast, -$1.offset)
        }.map(\.element)
        case .name: return found.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
        case .size: return found.sorted { $0.totalBytes > $1.totalBytes }
        }
    }

    var hasFailures: Bool { items.contains(where: \.isFailed) }

    var totalSpeed: Int64 {
        items.reduce(0) { $0 + $1.speed }
    }

    var downloadFolder: URL {
        SettingsKey.downloadFolderURL
    }

    // MARK: - İşlemler

    /// Her satırdaki linki ayrı bir indirme olarak ekler; video linkleri `quality` kalitesinde iner.
    /// `speedLimit` indirme başına sınır; `startPaused` ise ("Hemen başlat" kapalı) duraklatılmış eklenir.
    /// `saveAs` tek link eklenirken kullanıcının verdiği ad (Link ekle'deki "Ad" alanı).
    /// `videoPages`: Link ekle'nin denetiminde içinde video bulunan sayfa adresleri; yt-dlp ile video olarak iner.
    func add(links text: String, quality: VideoQuality = .auto, speedLimit: Int64? = nil, startPaused: Bool = false,
             saveAs: String? = nil, videoPages: Set<String> = []) {
        var requests = Self.parseLinks(text).map { link in
            var request = DownloadRequest(url: link, quality: quality)
            if videoPages.contains(link) { request.video = true }
            return request
        }
        if requests.count == 1, let saveAs, !saveAs.isEmpty {
            requests[0].saveAs = saveAs
        }
        insert(requests.filter { DownloadSource.looksLikeLink($0.url) }, speedLimit: speedLimit, startPaused: startPaused)
    }

    /// Panelden ya da Chrome eklentisinden gelen istekleri ekler; link olmayanları atlar.
    /// Aynı istek birkaç saniye içinde ikinci kez gelirse eklenmez: eklenti cevabı geç alınca "gönderilemedi"
    /// sanıp kullanıcı yeniden tıklıyor, magnet linki de reddedildi sanılıp tarayıcı tarafından yeniden açılıyor.
    func add(_ requests: [DownloadRequest]) {
        let now = Date()
        recentRequests = recentRequests.filter { now.timeIntervalSince($0.value) < Self.repeatWindow }
        insert(requests.filter { request in
            guard DownloadSource.looksLikeLink(request.url) else { return false }
            let key = "\(request.url)|\(request.quality?.rawValue ?? "")|\(request.video == true)|\(request.saveAs ?? "")"
                + "|\(request.height ?? 0)|\(request.audioTrack?.name ?? "")|\(request.audioTrack?.language ?? "")"
            guard recentRequests[key] == nil else { return false }
            recentRequests[key] = now
            return true
        })
    }

    @ObservationIgnored private var recentRequests: [String: Date] = [:]
    private static let repeatWindow: TimeInterval = 10

    /// Finder'dan açılan, panele sürüklenen ya da tarayıcıdan gelen (magnet:) adresleri ekler.
    func open(_ urls: [URL]) {
        let torrents = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "torrent" }
        addTorrentFiles(torrents)
        add(urls.filter { !$0.isFileURL }.map { DownloadRequest(url: $0.absoluteString) })
    }

    /// Diskteki .torrent dosyalarını ekler. Dosya uygulamanın klasörüne kopyalanır; asıl dosya
    /// silinse ya da taşınsa da indirme (uygulama yeniden açıldıktan sonra da) devam ettirilebilsin.
    func addTorrentFiles(_ files: [URL]) {
        let requests = files.compactMap { file -> DownloadRequest? in
            let copy = AppFolders.torrents.appendingPathComponent(UUID().uuidString + ".torrent")
            guard (try? FileManager.default.copyItem(at: file, to: copy)) != nil else { return nil }
            return DownloadRequest(url: copy.absoluteString, filename: file.deletingPathExtension().lastPathComponent)
        }
        insert(requests)
    }

    private func insert(_ requests: [DownloadRequest], speedLimit: Int64? = nil, startPaused: Bool = false) {
        guard !requests.isEmpty else { return }
        var names: [String] = []
        for request in requests {
            // Kullanıcı Chrome'un "Farklı kaydet" penceresinde yer seçtiyse dosya tam oraya iner.
            let chosen = request.savePath.flatMap(Self.browserSaveLocation)
            let saveAs = chosen?.name ?? request.saveAs.map(Self.sanitizedFileName).flatMap { $0.isEmpty ? nil : $0 }
            // Eklentinin ya da sunucunun verdiği ad görünen ad olarak da temizlenir: ".." gibi bir ad klasörle
            // birleşince üst klasörü gösteriyordu, çakışmada seçilen "(1)" adı da temizlenmemiş addan türüyordu.
            let name = saveAs ?? request.filename.map(Self.sanitizedFileName).flatMap { $0.isEmpty ? nil : $0 }
            let item = DownloadItem(url: request.url.trimmingCharacters(in: .whitespacesAndNewlines), fileName: name,
                                    folder: chosen?.folder ?? SettingsKey.downloadFolderURL, forceVideo: request.video == true)
            // Tarayıcının (ya da sunucunun) verdiği ad aria2'ye de verilir; yoksa aria2 adı adresten çıkarıyor
            // ve "/?file=x.dmg" gibi adreslerde dosyaya "index.html" diyordu.
            item.preferredName = saveAs ?? (item.source == .direct ? name : nil)
            if item.preferredName == nil, item.source == .video,
               let stream = DownloadSource.streamName(for: item.url).map(Self.sanitizedFileName), !stream.isEmpty {
                // Adı verilmeden eklenen akış listesi ("…/film-adi/master.txt"): yt-dlp başlık olarak "master"
                // buluyor; ad adresin anlamlı kısmından ya da siteden verilir.
                item.preferredName = stream
            }
            if let chosen {
                // Seçilen yerde aynı adlı dosya varsa kullanıcı pencerede "Değiştir"i onaylamıştır; eskisi Çöp
                // Sepeti'ne gider (Chrome'un kendisi de üzerine yazıyordu; böylece geri alınabilir).
                let target = chosen.folder.appendingPathComponent(chosen.name)
                let stillDownloading = items.contains {
                    $0.status != .completed && $0.folder.standardizedFileURL == chosen.folder.standardizedFileURL
                        && $0.fileName.caseInsensitiveCompare(chosen.name) == .orderedSame
                }
                if FileManager.default.fileExists(atPath: target.path), !stillDownloading {
                    Self.moveToTrash(target)
                }
            }
            if let preferred = item.preferredName { item.fileName = preferred }
            item.referrer = request.referrer
            item.origin = request.origin
            item.userAgent = request.userAgent
            item.cookies = request.cookies
            item.quality = request.quality ?? .auto
            item.videoHeight = request.height
            item.audioTrack = request.audioTrack
            if let jar = request.cookieJar, let site = CookieVault.site(of: item.url) {
                CookieVault.shared.store(jar, for: site)
            }
            item.speedLimit = speedLimit
            // Listede aynı klasöre aynı adla inen başka bir dosya varsa "(1)" ekle; aynı anda başlayan iki
            // indirme aynı dosyaya yazıp birbirini bozuyordu.
            // Kullanıcının seçtiği yerde listedeki tamamlanmış bir eskisi önemli değil (dosyası Çöp Sepeti'nde); yalnızca
            // aynı dosyaya hâlâ inen bir indirme varsa ad değişir.
            if item.source == .direct, items.contains(where: {
                $0.source == .direct && $0.folder.standardizedFileURL == item.folder.standardizedFileURL
                    && $0.fileName.caseInsensitiveCompare(item.fileName) == .orderedSame
                    && (chosen == nil || $0.status != .completed)
            }) {
                let unique = freshName(for: item.fileName, in: item.folder)
                item.fileName = unique
                item.preferredName = unique
            }
            items.insert(item, at: 0)
            if startPaused {
                // Motor duraklatılmış ve hiç başlamamış indirmeyi "devam et"te sıfırdan ekliyor.
                item.status = .paused
            } else {
                engine.start(item)
            }
            names.append(item.fileName)
        }
        Notifier.shared.downloadsAdded(names)
        tab = .active
        category = .all
        // Link ekle'den eklendiyse listeye dön; tarayıcıdan gelen indirme kullanıcıyı Ayarlar'dan ya da
        // kurulum ekranından zorla çıkarmasın.
        if route == .addLink { route = .list }
        save()
    }

    /// "Tümünü duraklat" / "Tümünü devam ettir".
    var allActivePaused: Bool {
        let active = items.filter { ListTab.active.includes($0.status) && !$0.isFailed }
        return !active.isEmpty && active.allSatisfy { $0.status == .paused }
    }

    func pauseAll() {
        for item in items where [.downloading, .queued, .processing].contains(item.status) {
            engine.pause(item)
        }
    }

    func resumeAll() {
        for item in items where item.status == .paused {
            engine.resume(item)
        }
    }

    func retryFailed() {
        for item in items where item.isFailed {
            engine.resume(item)
        }
    }

    /// Tamamlananları listeden kaldırır; dosyalar diskte kalır.
    func clearCompleted() {
        for item in items where item.status == .completed {
            engine.cancel(item)
        }
        items.removeAll { $0.status == .completed }
        selection = nil
        save()
    }

    /// Aynı adresten daha önce eklenmiş indirme (listeden silinmişler sayılmaz).
    func existingItem(for url: String) -> DownloadItem? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.first { $0.url == trimmed }
    }

    /// Klasörde ve listede olmayan bir ad: "Rapor.pdf" → "Rapor (1).pdf". `keepExtension` false ise
    /// (video, yt-dlp uzantıyı kendisi ekliyor) uzantısız döner.
    /// Yarım dosya temizliğinin sileceği yol gerçekten klasörün içindeki bir dosya mı? removeItem klasörü içeriğiyle
    /// birlikte siler; ad ".." olsaydı indirme klasörünün üstü (ev klasörü) silinebilirdi.
    /// Yollar sembolik bağlantıları çözülerek karşılaştırılır: URL eşitliği sondaki "/"a, standardizedFileURL de
    /// yolun var olup olmamasına göre değişiyor ("/private/tmp" ↔ "/tmp"; bağlantı olan İndirilenler klasörü).
    nonisolated static func isPlainFile(_ file: URL, in folder: URL) -> Bool {
        var isFolder: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder)
        let name = file.lastPathComponent
        return !["", ".", ".."].contains(name)
            && file.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path
            && !(exists && isFolder.boolValue)
    }

    func freshName(for name: String, in folder: URL, keepExtension: Bool = true) -> String {
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        // Mac'in dosya sistemi büyük/küçük harfe duyarsız: "RAPOR (1).pdf" ile "rapor (1).pdf" aynı dosya.
        let taken = Set(items.map { $0.fileName.lowercased() })
        for number in 1...999 {
            let candidate = "\(base) (\(number))" + (ext.isEmpty ? "" : ".\(ext)")
            let exists = FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path)
            if !exists, !taken.contains(candidate.lowercased()) {
                return keepExtension ? candidate : (candidate as NSString).deletingPathExtension
            }
        }
        return name
    }

    func togglePause(_ item: DownloadItem) {
        // Listeden kaldırılmış (iptal edilmiş ya da silinip geri alma süresinde bekleyen) indirmenin eski satırından
        // gelen tıklama onu motorda yeniden başlatmasın; dosya listede görünmeden inmeye devam ediyordu.
        guard items.contains(where: { $0.id == item.id }) else { return }
        switch item.status {
        case .downloading, .queued, .processing: engine.pause(item)
        case .paused, .failed: engine.resume(item)
        case .completed: break
        }
    }

    // MARK: - Silme ve geri alma

    /// Çöp kutusu / ⌘⌫: indirme listeden hemen kalkar; dosyası (devam edende yarım dosya, tamamlananda
    /// indirilen dosya) "Geri al" süresi dolunca silinir. Süre içinde ⌘Z ya da Geri al ile geri gelir.
    func delete(_ item: DownloadItem) {
        commitPendingDeletion()
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let wasRunning = [.downloading, .queued, .processing].contains(item.status)
        if wasRunning { engine.pause(item) }
        items.remove(at: index)
        if selection == item.id { selection = nil }
        pendingDeletion = PendingDeletion(
            item: item, index: index, wasRunning: wasRunning,
            trashesFile: item.status == .completed, deadline: Date().addingTimeInterval(Self.undoWindow)
        )
        deletionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoWindow))
            guard !Task.isCancelled else { return }
            self?.commitPendingDeletion()
        }
        save()
    }

    func undoDelete() {
        guard let pending = pendingDeletion else { return }
        deletionTask?.cancel()
        pendingDeletion = nil
        items.insert(pending.item, at: min(pending.index, items.count))
        // Son devam eden silinince liste "Tamamlanan"a geçmiş olabilir; geri gelen görünsün.
        tab = ListTab.active.includes(pending.item.status) ? .active : .completed
        if category != .all, category != pending.item.category { category = .all }
        selection = pending.item.id
        if pending.wasRunning { engine.resume(pending.item) }
        save()
    }

    /// Bekleyen silmeyi hemen uygular (süre doldu, yeni bir silme geldi ya da uygulama kapanıyor).
    func commitPendingDeletion(terminating: Bool = false) {
        guard let pending = pendingDeletion else { return }
        deletionTask?.cancel()
        pendingDeletion = nil
        let item = pending.item
        if pending.trashesFile {
            engine.cancel(item)
            if let file = item.destination {
                Self.moveToTrash(file)
            }
            return
        }
        cancel(item)
        // aria2 yarım dosyayı arka planda siliyor; uygulama kapanıyorsa o iş hiç çalışmaz. Yarım dosyayı
        // kontrol dosyası (.aria2) varsa hemen sil; yoksa aynı adlı bitmiş bir dosyaya dokunulmaz.
        if terminating, item.source == .direct {
            let file = item.folder.appendingPathComponent(item.fileName)
            let control = file.appendingPathExtension("aria2")
            if FileManager.default.fileExists(atPath: control.path), Self.isPlainFile(file, in: item.folder) {
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.removeItem(at: control)
            }
        }
    }

    /// ✕: tamamlanan dosyayı sadece listeden kaldırır; dosya diskte kalır.
    func removeFromList(_ item: DownloadItem) {
        if selection == item.id { selection = nil }
        cancel(item)
    }

    func cancel(_ item: DownloadItem) {
        engine.cancel(item)
        items.removeAll { $0.id == item.id }
        // Diskten eklenmiş torrent'in bizim kopyamızı da sil (kullanıcının asıl dosyasına dokunulmaz).
        if let file = URL(string: item.url), file.isFileURL,
           file.deletingLastPathComponent().standardizedFileURL == AppFolders.torrents.standardizedFileURL {
            try? FileManager.default.removeItem(at: file)
        }
        save()
    }

    func setSpeedLimit(_ limit: Int64?, for item: DownloadItem) {
        engine.setSpeedLimit(limit, for: item)
        // Duraklatılmış bir indirmenin sınırı değişince de kaydedilsin (otomatik kayıt boşta çalışmıyor).
        save()
    }

    func applyGlobalSpeedLimit() {
        engine.setGlobalSpeedLimit(Self.savedGlobalLimit)
    }

    func applyMaxConcurrent() {
        engine.setMaxConcurrent(Self.savedMaxConcurrent)
    }

    func revealInFinder(_ item: DownloadItem) {
        if let destination = item.destination {
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        } else {
            NSWorkspace.shared.open(item.folder)
        }
    }

    /// Eklenti kendini bildirdi (açılışta ve dakikada bir). `verified`: ad, bağlanan süreçten bulundu (PeerApp).
    func extensionDidConnect(_ browser: String, verified: Bool = false) {
        if verified { extensionSeenVerified[browser] = Date() }
        // Panel kapalıyken kurulum ekranı görünmediği için geçişi burada yap (açıkken ekran kendisi
        // kısa bir onay gösterip geçiyor).
        if route == .onboarding, !panelVisible {
            route = .list
            onboardingBrowser = nil
        }
        extensionSeen[browser] = Date()
        UserDefaults.standard.set(extensionSeen, forKey: SettingsKey.extensionSeen)
        UserDefaults.standard.set(true, forKey: SettingsKey.extensionEverConnected)
    }

    // MARK: - Kayıt

    /// Liste değiştiyse diske yazar.
    func save() {
        guard let archive else { return }
        let data = archive.encode(items)
        guard data != lastSaved else { return }
        // Yazılamadıysa kaydedilmiş sayılmaz; otomatik kayıt bir sonraki turda yeniden dener.
        if archive.write(data) { lastSaved = data }
    }

    private func startAutosave() {
        autosave = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.autosaveInterval))
                guard let self else { return }
                // Boşta (inen yok, durum değişmedi) listeyi her 2 sn'de JSON'a çevirmeye gerek yok.
                guard self.hasActive || self.statusChangedSinceSave else { continue }
                self.statusChangedSinceSave = false
                self.save()
            }
        }
    }

    // MARK: - Yardımcılar

    /// Dosya adında olamayacak karakterleri (/ : ve kontrol karakterleri) temizler, boyu sınırlar.
    static func sanitizedFileName(_ name: String) -> String {
        let cleaned = name.unicodeScalars.map { scalar -> String in
            if scalar == "/" || scalar == ":" || CharacterSet.controlCharacters.contains(scalar) { return "-" }
            return String(scalar)
        }.joined()
        return limitedFileName(cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))))
    }

    /// Dosyayı Çöp Sepeti'ne taşır. Testler gerçek Çöp Sepeti'ni doldurmasın: geliştirme sürümünde KD_SUPPORT_DIR
    /// verildiyse onun içindeki "Trash" klasörüne taşınır.
    nonisolated static func moveToTrash(_ file: URL) {
        #if DEBUG
        if let support = ProcessInfo.processInfo.environment["KD_SUPPORT_DIR"], !support.isEmpty {
            let trash = URL(fileURLWithPath: support, isDirectory: true).appendingPathComponent("Trash", isDirectory: true)
            try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: file, to: trash.appendingPathComponent(UUID().uuidString + "-" + file.lastPathComponent))
            return
        }
        #endif
        try? FileManager.default.trashItem(at: file, resultingItemURL: nil)
    }

    /// Chrome'un "Farklı kaydet" penceresinde seçilen tam yol → klasör ve ad. Yol mutlak, klasör var ve yazılabilir,
    /// ad dosya adı olarak geçerli olmalı; yoksa nil (dosya uygulamanın kendi klasörüne iner).
    nonisolated static func browserSaveLocation(_ path: String) -> (folder: URL, name: String)? {
        guard path.hasPrefix("/") else { return nil }
        let file = URL(fileURLWithPath: path).standardizedFileURL
        let name = file.lastPathComponent
        guard !name.isEmpty, name != "/", name != ".", name != "..",
              !name.contains(":"), name.utf8.count <= 255 else { return nil }
        let folder = file.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue,
              manager.isWritableFile(atPath: folder.path) else { return nil }
        // Seçilen şey bir klasör olamaz.
        if manager.fileExists(atPath: file.path, isDirectory: &isFolder), isFolder.boolValue { return nil }
        return (folder, name)
    }

    /// macOS'ta bir dosya adı en fazla 255 bayt; Türkçe ve emoji karakterleri 2-4 bayt tuttuğu için
    /// karakter sayısı yetmiyor. İndirme sırasında eklenen ".aria2"/".part" gibi uzantılara pay bırakılır;
    /// kısaltılırken uzantı korunur.
    static func limitedFileName(_ name: String, maxBytes: Int = 200) -> String {
        guard name.utf8.count > maxBytes else { return name }
        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty || ext.utf8.count > 12 ? "" : "." + ext
        var base = suffix.isEmpty ? name : String(name.dropLast(suffix.count))
        while base.utf8.count + suffix.utf8.count > maxBytes { base.removeLast() }
        return base.trimmingCharacters(in: .whitespaces) + suffix
    }

    static func parseLinks(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter(DownloadSource.looksLikeLink)
    }

    private static var savedGlobalLimit: Int64? {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: SettingsKey.globalLimitEnabled) else { return nil }
        let mb = defaults.object(forKey: SettingsKey.globalLimitMB) as? Double ?? SettingsKey.defaultGlobalLimitMB
        return Int64(mb * 1_048_576)
    }

    private static var savedMaxConcurrent: Int {
        UserDefaults.standard.object(forKey: SettingsKey.maxConcurrent) as? Int ?? SettingsKey.defaultMaxConcurrent
    }
}
