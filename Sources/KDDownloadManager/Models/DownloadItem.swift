import Foundation
import Observation

/// İndirmenin hangi motorla yapılacağını belirler.
enum DownloadSource: Equatable {
    case direct   // HTTP/HTTPS/FTP → aria2
    case video    // YouTube vb. → yt-dlp
    case torrent  // magnet / .torrent → aria2

    static let videoHostList: [String] = {
        let hosts = [
            "youtube.com", "youtu.be", "vimeo.com", "dailymotion.com", "twitch.tv",
            "twitter.com", "x.com", "instagram.com", "tiktok.com", "facebook.com"
        ]
        #if DEBUG
        // Denemelerde video yolunu (yt-dlp) YouTube'a gitmeden çalıştırmak için ek siteler.
        if let extra = ProcessInfo.processInfo.environment["KD_VIDEO_HOSTS"] {
            return hosts + extra.split(separator: ",").map(String.init)
        }
        #endif
        return hosts
    }()

    static func detect(_ link: String) -> DownloadSource {
        let lower = link.lowercased()
        if lower.hasPrefix("magnet:") || lower.hasSuffix(".torrent") {
            return .torrent
        }
        if let host = URL(string: lower)?.host,
           videoHostList.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return .video
        }
        // HLS/DASH akışları (eklentinin sayfalarda yakaladığı .m3u8/.mpd) parça parça iner; yt-dlp birleştirir.
        if let path = URL(string: lower)?.path, path.hasSuffix(".m3u8") || path.hasSuffix(".mpd") {
            return .video
        }
        return .direct
    }

    /// yt-dlp'ye verilecek adres. Girişsiz `vimeo.com/123` (ve gizli `vimeo.com/123/abc`) adreslerinde yt-dlp
    /// "web client only works when logged-in" diyerek videoyu bulamıyor; aynı video oynatıcı adresinden
    /// (player.vimeo.com) girişsiz iniyor. Vimeo'ya giriş yapılmışsa (çerezlerde "vimeo") adres değişmez.
    static func ytDlpAddress(for link: String, cookies: [BrowserCookie]?) -> String {
        guard let url = URL(string: link), let host = url.host?.lowercased(), host == "vimeo.com" || host == "www.vimeo.com",
              cookies?.contains(where: { $0.name == "vimeo" }) != true else { return link }
        let parts = url.path.split(separator: "/").map(String.init)
        guard (1...2).contains(parts.count), parts[0].allSatisfy(\.isNumber), !parts[0].isEmpty else { return link }
        if parts.count == 2 {
            guard parts[1].allSatisfy({ $0.isLetter || $0.isNumber }) else { return link }
            return "https://player.vimeo.com/video/\(parts[0])?h=\(parts[1])"
        }
        return "https://player.vimeo.com/video/\(parts[0])"
    }

    /// yt-dlp'nin özel olarak tanıdığı siteler (YouTube vb.); diğer sitelerde yt-dlp'ye referrer ve
    /// tarayıcı kimliği de verilir.
    static func isKnownVideoSite(_ link: String) -> Bool {
        guard let host = URL(string: link.lowercased())?.host else { return false }
        return videoHostList.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Akış listesi adresinden (HLS/DASH) dosya adı: "…/film-adi/master.txt" → "film adi". Listenin kendi adı
    /// anlamlıysa o ("konferans.m3u8" → "konferans"); "master", "index", "sublist_2" gibi anlamsızsa üstteki
    /// klasörlerden anlamlı olanı, o da yoksa "site.com videosu". Liste adresi değilse (sayfa) nil: yt-dlp
    /// sayfanın başlığını kendisi bulur.
    static func streamName(for link: String) -> String? {
        guard let url = URL(string: link), let host = url.host, !isKnownVideoSite(link) else { return nil }
        let components = url.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        guard let file = components.last, let dot = file.lastIndex(of: ".") else { return nil }
        let stem = String(file[..<dot])
        guard ["m3u8", "m3u", "mpd", "txt"].contains(file[file.index(after: dot)...].lowercased()) else { return nil }
        if !isGenericStreamName(stem) { return readable(stem) }
        if let folder = components.dropLast().reversed().first(where: { !isGenericStreamName($0) && !isGenericFolder($0) }) {
            return readable(folder)
        }
        return String(localized: "\(host.replacingOccurrences(of: "www.", with: "")) videosu")
    }

    /// Oynatıcıların ve sunucuların liste/klasör adları: video hakkında bir şey söylemiyor.
    static func isGenericStreamName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.count < 3 || lower.allSatisfy({ $0.isNumber || $0 == "p" }) { return true }
        if lower.allSatisfy(\.isHexDigit) && lower.count >= 12 { return true }
        if lower.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/) != nil { return true }
        // "master", "sublist_aud2", "chunklist_w123", "video_1080p", "index-v1-a1", "v720"…
        return lower.wholeMatch(of: /(master|index|playlist|manifest|main|prog_index|mono|stereo|source|default|live|chunklist|sublist|media|stream|video|hls|dash|output|list|tracks?|audio|subs?|segments?|init|iframes?|[va][0-9]+)([-_ .]?([0-9]+[a-z]{0,2}|[a-z]{1,5}[0-9]+|aud|audio|vid|video|subs?|hd|sd|[va]))*/) != nil
    }

    private static func isGenericFolder(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.count > 80 || !lower.contains(where: \.isLetter)
            || ["videos", "vod", "content", "cdn", "files", "static", "assets", "hls", "dash", "streams", "movies", "film", "films",
                "media", "uploads", "storage", "public", "embed", "player", "play", "watch"].contains(lower)
    }

    private static func readable(_ name: String) -> String {
        name.replacing(/[-_+.]+/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func looksLikeLink(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["http://", "https://", "ftp://", "magnet:"].contains { lower.hasPrefix($0) }
    }
}

enum DownloadStatus: Equatable {
    case queued
    case downloading
    /// İndirme bitti, dosya işleniyor (video ile sesi birleştirme, MP3'e dönüştürme). Bu sırada
    /// ilerleme bilgisi gelmiyor; hız 0 göründüğü için ayrı gösteriliyor.
    case processing
    case paused
    case completed
    case failed(String)
}

@MainActor
@Observable
final class DownloadItem: Identifiable {
    /// Kalıcı kimlik; uygulama yeniden açıldığında da aynı kalır (yt-dlp geçici klasörü buna bağlı).
    let id: UUID
    let url: String
    let source: DownloadSource
    /// İndirme sırasında değişebilir (sunucunun verdiği gerçek ad, uzantısı sonradan anlaşılan dosya);
    /// kategori de ona göre güncellenir. Videoda kategoriyi kalite belirliyor (video ya da sadece ses).
    var fileName: String {
        didSet {
            if source != .video, fileName != oldValue { category = DownloadCategory.forFile(named: fileName) }
        }
    }
    var category: DownloadCategory
    var totalBytes: Int64
    var downloadedBytes: Int64
    /// Anlık hız (bayt/sn).
    var speed: Int64 = 0
    /// Bu indirmeye özel hız sınırı (bayt/sn). nil = sınırsız.
    var speedLimit: Int64?
    var status: DownloadStatus
    /// İndirme bittiğinde dosyanın diskteki yeri.
    var destination: URL?
    /// İndirmenin yapıldığı klasör. Ayarlardaki klasör sonradan değişse de yarım dosya burada
    /// kaldığı için devam ederken bu kullanılır.
    var folder: URL
    /// Tarayıcıdan gelen istek bilgileri; giriş gerektiren indirmelerde sunucu bunları bekliyor.
    var referrer: String?
    /// Akış isteklerinin Origin başlığı (gömülü oynatıcının sitesi); bkz. `DownloadRequest.origin`.
    var origin: String?
    var userAgent: String?
    /// Çerezler güvenlik için diske yazılmaz; uygulama yeniden açılınca kaybolur.
    var cookies: String?
    /// Dosyaya verilecek ad: akış adresleri anlamsız ("index.m3u8", karma kod) olduğunda eklenti sayfanın
    /// başlığını gönderiyor. Normal dosyada uzantılı tam ad, videoda (yt-dlp) uzantısız.
    var preferredName: String?
    /// İndirmenin bittiği an (Tamamlanan'daki "Bugün 14:32" ve sıralama için).
    var completedAt: Date?
    /// HLS ana listesinden seçilen kalitenin tam yüksekliği ve ses parçası (eklentiden gelir).
    var videoHeight: Int?
    var audioTrack: AudioTrack?
    /// Video sitelerinde indirilecek kalite.
    var quality: VideoQuality = .auto {
        didSet {
            if source == .video { category = quality == .audio ? .music : .video }
        }
    }

    var progress: Double {
        // Boş (0 bayt) dosya da tamamlanınca %100.
        if status == .completed { return 1 }
        guard totalBytes > 0 else { return 0 }
        return min(Double(downloadedBytes) / Double(totalBytes), 1)
    }

    var isFailed: Bool {
        if case .failed = status { true } else { false }
    }

    /// Kalan süre (sn); hız ya da boyut bilinmiyorsa nil.
    var remainingSeconds: Double? {
        guard speed > 0, totalBytes > downloadedBytes else { return nil }
        return Double(totalBytes - downloadedBytes) / Double(speed)
    }

    init(
        id: UUID = UUID(),
        url: String,
        fileName: String? = nil,
        folder: URL = SettingsKey.downloadFolderURL,
        totalBytes: Int64 = 0,
        downloadedBytes: Int64 = 0,
        status: DownloadStatus = .queued,
        forceVideo: Bool = false
    ) {
        // Eklenti, yt-dlp'nin herhangi bir sitede video bulduğu sayfaları "video" olarak işaretleyebiliyor.
        let source = forceVideo ? .video : DownloadSource.detect(url)
        let name = fileName ?? Self.suggestedName(for: url, source: source)
        self.id = id
        self.folder = folder
        self.url = url
        self.source = source
        self.fileName = name
        self.category = source == .video ? .video : DownloadCategory.forFile(named: name)
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.status = status
    }

    /// Adresten çıkan ad temizlenir: magnet'in "dn=../../.zshrc"si ya da yüzde kodlu "/" klasörle birleşince klasörün
    /// dışını gösteriyordu ("Dosyasıyla sil" ve tamamlanma denetimleri yolu buradan kuruyor).
    private static func suggestedName(for url: String, source: DownloadSource) -> String {
        let name = DownloadStore.sanitizedFileName(rawName(for: url, source: source))
        guard name.isEmpty else { return name }
        return source == .torrent ? "Torrent" : String(localized: "İndirme")
    }

    private static func rawName(for url: String, source: DownloadSource) -> String {
        switch source {
        case .torrent:
            if let name = URLComponents(string: url)?.queryItems?.first(where: { $0.name == "dn" })?.value {
                return name
            }
            return URL(string: url)?.lastPathComponent ?? "Torrent"
        case .video:
            // Gerçek başlık yt-dlp'den gelecek.
            return String(localized: "\(Self.siteName(for: url)) videosu")
        case .direct:
            let name = URL(string: url)?.lastPathComponent ?? ""
            guard !name.isEmpty, name != "/" else { return String(localized: "İndirme") }
            return name.removingPercentEncoding ?? name
        }
    }

    /// "www.youtube.com" yerine "YouTube" gibi okunur site adı (bildirimde ve listede, başlık gelene kadar).
    private static func siteName(for url: String) -> String {
        let host = (URL(string: url)?.host ?? "").replacingOccurrences(of: "www.", with: "")
        let names = [
            "youtube.com": "YouTube", "youtu.be": "YouTube", "m.youtube.com": "YouTube",
            "vimeo.com": "Vimeo", "dailymotion.com": "Dailymotion", "twitch.tv": "Twitch",
            "twitter.com": "X", "x.com": "X", "instagram.com": "Instagram",
            "tiktok.com": "TikTok", "facebook.com": "Facebook"
        ]
        return names[host] ?? (host.isEmpty ? "Video" : host)
    }
}
