import Foundation

/// aria2 ve yt-dlp'nin İngilizce hata metinlerini satırda ve bildirimde gösterilecek Türkçe, kısa
/// açıklamalara çevirir. Tanınmayan hata olduğu gibi gösterilir (bilgi kaybolmasın).
enum ErrorText {
    /// aria2 ve yt-dlp'nin metinleri İngilizce: büyük/küçük harf, sistemin diline bakılmadan yok sayılır.
    /// Önceden localizedCaseInsensitiveContains'ti; Türkçe dilli sistemde "I" ↔ "ı" eşleştiği için ör. "PRIVATE VIDEO"
    /// "Private video" kuralına uymuyordu (QA Faz 7, KDDM-S-013; Windows zaten OrdinalIgnoreCase).
    static func has(_ message: String, _ needle: String) -> Bool {
        message.range(of: needle, options: .caseInsensitive) != nil
    }

    /// aria2'nin hata kodu (https://aria2.github.io/manual/en/html/aria2c.html#exit-status) ve metni.
    static func aria2(code: String?, message: String?, remaining: Int64?) -> String {
        let message = message ?? ""
        if code == "9" || has(message, "No space left")
            || has(message, "not enough disk space") {
            return diskFull(remaining: remaining)
        }
        if isCertificateError(message) {
            return String(localized: "Sunucunun güvenlik sertifikası geçersiz ya da güvenilmiyor; indirme güvenli değil")
        }
        if let status = httpStatus(in: message) {
            return http(status)
        }
        switch code {
        case "2": return String(localized: "Bağlantı zaman aşımına uğradı")
        case "3": return String(localized: "Dosya sunucuda bulunamadı (404)")
        case "5": return String(localized: "Sunucu çok yavaş yanıt verdi")
        case "6": return String(localized: "Ağ bağlantısı koptu")
        case "8": return String(localized: "Sunucu kaldığı yerden devam etmeyi desteklemiyor")
        case "13": return String(localized: "Aynı adla bir dosya zaten var")
        case "15", "16", "17", "18": return String(localized: "Dosya diske yazılamadı (klasör izni ya da disk sorunu)")
        case "19": return String(localized: "Sunucu bulunamadı; internet bağlantınızı kontrol edin")
        case "22": return String(localized: "Sunucu geçersiz bir yanıt verdi")
        case "23": return String(localized: "Çok fazla yönlendirme")
        case "24": return String(localized: "Giriş gerekiyor (yetkilendirme başarısız)")
        case "26", "27": return String(localized: "Torrent dosyası ya da magnet linki bozuk")
        case "29": return String(localized: "Sunucu şu an çok yoğun; biraz sonra tekrar deneyin")
        case "32": return String(localized: "Dosya doğrulanamadı (sağlama toplamı tutmuyor)")
        default:
            // aria2'nin bütün denemeler bitince verdiği İngilizce özet; bağlantı sürekli kesildiğinde geliyor.
            if message.contains("No URI available") { return String(localized: "Sunucuyla bağlantı tekrar tekrar koptu; biraz sonra yeniden deneyin") }
            return message.isEmpty ? String(localized: "İndirme başarısız") : message
        }
    }

    /// TLS doğrulaması başarısız (kendinden imzalı, süresi dolmuş, güvenilmeyen sertifika). Beklemekle düzelmez;
    /// yeniden denenmez. aria2 macOS'ta "Invalid certificate chain", Windows'ta "SSL/TLS handshake failure: … (80090325)".
    static func isCertificateError(_ message: String) -> Bool {
        message.contains("SSL/TLS handshake") || has(message, "certificate")
    }

    /// yt-dlp'nin son "ERROR:" satırı.
    static func ytDlp(_ message: String?, exitCode: Int32) -> String {
        guard let message, !message.isEmpty else { return String(localized: "Video indirilemedi (kod \(exitCode))") }
        let rules: [(needles: [String], text: String)] = [
            (["No space left"], diskFull(remaining: nil)),
            (["DRM protected"], String(localized: "Video DRM ile korunuyor; indirilemez")),
            // yt-dlp, alınamayan HLS/DASH parçasında "[Errno 2] … .part-Frag297" ile duruyor.
            (["part-Frag", "unable to continue", "write to closed file"], String(localized: "Videonun bir parçası sunucudan alınamadı; yeniden deneyin, kaldığı yerden sürer")),
            (["Unsupported URL"], String(localized: "Bu sayfada indirilebilir video bulunamadı")),
            (["Private video"], String(localized: "Video gizli; yalnızca sahibi izleyebilir")),
            (["members-only", "Join this channel"], String(localized: "Video yalnızca kanal üyelerine açık")),
            (["Premieres in", "live event will begin", "This live event"], String(localized: "Canlı yayın ya da gösterim henüz başlamadı")),
            (["not available in your country", "geo restrict", "geo-restricted"], String(localized: "Video bu ülkede kullanılamıyor")),
            (["Video unavailable", "This video is unavailable", "has been removed", "no longer available"],
             String(localized: "Video kullanılamıyor ya da kaldırılmış")),
            (["Requested format is not available"], String(localized: "İstenen kalite bu videoda yok; Otomatik'i deneyin")),
            (["ffmpeg", "Postprocessing", "Conversion failed"], String(localized: "Video birleştirilemedi (ffmpeg)")),
            // Vimeo "web client only works when logged-in", Instagram "login required", Reddit… Eklenti tarayıcının
            // çerezlerini gönderdiği için Chrome'dan indirmek çalışıyor.
            (["logged-in", "logged in", "login required", "account credentials", "authentication is required"],
             String(localized: "Video giriş gerektiriyor; sayfayı Chrome'da açıp eklentiyle indirin")),
            // DNS sunucusu cevap verdi ama adres yok (yt-dlp'nin tarayıcı gibi açtığı siteler için curl/c-ares: Vimeo,
            // Instagram, TikTok…). Bazı modemler ve sanal makine ağları tarayıcı çalışırken böyle yapıyor.
            (["answer with no data"], String(localized: "DNS sunucusu sitenin adresini vermedi; site tarayıcıda açılıyorsa başka bir DNS sunucusu (ör. 1.1.1.1) deneyin")),
            (["Unable to download webpage", "Failed to resolve", "nodename nor servname", "Name or service not known",
              "Connection refused", "Network is unreachable"], String(localized: "Siteye bağlanılamadı; internet bağlantınızı kontrol edin")),
            (["timed out"], String(localized: "Bağlantı zaman aşımına uğradı")),
        ]
        // Sunucu cevap verip reddettiyse ("Unable to download webpage: HTTP Error 403") bağlantı sorunu değil; kod
        // gösterilir (Referer/Origin isteyen akış sunucuları böyle reddediyor).
        if !has(message, "DRM protected"), message.contains("HTTP Error"),
           let status = httpStatus(in: message) {
            return http(status)
        }
        for rule in rules where rule.needles.contains(where: { has(message, $0) }) {
            return rule.text
        }
        if let status = httpStatus(in: message) {
            return http(status)
        }
        // "[youtube] abc123: ..." önekini at.
        if let range = message.range(of: #"^\[[^\]]+\] [^:]+: "#, options: .regularExpression) {
            return String(message[range.upperBound...])
        }
        return message
    }

    static func diskFull(remaining: Int64?) -> String {
        guard let remaining, remaining > 0 else { return String(localized: "Diskte yer kalmadı") }
        return String(localized: "Diskte yer kalmadı · \(ByteFormat.size(remaining)) gerekli")
    }

    private static func http(_ status: Int) -> String {
        switch status {
        case 401: String(localized: "Giriş gerekiyor (401)")
        case 403: String(localized: "Sunucu erişime izin vermedi (403); bağlantının süresi dolmuş olabilir")
        case 404: String(localized: "Dosya sunucuda bulunamadı (404)")
        case 410: String(localized: "Dosya sunucudan kaldırılmış (410)")
        case 416: String(localized: "Sunucu kaldığı yerden devam etmeyi kabul etmedi (416)")
        case 429: String(localized: "Sunucu çok fazla istek dedi (429); biraz sonra tekrar deneyin")
        case 500..<600: String(localized: "Sunucu hatası (\(status)); biraz sonra tekrar deneyin")
        default: String(localized: "Sunucu isteği reddetti (\(status))")
        }
    }

    /// "status=404" (aria2) ya da "HTTP Error 404" (yt-dlp).
    private static func httpStatus(in message: String) -> Int? {
        for pattern in [#"status=(\d{3})"#, #"HTTP Error (\d{3})"#] {
            if let range = message.range(of: pattern, options: .regularExpression) {
                let digits = message[range].filter(\.isNumber)
                if let code = Int(digits.suffix(3)) { return code }
            }
        }
        return nil
    }
}
