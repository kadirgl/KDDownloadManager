# KD Download Manager — Hata Kayıtları

**Kayıt dalı:** `test/qa-pass`. Sürüm 1.10.10'a göre.

**Ortam:**
- **Mac:** macOS 27.2.1, Apple Silicon.
- **Windows:** VM, Windows 11 Pro 26300, ARM64 yerel. x64 emülasyonda **çalıştırılmadı**.

**Doğrulama:**
- **Mac:** `swift test`.
- **Windows:** Mac'te `dotnet test`, Windows mantık katmanı.
- **VM:** `dotnet test`, bütün testler: **193/193** (Faz 3 sonu, ortak test sunucusu açıkken).
- **Ortak test sunucusu:** `Tests/Server/kdtest_server.py`; Mac 127.0.0.1, VM 192.168.206.1 (VMware ağı) üzerinden.

## Özet

| ID | Önem | Bölüm | Başlık | Platform | Durum |
| --- | --- | --- | --- | --- | --- |
| KDDM-S-001 | P1 | Kalıcı veri | Yazılamayan indirme listesi kaydedildi sayılıyor, son değişiklikler kayboluyor | Mac + Windows | Düzeltildi, doğrulandı |
| KDDM-W-001 | P2 | Dosya sistemi | Rezerve aygıt adları eksik (COM5–9, LPT4–9, `con.tar.gz`…) | Windows (10) | Düzeltildi |
| KDDM-W-002 | P2 | Dosya sistemi / güvenlik | Dosya adında sağdan sola yazım ve sıfır genişlikli işaretler kalıyor (uzantı gizleme) | Windows | Düzeltildi, doğrulandı |
| KDDM-W-003 | P2 | Dosya sistemi | Uzun ad kısaltılınca sonda "." kalıyor; Windows atınca dosya listede yazan yerde olmuyor | Windows | Düzeltildi, doğrulandı |
| KDDM-S-002 | P3 | UI / durum | Listeden kaldırılmış indirme eski satırdan duraklat/devam ile motorda yeniden başlıyor | Mac + Windows | Düzeltildi, doğrulandı |
| KDDM-S-006 | **P1** | Dosya sistemi / veri | Klasörde aynı adlı dosya varsa üzerine yazılıyor (aria2 `--continue`) | Mac + Windows | Düzeltildi, doğrulandı (Faz 3) |
| KDDM-S-008 | **P1** | Güvenlik | İnen dosyalarda karantina / Mark of the Web yok; Gatekeeper ve SmartScreen denetlemiyor | Mac + Windows | Düzeltildi, doğrulandı (Faz 3) |
| KDDM-S-003 | P2 | HTTP / dosya adı | Content-Disposition'da tırnaklı ham UTF-8 ad bozuk kaydediliyor ("YÄ±llÄ±k") | Mac + Windows | Düzeltildi, doğrulandı (Faz 3) |
| KDDM-S-004 | P2 | HTTP / bütünlük | Duraklatılmışken sunucudaki dosya değişirse eski + yeni karışımı "tamamlandı" sayılıyor | Mac + Windows | **Açık**: karar gerekiyor |
| KDDM-S-007 | P2 | Dosya sistemi | İndirme sürerken yarım dosya silinirse, diskte olmayan dosya "tamamlandı" görünüyor | Mac + Windows | Düzeltildi, doğrulandı (Faz 3) |
| KDDM-S-005 | P3 | HTTP / hata mesajı | Sertifika hatası ~112 sn boşuna yeniden deneniyor, mesaj İngilizce ve teknik; "No URI available." | Mac + Windows | Düzeltildi, doğrulandı (Faz 3) |
| KDDM-S-009 | P3 | Hız sınırı | İndirmeye özel hız sınırı hedefin %6–14 altında kalıyor (hedef ±%10) | Mac + Windows | Açık (gözlem, aria2) |

**Dağılım:** P0: 0 · P1: 3 · P2: 6 · P3: 3. Açık: 2 (KDDM-S-004, KDDM-S-009).

---

## KDDM-S-001: Yazılamayan indirme listesi kaydedildi sayılıyor

- **Platform:** Mac ve Windows (VM, ARM64 yerel).
- **Önem:** P1 (veri kaybı).
- **Bölüm:** Kalıcı veri.
- **Tekrar üretme:**
  1. `downloads.json` yazılamaz hale gelir: disk dolu, Defender/OneDrive/yedekleme kilidi, salt okunur dosya ya da klasörün yerinde bir dosya. Testte klasörün yerine dosya kondu.
  2. Bir indirme eklenir ve liste kaydedilir.
  3. Dosya yeniden yazılabilir hale gelir; liste yine kaydedilir.
- **Beklenen:** İkinci kayıtta liste diske yazılır.
- **Gerçek:**
  - Liste diske yazılmıyor. İlk yazma hatası yutuluyordu ama `lastSaved` güncelleniyordu; aynı içerik bir daha yazılmıyordu.
  - Uygulama başka bir değişiklik olmadan kapanırsa son değişiklikler kaybolur.
  - Windows'ta salt okunur dosyada `UnauthorizedAccessException` `Save()`'den dışarı çıkıyordu. Kapanışta `Shutdown()` içinde olursa motor durdurulmadan kalıyordu.
- **Kanıt:**
  - Mac `failedSaveIsRetried` ve Windows `FailedSaveIsRetried` eski kodda başarısız.
  - VM'de `ReadOnlyArchiveDoesNotThrow` eski kodda `System.UnauthorizedAccessException : Access to the path is denied.` ile başarısız.
- **Kök neden:**
  - Mac: `Store/DownloadArchive.swift:141-144` (`try?`), `Store/DownloadStore.swift:786-787`.
  - Win: `Store/DownloadArchive.cs:138-147` (yalnızca `IOException` yakalanıyordu), `Store/DownloadStore.cs:649-651`.
- **Düzeltme:** `write` / `Write` sonucu döndürüyor; yazılamadıysa `lastSaved` güncellenmiyor, otomatik kayıt bir sonraki turda yeniden deniyor. Windows'ta `UnauthorizedAccessException` ve `SecurityException` da yakalanıyor. Commit `82530ec` `[shared]`.
- **Regresyon testleri:** Mac `StoreTests.failedSaveIsRetried`; Win `StoreTests.FailedSaveIsRetried`, `StoreTests.ReadOnlyArchiveDoesNotThrow` (`[WindowsFact]`).
- **Diğer platformda:** Evet, ikisinde de vardı.
- **VM'ye özgü mü:** Hayır.

## KDDM-W-001: Rezerve aygıt adları eksik

- **Platform:** Windows.
- **Önem:** P2.
- **Bölüm:** Dosya sistemi.
- **Tekrar üretme:** `DownloadStore.SanitizedFileName` şu adları değiştirmeden döndürüyor: `COM5.txt`, `lpt9.zip`, `COM¹.txt`, `CONIN$`, `con.tar.gz`, `nul.part.mp4`, `aux .mp4`.
- **Beklenen:** Ad aygıt adı olmaktan çıkarılır (`_` öneki).
- **Gerçek:** 16 test durumundan 11'i başarısız.
- **Kök neden:** `Store/DownloadStore.cs:686-687`. Liste eksikti (COM1–4, LPT1–3); `GetFileNameWithoutExtension` yalnızca son uzantıyı atıyordu.
- **Düzeltme:** Tam liste, ilk noktaya kadar karşılaştırma, sondaki boşluklar atılıyor (`IsReservedDeviceName`). Commit `27acfd7` `[win]`.
- **Regresyon testi:** `FileNameTests.ReservedDeviceNames` (16 durum).
- **Diğer platformda:** Hayır; macOS'ta aygıt adı kavramı yok.
- **VM'ye özgü mü:** **Evet, dikkat.** VM'deki Windows 11 26300 bu adların hepsine dosya olarak izin veriyor (VM'de denendi). Kullanıcıya etkisi Windows 10'da (uygulamanın en düşük sürümü 1809). **Gerçek Windows 10'da doğrulanmalı.**

## KDDM-W-002: Dosya adında yön ve sıfır genişlikli işaretler kalıyor

- **Platform:** Windows.
- **Önem:** P2 (güvenlik: uzantı gizleme).
- **Bölüm:** Dosya sistemi.
- **Tekrar üretme:** Ad `"fatura‮fdp.exe"` (sağdan sola yazım işareti) ile `SanitizedFileName` çağrılır.
- **Beklenen:** İşaret temizlenir. Mac'te `CharacterSet.controlCharacters` biçim karakterlerini (Cf) de kapsadığı için temizleniyor.
- **Gerçek:** İşaret adda kalıyor. Gezgin dosyayı `faturaexe.pdf` gibi gösterir, gerçek uzantı `.exe`.
- **Kök neden:** `Store/DownloadStore.cs:685`. `char.IsControl` yalnızca Cc kategorisini kapsıyor.
- **Düzeltme:** Unicode Format (Cf) karakterleri de `-` oluyor. Commit `7e5cf90` `[win]`.
- **Regresyon testleri:** Win `FileNameTests.SanitizeEdgeCases`; Mac `FileNameTests.sanitizeEdgeCases` (Mac'te geçiyordu, parity için eklendi).
- **Diğer platformda:** Hayır.
- **Açık kalan:** Adı uygulama vermediğinde dosya adını aria2 veya yt-dlp kendisi seçiyor. O yolda bu işaretler canlı testle (Faz 3) kontrol edilecek.

## KDDM-W-003: Kısaltılan adın sonunda nokta kalıyor

- **Platform:** Windows.
- **Önem:** P2.
- **Bölüm:** Dosya sistemi.
- **Tekrar üretme:** 150 karakter sınırı tam bir noktadan sonra geliyor ve kullanılabilir bir uzantı yok. Örnek ad: `"a"×149 + ". " + "b"×30`.
- **Beklenen:** Ad "." ya da " " ile bitmez.
- **Gerçek:** Ad "." ile bitiyor. Windows sondaki noktayı sessizce atıyor; dosya, listenin ve motorun beklediği adla oluşmuyor.
- **Kök neden:** `Store/DownloadStore.cs:698` (`LimitedFileName`, düzeltme öncesi satır) yalnızca boşlukları kırpıyordu.
- **Düzeltme:** Kısaltmadan sonra sondaki noktalar ve boşluklar da kırpılıyor. Commit `7e5cf90` `[win]`.
- **Regresyon testi:** `FileNameTests.SanitizeEdgeCases` (düzeltme geri alınınca başarısız olduğu ayrıca doğrulandı).
- **Diğer platformda:** Hayır; macOS sondaki noktayı korur.

## KDDM-S-002: Listeden kaldırılmış indirme yeniden başlıyor

- **Platform:** Mac ve Windows.
- **Önem:** P3 (kullanıcı yolu dar: eski satırdan gelen tıklama, menü ya da kısayol).
- **Bölüm:** UI / durum makinesi.
- **Tekrar üretme:**
  1. İndirme duraklatılır.
  2. İndirme iptal edilir, ya da silinir ve geri alma süresi beklenir.
  3. Aynı öğe için `togglePause` çağrılır.
- **Beklenen:** Motora hiçbir komut gitmez.
- **Gerçek:** `engine.resume` çağrılıyor. Dosya listede görünmeden inmeye devam ederdi.
- **Kanıt:** Mac `staleRowDoesNotResurrect` ve Win `StaleRowDoesNotResurrect` eski kodda başarısız.
- **Kök neden:** Mac `Store/DownloadStore.swift:656`; Win `Store/DownloadStore.cs:521`. Öğenin listede olup olmadığına bakılmıyordu.
- **Düzeltme:** Öğe listede değilse hiçbir şey yapılmıyor. Commit `e749441` `[shared]`.
- **Regresyon testleri:** `staleRowDoesNotResurrect` ve `bulkCommandsRespectStates` (iki platform).
- **Diğer platformda:** Evet, ikisinde de vardı.

---

# Faz 3: entegrasyon (ortak test sunucusu)

## KDDM-S-006: Aynı adlı eski dosyanın üzerine yazılıyor

- **Platform:** Mac ve Windows.
- **Önem:** P1 (veri kaybı).
- **Bölüm:** Dosya sistemi.
- **Tekrar üretme:**
  1. İndirme klasöründe `rapor.pdf` var; yanında `.aria2` dosyası yok. Örneğin daha önce tarayıcıyla indirilmiş.
  2. Aynı adla inecek bir link eklenir.
- **Beklenen:** Eski dosya korunur; yenisi başka bir adla iner.
- **Gerçek:** Eski dosyanın içeriği yenisiyle değişti, indirme aynı adı aldı. Kullanıcının dosyası sessizce kayboldu.
- **Kanıt:**
  - `SharedServerSpecialTests.nameConflict` düzeltmeden önce başarısızdı.
  - Düz `aria2c` ile tekrar üretildi: `--continue=true` açıkken eski dosya ezildi, kapalıyken yeni dosya `kd-c.1.bin` adını aldı.
- **Kök neden:**
  - Mac `Engine/Aria2Daemon.swift:26`, Win `Engine/Aria2.cs:86`: `--continue=true`.
  - Bu seçenek, kontrol dosyası olmayan aynı adlı dosyayı "baştan sırayla inmiş yarım dosya" sayıyor.
  - Aynı nedenle, kontrol dosyası kaybolmuş çok parçalı bir yarım dosya da bozuk birleştirilebilirdi.
- **Düzeltme:**
  - Seçenek kaldırıldı. Kaldığı yerden devam `.aria2` kontrol dosyasıyla zaten oluyor. Bu, kesilip yeniden başlatılan bir indirmenin segment ortasından sürmesiyle ve SHA-256'nın tutmasıyla doğrulandı.
  - Aynı adlı dosya varsa aria2 yenisini `ad.1.uzantı` olarak kaydediyor.
  - Commit `e8a7a4e` `[shared]`.
- **Regresyon testleri:** `nameConflict` (Mac), `NameConflict` (Win VM). İkisi de geçiyor; sonuç adları `kd-conflict-….1.bin`.
- **Not:** Yeni dosyanın adı aria2 biçiminde (`ad.1.uzantı`). Uygulamanın kendi kopyalarında kullandığı `ad (1).uzantı` biçiminden farklı; yalnızca görünüş farkı.

## KDDM-S-008: Karantina / Mark of the Web yok

- **Platform:** Mac ve Windows.
- **Önem:** P1 (güvenlik).
- **Bölüm:** Güvenlik. Faz 4 konusu, Faz 3'te bulundu.
- **Tekrar üretme:**
  - **Mac:** 1.10.10 ile `KD_ENGINE_TEST` üzerinden yerel sunucudan `.exe` ve `.dmg` indirildi. `xattr -l` çıktısında yalnızca `com.apple.provenance` vardı, `com.apple.quarantine` yoktu.
  - **Windows (VM):** İnen dosyaların tek akışı `:$DATA` idi; `Zone.Identifier` yoktu.
- **Beklenen:** Tarayıcılar gibi işaret konur. Böylece Gatekeeper, SmartScreen ve Office Korumalı Görünüm ilk açılışta dosyayı denetler.
- **Gerçek:** Dosyayı aria2/yt-dlp yazıyor ve süreçlerde karantina açık değil. İndirilen bir program denetlenmeden açılabiliyordu.
- **Kök neden:** Uygulama hiçbir yerde işaret koymuyordu. Kodda `quarantine` geçen tek yer güncelleyicinin işareti kaldırmasıydı.
- **Düzeltme:**
  - İndirme tamamlanınca dosyaya işaret konuyor; torrentte klasördeki her dosyaya.
    - Mac: `Support/Quarantine.swift`, `kLSQuarantineTypeWebDownload`.
    - Windows: `Support/MarkOfTheWeb.cs`, `ZoneId=3`.
  - Kaynak adres yalnızca şema + sunucu + yol olarak yazılıyor. Soru kısmı ve kullanıcı bilgisi oturum anahtarı taşıyabildiği için yazılmıyor.
  - FAT32 gibi akış desteklemeyen birimlerde sessizce atlanıyor.
  - Commit `090011c` `[shared]`.
- **Regresyon testleri:**
  - Ortak senaryolarda tamamlanan her dosya işareti taşımak zorunda (iki platform).
  - Birim testleri: `quarantine`, `MarkOfTheWebOrigin`, `MarkOfTheWebIsWritten`.
- **Kullanıcıya etkisi:** İndirilen uygulamalar artık tarayıcıdan inmiş gibi ilk açılışta uyarı gösterebilir. Bu beklenen davranış.

## KDDM-S-003: Ham UTF-8 dosya adı bozuk kaydediliyor

- **Platform:** Mac ve Windows.
- **Önem:** P2.
- **Bölüm:** HTTP / dosya adı.
- **Tekrar üretme:** Sunucu `Content-Disposition: attachment; filename="Yıllık Rapor (son).pdf"` gönderiyor; tırnak içinde ham UTF-8 bayt. Türkçe sitelerde yaygın.
- **Beklenen:** `Yıllık Rapor (son).pdf`.
- **Gerçek:** `YÄ±llÄ±k Rapor (son).pdf`. aria2 baytları latin-1 sanıyor.
- **Kök neden:** aria2'ye `--content-disposition-default-utf8=true` verilmiyordu. `filename*=UTF-8''…` biçimi zaten doğruydu.
- **Düzeltme:** Seçenek iki platformda da eklendi. Commit `caf1dfb`.
- **Regresyon testi:** Ortak senaryo `cd-quoted`. Mac'te düzeltmeden önce başarısızdı; şimdi iki platformda geçiyor.
- **Windows'ta düzeltme öncesi hali:** VM'de ayrıca denenmedi. Aynı aria2 sürümü ve aynı seçenekler kullanıldığı için aynı hatanın orada da olduğu varsayıldı.

## KDDM-S-004 (AÇIK): Devam ederken sunucudaki dosya değişti

- **Platform:** Mac ve Windows.
- **Önem:** P2 (sessiz bozulma; seyrek).
- **Bölüm:** HTTP / bütünlük.
- **Tekrar üretme:**
  1. 16 MB'lık dosyanın dörtte biri indikten sonra duraklatılır.
  2. Sunucudaki dosya aynı boyutta ama farklı içerikle değişir; ETag ve içerik değişiyor.
  3. Devam edilir.
- **Beklenen:** Ya yeni dosya baştan, bütün olarak iner ya da "sunucudaki dosya değişti" hatası verilir.
- **Gerçek:** Eski ve yeni içeriğin karışımı "tamamlandı" sayılıyor (iki platform). Boyut değişirse aria2 bunu yakalıyor; aynı boyut yakalanmıyor.
- **Kök neden:** aria2 devam ederken `If-Range` göndermiyor, ETag veya Last-Modified denetlemiyor. Uygulama yanıt başlıklarını görmüyor; RPC başlıkları vermiyor.
- **Önerilen düzeltme (karar gerekiyor):**
  1. İndirme başlarken ayrı bir HEAD/GET (`Range: 0-0`) isteğiyle ETag ve Last-Modified kaydedilir.
  2. Devamdan önce aynı istek tekrarlanır; değer değiştiyse yarım dosya silinip baştan indirilir.
- **Bu düzeltmenin riskleri:**
  - Her indirmeye bir istek eklenir.
  - Tek kullanımlık indirme linkleri, ek istek yüzünden boşa harcanabilir (Broadcom vb.).
- **Test:** `contentChangedWhilePaused` / `ContentChangedWhilePaused`. Mac'te `withKnownIssue` ile işaretli; Windows yalnızca sonucu kaydediyor.

## KDDM-S-007: Silinen yarım dosya "tamamlandı" görünüyor

- **Platform:** Mac ve Windows. Windows'ta da aria2 açık dosyanın silinmesine izin veriyor.
- **Önem:** P2.
- **Bölüm:** Dosya sistemi.
- **Tekrar üretme:** İndirme sürerken yarım dosya silinir.
- **Beklenen:** "Tamamlandı" denmez.
- **Gerçek:** aria2 silinen dosyaya yazmayı sürdürüp "bitti" diyor. Satır "tamamlandı" oluyor ama dosya yok; Aç ve Göster işe yaramıyor.
- **Kök neden:** Mac `Engine/Aria2Engine.swift:346`, Win `Engine/Aria2Engine.cs:312`. Tamamlanınca hedefin diskte olup olmadığına bakılmıyordu.
- **Düzeltme:** Hedef yoksa "İndirilen dosya bulunamadı; indirme sürerken silinmiş ya da taşınmış olabilir" hatası. Commit `19efa13`.
- **Regresyon testleri:** `partialFileDeleted` / `PartialFileDeleted`. İkisi de düzeltmeden önce başarısızdı.

## KDDM-S-005: Sertifika hatası 2 dakika yeniden deneniyor; İngilizce mesajlar

- **Platform:** Mac ve Windows.
- **Önem:** P3.
- **Bölüm:** HTTP / hata mesajı.
- **Tekrar üretme:** Kendinden imzalı ya da süresi dolmuş sertifikalı bir HTTPS adresi; ya da HTTP'den böyle bir adrese 301.
- **Beklenen:** Hemen, anlaşılır bir hata.
- **Gerçek:** ~112 sn sonra düşüyordu (0/5/15/30/60 sn arayla otomatik yeniden deneme). Mesaj teknikti:
  - Mac: `SSL/TLS handshake failure: Invalid certificate chain`.
  - Windows: `… Sertifika zinciri güvenilmeyen bir yetkili tarafından verildi. (80090325)`.
  - Bağlantı sürekli koptuğunda da `No URI available.` gösteriliyordu.
- **Güvenlik açısından:** TLS doğrulaması hiçbir yerde kapatılmıyor; Mac, Windows ve eklenti tarandı. Reddetme doğruydu, sorun yalnızca kullanıcı deneyimiydi.
- **Kök neden:** aria2 TLS hatasını kod 1 ile bildiriyor; uygulama bunu bağlantı hatası sanıyordu. Bkz. `Aria2Engine.retryWithSingleConnection`, `ErrorText.aria2`.
- **Düzeltme:** Sertifika hatası kalıcı sayılıyor ve yerel bir mesajla hemen düşüyor. `No URI available` da yerel mesaja çevrildi. Commit `1ccc571`.
- **Regresyon:**
  - Senaryolar `https-self-signed`, `https-expired`, `http-to-self-signed` (`maxSeconds` 30); `drop-always` (mesaj).
  - ErrorText birim testleri.
  - Sonuç: Mac 0 sn, Windows 2–3 sn.

## KDDM-S-009 (AÇIK, gözlem): Hız sınırı biraz düşük kalıyor

- **Ölçüm:** 1 MiB/sn sınırla 20 sn ölçüldü.
  - Mac: −6 % … −10 % (20 sn pencereyle 5 ölçüm; 10 sn pencerede bir kez −15 %, örnekleme hatası).
  - Windows VM: −10 % … −14 %.
- **Hedef:** ±%10.
- **Neden:** Uygulama aria2'ye değeri olduğu gibi veriyor (`max-download-limit`). Sapma aria2'nin hız sınırlayıcısından geliyor.
- **Öneri:** Düzeltme için değeri ~%7 yüksek vermek gerekir; bu bir hile olur. Önce gerçek internet bağlantısında ölçülmeli (Faz 6).
- **Test:** ±%15'te duruyor. Sınır yok sayılırsa yakalar.

## Faz 3: hata olmadığı doğrulananlar (iki platform, aynı sonuç)

**Tamam:**
- **Range ve aktarım biçimleri:** Range (206) ve Range yok (200 → tek bağlantı); chunked; 0 bayt.
- **Yönlendirme:** 301/302/307/308; yönlendirme döngüsü ("Çok fazla yönlendirme").
- **HTTP durumları:** 403/404/416 hemen düşüyor. 429/500 yeniden deneniyor, ~112 sn sonra anlaşılır mesajla düşüyor; 503 ~23 sn.
- **Kopan bağlantı:** Bir kez kopan bağlantı kaldığı yerden tamamlanıyor, SHA-256 doğru. Hep kopan ~115 sn sonra düşüyor.
- **Hatalı gövde:** Kısa gövde ve istenmemiş gzip'te "tamamlandı" denmiyor. Mac'te 0 sn, Windows'ta 115 sn sürüyor (küçük fark).
- **Content-Disposition:** düz, `filename*`, ikisi birlikte, inline; Türkçe adlar.
- **Yol aşımı:** `filename="../../kacak.txt"` yok sayılıyor, ad URL'den alınıyor; klasör dışına yazılmıyor.
- **Takılan sunucu:** 60 sn'de fark ediliyor ("sırada", yeniden deneme).
- **Yetim süreç:** İptalde ve çökmede yt-dlp / aria2c / ffmpeg kalmıyor.
  - Mac: `kill -9` ile denendi.
  - Windows: test süreci öldürüldü; Job Object çalışıyor.
- **Eklenti köprüsü:** 10 eşzamanlı `/add` kayıpsız ve karışmadan iletiliyor.
- **Disk dolu (Mac, 20 MB imaj):** Hemen "Diskte yer kalmadı · 40 MB gerekli"; iptal yarım dosyayı siliyor.

**Gözlemler (hata sayılmadı):**
- **Büyük dosya, Mac:** 10 GiB'lık dosyanın yarım hali birkaç saniyede ~3–4 GB yer tutuyor; APFS'te aria2 seyrek dosya bırakmıyor.
- **Büyük dosya, Windows:** 4 GiB'lık dosya için birkaç saniyede 2,7 GB ayrılıyor; NTFS en uzak segmente kadar sıfır dolduruyor. Disk yetmiyorsa indirme erken "disk dolu" ile düşer.
- **Windows ARM64 paketi:** `aria2c.exe` ve `qjs.exe` x64 derlemesi, emülasyonla çalışıyor; yt-dlp ve ffmpeg ARM64 yerel.
- **Yazılamayan "Farklı kaydet" klasörü:** Mac sessizce indirme klasörüne kaydediyor, Windows hata veriyor. Bkz. PARITY.md.

---

## Hata olmadığı doğrulananlar (Faz 2)

- **SA-02 (Mac boş dosya yazma):** Tetiklenemedi; kuramsal. Kodda değişiklik yok.
- **SA-04 (Windows poll döngüsü):** Yanlış alarm; gövde catch-all ile korunuyor.
- **Toplu komutlar:** Tümünü duraklat / devam et / hatalıları yeniden dene yalnızca uygun durumdakilere gidiyor.
- **Yönlendirme ve hız sınırı paylaşımı:** İki platformda da doğru. Testler `ae499ea` ile eklendi.
- **Türkçe karakterler ve emoji:** Dosya adlarında iki platformda da korunuyor.
