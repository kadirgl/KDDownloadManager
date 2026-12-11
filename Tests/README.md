# Testler

Mac uygulaması, Windows uygulaması ve iki uygulamanın da kullandığı Chrome eklentisi için testler. Hepsi tek komutla
çalışır:

```bash
scripts/test.sh
```

Derleme hazırsa yaklaşık 15 saniye sürer. Bir test başarısız olursa çıkış kodu 1 olur ve ayrıntısı ekrana yazılır.

## Ne zaman çalışır

| Ne zaman | Ne yapar |
| --- | --- |
| `git push` | `scripts/hooks/pre-push` testleri çalıştırır; biri geçmezse push yapılmaz. Yalnızca belge ya da site (`docs/`, `*.md`) değiştiyse atlanır. Acil durumda: `git push --no-verify`. |
| `scripts/release.sh` | Paketlemeden önce testlerin hepsi çalışır. Biri geçmezse, ya da .NET veya node yoksa, sürüm çıkmaz. |
| `scripts/release-windows.sh` | Windows testleri geçmeden paketler GitHub'a yüklenmez. |
| GitHub'a her push ve çekme isteği | `.github/workflows/tests.yml`: macos-latest'te Mac ve eklenti, windows-latest'te (gerçek x64) Windows mantık katmanı; ortak test sunucusu açık. |
| `scripts/mac-ui-test.sh` | Elle: Mac arayüz testleri (XCUITest). Kurulu uygulamanın yanında ayrı kimlikli bir kopya açar, gerçek listeye dokunmaz. Sonuç `dist/test-results/mac-ui-*.xcresult`. |
| `scripts/win-test.sh` | Elle: kaynakları Windows sanal makinesine kopyalar, ortak sunucuyu VMware ağında açar, bütün Windows testlerini ARM64'te koşar, sonuçları (TRX; `--coverage` ile kapsam) `dist/test-results/` altına getirir. |

Kanca depoyla gelir ama her klonda bir kez açılmalı:

```bash
git config core.hooksPath scripts/hooks
```

## Ağaç

```
Tests/
├── Mac/                          swift test · Swift Testing · @testable import KDDownloadManager
│   ├── Support/                  ortak parçalar
│   │   ├── TestEnvironment       geçici klasörler, ayarların yönlendirilmesi, bekleme yardımcısı
│   │   ├── TestHTTPServer        127.0.0.1'de sahte sunucu (Range/206, Content-Disposition, yavaş gönderim)
│   │   └── RecordingEngine       ağsız sahte indirme motoru
│   ├── Unit/                     saf mantık, ağ yok
│   │   ├── LinkTests             link → motor (video/torrent/dosya), satır adı, kategori, ilerleme
│   │   ├── FileNameTests         ad temizleme/kısaltma, Content-Disposition (Broadcom), biçimler, sürüm karşılaştırma
│   │   ├── ParsingTests          köprünün HTTP ayrıştırıcısı, eklenti isteği, JSON, hata metinleri, hız paylaşımı,
│   │   │                         yt-dlp biçim seçimi, video kaliteleri
│   │   ├── FileTests             dosya imzası, çerez dosyası (0600), listenin diske kaydı/bozuk kayıt
│   │   ├── HLSTests              HLS: seçilen yükseklik ve ses parçası → yt-dlp, eklentinin verdiği ad, adsız liste adresi
│   │   └── StoreTests            liste: ekleme, "(1)" adları, tekrarlar, duraklat/devam, sil/geri al, filtre/sıralama,
│   │                             panel kapanınca Ayarlar'dan listeye dönüş, seçimin bırakılması
│   └── Integration/              yerel sunucu ve gerçek araçlarla
│       ├── LinkProbeTests        Link ekle denetimi, Chrome indirmesini devralma kararı
│       ├── Aria2DownloadTests    gerçek aria2c ile uçtan uca indirme (aria2c yoksa atlanır)
│       ├── BridgeTests           eklenti kapısı: Origin denetimi, /add, /hello, /cookies
│       ├── HLSDownloadTests      gerçek yt-dlp + ffmpeg: ".txt" adlı ana listeden seçilen kalite ve ses parçası iner
│       │                         (yt-dlp ya da ffmpeg yoksa atlanır)
│       ├── HLSProtectionTests    gerçek yt-dlp + ffmpeg (+ aria2c): AES-128 ve ".jpg"/".html"/uzantısız parçalar,
│       │                         yalnızca Referer + Origin'le veren sunucu, DRM'li listeler (SAMPLE-AES, Widevine,
│       │                         FairPlay) "DRM ile korunuyor" diye düşer
│       ├── SharedServerTests     ortak test sunucusu senaryoları (Tests/Server; KD_TEST_SERVER yoksa atlanır)
│       ├── SharedServerSpecialTests  değişen içerik, takılan sunucu, büyük dosya, hız sınırı, ad çakışması, disk dolu
│       ├── UpdaterTests          GitHub sürüm bilgisi, imzası tutmayan paketin reddi
│       └── ConsistencyTests      eklenti kimliği = manifest anahtarı; Mac, Windows ve eklenti aynı değerlerde
├── Windows/                      dotnet test · xUnit · Mac'te de çalışır
│   ├── KDDownloadManager.Tests.csproj   Windows/KDDownloadManager'ın mantık katmanını doğrudan derler
│   ├── Shims/                    WinUI, bildirim, kabuk ve Çöp Kutusu yerine geçenler
│   ├── Support/                  geçici klasörler, sahte sunucu, sahte motor, [WindowsFact]
│   ├── Unit/                     Mac'tekilerin karşılığı + her metnin İngilizce çevirisi var mı
│   └── Integration/              link denetimi, köprü, güncelleyici (Setup > zip, mimari, yalnızca Mac'e çıkan sürüm),
│                                 gerçek aria2c.exe ve yt-dlp.exe ile HLS (yalnızca Windows'ta)
├── MacUI/                        XCUITest · scripts/mac-ui-test.sh · arayüzden başlat, duraklat/devam, iptal
│                                 (ayrı kimlikli Debug kopya: scripts/ui-test-app.sh)
├── WindowsUI/                    FlaUI · scripts/win-test.sh --ui · aynı üç akış, VM'de ekranlı oturumda
└── Extension/                    node --test
    ├── extension.test.mjs        manifest, paket dosyaları, dil dosyaları, video siteleri, akış yakalama
    ├── hls.test.mjs              HLS listesini içerikten tanıma (".txt"), ana liste + alt listeleri tek video yapma,
    │                             kaliteler, ses parçaları, sayfa başlığından video adı, DRM'li anahtarlar, kılıklı
    │                             liste adları ("master.png"), yalnızca altyazı parçalı listeler (yerel sunucuyla),
    │                             uzun yoklama kanalları (WebChannel, Socket.IO) liste sayılmaz
    ├── feeds.test.mjs            başsız Chrome: X/Reddit/Instagram düzenlerinde buton üzerine gelinen videoyu sunar
    ├── frames.test.mjs           başsız Chrome: başka siteden gömülen oynatıcının (iframe) butonu ve menüsü üst sayfada
    └── real-extension.test.mjs   gerçek eklenti başsız Chrome'da (sahte uygulamayla): akış tarayıcının Referer/Origin'iyle
                                  yakalanır, menüden seçilen kalite uygulamaya gider, DRM'li listede "DRM" der; resim
                                  kılığındaki liste ve parçalar, yalnızca altyazı bulunan sayfa, service worker'lı sayfa;
                                  sitenin kendi istekleri (belirsiz türlü GET'ler, POST, WebChannel/Socket.IO) hiçbir
                                  zaman kendiliğinden yeniden istenmez; türü belirsiz liste yalnızca menü/pencere açılınca
                                  ve çerezsiz okunur
```

## Güvenlik

Testler gerçek indirme listesine, ayarlara, indirme klasörüne, `~/Library/Application Support/KDDownloadManager`'a ve
kurulu uygulamanın portuna (47615) dokunmaz:

- Her çalıştırma kendi geçici klasöründe olur (`KD_TEST_ROOT`). İş bitince silinir.
- Mac'te ayarlar diske yazılmayan bir alana konur. Uygulama klasörü `KD_SUPPORT_DIR` ile yönlendirilir.
- Köprü testleri 47690 (Mac) ve 47691 (Windows) portlarında çalışır.
- Güncelleme testleri GitHub yerine yerel sunucuyu ve testte üretilen anahtarı kullanır. Gerçek imza anahtarı
  Anahtar Zinciri'nden hiç okunmaz.
- İnternete çıkılmaz. Tüm "sunucular" 127.0.0.1'de çalışır.
- Gerçek eklenti testi eklentinin geçici bir kopyasını, uygulama adresi sahte bir uygulamaya çevrilmiş olarak yükler.

## Bir kısmını çalıştırmak

```bash
scripts/test.sh mac
```

```bash
scripts/test.sh windows extension
```

```bash
KD_TEST_FILTER=StoreTests scripts/test.sh mac windows
```

```bash
swift test --filter StoreTests
```

```bash
dotnet test Tests/Windows --filter FullyQualifiedName~BridgeTests
```

## Gerekenler

- Mac testleri için Xcode. Gerçek indirme testleri için aria2c (`brew install aria2`); yoksa bu testler atlanır.
- Windows testleri için .NET 10 SDK. Mac'e sudo gerekmeden kurulur:

  ```bash
  curl -fsSL https://dot.net/v1/dotnet-install.sh | bash -s -- --channel 10.0
  ```

  `scripts/test.sh` onu `~/.dotnet`'te kendisi bulur. Windows arayüzü (WinUI) ve gerçek `aria2c.exe` testleri
  yalnızca Windows'ta çalışır. Mac'ten `scripts/win-test.sh` ile ya da sanal makinede `dotnet test Tests\Windows` komutuyla çalıştırılır; HLS testi için
  paketlenen `yt-dlp.exe` ve `ffmpeg.exe` PATH'te olmalı (`scripts/release-windows.sh` `Windows\dist\tools-arm64` ile
  onun `yt-dlp` ve `ffmpeg` alt klasörlerini ekler), yoksa test başarısız olur.
- Eklenti testleri için Node.js 18 ya da sonrası.

## Ortak test sunucusu (QA)

`Tests/Server/kdtest_server.py` iki uygulamanın da aynı senaryoları koştuğu yerel sunucudur. Yalnızca Python standart
kitaplığını kullanır; sertifikaları açılışta `openssl` ile geçici bir klasöre üretir.

- **Senaryolar:** Range var/yok, chunked, yönlendirmeler ve döngü, HTTP→HTTPS, 403/404/416/429/500/503, ortada kopan
  bağlantı, yavaş ve takılan sunucu, değişen içerik, Content-Disposition çeşitleri, istenmemiş gzip, kısa gövde,
  0 bayt, 10 GiB. Ayrıca kendinden imzalı ve süresi dolmuş sertifikalı HTTPS portları.
- **Senaryo listesi:** `Tests/Server/scenarios.json`. Mac'te `SharedServerTests.swift`, Windows'ta
  `SharedServerTests.cs` okur.
- **Adım adım senaryolar:** `SharedServerSpecialTests` (iki platform).
- **Ortam değişkeni:** Testler `KD_TEST_SERVER` yoksa atlanır.

Mac'te:

```bash
python3 Tests/Server/kdtest_server.py --port 47700
```

```bash
KD_TEST_SERVER=http://127.0.0.1:47700 swift test --filter SharedServer
```

Windows sanal makinesi için sunucu VMware ağ adresinde açılır, testler o adresle koşulur:

```bash
python3 Tests/Server/kdtest_server.py --host 192.168.206.1 --port 47700
```

```bash
Windows/scripts/vm-sync.sh '$env:KD_TEST_SERVER="http://192.168.206.1:47700"; Set-Location Tests\Windows; dotnet test'
```

- **Sonuç kaydı:** `KD_TEST_RESULTS=<dosya>` her senaryonun sonucunu (durum, süre, mesaj, SHA-256 tuttu mu) JSON satırı
  olarak yazar.
- **Disk dolu testi:** `KD_TEST_FULL_VOLUME=<küçük bir birim>` ile çalışır (Mac).
- **Yetim süreç denetimi (VM):** `Tests/Server/win-orphan-probe.ps1` iptalde ve çökmede yt-dlp / aria2c / ffmpeg
  süreçlerinin kalıp kalmadığını denetler.
- **Sunucuyu kapatın:** Testler bitince sunucuyu durdurun.

## Yeni test eklerken

- Bir hata düzeltildiyse, önce onu yakalayan testi yazın. Broadcom'un "index.html" hatası `broadcomName` (Mac)
  ve `BrowserNameGoesToAria2` (Windows) ile korunuyor.
- Mac'te bir test grubu `@Suite` ve `@MainActor` ile başlar. Her test `TestEnvironment.prepare()` çağırır ya da
  `TestEnvironment.scratch()` ile kendi klasörünü alır.
- Ağ gerektiren bir davranış için `TestHTTPServer` (Mac) ya da `TestServer` (Windows) kullanın.
- Mac ile Windows'ta aynı davranış iki tarafta da test edilmeli: aynı adlı testi iki tarafa da yazın.
