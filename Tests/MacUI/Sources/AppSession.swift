import AppKit
import CryptoKit
import XCTest

/// Ortam: KD_UI_APP (scripts/ui-test-app.sh'nin hazırladığı Debug kopya), KD_TEST_SERVER (Tests/Server) ve KD_UI_ROOT.
/// xcodebuild'e TEST_RUNNER_ önekiyle verilir (scripts/mac-ui-test.sh).
///
/// KD_UI_ROOT: test çalıştırıcısı korumalı alanda (sandbox) çalışıyor; kendi geçici klasörü kendi kabında ve macOS
/// uygulamanın başka bir uygulamanın kabına yazmasına izin vermiyor. Çalıştırıcı her yeri okuyabiliyor ama
/// yazamıyor. Bu yüzden betik her test için `<kök>/<testAdı>/{dl,support}` klasörlerini önceden açıyor ve sonunda
/// siliyor.
enum UIEnv {
    static var app: String? { value("KD_UI_APP") }
    static var root: String? { value("KD_UI_ROOT") }
    static var server: String? { value("KD_TEST_SERVER").map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 } }

    private static func value(_ key: String) -> String? {
        guard let value = ProcessInfo.processInfo.environment[key], !value.isEmpty else { return nil }
        return value
    }
}

/// Uygulamanın bir kopyası: kendi ayar klasörü, listesi, indirme klasörü, köprü portu ve paket kimliğiyle (kurulu
/// uygulamaya ve gerçek listeye dokunulmaz). Arayüz Türkçe; panel açık başlar. Klasörleri betik açıp siler.
@MainActor
final class AppSession {
    let app: XCUIApplication
    let root: URL
    let downloads: URL

    init(test: String) throws {
        guard let path = UIEnv.app, let base = UIEnv.root else {
            throw XCTSkip("KD_UI_APP / KD_UI_ROOT yok: scripts/mac-ui-test.sh ile çalıştırın")
        }
        guard UIEnv.server != nil else { throw XCTSkip("KD_TEST_SERVER yok (Tests/Server/kdtest_server.py)") }
        root = URL(fileURLWithPath: base).appendingPathComponent(test, isDirectory: true)
        downloads = root.appendingPathComponent("dl", isDirectory: true)
        guard FileManager.default.fileExists(atPath: downloads.path) else {
            throw XCTSkip("\(downloads.path) yok: betik her test için klasör açar (scripts/mac-ui-test.sh)")
        }

        app = XCUIApplication(url: URL(fileURLWithPath: path))
        app.launchEnvironment = [
            "KD_SUPPORT_DIR": root.appendingPathComponent("support").path,
            "KD_ARCHIVE": root.appendingPathComponent("downloads.json").path,
            "KD_BRIDGE_PORT": "47697",
            // Güncelleme denetimi GitHub'a değil test sunucusuna gider (404: güncelleme yok).
            "KD_UPDATE_API": Self.url("/status/404/latest"),
            "KD_OPEN_PANEL": "1",
            "KD_UI_TEST": "1",
        ]
        // Ayarlar (UserDefaults argüman alanı): ilk açılış işleri (oturum açılışı, karşılama) ve kurulum ekranı yok.
        app.launchArguments = [
            "-downloadFolder", downloads.path,
            "-importedDevelopmentSettings", "YES",
            "-launchAtLoginPending", "NO",
            "-welcomePending", "NO",
            "-onboardingSkipped", "YES",
            "-AppleLanguages", "(tr)",
        ]
        app.launch()
    }

    func close() {
        app.terminate()
    }

    // MARK: Öğeler

    func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }

    var percent: Int {
        let element = app.staticTexts["RowPercent"].firstMatch
        guard element.exists else { return -1 }
        let text = element.label.isEmpty ? (element.value as? String ?? "") : element.label
        return Int(text.filter(\.isNumber)) ?? -1
    }

    /// "Link ekle" ekranına adresi yapıştırır ve "İndir"e basar (düğme bağlantı denetlenince etkinleşir).
    ///
    /// Yazmak (typeText) yerine yapıştırma: XCUITest tuşları etkin klavye düzenine göre üretiyor ve Türkçe-PC
    /// düzeninde "i" harfi düşüyor ("ui-cancel" → "u-cancel"). Test kopyası kullanıcının panosu yerine ayrı adlı bir
    /// panoyu okuyor (AddLinkView.pasteboard), kullanıcının panosuna dokunulmuyor.
    func addLink(_ url: String, file: StaticString = #filePath, line: UInt = #line) {
        let board = NSPasteboard(name: NSPasteboard.Name("com.kadirgul.KDDownloadManager.uitest"))
        board.clearContents()
        board.setString(url, forType: .string)
        let add = button("AddLink")
        XCTAssertTrue(add.waitForExistence(timeout: 15), "Link ekle düğmesi", file: file, line: line)
        add.click()
        let paste = button("AddLinkPaste")
        XCTAssertTrue(paste.waitForExistence(timeout: 10), "Link ekle ekranı", file: file, line: line)
        paste.click()
        let editor = app.textViews["AddLinkUrl"].firstMatch
        expect((editor.value as? String)?.contains(url) == true, 10, "linkin yapıştırılması", file: file, line: line)
        let download = button("AddLinkDownload")
        expect(download.exists && download.isEnabled, 20, "etkin İndir düğmesi", file: file, line: line)
        download.click()
    }

    // MARK: Bekleme

    func expect(_ condition: @autoclosure () -> Bool, _ seconds: TimeInterval, _ what: String,
                file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("\(Int(seconds)) sn içinde olmadı: \(what) | Ekranda: \(describe())", file: file, line: line)
    }

    /// Görünen düğmeler ve metinler ("[kimlik] etiket"), hata mesajı için.
    func describe() -> String {
        var parts: [String] = []
        for element in app.buttons.allElementsBoundByIndex.prefix(40) + app.staticTexts.allElementsBoundByIndex.prefix(40) {
            let id = element.identifier
            parts.append((id.isEmpty ? "" : "[\(id)] ") + element.label)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Dosyalar ve sunucu

    func file(_ name: String) -> URL { downloads.appendingPathComponent(name) }

    func isComplete(_ name: String, size: Int) -> Bool {
        let path = file(name).path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return !FileManager.default.fileExists(atPath: path + ".aria2") && (attributes?[.size] as? Int) == size
    }

    func leftovers(_ name: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: downloads.path)) ?? []).filter { $0.hasPrefix(name) }
    }

    nonisolated static func url(_ path: String) -> String { (UIEnv.server ?? "") + path }

    static func get(_ path: String) throws -> Data {
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<Data, Error> = .failure(URLError(.timedOut))
        URLSession.shared.dataTask(with: URL(string: url(path))!) { data, _, error in
            result = data.map { .success($0) } ?? .failure(error ?? URLError(.badServerResponse))
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 30)
        return try result.get()
    }

    static func expectedHash(size: Int, seed: String) throws -> String {
        let json = try JSONSerialization.jsonObject(with: get("/_sha?size=\(size)&seed=\(seed)")) as? [String: Any]
        return json?["sha256"] as? String ?? ""
    }

    static func hash(_ file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }

    /// Sunucunun gördüğü, yolu `part` içeren istek sayısı.
    static func requestCount(_ part: String) throws -> Int {
        let list = try JSONSerialization.jsonObject(with: get("/_requests")) as? [[String: Any]] ?? []
        return list.filter { ($0["path"] as? String)?.contains(part) == true }.count
    }
}
