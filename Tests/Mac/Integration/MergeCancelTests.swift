import Foundation
import Testing
@testable import KDDownloadManager

extension YtDlpProcessSuites {
    /// QA Faz 5: görüntü ve ses ayrı inip ffmpeg'le birleştirilirken iptal. Birleştirme sürerken ffmpeg kalmamalı,
    /// klasörde yarım çıktı (".mp4", ".temp.mp4", ".part", parça dosyaları) ve geçici klasör kalmamalı. Birleştirmeyi
    /// yakalayabilmek için ~250 MB'lık görüntü üretilir. yt-dlp ya da ffmpeg yoksa atlanır.
    @Suite("Birleştirme sırasında iptal (gerçek yt-dlp + ffmpeg)",
           .enabled(if: Executables.find("yt-dlp") != nil && Executables.find("ffmpeg") != nil, "yt-dlp ya da ffmpeg yok"),
           .serialized, .timeLimit(.minutes(4)))
    @MainActor
    struct MergeCancelTests {
        nonisolated private static let resolution = TestEnvironment.h264Encoder == "libx264" ? "1280x720" : "1920x1080"

        /// Ana iş parçacığının dışında çalışır: ffmpeg'i beklerken (1080p, ~10 sn) ana aktörü tutsa, aynı anda koşan
        /// testlerin ilerlemesi donar (tam koşuda hız sınırı ölçümü %52'ye düşüyordu).
        nonisolated private static func makeFixture(in folder: URL) throws {
            let ffmpeg = try #require(Executables.find("ffmpeg"))
            // Birleştirme iptale yetişmeden bitmesin diye ~200 MB'lık görüntü. VideoToolbox (uygulamanın ffmpeg'i libx264
            // içermiyor) bu içerikte 720p'de ~100 MB'ta kalıyor; aynı sürede 1080p ~200 MB. Süreyi uzatmak (140 sn) tam
            // koşuda yanındaki testleri yavaşlatıyordu (hız sınırı ölçümü %52).
            let x264 = TestEnvironment.h264Encoder == "libx264"
            let jobs: [(input: [String], codec: [String], name: String, segment: String)] = [
                (["-f", "lavfi", "-i", "testsrc2=size=\(Self.resolution):rate=30"],
                 ["-c:v", TestEnvironment.h264Encoder] + (x264 ? ["-preset", "ultrafast", "-b:v", "30M"] : ["-b:v", "60M"])
                    + ["-g", "60"], "video", "v_%d.ts"),
                (["-f", "lavfi", "-i", "sine=frequency=440"], ["-c:a", "aac"], "audio", "a_%d.aac"),
            ]
            for job in jobs {
                let process = Process()
                process.executableURL = ffmpeg
                process.currentDirectoryURL = folder
                process.arguments = ["-loglevel", "error", "-y"] + job.input + ["-t", "60"] + job.codec
                    + ["-f", "hls", "-hls_time", "4", "-hls_playlist_type", "vod", "-hls_segment_filename", job.segment, job.name + ".m3u8"]
                try process.run()
                process.waitUntilExit()
                #expect(process.terminationStatus == 0, "ffmpeg \(job.name)")
            }
            let master = """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Ses",LANGUAGE="tr",DEFAULT=YES,AUTOSELECT=YES,URI="audio.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=30000000,RESOLUTION=\(Self.resolution),CODECS="avc1.64001f,mp4a.40.2",AUDIO="aud"
            video.m3u8

            """
            try master.write(to: folder.appendingPathComponent("master.m3u8"), atomically: true, encoding: .utf8)
        }

        private static func ffmpegProcesses(mentioning text: String) -> [String] {
            let ps = Process()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-axo", "pid=,command="]
            let pipe = Pipe()
            ps.standardOutput = pipe
            try? ps.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            ps.waitUntilExit()
            // Yalnızca çalıştırılabilir dosyası ffmpeg olan süreçler (komut satırında "ffmpeg" geçen kabuklar değil).
            return output.split(separator: "\n").map(String.init).filter { line in
                let fields = line.split(separator: " ", maxSplits: 2)
                return fields.count >= 2 && URL(fileURLWithPath: String(fields[1])).lastPathComponent == "ffmpeg" && line.contains(text)
            }
        }

        @Test("Birleştirme sürerken iptal: ffmpeg, yarım çıktı ve geçici dosya kalmaz")
        func cancelWhileMerging() async throws {
            TestEnvironment.prepare()
            let fixture = TestEnvironment.scratch()
            try await Task.detached { try Self.makeFixture(in: fixture) }.value
            let server = try await TestHTTPServer()
            defer { server.stop() }
            for name in try FileManager.default.contentsOfDirectory(atPath: fixture.path) {
                let type = name.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" : name.hasSuffix(".ts") ? "video/mp2t" : "audio/aac"
                server.route("/film/\(name)", .file(try Data(contentsOf: fixture.appendingPathComponent(name)), headers: ["Content-Type": type]))
            }

            // İptalin ffmpeg'in çalıştığı ana denk gelmesi zamanlamaya bağlı (birleştirme yükte ~1 sn sürebiliyor):
            // denk gelene kadar en fazla 3 kez. Temizlik her denemede denetlenir.
            var mergingNow = 0
            for attempt in 1...3 {
                var request = DownloadRequest(url: server.url("/film/master.m3u8"))
                request.video = true
                request.saveAs = "Birlesme Testi"
                let store = DownloadStore(engine: YtDlpEngine())
                store.add([request])
                let item = try #require(store.items.first)
                let folder = item.folder
                var sawProcessing = false
                _ = await TestEnvironment.wait(timeout: 180, poll: 0.02) {
                    if item.status == .processing { sawProcessing = true }
                    return sawProcessing || item.status == .completed || item.isFailed
                }
                // "İşleniyor" yt-dlp birleştirmeyi duyurunca geliyor; ffmpeg'in başlaması beklenir.
                _ = await TestEnvironment.wait(timeout: 5, poll: 0.03) { !Self.ffmpegProcesses(mentioning: "Birlesme").isEmpty }
                mergingNow = Self.ffmpegProcesses(mentioning: "Birlesme").count
                store.cancel(item)
                // İndirme klasörü ve önbellek öteki testlerle ortak: yalnızca bu indirmenin dosyalarına bakılır.
                func ownFiles() -> [String] {
                    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("Birlesme Testi") }
                }
                let caches = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KD_SUPPORT_DIR"]!)
                    .appendingPathComponent("Caches/KDDownloadManager/yt-dlp/\(item.id.uuidString)")
                let cleaned = await TestEnvironment.wait(timeout: 10, poll: 0.2) {
                    Self.ffmpegProcesses(mentioning: "Birlesme").isEmpty && ownFiles().isEmpty
                }
                _ = await TestEnvironment.wait(timeout: 10, poll: 0.2) { !FileManager.default.fileExists(atPath: caches.path) }
                let left = ownFiles()
                let temporary = FileManager.default.fileExists(atPath: caches.path)
                    ? ((try? FileManager.default.contentsOfDirectory(atPath: caches.path)) ?? []) + ["(klasör)"] : []
                let sizes = left.map { name -> String in
                    let size = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int) ?? -1
                    return "\(name)=\(size)"
                }
                let fixtureSize = ((try? FileManager.default.contentsOfDirectory(atPath: fixture.path)) ?? [])
                    .compactMap { try? FileManager.default.attributesOfItem(atPath: fixture.appendingPathComponent($0).path)[.size] as? Int }.reduce(0, +)
                print("QA merge-cancel #\(attempt): processing=\(sawProcessing) ffmpegAtCancel=\(mergingNow) left=\(sizes) fixture=\(fixtureSize) temp=\(temporary) status=\(item.status)")
                #expect(sawProcessing, "birleştirme aşaması yakalanamadı (durum: \(item.status))")
                #expect(cleaned, "iptalden sonra kalan: \(left) ffmpeg: \(Self.ffmpegProcesses(mentioning: "Birlesme"))")
                #expect(temporary.isEmpty, "geçici klasör kaldı: \(temporary)")
                #expect(store.items.isEmpty)
                if mergingNow > 0 { break }
            }
            #expect(mergingNow > 0, "3 denemede de iptal anında birleştiren ffmpeg yoktu")
        }
    }
}
