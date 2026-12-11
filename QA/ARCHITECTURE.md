# KD Download Manager — Mimari Haritası (Faz 0)

Sürüm: 1.10.10 (commit 2cfa061, `main`). Bu belge yalnızca keşif amaçlıdır: kodda hiçbir değişiklik yapılmadı.

## Test istemindeki varsayımlar ve gerçek durum

Test istemindeki bazı varsayımlar bu kod tabanına uymuyor. Fazların kapsamı aşağıdaki gerçek duruma göre ayarlanmalı.

| Varsayım | Gerçek durum | Teste etkisi |
| --- | --- | --- |
| Uygulamanın kendi segmentli indirme motoru var | Segmentlemeyi uygulama değil **aria2c** yapıyor. aria2c ayrı bir süreç ve JSON-RPC ile sürülüyor (`--split`, `--max-connection-per-server`, `--min-split-size=1M`). Bağlantı sayısı Ayarlar'dan geliyor, varsayılan 8. | "Segment hesaplama / birleştirme / >4GB taşma" birim testleri bizim kodumuzda karşılık bulmuyor. Test edilecek olan sarmalayıcı: tek bağlantıya düşme, otomatik yeniden deneme, durum eşlemesi, kontrol dosyasıyla devam. Bunlar Faz 3'te test sunucusuyla, uçtan uca test edilir. |
| Eklenti ↔ uygulama iletişimi native messaging ile | Native messaging yok. Uygulama **127.0.0.1:47615** üzerinde yerel bir HTTP sunucusu açıyor (`ExtensionBridge`). İstekler `Origin: chrome-extension://<kimlik>` başlığıyla doğrulanıyor. | Registry veya manifest yolu (`NativeMessagingHosts`) testleri uygulanamaz. Bunların yerine şunlar test edilmeli: Origin doğrulaması, yalnızca loopback'te dinleme, gövde boyutu sınırı, port çakışması. |
| Windows için H.NotifyIcon vb. bir kütüphane | Tepsi simgesi doğrudan Win32 `Shell_NotifyIcon` ile çiziliyor (`Tray/TrayIcon.cs`). `TaskbarCreated` mesajı dinleniyor. | Explorer yeniden başlayınca simgenin geri gelmesi Faz 7'de canlı test edilmeli. |
| VM'de repo `C:\dev\kddm`, `mac` remote'u, paylaşılan klasör | Mevcut akış: `Windows/scripts/vm-sync.sh`. Bu betik depoyu tar'layıp scp ile `C:\kd\src`'ye kopyalıyor (git ve paylaşılan klasör kullanılmıyor). VM'de git kurulu değil. | `scripts/win-test.sh` bu mevcut akışın üzerine kurulabilir. git kurmaya ya da paylaşılan klasöre gerek yok (karar sizin). |
| Kalıcı veri bir veritabanında | İndirme listesi tek bir JSON dosyası (`downloads.json`). Ayarlar Mac'te UserDefaults'ta, Windows'ta `settings.json`'da. | Faz 5: bozuk dosya ve yazma sırasında zorla öldürme senaryoları. |

## Ortak yapı (iki platform aynı tasarım)

Windows kodu Mac kodunun dosya dosya karşılığı. Adlar ve sorumluluklar aynı; Windows dosyalarındaki yorumlar Mac karşılığını gösteriyor (`macOS: …`). Ortak mantık paylaşılan bir kütüphanede değil, **iki kez yazılmış**. Bu yüzden her hata iki tarafta ayrı ayrı kontrol edilmeli.

```
Chrome/Edge/Brave/Vivaldi… eklentisi (MV3, ChromeExtension/)
   │  POST /ping /hello /add /formats /cookies   (127.0.0.1:47615, Origin doğrulamalı)
   ▼
ExtensionBridge ──► DownloadStore (tek doğruluk kaynağı, UI durumu, kuyruk, kategori, hız limitleri)
                        │                       │
                        │                       └─► DownloadArchive (downloads.json, atomik yazma)
                        ▼
                  RoutingEngine ──► Aria2Engine ──► Aria2Daemon/Aria2 (aria2c süreci, JSON-RPC, gizli anahtar)
                        │              HTTP/HTTPS/FTP, magnet, .torrent
                        └────────► YtDlpEngine ──► yt-dlp (+ ffmpeg, deno) süreçleri
                                       video siteleri, HLS/DASH, sayfada yakalanan akışlar
UI: menü çubuğu / tepsi simgesi (ilerleme halkası) + panel (liste, Link Ekle, Ayarlar, ilk açılış)
Notifier (bildirimler) · AppUpdater (GitHub sürümleri, Ed25519 imza doğrulaması) · CookieVault (bellekte çerez)
```

| Katman | Mac (Swift 6, SwiftUI, macOS 14+) | Windows (.NET 10, WinUI 3) |
| --- | --- | --- |
| Giriş noktası | `App/KDDownloadManagerApp.swift`, `App/StatusItemController.swift` (NSStatusItem + NSPanel) | `Program.cs` (kendi `Main`'i, `AppInstance` ile tek kopya), `App.xaml.cs`, `Views/PanelWindow.cs` |
| İndirme motoru | `Engine/Aria2Engine.swift`, `Aria2Daemon.swift`, `Aria2Client.swift` | `Engine/Aria2Engine.cs`, `Engine/Aria2.cs` |
| Yönlendirme | `Engine/RoutingEngine.swift` | `Engine/RoutingEngine.cs` |
| Video | `Engine/YtDlpEngine.swift`, `VideoFormats.swift` | `Engine/YtDlpEngine.cs`, `VideoFormats.cs` |
| Süreç yönetimi | `Process` + argüman dizisi; `Support/ProcessTree.swift` alt süreç ağacını öldürür; aria2c `--stop-with-process` | `ProcessStartInfo.ArgumentList`, `CreateNoWindow`, UTF-8 çıktı (`Support/Tools.cs`); **Job Object** (`ProcessJob`, kapanınca hepsini öldürür) |
| Eklenti köprüsü | `Bridge/ExtensionBridge.swift` (Network.framework `NWListener`, yalnızca loopback) | `Bridge/ExtensionBridge.cs` (`TcpListener(IPAddress.Loopback)`, `ExclusiveAddressUse`, 1 MB gövde sınırı) |
| Durum / kuyruk | `Store/DownloadStore.swift` (`@MainActor`, Observation) | `Store/DownloadStore.cs` (UI iş parçacığında, `DispatcherQueue`) |
| Kalıcı veri | `Store/DownloadArchive.swift` → `~/Library/Application Support/KDDownloadManager/downloads.json` (`.atomic` yazma, kayıt başına bozuk satır toleransı). Çerezler saklanmıyor. | `Store/DownloadArchive.cs` → `%LOCALAPPDATA%\KDDownloadManager\downloads.json` (`.tmp` + `File.Move`; bozuksa `bozuk-<zaman>.json` yedeği) |
| Bildirim | `Support/Notifier.swift` (UNUserNotificationCenter) | `Support/Notifier.cs` (Windows App SDK AppNotifications) |
| Menü çubuğu / tepsi | NSStatusItem, çizilen ilerleme halkası | `Tray/TrayIcon.cs`, Win32 `Shell_NotifyIcon`, çalışma zamanında çizilen halka, `TaskbarCreated` |
| Güncelleme | `Support/AppUpdater.swift` (Ed25519, quarantine temizliği) | `Support/AppUpdater.cs` (Ed25519, PowerShell yükleyici betiği) |
| Dosya ilişkilendirme | Info.plist: `.torrent`, `magnet:` (`scripts/package-app.sh`) | HKCU `Software\Classes` (`Support/Shell.cs`, `TorrentHandler`) |
| Günlük (log) | **Yok.** os.Logger kullanılmıyor. | Yalnızca çökme ve hata günlüğü: `%LOCALAPPDATA%\KDDownloadManager\app.log`. Global yakalayıcılar: `Application.UnhandledException`, `AppDomain.UnhandledException`, `TaskScheduler.UnobservedTaskException`. |
| Yerelleştirme | Kaynakta Türkçe, `Resources/Localizable.xcstrings` (EN) | `Strings/*.json`, `Support/L.cs` |
| Paketleme | `scripts/package-app.sh`, `make-dmg.sh`, `release.sh` (Developer ID + noter onayı) | `Windows/scripts/package.ps1` (paketsiz, self-contained, arm64 + x64), Inno Setup yükleyicisi, `release-windows.sh` |
| Gömülü araçlar | `scripts/bundle-tools.sh`: aria2c, yt-dlp, ffmpeg, deno uygulamanın içinde | `Windows/scripts/bundle-tools.ps1`: aria2c.exe, yt-dlp.exe, ffmpeg.exe (VM'deki kurulumda doğrulandı) |

### Windows teknoloji yığını (doğrulandı)

- **Hedef:** `net10.0-windows10.0.19041.0`. En düşük sürüm 10.0.17763 (Windows 10 1809).
- **Windows App SDK:** WinUI 1.8.260803003, Foundation 1.8.260803002.
- **Paketleme:** MSIX değil, **paketsiz** (`WindowsPackageType=None`). `SelfContained` ve `WindowsAppSDKSelfContained` açık; .NET ya da Windows App SDK runtime'ı kurulu olması gerekmiyor.
- **Mimariler:** x64 ve ARM64.
- **Analiz ayarları:** `Nullable` açık. `NoWarn` ile `CA1416` (platform uyumluluğu) ve `CS8618` (constructor'da null olmayan alan) uyarıları susturulmuş. `AnalysisLevel` belirtilmemiş.
- **Proje sürümü:** csproj'deki `<Version>1.9.2</Version>` eski. `package.ps1` ve `release-windows.sh` sürüme argüman veriyor; bu yüzden dağıtılan paket doğru sürümü taşıyor. Yine de yanıltıcı bir değer.

### Mac yığını

- **Derleme:** Swift 6.4 araç zinciri, `swift-tools-version: 6.0`. Swift 6 dil modu kullanılıyor, yani strict concurrency zaten açık.
- **Proje yapısı:** Xcode projesi yok, SwiftPM ile derleniyor (`swift build`, `swift test`).
- **UI testleri:** XCUITest için bir Xcode projesi ve UI test hedefi gerekir. Şu an UI denetimi `KD_DEMO` / `KD_DEMO_KEYS` hata ayıklama düzeneğiyle yapılıyor (`Support/DebugPanel.swift`).

## Uygulamanın kendi koduyla iki taraf arasındaki farklar (ilk tespit)

| Konu | Mac | Windows | Not |
| --- | --- | --- | --- |
| Rezerve dosya adları | Gerekmiyor | `CON PRN AUX NUL COM1-4 LPT1-3`. **COM5–9 ve LPT4–9 eksik.** Yalnızca son uzantı atılıyor: `con.tar.gz` → `con.tar` rezerve sayılmıyor. | Faz 2'de testle doğrulanacak. |
| Ad sınırı | 200 **bayt** (UTF-8) | 150 **karakter** (MAX_PATH payı) | Bilinçli bir fark, ama long path desteği yok. Derin bir klasörde yol 260'ı geçebilir. |
| Gizli dosya | Baştaki `.` siliniyor | Baştaki ve sondaki `.` siliniyor | Aynı davranış. |
| Tek kopya | LaunchServices; ayrı paket kopyaları (geliştirme sürümü + /Applications) birlikte açılabilir, köprü portu çakışır | `AppInstance.FindOrRegisterForKey` (kullanıcı başına) | Faz 5'te iki kopya senaryosu. |
| Günlük | Yok | `app.log` (yalnızca hatalar) | Canlı test modu için iki tarafa da kategorili günlük gerekiyor. |
| Alt süreçlerin ölmesi | `ProcessTree` (SIGTERM → SIGKILL), aria2c `--stop-with-process` | Job Object (`KILL_ON_JOB_CLOSE`) | Windows daha sağlam: uygulama çökse de alt süreçler ölür. Mac'te `kill -9` sonrası yt-dlp yetim kalabilir (Faz 3/5). |
| İndirilen dosyaya köken işareti | `com.apple.quarantine` eklendiğine dair kod yok | Mark of the Web (`Zone.Identifier`) eklendiğine dair kod yok | Güvenlik ve parity konusu; Faz 3'te canlı doğrulanacak. |
