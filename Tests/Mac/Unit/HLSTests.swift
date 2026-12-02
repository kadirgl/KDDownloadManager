import Foundation
import Testing
@testable import KDDownloadManager

/// Sayfalarda yakalanan HLS videoları: eklentinin gönderdiği kalite (tam yükseklik) ve ses parçası yt-dlp'ye doğru
/// gidiyor, video adı (eklentinin bulduğu başlık) yt-dlp'nin "master" başlığıyla ezilmiyor, adı verilmeden eklenen
/// liste adresleri anlamlı bir ad alıyor. Windows'ta karşılığı: Tests/Windows/Unit/HlsTests.cs.
@Suite("HLS akışları: kalite, ses parçası, ad")
@MainActor
struct HLSTests {
    private let ffmpeg = URL(fileURLWithPath: "/opt/ffmpeg")

    @Test("Eklenti isteği: yükseklik ve ses parçası okunur, geçersizleri yok sayılır")
    func decodesRequest() throws {
        let json = #"""
        [{"url": "https://cdn.example/film/master.txt", "video": true, "saveAs": "Film Adı", "quality": "480",
          "height": 540, "audioTrack": {"name": "Türkçe Dublaj", "language": "tr"}},
         {"url": "https://cdn.example/b.txt", "height": -3, "audioTrack": {"name": "", "language": ""}},
         {"url": "https://cdn.example/c.txt", "height": "720", "audioTrack": "tr"}]
        """#
        let requests = try JSONDecoder().decode([DownloadRequest].self, from: Data(json.utf8))
        #expect(requests[0].height == 540)
        #expect(requests[0].audioTrack == AudioTrack(name: "Türkçe Dublaj", language: "tr"))
        #expect(requests[0].quality == .p480)
        for request in requests.dropFirst() {
            #expect(request.height == nil && request.audioTrack == nil, "\(request.url)")
        }
    }

    @Test("Ses parçası önce adıyla, sonra diliyle seçilir; bulunamazsa en iyi ses")
    func audioTrackSelection() {
        let track = AudioTrack(name: "Türkçe Dublaj", language: "tr")
        let auto = YtDlpEngine.formatArguments(for: .auto, audioTrack: track, ffmpeg: ffmpeg)
        #expect(auto.contains(#"bv*+ba[format_note~="^Türkçe Dublaj(, .*)?$"]/bv*+ba[language=tr]/bv*+ba/b"#))
        #expect(auto.contains("vcodec:h264,res,acodec:aac"))
        let audio = YtDlpEngine.formatArguments(for: .audio, audioTrack: track, ffmpeg: ffmpeg)
        #expect(audio.contains(#"ba[format_note~="^Türkçe Dublaj(, .*)?$"]/ba[language=tr]/ba/b"#))
        #expect(audio.contains("mp3"))
        // Kalıp karakterleri, tırnak ve ters bölü kaçırılır; dil kodu olmayan değer süzgece girmez.
        #expect(YtDlpEngine.audioSelectors(AudioTrack(name: #"Say "Hi" \ (2)"#, language: "en]; rm"))
                == [#"ba[format_note~="^Say \"Hi\" \\ \(2\)(, .*)?$"]"#])
        #expect(YtDlpEngine.audioSelectors(AudioTrack(name: "", language: "pt-BR")) == ["ba[language=pt-BR]"])
        #expect(YtDlpEngine.audioSelectors(nil).isEmpty)
        // Ses parçası yoksa eskisiyle aynı.
        #expect(YtDlpEngine.formatArguments(for: .auto, ffmpeg: ffmpeg).contains("bv*+ba/b"))
    }

    @Test("Basamak dışı yükseklik (540p) tam olarak istenir")
    func exactHeight() {
        let p540 = YtDlpEngine.formatArguments(for: .p480, height: 540, ffmpeg: ffmpeg)
        #expect(p540.contains("res:540,vcodec:h264,acodec:aac"))
        let autoWithHeight = YtDlpEngine.formatArguments(for: .auto, height: 240, ffmpeg: ffmpeg)
        #expect(autoWithHeight.contains("res:240,vcodec:h264,acodec:aac"))
        #expect(YtDlpEngine.formatArguments(for: .p480, height: 540, ffmpeg: nil) == ["-f", "b", "-S", "res:540"])
        #expect(YtDlpEngine.formatArguments(for: .auto, height: 540, ffmpeg: nil) == ["-f", "b", "-S", "res:540"])
    }

    @Test("Adı verilmeden eklenen liste adresinden anlamlı ad; sayfa adreslerine dokunulmaz")
    func streamNames() {
        #expect(DownloadSource.streamName(for: "https://cdn.example/vod/noel-baba_filmi/master.txt") == "noel baba filmi")
        #expect(DownloadSource.streamName(for: "https://cdn.example/hls/konferans-2026.m3u8") == "konferans 2026")
        #expect(DownloadSource.streamName(for: "https://cdn.example/a1b2c3d4e5f6a7b8/1080/sublist_aud2.txt?t=1") == "cdn.example videosu")
        #expect(DownloadSource.streamName(for: "https://www.cdn.example/x/9f86d081884c7d65/index.m3u8") == "cdn.example videosu")
        #expect(DownloadSource.streamName(for: "https://cdn.example/avatar/master.m3u8") == "avatar")
        #expect(DownloadSource.streamName(for: "https://site.example/watch/123") == nil)
        #expect(DownloadSource.streamName(for: "https://www.youtube.com/master.m3u8") == nil)
        for generic in ["master", "index", "playlist", "sublist_2", "sublist_aud1", "chunklist_w123456", "video_1080p", "v720", "prog_index", "720p"] {
            #expect(DownloadSource.isGenericStreamName(generic), "\(generic)")
        }
        for meaningful in ["avatar", "videotutorial", "mediathek", "interview"] {
            #expect(!DownloadSource.isGenericStreamName(meaningful), "\(meaningful)")
        }
    }

    @Test("Eklentinin verdiği ad, kalite ve ses parçası indirmeye geçer ve listeyle birlikte kaydedilir")
    func storeKeepsChoice() throws {
        TestEnvironment.prepare()
        let archive = DownloadArchive(url: TestEnvironment.scratch().appendingPathComponent("downloads.json"))
        let store = DownloadStore(engine: RecordingEngine(), archive: archive)
        var request = DownloadRequest(url: "https://cdn.example/film/master.txt", quality: .p480)
        request.video = true
        request.saveAs = "Noel Baba Torba"
        request.height = 540
        request.audioTrack = AudioTrack(name: "Original", language: "en")
        store.add([request])
        // Bir de adı verilmeden eklenen liste.
        store.add([DownloadRequest(url: "https://cdn.example/noel-baba/master.m3u8")])

        let named = try #require(store.items.first { $0.url.hasSuffix("master.txt") })
        #expect(named.source == .video)
        #expect(named.preferredName == "Noel Baba Torba")
        #expect(named.videoHeight == 540)
        #expect(named.audioTrack == AudioTrack(name: "Original", language: "en"))
        let unnamed = try #require(store.items.first { $0.url.hasSuffix("master.m3u8") })
        #expect(unnamed.preferredName == "noel baba")

        let loaded = archive.load()
        let reloaded = try #require(loaded.first { $0.id == named.id })
        #expect(reloaded.videoHeight == 540)
        #expect(reloaded.audioTrack == AudioTrack(name: "Original", language: "en"))
        #expect(reloaded.preferredName == "Noel Baba Torba")
        #expect(reloaded.source == .video)
    }
}
