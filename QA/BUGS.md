# KD Download Manager — Hata Kayıtları

**Kayıt dalı:** `test/qa-pass`. Sürüm 1.10.10'a göre.

**Ortam:**
- **Mac:** macOS 27.2.1, Apple Silicon.
- **Windows:** VM, Windows 11 Pro 26300, ARM64 yerel. x64 yalnızca emülasyonda (Faz 8); gerçek x64 GitHub Actions'ta (`.github/workflows/tests.yml`).

**Doğrulama:**
- **Mac:** `swift test`.
- **Windows:** Mac'te `dotnet test`, Windows mantık katmanı.
- **VM:** `dotnet test`, bütün testler: **193/193** (Faz 3 sonu, ortak test sunucusu açıkken); Faz 4 sonu 198/198 + 9 atlanan (sunucu kapalı). Faz 6 sonu (KDDM-W-007/008 düzeltmeleriyle) **215/215**. QA sonu (`scripts/win-test.sh`) **221/221**. Araçlar (`dist\tools-arm64`, `yt-dlp`, `ffmpeg` alt klasörleri) PATH'te olmalı; yoksa aria2/yt-dlp/ffmpeg gerektiren 23 test başarısız oluyor. Faz 6 ortasında bir koşu 213/215 bitti: VM disk dolup duraklarken HugeFile ve Scenarios yarıda kaldı; ikisi tekrar koşulunca geçti.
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
| KDDM-S-010 | P2 | Güvenlik / yol aşımı | Eklentiden/sunucudan gelen ".." adı satırda temizlenmiyor; yarım dosya temizliği klasör silebilirdi | Mac + Windows | Düzeltildi, doğrulandı (Faz 4) |
| KDDM-S-011 | P3 | Güvenlik / yol aşımı | Magnet'in `dn=../../.zshrc`'si ve adresteki `%2F` satır adında klasör dışını gösteriyor | Mac + Windows | Düzeltildi, doğrulandı (Faz 4) |
| KDDM-W-004 | P3 | Güvenlik / DLL | Yardımcı araçlar uygulamanın o anki klasöründe (İndirilenler olabilir) başlatılıyor | Windows | Düzeltildi, doğrulandı (Faz 4) |
| KDDM-M-001 | P2 | Eşzamanlılık / veri | Mac'te iki kopya aynı anda açılabiliyor; ikisi aynı dosyayı indiriyor, birine eklenen indirme listeden kayboluyor | Mac | Düzeltildi, doğrulandı (Faz 5) |
| KDDM-M-002 | P3 | Çökme / devam | Mac'te aria2 ilerlemeyi 60 sn'de bir kaydediyor; çökmede inmiş kısım kayboluyor (39 MB → baştan) | Mac | Düzeltildi, doğrulandı (Faz 5) |
| KDDM-M-003 | P3 | Dosya sistemi | Faz 4 düzeltmesinin (isPlainFile) gerilemesi: bağlantı olan klasörde yarım dosya temizliği atlanıyor | Mac | Düzeltildi, doğrulandı (Faz 5) |
| KDDM-S-012 | P3 | İptal | Birleştirmenin sonunda iptal edilen videonun tam dosyası klasörde kalıyor (satırı yok) | Mac (+ Windows aynı akış) | Düzeltildi, doğrulandı (Faz 5) |
| KDDM-W-005 | P3 | İptal / disk | İptalden sonra yt-dlp'nin geçici klasörü bazen silinemiyor, bir sonraki açılışa kadar kalıyor | Windows | Düzeltildi, doğrulandı (Faz 5) |
| KDDM-W-006 | P2 | Performans / arayüz | Windows listesi sanal değil: 490 tamamlanan indirmede panel ~0,6 sn donuyor, +120 MB bellek | Windows | Düzeltildi, doğrulandı (Faz 6) |
| KDDM-W-007 | P2 | Performans / sızıntı | KDDM-W-006 düzeltmesinin gerilemesi: panel açıkken biten her indirme CPU ve bellek bırakıyor (1 saatte CPU 4,3 → 10 sn/dk) | Windows (yalnızca bu dal) | Düzeltildi, doğrulandı (Faz 6) |
| KDDM-W-008 | **P1** | Performans / sızıntı | Panelin her açılışı liste sayfasını ve satırlarını bellekte bırakıyor; 490 indirmeyle 10 açılışta 183 MB → 1,17 GB | Windows (1.10.x'te var) | Düzeltildi, doğrulandı (Faz 6) |
| KDDM-M-004 | **P1** | Dağıtım | Gömülü aria2c macOS 26, ffmpeg/ffprobe/qjs macOS 27 istiyor; uygulama ve site "macOS 14+" diyor. Eski macOS'ta indirme yapılamaz | Mac (1.10.1–1.10.10) | Düzeltildi: araçlar kaynaktan 14.0 için derleniyor |
| KDDM-W-013 | P2 | Eşzamanlılık / veri | Başka klasördeki kopya (taşınabilir zip, x64 paket) kurulu uygulamanın yanında aynı listeyle çalışıyor | Windows | Düzeltildi, doğrulandı (Faz 8) |
| KDDM-W-014 | **P1** | UI / durum | KDDM-W-008 düzeltmesinin gerilemesi: "Link ekle"den dönünce liste yenilenmiyor; silinen satır kalıyor, "Geri al" çıkmıyor, yeni indirmeler görünmüyor | Windows (yalnızca bu dal) | Düzeltildi, doğrulandı (UI otomasyonu) |
| KDDM-S-016 | P2 | Eşzamanlılık / durum | Duraklat/devam'a art arda hızlı basınca indirme "sırada"da takılı kalıyor (aria2 komutu reddediyor; uygulama bilmiyor) | Mac + Windows | Düzeltildi, doğrulandı (CI buldu) |
| KDDM-W-015 | P3 | Derleme | `bundle-tools.ps1` ffmpeg dosya adını sürümüyle sabit yazıyor; BtbN "latest"i 9.1'e geçince önbelleksiz her makinede 404 | Windows (derleme) | Düzeltildi (CI buldu) |
| KDDM-S-015 | P3 | Test altyapısı | Doğrudan `swift test` / `dotnet test` geçici klasörde kök bırakıyor: 1 günde Mac 5,3 GB, VM 8,8 GB | Mac + Windows (testler) | Düzeltildi, doğrulandı (Faz 8) |
| KDDM-S-013 | P2 | Arama / Türkçe | Türkçe sistemde aramada I/ı/İ eşleşmiyor: "install" "INSTALL.TXT"yi, "istanbul" "ISTANBUL"u bulmuyor | Mac + Windows | Düzeltildi, doğrulandı (Faz 7) |
| KDDM-W-012 | P2 | Erişilebilirlik | Narrator alt sekmeleri (Devam Eden / Tamamlanan) ve hız düğmesini yalnızca "düğme" diye okuyor | Windows | Düzeltildi, doğrulandı (Faz 7) |
| KDDM-W-009 | P3 | Arayüz / metin | Ayarlar'da güncelleme notları ham Markdown ("## Değişiklikler", "**…**") ve 600 karakterde kesik | Windows | Düzeltildi, doğrulandı (Faz 7) |
| KDDM-W-010 | P3 | Arayüz / taşma | Uzun hata metni satırda "…" olmadan, harf ortasında kesiliyor | Windows | Düzeltildi, doğrulandı (Faz 7) |
| KDDM-W-011 | P3 | Hata mesajı | Güncelleme denetimi hatası .NET'in İngilizce, teknik metni ("No such host is known.") | Windows | Düzeltildi, doğrulandı (Faz 7) |
| KDDM-S-014 | P3 | Dil | Dil değişince listedeki eski hata mesajları eski dilde kalıyor (metin olarak kaydediliyor) | Mac + Windows | Açık (gözlem) |
| KDDM-S-009 | P3 | Hız sınırı | İndirmeye özel hız sınırı hedefin %6–14 altında kalıyor (hedef ±%10) | Mac + Windows | Açık (gözlem, aria2) |

**Dağılım:** P0: 0 · P1: 6 · P2: 14 · P3: 15. Açık: 3 (KDDM-S-004, KDDM-S-009, KDDM-S-014).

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

# Faz 4: güvenlik

## KDDM-S-010: ".." adı klasör dışını gösteriyor; temizlik klasör silebilirdi

- **Platform:** Mac ve Windows.
- **Önem:** P2. Tetiklenmesi çok zor, sonucu ağır.
- **Bölüm:** Güvenlik / yol aşımı.
- **Tekrar üretme:** Köprüye `/add` ile `{"url": "...", "filename": ".."}` gönderilir. Aynı yol, sunucunun Content-Disposition adıyla devralınan Chrome indirmesinde de açık.
- **Beklenen:** Ad temizlenir; satırın adı da dosya yolu da indirme klasörünün içinde kalır.
- **Gerçek:**
  - aria2'ye giden ad temizleniyordu ama satırın adı (`fileName`) temizlenmiyordu; `..` olarak kalıyordu.
  - Aynı ad ikinci kez gelince seçilen ad `.. (1)` oluyordu.
  - Uygulama kapanırken yarım dosya temizliği `klasör/..` yolunu kuruyor. Yanında `...aria2` adlı bir dosya bulunsaydı Mac'te `removeItem` üst klasörü (ev klasörünü) içeriğiyle birlikte silerdi.
- **Kanıt:** `traversalNames` / `TraversalNames` testleri `..` için iki platformda da başarısızdı. `../../`, `..\..\`, mutlak yol ve UNC adları zaten temizleniyordu.
- **Kök neden:**
  - Mac `Store/DownloadStore.swift` `insert`: `name = saveAs ?? request.filename` temizlenmeden `DownloadItem`'a veriliyordu.
  - Windows `Store/DownloadStore.cs` `Insert`: aynısı.
- **Düzeltme:**
  1. Ad görünen ad olarak da temizleniyor.
  2. İkinci katman: yarım dosya temizliği (`terminating` ve `leftoverFiles`) yalnızca klasörün doğrudan içindeki bir *dosyayı* siliyor (`isPlainFile` / `IsPlainFile`).
  - Commit `1b7e896` `[shared]`.
- **Regresyon testleri:** `traversalNames`, `cleanupNeverTouchesFolders` (iki platformda aynı adla).

## KDDM-S-011: Adresten çıkan ad klasör dışını gösteriyor

- **Platform:** Mac ve Windows.
- **Önem:** P3. Savunma katmanı; aria2 dosyayı kendi temiz adıyla yazıyor.
- **Tekrar üretme:** `magnet:?xt=…&dn=..%2F..%2F.zshrc` ya da `https://…/..%2F..%2F.zshrc` ad verilmeden eklenir.
- **Gerçek:** Satırın adı `../../.zshrc` oluyordu.
  - Hedef henüz bilinmezken "Dosyasıyla sil", uzantı ekleme ve "sayfa mı" denetimleri yolu bu addan kuruyor.
  - Windows'ta `%5C` (`\`) de aynı sonucu veriyordu.
- **Kök neden:**
  - Mac `Models/DownloadItem.swift` `suggestedName`: magnet `dn`'i ve çözülmüş yol bileşeni olduğu gibi dönüyordu.
  - Windows `Models/DownloadItem.cs` `SuggestedName`: aynısı.
- **Düzeltme:** Adresten çıkan ad temizleniyor; boş kalırsa "Torrent" ya da "İndirme". Commit `fd4e5f3`.
- **Regresyon testi:** `traversalFromAddress` / `TraversalFromAddress`. İki platformda da başarısızdı.
- **aria2 tarafı:** `../../kacak.txt` içeren torrent dosyaları (tek dosya ve çok dosya) denendi. aria2 ikisini de "Detected directory traversal" (hata 26) ile reddetti; klasör dışına dosya yazılmadı.

## KDDM-W-004: Yardımcı araçların çalışma klasörü

- **Platform:** Windows.
- **Önem:** P3. Sağlamlaştırma; bugün sömürülebilir bir yol yok.
- **Durum:** aria2c, yt-dlp, ffmpeg ve qjs çalışma klasörü belirtilmeden başlatılıyordu, uygulamanın o anki klasörünü devralıyordu.
  - Uygulama bir .torrent dosyasından ya da magnet linkinden açılınca bu klasör İndirilenler olabilir.
  - Windows, yolsuz adla yüklenen ve sistemde bulunmayan bir DLL'i (SafeDllSearchMode'da) sistem klasörlerinden sonra çalışma klasöründe arar.
- **Kanıt (sömürülebilir değil):** 1.10.10 ARM64 paketindeki bütün exe'lerin PE içe aktarma tabloları tarandı (gecikmeli yüklenenler dahil).
  - `aria2c.exe`: IPHLPAPI, Secur32, WSOCK32; hepsi System32'de.
  - `createdump.exe`: dbghelp (System32).
  - Diğerlerinin hepsi yanındaki DLL'leri kullanıyor.
  - yt-dlp (PyInstaller) kendi `_internal` klasörünü `SetDllDirectory` ile kullanıyor; ffmpeg dinamik yüklemeyi uygulama ve System32 klasörüyle sınırlıyor.
- **Düzeltme:** Çalışma klasörü uygulamanın klasörü (`AppContext.BaseDirectory`). Commit `67d387f` `[win]`.
- **Regresyon testi:** `ToolsStartOutsideCurrentFolder`. VM'de gerçek aria2c, yt-dlp ve ffmpeg testleri yeni klasörle geçiyor.
- **Mac'te karşılığı:** Yok. dyld çalışma klasöründe kitaplık aramıyor; araçlar `/` klasöründe başlıyor.

## Faz 4: güvenli olduğu doğrulananlar

| Konu | Mac | Windows | Kanıt |
| --- | --- | --- | --- |
| Komut enjeksiyonu (`--exec`, `-o` ile başlayan URL) | `Process.arguments` dizi; yt-dlp'de URL'den önce `--` | `ArgumentList`; yt-dlp'de `--` | Kod incelendi. Köprü ve "Link ekle" yalnızca `http(s)://`, `ftp://`, `magnet:` ile başlayanı kabul ediyor (`looksLikeLink`). aria2'ye adres argv ile değil JSON-RPC ile gidiyor. |
| Kabuk kullanımı | `/bin/sh -c` yalnızca güncelleme, taşıma ve yeniden başlatmada; değişken veriler (yol, pid) betiğe gömülmüyor, `$0`/`$1` olarak geçiyor | PowerShell yalnızca güncelleme ve yeniden başlatmada; yol `'` kaçışıyla. Kurulum argümanında yol tırnaklı; Windows yolunda `"` olamaz. | Kod incelendi |
| `UseShellExecute=true` / `NSWorkspace.open` | Yalnızca kullanıcının "Aç"ı ve sabit adresler | Yalnızca "Aç", klasör ve sabit adresler (`ms-settings:`, mağaza) | Kod incelendi |
| Eklenti köprüsü | Yalnızca 127.0.0.1 (`requiredLocalEndpoint`); Origin yalnızca iki eklenti kimliği; gövde ≤ 1 MB | `TcpListener(IPAddress.Loopback)`; aynı Origin denetimi; ≤ 1 MB | `rejectsForeignOrigins` (Origin yok, web sitesi, başka eklenti, `null` → 403). Web sayfası Origin'i değiştiremiyor; DNS rebinding de Origin'e takılıyor. |
| aria2 JSON-RPC | Yalnızca loopback, her açılışta rastgele `--rpc-secret` (UUID), CORS izni yok | Aynı (`Guid`) | Canlı deneme: anahtarsız ve yanlış anahtarlı `aria2.addUri` → "Unauthorized"; OPTIONS'ta `Access-Control-*` yok; dinlenen adresler `127.0.0.1` ve `[::1]`. Web sayfası RPC ile `dir=~/Library/LaunchAgents` yazdıramaz. |
| Protokol / dosya işleyicisi | `magnet:` ve `.torrent` → listeye eklenir. Tarayıcı her açılışta onay sorar (Chrome'un kendi korumasıdır). Yer seçtirilemez; indirme klasörüne iner. | Aynı; komut satırında yalnızca link ve `.torrent` alınıyor (`IsOpenable`) | Kod incelendi; dn ve torrent içi yollar yukarıda |
| Eklentiye sayfadan gelen mesajlar | `videos.js`: sayfa yalnızca "indir" düğmesini gösterebilir, indirme yine kullanıcının tıklamasıyla başlar. `youtube.js`: yalnızca biçim listesi. `onMessageExternal` / `externally_connectable` yok. | Aynı eklenti | Kod incelendi |
| TLS | Doğrulama hiçbir yerde kapatılmıyor | Aynı | Faz 3 (KDDM-S-005) |
| Güncelleme paketi | Ed25519 imzası tutmayan paket reddediliyor | Aynı | `UpdaterTests` (iki platform) |
| Loglarda hassas veri | Kalıcı log dosyası yok; `print` yalnızca stdout'a gidiyor (Mac uygulamasında görünmez) | `app.log` yalnızca istisna yığınları ve bildirim hataları (≤ 1 MB, dönüyor) | Bütün log yazan yerler tarandı; çerez, token ve RPC anahtarı yazılmıyor. Çerezler yalnızca bellekte; yt-dlp'ye 0600 geçici dosyayla gidip siliniyor (`FileTests`). |

**Bilinçli kabul edilen (aynı kullanıcı düzeyinde):**
- aria2'nin RPC anahtarı süreç argümanında; aynı kullanıcının süreçleri `ps` ile görebilir.
- Köprüye aynı bilgisayardaki herhangi bir süreç Origin başlığını taklit ederek istek atabilir.
- İkisi de aynı kullanıcı haklarıyla çalışan bir saldırgan gerektiriyor; o saldırgan zaten dosyalara doğrudan erişebiliyor.

---

# Faz 5: eşzamanlılık ve stres

## KDDM-M-001: Mac'te iki kopya aynı anda çalışıyor

- **Platform:** Mac. Windows'ta `AppInstance` ile tek kopya var; doğrulandı, aşağıda.
- **Önem:** P2 (listeden kayıp; aynı dosyaya iki indirici).
- **Nasıl olur:** macOS, farklı yerdeki aynı uygulamayı ayrıca başlatıyor. Örneğin Uygulamalar'daki kopya açıkken DMG'deki ("taşıma"yı reddedince) ya da İndirilenler'deki kopya açılırsa.
- **Tekrar üretme:**
  - İki debug kopyası aynı listeyle açıldı; listede inen bir dosya vardı.
  - İki aria2 aynı dosyayı aynı anda indirdi. İçerik tuttu, çünkü aynı veri yazılıyordu.
  - Birinci kopyaya köprüyle eklenen `kd-two-b.bin` indi ama listeden kayboldu: ikinci kopya listeyi kendi bildiğiyle kaydetti.
- **Kök neden:** Mac'te tek kopya denetimi yoktu.
- **Düzeltme:**
  - `App/SingleInstance.swift`: açılışta aynı kimlikli başka bir kopya varsa bu kopya listeyi hiç yüklemez.
  - Açılışta gelen linkleri (magnet, .torrent) açık kopyaya `NSWorkspace.open(_:withApplicationAt:)` ile iletir ve 1 sn sonra kapanır. Bazı linkler `didFinishLaunching`'den sonra geliyor; ilk denemede magnet kayboldu, bekleme bunun için eklendi.
  - Kurulum diskindeki "Uygulamalar'a taşı" önerisi önce çalışır.
  - Commit `27aa7fb`.
- **Doğrulama:** Aynı kimlikli (`com.kdqa.single`) iki test paketi kullanıldı. İkincisi 1 sn'de kapandı; onunla açılan .torrent ve magnet birincinin listesine düştü.
- **Test:** `singleInstance` (karar mantığı).
- **Windows:** `Tests/Server/win-single-instance.ps1` VM'de etkileşimli oturumda çalıştırıldı. İkinci kopya magnet'i açık kopyaya iletip kapandı. Betik test satırını silip uygulamayı yeniden açıyor.

## KDDM-M-002: Mac'te çökmede indirme ilerlemesi kayboluyor

- **Platform:** Mac.
- **Önem:** P3. Veri bozulmuyor, yalnızca yeniden indiriliyor.
- **Tekrar üretme:** Uygulama ile aria2c aynı anda `kill -9` ile öldürüldü (elektrik kesintisi, zorla sonlandırma). 60 MB'lık dosyanın 39 MB'ı inmişti; yeniden açılınca indirme baştan başladı.
- **Kök neden:** Mac'te `--auto-save-interval` yoktu (aria2 varsayılanı 60 sn); Windows'ta 10 sn. Kontrol dosyasında ilerleme yazılmamıştı.
- **Düzeltme:** `--auto-save-interval=10`. Commit `1e58232`. Aynı deneme kaldığı yerden (~20 MB) sürdü, SHA-256 doğru.
- **Test:** `ConsistencyTests.aria2Options`: aria2'ye verilen seçenekler iki platformda aynı olmalı (kaynak koddan okunuyor).

## KDDM-M-003: Faz 4 düzeltmesinin gerilemesi (isPlainFile)

- **Platform:** Mac.
- **Önem:** P3.
- **Nasıl bulundu:** Thread Sanitizer koşusunda (`KD_TEST_ROOT` `/private/tmp` altında).
- **Sorun:**
  - `isPlainFile` klasörleri URL eşitliğiyle karşılaştırıyordu.
  - `standardizedFileURL`, `/private/tmp` → `/tmp` dönüşümünü yalnızca var olan yolda yapıyor; klasör var, yarım dosya yok, eşit çıkmıyordu.
  - İndirme klasörü bir sembolik bağlantıysa kapanırken yarım dosya temizliği atlanıyordu.
- **Düzeltme:** Yollar bağlantıları çözülerek karşılaştırılıyor. Commit `7fb807c`.
- **Test:** `cleanupNeverTouchesFolders` (bağlantı üzerinden klasör); iki kök klasörle de geçiyor.

## KDDM-S-012: Birleştirmenin sonunda iptal edilen videonun dosyası kalıyor

- **Platform:** Mac'te tekrar üretildi. Windows'ta akış aynı, düzeltme iki tarafta. Windows'ta düzeltme öncesi hali ayrıca denenmedi.
- **Önem:** P3. Dosya tam, bozuk değil.
- **Tekrar üretme:**
  1. ~140 MB'lık HLS (ayrı görüntü ve ses) indirilir.
  2. Birleştiren ffmpeg görülünce iptal edilir.
  - Mac'te 7 denemenin 6'sında tam `.mp4` indirme klasöründe kaldı; satırı yok.
- **Kök neden:**
  - ffmpeg birleştirmeyi bitirip yt-dlp dosyayı taşıdıktan hemen sonra gelen iptal, uygulama `KDFILE` satırını okumadan geliyordu.
  - Uygulama hâlâ "işleniyor" diyordu. İptal yalnızca geçici klasörü siliyordu.
- **Düzeltme:**
  - Durdurulan sürecin çıktısındaki `KDFILE` iptalden sonra da okunuyor.
  - İptal edilen indirmenin taşınmış dosyası Çöp Sepeti'ne gidiyor (geri alınabilir).
  - Commit `9b9d6e6`.
- **Test:** `MergeCancelTests` (iki platform). Mac 5/5, Windows VM 5/5; iptal anında ffmpeg birleştiriyordu.

## KDDM-W-005: İptalden sonra yt-dlp'nin geçici klasörü kalıyor

- **Platform:** Windows.
- **Önem:** P3. Bir sonraki açılıştaki temizlik siliyor; o zamana kadar parçalarla yüzlerce MB yer tutabilir.
- **Tekrar üretme:** Birleştirme sırasında iptal testinde, 3 denemenin 1'inde klasör 20 sn sonra da duruyordu.
- **Kök neden:**
  - Öldürülen yt-dlp/ffmpeg ya da yeni dosyayı tarayan Defender, dosyayı bir an daha açık tutuyor.
  - `Directory.Delete` başarısız oluyor ve hata yutuluyordu.
- **Düzeltme:** Silme arka planda 0,25–8 sn arayla yeniden deneniyor. Commit `8bc8a21`. Sonrasında 5/5 klasör 0,1 sn'de silindi.
- **Mac:** Sorun yok (POSIX silme).

## Test altyapısı: "drop-always" senaryosu aralıklı olarak tamamlanıyordu

- **Uygulama hatası değil.** Windows tam koşusunda `drop-always` ("her yanıt kesilir", başarısız olmalı) bazen 1–2 sn'de "tamamlandı" çıktı.
- **Kök neden:**
  - Sunucu her yanıtı kalan kısmın yarısında kesiyordu.
  - Windows'taki aria2 kesilen kısmı beklemeden yeniden istiyor; kalan yarıya yarıya inip dosya bazen bitiyordu. VM'de doğrudan aria2c ile 10 denemenin 1'inde oldu.
  - Tamamlanan dosyanın SHA-256'sı doğruydu; veri bozulması yok.
  - Mac'teki aria2 ilk kopuşta vazgeçtiği için orada görülmedi (4/4 başarısız).
- **Düzeltme:** Sunucu dosyanın son baytını hiç göndermiyor. Commit `d4dcaa7`.
- **Doğrulama:** aria2c ile 15/15 başarısız; ikisi 2.999.999 bayta kadar geldi, eski sunucuda bunlar tamamlanırdı. Windows uygulama testinde 4/4 başarısız.
- **Test:** `dropAllNeverServesLastByte`; eski sunucuda kırmızı, yenisinde yeşil.
- Senaryo artık `size` bildiriyor; tamamlanırsa SHA-256'sı da kaydediliyor. `KD_SCENARIO` ile tek senaryo tekrarlanabiliyor.

## Faz 5: hata olmadığı doğrulananlar

| Senaryo | Mac | Windows (VM) |
| --- | --- | --- |
| 50 eşzamanlı indirme | 28 sn, 50/50 SHA-256 doğru, aynı anda en fazla 3 | 32 sn, 50/50, en fazla 3 |
| Duraklat/devam'a 30 ms arayla 20 kez (çift) | Bitti, SHA-256 doğru | Aynı |
| 21 kez (tek) | Duraklatılmış kaldı, arkada inmedi (5 sn izlendi) | Aynı |
| Uygulama `kill -9` / `Stop-Process -Force`, yeniden açılış | aria2 `--stop-with-process` ile kapandı; kaldığı yerden (14 MB) sürdü, SHA-256 doğru | aria2 iş nesnesiyle hemen kapandı; 15,2 MB → 16,2 MB'tan sürdü, SHA-256 doğru (`win-crash-probe.ps1`) |
| Uygulama + aria2 birlikte öldürüldü | Düzeltmeden sonra kaldığı yerden (KDDM-M-002) | `--auto-save-interval=10` zaten vardı |
| Liste dosyası yarım / 0 bayt / çöp | Açılıyor, yedek (`bozuk-…json`) alınıyor, ilk kayıt yedeği silmiyor | Aynı |
| Liste yazımı | `Data.write(.atomic)` | Geçici dosya + `File.Move` (atomik) |
| İki kopya | Düzeltildi (KDDM-M-001) | `AppInstance` yönlendirmesi çalışıyor |
| Birleştirme sırasında iptal | ffmpeg ve geçici dosya kalmıyor; dosya Çöp Sepeti'ne (KDDM-S-012) | Aynı (KDDM-W-005) |
| Thread Sanitizer (`swift test --sanitize=thread`, ortak sunucu açık) | 183 test geçti, 0 uyarı (düzeltmelerden sonra) | — (.NET'te karşılığı yok) |
| Address Sanitizer (`--sanitize=address`) | 183 test geçti, 0 hata | — |
| Tam koşu, iki platform aynı anda aynı sunucuyla | `scripts/test.sh`: Mac 184, Windows mantık 211, eklenti 83 — hepsi geçti | VM: 215/215 |
| Windows indirme sürerken yeniden başlatıldı (`shutdown /r`, kurulu 1.10.9) | — | **Sorun yok.** Satır listede kaldı, liste bozulmadı. Uygulama oturum açılınca kendiliğinden başladı. İndirme 8 parçanın her birinde ~2,9 MB ileriden sürdü (~23,6 MB korundu, baştan değil); 120 MB tamamlandı, SHA-256 doğru. (`Tests/Server/win-reboot-probe.ps1`; önce VM snapshot'ı alındı.) |

**Notlar:**
- **Normal "Çık" (Mac):** Ayrıca denenmedi; `kill -9` daha zor durum ve geçti. Kapanışta liste kaydediliyor, aria2'ye SIGTERM gidiyor (kod incelendi).

---

# Faz 6: performans

**Ölçüm yolu:**
- **Mac:** `swift build -c release -Xswiftc -DDEBUG` (optimize; test kancaları açık, kendi klasörleri ve köprü portu 47698). `top`, `footprint`, `leaks`, `xctrace` (Time Profiler, SwiftUI).
- **Windows:** VM'de bu dalın Debug derlemesi (kancalar yalnızca Debug'da), `Tests/Server/win-perf-probe.ps1`. dotnet-counters, dotnet-trace, dotnet-gcdump. Kurulu 1.10.9 ayrıca ölçüldü.
- VM'deki mutlak değerler gerçek donanımı yansıtmaz; eğilimlere bakıldı. Mac ve VM'de ağır ölçümler aynı anda yapılmadı.
- Kancalar: `KD_OPEN_PANEL` (paneli açık başlat, `completed` = Tamamlanan sekmesi), `KD_PERF_SCROLL` (Mac kaydırma ölçümü, `DebugScroll`), `KD_PERF` (Windows yenileme süresi günlüğü, `PerfLog`). Hepsi yalnızca Debug derlemede.

## KDDM-W-006: Windows listesi sanal değil

- **Platform:** Windows. **Önem:** P2 (500 öğede panel açılışı belirgin donuyor; bellek artışı).
- **Tekrar üretme:** 490 tamamlanan indirme, panel Tamamlanan sekmesinde açılıyor (`win-perf-probe.ps1 -Rows 490`).
  - İlk liste yenilemesi **608,8 ms** (491 satır oluşturuldu). Sekme değiştirme 61,8 ms.
  - Panel açık boşta çalışma belleği: 0 satırda 157 MB, 490 satırda **278 MB** (+120 MB).
- **Kök neden:**
  - Satırlar `StackPanel` içindeydi: her indirme için ekranda olmasa da bir `RowView` oluşturuluyordu.
  - `RefreshRows` kalkan satırları ararken her satır için listenin tamamını tarıyordu (O(n²)).
- **Düzeltme:**
  - `ItemsRepeater` + `StackLayout`: yalnızca görünen satırlar (artı küçük bir pay) oluşturuluyor; ekrandan çıkan satır ağaçtan alınıyor, indirmesini dinlemeyi bırakıyor.
  - Sıra değişmedikçe liste yeniden kurulmuyor (açık menü kapanmasın diye, eskisi gibi).
  - Klavyeyle seçim: satır henüz yoksa `GetOrCreateElement` ile oluşturulup görünüme kaydırılıyor.
- **Doğrulama (VM, aynı ölçüm):**
  - İlk yenileme **48,5 ms** (12 satır oluşturuldu); kaydırma sırasında yenilemeler 2,6–5 ms.
  - Panel açık boşta **174 MB** (490 satırın ek maliyeti +120 MB → ~+17 MB). 10 indirmeyle %6,7 CPU (önce %5,9; VM gürültüsü içinde).
  - Ekran görüntüleriyle: liste doğru çiziliyor; 30 kez ↓ ile seçim 30. satıra geçip görünüme kaydırılıyor; fare tekerleğiyle 400 adımda boşluksuz kaydırma.
- **Mac:** Sorun yok. `DownloadListView` zaten `LazyVStack` kullanıyor (tembel); 490 satırda CPU %4,5 (0 satırda %4,1), bellek +11 MB, kaydırmada hiçbir kare 16,7 ms'yi aşmadı.

## KDDM-W-007: Biten indirmeler panel açıkken iş bırakıyor (gerileme)

- **Platform:** Windows, yalnızca bu dal: KDDM-W-006 düzeltmesi (6b9224b) getirdi, yayımlanmadı. **Önem:** P2.
- **Nasıl bulundu:** 1 saatlik testte (panel açık, yavaş indirme + 2 dk'da bir küçük indirme) CPU 4,3 → ~10 sn/dk'ya, özel bellek 41 → 104–112 MB'a, yığındaki nesne sayısı 18,6 bin → 54,4 bine çıktı.
- **Daraltma (6'şar dakikalık koşular):**
  - Panel kapalıyken, başka sekmedeyken ya da satır görünürken düz.
  - Panel açıkken 60 küçük indirme bitince: CPU 3,6 → 12,7 sn/dk, +78 MB, 292 `RowView` ve 292 ilerleme çubuğu canlı.
  - Sanallaştırma öncesi derleme (e58a198) aynı testte düz: 1 `RowView`, CPU 3,3 → 3,1.
- **Kök neden:**
  - Liste sırası her değiştiğinde (indirme eklenince/bitince) `ItemsRepeater` görünen satırları bırakıp yeniden istiyor.
  - Bırakılan `RowView`'lar serbest kalmıyordu. `Loaded`/`Unloaded` ile kurulan abonelik yüzünden süren indirme hepsini güncellemeyi sürdürüyordu.
- **Düzeltme:**
  - Satırlar havuzda tutulup başka indirmelere yeniden bağlanıyor (`RowView.Show`/`Hide`).
  - Abonelik liste tarafından açılıp kapatılıyor.
  - Satır sayısı ekrandaki kadarla sınırlı: 490 satırı baştan sona kaydırınca 31.
  - Yalnızca aboneliği düzeltmek CPU'yu düzeltti ama 287 satır yine canlı kaldı. Araç ipucu, menü, sürükleme ve eylem düğmelerini tek tek kapatmak da satırları serbest bırakmadı. Bu yüzden havuz seçildi.
- **Regresyon testi:** `Tests/Server/win-leak-probe.ps1`. Panel açık, yavaş indirme sürerken 60 küçük indirme ekleniyor. CPU/dk oranı 1,5'i ya da canlı `RowView` sayısı 20'yi aşarsa başarısız.
  - Hatalı derleme: 3,57 → 13,24 sn/dk (×3,71), 297 `RowView`, **FAIL**.
  - Düzeltme: 3,49 → 2,84 sn/dk, 2 `RowView`, özel bellek 53 → 49 MB, **PASS**.
- **Mac:** Aynı desen yok. `LazyVStack` satırları SwiftUI yönetiyor; 1 saatlik testte RSS sabit, `leaks` 0.

## KDDM-W-008: Panelin her açılışı liste sayfasını bellekte bırakıyor

- **Platform:** Windows; yayımlanmış 1.10.x'te de var. **Önem:** P1. Kullanımla sınırsız büyüyor; çok indirmesi olan kullanıcıda birkaç düzine açılışta gigabaytlara çıkar.
- **Tekrar üretme:** 490 tamamlanan indirme. Panel 10 kez açılıp Esc ile kapatılıyor, yığın sayımı dotnet-gcdump ile.

  | Derleme | Önce | 10 açılıştan sonra |
  | --- | --- | --- |
  | Sanallaştırma öncesi (1.10.x ile aynı liste) | ListPage 1, RowView 490, 183 MB | ListPage 11, RowView 5.390, **1.171 MB** |
  | Sanallaştırma sonrası | ListPage 1, RowView 12, 47 MB | ListPage 11, RowView 132, 94 MB |

- **Kök neden:**
  - Panel her açılışta yeni bir `ListPage` kurup klavye odağını ona veriyordu; kapanınca sayfayı ağaçtan çıkarıyordu.
  - WinUI bir kez odak almış öğeyi serbest bırakmıyor. Boş bir `UserControl` ile de aynı. Odak verilmeyen sayfa serbest kalıyor.
  - dotnet-dump `gcroot`'ta yönetilen kök yok; öğeyi WinUI'nin yerel tarafı tutuyor.
- **Elenenler (her biri ölçüldü, sızıntı sürdü):**
  - Zamanlayıcıları sayfaya bağlayıp kapanışta ayırmak.
  - Liste fabrikasını bırakmak.
  - Sayfanın bölümlerini tek tek çıkarmak; boş sayfa da sızdı.
  - Odağı kapanmadan önce başka öğeye taşımak.
  - Sayfayı geç kaldırmak.
  - Paneli Esc yerine odak kaybıyla kapatmak.
  - Erişilebilirlik eşini kapatmak.
- **Düzeltme:**
  - Panel tek bir liste sayfasını açılıştan açılışa yeniden kullanıyor. Tema, vurgu rengi ya da dil değişince sayfa yeniden kuruluyor.
  - Sayfa her yüklenişte yeni bir sayfa gibi başlıyor: en üste kaydırılıyor, arama kutusu mağazadaki metinle eşitleniyor.
  - Ekran görüntüleriyle doğrulandı: kaydırıp kapatınca yeniden açılış en üstte; arama korunuyor (eskisi gibi); ok tuşlarıyla seçim çalışıyor.
- **Kalan:** Ayarlar ve Link ekle ekranları her ziyarette yeniden kuruluyor. İçlerinde bir alan odak alırsa ekran aynı yolla bellekte kalıyor; bu ekranlar küçük (satır yok) ve seyrek açılıyor. Kök neden WinUI'de.
- **Regresyon testi:** `Tests/Server/win-panel-cycle-probe.ps1`. 490 satırlı test kopyasında panel 10 kez açılıp kapatılıyor; 2'den fazla `ListPage` canlıysa başarısız.
  - Düzeltmeden önce: ListPage 1 → 11, RowView 11 → 111, 52 → 92 MB, **FAIL**.
  - Düzeltme: ListPage 1 → 1, RowView 12 → 12, 53 → 55 MB, **PASS**.
- **Mac:** Sorun yok. Panel tek bir `NSHostingView` tutuyor; kapanınca yalnızca gizleniyor. Ölçüm (Debug, 490 satır, `KD_PERF_CYCLE`): 12 ve 42 aç/kapa sonrası bellek 60 → 61 MB, `AGSubgraph` 82 → 82, `ViewGraph` 8 → 8; `leaks` 0.

## Faz 6: ölçümler

| Ölçüm | Mac | Windows (VM) |
| --- | --- | --- |
| Soğuk açılış (köprü hazır) | İlk 435 ms, sonra ~145 ms | 2,1–2,5 sn (zamanlanmış görev başlangıcı ~1 sn dahil) |
| Boşta, panel kapalı (60 sn / 30 sn) | CPU %0,03, 67 MB, ~3 uyanma/sn, güç 0,0; aria2 başlatılmıyor | Debug: %0,7, 82 MB. Kurulu 1.10.9: %0,55, 48 MB |
| Boşta, panel açık (Tamamlanan sekmesi) | Debug: %0,1, 85 MB; 490 satırda %0,1, 100 MB | Debug: %2,0, 157 MB; 490 satırda 174 MB (KDDM-W-006 sonrası). Kurulu 1.10.9: %0,36, 119 MB |
| 10 indirme × 8 bağlantı (80 bağlantı, ~32 MB/sn) | Panel kapalı: uygulama %1,0, 72 MB; aria2 %10,8, 31 MB. Panel açık: %4,3, 114 MB | Panel açık: uygulama %5,0, aria2 %7,5 (x64 emülasyon, P-4), 80 bağlantı |
| 500 öğe (490 tamamlanan + 10 inen), panel açık | CPU %4,5, +11 MB; kaydırma p50 1,3 ms, p95 2,8–2,9 ms, en kötü 13,3 ms; 16,7 ms'yi aşan kare yok | KDDM-W-006 düzeltmesinden sonra: ilk yenileme 48,5 ms, +17 MB |
| İlerleme güncellemesi (throttle) | aria2 0,5 sn'de bir sorgulanıyor; SwiftUI şablonunda satır başına ~1,56 gövde/sn, liste görünümü yeniden hesaplanmıyor | 0,5 sn sorgu; yenilemeler 60 ms'de birleştiriliyor |
| Sızıntı | `leaks`: 0 (10×8 sonrası ve 1 saat sonrası) | KDDM-W-007 ve KDDM-W-008 bulundu, düzeltildi; iki prob da geçiyor |
| 1 saatlik indirme (600 MB + 2 dk'da bir 5 MB, panel açık) | RSS ilk dakikalarda 88–93 MB, sonra 45–56 MB arasında sabit; artış yok. İndirme bitince uygulama CPU'su ~%0,1 | KDDM-W-007/008 düzeltmeleriyle (Debug, 31 indirme, 32 dosya): özel bellek 60 dk boyunca 48–57 MB, artış yok; CPU 2. dakikadan sonra sabit ~3,0 sn/dk; yığın nesneleri 17,2 bin → 20,6 bin. Düzeltmeden önceki koşu: 41 → 112 MB, CPU 4,3 → 10 sn/dk, 18,6 bin → 54,4 bin nesne (KDDM-W-007'yi bu koşu buldu) |

**Notlar:**
- **Mac Time Profiler (15 sn, 10×8, panel açık):** Zamanın çoğu SwiftUI güncellemesi ve çizim. `DownloadRow.body` 63 ms, listenin otomatik kaydı (JSON) 57 ms, aria2 sorgusu 33 ms; `visibleItems` önemsiz.
- **Windows boşta CPU:** dotnet-trace'te (60 sn) uygulama kodu olarak yalnızca panel açıkken 5 sn'lik eklenti durumu denetimi (kayıt defteri + `File.Exists`) ve 1 sn'lik `Tick()` görüldü; zamanın neredeyse tamamı bekleme. Kurulu sürümde 30 sn'de toplam 94 ms (%0,3). Kalan fark .NET/WinUI'nin kendi taban yükü; uygulamada düzeltilecek belirgin bir şey yok.
- **Windows sayaçları (490 satır, 10 indirme):** ayırma ~0,7 MB/sn, gen2 ~2,2 MB, LOH 7,5 MB, GC duraklaması ~0.
- **Test izolasyonu:** Windows test kopyası açılışta kurulu uygulamanın Başlat menüsü kısayolunu ve oturum açılışı kaydını kendine çeviriyordu. `AppFolders.IsTestCopy` ile test kopyası bunlara dokunmuyor; her ölçümden sonra ikisinin de değişmediği doğrulanıyor.
- **Ölçüm sırasında:** Mac diski doldu, VMware VM'yi duraklattı. Yer açılınca VM kaldığı yerden sürdü. Uygulama hatası değil.

# Faz 8: dağıtım

## KDDM-M-004: Gömülü araçlar desteklenen en eski macOS'ta çalışmıyor

- **Platform:** Mac, yayımlanmış 1.10.1–1.10.10 (arm64). **Önem:** P1. "macOS 14 veya üstü" diyen sitenin ve uygulamanın kullanıcılarından macOS 27'den eski sistemdekiler etkileniyor.
- **Kanıt:** 1.10.10 paketindeki her Mach-O dosyasının istediği en düşük macOS (`vtool -show-build`, `minos`):

  | Dosya | İstediği macOS |
  | --- | --- |
  | Uygulama, yt-dlp ve Python modülleri (104 dosya) | 11.0 / 14.0 |
  | `aria2c`, libssl, libcrypto, libsqlite3, libvpx, libopus… (14 dosya) | **26.0** |
  | `ffmpeg`, `ffprobe`, `qjs`, libavcodec, libavformat, libavutil… (14 dosya) | **27.0** |

  `Info.plist` `LSMinimumSystemVersion` 14.0; site "macOS 14 or later" diyor. 1.10.1 paketi de aynı.
- **Beklenen etki (dyld kuralı; eski macOS'ta çalıştırılarak doğrulanmadı):** dyld, ikilinin `minos`'u sistemden yeniyse onu yüklemez. macOS 14/15'te aria2c başlamaz: hiçbir indirme olmaz. macOS 26'da aria2c çalışır ama ffmpeg (video birleştirme, MP3) ve qjs (yt-dlp'nin YouTube imza çözümü) başlamaz. Gerçek bir macOS 14/15/26 makinesinde doğrulanmalı.
- **Kök neden:** `scripts/bundle-tools.sh` aria2c, ffmpeg, ffprobe ve qjs'i bu Mac'teki Homebrew'dan kopyalıyor. Homebrew şişeleri makinenin kendi macOS sürümü için seçiliyor. Paketleme Mac'i macOS 27'ye geçince araçlar da 27 istemeye başladı.
- **Eklenen koruma:** `scripts/check-min-os.sh` paketteki her Mach-O dosyasını `LSMinimumSystemVersion` ile karşılaştırıyor; `package-app.sh` imzadan önce çalıştırıyor. 1.10.10 paketinde: 28 dosya, **FAIL**. Düzeltilene kadar sürüm paketlenemez.
- **Düzeltme (seçilen: kaynaktan derleme):** Yeni `scripts/build-tools.sh` aria2 1.37.0, ffmpeg 9.1 (+ LAME 4.1) ve QuickJS 2026-06-04'ü `Package.swift`'teki en eski macOS (14.0) için kaynaktan derliyor. Kaynaklar SHA-256 ile doğrulanıyor (özetler Homebrew tariflerinden), sonuç `dist/cache`'te saklanıyor (ilk derleme ~3 dk, sonra atlanıyor). `bundle-tools.sh` artık Homebrew'a bakmıyor.
  - aria2: AppleTLS, sistemin libxml2/sqlite3/zlib'i. Özellikler Homebrew'dakiyle aynı (BitTorrent, Firefox3 Cookie, GZip, HTTPS, Message Digest, Metalink, XML-RPC); yalnızca uygulamanın kullanmadığı SFTP yok.
  - ffmpeg: yerleşik çözücüler/birleştiriciler, libmp3lame, SecureTransport, VideoToolbox/AudioToolbox. Video yeniden kodlanmadığı için x264 vb. yok; `--enable-gpl` gerekmiyor, ffmpeg LGPL.
  - Dört program da statik: yalnızca `/usr/lib` ve `/System` kütüphanelerine bağlı. `dist/tools/lib` boş; paket 101 MB.
- **Doğrulama:**
  - `vtool`: aria2c, ffmpeg, ffprobe, qjs `minos 14.0`. `package-app.sh` → `check-min-os.sh`: "109 Mach-O dosyası macOS 14.0 ile uyumlu" (önce 28 dosya FAIL).
  - Gerçek YouTube videosu (yt-dlp + qjs + aria2c, yeni araçlar): MP4'e birleştirme (h264 + aac) ve MP3'e dönüştürme başarılı.
  - Yerel web-seed'li torrent (DHT kapalı): aria2c indirdi, SHA-256 tuttu.
  - Mac test takımı yalnızca yeni araçlarla (`KD_NO_HOMEBREW=1`, PATH'te yalnızca paketteki araçlar): iki tam koşu 187/187. Homebrew araçlarıyla da 187/187.
  - Eski bir macOS'ta (14/15/26) çalıştırılarak doğrulanmadı; bu Mac 27.2.1.
- **Testlerdeki değişiklik:** HLS ve birleştirme testleri örnek videoyu `libx264` ile üretiyordu; yeni ffmpeg'de yok. `TestEnvironment.h264Encoder` libx264 yoksa `h264_videotoolbox` seçiyor. Birleştirme-iptal testi VideoToolbox'ta 1080p'ye geçti (720p'de dosya ~100 MB'ta kalıp birleştirme iptalden önce bitiyordu). O test örnek videoyu ana aktörde ffmpeg'i bekleyerek üretiyordu; yan yana koşan hız sınırı testinin ilerlemesi donup ölçüm %52'ye düşüyordu (Homebrew araçları + VideoToolbox ile de aynı). Üretim artık ana aktörün dışında.
- **Windows:** Sorun yok. Araçlar sabit sürümlerden indiriliyor (`bundle-tools.ps1`); x64 paketi de emülasyonda çalıştı (aşağıda).

## KDDM-W-013: Başka klasördeki kopya yanında çalışıyor

- **Platform:** Windows. **Önem:** P2. Mac'teki KDDM-M-001'in Windows hali.
- **Nasıl bulundu:** x64 paketini ARM VM'de denerken kurulu uygulama ile x64 kopya aynı anda, aynı listeyle çalıştı.
- **Tekrar üretme:** Aynı debug derlemesi iki klasörde, aynı veri klasörüyle. Aynı .exe ikinci kez açılınca yönlendiriliyor (1 süreç); diğer klasördeki açılınca 2 süreç.
- **Kök neden:** `AppInstance.FindOrRegisterForKey` paketlenmemiş uygulamada yalnızca aynı .exe yolunun kopyalarını buluyor. Taşınabilir zip (sürüm sayfasında) ya da ARM'da x64 paketi kurulu uygulamanın yanında açılabiliyordu.
- **Düzeltme:** İlk kopya veri klasöründe `instance.lock`'u açık tutuyor ve içine kendi yolunu yazıyor. Sonraki kopya açamazsa çalışan kopyanın .exe'sini aynı argümanlarla başlatıyor (AppInstance yönlendiriyor) ve kapanıyor. Aynı .exe kilidi tutuyorsa (yeniden başlatma, güncelleme) 5 sn bekleniyor. Kendi veri klasörü olan test kopyaları bağımsız kalıyor.
- **Regresyon testi:** `LogicTests.InstanceLockNamesTheRunningCopy` ve `Tests/Server/win-two-folders-probe.ps1`. Düzeltmeden önce: 2 kopya, **FAIL**. Düzeltme: 1 kopya, ikincinin magnet linki ilkinin listesinde, **PASS**.
- **Mac:** KDDM-M-001 ile düzeltilmişti (paket kimliğiyle; konumdan bağımsız).

## KDDM-W-014: "Link ekle"den dönünce liste yenilenmiyor (gerileme)

- **Platform:** Windows, yalnızca bu dal (1.10.10'da yok). **Önem:** P1: liste panel yeniden açılana kadar donuyor.
- **Nasıl bulundu:** FlaUI iptal testi (`Tests/WindowsUI`, `CancelFromRow`). "İndirmeyi sil"den sonra satır ekranda
  kaldı. Kayıtlı liste `[]` idi; yarım dosya 5 sn sonra silindi. Yani silme çalışmıştı, ekran yenilenmemişti.
- **Belirtiler (Link ekle ekranından bir kez dönüldükten sonra):**
  - Silinen satır görünmeye devam ediyor, "Geri al" çıkmıyor.
  - Biten indirme Tamamlanan'a geçmiyor; kategori ve özet sayıları eski kalıyor.
  - Eklentiden gelen yeni indirme listede görünmüyor.
  - Panel kapatılıp açılınca düzeliyor.
  - Yalnızca satırın kendi alanları (durum, yüzde) ve alt bar güncelleniyor.
- **Kök neden:** KDDM-W-008 düzeltmesinden beri liste sayfası yeniden kullanılıyor (`PanelWindow`: `list ??= new ListPage`).
  Sayfa ekrandan kalkarken (`Unloaded`) 60 ms'lik yenileme zamanlayıcısı durduruluyor. Bekleyen yenileme varsa
  `refreshPending` true kalıyor ve sonraki her `ScheduleRefresh` erken dönüyordu (`ListPage.cs`, `Unloaded`). Eskiden
  her açılışta yeni sayfa kurulduğu için bayrak sıfırdan başlıyordu.
- **Düzeltme:** `Unloaded` bayrağı sıfırlıyor; `Loaded` zaten tam yenileme yapıyor.
- **Regresyon testi:** `FlowTests.CancelFromRow` (VM'de düzeltmesiz başarısız, düzeltmeyle geçiyor). `StartDownloadFromAddLink`
  biten indirmenin Tamamlanan sekmesinde göründüğünü de denetliyor.
- **Mac:** Hayır. SwiftUI liste mağazayı doğrudan izliyor, sayfa yeniden kullanımı ve yenileme bayrağı yok; Mac iptal
  testi (`Tests/MacUI`) aynı akışı sınıyor.

## KDDM-S-016: Hızlı duraklat/devam indirmeyi "sırada"da bırakıyor

- **Platform:** Mac + Windows (aynı mantık). **Önem:** P2. İndirme kendiliğinden sürmüyor; kullanıcı bir kez daha
  duraklatıp devam ettirince düzeliyor. Tersi de olabiliyor: "Duraklatıldı" görünürken arkada inmeye devam ediyor.
- **Nasıl bulundu:** GitHub Actions'ın ilk koşusu (macos-latest). `rapidPauseResume` (30 ms aralıkla 20 basış) 90 sn
  sonra hâlâ `.queued` idi. Yerelde geçiyordu.
- **Tekrar üretme:** Aynı test aralıksız basışla. Mac'te 8 denemenin 5–6'sı takıldı: durum `.queued`, bayt sayısı
  sabit (6,8–8,1 MB / 12 MB). Windows'ta (VM) 3 turun 2.'sinde takıldı.
- **Kök neden:** aria2, önceki komut işlenirken gelen komutu reddediyor. RPC yanıtları kaydedilince görüldü: 13
  `unpause` ve 11 `forcePause` "cannot be unpaused/paused now" hatası aldı. `send` hataları sessizce yutuyor. Durum
  sorgusu da aria2 "paused" derken kullanıcı duraklatmamışsa bunu "devam komutu yolda" sayıp `.queued` gösteriyor;
  komut yeniden gönderilmediği için sonsuza kadar öyle kalıyordu (`Aria2Engine.apply` / `Apply`).
- **Düzeltme:** Durum sorgusu kullanıcının isteğini esas alıyor. aria2'deki durum istenenden farklıysa komut
  yeniden gönderiliyor: duraklatılmışken "active/waiting" ise `forcePause`, duraklatılmamışken "paused" ise `unpause`.
  Henüz işlenmemiş bir komutu ikinci kez göndermek zararsız.
- **Regresyon testi:**
  - Mac `burstPauseResume` (4 tur): 21 basış → gerçekten durur; 21 basış daha → tamamlanır, SHA-256 doğru. Düzeltmesiz
    başarısız (6 sorun), düzeltmeyle geçiyor.
  - Windows `BurstPauseResume` (3 tur): düzeltmesiz 2. turda "Queued, 5324800 bytes", düzeltmeyle geçiyor.

## KDDM-W-015: Windows araç betiği ffmpeg sürümünü sabit yazıyordu

- **Platform:** Windows derlemesi. **Önem:** P3: sürüm derlemesi önbelleksiz makinede kırılıyor; uygulama etkilenmiyor.
- **Nasıl bulundu:** GitHub Actions windows-latest: `ffmpeg-n9.0-latest-win64-gpl-shared-9.0.zip` 404. VM'de önbellek
  olduğu için görünmüyordu.
- **Kök neden:** `bundle-tools.ps1` "latest" sürümünden indiriyor ama dosya adını `n9.0` ile sabit yazıyordu. BtbN
  "latest"i yeni ffmpeg sürümüne geçirince eskisinin dosyalarını kaldırıyor (şimdi 8.1 ve 9.1 var).
- **Düzeltme:** Dosya adı sürümün `checksums.sha256` listesinden seçiliyor: mimariye uyan en yeni kararlı `nX.Y`.
  `master` derlemeleri seçilmiyor. Seçilen ad derleme çıktısına yazılıyor. Hash denetimi aynı.
- **Doğrulama:** Seçim kodu VM'de gerçek listeyle çalıştırıldı: win64 ve winarm64 için 9.1 seçti. Tam indirme CI'da
  (yerelde ikili dosya indirilmedi).
- **Mac:** Hayır. Mac araçları sabit sürümlerle kaynaktan derleniyor (`build-tools.sh`).

## KDDM-S-015: Testler geçici klasörde kök bırakıyordu

- **Platform:** Mac + Windows test paketleri (uygulama değil). **Önem:** P3.
- **Kanıt:** Bir günlük QA çalıştırmalarından sonra Mac'te 60 klasör, 5,3 GB (diskte 451 MB kalmıştı); VM'de 51 klasör, 8,8 GB.
- **Kök neden:** Test kökünü yalnızca `scripts/test.sh` siliyordu (`KD_TEST_ROOT`). Doğrudan `swift test` / `dotnet test` (IDE, CI, QA) her çalıştırmada içinde indirilmiş dosyalarla bir klasör bırakıyordu.
- **Düzeltme:** Kök süreç biterken siliniyor (Mac `atexit`, Windows `ProcessExit`). Her çalıştırma, süreci artık olmayan eski kökleri temizliyor. Windows süreç numaralarını hızla yeniden kullandığı için, klasörden sonra başlamış bir süreç sahibi sayılmıyor.
- **Regresyon testi:** `TestSupportTests.staleRootsOfFinishedRunsAreRemoved` (Mac), `LogicTests.StaleRootsOfFinishedRunsAreRemoved` (Windows). Sonuç: Mac 0 klasör, boş yer 451 MB → 5,7 GB; VM 0 klasör, 9 → 17 GB.

## Faz 8: doğrulananlar

| Konu | Mac | Windows |
| --- | --- | --- |
| İmza | `codesign --verify --deep --strict`: geçerli. Developer ID (QC9879TD5S), zaman damgalı. Gömülü aria2c, yt-dlp, ffmpeg, ffprobe, qjs, Python ve tüm kütüphaneler aynı kimlikle imzalı | **İmzasız:** `KDDownloadManager.exe`, `unins000.exe`, aria2c, yt-dlp, ffmpeg, ffprobe, qjs (16 dosya). .NET/Windows App SDK DLL'leri (291) Microsoft imzalı. README'de SmartScreen uyarısı belirtilmiş; bilinen risk, sertifika gerekiyor |
| Hardened runtime / noter | Tüm çalıştırılabilirlerde `flags=0x10000(runtime)`. `spctl`: "Notarized Developer ID"; uygulama ve DMG'de `stapler validate` geçti | — |
| Güncelleme paketi bütünlüğü | Ed25519 imzası (Faz 4, `UpdaterTests`) | Aynı. Sürüm dosyaları `.sig` ile yayımlanıyor |
| Otomatik güncelleme (uçtan uca) | Çalıştırılmadı: Mac'te aynı anda tek kopya (KDDM-M-001) ve gerçek uygulamaya dokunulmadı. `UpdaterTests` (sahte sunucu, imza, kurulum adımları) geçiyor | VM'de kurulu 1.10.9 → Ayarlar › "Şimdi denetle" 1.10.10'u buldu → "Güncelle": GitHub'dan indirdi, imzayı doğruladı, kurdu; eski süreç 12 sn'de kapandı, 1.10.10 kendiliğinden açıldı. Liste (16 öğe) ve ayarlar korundu; geçici dosya kalmadı |
| Site linkleri | kddownloadmanager.com: "macOS için indir" → `KDDownloadManager-1.10.10.dmg`; 200, 49.587.277 bayt; SHA-256 GitHub ile aynı | x64 ve ARM64 linkleri → `…-1.10.10-Setup.exe`; 200; boyutlar GitHub ile aynı. VM'deki Setup'lar GitHub'daki SHA-256 ile birebir |
| Self-contained | — | `SelfContained` ve `WindowsAppSDKSelfContained` açık; paket .NET ve App SDK'yi içeriyor (`coreclr.dll`, `Microsoft.WindowsAppRuntime.dll`) |
| x64 | — | x64 debug derlemesi ARM VM'de emülasyonda: uygulama ve aria2c x64 (makine 8664) çalıştı; 50 MB / 8 bağlantı indirme tamamlandı, SHA-256 doğru; x64 yt-dlp, ffmpeg, qjs başlıyor. Yayın x64 derlemesi de açıldı (KDDM-W-013'ü bu buldu) |
| Kaldırma (sessiz) | — | `unins000 /VERYSILENT`: program klasörü, oturum açılışı kaydı, kaldırma kaydı, Başlat menüsü kısayolu silindi; uygulama kapatıldı; aria2 kalmadı. Liste ve ayarlar kaldı (tasarım gereği; etkileşimli kaldırmada sorulur). magnet/.torrent kaydı yalnızca bu kopyayı gösteriyorsa siliniyor (kod incelemesi). Yeniden kurulumda liste geri geldi |
| macOS sürümleri | Bu Mac macOS 27.2.1. Uygulama 14.0 diyor; KDDM-M-004 düzeltmesinden sonra paketteki her dosya 14.0 istiyor (`check-min-os.sh`). 14/15/26'da çalıştırılmadı | — |
| CI | QA öncesi iş akışı yoktu (yalnızca Pages). Şimdi `.github/workflows/tests.yml`: macos-latest (Mac + eklenti) | windows-latest x64 (mantık katmanı). Push edilmediği için henüz çalışmadı |

**Çalıştırılmayanlar:**
- "clean-before-qa" anlık görüntüsüne dönüp temiz kurulum: SmartScreen, .NET/App SDK olmayan sistem ve etkileşimli kaldırma. Anlık görüntüye dönmek için onay gerekiyor.
- Mac'te temiz kullanıcı hesabında ilk kurulum: yeni kullanıcı hesabı açmak sistem ayarı değişikliği.

# Faz 7: arayüz, erişilebilirlik ve sistem

Mac'te her ekran TR/EN × açık/koyu (`KD_SNAPSHOT_DIR`, 12 ekran) çizildi. Windows'ta (VM, Türkçe Windows 11 arm64) liste, tamamlanan, link ekle, ayarlar (4 kaydırma) ve kurulum ekranları TR/EN × açık/koyu, Yüksek Karşıtlık, %100/%150/%200 ölçekte çekildi. Hepsinde izole test kopyası ve tohumlanmış liste kullanıldı.

## KDDM-S-013: Aramada I/ı (Türkçe sistem)

- **Platform:** Mac + Windows. **Önem:** P2. Türkçe sistemdeki her kullanıcı; büyük harfli adlar (INSTALL.TXT, README) aramada çıkmıyor.
- **Tekrar üretme:** Sistem dili Türkçe; "INSTALL.TXT" tamamlanmış. Aramaya "install" yazınca sonuç yok. "istanbul" → "ISTANBUL.pdf", "ılık" → "ILIK" de yok.
- **Kök neden:** Arama kültüre duyarlı büyük/küçük harf karşılaştırması yapıyor. tr-TR'de "I"nın küçüğü "ı", "i"nin büyüğü "İ"; .NET `CurrentCultureIgnoreCase` ve Swift `range(of:options:.caseInsensitive, locale:)` bu kuralla "install" ile "INSTALL"ı farklı sayıyor.
- **Düzeltme:** İki tarafta da hem metin hem sorgu karşılaştırmadan önce I, İ, ı → i katlanıyor (NFC'ye çevrildikten sonra); geri kalanı kültüre duyarlı kalıyor (ş, ğ, aksanlar). Mac `ErrorText`'teki 5 `localizedCaseInsensitiveContains` yerel ayardan bağımsız karşılaştırmaya çevrildi ("PRIVATE VIDEO" tr_TR'de de tanınıyor).
- **Regresyon testi:** Windows `StoreTests.SearchIgnoresDottedAndDotlessI` (tr-TR ve en-US), Mac `searchIgnoresDottedAndDotlessI` (tr_TR, en_US) ve `ParsingTests.errorRulesIgnoreLocale`. Düzeltmeden önce Windows'ta iki kültür de, Mac'te 5 beklenti başarısız.
- **Taranıp temiz bulunanlar:** Windows'ta `ToLower`/`ToUpper` çağrıları `Invariant`, `ErrorText` `Ordinal`; başlıklardaki `ToUpper(L.Culture)` bilerek ("BİLDİRİMLER"). Mac'te `lowercased()` yerel ayardan bağımsız; `uppercased(with: AppLanguage.locale)` bilerek.

## KDDM-W-012: Narrator alt sekmeleri ve hız düğmesini adsız okuyor

- **Platform:** Windows. **Önem:** P2. Ekran okuyucu kullanıcısı listenin iki ana sekmesini ve hız sınırı menüsünü bulamıyor.
- **Tekrar üretme:** UI Automation ağacı (Narrator'ın okuduğu) liste, tamamlanan, ayarlar ve link ekle ekranlarında tarandı: 6 adsız düğme (her liste ekranında 3).
- **Kök neden:** Düğmelerin içeriği simge + metin panelleri. WinUI yalnızca metin içerikten ad türetiyor; `AutomationProperties.Name` verilmemişti. Kategori çiplerinde verilmişti.
- **Düzeltme:** "Devam Eden, 2 dosya", "Tamamlanan, 3 dosya", "Toplam indirme hızı 0 B/sn" (Mac VoiceOver etiketleriyle aynı). Seçili sekme ve kategori "Seçili" durumuyla okunuyor (Mac'te `isSelected`).
- **Regresyon testi:** `Tests/Server/win-uia-names-probe.ps1`. Dört ekranda düğme, onay kutusu, metin kutusu, liste öğesi ve radyo düğmelerinde boş ad arar. Düzeltmeden önce: 6 adsız, **FAIL**. Düzeltme: 82 denetim, **PASS**.
- **Mac:** Statik tarama: simgeli tüm düğmelerde `accessibilityLabel` ya da `help` var; satır ve sekme etiketleri birleştirilmiş.

## KDDM-W-009: Güncelleme notları ham Markdown

- **Platform:** Windows. **Önem:** P3.
- **Tekrar üretme:** `KD_UPDATE_API` ile yeni sürüm bulunmuş Ayarlar ekranı: "## Değişiklikler", "**WhatsApp Web…**", "- " satırları ve "---" sonrası kurulum açıklaması olduğu gibi, 600 karakterde kesik.
- **Düzeltme:** Mac'teki `displayNotes` gibi: "---" sonrası atılıyor, başlık ve `**…**` kalın, maddeler "•". Uzun not 120 px'lik kaydırılabilir kutuda, seçilebilir. Ekran görüntüsüyle doğrulandı.
- **Regresyon testi:** `LogicTests.ReleaseNotesForDisplay`.
- **Not (içerik, hata değil):** GitHub sürüm notları Türkçe; İngilizce arayüzde de Türkçe görünüyor.

## KDDM-W-010: Uzun hata metni "…" olmadan kesiliyor

- **Platform:** Windows. **Önem:** P3.
- **Tekrar üretme:** Başarısız indirme, hata "Sunucu bulunamadı; internet bağlantınızı kontrol edin": satırda "kontrol e" yarım harfle kesiliyor, tamamını görmenin yolu yok.
- **Kök neden:** Hata metni yatay `StackPanel`'de sınırsız genişlik alıyordu; kesme hiç devreye girmiyordu.
- **Düzeltme:** Metin kalan genişliği alan sütunda; sonu "…", tamamı araç ipucunda (Mac: `lineLimit(1)` + `help`). TR/EN, açık/koyu, Yüksek Karşıtlık ve %100/%150/%200'de ekran görüntüsüyle doğrulandı.

## KDDM-W-011: Güncelleme hatası İngilizce .NET metni

- **Platform:** Windows. **Önem:** P3.
- **Tekrar üretme:** Ağ yokken "Şimdi denetle": "No such host is known. (api.github.com:443)". Zaman aşımında "The request was canceled due to the configured HttpClient.Timeout of 30 seconds elapsing.", yakalayıcı ağ sayfasında "'<' is an invalid start of a value…".
- **Düzeltme:** `AppUpdater.Describe`: bağlantı yok, yanıt yok, okunamayan yanıt ve dolu disk için anlaşılır Türkçe/İngilizce cümle; güncelleyicinin kendi mesajları olduğu gibi.
- **Regresyon testi:** `LogicTests.UpdateErrorsAreReadable` (gerçek reddedilen bağlantı dahil).
- **Mac:** `localizedDescription` (URLSession hataları) sistemin dilinde ve kullanıcıya yönelik; düzeltme gerekmedi.
- **Diğer kullanıcıya görünen hata yolları tarandı:** indirme hataları iki platformda `ErrorText` eşlemesinden geçiyor (Faz 3, KDDM-S-005); link denetimi ağ hatalarını kendi cümleleriyle veriyor. "Ayarlanamadı: …" (oturum açılışı, torrent varsayılanı) sistemin hata metnini ekliyor; bu yollar yalnızca kayıt defteri/sistem izni sorununda çıkıyor, değiştirilmedi.

## KDDM-S-014 (AÇIK, gözlem): Eski hata mesajları eski dilde kalıyor

- **Platform:** Mac + Windows, aynı davranış. **Önem:** P3.
- **Durum:** Hata, listeye çevrilmiş metin olarak kaydediliyor (`error`). Dil Türkçe → İngilizce değişince önceki başarısız satırlar Türkçe kalıyor. "Tekrar dene" yeni metni yeni dilde üretiyor.
- **Neden düzeltilmedi:** Hata kodunu saklayıp gösterirken çevirmek liste biçimini (iki platformun ortak dosyası) değiştirir. Karar gerekiyor; önerim: ertelemek.

## Faz 7: doğrulananlar

| Konu | Mac | Windows |
| --- | --- | --- |
| Eksik çeviri | `strings.sh check`: yok | `strings.py`: 346 metnin hepsi çevrili |
| TR/EN taşma | 12 ekran × 2 dil × 2 tema: taşma yok | 7 ekran + kurulum × 2 dil × 2 tema: W-010 dışında yok. Uzun düğme metinleri ("Open in Chrome Web Store", "Bununla aç") sığıyor |
| Açık/koyu tema | Okunur, kontrast yeterli | Okunur; sistem temasını izliyor |
| Yüksek Karşıtlık | — | Açıkken panel sarı çerçeveli siyah zemin; tüm metinler ve düğmeler okunur, ilerleme çubukları görünür |
| Ölçek | Retina (2×) | %200 (VM varsayılanı), %150 ve %100 ayrı ayrı: düzen ve panel boyutu doğru (460×680 → 690×1020 → 920×1360). Ölçek sonra %200'e döndürüldü |
| Ekran okuyucu | VoiceOver etiketleri statik tarandı (simgeli düğmelerin hepsinde etiket) | UIA taraması: W-012 sonrası 82 denetimin hepsinde ad |
| Bildirim kapalı / izin yok | Kod incelemesi: izin reddedilirse `UNUserNotificationCenter.add` sessizce düşüyor, indirme akışı bildirimi beklemiyor (çalıştırılmadı: gerçek uygulamanın izin ayarına dokunulmadı) | Bildirimler kapatılmışken (`ToastEnabled=0`) indirme ekleme/başarısızlık akışı sorunsuz, çökme yok; açıkken "İndirme eklendi" bildirimi görüldü. Not: bu derlemede Windows App SDK kaydı `0x8007007E` ile başarısız, tepsi balonu kullanılıyor (beklenen yol, günlükte) |
| Rahatsız Etmeyin | Kod incelemesi: uygulama odak durumuna bakmıyor, bildirimi sistem bekletiyor | Aynı (kapalı bildirim testi bu yolu da kapsıyor) |
| Birden çok ekran | Panel tıklanan menü çubuğunun ekranına, `visibleFrame` içine yerleşiyor | Panel simgenin (yoksa imlecin) olduğu ekranın çalışma alanına, o ekranın DPI'sıyla; görev çubuğu üst/sol/sağ/alt hesaba katılıyor (kod incelemesi; VM'de tek ekran) |
| Simge gizlenince | Menü çubuğu doluysa: Spotlight/Finder'dan yeniden açmak paneli gösteriyor (`applicationShouldHandleReopen`), panel ekrana sıkıştırılıyor | VM'de simge görünür alanda; taşma alanına taşınması (Windows ayarı) çalıştırılmadı, simge kaydı aynı olduğu için fark beklenmiyor |
| Explorer yeniden başlayınca | — | `explorer.exe` öldürüldü, yeniden başladı: tepsi simgesi geri geldi (`TaskbarCreated`), uygulama çalışmayı sürdürdü |
| İlerleme halkası | Çalışan, boyutu bilinen indirmelerin bayt toplamı, 36 adım; hata varsa kırmızı nokta | Aynı hesap (eşlik) |
| Windows 10 / 11 | — | Panel arka planı `DesktopAcrylicBackdrop` (Windows 10 1809+ destekli); Mica kullanılmıyor, alt sürümde fark beklenmiyor. Windows 10 VM'si olmadığı için çalıştırılmadı |
| Liquid Glass | Ekran görüntülerinde cam yüzeyler açık/koyuda doğru | — |


---

## Hata olmadığı doğrulananlar (Faz 2)

- **SA-02 (Mac boş dosya yazma):** Tetiklenemedi; kuramsal. Kodda değişiklik yok.
- **SA-04 (Windows poll döngüsü):** Yanlış alarm; gövde catch-all ile korunuyor.
- **Toplu komutlar:** Tümünü duraklat / devam et / hatalıları yeniden dene yalnızca uygun durumdakilere gidiyor.
- **Yönlendirme ve hız sınırı paylaşımı:** İki platformda da doğru. Testler `ae499ea` ile eklendi.
- **Türkçe karakterler ve emoji:** Dosya adlarında iki platformda da korunuyor.
