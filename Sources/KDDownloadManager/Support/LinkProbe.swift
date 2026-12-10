import Foundation

/// Link ekle'de indirmeden önce bağlantıyı denetler: dosya için sunucuya başlıkları isteyip adı, boyutu
/// ve parçalı indirmeyi destekleyip desteklemediğini; video için yt-dlp'den başlığı ve kaliteleri öğrenir.
enum LinkProbe {
    struct FileInfo: Sendable {
        var name: String?
        var size: Int64?
        /// Sunucu parça (Range) istemeyi destekliyor: parçalı iner, kaldığı yerden devam eder.
        var resumable: Bool
        /// Adres dosya değil bir web sayfası (HTML) döndürüyor.
        var isWebPage = false
    }

    enum Outcome: Sendable {
        case file(FileInfo)
        case video(VideoFormats)
        /// Video bilgisi alınamadı; indirme sırasında yeniden denenir (örn. YouTube çerez bekliyor).
        /// Video bilgisi alınamadı; yt-dlp bir sebep verdiyse o (giriş gerekli, DNS…).
        case videoUnknown(String?)
        /// Link açılamadı; indirmek anlamsız.
        case invalid(String)
        /// Sunucu bir şey söyledi ama indirme yine de denenebilir (403, 5xx).
        case warning(String)
    }

    static let timeout: TimeInterval = 10

    static func check(_ link: String) async -> Outcome {
        switch DownloadSource.detect(link) {
        case .video:
            let cookies = await MainActor.run { CookieVault.shared.cookies(for: link) }
            do {
                let formats = try await VideoFormats.fetch(link, cookies: cookies)
                return formats.options.isEmpty ? .videoUnknown(nil) : .video(formats)
            } catch let error as VideoFormats.FetchError where error.specific {
                return .videoUnknown(error.message)
            } catch {
                return .videoUnknown(nil)
            }
        case .direct:
            let outcome = await file(link)
            // Listede olmayan sitelerin sayfaları (TED, Reddit, Bilibili, haber siteleri…): dosya olarak indirilirse
            // videonun yerine sayfanın HTML'i iniyordu. Sayfada yt-dlp'nin bulduğu video indirilir.
            guard case .file(let info) = outcome, info.isWebPage else { return outcome }
            if let formats = try? await VideoFormats.fetch(link), !formats.options.isEmpty {
                return .video(formats)
            }
            return .invalid(String(localized: "Bu adres bir web sayfası ve içinde indirilecek bir video bulunamadı. Video giriş gerektiriyorsa sayfayı Chrome'da açıp eklentiyle indir."))
        case .torrent:
            return .file(FileInfo(name: nil, size: nil, resumable: true))
        }
    }

    /// Sadece başlıklar okunur: ilk bayt istenir, gövde beklenmeden bağlantı kapatılır.
    private static func file(_ link: String) async -> Outcome {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased() else {
            return .invalid(String(localized: "Adres eksik ya da hatalı görünüyor."))
        }
        guard scheme == "http" || scheme == "https" else {
            // FTP vb. aria2 indirebiliyor ama burada denetlenemiyor.
            return .file(FileInfo(name: url.lastPathComponent, size: nil, resumable: false))
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let response: HTTPURLResponse
        do {
            let (bytes, received) = try await URLSession.shared.bytes(for: request)
            bytes.task.cancel()
            guard let http = received as? HTTPURLResponse else { return .warning(String(localized: "Sunucu beklenmedik bir yanıt verdi.")) }
            response = http
        } catch let error as URLError {
            switch error.code {
            case .timedOut: return .warning(String(localized: "Sunucu yanıt vermiyor."))
            case .cannotFindHost, .dnsLookupFailed: return .invalid(String(localized: "Sunucu bulunamadı. Adresi kontrol edip tekrar dene."))
            case .notConnectedToInternet: return .warning(String(localized: "İnternet bağlantısı yok."))
            case .unsupportedURL, .badURL: return .invalid(String(localized: "Adres eksik ya da hatalı görünüyor."))
            case .cannotConnectToHost: return .invalid(String(localized: "Sunucuya bağlanılamadı."))
            default: return .warning(String(localized: "Bağlantı denetlenemedi; indirme yine de denenebilir."))
            }
        } catch {
            return .warning(String(localized: "Bağlantı denetlenemedi; indirme yine de denenebilir."))
        }

        switch response.statusCode {
        case 200..<300:
            break
        case 404, 410:
            return .invalid(String(localized: "Sunucuda böyle bir dosya yok (\(response.statusCode))."))
        case 401, 403:
            return .warning(String(localized: "Sunucu erişime izin vermedi (\(response.statusCode)). Giriş gerekiyorsa Chrome'dan indirmeyi dene."))
        case 400..<500:
            return .invalid(String(localized: "Sunucu isteği kabul etmedi (\(response.statusCode))."))
        default:
            return .warning(String(localized: "Sunucu hata verdi (\(response.statusCode)); indirme yine de denenebilir."))
        }

        let headers = response.allHeaderFields
        func header(_ name: String) -> String? {
            headers.first { ($0.key as? String)?.caseInsensitiveCompare(name) == .orderedSame }?.value as? String
        }
        // Parça istendiğinde toplam boyut Content-Range'te: "bytes 0-0/12345678".
        let size = header("Content-Range").flatMap { Int64($0.split(separator: "/").last ?? "") }
            ?? (response.statusCode == 200 ? response.expectedContentLength : nil).flatMap { $0 > 0 ? $0 : nil }
        let resumable = response.statusCode == 206 || header("Accept-Ranges")?.lowercased() == "bytes"
        let name = header("Content-Disposition").flatMap(fileName(fromDisposition:))
            ?? response.url.map { $0.lastPathComponent.removingPercentEncoding ?? $0.lastPathComponent }
        let type = header("Content-Type")?.lowercased() ?? ""
        let attachment = header("Content-Disposition")?.lowercased().contains("attachment") == true
        let isWebPage = !attachment && (type.hasPrefix("text/html") || type.hasPrefix("application/xhtml"))
        return .file(FileInfo(name: name.flatMap { $0.isEmpty || $0 == "/" ? nil : $0 }, size: size, resumable: resumable,
                              isWebPage: isWebPage))
    }

    /// Chrome'dan devralınacak bir indirme uygulamada da inebilir mi?
    enum TakeOver: Sendable {
        /// İnebilir. `name`: sunucunun Content-Disposition ile verdiği dosya adı (varsa).
        case accept(name: String?)
        /// İnemez; nedeni.
        case refuse(String)
    }

    /// Adres tarayıcının çerezi, referrer'ı ve kimliğiyle bir kez (ilk bayt) istenir. Chrome adresi zaten
    /// istediği için bu zararsız: yeniden istenemeyen bir bağlantıyı aria2 de indiremezdi.
    ///
    /// Eklenti bu sırada Chrome'un indirmesini duraklatıp en fazla 15 saniye cevap bekliyor. Yoklama ondan
    /// önce bitmeli: geç gelen bir "kabul" Chrome'unki sürerken uygulamada da indirme başlatırdı. Yavaş
    /// sunucular (uzun yönlendirme zincirleri) bu yüzden Chrome'a bırakılır.
    static func canTakeOver(_ request: DownloadRequest) async -> TakeOver {
        await withTaskGroup(of: TakeOver.self) { group in
            group.addTask { await probeTakeOver(request) }
            group.addTask {
                try? await Task.sleep(for: .seconds(takeOverDeadline))
                return .refuse("sunucu \(Int(takeOverDeadline)) saniyede yanıt vermedi")
            }
            let first = await group.next() ?? .refuse("yoklanamadı")
            group.cancelAll()
            return first
        }
    }

    static let takeOverDeadline: TimeInterval = 8

    private static func probeTakeOver(_ request: DownloadRequest) async -> TakeOver {
        guard let url = URL(string: request.url), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return .accept(name: nil) }
        var probe = URLRequest(url: url, timeoutInterval: 6)
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        if let cookies = request.cookies { probe.setValue(cookies, forHTTPHeaderField: "Cookie") }
        if let referrer = request.referrer { probe.setValue(referrer, forHTTPHeaderField: "Referer") }
        if let agent = request.userAgent { probe.setValue(agent, forHTTPHeaderField: "User-Agent") }
        probe.httpShouldHandleCookies = false
        do {
            let (bytes, received) = try await URLSession.shared.bytes(for: probe)
            bytes.task.cancel()
            guard let http = received as? HTTPURLResponse else { return .refuse("beklenmedik yanıt") }
            guard (200..<300).contains(http.statusCode) else { return .refuse("sunucu \(http.statusCode) döndü") }
            // Service worker'ın sunduğu adresler sunucuda sayfanın HTML kabuğunu döndürüyor; Chrome ise
            // gerçek dosyayı (başka bir türde) indiriyordu.
            let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            let expected = (request.mime ?? "").lowercased()
            if type.hasPrefix("text/html"), !expected.isEmpty, !expected.hasPrefix("text/html") {
                return .refuse("dosya yerine sayfa döndü")
            }
            // Ad, Chrome'un yaptığı gibi Content-Disposition'dan alınır. aria2 bu başlığı yalnızca kurallara
            // tam uyduğunda okuyor: Broadcom "attachment;" olmadan yalnızca "filename=…" gönderiyor, adres
            // de "/?file=…" olduğu için dosya "index.html" adıyla iniyordu.
            let name = http.value(forHTTPHeaderField: "Content-Disposition")
                .flatMap(fileName(fromDisposition:))
                .flatMap { $0.isEmpty ? nil : $0 }
            return .accept(name: name)
        } catch {
            return .refuse("adrese ulaşılamadı")
        }
    }

    /// `attachment; filename="Rapor.pdf"` ya da `filename*=UTF-8''Rapor%20Son.pdf`.
    static func fileName(fromDisposition value: String) -> String? {
        for part in value.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if part.lowercased().hasPrefix("filename*="), let encoded = part.split(separator: "'").last {
                return String(encoded).removingPercentEncoding
            }
        }
        for part in value.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) where part.lowercased().hasPrefix("filename=") {
            return String(part.dropFirst("filename=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }
}
