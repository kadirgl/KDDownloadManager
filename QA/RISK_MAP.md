# KD Download Manager — Risk Haritası (Faz 0)

**Puanlama**

- **Olasılık × Etki:** Y (yüksek), O (orta), D (düşük).
- **Durum:**
  - **Kanıtlı:** kodda doğrudan görüldü.
  - **Şüphe:** canlı testle doğrulanmalı.
- **Hata kaydı:** Bu aşamada hiçbir şey hata olarak kaydedilmedi. Kanıtlı maddeler Faz 2–3'te önce testle tekrar üretilecek, sonra BUGS.md'ye girecek.

## Mevcut testler ve kapsam

| Paket | Ne | Sayı | Kapsam |
| --- | --- | --- | --- |
| Mac | Swift Testing (`Tests/Mac`, Unit + Integration) | 158 test | Satır kapsamı ölçüldü (`swift test --enable-code-coverage`). Toplam **%27,1**; düşüklüğün nedeni arayüz kodunun neredeyse hiç kapsanmaması. Çekirdek: ExtensionBridge %70, Aria2Engine %73, YtDlpEngine %84, DownloadStore %83, DownloadArchive %93, LinkProbe %91, AppUpdater %64, RoutingEngine **%21**, Notifier **%29**. |
| Windows | xUnit (`Tests/Windows`). Mantık katmanı test derlemesine kaynak olarak dahil ediliyor; ekran, bildirim ve kabuk yerine Shims var. | VM'de **159/159**. Mac'te 145 geçiyor, gerçek aria2/yt-dlp isteyen 10 test atlanıyor. | coverlet.collector 10.1.1 ile ölçüldü (VM, ARM64). Mantık katmanı toplam **%75,0**: ExtensionBridge %76, Aria2 %79, Aria2Engine **%51**, YtDlpEngine %77, DownloadStore %81, DownloadArchive %97, LinkProbe %79, AppUpdater %66, RoutingEngine **%24**, DownloadCategory **%41**, L (çeviri) **%35**. Arayüz (Views, Tray, App) ölçüme dahil değil. Mac'te aynı ölçüm %57,6 (atlanan testler yüzünden). |
| Eklenti | `node --test` (`Tests/Extension`); bir kısmı başsız Chrome'la ve gerçek eklentiyle | 83 test | Ölçülmedi. |
| UI otomasyonu | Mac: `KD_DEMO` düzeneği. Windows: VM'de zamanlanmış görevle UIA betikleri (geçici, scratchpad'de). | Kalıcı test yok | XCUITest / FlaUI yok. |
| CI | GitHub Actions | **Yok** | Testler yalnızca yerelde (`scripts/test.sh`, pre-push kancası) ve sürüm betiklerinde koşuyor. |

## Yüksek riskli bölgeler

### 1. Dış süreçler (aria2c, yt-dlp, ffmpeg, deno)

| # | Platform | Risk | O×E | Durum | Nerede |
| --- | --- | --- | --- | --- | --- |
| R1 | Mac | Uygulama `kill -9` ile ölünce yt-dlp ve ffmpeg yetim kalabilir. aria2c `--stop-with-process` ile kendini birkaç saniye içinde kapatıyor, yt-dlp'de böyle bir koruma yok. | O×O | Şüphe | `YtDlpEngine.swift:168`, `ProcessTree.swift` |
| R2 | Win | Job Object `AssignProcessToJobObject` hatası sessizce yutuluyor. Atama başarısız olursa alt süreçler yetim kalır. | D×O | Kanıtlı (yutma) | `Support/Tools.cs:98` |
| R3 | İkisi | Argüman enjeksiyonu: URL `--` ile ayrılıyor, kabuk kullanılmıyor (Mac argüman dizisi, Win `ArgumentList`). İyi. Kalan risk: `--referer`, `--user-agent`, `--add-header` değerleri eklentiden geliyor ve yeni satır içerebilir. | D×O | Şüphe | `YtDlpEngine.swift:386-390`, `YtDlpEngine.cs` |
| R4 | İkisi | aria2 `header` seçeneğine eklentiden gelen `Cookie`/`Origin` değerleri ekleniyor. Yeni satır içerirlerse başlık enjeksiyonu olabilir (aria2 bunu ayıklıyor mu?). | D×O | Şüphe | `Aria2Engine.swift:178`, `Aria2Engine.cs` |
| R5 | Win | Defender veya başka bir süreç dosyayı kilitlediğinde yt-dlp'nin `.part` → son ad yeniden adlandırması ya da ffmpeg birleştirmesi başarısız olabilir. Uygulamada buna özel bir yeniden deneme yok. | O×O | Şüphe | `YtDlpEngine.cs` |

### 2. Ağ ve indirme durumu

| # | Platform | Risk | O×E | Durum | Nerede |
| --- | --- | --- | --- | --- | --- |
| R6 | İkisi | Sunucudaki dosya devam sırasında değişti. aria2 `--continue` ETag/Last-Modified karşılaştırmıyor; bozuk bir birleşik dosya oluşabilir. | O×Y | Şüphe | `Aria2Daemon.swift:31` |
| R7 | İkisi | Otomatik yeniden deneme yalnızca bazı aria2 hata kodlarında (1, 2, 6, 22) ve sabit beklemelerle yapılıyor. 429 `Retry-After` başlığı dikkate alınmıyor. | O×D | Kanıtlı | `Aria2Engine.swift:27-33` |
| R8 | İkisi | Peer'ı olmayan magnet sonsuza dek "sırada" kalabilir. Kullanıcıya bilgi veriliyor mu? | O×O | Şüphe | `Aria2Engine` |
| R9 | Win | `async void Add / Send / StartPolling`: istisnalar senkronizasyon bağlamının yakalayıcısına düşer. Program.cs bunu günlüğe yazıyor, ama indirme "sırada" takılı kalabilir. | D×O | Kanıtlı (desen) | `Aria2Engine.cs:146,201,213` |
| R10 | İkisi | Sertifika doğrulamasının kapatıldığı bir yer bulunmadı (`ServerCertificateCustomValidationCallback`, `--no-check-certificate` ve URLSession güven atlama yok). | — | İyi | — |

### 3. Dosya sistemi

| # | Platform | Risk | O×E | Durum | Nerede |
| --- | --- | --- | --- | --- | --- |
| R11 | Win | Rezerve adlar eksik: **COM5–9, LPT4–9** yok, ayrıca `COM¹` gibi üst simgeli biçimler. `con.tar.gz` yakalanmıyor (yalnızca son uzantı atılıyor). | O×O | Kanıtlı | `Store/DownloadStore.cs:686-687` |
| R12 | Win | Long path desteği yok. Ad 150 karakterle sınırlı, ama derin bir klasörde tam yol 260'ı geçebilir. | D×O | Şüphe | `DownloadStore.cs:692` |
| R13 | İkisi | İndirilen dosyalara köken işareti eklenmiyor: Mac'te `com.apple.quarantine`, Windows'ta Mark of the Web yok. Tarayıcının indirdiği aynı dosya Gatekeeper/SmartScreen'den geçerdi, uygulamanınki geçmiyor. | O×Y | Kodda yok, canlı doğrulanacak | — |
| R14 | İkisi | Disk dolu, izin yok, klasör silinmiş: aria2/yt-dlp hata metni kullanıcıya anlaşılır biçimde çevriliyor mu? `ErrorText` var. | O×O | Şüphe | `Support/ErrorText.*` |
| R15 | Mac | `DownloadArchive` kaydında yazma hatası `try?` ile yutuluyor. Disk dolunca liste sessizce kaydedilmez. | D×Y | Kanıtlı (yutma) | `DownloadArchive.swift:143` |

### 4. Eşzamanlılık ve kalıcı veri

| # | Platform | Risk | O×E | Durum | Nerede |
| --- | --- | --- | --- | --- | --- |
| R16 | İkisi | aria2 komutları ve durum sorguları birbirini geçebiliyor (kodda not edilmiş, `pausedByUser` ile çözülmüş). Hızlıca 20 kez duraklat/devam: Faz 5. | O×O | Şüphe | `Aria2Engine.swift:19-21` |
| R17 | Mac | İki ayrı paket kopyası (ör. geliştirme sürümü ve /Applications) aynı anda açılırsa aynı `downloads.json`'a yazarlar ve köprü portu çakışır. | D×O | Şüphe | `ExtensionBridge.swift`, `DownloadArchive.swift` |
| R18 | Win | `Program.cs`'teki etkinleştirme yönlendirmesinde `.Wait()` var (5 sn zaman aşımlı). İkinci kopya en fazla 5 sn bekler; kilitlenme riski düşük. | D×D | Kanıtlı | `Program.cs:31` |
| R19 | İkisi | Zorla öldürme sırasında `downloads.json` yazılıyorsa: Mac `.atomic`, Win `.tmp` + `Move` kullanıyor. İyi. | — | İyi | — |

### 5. Eklenti ve yerel köprü (güvenlik)

| # | Platform | Risk | O×E | Durum | Nerede |
| --- | --- | --- | --- | --- | --- |
| R20 | İkisi | Köprü yalnızca 127.0.0.1'de dinliyor ve Origin'i izinli eklenti kimlikleriyle karşılaştırıyor. Ama bir yerel süreç (tarayıcı değil) Origin başlığını taklit edebilir. Yerel saldırgan modeli kapsam dışı kabul edilebilir; raporda belirtilecek. | D×O | Kanıtlı (tasarım) | `ExtensionBridge.swift:117` |
| R21 | İkisi | `savePath` (Chrome'un "Farklı kaydet" yolu) eklentiden mutlak yol olarak geliyor. Doğrulanıyor: mutlak yol, var olan yazılabilir klasör, geçerli ad. Yine de istediği yere dosya yazdırılabilir; yalnızca izinli eklenti bunu yapabiliyor. | D×O | Kanıtlı (tasarım) | `DownloadStore.swift:828`, `DownloadStore.cs:665` |
| R22 | İkisi | `magnet:` linkleri, tarayıcının kendi "uygulamayı aç" onayından sonra uygulamada ek onay istemeden indirmeye başlıyor. | D×D | Kanıtlı | `KDDownloadManagerApp.swift:120`, `App.xaml.cs:128` |
| R23 | Win | DLL arama sırası: paketsiz, self-contained uygulama kullanıcının `%LOCALAPPDATA%\Programs` klasöründe. Klasör yalnızca kullanıcı tarafından yazılabilir; risk düşük. | D×O | Şüphe | yükleyici |
| R24 | İkisi | Çerezler diske ya da günlüğe yazılmıyor. Yalnızca yt-dlp için geçici 0600 dosyası oluşturulup siliniyor (testli). | — | İyi | `CookieVault.*` |

### 6. UI, sistem, performans

| # | Platform | Risk | O×E | Durum | Nerede |
| --- | --- | --- | --- | --- | --- |
| R30 | İkisi | Yönlendirme motorunun kapsamı düşük (Mac %21, Win %24): hangi linkin aria2'ye, hangisinin yt-dlp'ye gideceğine karar veren kod. Yanlış motora giden link, kullanıcıda "indirmiyor" diye görünür. | O×O | Kanıtlı (kapsam) | `RoutingEngine.*` |
| R25 | Mac | Arayüz kodunun kapsamı ~%0–10. Regresyonlar yalnızca elle ya da `KD_DEMO` ile yakalanıyor. | Y×O | Kanıtlı | `Views/*`, `StatusItemController` |
| R26 | Win | Explorer yeniden başlayınca tepsi simgesi: `TaskbarCreated` dinleniyor. Canlı doğrulanacak. | D×O | Şüphe | `TrayIcon.cs:47` |
| R27 | İkisi | Boştayken CPU: aria2 durum sorgusu 0,5 sn'de bir, yalnızca izlenen indirme varken. Boşta durması gerekiyor; ölçülecek. | O×O | Şüphe | `Aria2Engine.swift:poll` |
| R28 | Win | `ToUpperInvariant` kullanılıyor (rezerve adlar). Kültüre bağlı `ToUpper()` / `ToLower()` taraması Faz 1'de yapılacak. | D×O | Faz 1 | — |
| R29 | İkisi | Mac'te günlük yok, Windows'ta günlük yalnızca hatalar için. Kullanıcıdan gelen hatalarda kök neden bulmak zor. | Y×O | Kanıtlı | — |

## Ortam kontrolü (test isteminin 1. maddesi)

| Kontrol | Sonuç |
| --- | --- |
| SSH (anahtarla) | Çalışıyor: VM ağ adresi `192.168.206.132`, `~/.ssh/kd_windows_vm` |
| VM | Windows 11 Pro 26300, **ARM64** |
| .NET SDK | 10.0.404 (`C:\kd\dotnet`) |
| Windows App SDK | NuGet paketiyle geliyor (self-contained); ayrı kurulum gerekmiyor |
| git | **Yok.** Mevcut akış tar ve scp ile çalışıyor (`vm-sync.sh`); gerek yok. |
| node | **Yok.** Eklenti testleri Mac'te koşuyor; gerek yok. |
| yt-dlp, ffmpeg, aria2c | PATH'te yok, kurulu uygulamanın içinde var (`%LOCALAPPDATA%\Programs\KD Download Manager`) |
| Chrome / Edge | İkisi de kurulu |
| procdump, dotnet-counters | **Kuruldu**: ProcDump `C:\kd\tools\procdump` (Microsoft imzası geçerli), dotnet-counters 10.0.750501 (`%USERPROFILE%\.dotnet\tools`) |
| Boş disk | 15,1 GB (10 GB'lık dosya testi için sınırda) |
| `vmrun list` | VM'yi görüyor |
| `vmrun snapshot` | **Parola istiyor**: VM şifreli. Snapshot'ı ya siz VMware Fusion'dan alırsınız, ya da parolayı kendiniz girersiniz. |
| Mac araçları | Xcode 27.2, Swift 6.4.2, node, python3, aria2c/yt-dlp/ffmpeg/deno (Homebrew) var. SwiftLint 0.65.1 **kuruldu**. |
