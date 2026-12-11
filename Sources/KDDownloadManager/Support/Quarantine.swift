import CoreServices
import Foundation

/// İnen dosyaya tarayıcıların koyduğu "internetten indirildi" işaretini (com.apple.quarantine) koyar.
/// Bu işaret olmadan Gatekeeper indirilen bir uygulamayı ya da disk imajını ilk açılışta denetlemiyordu: dosyayı
/// aria2/yt-dlp yazıyor ve süreçlerde karantina açık değil. Klasörde (torrent) içindeki her şey işaretlenir.
/// Adres yalnızca şema + sunucu + yol olarak yazılır (soru kısmı ve kullanıcı bilgisi oturum anahtarı taşıyabilir).
enum Quarantine {
    static let agentName = "KD Download Manager"

    static func mark(_ url: URL, origin: String?) {
        var properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: agentName,
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
        ]
        if let origin = cleanedOrigin(origin) {
            properties[kLSQuarantineDataURLKey as String] = origin
        }
        var targets = [url]
        if let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            targets += files.compactMap { $0 as? URL }
        }
        for target in targets {
            try? (target as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
        }
    }

    static func cleanedOrigin(_ link: String?) -> URL? {
        guard let link, var parts = URLComponents(string: link), let scheme = parts.scheme?.lowercased(),
              ["http", "https", "ftp"].contains(scheme) else { return nil }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }
}
