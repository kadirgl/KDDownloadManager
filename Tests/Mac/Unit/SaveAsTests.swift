import Foundation
import Testing
@testable import KDDownloadManager

/// Chrome'da "İndirmeden önce her dosyanın nereye kaydedileceğini sor" açıkken kullanıcı "Farklı kaydet"
/// penceresinde yer seçiyor; eklenti o yolu (savePath) gönderiyor, dosya tam oraya inmeli.
@Suite("Farklı kaydet (seçilen yer)")
@MainActor
struct SaveAsTests {
    let engine = RecordingEngine()
    let store: DownloadStore

    init() {
        TestEnvironment.prepare()
        store = DownloadStore(engine: engine)
    }

    private func request(_ savePath: String, url: String = "https://handbrake.fr/rotation.php?file=HandBrake-1.11.2.dmg") -> DownloadRequest {
        var request = DownloadRequest(url: url, filename: "HandBrake-1.11.2.dmg")
        request.fromBrowserDownload = true
        request.savePath = savePath
        return request
    }

    @Test("Seçilen klasöre ve seçilen adla iner")
    func downloadsToChosenPlace() {
        let folder = TestEnvironment.scratch()
        store.add([request(folder.appendingPathComponent("Kurulumlar HandBrake.dmg").path)])
        let item = store.items[0]
        #expect(item.folder.standardizedFileURL == folder.standardizedFileURL)
        #expect(item.fileName == "Kurulumlar HandBrake.dmg")
        #expect(item.preferredName == "Kurulumlar HandBrake.dmg")
    }

    @Test("Pencerede 'Değiştir' onaylandıysa eski dosya Çöp Sepeti'ne gider, ad değişmez")
    func replacesExistingFile() throws {
        let folder = TestEnvironment.scratch()
        let target = folder.appendingPathComponent("HandBrake.dmg")
        FileManager.default.createFile(atPath: target.path, contents: Data("eski".utf8))
        // Listede aynı yere daha önce inmiş (tamamlanmış) bir kayıt da var.
        let old = DownloadItem(url: "https://handbrake.fr/old", fileName: "HandBrake.dmg", folder: folder, status: .completed)
        store.items.append(old)

        store.add([request(target.path)])
        #expect(store.items[0].fileName == "HandBrake.dmg")
        #expect(!FileManager.default.fileExists(atPath: target.path), "eski dosya yerinde kalmamalı")
        let trash = AppFolders.support.appendingPathComponent("Trash")
        let trashed = try FileManager.default.contentsOfDirectory(atPath: trash.path).filter { $0.hasSuffix("HandBrake.dmg") }
        #expect(!trashed.isEmpty, "eski dosya (gerçek değil, testin) Çöp Sepeti'ne taşınmalı")
    }

    @Test("Aynı dosyaya hâlâ inen bir indirme varsa üzerine yazılmaz, yeni ad alır")
    func keepsRunningDownload() {
        let folder = TestEnvironment.scratch()
        let target = folder.appendingPathComponent("A.zip")
        FileManager.default.createFile(atPath: target.path, contents: Data("yarım".utf8))
        let running = DownloadItem(url: "https://a.example/A.zip", fileName: "A.zip", folder: folder, status: .downloading)
        store.items.append(running)

        store.add([request(target.path, url: "https://b.example/A.zip")])
        #expect(store.items[0].fileName == "A (1).zip")
        #expect(FileManager.default.fileExists(atPath: target.path), "inen dosyaya dokunulmamalı")
    }

    @Test("Geçersiz yol: uygulamanın kendi klasörüne iner", arguments: [
        "Downloads/göreli.dmg", "/yok/böyle/bir/klasör/a.dmg", "", "/",
    ])
    func invalidPathFallsBack(path: String) {
        store.add([request(path)])
        #expect(store.items[0].folder.standardizedFileURL == SettingsKey.downloadFolderURL.standardizedFileURL)
    }

    @Test("Seçilen şey bir klasörse yok sayılır")
    func folderIsNotAFile() {
        let folder = TestEnvironment.scratch()
        #expect(DownloadStore.browserSaveLocation(folder.path) == nil)
        #expect(DownloadStore.browserSaveLocation(folder.appendingPathComponent("x.zip").path)?.name == "x.zip")
    }

    @Test("Eklentinin gönderdiği alan okunuyor")
    func decodesSavePath() throws {
        let json = #"{"url":"https://a/b.dmg","savePath":"/Users/kadir/Desktop/b.dmg","fromBrowserDownload":true}"#
        let decoded = try JSONDecoder().decode(DownloadRequest.self, from: Data(json.utf8))
        #expect(decoded.savePath == "/Users/kadir/Desktop/b.dmg")
    }
}
