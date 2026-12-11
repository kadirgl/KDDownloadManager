import Foundation
import Testing
@testable import KDDownloadManager

extension YtDlpProcessSuites {
    /// Gerçek yt-dlp, ffmpeg (ve varsa aria2c) ile siteye özgü olmayan HLS durumları; yerel sunucu, ffmpeg'in ürettiği
    /// 6 saniyelik bir video:
    /// - standart HLS şifrelemesi (METHOD=AES-128, anahtar düz bir adresten; DRM değil) ve sitelerin bazılarının yaptığı
    ///   gibi ".jpg", ".html" ya da uzantısız adlı parçalar,
    /// - listeyi, anahtarı ve parçaları yalnızca gömülü oynatıcıdan gelmiş gibi görünen isteklere (Referer ve Origin)
    ///   veren sunucu: eklentinin yakaladığı başlıklar yt-dlp'ye ve aria2c'ye gitmeli,
    /// - DRM'li listeler (SAMPLE-AES, Widevine, FairPlay): indirme "korumalı" diye düşmeli, "ffmpeg" hatasıyla değil.
    /// yt-dlp ya da ffmpeg yoksa atlanır.
    @Suite("HLS: AES-128, garip parça adları, Referer/Origin, DRM (gerçek yt-dlp, yerel sunucu)",
           .enabled(if: Executables.find("yt-dlp") != nil && Executables.find("ffmpeg") != nil, "yt-dlp ya da ffmpeg yok"),
           .serialized, .timeLimit(.minutes(3)))
    @MainActor
    struct HLSProtectionTests {
        nonisolated static let player = "http://player.test"
        nonisolated static let segmentNames = ["seg/a.jpg", "seg/b", "seg/c.html"]

        /// AES-128 ile şifrelenmiş üç parçalık liste; parçalar ".jpg", uzantısız ve ".html" adlarıyla sunulur.
        /// Dönen: listenin metni (anahtar adresi "k/key.bin") ve dosyalar (yol → içerik).
        private static func makeFixture() throws -> (playlist: String, files: [String: Data]) {
            let folder = TestEnvironment.scratch()
            let ffmpeg = try #require(Executables.find("ffmpeg"))
            let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
            try key.write(to: folder.appendingPathComponent("key.bin"))
            try "k/key.bin\n\(folder.appendingPathComponent("key.bin").path)\n"
                .write(to: folder.appendingPathComponent("keyinfo.txt"), atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = ffmpeg
            process.currentDirectoryURL = folder
            process.arguments = ["-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=320x180:rate=25",
                                 "-f", "lavfi", "-i", "sine=frequency=440", "-t", "6", "-c:v", TestEnvironment.h264Encoder, "-g", "25", "-c:a", "aac",
                                 "-f", "hls", "-hls_time", "2", "-hls_playlist_type", "vod", "-hls_key_info_file", "keyinfo.txt",
                                 "-hls_segment_filename", "part_%d.ts", "index.m3u8"]
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0, "ffmpeg")
            var playlist = try String(contentsOf: folder.appendingPathComponent("index.m3u8"), encoding: .utf8)
            #expect(playlist.contains("#EXT-X-KEY:METHOD=AES-128"))
            var files: [String: Data] = ["k/key.bin": key]
            for (index, name) in segmentNames.enumerated() {
                playlist = playlist.replacingOccurrences(of: "part_\(index).ts", with: name)
                files[name] = try Data(contentsOf: folder.appendingPathComponent("part_\(index).ts"))
            }
            return (playlist, files)
        }

        /// Sunucu: `/cdn/` altındakileri yalnızca oynatıcının Referer'ı ve Origin'iyle verir (yoksa 403). Liste
        /// ".txt" adıyla ve "text/plain" türüyle, parçalar adlarına uyan yanlış türlerle.
        private static func serve(playlist: String, files: [String: Data]) async throws -> TestHTTPServer {
            let server = try await TestHTTPServer()
            let guarded: @Sendable (TestHTTPServer.Response) -> TestHTTPServer.Handler = { response in
                { request in
                    guard request.headers["origin"] == player, request.headers["referer"]?.hasPrefix(player + "/") == true else {
                        return .status(403, "yalnızca oynatıcıdan")
                    }
                    return response
                }
            }
            server.route("/cdn/index.txt", guarded(.file(Data(playlist.utf8), headers: ["Content-Type": "text/plain"])))
            for (name, data) in files {
                let type = name.hasSuffix(".jpg") ? "image/jpeg" : name.hasSuffix(".html") ? "text/html" : "application/octet-stream"
                server.route("/cdn/" + name, guarded(.file(data, headers: ["Content-Type": type])))
            }
            return server
        }

        private static func download(_ json: String) async throws -> DownloadItem {
            let requests = try JSONDecoder().decode([DownloadRequest].self, from: Data(json.utf8))
            let store = DownloadStore(engine: YtDlpEngine())
            store.add(requests)
            let item = try #require(store.items.first)
            _ = await TestEnvironment.wait(timeout: 120) { item.status == .completed || item.isFailed }
            return item
        }

        /// Dosyadaki sesin gerçek süresi (sn): AAC paket sayısı × 1024 örnek / örnekleme hızı. Akıştaki süre bilgisi
        /// zaman damgalarından geliyor; atlanan parçalar orada boşluk olarak kalıp süreyi kısaltmıyor. ffprobe yoksa nil.
        private static func audioDuration(_ file: URL) throws -> Double? {
            let ffmpeg = try #require(Executables.find("ffmpeg"))
            let probe = Process()
            probe.executableURL = ffmpeg.deletingLastPathComponent().appendingPathComponent("ffprobe")
            guard FileManager.default.isExecutableFile(atPath: probe.executableURL!.path) else { return nil }
            probe.arguments = ["-v", "error", "-select_streams", "a", "-count_packets",
                               "-show_entries", "stream=sample_rate,nb_read_packets", "-of", "csv=p=0", file.path]
            let out = Pipe()
            probe.standardOutput = out
            try probe.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            probe.waitUntilExit()
            let values = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",").compactMap { Double($0) }
            guard values.count == 2, values[0] > 0 else { return nil }
            return values[1] * 1024 / values[0]
        }

        /// Dosya ffmpeg'le baştan sona hatasız çözülüyor ve ~6 saniye (şifre doğru çözülmeseydi bozuk olurdu).
        private static func decodedDuration(_ file: URL) throws -> Double? {
            let ffmpeg = try #require(Executables.find("ffmpeg"))
            let process = Process()
            process.executableURL = ffmpeg
            process.arguments = ["-v", "error", "-i", file.path, "-f", "null", "-"]
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0, output.isEmpty else { return nil }
            let probe = Process()
            probe.executableURL = ffmpeg.deletingLastPathComponent().appendingPathComponent("ffprobe")
            guard FileManager.default.isExecutableFile(atPath: probe.executableURL!.path) else { return 6 }
            probe.arguments = ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", file.path]
            let out = Pipe()
            probe.standardOutput = out
            try probe.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            probe.waitUntilExit()
            return Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        @Test("AES-128 ve .jpg/.html/uzantısız parçalar iner; Referer ve Origin bütün isteklere (anahtar, parçalar) gider")
        func encryptedOddSegmentsWithOrigin() async throws {
            TestEnvironment.prepare()
            let fixture = try Self.makeFixture()
            let server = try await Self.serve(playlist: fixture.playlist, files: fixture.files)
            defer { server.stop() }

            // Eklentinin göndereceği istek: tarayıcının yakaladığı Referer (referrer politikası yüzünden yalnızca köken) ve Origin.
            let item = try await Self.download("""
            [{"url": "\(server.url("/cdn/index.txt"))", "video": true, "saveAs": "Konferans Kaydı",
              "referrer": "\(Self.player)/", "origin": "\(Self.player)", "userAgent": "Mozilla/5.0 Test"}]
            """)
            #expect(item.status == .completed, "durum: \(item.status)")
            let file = try #require(item.destination)
            #expect(file.lastPathComponent == "Konferans Kaydı.mp4")
            let duration = try #require(try Self.decodedDuration(file), "dosya hatasız çözülmeli")
            #expect(abs(duration - 6) < 0.5, "süre: \(duration)")

            let requests = server.requests
            for path in ["/cdn/index.txt", "/cdn/k/key.bin"] + Self.segmentNames.map({ "/cdn/" + $0 }) {
                let sent = requests.filter { $0.path == path }
                #expect(!sent.isEmpty, "\(path) istenmedi")
                #expect(sent.allSatisfy { $0.headers["origin"] == Self.player }, "\(path) Origin'siz istendi")
            }
            #expect(!requests.contains { $0.path.hasPrefix("/cdn/") && $0.headers["origin"] == nil }, "403 alan istek oldu")
        }

        @Test("Origin verilmezse aynı sunucu reddeder (başlığın gerçekten gerektiği)")
        func withoutOriginFails() async throws {
            TestEnvironment.prepare()
            let fixture = try Self.makeFixture()
            let server = try await Self.serve(playlist: fixture.playlist, files: fixture.files)
            defer { server.stop() }
            let item = try await Self.download("""
            [{"url": "\(server.url("/cdn/index.txt"))", "video": true, "saveAs": "Konferans Kaydı", "referrer": "\(Self.player)/"}]
            """)
            #expect(item.isFailed)
            if case .failed(let message) = item.status { #expect(message.contains("403"), "\(message)") }
        }

        /// Görüntü ve ses ayrı listelerde (EXT-X-MEDIA); ses parçalarından biri ilk iki çalıştırmanın bütün denemelerinde
        /// reddedilir (süresi dolan bağlantı, geçici 403 gibi). Eskiden yt-dlp paralel indirmede "[Errno 2] … -FragN" ile
        /// düşüyor, ikinci çalıştırmada parçayı sessizce atlıyordu (seste boşluk). Şimdi indirme durup kaldığı yerden
        /// sürmeli ve parça sonunda alınmalı.
        /// Parça hiç gelmezse son denemede atlanır: kullanıcı yine de dosyayı alır (küçük bir boşlukla).
        /// Ayrı görüntü ve ses listeli 40 saniyelik HLS (1 sn'lik parçalar: v000–v039.ts, a000–a039.ts), /s/master.m3u8
        /// adresinde. `override` bir parça için başka bir yanıt verebilir (nil: dosyanın kendisi).
        private static func serveSplitStream(
            on server: TestHTTPServer,
            override: (_ name: String, _ data: Data, _ type: String) -> TestHTTPServer.Handler?
        ) throws {
            let folder = TestEnvironment.scratch()
            let ffmpeg = try #require(Executables.find("ffmpeg"))
            for (input, codec, prefix) in [("testsrc=size=320x180:rate=25", ["-c:v", TestEnvironment.h264Encoder, "-g", "25", "-an"], "v"),
                                           ("sine=frequency=440", ["-c:a", "aac"], "a")] {
                let process = Process()
                process.executableURL = ffmpeg
                process.currentDirectoryURL = folder
                process.arguments = ["-loglevel", "error", "-y", "-f", "lavfi", "-i", input, "-t", "40"] + codec
                    + ["-f", "hls", "-hls_time", "1", "-hls_playlist_type", "vod",
                       "-hls_segment_filename", "\(prefix)%03d.ts", "\(prefix).m3u8"]
                try process.run()
                process.waitUntilExit()
                try #require(process.terminationStatus == 0, "ffmpeg")
            }
            let master = """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Türkçe",DEFAULT=YES,AUTOSELECT=YES,URI="a.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=320x180,CODECS="avc1.64000d,mp4a.40.2",AUDIO="aud"
            v.m3u8

            """
            server.route("/s/master.m3u8", .file(Data(master.utf8), headers: ["Content-Type": "application/vnd.apple.mpegurl"]))
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
            where name.hasSuffix(".m3u8") || name.hasSuffix(".ts") {
                let data = try Data(contentsOf: folder.appendingPathComponent(name))
                let type = name.hasSuffix(".ts") ? "video/mp2t" : "application/vnd.apple.mpegurl"
                server.route("/s/" + name, override(name, data, type) ?? { _ in .file(data, headers: ["Content-Type": type]) })
            }
        }

        @Test("Bir ses parçası bir süre alınamazsa indirme kaldığı yerden sürer; parça atlanmaz", arguments: [22, Int.max])
        func resumesAfterMissingFragment(refused: Int) async throws {
            TestEnvironment.prepare()
            let sleep = YtDlpEngine.fragmentRetrySleep
            YtDlpEngine.fragmentRetrySleep = "fragment:0"
            defer { YtDlpEngine.fragmentRetrySleep = sleep }
            let server = try await TestHTTPServer()
            defer { server.stop() }
            let refusals = Counter()
            try Self.serveSplitStream(on: server) { name, data, type in
                guard name == "a020.ts" else { return nil }
                // yt-dlp bir parçayı 11 kez dener (1 + 10 yeniden deneme); ilk iki çalıştırmanınkiler reddedilir.
                return { _ in refusals.next() <= refused ? .status(403, "süresi doldu") : .file(data, headers: ["Content-Type": type]) }
            }
            let item = try await Self.download("""
            [{"url": "\(server.url("/s/master.m3u8"))", "video": true, "saveAs": "Kesintili \(refused)"}]
            """)
            #expect(item.status == .completed, "durum: \(item.status)")
            if refused < Int.max {
                // 23. istek parçayı aldı: ses atlanmadı.
                #expect(refusals.value > refused, "parça atlandı (\(refusals.value) istek)")
                // Paralel indirmede yt-dlp kaldığı yeri yanlış kaydedebiliyor; sürdürünce aradaki saniyeler atlanmamalı.
                let file = try #require(item.destination)
                let audio = try #require(try Self.audioDuration(file), "ses süresi okunamadı")
                #expect(audio > 39.5, "ses \(audio) sn (40 olmalı)")
            } else {
                // İlk çalıştırma + 3 kez sürdürme, her biri 11 deneme; sonuncusu parçayı atlayıp bitirir (yalnızca o 1 sn eksik).
                #expect(refusals.value == 44, "\(refusals.value) istek")
                let file = try #require(item.destination)
                let audio = try #require(try Self.audioDuration(file), "ses süresi okunamadı")
                #expect(audio > 38.5, "ses \(audio) sn (39 olmalı)")
            }
        }

        /// yt-dlp'nin "kaldığı yer" kaydı (.ytdl) paralel indirmede .part ile tutarsız kalabiliyor: parça numarası iş
        /// parçacıkları arasındaki yarışla ileri yazılıyor ya da durdurma veri yazıldıktan sonra, kayıt güncellenmeden
        /// geliyor. Kayıt elle bozulur (ileri: 31–36 atlanırdı; geri: 26–30 iki kez eklenirdi); sürdürülen indirme yine
        /// de tam 40 saniye olmalı.
        @Test("Duraklatıp sürdürünce ses atlanmaz ya da tekrarlanmaz (kaldığı yer kaydı yanlış olsa bile)", arguments: [36, 25])
        func pauseResumeIgnoresWrongResumeRecord(recordedIndex: Int) async throws {
            TestEnvironment.prepare()
            let sleep = YtDlpEngine.fragmentRetrySleep
            YtDlpEngine.fragmentRetrySleep = "fragment:2"
            defer { YtDlpEngine.fragmentRetrySleep = sleep }
            let server = try await TestHTTPServer()
            defer { server.stop() }
            let refusals = Counter()
            let held = Counter()
            try Self.serveSplitStream(on: server) { name, data, type in
                guard name == "a030.ts" else { return nil }
                // 31. ses parçası duraklatılana kadar gelmiyor: .part'ta 1–30 var, sonrakiler parça dosyalarında.
                return { _ in
                    guard held.value > 0 else { _ = refusals.next(); return .status(403, "bekle") }
                    return .file(data, headers: ["Content-Type": type])
                }
            }
            let requests = try JSONDecoder().decode([DownloadRequest].self, from: Data("""
            [{"url": "\(server.url("/s/master.m3u8"))", "video": true, "saveAs": "Duraklatılan \(recordedIndex)"}]
            """.utf8))
            let store = DownloadStore(engine: YtDlpEngine())
            store.add(requests)
            let item = try #require(store.items.first)
            #expect(await TestEnvironment.wait(timeout: 60) { refusals.value > 0 }, "ses parçası istenmedi")
            try await Task.sleep(for: .seconds(1))
            store.togglePause(item)
            #expect(item.status == .paused)
            try await Task.sleep(for: .seconds(1.5))

            let temporary = TestEnvironment.root.appendingPathComponent("Support/Caches/KDDownloadManager/yt-dlp/\(item.id.uuidString)")
            let record = try #require(try FileManager.default.contentsOfDirectory(atPath: temporary.path)
                .first { $0.hasSuffix(".ytdl") }, "kaldığı yer kaydı yok")
            let url = temporary.appendingPathComponent(record)
            var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            json["downloader"] = ["current_fragment": ["index": recordedIndex]]
            try JSONSerialization.data(withJSONObject: json).write(to: url)

            _ = held.next()
            store.togglePause(item)
            _ = await TestEnvironment.wait(timeout: 120) { item.status == .completed || item.isFailed }
            #expect(item.status == .completed, "durum: \(item.status)")
            let file = try #require(item.destination)
            let audio = try #require(try Self.audioDuration(file), "ses süresi okunamadı")
            #expect(abs(audio - 40) < 0.5, "ses \(audio) sn (40 olmalı)")
        }

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            var value: Int { lock.withLock { count } }
            func next() -> Int { lock.withLock { count += 1; return count } }
        }

        @Test("DRM'li listeler 'korumalı' diye düşer", arguments: [
            #"#EXT-X-KEY:METHOD=SAMPLE-AES,URI="k/key.bin",IV=0x00000000000000000000000000000000"#,
            #"#EXT-X-KEY:METHOD=SAMPLE-AES-CTR,URI="data:text/plain;base64,AAAA",KEYFORMAT="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed",KEYFORMATVERSIONS="1""#,
            #"#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://abc",KEYFORMAT="com.apple.streamingkeydelivery",KEYFORMATVERSIONS="1""#,
        ])
        func drm(key: String) async throws {
            TestEnvironment.prepare()
            let fixture = try Self.makeFixture()
            let playlist = fixture.playlist.replacingOccurrences(
                of: #"#EXT-X-KEY:METHOD=AES-128,URI="k/key.bin",IV=0x00000000000000000000000000000000"#, with: key)
            #expect(playlist.contains(key))
            let server = try await Self.serve(playlist: playlist, files: fixture.files)
            defer { server.stop() }
            let item = try await Self.download("""
            [{"url": "\(server.url("/cdn/index.txt"))", "video": true, "saveAs": "Korumalı",
              "referrer": "\(Self.player)/", "origin": "\(Self.player)"}]
            """)
            #expect(item.status == .failed("Video DRM ile korunuyor; indirilemez"), "durum: \(item.status)")
        }
    }
}
