import XCTest

/// En kritik üç akış arayüzden: indirme başlatma, duraklat/devam, iptal (Windows'taki Tests/WindowsUI ile aynı).
/// Her test uygulamanın yeni, boş bir kopyasını açar; düğmeler dile bağlı olmayan kimliklerle bulunur (AddLink,
/// AddLinkUrl, AddLinkDownload, RowToggle, RowDelete, RowPercent, Undo). Dosyalar ortak test sunucusundan iner;
/// içerik SHA-256 ile denetlenir.
@MainActor
final class FlowTests: XCTestCase {
    private var session: AppSession!

    override func setUp() async throws {
        continueAfterFailure = false
        // "-[FlowTests testCancelFromRow]" → "testCancelFromRow" (betiğin açtığı klasörün adı).
        let test = name.split(separator: " ").last.map { String($0.dropLast()) } ?? name
        session = try AppSession(test: test)
    }

    override func tearDown() async throws {
        session?.close()
    }

    func testStartDownloadFromAddLink() throws {
        let size = 6_000_000
        let name = "ui-start-\(UUID().uuidString.prefix(8)).bin"
        session.addLink(AppSession.url("/file/\(name)?size=\(size)&seed=ui-start"))

        session.expect(session.isComplete(name, size: size), 60, "dosyanın tamamlanması")
        XCTAssertEqual(try AppSession.hash(session.file(name)), try AppSession.expectedHash(size: size, seed: "ui-start"))
        // Biten indirmenin satırında duraklat/devam düğmesi olmaz.
        session.expect(!session.button("RowToggle").exists, 15, "duraklat düğmesinin kalkması")
    }

    func testPauseAndResumeFromRow() throws {
        let size = 4_000_000
        let name = "ui-pause-\(UUID().uuidString.prefix(8)).bin"
        // Saniyede 250 KB: ~16 sn; duraklatmaya zaman kalır.
        session.addLink(AppSession.url("/slow/\(name)?size=\(size)&seed=ui-pause&rate=250000"))

        let toggle = session.button("RowToggle")
        session.expect(toggle.exists && toggle.label == "Duraklat" && (1..<60).contains(session.percent), 30, "indirmenin başlaması")
        toggle.click()
        session.expect(session.button("RowToggle").label == "Devam et", 15, "duraklatılmış görünmesi")

        // Duraklatılmışken ilerleme durur ve sunucuya yeni istek gitmez.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let (percent, requests) = (session.percent, try AppSession.requestCount(name))
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        XCTAssertEqual(session.percent, percent)
        XCTAssertEqual(try AppSession.requestCount(name), requests)
        XCTAssertLessThan(percent, 100)

        session.button("RowToggle").click()
        session.expect(session.isComplete(name, size: size), 60, "dosyanın tamamlanması")
        // Kaldığı yerden sürdü ve parçalar doğru yere yazıldı.
        XCTAssertEqual(try AppSession.hash(session.file(name)), try AppSession.expectedHash(size: size, seed: "ui-pause"))
    }

    func testCancelFromRow() throws {
        let size = 4_000_000
        let name = "ui-cancel-\(UUID().uuidString.prefix(8)).bin"
        session.addLink(AppSession.url("/slow/\(name)?size=\(size)&seed=ui-cancel&rate=150000"))

        session.expect((1..<60).contains(session.percent) && !session.leftovers(name).isEmpty, 30, "indirmenin başlaması")
        // "İndirmeyi sil" satır seçiliyken (ya da fare üzerindeyken) görünür: kullanıcı gibi satırın adına tıklanır.
        session.app.staticTexts[name].firstMatch.click()
        let delete = session.button("RowDelete")
        session.expect(delete.exists, 10, "İndirmeyi sil düğmesi")
        delete.click()
        session.expect(session.button("Undo").exists, 10, "Geri al düğmesi")
        session.expect(!session.button("RowToggle").exists, 10, "satırın listeden kalkması")

        // Geri alma süresi bitince yarım dosya ve aria2'nin kontrol dosyası silinir, sunucuya istek gitmez.
        session.expect(session.leftovers(name).isEmpty, 20, "yarım dosyanın silinmesi")
        let requests = try AppSession.requestCount(name)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(try AppSession.requestCount(name), requests)
        session.expect(!session.button("Undo").exists, 10, "Geri al düğmesinin kalkması")
    }
}
