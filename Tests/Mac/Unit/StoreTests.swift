import Foundation
import Testing
@testable import KDDownloadManager

/// Listenin davranışı: ekleme, adlandırma, tekrarlar, duraklatma, silme/geri alma, filtreler.
/// Motor sahte (RecordingEngine); ağ yok.
@Suite("İndirme listesi")
@MainActor
struct StoreTests {
    let engine = RecordingEngine()
    let store: DownloadStore

    init() {
        TestEnvironment.prepare()
        store = DownloadStore(engine: engine)
    }

    @Test("Birden çok satır ayrı indirme olur; en yeni başta, link olmayanlar atlanır")
    func addLinks() {
        store.add(links: "https://a.example/1.zip\nmerhaba\nhttps://a.example/2.pdf")
        #expect(store.items.map(\.fileName) == ["2.pdf", "1.zip"])
        #expect(engine.count { if case .start = $0 { true } else { false } } == 2)
        #expect(store.tab == .active)
    }

    @Test("Panel kapanınca Ayarlar'dan listeye dönülür ve satır seçimi bırakılır; Link ekle taslağı kalır")
    func settingsCloseWithPanel() {
        store.add(links: "https://a.example/1.zip")
        store.selection = store.items[0].id
        store.panelVisible = true
        store.route = .settings
        store.panelDidClose()
        #expect(store.route == .list)
        #expect(!store.panelVisible)
        #expect(store.selection == nil)
        store.route = .addLink
        store.panelDidClose()
        #expect(store.route == .addLink)
    }

    @Test("Link ekle'deki 'Ad' tek linkte kullanılır ve temizlenir")
    func saveAs() {
        store.add(links: "https://a.example/x", saveAs: "Yeni/Ad.pdf")
        #expect(store.items[0].fileName == "Yeni-Ad.pdf")
        #expect(store.items[0].preferredName == "Yeni-Ad.pdf")
        // İki linkte ad yok sayılır.
        store.add(links: "https://a.example/1\nhttps://a.example/2", saveAs: "Tek.pdf")
        #expect(!store.items.contains { $0.fileName == "Tek.pdf" && $0.url.hasSuffix("/1") })
    }

    @Test("Tarayıcının verdiği ad aria2'ye de verilir (Broadcom 'index.html' hatası)")
    func browserName() {
        var request = DownloadRequest(url: "https://download.example.com/?file=abc123", filename: "VMware-Fusion.dmg")
        request.fromBrowserDownload = true
        store.add([request])
        let item = store.items[0]
        #expect(item.fileName == "VMware-Fusion.dmg")
        #expect(item.preferredName == "VMware-Fusion.dmg")
        #expect(item.category == .app)
    }

    @Test("Videoda tarayıcının adı aria2 adı olmaz (yt-dlp kendi adını verir)")
    func videoNameNotForced() {
        store.add([DownloadRequest(url: "https://www.youtube.com/watch?v=1", filename: "watch")])
        #expect(store.items[0].preferredName == nil)
    }

    @Test("Aynı istek 10 sn içinde ikinci kez gelirse eklenmez")
    func duplicateRequest() {
        let request = DownloadRequest(url: "https://a.example/tekrar.zip")
        store.add([request])
        store.add([request])
        #expect(store.items.count == 1)
        // Farklı kalite ayrı bir istektir.
        store.add([DownloadRequest(url: "https://www.youtube.com/watch?v=1", quality: .p720),
                   DownloadRequest(url: "https://www.youtube.com/watch?v=1", quality: .audio)])
        #expect(store.items.count == 3)
    }

    @Test("Aynı klasörde aynı adlı ikinci dosya '(1)' alır")
    func uniqueNames() {
        store.add(links: "https://a.example/rapor.pdf")
        store.add(links: "https://b.example/rapor.pdf")
        store.add(links: "https://c.example/RAPOR.pdf")
        // Büyük/küçük harf farkı aynı dosya demek (APFS, NTFS): üçüncüsü "(2)" almalı.
        #expect(store.items.map(\.fileName) == ["RAPOR (2).pdf", "rapor (1).pdf", "rapor.pdf"])
        #expect(store.items[0].preferredName == "RAPOR (2).pdf")
    }

    @Test("Diskteki dosyanın adı da dolu sayılır")
    func freshNameChecksDisk() {
        let folder = TestEnvironment.scratch()
        FileManager.default.createFile(atPath: folder.appendingPathComponent("a (1).zip").path, contents: Data())
        #expect(store.freshName(for: "a.zip", in: folder) == "a (2).zip")
        #expect(store.freshName(for: "video", in: folder, keepExtension: false) == "video (1)")
        #expect(store.freshName(for: "film.mp4", in: folder, keepExtension: false) == "film (1)")
    }

    @Test("'Hemen başlat' kapalıyken duraklatılmış eklenir, motora gitmez")
    func startPaused() {
        store.add(links: "https://a.example/bekle.zip", startPaused: true)
        #expect(store.items[0].status == .paused)
        #expect(engine.calls.allSatisfy { if case .start = $0 { false } else { true } })
    }

    @Test("Hız sınırı motora iletilir")
    func speedLimit() {
        store.add(links: "https://a.example/s.zip", speedLimit: 512_000)
        let item = store.items[0]
        #expect(item.speedLimit == 512_000)
        store.setSpeedLimit(nil, for: item)
        #expect(engine.calls.last == .speedLimit(item.id, nil))
    }

    @Test("Duraklat / devam / hepsini duraklat / hatalıları yeniden dene")
    func pauseResume() {
        store.add(links: "https://a.example/1.zip\nhttps://a.example/2.zip")
        let first = store.items[0]
        store.togglePause(first)
        #expect(first.status == .paused)
        store.togglePause(first)
        #expect(first.status == .downloading)

        store.pauseAll()
        #expect(store.items.allSatisfy { $0.status == .paused })
        #expect(store.allActivePaused)
        store.resumeAll()
        #expect(store.items.allSatisfy { $0.status == .downloading })

        store.items[1].setStatus(.failed("x"))
        #expect(store.hasFailures)
        store.retryFailed()
        #expect(!store.hasFailures)

        // Tamamlanan duraklatılmaz.
        first.setStatus(.completed)
        let before = engine.calls.count
        store.togglePause(first)
        #expect(engine.calls.count == before)
    }

    /// QA Faz 4: eklentiden ya da sunucudan gelen ad indirme klasörünün dışını gösteremez; aynı ad ikinci kez
    /// gelince seçilen "(1)" adı da temizlenmiş addan türemeli.
    @Test("Yol aşımı: '../' ve '..\\' içeren adlar klasör dışına çıkamaz", arguments: [
        "../../kacak.txt", "..\\..\\AppData\\kacak.txt", "/etc/kacak.txt", "alt/../../kacak.txt", "..", "~/.zshrc",
    ])
    func traversalNames(name: String) {
        for index in 1...2 {
            store.add([DownloadRequest(url: "https://a.example/\(index)-\(UUID().uuidString)", filename: name)])
            let item = store.items[0]
            for candidate in [item.preferredName, item.fileName].compactMap({ $0 }) {
                let resolved = item.folder.appendingPathComponent(candidate).deletingLastPathComponent().resolvingSymlinksInPath()
                #expect(resolved.path == item.folder.resolvingSymlinksInPath().path, "\(candidate)")
                #expect(!candidate.contains("/") && !candidate.hasPrefix("."), "\(candidate)")
            }
        }
    }

    /// Adresten çıkarılan ad (magnet'in dn'i, yüzde kodlu "/") da klasör dışını gösteremez: ad yalnızca satırda kalmıyor,
    /// "Dosyasıyla sil" ve tamamlanma denetimleri dosya yolunu buradan kuruyor.
    @Test("Yol aşımı: adresten çıkan ad", arguments: [
        "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=..%2F..%2F.zshrc",
        "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=..",
        "https://a.example/indir/..%2F..%2F.zshrc",
        "https://a.example/indir/%2E%2E",
    ])
    func traversalFromAddress(url: String) {
        let item = DownloadItem(url: url, folder: TestEnvironment.scratch())
        let resolved = item.folder.appendingPathComponent(item.fileName).deletingLastPathComponent().resolvingSymlinksInPath()
        #expect(resolved.path == item.folder.resolvingSymlinksInPath().path, "\(item.fileName)")
        #expect(!item.fileName.contains("/") && !item.fileName.hasPrefix(".") && !item.fileName.isEmpty, "\(item.fileName)")
    }

    /// QA Faz 5: iki kopya aynı listeyi yükleyip birbirinin kaydını siliyordu. Başka bir kopya varsa yeni açılan çekilir;
    /// paketsiz geliştirme sürümü (testler, swift run) hiç denetlenmez.
    @Test("Tek kopya: başka kopya açıksa ona bırakılır")
    func singleInstance() {
        #expect(SingleInstance.otherCopy(bundleID: "a.b", me: 10, running: [(10, false)]) == nil)
        #expect(SingleInstance.otherCopy(bundleID: "a.b", me: 10, running: [(10, false), (7, false)]) == 7)
        #expect(SingleInstance.otherCopy(bundleID: "a.b", me: 10, running: [(10, false), (7, true)]) == nil)
        #expect(SingleInstance.otherCopy(bundleID: nil, me: 10, running: [(7, false)]) == nil)
        #expect(SingleInstance.otherCopy(bundleID: "", me: 10, running: [(7, false)]) == nil)
    }

    @Test("Yarım dosya temizliği klasörü ya da klasör dışını silmez")
    func cleanupNeverTouchesFolders() throws {
        let folder = TestEnvironment.scratch()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("alt"), withIntermediateDirectories: true)
        #expect(DownloadStore.isPlainFile(folder.appendingPathComponent("a.zip"), in: folder))
        #expect(!DownloadStore.isPlainFile(folder.appendingPathComponent(".."), in: folder))
        #expect(!DownloadStore.isPlainFile(folder.appendingPathComponent("alt"), in: folder))
        #expect(!DownloadStore.isPlainFile(folder.appendingPathComponent("x/../../b.zip"), in: folder))
        // Klasöre bir sembolik bağlantı üzerinden gelinse de (başka diske yönlendirilmiş İndirilenler) içindeki dosya.
        let link = TestEnvironment.scratch().appendingPathComponent("baglanti")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        #expect(DownloadStore.isPlainFile(link.appendingPathComponent("a.zip"), in: folder))
        #expect(DownloadStore.isPlainFile(folder.appendingPathComponent("a.zip"), in: link))
    }

    /// QA durum makinesi: geçersiz geçişler motora hiç gitmemeli.
    @Test("Toplu komutlar yalnızca uygun durumdakilere gider; bitmiş ve hatalı olana dokunulmaz")
    func bulkCommandsRespectStates() {
        store.add(links: "https://a.example/1.zip\nhttps://a.example/2.zip\nhttps://a.example/3.zip")
        let (done, failed, running) = (store.items[0], store.items[1], store.items[2])
        done.setStatus(.completed)
        failed.setStatus(.failed("x"))
        var mark = engine.calls.count
        func newCalls() -> [RecordingEngine.Call] {
            defer { mark = engine.calls.count }
            return Array(engine.calls.dropFirst(mark))
        }

        store.pauseAll()
        #expect(newCalls() == [.pause(running.id)])
        store.resumeAll()
        #expect(newCalls() == [.resume(running.id)])
        store.retryFailed()
        #expect(newCalls() == [.resume(failed.id)])
        #expect(done.status == .completed)
    }

    /// Listeden kaldırılmış (iptal edilmiş ya da silinip geri alma süresinde bekleyen) bir indirmenin eski satırına
    /// gelen tıklama onu motorda yeniden başlatmamalı: dosya listede görünmeden inmeye devam ederdi.
    @Test("Listede olmayan indirme duraklat/devam ile yeniden başlatılmaz")
    func staleRowDoesNotResurrect() {
        store.add(links: "https://a.example/1.zip\nhttps://a.example/2.zip")
        let cancelled = store.items[0]
        store.togglePause(cancelled)
        store.cancel(cancelled)
        let pending = store.items[0]
        store.delete(pending)
        let mark = engine.calls.count

        store.togglePause(cancelled)
        store.togglePause(pending)
        #expect(engine.calls.count == mark)
    }

    @Test("Sil → geri al: aynı yerine döner, inen indirme devam eder")
    func deleteUndo() {
        store.add(links: "https://a.example/1.zip\nhttps://a.example/2.zip\nhttps://a.example/3.zip")
        let middle = store.items[1]
        store.delete(middle)
        #expect(!store.items.contains { $0.id == middle.id })
        #expect(store.pendingDeletion?.item.id == middle.id)
        #expect(engine.calls.contains(.pause(middle.id)))

        store.undoDelete()
        #expect(store.items[1].id == middle.id)
        #expect(store.pendingDeletion == nil)
        #expect(engine.calls.last == .resume(middle.id))
        #expect(store.selection == middle.id)
    }

    @Test("Yeni bir silme öncekini hemen uygular (motordan da kalkar)")
    func deleteCommits() {
        store.add(links: "https://a.example/1.zip\nhttps://a.example/2.zip")
        let (a, b) = (store.items[0], store.items[1])
        store.delete(a)
        store.delete(b)
        #expect(engine.calls.contains(.cancel(a.id)))
        #expect(store.pendingDeletion?.item.id == b.id)
        store.commitPendingDeletion()
        #expect(store.items.isEmpty)
        #expect(engine.calls.contains(.cancel(b.id)))
    }

    @Test("Tamamlananı silmek dosyayı çöpe taşır")
    func deleteCompletedTrashes() throws {
        let folder = TestEnvironment.scratch()
        let file = folder.appendingPathComponent("bitti.txt")
        FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8))
        store.add(links: "https://a.example/bitti.txt")
        let item = store.items[0]
        item.setStatus(.completed)
        item.destination = file
        store.delete(item)
        #expect(FileManager.default.fileExists(atPath: file.path))
        store.commitPendingDeletion()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Tamamlananları temizle: listeden kalkar, dosyalar kalır")
    func clearCompleted() {
        store.add(links: "https://a.example/1.zip\nhttps://a.example/2.zip")
        store.items[0].setStatus(.completed)
        store.clearCompleted()
        #expect(store.items.count == 1)
        #expect(store.items[0].status != .completed)
    }

    @Test("Görünen liste: sekme, kategori, arama ve sıralama")
    func visibleItems() {
        store.add(links: "https://a.example/b-film.mp4\nhttps://cdn.site.example/a-rapor.pdf\nhttps://a.example/c-sarki.mp3\nhttps://a.example/inen.zip")
        let byName = Dictionary(uniqueKeysWithValues: store.items.map { ($0.fileName, $0) })
        for (name, size, day) in [("b-film.mp4", 300, 1.0), ("a-rapor.pdf", 100, 3.0), ("c-sarki.mp3", 200, 2.0)] {
            let item = byName[name]!
            item.setStatus(.completed)
            item.totalBytes = Int64(size)
            item.completedAt = Date(timeIntervalSince1970: day * 86_400)
        }
        store.tab = .active
        #expect(store.visibleItems.map(\.fileName) == ["inen.zip"])

        store.tab = .completed
        store.completedSort = .newest
        #expect(store.visibleItems.map(\.fileName) == ["a-rapor.pdf", "c-sarki.mp3", "b-film.mp4"])
        store.completedSort = .name
        #expect(store.visibleItems.map(\.fileName) == ["a-rapor.pdf", "b-film.mp4", "c-sarki.mp3"])
        store.completedSort = .size
        #expect(store.visibleItems.map(\.fileName) == ["b-film.mp4", "c-sarki.mp3", "a-rapor.pdf"])

        store.category = .music
        #expect(store.visibleItems.map(\.fileName) == ["c-sarki.mp3"])
        store.category = .all
        store.searchText = "site.example"
        #expect(store.visibleItems.map(\.fileName) == ["a-rapor.pdf"])
        store.searchText = "film"
        #expect(store.visibleItems.map(\.fileName) == ["b-film.mp4"])
    }

    /// QA Faz 7, KDDM-S-013: Türkçe sistemde "install" "INSTALL.TXT"yi bulmuyordu (Türkçe büyük/küçük harf: I ↔ ı),
    /// İngilizcede "istanbul" "İstanbul.pdf"yi bulmuyordu. Arama I, İ, ı ve i'yi aynı harf sayıyor.
    @Test("Arama noktalı/noktasız i'yi ayırmaz (Türkçe ve İngilizce dil ayarında)", arguments: ["tr_TR", "en_US"])
    func searchIgnoresDottedAndDotlessI(locale: String) {
        let locale = Locale(identifier: locale)
        func found(_ query: String) -> [String] {
            ["INSTALL.TXT", "İstanbul.pdf", "Ilık.mp3", "rapor.pdf"].filter { DownloadStore.matchesSearch($0, query, locale: locale) }
        }
        #expect(found("install") == ["INSTALL.TXT"])
        #expect(found("İNSTALL") == ["INSTALL.TXT"])
        #expect(found("istanbul") == ["İstanbul.pdf"])
        #expect(found("ISTANBUL") == ["İstanbul.pdf"])
        #expect(found("ılık") == ["Ilık.mp3"])
        #expect(found("ilik") == ["Ilık.mp3"])
        #expect(found("RAPOR") == ["rapor.pdf"])
        #expect(found("xyz").isEmpty)
    }

    @Test("Aynı adresten önceki indirme bulunur")
    func existing() {
        store.add(links: "https://a.example/var.zip")
        #expect(store.existingItem(for: "  https://a.example/var.zip ") != nil)
        #expect(store.existingItem(for: "https://a.example/yok.zip") == nil)
    }

    @Test("Dosya yerine inen HTML sayfası (giriş/hata sayfası) yakalanır")
    func webPageInsteadOfFile() {
        let folder = TestEnvironment.scratch()
        func item(_ name: String, _ content: String) -> DownloadItem {
            let file = folder.appendingPathComponent(name)
            FileManager.default.createFile(atPath: file.path, contents: Data(content.utf8))
            let item = DownloadItem(url: "https://a.example/\(name)", folder: folder, status: .completed)
            item.destination = file
            return item
        }
        #expect(DownloadStore.webPageInsteadOfFile(item("setup.zip", "  <!DOCTYPE html><html>Giriş yapın")) != nil)
        #expect(DownloadStore.webPageInsteadOfFile(item("rapor.pdf", "<html><body>404")) != nil)
        #expect(DownloadStore.webPageInsteadOfFile(item("gercek.zip", "PK\u{3}\u{4}...")) == nil)
        // Zaten sayfa olan adlara ve uzantısızlara dokunulmaz.
        #expect(DownloadStore.webPageInsteadOfFile(item("sayfa.html", "<html>")) == nil)
        #expect(DownloadStore.webPageInsteadOfFile(item("adsız", "<html>")) == nil)
        #expect(DownloadStore.webPageInsteadOfFile(item("bos.zip", "")) == nil)
    }

    @Test("Çoklu linkle eklenen sayfa dosya diye inerse yerine sayfadaki video indirilir; .html dosyası dosya kalır")
    func pageBecomesVideo() async throws {
        let folder = TestEnvironment.scratch()
        store.add(links: "https://haber.example/konusma\nhttps://haber.example/sayfa.html")
        let page = try #require(store.items.first { $0.url.hasSuffix("/konusma") })
        let html = try #require(store.items.first { $0.url.hasSuffix("/sayfa.html") })
        try await Task.sleep(for: .milliseconds(50))
        for (item, name) in [(page, "konusma"), (html, "sayfa.html")] {
            let file = folder.appendingPathComponent(name)
            FileManager.default.createFile(atPath: file.path, contents: Data("<!DOCTYPE html><html><video src=v.mp4>".utf8))
            item.destination = file
            item.status = .completed
        }
        try await Task.sleep(for: .milliseconds(150))
        let video = try #require(store.items.first { $0.url == "https://haber.example/konusma" })
        #expect(video.source == .video)
        #expect(video.id != page.id)
        #expect(store.items.count == 2)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("konusma").path))
        #expect(engine.calls.contains(.cancel(page.id)))
        #expect(engine.calls.contains(.start(video.id)))
        #expect(store.items.contains { $0.id == html.id && $0.status == .completed })
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("sayfa.html").path))
    }

    @Test("Aynı video başka adresle yeniden eklenirse ayrı kopya olarak ('Klip (1)') yeniden indirilir")
    func sameVideoTwice() async throws {
        let folder = TestEnvironment.scratch()
        let file = folder.appendingPathComponent("Klip.mp4")
        FileManager.default.createFile(atPath: file.path, contents: Data("video".utf8))
        store.add(links: "https://www.youtube.com/watch?v=abc\nhttps://youtu.be/abc")
        let first = try #require(store.items.first { $0.url.contains("watch") })
        let second = try #require(store.items.first { $0.url.contains("youtu.be") })
        try await Task.sleep(for: .milliseconds(50))
        first.fileName = "Klip.mp4"
        first.destination = file
        first.status = .completed
        try await Task.sleep(for: .milliseconds(50))
        // yt-dlp aynı adlı dosyayı bulup indirmeden bitirdi.
        second.fileName = "Klip.mp4"
        second.destination = file
        second.status = .completed
        try await Task.sleep(for: .milliseconds(100))
        #expect(first.status == .completed && first.destination == file)
        #expect(second.preferredName == "Klip (1)")
        #expect(second.fileName == "Klip (1).mp4")
        #expect(second.destination == nil)
        #expect(engine.calls.filter { $0 == .start(second.id) }.count == 2)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Kayıtlı liste açılışta yüklenir ve sıradakiler devam eder")
    func loadsArchive() {
        let archive = DownloadArchive(url: TestEnvironment.scratch().appendingPathComponent("downloads.json"))
        let queued = DownloadItem(url: "https://a.example/devam.zip", status: .downloading)
        let paused = DownloadItem(url: "https://a.example/bekle.zip", status: .paused)
        let done = DownloadItem(url: "https://a.example/bitti.zip", status: .completed)
        archive.write(archive.encode([queued, paused, done]))

        let engine = RecordingEngine()
        let store = DownloadStore(engine: engine, archive: archive)
        #expect(store.items.count == 3)
        #expect(engine.calls.contains(.start(queued.id)))
        #expect(!engine.calls.contains(.start(paused.id)))
        #expect(!engine.calls.contains(.start(done.id)))

        // Değişiklik diske yazılır.
        store.cancel(store.items[0])
        #expect(archive.load().count == 2)
    }

    /// QA SA-01: Liste dosyası yazılamayınca (disk dolu, başka bir sürecin kilidi, klasörün yerinde dosya) hata yutuluyor
    /// ama liste "kaydedildi" sayılıyordu; aynı liste bir daha yazılmıyor, son değişiklikler kayboluyordu.
    @Test("Liste yazılamazsa kaydedildi sayılmaz; yazılabilir olunca aynı liste yine kaydedilir")
    func failedSaveIsRetried() throws {
        let blocker = TestEnvironment.scratch().appendingPathComponent("KDDownloadManager")
        try Data().write(to: blocker) // Klasörün yerinde bir dosya: liste yazılamaz.
        let archive = DownloadArchive(url: blocker.appendingPathComponent("downloads.json"))
        let store = DownloadStore(engine: RecordingEngine(), archive: archive)
        store.add(links: "https://a.example/kayit.zip")
        store.save()
        #expect(archive.load().isEmpty)

        try FileManager.default.removeItem(at: blocker)
        store.save()
        #expect(archive.load().map(\.url) == ["https://a.example/kayit.zip"])
    }

    /// Profil ayarları eklentiyi göstermeyen (eklenti yok, okunamayan ya da başka düzende profil) ve az önce yazılmış
    /// sahte bir tarayıcı klasörü.
    private func browser(_ name: String, signal: [String]) throws -> BrowserExtension.Browser {
        let data = TestEnvironment.scratch(name).appendingPathComponent("User Data", isDirectory: true)
        let profile = data.appendingPathComponent("Default", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try Data(#"{"extensions":{"settings":{}}}"#.utf8).write(to: profile.appendingPathComponent("Preferences"))
        return BrowserExtension.Browser(name: name, appURL: URL(fileURLWithPath: "/Applications/\(name).app"),
                                        bundleID: "test.\(name)", extensionsPage: "chrome://extensions",
                                        dataFolder: data, signalNames: signal)
    }

    @Test("Eklentiden yeni sinyal geldiyse profil ayarlarında görünmese de 'bağlı' (Opera GX, Yandex…)")
    func signalProvesInstalled() async throws {
        store.extensionDidConnect("Opera GX Test")
        try await Task.sleep(for: .milliseconds(20))
        // Tarayıcı ayarlarını sinyalden sonra yeniden yazdı ve eklentiyi orada bulamıyoruz.
        let gx = try browser("Opera GX Test", signal: ["Opera GX Test"])
        #expect(BrowserExtension.installInfo(in: gx).state == .notInstalled)
        #expect(store.extensionStatus(for: gx, browsers: [gx]) == .connected)
        // Sinyal eskiyince yine profil ayarları geçerli.
        #expect(store.extensionStatus(for: gx, now: Date().addingTimeInterval(600), browsers: [gx]) == .notInstalled)
    }

    @Test("Aynı adı bildiren iki tarayıcıda (Chrome ve Chrome Beta) sinyal tek başına yetmez, profil ayarları karar verir")
    func sharedSignalNeedsProfile() async throws {
        store.extensionDidConnect("Chrome Test")
        try await Task.sleep(for: .milliseconds(20))
        let stable = try browser("Chrome Test", signal: ["Chrome Test"])
        let beta = try browser("Chrome Test Beta", signal: ["Chrome Test"])
        #expect(store.lastSignal(from: beta) != nil)
        #expect(store.extensionStatus(for: beta, browsers: [stable, beta]) == .notInstalled)
    }

    @Test("Adı bağlanan süreçten bulunan sinyal kesin: aynı adı bildiren sürümle (Chrome Beta) karışmaz")
    func verifiedSignal() throws {
        let stable = try browser("Kanal Test", signal: ["Kanal Test"])
        let beta = try browser("Kanal Test Beta", signal: ["Kanal Test"])
        store.extensionDidConnect("Kanal Test Beta", verified: true)
        #expect(store.extensionStatus(for: beta, browsers: [stable, beta]) == .connected)
        #expect(store.extensionStatus(for: stable, browsers: [stable, beta]) == .notInstalled)
    }

    @Test("Bağlanan sürecin tarayıcısı: listedekiler listedeki adla, listede olmayan Chromium tarayıcıları kendi adıyla")
    func browserFromProcess() throws {
        let root = TestEnvironment.scratch("peer-apps")
        func app(_ name: String, id: String) throws -> String {
            let contents = root.appendingPathComponent("\(name).app/Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            return root.appendingPathComponent("\(name).app").path
        }
        // Vivaldi kendini Chrome diye tanıtsa da isteği "Vivaldi Helper" gönderiyor.
        let vivaldi = try app("Vivaldi", id: "com.vivaldi.Vivaldi")
        #expect(BrowserExtension.browserName(processPath: vivaldi
            + "/Contents/Frameworks/Vivaldi Framework.framework/Versions/1/Helpers/Vivaldi Helper.app/Contents/MacOS/Vivaldi Helper") == "Vivaldi")
        let dia = try app("Dia", id: "test.dia")
        #expect(BrowserExtension.browserName(processPath: dia
            + "/Contents/Frameworks/Dia Framework.framework/Helpers/Dia Helper.app/Contents/MacOS/Dia Helper") == "Dia")
        // Tarayıcı olmayanlar sayılmaz (Xcode'un test aracı, paket dışındaki programlar).
        let tools = try app("Araç Test", id: "test.tools")
        #expect(BrowserExtension.browserName(processPath: tools + "/Contents/Developer/usr/bin/xctest") == nil)
        #expect(BrowserExtension.browserName(processPath: "/usr/bin/curl") == nil)
    }

    @Test("Listede olmayan bir tarayıcıdan sinyal geliyorsa 'eklenti kurulu değil' bandı çıkmaz")
    func noBannerWhenAnySignal() {
        store.extensionDidConnect("Dia Test")
        #expect(store.extensionProblem() == nil)
    }
}
