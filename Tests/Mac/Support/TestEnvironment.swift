import Foundation
import Testing
@testable import KDDownloadManager

/// Testler gerçek listeye, ayarlara, indirme klasörüne ve uygulama klasörüne dokunmasın diye her şey
/// geçici bir klasöre yönlendirilir. Ortam değişkenleri uygulama kodu ilk okumadan önce ayarlanmalı;
/// bu yüzden her test `TestEnvironment.prepare()` ile başlar (yalnızca ilk çağrı iş yapar).
enum TestEnvironment {
    /// Bu test çalıştırmasının kök klasörü. `scripts/test.sh` kendi klasörünü (KD_TEST_ROOT) bitince siler;
    /// doğrudan `swift test` ile çalışınca geçici klasördeki kök süreç biterken siliniyor.
    static let root: URL = {
        // Boş değer verilmemiş sayılır: URL(fileURLWithPath: "") çalışma klasörü olur, testler deponun köküne yazardı.
        if let given = ProcessInfo.processInfo.environment["KD_TEST_ROOT"].flatMap({ $0.isEmpty ? nil : URL(fileURLWithPath: $0) }) {
            try? FileManager.default.createDirectory(at: given, withIntermediateDirectories: true)
            return given
        }
        // Önceden silinmeden kalanlar (çöken ya da yarıda kesilen çalıştırmalar) temizlenir. QA Faz 8: 1 günde
        // 60 klasör, 5,3 GB birikmişti (KDDM-S-015).
        sweepStale(in: FileManager.default.temporaryDirectory)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("\(rootPrefix)\(getpid())")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        atexit { try? FileManager.default.removeItem(at: TestEnvironment.root) }
        return base
    }()

    static let rootPrefix = "KDDownloadManagerTests-"

    /// `parent` içindeki, süreci artık çalışmayan test köklerini siler.
    static func sweepStale(in parent: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(rootPrefix) {
            guard let pid = Int32(name.dropFirst(rootPrefix.count)), pid != getpid() else { continue }
            // ESRCH: böyle bir süreç yok. (EPERM: başka kullanıcının süreci, yaşıyor.)
            if kill(pid, 0) != 0 && errno == ESRCH {
                try? FileManager.default.removeItem(at: parent.appendingPathComponent(name))
            }
        }
    }

    /// Köprü testlerinin portu; kurulu uygulamanın 47615'iyle çakışmaz.
    static let bridgePort: UInt16 = 47_690

    private static let once: Void = {
        setenv("KD_SUPPORT_DIR", root.appendingPathComponent("Support").path, 1)
        setenv("KD_BRIDGE_PORT", String(bridgePort), 1)
        // Ayarlar diske yazılmayan (argüman) alanında: test süreci bittiğinde kaybolur.
        UserDefaults.standard.setVolatileDomain([
            SettingsKey.downloadFolder: root.appendingPathComponent("Downloads").path,
            SettingsKey.notifyOnAdd: false,
            SettingsKey.notifyOnFinish: false,
            SettingsKey.notifyOnFail: false,
        ], forName: UserDefaults.argumentDomain)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
    }()

    static func prepare() { _ = once }

    /// Test videosu üretmek için H.264 kodlayıcı. Uygulamaya gömülen ffmpeg (scripts/build-tools.sh) videoyu yeniden
    /// kodlamadığı için libx264 içermiyor; o zaman macOS'in kendi kodlayıcısı (VideoToolbox) kullanılır.
    /// KD_TEST_H264=h264_videotoolbox ile Homebrew ffmpeg'inde de VideoToolbox yolu denenebilir.
    static let h264Encoder: String = {
        if let forced = ProcessInfo.processInfo.environment["KD_TEST_H264"], !forced.isEmpty { return forced }
        guard let ffmpeg = Executables.find("ffmpeg") else { return "libx264" }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = ffmpeg
        process.arguments = ["-hide_banner", "-encoders"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "libx264" }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output.contains(" libx264 ") ? "libx264" : "h264_videotoolbox"
    }()

    /// Her teste ayrı, boş bir klasör.
    static func scratch(_ name: String = #function) -> URL {
        prepare()
        let safe = name.filter { $0.isLetter || $0.isNumber }
        let folder = root.appendingPathComponent("scratch/\(safe)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Depo kökü (Package.swift'in klasörü); tutarlılık testleri eklenti ve Windows dosyalarını okur.
    static let repository: URL = {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) { return url }
        }
        fatalError("Package.swift bulunamadı")
    }()

    /// Belirtilen koşul sağlanana kadar bekler (en fazla `timeout` sn); sağlandıysa true.
    @MainActor
    static func wait(timeout: Double, poll: Double = 0.1, until condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .seconds(poll))
        }
        return condition()
    }
}

/// yt-dlp süreci çalıştıran test grupları birbirinin ardından çalışır: biri sahte yt-dlp'yi süreç genelinde
/// (`KD_YTDLP`) seçerken diğeri gerçeğini kullanıyor; aynı anda çalışınca gerçek yt-dlp yerine sahtesi başlıyordu.
@Suite(.serialized)
enum YtDlpProcessSuites {}
