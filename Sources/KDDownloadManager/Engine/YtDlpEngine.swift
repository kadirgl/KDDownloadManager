import Foundation
import AppKit

/// YouTube vb. siteler için yt-dlp motoru. Her indirme ayrı bir yt-dlp süreci;
/// ilerleme `--progress-template` ile makinece okunur satırlar ("KDPROG {json}") olarak alınır.
/// Duraklatma süreci durdurur, devam etme yeniden başlatır (yt-dlp .part dosyasından sürdürür).
/// Hız sınırı değişince de süreç aynı şekilde yeni sınırla yeniden başlatılır.
/// Yarım dosyalar indirme başına ayrı bir geçici klasörde tutulur; indirme klasöründe
/// sadece bitmiş dosya görünür, iptalde de o klasörü silmek yeterli olur.
@MainActor
final class YtDlpEngine: DownloadEngine {
    private enum StopReason {
        case pause, cancel, restart
    }

    private final class Job {
        let process: Process
        /// Süreci biz durdurduysak nedeni; nil ise kendi kendine bitti.
        var stopReason: StopReason?

        /// Tarayıcı çerezleriyle mi çalıştırıldı (robot doğrulaması hatasını yorumlamak için).
        var usedCookies = false
        /// Parçalı indirme için aria2c'ye devredildi mi (başarısız olursa yerleşik indiriciyle denenir).
        var usedSegmented = false
        /// yt-dlp'nin indirme klasörüne taşıdığı dosya (KDFILE). İptal birleştirmenin sonuna denk gelirse dosya
        /// iptalden hemen önce taşınmış olabiliyor; iptal edilen indirmenin dosyası klasörde kalmasın.
        var movedFile: URL?

        init(process: Process) {
            self.process = process
        }
    }

    /// YouTube "robot olmadığınızı doğrulayın" diyerek reddettiği için çerez bekleyen indirmeler;
    /// eklentiden yeni çerezler gelince kendiliğinden yeniden denenir.
    private var awaitingCookies: Set<UUID> = []

    private var items: [UUID: DownloadItem] = [:]
    /// Başlamayı bekleyenler, ekleme sırasıyla.
    private var queue: [UUID] = []
    private var jobs: [UUID: Job] = [:]
    /// Parça dosyası → inen bayt. Video ve ses ayrı dosyalar olarak inip sonra birleşiyor.
    private var parts: [UUID: [String: Int64]] = [:]
    /// yt-dlp'nin indirme öncesi bildirdiği toplam boyut (tüm parçalar).
    private var expectedTotal: [UUID: Int64] = [:]
    /// aria2c ile inmekte olan parçanın baytı; aria2c yt-dlp'ye ilerleme bildirmiyor, kendi konsol
    /// satırlarından okunuyor.
    private var segmentedBytes: [UUID: Int64] = [:]
    /// Beklenen parça sayısı (görüntü + ses = 2) ve bitenler; hepsi bitince "birleştiriliyor".
    private var expectedParts: [UUID: Int] = [:]
    private var finishedParts: [UUID: Set<String>] = [:]
    /// Parçalı indirmesi başarısız olanlar; yt-dlp'nin kendi tek bağlantılı indiricisiyle sürer.
    private var singleConnection: Set<UUID> = []
    /// Parçası alınamayan akışta kaç kez kaldığı yerden sürdürüldü (bkz. `isMissingFragment`).
    private var fragmentResumes: [UUID: Int] = [:]

    private var maxConcurrent = SettingsKey.defaultMaxConcurrent
    private var globalLimit: Int64?

    init() {
        CookieVault.shared.observe { [weak self] site in
            self?.cookiesArrived(for: site)
        }
        // Uygulama kapanırken yt-dlp süreçleri sahipsiz kalıp inmeye devam etmesin.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Durumları değişmesin; liste "inmekte" olarak kaydedilip açılışta devam etsin.
                self?.jobs.values.forEach { job in
                    job.stopReason = .pause
                    ProcessTree.terminate(job.process.processIdentifier)
                }
            }
        }
    }

    // MARK: - DownloadEngine

    func start(_ item: DownloadItem) {
        items[item.id] = item
        enqueue(item)
    }

    func pause(_ item: DownloadItem) {
        queue.removeAll { $0 == item.id }
        item.setStatus(.paused)
        stop(item.id, reason: .pause)
    }

    func resume(_ item: DownloadItem) {
        // Önceki oturumdan kalıp bu oturumda hiç başlatılmamış olabilir.
        items[item.id] = item
        awaitingCookies.remove(item.id)
        enqueue(item)
    }

    private func cookiesArrived(for site: String) {
        for id in awaitingCookies {
            guard let item = items[id], CookieVault.site(of: item.url) == site,
                  case .failed = item.status else { continue }
            resume(item)
        }
    }

    func cancel(_ item: DownloadItem) {
        items[item.id] = nil
        awaitingCookies.remove(item.id)
        singleConnection.remove(item.id)
        fragmentResumes[item.id] = nil
        segmentedBytes[item.id] = nil
        expectedParts[item.id] = nil
        finishedParts[item.id] = nil
        queue.removeAll { $0 == item.id }
        expectedTotal[item.id] = nil
        parts[item.id] = nil
        // Süreç çalışıyorsa geçici klasör süreç kapanınca silinir.
        if jobs[item.id] != nil {
            stop(item.id, reason: .cancel)
        } else {
            Self.removeTemporaryFolder(for: item.id)
        }
    }

    func setSpeedLimit(_ limit: Int64?, for item: DownloadItem) {
        item.speedLimit = limit
        // Birleştirme (ffmpeg) sürerken hiçbir şey inmiyor; süreci kesmek birleştirmeyi bozardı.
        // Yeni sınır bir sonraki başlatmada uygulanır.
        guard item.status == .downloading else { return }
        stop(item.id, reason: .restart)
    }

    /// yt-dlp'de toplam sınır yok; bu değer her sürece ayrı ayrı uygulanır (indirmenin kendi sınırıyla
    /// en küçüğü). Genel sınırın süreçler arasında paylaştırılmasını `RoutingEngine` yapıyor.
    func setGlobalSpeedLimit(_ limit: Int64?) {
        guard globalLimit != limit else { return }
        globalLimit = limit
        // Pay, bir video birleştirmeye geçince de değişiyor; o süreç kesilmemeli (yalnızca inenler).
        jobs.keys.filter { items[$0]?.status == .downloading }.forEach { stop($0, reason: .restart) }
    }

    func setMaxConcurrent(_ count: Int) {
        maxConcurrent = count
        launchNext()
    }

    // MARK: - Süreç yönetimi

    private func enqueue(_ item: DownloadItem) {
        item.setStatus(.queued)
        if !queue.contains(item.id) {
            queue.append(item.id)
        }
        launchNext()
    }

    private func launchNext() {
        // Duraklatılıp hemen devam ettirilenin eski süreci kapanana kadar bekle; ikisi aynı dosyaya yazmasın.
        while jobs.count < maxConcurrent, let index = queue.firstIndex(where: { jobs[$0] == nil }) {
            let id = queue.remove(at: index)
            if let item = items[id] {
                launch(item)
            }
        }
    }

    private func stop(_ id: UUID, reason: StopReason) {
        guard let job = jobs[id] else { return }
        job.stopReason = reason
        let process = job.process
        let stopped = ProcessTree.terminate(process.processIdentifier)
        Task {
            try? await Task.sleep(for: .seconds(5))
            // Kapanmakta geciken aria2c'ler ve bu arada başlamış olabilecek alt süreçler (örn. ffmpeg).
            ProcessTree.killSurvivors(stopped)
            if process.isRunning { ProcessTree.terminate(process.processIdentifier, signal: SIGKILL) }
        }
    }

    private func launch(_ item: DownloadItem) {
        guard let binary = Executables.find("yt-dlp") else {
            item.setStatus(.failed(String(localized: "yt-dlp bulunamadı (brew install yt-dlp)")))
            return
        }
        let process = Process()
        process.executableURL = binary
        let cookies = CookieVault.shared.cookies(for: item.url)
        process.arguments = arguments(for: item, cookies: cookies)
        CookieVault.shared.requestIfNeeded(for: item.url)
        // Duraklatılan/düşen akış indirmesi yt-dlp'nin "kaldığı yer" kaydıyla değil, diskteki parçalardan sürer.
        Self.discardFragmentState(in: Self.temporaryFolder(for: item.id))
        var environment = Executables.environment
        // Boruya yazarken Python çıktıyı tamponluyor; satırlar geç ve toplu gelmesin.
        environment["PYTHONUNBUFFERED"] = "1"
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let exitCode = AsyncStream<Int32> { continuation in
            process.terminationHandler = { process in
                continuation.yield(process.terminationStatus)
                continuation.finish()
            }
        }

        do {
            try process.run()
        } catch {
            item.setStatus(.failed(error.localizedDescription))
            return
        }
        let job = Job(process: process)
        job.usedCookies = cookies != nil
        job.usedSegmented = process.arguments?.contains("--downloader") == true
        segmentedBytes[item.id] = 0
        finishedParts[item.id] = []
        jobs[item.id] = job
        item.setStatus(.downloading)

        // Hata mesajı stderr'de "ERROR: ..." satırı olarak geliyor; sonuncusunu sakla. DRM'li akışlarda yt-dlp her
        // zaman "DRM" demiyor (SAMPLE-AES, Widevine: işi ffmpeg'e bırakıyor, ffmpeg de anlamsız bir kodla düşüyor);
        // uyarılarından anlaşılır.
        let lastError = Task {
            var last: String?
            var drm = false
            for await line in errors.lines {
                if line.hasPrefix("ERROR:") {
                    last = line.dropFirst("ERROR:".count).trimmingCharacters(in: .whitespaces)
                }
                drm = drm || Self.indicatesDRM(line)
            }
            return drm && !(last.map(Self.indicatesDRM) ?? false) ? "DRM protected: " + (last ?? "") : last
        }
        Task {
            for await line in output.lines {
                for part in Self.outputLines(line) {
                    if part.hasPrefix("KDFILE ") { job.movedFile = URL(fileURLWithPath: String(part.dropFirst(7))) }
                    // Durdurulan sürecin son satırları duraklatılmış durumu ezmesin.
                    if items[item.id] != nil, job.stopReason == nil { handle(part, for: item) }
                }
            }
            var status: Int32 = -1
            for await code in exitCode {
                status = code
            }
            finish(item, job: job, status: status, error: await lastError.value)
        }
    }

    private func finish(_ item: DownloadItem, job: Job, status: Int32, error: String?) {
        jobs[item.id] = nil
        defer { launchNext() }
        // Çerez dosyası sadece süreç çalışırken dursun.
        try? FileManager.default.removeItem(at: Self.cookieFile(for: item.id))

        switch job.stopReason {
        case .cancel:
            Self.removeTemporaryFolder(for: item.id)
            // Birleştirme iptalden hemen önce bitip dosya taşınmışsa: Çöp Sepeti'ne (geri alınabilir).
            if let file = job.movedFile, FileManager.default.fileExists(atPath: file.path) {
                DownloadStore.moveToTrash(file)
            }
        case .pause:
            break
        case .restart:
            // Duraklatılmış ya da kaldırılmış değilse yeni ayarlarla kaldığı yerden sürdür (inen parçalar
            // korunuyor; birleştirmedeyken kesildiyse yt-dlp birleştirmeyi baştan yapar).
            if items[item.id] != nil, item.status == .downloading || item.status == .processing {
                launch(item)
            }
        case nil:
            guard items[item.id] != nil else { return }
            guard status == 0 else {
                if let error, Self.isBotCheck(error) {
                    // Çerezler gelince (ya da değişince, örn. YouTube'a giriş yapılınca) yeniden denenir.
                    awaitingCookies.insert(item.id)
                    CookieVault.shared.requestFresh(for: item.url)
                    item.setStatus(.failed(job.usedCookies
                        ? String(localized: "Site oturum doğrulaması istedi (robot ya da yaş kontrolü). Tarayıcıda siteye giriş yapın; indirme kendiliğinden yeniden denenecek.")
                        : String(localized: "Site oturum doğrulaması istedi; tarayıcı çerezleri bekleniyor. Eklenti bağlıysa bir dakika içinde yeniden denenecek.")))
                    return
                }
                if let error, Self.isMissingFragment(error), fragmentResumes[item.id, default: 0] < Self.maxFragmentResumes {
                    // Parça alınamadı (süresi dolan bağlantı, geçici 403/429); yeniden çalışınca liste taze alınır, inen
                    // parçalar diskten kullanılır (bkz. launch).
                    fragmentResumes[item.id, default: 0] += 1
                    if fragmentResumes[item.id, default: 0] >= Self.maxFragmentResumes {
                        // Son denemede parça atlanabilir; paralel indirmede atlama da "[Errno 2]" ile düşüyor, tek bağlantıyla iner.
                        singleConnection.insert(item.id)
                    }
                    launch(item)
                    return
                }
                if job.usedSegmented, !singleConnection.contains(item.id) {
                    // Bazı siteler paralel bağlantılara izin vermiyor (403/429); tek bağlantıyla sürdür.
                    singleConnection.insert(item.id)
                    launch(item)
                    return
                }
                item.setStatus(.failed(ErrorText.ytDlp(error, exitCode: status)))
                return
            }
            if let path = item.destination?.path,
               let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64 {
                item.totalBytes = size
            }
            item.totalBytes = max(item.totalBytes, item.downloadedBytes)
            item.downloadedBytes = item.totalBytes
            parts[item.id] = nil
            fragmentResumes[item.id] = nil
            expectedTotal[item.id] = nil
            segmentedBytes[item.id] = nil
            expectedParts[item.id] = nil
            finishedParts[item.id] = nil
            Self.removeTemporaryFolder(for: item.id)
            item.setStatus(.completed)
        }
    }

    // MARK: - yt-dlp çıktısı

    /// yt-dlp'nin DRM'li (ya da indiremeyeceği biçimde şifreli) akış uyarıları: FairPlay/PlayReady/Widevine için
    /// "DRM protected", SAMPLE-AES gibi standart dışı şifrelemede "Unsupported features have been detected" (bu uyarı
    /// yalnızca METHOD=AES-128 dışındaki #EXT-X-KEY'lerde çıkıyor; canlı yayınlar başka bir uyarı veriyor).
    nonisolated static func indicatesDRM(_ line: String) -> Bool {
        line.localizedCaseInsensitiveContains("DRM protected") || line.contains("Unsupported features have been detected")
    }

    /// "Sign in to confirm you’re not a bot", "Sign in to confirm your age" ve benzerleri;
    /// hepsi tarayıcı oturumunun çerezleriyle aşılıyor.
    static let maxFragmentResumes = 3
    /// Parça denemeleri arasındaki bekleme (1, 2, 4, 5, 5… sn). Testler kısaltıyor.
    static var fragmentRetrySleep = "fragment:exp=1:5"

    /// yt-dlp bir HLS/DASH parçasını denemeler bitince alamadı: "fragment 31 not found, unable to continue"
    /// (--abort-on-unavailable-fragments); paralel indirmede "write to closed file" ya da
    /// "[Errno 2] No such file or directory: '….part-Frag297'". Tamamlanan görüntü/ses ve inen parçalar duruyor.
    nonisolated static func isMissingFragment(_ message: String) -> Bool {
        (message.contains("-Frag") && (message.contains("Errno 2") || message.localizedCaseInsensitiveContains("No such file")))
            || (message.hasPrefix("fragment ") && message.hasSuffix("unable to continue"))
            || message.contains("write to closed file")
    }

    private static func isBotCheck(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("not a bot") || lower.contains("confirm you")
    }

    private static func cookieFile(for id: UUID) -> URL {
        temporaryFolder(for: id).appendingPathComponent("cookies.txt")
    }

    private func arguments(for item: DownloadItem, cookies: [BrowserCookie]?) -> [String] {
        var arguments = [
            "--no-playlist",
            "--newline",
            // --print sessiz moda geçiriyor; ilerleme satırlarını yine de istiyoruz.
            "--progress",
            // Varsayılan her parçada satır yazıyor (saniyede onlarca); yarım saniyede bir yeter.
            "--progress-delta", "0.5",
            "--no-simulate",
            "-P", item.folder.path,
            "-P", "temp:" + Self.temporaryFolder(for: item.id).path,
            // Yakalanan akışlarda yt-dlp'nin bulduğu başlık "index"/"master" gibi oluyor; sayfanın başlığı kullanılır.
            // Başlık bayt olarak kısaltılır (".180B"): uzun Türkçe/Japonca başlıklarda dosya adı macOS'un
            // 255 bayt sınırını aşıp indirme "File name too long" hatasıyla düşüyordu.
            "-o", (item.preferredName.map { $0.replacingOccurrences(of: "%", with: "%%") } ?? "%(title).180B") + ".%(ext)s",
            "--print",
            "before_dl:KDINFO %(.{title,filesize,filesize_approx,requested_formats.:.filesize,requested_formats.:.filesize_approx})j",
            "--print", "after_move:KDFILE %(filepath)s",
            "--progress-template",
            "download:KDPROG %(progress.{status,downloaded_bytes,total_bytes,total_bytes_estimate,speed,filename})j"
        ]
        arguments += Self.formatArguments(for: item.quality, height: item.videoHeight, audioTrack: item.audioTrack,
                                          ffmpeg: Executables.find("ffmpeg"))
        arguments += Executables.javaScriptRuntimeArguments
        if let cookies, (try? CookieVault.writeNetscapeFile(cookies, to: Self.cookieFile(for: item.id))) != nil {
            arguments += ["--cookies", Self.cookieFile(for: item.id).path]
        }
        arguments += segmentedArguments(for: item)
        // HLS/DASH parçası alınamazsa yt-dlp onu sessizce atlıyordu (videoda boşluk) ya da paralel indirmede "[Errno 2]"
        // ile düşüyordu. Önce birkaç saniye arayla yeniden denenir; yine alınamazsa indirme durur ve motor kaldığı yerden
        // sürdürür (liste taze alınır). Son denemede atlamaya izin verilir: küçük bir boşlukla da olsa dosya iner.
        arguments += ["--retry-sleep", Self.fragmentRetrySleep]
        // İnen parçalar birleştirildikten sonra da diskte kalır: durdurulan indirme bunlardan sürer (discardFragmentState).
        // Görüntü/ses bitince parçaları silinir (removeFragments).
        arguments += ["--keep-fragments"]
        if fragmentResumes[item.id, default: 0] < Self.maxFragmentResumes {
            arguments += ["--abort-on-unavailable-fragments"]
        }
        if !DownloadSource.isKnownVideoSite(item.url) {
            // Diğer siteler videoyu genelde ancak sayfanın kendisinden gelmiş gibi görünen isteklere veriyor.
            if let referrer = item.referrer { arguments += ["--referer", referrer] }
            // Başka siteden gömülen oynatıcının akışı: sunucu listeyi, anahtarı ve parçaları oynatıcının Origin'iyle veriyor.
            // yt-dlp bu başlığı bütün isteklere (parçalı indirmede aria2c'ye de) ekliyor.
            if let origin = item.origin { arguments += ["--add-header", "Origin:" + origin] }
            if let userAgent = item.userAgent { arguments += ["--user-agent", userAgent] }
        }
        let limits = [item.speedLimit, globalLimit].compactMap { $0 }
        if let limit = limits.min() {
            // Parçalı indirmede aria2c'ye --max-overall-download-limit olarak geçiyor.
            arguments += ["--limit-rate", String(limit)]
        }
        return arguments + ["--", DownloadSource.ytDlpAddress(for: item.url, cookies: cookies)]
    }

    /// Parçalı indirme: YouTube gibi siteler her bağlantıyı ayrı yavaşlattığı için video, gömülü
    /// aria2c ile Ayarlar'daki sayıda paralel bağlantıyla indirilir. Parça parça gelen akışlarda
    /// (HLS/DASH) yt-dlp'nin kendi paralel parça indirmesi kullanılır. aria2c, uygulama kapanırsa
    /// (çökse bile) kendiliğinden durur.
    private func segmentedArguments(for item: DownloadItem) -> [String] {
        let connections = singleConnection.contains(item.id) ? 1 : SettingsKey.connectionCount
        var arguments = ["--concurrent-fragments", String(connections)]
        guard connections > 1, Executables.find("aria2c") != nil else {
            return arguments
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        arguments += [
            "--downloader", "aria2c",
            "--downloader-args",
            "aria2c:-x\(connections) -s\(connections) -j\(connections) -k1M --stop-with-process=\(pid) --summary-interval=1"
        ]
        return arguments
    }

    /// Kaliteye göre biçim seçimi. Görüntü ve ses ayrı inip ffmpeg ile MP4'te birleşir.
    /// `height`: HLS ana listesinden seçilen kalitenin tam yüksekliği (540p gibi basamak dışı kaliteler için).
    /// `audioTrack`: HLS'te birden fazla ses parçası varsa (dublaj / orijinal) istenen; önce adıyla, sonra
    /// diliyle aranır, bulunamazsa en iyi ses.
    static func formatArguments(for quality: VideoQuality, height: Int? = nil, audioTrack: AudioTrack? = nil,
                                ffmpeg: URL?) -> [String] {
        let resolution = height.map(String.init) ?? quality.rawValue
        guard let ffmpeg else {
            // ffmpeg yoksa birleştirme/dönüştürme gerektirmeyen tek dosyalık biçimler.
            switch quality {
            case .audio: return ["-f", "ba[ext=m4a]/ba/b"]
            case .auto: return ["-f", "b"] + (height.map { ["-S", "res:\($0)"] } ?? [])
            default: return ["-f", "b", "-S", "res:\(resolution)"]
            }
        }
        let tools = ["--ffmpeg-location", ffmpeg.path]
        let audio = audioSelectors(audioTrack)
        let video = (audio.map { "bv*+\($0)" } + ["bv*+ba", "b"]).joined(separator: "/")
        switch quality {
        case .audio:
            return tools + ["-f", (audio + ["ba", "b"]).joined(separator: "/"), "-x", "--audio-format", "mp3", "--audio-quality", "0"]
        case .auto where height == nil:
            // Mac'te QuickTime'ın açabildiği H.264/AAC'nin en iyisi.
            return tools + ["-f", video, "-S", "vcodec:h264,res,acodec:aac", "--merge-output-format", "mp4"]
        default:
            // Seçilen yüksekliği aşmayan en iyi çözünürlük; o çözünürlükte H.264 varsa o tercih edilir.
            // 1080p üstü YouTube'da genelde VP9/AV1'dir (IINA/VLC oynatır, QuickTime oynatmayabilir).
            return tools + ["-f", video, "-S", "res:\(resolution),vcodec:h264,acodec:aac", "--merge-output-format", "mp4"]
        }
    }

    /// Ses parçasını seçen yt-dlp süzgeçleri: HLS'teki NAME yt-dlp'de `format_note`, LANGUAGE `language` oluyor.
    /// Aynı adlı birkaç parça varsa (aynı ses, farklı kodek) yt-dlp adın sonuna ", low"/", high" ekliyor; ad bu
    /// yüzden kalıpla aranır ("English", "English, high" eşleşir; "Türkçe" "Türkçe Dublaj"ı eşleştirmez).
    static func audioSelectors(_ track: AudioTrack?) -> [String] {
        guard let track else { return [] }
        var selectors: [String] = []
        let name = String(track.name.unicodeScalars.filter { $0.value >= 0x20 && $0 != "\u{7F}" }.prefix(120))
            .trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
            let pattern = name.map { #"\^$.|?*+()[]{}"#.contains($0) ? "\\\($0)" : String($0) }.joined()
            let quoted = pattern.replacingOccurrences(of: "\"", with: "\\\"")
            selectors.append("ba[format_note~=\"^\(quoted)(, .*)?$\"]")
        }
        let language = track.language.trimmingCharacters(in: .whitespaces)
        if !language.isEmpty, language.count <= 35, language.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) {
            selectors.append("ba[language=\(language)]")
        }
        return selectors
    }

    /// Uygulamanın yt-dlp'ye yazdırdığı satır başları.
    nonisolated static let markers = ["KDINFO ", "KDPROG ", "KDFILE "]

    /// Bir çıktı satırını ayrı mesajlara böler. aria2c son ilerleme satırını bazen satır sonu koymadan bırakıyor
    /// (Windows'ta her parçanın sonunda); yt-dlp'nin "parça bitti" mesajı aynı satıra yapışıyordu:
    /// `[#caef46 70MiB/77MiB(91%) …]KDPROG {"status": "finished", …}`. Satır aria2 ilerlemesi sanılıp mesaj
    /// kaybolunca indirilen miktar ikinci parçada sıfıra düşüyor, indirme baştan başlamış gibi görünüyordu.
    /// Yalnızca araç çıktısı satırları ("[#…]", "[download]" gibi) bölünür, o da bir kez: uygulamanın kendi
    /// mesajlarının içi (videonun başlığı) olduğu gibi kalır.
    nonisolated static func outputLines(_ line: String) -> [String] {
        guard line.hasPrefix("["),
              let found = markers.compactMap({ line.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) else {
            return [line]
        }
        let head = String(line[..<found.lowerBound])
        let tail = String(line[found.lowerBound...])
        return head.trimmingCharacters(in: .whitespaces).isEmpty ? [tail] : [head, tail]
    }

    private func handle(_ line: String, for item: DownloadItem) {
        if line.hasPrefix("[#") {
            handleSegmentedProgress(line, for: item)
            return
        }
        guard let space = line.firstIndex(of: " ") else { return }
        let tag = line[..<space]
        let payload = String(line[line.index(after: space)...])

        switch tag {
        case "KDINFO":
            guard let info = Self.decode(payload) else { return }
            // Ad eklentiden (videonun adı) ya da kullanıcıdan geldiyse yt-dlp'nin bulduğu "master" gibi başlık onu ezmez.
            if item.preferredName == nil, let title = info["title"]?.stringValue, item.fileName != title {
                item.fileName = title
            }
            // Görüntü + ses ayrı biçimlerse boyutları ayrı geliyor; kesin boyut yoksa tahmini kullan.
            let exact = info["requested_formats.:.filesize"]?.arrayValue ?? []
            let approx = info["requested_formats.:.filesize_approx"]?.arrayValue ?? []
            let requested = (0..<max(exact.count, approx.count)).reduce(Int64(0)) { sum, index in
                sum + (exact[safe: index]?.int64Value ?? approx[safe: index]?.int64Value ?? 0)
            }
            expectedParts[item.id] = max(1, max(exact.count, approx.count))
            let total = requested > 0
                ? requested
                : info["filesize"]?.int64Value ?? info["filesize_approx"]?.int64Value ?? 0
            if total > 0 {
                expectedTotal[item.id] = total
                item.totalBytes = total
            }

        case "KDPROG":
            guard let progress = Self.decode(payload),
                  let file = progress["filename"]?.stringValue else { return }
            let state = progress["status"]?.stringValue
            var itemParts = parts[item.id, default: [:]]
            itemParts[file] = progress["downloaded_bytes"]?.int64Value ?? itemParts[file] ?? 0
            parts[item.id] = itemParts
            if state == "finished" {
                if finishedParts[item.id, default: []].insert(file).inserted {
                    Task.detached(priority: .utility) { Self.removeFragments(of: URL(fileURLWithPath: file)) }
                }
                segmentedBytes[item.id] = 0
            }
            let downloaded = itemParts.values.reduce(0, +) + segmentedBytes[item.id, default: 0]
            if item.downloadedBytes != downloaded { item.downloadedBytes = downloaded }

            if expectedTotal[item.id] == nil,
               let partTotal = progress["total_bytes"]?.int64Value ?? progress["total_bytes_estimate"]?.int64Value {
                // Toplam baştan bilinmiyorsa: biten parçalar + bu parçanın boyutu.
                item.totalBytes = item.downloadedBytes - (itemParts[file] ?? 0) + partTotal
            }
            if finishedParts[item.id, default: []].count >= expectedParts[item.id, default: 1] {
                // Bütün parçalar indi; şimdi birleştirme/dönüştürme var, ilerleme bilgisi gelmeyecek.
                item.setStatus(.processing)
            } else {
                // yt-dlp her parçanın başında hızı "bilinmiyor" bildiriyor; o an 0 göstermek yerine son
                // bilinen hız korunur.
                item.setStatus(.downloading, speed: progress["speed"]?.int64Value ?? item.speed)
            }

        case "KDFILE":
            let url = URL(fileURLWithPath: payload)
            item.destination = url
            item.fileName = url.lastPathComponent

        default:
            break
        }
    }

    /// aria2c'nin her saniye yazdığı satır: "[#24f96e 2.0MiB/29MiB(7%) CN:8 DL:1.0MiB ETA:26s]".
    private func handleSegmentedProgress(_ line: String, for item: DownloadItem) {
        guard let match = line.firstMatch(of: Self.readoutPattern),
              let done = Self.bytes(match.1, match.2) else { return }
        segmentedBytes[item.id] = done
        let finished = parts[item.id, default: [:]].values.reduce(0, +)
        if item.downloadedBytes != finished + done { item.downloadedBytes = finished + done }
        if expectedTotal[item.id] == nil, let partTotal = Self.bytes(match.3, match.4) {
            item.totalBytes = finished + partTotal
        }
        let speed = line.firstMatch(of: Self.speedPattern).flatMap { Self.bytes($0.1, $0.2) }
        item.setStatus(.downloading, speed: speed ?? item.speed)
    }

    private nonisolated(unsafe) static let readoutPattern = #/\[#\w+ ([\d.]+)([KMGT]?i?B)/([\d.]+)([KMGT]?i?B)/#
    private nonisolated(unsafe) static let speedPattern = #/DL:([\d.]+)([KMGT]?i?B)/#

    private static func bytes(_ value: Substring, _ unit: Substring) -> Int64? {
        guard let number = Double(value) else { return nil }
        let multiplier: Double = switch unit {
        case "KiB": 1024
        case "MiB": 1_048_576
        case "GiB": 1_073_741_824
        case "TiB": 1_099_511_627_776
        default: 1
        }
        return Int64(number * multiplier)
    }

    private static func decode(_ json: String) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    /// Yarım parçaların (.part, .ytdl, "-Frag" dosyaları, birleştirilmemiş görüntü/ses) tutulduğu,
    /// bu indirmeye özel klasör. Bitince yt-dlp sonucu indirme klasörüne taşır.
    private static func temporaryFolder(for id: UUID) -> URL {
        var caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        #if DEBUG
        // Testler gerçek önbellek klasörüne dokunmasın.
        if let support = ProcessInfo.processInfo.environment["KD_SUPPORT_DIR"], !support.isEmpty {
            caches = URL(fileURLWithPath: support, isDirectory: true).appendingPathComponent("Caches", isDirectory: true)
        }
        #endif
        return caches.appendingPathComponent("KDDownloadManager/yt-dlp/\(id.uuidString)", isDirectory: true)
    }

    /// Yarım kalan HLS/DASH indirmesinin "kaldığı yer" kaydını (.ytdl) ve birleştirilmiş kısmını (.part) siler; yt-dlp
    /// o görüntüyü/sesi --keep-fragments ile diskte duran parçalardan (.part-FragN) ağa çıkmadan yeniden birleştirir,
    /// yalnızca eksik parçaları indirir. Kayıt .part ile tutarlı olmayabiliyor: paralel parça indirmesinde parça numarası
    /// iş parçacıkları arasındaki yarışla ileri yazılıyor (parçalar atlanır), durdurma veri yazıldıktan sonra ama kayıt
    /// güncellenmeden gelirse parça iki kez ekleniyor; "[Errno 2]"/"write to closed file" ile düşünce son parça .part'a
    /// hiç yazılmamış olabiliyor. Sonuç "tamamlandı" görünen ama saniyelerce eksik ya da tekrarlı video/ses oluyordu.
    /// Parça dosyaları ise tamamı inince adlandırıldığı için her zaman güvenilir.
    nonisolated static func discardFragmentState(in folder: URL) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasSuffix(".ytdl") {
            try? manager.removeItem(at: folder.appendingPathComponent(name))
            try? manager.removeItem(at: folder.appendingPathComponent(String(name.dropLast(".ytdl".count)) + ".part"))
        }
    }

    /// Bitmiş görüntünün/sesin --keep-fragments ile tutulan parçalarını siler (yer kaplamasınlar).
    nonisolated static func removeFragments(of track: URL) {
        let folder = track.deletingLastPathComponent()
        let prefix = track.lastPathComponent + ".part-Frag"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Listede olmayan indirmelerin geçici klasörleri: uygulama zorla kapanınca (çökme, yeniden
    /// başlatma) temizlenmeden kalıyorlar. Açılışta bir kez silinir.
    nonisolated static func removeOrphanedTemporaryFolders(keeping ids: Set<UUID>) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let root = caches.appendingPathComponent("KDDownloadManager/yt-dlp", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            // Listede kalan (duraklatılmış) indirmenin klasöründe yarım parçalar kalır; çerez dosyası ise yalnızca süreç
            // çalışırken durmalı (uygulama zorla kapandıysa silinmemiş olabilir).
            try? FileManager.default.removeItem(at: ids.contains(id) ? folder.appendingPathComponent("cookies.txt") : folder)
        }
    }

    private static func removeTemporaryFolder(for id: UUID) {
        try? FileManager.default.removeItem(at: temporaryFolder(for: id))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
