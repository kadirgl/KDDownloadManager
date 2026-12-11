# KD Download Manager — Statik Analiz (Faz 1)

Kod: `test/qa-pass` dalı (1.10.10 + coverlet commit'i). Kodda hiçbir değişiklik yapılmadı.

## Çalıştırılan araçlar

| Platform | Araç | Sonuç |
| --- | --- | --- |
| Mac | `swift build` (Swift 6.4.2, Swift 6 dil modu = strict concurrency **zaten tam**), temiz derleme | **0 eşzamanlılık uyarısı**. Toplam 1 uyarı: kullanımdan kalkmış `String(cString:)` (`Support/PeerApp.swift:46`). Uzun tür denetimi (>300 ms) uyarısı yok. |
| Mac | `xcodebuild analyze` | Başarılı, ek bulgu yok. Not: Clang Static Analyzer yalnızca C/ObjC kodu analiz ediyor; projede C/ObjC kodu olmadığı için Swift tarafında derleyiciden fazlasını bulmuyor. |
| Mac | SwiftLint 0.65.1, varsayılan kurallar | 278 uyarı, hepsi biçim: `line_length` 204, `identifier_name` 22, işlev ve dosya uzunluğu / karmaşıklık 40, diğer 12. Güvenilirlikle ilgili bulgu yok. |
| Mac | SwiftLint, yalnızca risk kuralları (`force_unwrapping`, `force_try`, `implicitly_unwrapped_optional`, `discarded_notification_center_observer`, `unhandled_throwing_task`…) | 24 uyarı. Tek tek incelendi; hepsi ya güvenli ya kozmetik (aşağıdaki "Güvenli bulunanlar" listesi). `try!`, `fatalError`, `preconditionFailure` **hiç yok**. |
| Win | Roslyn, `AnalysisLevel=latest-recommended`, `NoWarn` boşaltıldı (CA1416 ve CS8618 dahil açık), Debug ARM64, VM'de | Derleme başarılı. **Nullable (CS86xx) uyarısı 0.** Analiz uyarıları (tekil konum): CA1310 27, CA1305 23, CA1859 22, CA1001 6, CA1822 5, CA1806 4, CA1716 2, CA1051 2, CA2211 1, CA1861 1, CA1838 1, CA1401 1 (toplam 95; derleme günlüğü her uyarıyı iki kez yazıyor). |
| Win | Desen taraması: `async void`, `.Result` / `.Wait()`, `new HttpClient`, `CancellationTokenSource`, olay `+=` / `-=`, `Task.Run` ve UI erişimi, kültürsüz `ToUpper` / `ToLower` | Bulgular aşağıda. `ToUpper()` / `ToLower()` kültürsüz kullanımı **yok** (hepsi `Invariant`). |
| Win | `TreatWarningsAsErrors` denemesi | Ayrıca yapılmadı. Uyarıların tam listesi yukarıda; bu ayarla açılırsa derleme bu uyarılarda durur. Hepsinin düzeltilmesi ya da bilinçli susturulması gerekir. |

## Bulgular

Önem dereceleri BUGS.md ile aynı: P0 (çökme, veri kaybı, güvenlik), P1 (ana özellik bozuk), P2 (kötü deneyim), P3 (kozmetik). Burada yalnızca **risk**; hata olarak kaydedilmeden önce testle tekrar üretilecek.

| ID | Platform | Dosya:satır | Risk | Açıklama | Öneri |
| --- | --- | --- | --- | --- | --- |
| SA-01 (**düzeltildi**, KDDM-S-001) | **İkisi** | Mac `Store/DownloadStore.swift:782-788` + `Store/DownloadArchive.swift:141-144`; Win `Store/DownloadStore.cs:644-651` + `Store/DownloadArchive.cs:138-147` | **P1 (veri kaybı)** | Liste dosyası yazılamazsa (disk dolu, Defender/OneDrive/yedekleme kilidi, salt okunur dosya) hata yutuluyor, ama `lastSaved` yine de güncelleniyor. Aynı durum bir daha kaydedilmiyor; uygulama başka bir değişiklik olmadan kapanırsa son değişiklikler diskte yok. Windows'ta yalnızca `IOException` yakalanıyor: `UnauthorizedAccessException` `Save()`'den dışarı fırlıyor. `Shutdown()` içinde bu olursa `engine.Shutdown()` hiç çağrılmıyor (aria2 düzgün kapanmıyor; Job Object onu yine de öldürüyor). | Yazma sonucunu döndür, başarısızsa `lastSaved`'i güncelleme ve tekrar dene. Win'de bütün G/Ç istisnalarını yakala. Testi: salt okunur ya da kilitli dosyaya kayıt, sonra yeniden açılış. |
| SA-02 (tekrar üretilemedi) | Mac | `Store/DownloadArchive.swift:138` | P2 | `encode` başarısız olursa `Data()` dönüyor ve **boş dosya** yazılıyor. Bir sonraki açılışta liste boş gelir (bozuk kopyası yedeklenir). Kodlama hatası pratikte çok olası değil. | Kodlama hatasında hiç yazma. |
| SA-03 (**düzeltildi**, KDDM-W-001) | Win | `Store/DownloadStore.cs:686-687` | P2 | Rezerve adlar eksik: `COM5–9`, `LPT4–9` ve üst simgeli `COM¹²³` / `LPT¹²³` yok. Yalnızca son uzantı atılıyor: `con.tar.gz`, `nul.part.mp4` yakalanmıyor (Windows 10'da bunlar da rezerve). Sonuç: indirme "dosya oluşturulamadı" hatasıyla düşer ya da aygıta yazar. | Adın ilk noktasına kadar olan kısmı karşılaştır; tam liste. Faz 2 birim testleri. |
| SA-04 (**geri çekildi**) | Win | `Engine/Aria2Engine.cs:213-221` (`async void StartPolling`) | P2 | `Poll()` içinde (`Apply` vb.) beklenmeyen bir istisna olursa döngü biter, `polling=false` olur, istisna `SafeContext`'te günlüğe yazılır. Ama **yeni bir komut gelene kadar hiçbir indirmenin ilerlemesi güncellenmez**: arayüz donmuş gibi görünür. Mac'te `poll()` atmıyor (Swift'te hata türü yok), sorun yok. | Döngü gövdesini try/catch ile sar, hatada günlüğe yazıp devam et. |
| SA-05 | Win | `Engine/Aria2Engine.cs:146`, `201`, `213`; `Engine/YtDlpEngine.cs:149`; `Engine/RoutingEngine.cs:46`; `Support/AppUpdater.cs:141`, `254`; `Views/OnboardingPage.cs:222` | P3 | Olay işleyicisi olmayan 8 `async void` yöntem. Hepsi `SafeContext` (Program.cs) sayesinde çökmüyor, istisnalar günlüğe yazılıyor. İncelenenlerde (`Add`, `Send`) gövde try/catch ile korunuyor. Kalan risk SA-04. | `async Task` + bilinçli `_ =` ile gözlemlenebilir yap (isteğe bağlı). |
| SA-06 | Win | Bkz. CA1310 listesi: `Engine/YtDlpEngine.cs:184,281,432`, `Engine/VideoFormats.cs:21,107,113,123`, `Engine/Aria2Engine.cs:263`, `Models/DownloadItem.cs:30,112`… | P3 | Kültüre duyarlı `StartsWith` / `EndsWith(string)` (ordinal değil). Büyük/küçük harf duyarlı oldukları için Türkçe I/ı sorunu **yok**. Ama ICU, sıfır genişlikli ve yok sayılabilir karakterleri atlıyor: örneğin `"​ERROR:"` `StartsWith("ERROR:")` true döner. Ayrıca bu çağrılar daha yavaş. yt-dlp çıktısı gibi makine metinlerinde ordinal olmalı. | `StringComparison.Ordinal`. |
| SA-07 | Win | CA1305: `Engine/Aria2Engine.cs:98-156` (aria2'ye giden sayılar), `Engine/YtDlpEngine.cs:339,347`, `Support/CookieVault.cs:63`, `int.Parse` `Engine/Aria2Engine.cs:356`, `Models/DownloadItem.cs:163`, `Support/ErrorText.cs:93`, `Support/L.cs:120` | P3 | Tamsayılar kültüre göre biçimleniyor ve ayrıştırılıyor. Türkçe dahil çoğu dilde sonuç aynı. Bazı kültürlerde eksi işareti U+2212 oluyor, ama değerler negatif değil. `double` biçimlemesi bulunmadı (virgül/nokta sorunu yok). | `CultureInfo.InvariantCulture`; Faz 7'de sistem dili Türkçe yapılarak doğrulanacak. |
| SA-08 | Win | `Support/PeerProcess.cs:36`, `Tray/TrayIcon.cs:345`, `Views/PanelWindow.cs:46` (CA1806) | P3 | Win32 dönüş değerleri yok sayılıyor. PeerProcess'teki ilk çağrı yalnızca boyut sorgusu (doğru kullanım); ReleaseDC ve DwmSetWindowAttribute'ta hata yalnızca görsel. | Gerek yok, isteğe bağlı. |
| SA-09 | Win | CA1001: `App.xaml.cs:21`, `Bridge/ExtensionBridge.cs:19`, `Engine/RoutingEngine.cs:10`, `Store/DownloadStore.cs:15`, `Support/AppUpdater.cs:28`, `Views/AddLinkPage.cs:14` | P3 | Dispose edilebilir alanları olan türler `IDisposable` değil. Hepsi uygulama ömrü boyunca tek örnek, sızıntı olarak birikmiyor. `CancellationTokenSource` örnekleri (`AppUpdater.cs:262`, `AddLinkPage.cs:142`, `RoutingEngine.cs:57`, `DownloadStore.cs:542`) yeniden atanırken eskisi dispose edilmiyor. Zamanlayıcısız CTS'de pratik bir sızıntı yok. | Düşük öncelik. |
| SA-10 | Win | `Program.cs:31` | P3 | İkinci kopya etkinleştirmeyi `Task.Run(...).Wait()` + `.Wait(5 sn)` ile yönlendiriyor. Ana iş parçacığında, ama süre sınırlı; kilitlenme yok, en fazla 5 sn bekleme. | Gerek yok. |
| SA-11 | Win | `Engine/Aria2Engine.cs:84-91` | P3 | İptalde `Task.Run` iş parçacığı havuzunda `client` alanını okuyor. Diğer erişimler UI iş parçacığında; küçük bir veri yarışı. Sonuç en kötü ihtimalle dosyanın silinmemesi. | `client`'ı yakalayıp gönder. |
| SA-12 | Mac | `Support/PeerApp.swift:46` | P3 | Kullanımdan kalkmış `String(cString:)`. | `String(decoding:as:)`. |
| SA-13 | İkisi | Mac: 143 `try?`; Win: 53 boş `catch { }` | Bilgi | Çoğu bilinçli: en iyi çaba ile silme, isteğe bağlı bilgi. Önemli olanlar SA-01, SA-02 ve RISK_MAP R2 (Job Object ataması). Geri kalanların ortak sorunu: **günlük yok**. Hata yutulduğunda iz kalmıyor (RISK_MAP R29). | Canlı Test Modu için kategorili günlük (network, download, torrent, ytdlp, extension, ui); yutulan hatalar en azından debug düzeyinde yazılsın. |

## İncelenip güvenli bulunanlar (yanlış alarm)

- **SwiftLint `force_unwrapping` (5):**
  - `Bridge/ExtensionBridge.swift:58` sabit port;
  - `Engine/Aria2Client.swift:16` sabit URL biçimi;
  - `Engine/RoutingEngine.swift:126-127` hemen öncesindeki filtre `caps[index] != nil` olduğunu garanti ediyor;
  - `Engine/Aria2Engine.swift:267` sözlüğün kendi anahtarları üzerinden.
- **`implicitly_unwrapped_optional` (8):** AppKit / QuickLook protokol imzaları gereği.
- **`discarded_notification_center_observer` (3):** `Aria2Engine.swift:57`, `YtDlpEngine.swift:62`, `DownloadStore.swift:103`. Uygulama ömrü boyunca yaşayan nesneler, `[weak self]` var; sızıntı yok.
- **`unhandled_throwing_task`:** `Aria2Engine.swift:153`. Task'ın hatası `await startup.value` ile yakalanıyor.
- **`@unchecked Sendable` (2):**
  - `Support/PipeLines.swift:25` `readabilityHandler` sıralı çağrılıyor, `flush` aynı işleyicinin içinde;
  - `Support/AppUpdater.swift:387` durum `NSLock` ile korunuyor.
- **`MainActor.assumeIsolated`:** 9 yer, hepsi `.main` kuyruğunda çalışan NotificationCenter / NWListener geri çağrılarında. Doğru.
- **`nonisolated(unsafe)`:** `YtDlpEngine.swift:574-575` değişmez Regex sabitleri.
- **Windows olay abonelikleri:** 86 `+=` / 4 `-=`. Çoğu kontrolün kendi olayı ya da uygulama ömrü boyunca yaşayan nesneler. Uzun ömürlü kaynağa abone olan iki yer doğru eşleşmiş:
  - `RowView` `Loaded` / `Unloaded`'da `item.PropertyChanged`;
  - `ListPage` store ve updater olayları.
- **HttpClient:** Tek bir statik örnek (`AppUpdater.cs:55`). Her istekte yeni istemci oluşturulmuyor.
- **UI iş parçacığı:** Windows köprüsü istekleri iş parçacığı havuzunda okuyor, `onAdd` / `onHello`'yu `SynchronizationContext.Post` ile UI'a geçiriyor (`ExtensionBridge.cs:106`). Mac'te köprü `.main` kuyruğunda.
- **TLS ve süreç argümanları:** Faz 0'da doğrulandı (RISK_MAP R3, R10).

## Sonraki adım (Faz 2) için çıkarımlar

1. **SA-01 ilk düzeltilecek aday:** veri kaybı, iki platformda da var. Test: yazılamayan arşiv → değişiklik → yeniden yazılabilir hale getir → kaydedilmiş olmalı.
2. **SA-03:** Windows rezerve ad testleri (test istemindeki tam liste).
3. **SA-04:** poll döngüsünün bir istisnadan sonra da sürdüğünü gösteren test.
4. **Segment testleri uygulanamaz:** Test istemindeki "segment hesaplama" testlerinin bizim kodda karşılığı yok, segmentleri aria2 yapıyor (bkz. ARCHITECTURE.md). Yerine yapılacaklar:
   - RoutingEngine (kapsam %21–24);
   - DownloadCategory (%18–41);
   - durum geçişleri (bitmiş indirmeyi duraklatma, iptal edileni devam ettirme);
   - dosya adı tablosu.

## Faz 2 sonrası güncelleme

- **SA-01:** Testle iki platformda tekrar üretildi ve düzeltildi (KDDM-S-001, commit `82530ec`).
- **SA-02 tekrar üretilemedi:** Kaydedilen alanlar (metin, tamsayı, tarih) JSONEncoder'ı başarısız yapamıyor; başarısız olan bir test yazılamadı. Kuramsal risk olarak bırakıldı, kodda değişiklik yapılmadı.
- **SA-03:** Testle tekrar üretildi ve düzeltildi (KDDM-W-001, commit `27acfd7`). Not: VM'deki Windows 11 26300 bu adlara artık dosya olarak izin veriyor. Risk Windows 10 içindir; uygulama en düşük Windows 10 1809'u destekliyor.
- **SA-04 geri çekildi:** `Poll()`'un bütün gövdesi (`Multicall` + `Apply`) catch-all ile sarılı; bir istisnadan sonra döngü sürüyor. Statik bulgu yanlış alarmdı.
