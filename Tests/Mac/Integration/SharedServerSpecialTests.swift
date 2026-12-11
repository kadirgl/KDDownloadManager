import Foundation
import Testing
@testable import KDDownloadManager

/// QA Faz 3: tabloya sığmayan, adım adım yürüyen senaryolar (ortak test sunucusu + gerçek aria2).
/// Windows'taki karşılıkları SharedServerSpecialTests.cs'te; ikisi de aynı sunucu adreslerini kullanır.
@Suite("Ortak test sunucusu: özel senaryolar (QA Faz 3)",
       .enabled(if: SharedServer.base != nil, "KD_TEST_SERVER yok"),
       .enabled(if: Executables.find("aria2c") != nil, "aria2c bulunamadı"),
       .timeLimit(.minutes(6)))
@MainActor
struct SharedServerSpecialTests {
    let store: DownloadStore
    let folder: URL

    init() {
        TestEnvironment.prepare()
        store = DownloadStore(engine: Aria2Engine())
        folder = SettingsKey.downloadFolderURL
    }

    private func unique(_ name: String) -> String {
        let url = URL(fileURLWithPath: name)
        return url.deletingPathExtension().lastPathComponent + "-" + UUID().uuidString.prefix(6) + "." + url.pathExtension
    }

    private func finished(_ item: DownloadItem, within seconds: Double) async -> Bool {
        await TestEnvironment.wait(timeout: seconds, poll: 0.2) { item.status == .completed || item.isFailed }
    }

    /// QA Faz 5: "drop-always" senaryosu her yanıtı kalanın yarısında kesiyordu; Windows'taki aria2 beklemeden
    /// yeniden istediği için kalan yarıya yarıya inip dosyayı bitirebiliyordu (10'da 1). Sunucu artık son baytı
    /// hiç göndermiyor; bu test sunucunun bu sözünü tutup tutmadığına bakar.
    @Test("Test sunucusu: /dropall dosyanın son baytını hiç göndermez")
    func dropAllNeverServesLastByte() async throws {
        let url = try #require(URL(string: SharedServer.resolve("{http}/dropall/kd-dropall-last.bin")))
        // Yarıya bölme tek başına son 1 baytlık isteği bütün olarak gönderiyordu.
        var request = URLRequest(url: url)
        request.setValue("bytes=2999999-2999999", forHTTPHeaderField: "Range")
        let body = try? await URLSession.shared.data(for: request).0
        #expect((body ?? Data()).isEmpty, "son bayt gönderildi: \(body?.count ?? -1) bayt")
    }

    /// Duraklatılmışken sunucudaki dosya değişti (yeni ETag). Devam edince ya yeni dosya baştan, bütün olarak
    /// iner ya da hata verir; eski ve yeni dosyanın karışımı "tamamlandı" sayılmamalı (sessiz bozulma).
    @Test("Devam ederken sunucudaki dosya değişti: karışık dosya tamamlandı sayılmaz")
    func contentChangedWhilePaused() async throws {
        let name = unique("kd-change.bin")
        let size = 16_000_000
        store.add(links: SharedServer.resolve("{http}/changing/\(name)?size=\(size)&rate=300000"))
        let item = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 30) { item.downloadedBytes > Int64(size / 4) })
        store.togglePause(item)
        #expect(await TestEnvironment.wait(timeout: 10) { item.status == .paused })
        _ = try await SharedServer.json("/_flip/\(name)")
        store.togglePause(item)
        #expect(await finished(item, within: 120))

        let file = folder.appendingPathComponent(name)
        let fileHash = try? SharedServer.hash(of: file)
        let newHash = try await SharedServer.expectedHash(size: size, seed: "1.1")
        let oldHash = try await SharedServer.expectedHash(size: size, seed: "1.0")
        let outcome = item.status == .completed
            ? (fileHash == newHash ? "new" : fileHash == oldHash ? "old" : "mixed") : "failed"
        SharedServer.record(["id": "content-changed-while-paused", "status": "\(item.status)", "outcome": outcome])
        // Açık hata (QA BUGS.md, KDDM-S-004): aria2 devam ederken ETag/Last-Modified denetlemiyor.
        withKnownIssue("Devamda sunucudaki dosyanın değiştiği anlaşılmıyor", isIntermittent: true) {
            #expect(outcome != "mixed", "Eski ve yeni içerik karıştı ama indirme tamamlandı sayıldı")
        }
        store.cancel(item)
    }

    /// Sunucu başlıkları ve 64 KiB'ı gönderip susuyor. İndirme sonsuza dek "iniyor · 0 B/sn" kalmamalı.
    @Test("Takılan sunucu: indirme sonsuza kadar 'iniyor' kalmaz")
    func stalledServer() async throws {
        let name = unique("kd-stall.bin")
        store.add(links: SharedServer.resolve("{http}/stall/\(name)?size=5000000"))
        let item = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 15) { item.downloadedBytes > 0 })
        let started = Date()
        let noticed = await TestEnvironment.wait(timeout: 150, poll: 0.5) { item.status != .downloading }
        SharedServer.record(["id": "stalled-server", "status": "\(item.status)",
                             "secondsUntilNoticed": Int(Date().timeIntervalSince(started))])
        #expect(noticed)
        #expect(item.status != .completed)
        store.cancel(item)
    }

    /// 10 GiB: boyut doğru görünür, iptal yarım dosyayı siler. Diskte kapladığı yer kaydedilir: APFS'te aria2'nin
    /// yarım dosyası birkaç saniyede ~4 GB yer tutuyor (seyrek değil; aria2/APFS davranışı, raporda gözlem).
    @Test("10 GiB dosya: boyut doğru, iptal temizliyor")
    func hugeFile() async throws {
        let name = unique("kd-huge.bin")
        store.add(links: SharedServer.resolve("{http}/huge/\(name)?rate=1000000"))
        let item = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 30) { item.totalBytes == 10 * 1_073_741_824 && item.downloadedBytes > 5_000_000 })
        let file = folder.appendingPathComponent(name)
        let allocated = try file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? 0
        SharedServer.record(["id": "huge-file", "total": item.totalBytes, "allocatedOnDisk": allocated])
        #expect(allocated <= Int(item.totalBytes))
        store.cancel(item)
        #expect(await TestEnvironment.wait(timeout: 10) {
            !FileManager.default.fileExists(atPath: file.path)
                && !FileManager.default.fileExists(atPath: file.path + ".aria2")
        })
    }

    /// İndirmeye özel 1 MiB/sn sınırı. Hedef ±%10; aria2 kararlı durumda sınırın ~%6-10 altında kalıyor
    /// (Mac'te 3 ölçüm: -10,0 / -10,3 / -10,4). Sınırın yok sayılması gibi gerçek bir bozulmayı yakalamak için
    /// test ±%15'te durur; ölçülen değer rapora yazılır.
    @Test("Hız sınırı uygulanıyor (hedef ±%10, test ±%15)")
    func speedLimitAccuracy() async throws {
        let name = unique("kd-limit.bin")
        let limit: Int64 = 1_048_576
        store.add(links: SharedServer.resolve("{http}/file/\(name)?size=80000000"), speedLimit: limit)
        let item = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 15) { item.downloadedBytes > 0 })
        // İlerleme yarım saniyede bir okunuyor; ölçüm penceresi uzun tutulur ki örnekleme hatası %3'ün altında kalsın.
        try await Task.sleep(for: .seconds(5))
        let (startBytes, startTime) = (item.downloadedBytes, Date())
        try await Task.sleep(for: .seconds(20))
        let rate = Double(item.downloadedBytes - startBytes) / Date().timeIntervalSince(startTime)
        SharedServer.record(["id": "speed-limit", "limit": limit, "measured": Int(rate)])
        // Sınırın üstü uygulamanın hatası; altı yüklü bir test makinesinden de olabilir (QA Faz 5: iki tam koşu aynı
        // sunucuyu paylaşırken %83), bu yüzden alt pay daha geniş.
        #expect(rate <= Double(limit) * 1.15 && rate >= Double(limit) * 0.70, "Ölçülen \(Int(rate)) B/sn, sınır \(limit)")
        store.cancel(item)
    }

    /// Klasörde aynı adlı dosya var: eskisi bozulmaz, yenisi başka adla iner.
    @Test("Aynı adlı dosya varsa eskisinin üzerine yazılmaz")
    func nameConflict() async throws {
        let name = unique("kd-conflict.bin")
        let old = folder.appendingPathComponent(name)
        try Data("eski dosya".utf8).write(to: old)
        store.add(links: SharedServer.resolve("{http}/file/\(name)?seed=21"))
        let item = try #require(store.items.first)
        #expect(await finished(item, within: 60))
        #expect(item.status == .completed)
        #expect(try Data(contentsOf: old) == Data("eski dosya".utf8))
        let destination = try #require(item.destination)
        SharedServer.record(["id": "name-conflict", "status": "\(item.status)", "file": destination.lastPathComponent])
        #expect(destination.lastPathComponent != name)
        let expected = try await SharedServer.expectedHash(size: 3_000_000, seed: "21")
        #expect(try SharedServer.hash(of: destination) == expected)
        store.cancel(item)
    }

    /// İndirme sürerken kullanıcı yarım dosyayı sildi. Dosya diskte yokken "tamamlandı" denmemeli.
    @Test("Yarım dosya silinirse 'tamamlandı' diye yok bir dosya gösterilmez")
    func partialFileDeleted() async throws {
        let name = unique("kd-deleted.bin")
        store.add(links: SharedServer.resolve("{http}/file/\(name)?size=8000000&rate=400000"))
        let item = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 20) { item.downloadedBytes > 1_000_000 })
        let file = folder.appendingPathComponent(name)
        try FileManager.default.removeItem(at: file)
        _ = await finished(item, within: 90)
        let exists = item.destination.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        SharedServer.record(["id": "partial-deleted", "status": "\(item.status)", "fileExists": exists])
        #expect(item.status != .completed || exists, "Tamamlandı deniyor ama dosya yok")
        store.cancel(item)
    }

    /// Disk doldu: KD_TEST_FULL_VOLUME küçük bir birimin yolu (örn. 20 MB'lık bir disk imajı). İndirme anlaşılır bir
    /// "Diskte yer kalmadı" hatasıyla düşmeli, sonsuza dek yeniden denememeli.
    @Test("Disk dolu: anlaşılır hata",
          .enabled(if: !(ProcessInfo.processInfo.environment["KD_TEST_FULL_VOLUME"] ?? "").isEmpty))
    func diskFull() async throws {
        let volume = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KD_TEST_FULL_VOLUME"]!)
        // Yol bir birimin kökü olmalı; yanlış yol verilince 50 MB çalışma klasörüne inmesin.
        let isVolume = try volume.resourceValues(forKeys: [.isVolumeKey]).isVolume == true
        try #require(isVolume, "KD_TEST_FULL_VOLUME bir birim değil: \(volume.path)")
        let name = unique("kd-full.bin")
        var request = DownloadRequest(url: SharedServer.resolve("{http}/file/\(name)?size=50000000"), filename: name)
        request.savePath = volume.appendingPathComponent(name).path
        store.add([request])
        let item = try #require(store.items.first)
        let started = Date()
        #expect(await finished(item, within: 120))
        var message = ""
        if case .failed(let text) = item.status { message = text }
        SharedServer.record(["id": "disk-full", "status": "\(item.status)", "message": message,
                             "seconds": Int(Date().timeIntervalSince(started))])
        #expect(message.hasPrefix("Diskte yer kalmadı"), "\(item.status)")
        store.cancel(item)
        #expect(await TestEnvironment.wait(timeout: 10) {
            !FileManager.default.fileExists(atPath: volume.appendingPathComponent(name).path)
        })
    }

    /// "Farklı kaydet" ile seçilen klasör yazılamıyor. Mac seçimi yok sayıp indirme klasörüne kaydediyor
    /// (DownloadStore.browserSaveLocation); Windows anlaşılır bir hatayla düşüyor (PARITY.md). Dosya kaybolmamalı.
    @Test("Yazılamayan klasör: dosya kaybolmaz (indirme klasörüne iner)")
    func unwritableFolder() async throws {
        let locked = TestEnvironment.scratch()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        var request = DownloadRequest(url: SharedServer.resolve("{http}/file/kd-locked.bin"), filename: "kd-locked.bin")
        request.savePath = locked.appendingPathComponent("kd-locked.bin").path
        store.add([request])
        let item = try #require(store.items.first)
        #expect(await finished(item, within: 60))
        SharedServer.record(["id": "unwritable-folder", "status": "\(item.status)",
                             "destination": item.destination?.path ?? ""])
        #expect(item.status == .completed)
        #expect(item.destination?.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(item.destination.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        store.cancel(item)
    }
}

/// QA Faz 5: eşzamanlılık ve stres (ortak test sunucusu + gerçek aria2).
@Suite("Ortak test sunucusu: stres (QA Faz 5)",
       .enabled(if: SharedServer.base != nil, "KD_TEST_SERVER yok"),
       .enabled(if: Executables.find("aria2c") != nil, "aria2c bulunamadı"),
       .timeLimit(.minutes(6)))
@MainActor
struct SharedServerStressTests {
    let store: DownloadStore
    let folder: URL

    init() {
        TestEnvironment.prepare()
        store = DownloadStore(engine: Aria2Engine())
        folder = SettingsKey.downloadFolderURL
    }

    /// 50 link tek seferde: hepsi biter, her dosya kendi içeriğini taşır (karışma yok), aynı anda inen sayısı
    /// ayardaki sınırı (3) aşmaz.
    @Test("50 eşzamanlı indirme: hepsi doğru, sınır aşılmıyor")
    func fiftyDownloads() async throws {
        let run = UUID().uuidString.prefix(6)
        let size = 1_000_000
        let links = (0..<50).map { "{http}/file/kd-many-\(run)-\($0).bin?size=\(size)&seed=m\($0)&rate=600000" }
        store.add(links: links.map(SharedServer.resolve).joined(separator: "\n"))
        #expect(store.items.count == 50)
        var mostAtOnce = 0
        let started = Date()
        let done = await TestEnvironment.wait(timeout: 240, poll: 0.1) {
            mostAtOnce = max(mostAtOnce, store.items.count { $0.status == .downloading })
            return store.items.allSatisfy { $0.status == .completed || $0.isFailed }
        }
        let failed = store.items.filter(\.isFailed).map { "\($0.fileName): \($0.status)" }
        var wrong: [String] = []
        for index in 0..<50 {
            let file = folder.appendingPathComponent("kd-many-\(run)-\(index).bin")
            let expected = try await SharedServer.expectedHash(size: size, seed: "m\(index)")
            if (try? SharedServer.hash(of: file)) != expected { wrong.append(file.lastPathComponent) }
        }
        SharedServer.record(["id": "fifty-downloads", "seconds": Int(Date().timeIntervalSince(started)),
                             "mostAtOnce": mostAtOnce, "failed": failed.count, "wrongHash": wrong.count])
        #expect(done)
        #expect(failed.isEmpty, "\(failed.prefix(5))")
        #expect(wrong.isEmpty, "\(wrong.prefix(5))")
        #expect(mostAtOnce <= SettingsKey.defaultMaxConcurrent, "aynı anda \(mostAtOnce) indirme")
        #expect(Set(store.items.map(\.fileName)).count == 50)
    }

    /// Duraklat/devam düğmesine art arda 20 kez basıldı (çift sayı: sonunda iniyor). Dosya bozulmadan biter.
    /// Sonra 21 kez (tek sayı): duraklatılmış kalır ve arkada inmeye devam etmez.
    @Test("Duraklat/devam'a hızlıca 20 ve 21 kez basmak")
    func rapidPauseResume() async throws {
        let run = UUID().uuidString.prefix(6)
        let size = 12_000_000
        store.add(links: SharedServer.resolve("{http}/file/kd-toggle-\(run).bin?size=\(size)&seed=t&rate=1500000"))
        let item = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 20) { item.downloadedBytes > 500_000 })
        for _ in 0..<20 {
            store.togglePause(item)
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(await TestEnvironment.wait(timeout: 90) { item.status == .completed || item.isFailed })
        let file = folder.appendingPathComponent("kd-toggle-\(run).bin")
        let expected = try await SharedServer.expectedHash(size: size, seed: "t")
        let even = item.status == .completed && (try? SharedServer.hash(of: file)) == expected
        #expect(item.status == .completed, "\(item.status)")
        #expect(even, "dosya bozuk ya da eksik")

        let name2 = "kd-toggle-odd-\(run).bin"
        store.add(links: SharedServer.resolve("{http}/file/\(name2)?size=\(size)&seed=u&rate=1500000"))
        let second = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 20) { second.downloadedBytes > 500_000 })
        for _ in 0..<21 {
            store.togglePause(second)
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(await TestEnvironment.wait(timeout: 10) { second.status == .paused }, "\(second.status)")
        let partial = folder.appendingPathComponent(name2)
        try await Task.sleep(for: .seconds(1))
        let sizeThen = (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int) ?? 0
        let bytesThen = second.downloadedBytes
        try await Task.sleep(for: .seconds(4))
        let grew = second.downloadedBytes != bytesThen
            || (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int) ?? 0 != sizeThen
        SharedServer.record(["id": "rapid-pause-resume", "evenOK": even, "oddStatus": "\(second.status)",
                             "oddKeptDownloading": grew])
        #expect(second.status == .paused)
        #expect(!grew, "duraklatılmış görünen indirme arkada sürüyor")
        store.togglePause(second)
        #expect(await TestEnvironment.wait(timeout: 60) { second.status == .completed || second.isFailed })
        #expect((try? SharedServer.hash(of: partial)) == (try await SharedServer.expectedHash(size: size, seed: "u")))
    }
    /// KDDM-S-016: Basışlar arasında hiç beklemeden. aria2 önceki komut işlenirken gelen duraklatma/devamı
    /// reddediyor ("cannot be paused/unpaused now"); indirme "sırada"da takılı kalıyordu (8 denemede 5–6'sı; CI'da
    /// 30 ms aralıkla bile). Her turda: çift sayı → tamamlanır ve dosya doğru; tek sayı → gerçekten durur.
    @Test("Duraklat/devam'a beklemeden art arda basmak (KDDM-S-016)", arguments: 0..<4)
    func burstPauseResume(round: Int) async throws {
        let run = UUID().uuidString.prefix(6)
        let size = 12_000_000
        let name = "kd-burst-\(run).bin"
        store.add(links: SharedServer.resolve("{http}/file/\(name)?size=\(size)&seed=b\(round)&rate=1500000"))
        let item = try #require(store.items.first)
        #expect(await TestEnvironment.wait(timeout: 20) { item.downloadedBytes > 500_000 })

        // Tek sayı: duraklatılmış kalır ve aria2 gerçekten durur.
        for _ in 0..<21 { store.togglePause(item) }
        #expect(item.status == .paused)
        try await Task.sleep(for: .seconds(2))
        let bytesThen = item.downloadedBytes
        try await Task.sleep(for: .seconds(3))
        #expect(item.status == .paused, "\(item.status)")
        #expect(item.downloadedBytes == bytesThen, "duraklatılmış görünen indirme arkada sürüyor")

        // 21 kez daha (toplam 42, çift): sonunda iner, takılı kalmaz, dosya doğru.
        for _ in 0..<21 { store.togglePause(item) }
        let done = await TestEnvironment.wait(timeout: 60) { item.status == .completed || item.isFailed }
        #expect(done, "\(item.status), \(item.downloadedBytes) bayt")
        #expect(item.status == .completed, "\(item.status)")
        let file = folder.appendingPathComponent(name)
        #expect((try? SharedServer.hash(of: file)) == (try await SharedServer.expectedHash(size: size, seed: "b\(round)")))
    }
}
