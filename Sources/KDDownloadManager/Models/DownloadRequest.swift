import Foundation

/// HLS akışında seçilen ses parçası (dublaj, orijinal dil…): listedeki NAME ve LANGUAGE değerleri.
/// yt-dlp'de önce adıyla, sonra diliyle seçilir (bkz. `YtDlpEngine.formatArguments`).
struct AudioTrack: Codable, Hashable, Sendable {
    var name: String
    var language: String

    init(name: String, language: String) {
        self.name = name
        self.language = language
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        language = (try? container.decodeIfPresent(String.self, forKey: .language)) ?? ""
    }

    var isEmpty: Bool { name.isEmpty && language.isEmpty }
}

/// Uygulamaya dışarıdan (panel ya da Chrome eklentisi) gelen indirme isteği.
/// Tarayıcıdan gelenlerde, giriş gerektiren indirmeler için istek bilgileri de bulunur.
struct DownloadRequest: Decodable, Sendable {
    var url: String
    /// Chrome'un sunucudan öğrendiği dosya adı; sadece aria2 kendi adını bulana kadar gösterilir.
    var filename: String?
    var referrer: String?
    /// Tarayıcının akışı isterken gönderdiği Origin ("https://oynatici.com"); başka siteden gömülen oynatıcıların
    /// sunucuları listeyi ve parçaları yalnızca bununla veriyor. Biçimi bozuksa yok sayılır.
    var origin: String?
    var userAgent: String?
    /// "ad=değer; ad2=değer2" biçiminde çerez başlığı.
    var cookies: String?
    /// Video sitelerinde istenen kalite; yoksa otomatik.
    var quality: VideoQuality?
    /// Video sitelerinde (YouTube vb.) o sitenin tüm çerezleri; yt-dlp'ye verilir.
    var cookieJar: [BrowserCookie]?
    /// Herhangi bir sitenin sayfası ya da yakalanan bir akış: yt-dlp ile video olarak indir.
    var video: Bool?
    /// Kaydedilecek ad (eklenti sayfanın başlığından üretir); bkz. `DownloadItem.preferredName`.
    var saveAs: String?
    /// Chrome'un başlattığı bir indirme devralınıyor: kabul etmeden önce adres yoklanır (bkz. ExtensionBridge).
    var fromBrowserDownload: Bool?
    /// Chrome'un o indirme için öğrendiği dosya türü (örn. "application/pdf").
    var mime: String?
    /// Kullanıcının Chrome'un "Farklı kaydet" penceresinde seçtiği tam yol (klasör + ad); dosya oraya iner.
    var savePath: String?
    /// HLS ana listesinden seçilen kalitenin tam yüksekliği (örn. 540); `quality` yalnızca en yakın basamak.
    var height: Int?
    /// HLS ana listesinden seçilen (ya da varsayılan) ses parçası.
    var audioTrack: AudioTrack?

    init(url: String, filename: String? = nil, referrer: String? = nil, userAgent: String? = nil,
         cookies: String? = nil, quality: VideoQuality? = nil) {
        self.url = url
        self.filename = filename
        self.referrer = referrer
        self.userAgent = userAgent
        self.cookies = cookies
        self.quality = quality
    }

    private enum CodingKeys: String, CodingKey {
        case url, filename, referrer, userAgent, cookies, quality, cookieJar, video, saveAs, fromBrowserDownload, mime, savePath
        case height, audioTrack, origin
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        filename = try container.decodeIfPresent(String.self, forKey: .filename)
        referrer = try container.decodeIfPresent(String.self, forKey: .referrer)
        userAgent = try container.decodeIfPresent(String.self, forKey: .userAgent)
        cookies = try container.decodeIfPresent(String.self, forKey: .cookies)
        // Tanınmayan kalite (eklentinin daha yeni bir sürümü) bütün isteği bozmasın; otomatik sayılır.
        quality = try? container.decodeIfPresent(VideoQuality.self, forKey: .quality)
        cookieJar = try? container.decodeIfPresent([BrowserCookie].self, forKey: .cookieJar)
        video = try? container.decodeIfPresent(Bool.self, forKey: .video)
        saveAs = try? container.decodeIfPresent(String.self, forKey: .saveAs)
        fromBrowserDownload = try? container.decodeIfPresent(Bool.self, forKey: .fromBrowserDownload)
        mime = try? container.decodeIfPresent(String.self, forKey: .mime)
        savePath = try? container.decodeIfPresent(String.self, forKey: .savePath)
        height = (try? container.decodeIfPresent(Int.self, forKey: .height)).flatMap { $0 > 0 && $0 <= 8640 ? $0 : nil }
        audioTrack = (try? container.decodeIfPresent(AudioTrack.self, forKey: .audioTrack)).flatMap { $0.isEmpty ? nil : $0 }
        origin = (try? container.decodeIfPresent(String.self, forKey: .origin)).flatMap(Self.validOrigin)
    }

    /// "https://site.com" ya da "http://site.com:8080": şema, ana makine ve isteğe bağlı port; yol, boşluk ve satır
    /// sonu yok (yt-dlp'ye ve aria2'ye başlık olarak gidiyor).
    static func validOrigin(_ value: String) -> String? {
        value.wholeMatch(of: #/https?://[A-Za-z0-9.\-\[\]:]+/#) != nil && value.count <= 300 ? value : nil
    }
}
