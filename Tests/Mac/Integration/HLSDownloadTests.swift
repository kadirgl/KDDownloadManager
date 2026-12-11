import Foundation
import Testing
@testable import KDDownloadManager

extension YtDlpProcessSuites {
    /// Gerçek yt-dlp ve ffmpeg ile HLS indirme: yerel sunucu, listeleri sitelerin bazılarının yaptığı gibi ".txt" adıyla ve
    /// "text/plain" türüyle sunar (ana liste: 360p ve 720p, iki ses parçası: "Türkçe Dublaj" ve "Original"). Eklentinin
    /// göndereceği istek (ad, kalite, ses parçası) uygulamaya verilir; doğru kalitenin ve doğru ses parçasının indiği
    /// sunucunun kayıtlarından, dosyanın adı diskten denetlenir. yt-dlp ya da ffmpeg yoksa atlanır.
    @Suite("HLS: gerçek yt-dlp ile .txt listeden indirme (yerel sunucu)",
           .enabled(if: Executables.find("yt-dlp") != nil && Executables.find("ffmpeg") != nil, "yt-dlp ya da ffmpeg yok"),
           .serialized, .timeLimit(.minutes(3)))
    @MainActor
    struct HLSDownloadTests {
        static let master = """
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Türkçe Dublaj",LANGUAGE="tr",DEFAULT=YES,AUTOSELECT=YES,URI="sublist_aud1.txt"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Original",LANGUAGE="en",DEFAULT=NO,AUTOSELECT=YES,URI="sublist_aud2.txt"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.64001e,mp4a.40.2",AUDIO="aud"
        sublist_1.txt
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",AUDIO="aud"
        sublist_2.txt

        """

        /// ffmpeg ile birkaç saniyelik görüntü ve ses parçaları üretilir; listeler .txt adını alır.
        private static func makeFixture(in folder: URL) throws {
            let ffmpeg = try #require(Executables.find("ffmpeg"))
            let jobs: [(input: [String], codec: [String], name: String, segment: String)] = [
                (["-f", "lavfi", "-i", "testsrc=size=640x360:rate=25"], ["-c:v", TestEnvironment.h264Encoder, "-g", "25"], "sublist_1", "v360_%d.ts"),
                (["-f", "lavfi", "-i", "testsrc=size=1280x720:rate=25"], ["-c:v", TestEnvironment.h264Encoder, "-g", "25"], "sublist_2", "v720_%d.ts"),
                (["-f", "lavfi", "-i", "sine=frequency=440"], ["-c:a", "aac"], "sublist_aud1", "a1_%d.aac"),
                (["-f", "lavfi", "-i", "sine=frequency=880"], ["-c:a", "aac"], "sublist_aud2", "a2_%d.aac"),
            ]
            for job in jobs {
                let process = Process()
                process.executableURL = ffmpeg
                process.currentDirectoryURL = folder
                process.arguments = ["-loglevel", "error", "-y"] + job.input + ["-t", "4"] + job.codec
                    + ["-f", "hls", "-hls_time", "2", "-hls_playlist_type", "vod", "-hls_segment_filename", job.segment, job.name + ".m3u8"]
                try process.run()
                process.waitUntilExit()
                #expect(process.terminationStatus == 0, "ffmpeg \(job.name)")
                try FileManager.default.moveItem(at: folder.appendingPathComponent(job.name + ".m3u8"),
                                                 to: folder.appendingPathComponent(job.name + ".txt"))
            }
            try master.write(to: folder.appendingPathComponent("master.txt"), atomically: true, encoding: .utf8)
        }

        private static func serve(_ folder: URL) async throws -> TestHTTPServer {
            let server = try await TestHTTPServer()
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                let data = try Data(contentsOf: folder.appendingPathComponent(name))
                let type = name.hasSuffix(".txt") ? "text/plain; charset=utf-8" : name.hasSuffix(".ts") ? "video/mp2t" : "audio/aac"
                server.route("/film/\(name)", .file(data, headers: ["Content-Type": type]))
            }
            return server
        }

        @Test("Seçilen kalite ve ses parçası iner, dosya videonun adını alır ('master' değil)")
        func downloadsChosenRendition() async throws {
            TestEnvironment.prepare()
            let fixture = TestEnvironment.scratch()
            try Self.makeFixture(in: fixture)
            let server = try await Self.serve(fixture)
            defer { server.stop() }

            // Eklentinin göndereceği istek: 360p, "Original" ses, sayfanın başlığından ad.
            let json = """
            [{"url": "\(server.url("/film/master.txt"))", "video": true, "saveAs": "Noel Baba Filmi", "quality": "360",
              "height": 360, "audioTrack": {"name": "Original", "language": "en"}, "referrer": "\(server.url("/sayfa.html"))"}]
            """
            let requests = try JSONDecoder().decode([DownloadRequest].self, from: Data(json.utf8))
            let store = DownloadStore(engine: YtDlpEngine())
            store.add(requests)
            let item = try #require(store.items.first)
            var names: Set<String> = []
            let finished = await TestEnvironment.wait(timeout: 120) {
                names.insert(item.fileName)
                return item.status == .completed || item.isFailed
            }
            #expect(finished)
            #expect(item.status == .completed, "durum: \(item.status)")
            #expect(!names.contains("master"), "listede 'master' adı göründü: \(names)")
            let file = try #require(item.destination)
            #expect(file.lastPathComponent == "Noel Baba Filmi.mp4")
            #expect(FileManager.default.fileExists(atPath: file.path))

            let paths = server.requests.map(\.path)
            #expect(paths.contains { $0.hasPrefix("/film/a2_") }, "Original ses parçası inmedi")
            #expect(!paths.contains { $0.hasPrefix("/film/a1_") }, "dublaj inmemeliydi")
            #expect(paths.contains { $0.hasPrefix("/film/v360_") }, "360p inmedi")
            #expect(!paths.contains { $0.hasPrefix("/film/v720_") }, "720p inmemeliydi")
        }

        @Test("Ses parçası seçilmezse varsayılan (DEFAULT=YES) gönderilen parça iner")
        func defaultTrack() async throws {
            TestEnvironment.prepare()
            let fixture = TestEnvironment.scratch()
            try Self.makeFixture(in: fixture)
            let server = try await Self.serve(fixture)
            defer { server.stop() }

            var request = DownloadRequest(url: server.url("/film/master.txt"))
            request.video = true
            request.saveAs = "Varsayılan Ses"
            request.audioTrack = AudioTrack(name: "Türkçe Dublaj", language: "tr")
            let store = DownloadStore(engine: YtDlpEngine())
            store.add([request])
            let item = try #require(store.items.first)
            _ = await TestEnvironment.wait(timeout: 120) { item.status == .completed || item.isFailed }
            #expect(item.status == .completed, "durum: \(item.status)")
            #expect(item.destination?.lastPathComponent == "Varsayılan Ses.mp4")
            let paths = server.requests.map(\.path)
            #expect(paths.contains { $0.hasPrefix("/film/a1_") })
            #expect(!paths.contains { $0.hasPrefix("/film/a2_") })
            #expect(paths.contains { $0.hasPrefix("/film/v720_") }, "otomatikte en yüksek kalite")
        }
    }
}
