import Foundation

/// aria2c sürecini RPC modunda başlatır ve hazır olunca istemciyi verir.
@MainActor
final class Aria2Daemon {
    private var process: Process?

    var isRunning: Bool { process?.isRunning ?? false }

    func start(maxConcurrent: Int, globalLimit: Int64?) async throws -> Aria2Client {
        guard let binary = Executables.find("aria2c") else {
            throw Aria2Error(message: String(localized: "aria2c bulunamadı (brew install aria2)"))
        }
        let port = try Self.freePort()
        let secret = UUID().uuidString

        let process = Process()
        process.executableURL = binary
        process.arguments = [
            "--enable-rpc",
            "--rpc-listen-all=false",
            "--rpc-listen-port=\(port)",
            "--rpc-secret=\(secret)",
            // Uygulama kapanınca (çökse bile) aria2c de kapansın.
            "--stop-with-process=\(ProcessInfo.processInfo.processIdentifier)",
            // "--continue=true" yok: kontrol dosyası (.aria2) olmayan aynı adlı dosyayı yarım indirme sanıp
            // kullanıcının eski dosyasının üzerine yazıyordu. Kaldığı yerden devam .aria2 dosyasıyla zaten oluyor;
            // aynı adlı dosya varsa aria2 yenisini "ad.1.uzantı" diye kaydeder.
            // 16 bağlantı bazı sunucularda IP'nin geçici olarak engellenmesine yol açıyor.
            "--max-connection-per-server=8",
            "--split=8",
            "--min-split-size=1M",
            "--file-allocation=none",
            // Content-Disposition'da tırnaklı ham UTF-8 ad ("Yıllık Rapor.pdf") latin-1 sanılıp
            // "YÄ±llÄ±k Rapor.pdf" diye kaydediliyordu; tarayıcılar gibi UTF-8 okunsun.
            "--content-disposition-default-utf8=true",
            // Sunucu 503/429 dönerse bırakmadan bekleyip tekrar denesin.
            "--retry-wait=3",
            "--max-tries=8",
            "--max-concurrent-downloads=\(maxConcurrent)",
            "--max-overall-download-limit=\(globalLimit ?? 0)",
            // Torrent bitince paylaşmaya devam etmesin; aksi halde hiç "tamamlandı" olmaz.
            "--seed-time=0",
            // Linkten inen .torrent dosyası indirme klasörüne bırakılmasın, bellekten devam edilsin.
            "--follow-torrent=mem",
            // Diskten eklenen torrent'lerin kopyasını biz tutuyoruz; aria2 indirme klasörüne bırakmasın.
            "--rpc-save-upload-metadata=false",
            // Takipçisi (tracker) olmayan magnet'ler eşleri DHT'den bulur; DHT'nin başlangıç noktası
            // yoksa hiç eş bulamaz. Öğrenilen düğümler bir sonraki açılış için saklanır.
            "--enable-dht=true",
            "--dht-entry-point=dht.transmissionbt.com:6881",
            "--dht-file-path=\(AppFolders.support.appendingPathComponent("dht.dat").path)",
            "--dht-file-path6=\(AppFolders.support.appendingPathComponent("dht6.dat").path)",
            // İlerleme kontrol dosyasına (.aria2) 10 sn'de bir yazılsın (varsayılan 60 sn). Uygulama ve aria2
            // birlikte kapanınca (çökme, elektrik kesintisi) inmiş kısım kaybolup indirme baştan başlıyordu.
            "--auto-save-interval=10",
            "--console-log-level=warn"
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process

        let client = Aria2Client(port: port, secret: secret)
        for _ in 0..<50 {
            if (try? await client.call("aria2.getVersion")) != nil {
                return client
            }
            guard process.isRunning else { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        stop()
        throw Aria2Error(message: String(localized: "aria2c başlatılamadı"))
    }

    func stop() {
        process?.terminate()
        process = nil
    }

    /// İşletim sisteminden boş bir yerel port ister.
    private static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Aria2Error(message: String(localized: "Boş port bulunamadı")) }
        defer { close(fd) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)

        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        guard bound else { throw Aria2Error(message: String(localized: "Boş port bulunamadı")) }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}
