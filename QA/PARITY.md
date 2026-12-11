# Mac ↔ Windows tutarlılığı (Parity)

**Kaynak:** Faz 2–3 sonunda iki platformda aynı testlerle ölçüldü:
- ortak birim testleri;
- `Tests/Server/scenarios.json`;
- `SharedServerSpecialTests`.

**Ölçüm ortamı:**
- Windows: VM, Windows 11 ARM64 yerel.
- Mac: macOS 27.2.1, Apple Silicon.

## Aynı davranan (doğrulandı)

| Konu | Sonuç |
| --- | --- |
| 28 HTTP senaryosu (Range, chunked, yönlendirme, durum kodları, kopan bağlantı, Content-Disposition, TLS) | İki platformda aynı sonuç ve aynı Türkçe mesaj |
| Hata metinleri | Aynı metinler; Windows `L.T`, Mac `String(localized:)`. Her metnin İngilizcesi var (testle denetleniyor). |
| Aynı adlı dosya | İkisi de `ad.1.uzantı` (KDDM-S-006 düzeltmesinden sonra) |
| Silinen yarım dosya | İkisi de "İndirilen dosya bulunamadı…" (KDDM-S-007) |
| Karantina / Mark of the Web | İkisi de işaretliyor (KDDM-S-008) |
| Yetim süreç | İkisinde de iptal ve çökme sonrası yt-dlp / aria2c / ffmpeg kalmıyor |
| Köprüye 10 eşzamanlı istek | İkisi de kayıpsız |
| Takılan sunucu | İkisi de 60 sn'de fark ediyor |
| Dosya adında yön / sıfır genişlikli işaretler | İkisi de temizliyor (KDDM-W-002 ile Windows Mac'e uyduruldu) |
| Listeden kaldırılmış indirmeye gelen duraklat/devam | İkisi de yok sayıyor (KDDM-S-002) |
| aria2 seçenekleri | Aynı (`ConsistencyTests.aria2Options`) |
| Tek kopya | Mac `SingleInstance` (KDDM-M-001), Windows `AppInstance` |
| 50 indirme, hızlı duraklat/devam, zorla sonlandırma, bozuk liste | Aynı sonuç (Faz 5) |

## Farklı davranan

| # | Konu | Mac | Windows | Değerlendirme |
| --- | --- | --- | --- | --- |
| P-1 | "Farklı kaydet" ile seçilen klasör yazılamıyor | Seçimi sessizce yok sayıp indirme klasörüne kaydediyor (`browserSaveLocation`) | "Dosya diske yazılamadı (klasör izni ya da disk sorunu)" hatası | **Karar gerekiyor.** Mac'te dosya kaybolmuyor ama kullanıcı nereye indiğini bilmiyor. Windows'ta kullanıcı haberdar ama indirme yok. Öneri: Windows gibi açık mesaj, ya da Mac gibi yedek klasör + "seçilen klasöre yazılamadı, İndirilenler'e kaydedildi" bildirimi; iki platformda aynısı. |
| P-2 | Kısa gövde / istenmemiş gzip | 0 sn'de düşüyor | `short-body` 115 sn yeniden deneyip düşüyor | Küçük fark. Sonuç ve mesaj aynı. aria2'nin iki platformdaki hata kodu farkından geliyor olabilir. |
| P-3 | aria2 kontrol dosyası kayıt aralığı | ~~Belirtilmemiş (60 sn)~~ → 10 sn | 10 sn | **Giderildi** (KDDM-M-002, Faz 5). Seçenekler artık testle eşit tutuluyor. |
| P-4 | aria2 mimarisi | Yerel arm64 | ARM64 pakette `aria2c.exe` ve `qjs.exe` **x64** (emülasyon); yt-dlp ve ffmpeg ARM64 | Çalışıyor. Faz 6: 10×8 indirmede aria2 VM'de %7,5, Mac'te %10,8 CPU; emülasyonun belirgin bir maliyeti görülmedi (VM ölçümü, mutlak değer değil). |
| P-5 | Hız sınırı sapması (1 MiB/sn) | −6 … −10 % | −10 … −14 % | İkisi de aria2 kaynaklı (KDDM-S-009). |
| P-6 | Büyük dosyanın diskte kapladığı yer | APFS: 10 GiB için birkaç saniyede ~3–4 GB | NTFS: 4 GiB için birkaç saniyede 2,7 GB | Dosya sistemi farkı; veri kaybı yok. |
| P-7 | Uzun liste | `LazyVStack`: yalnızca görünen satırlar | ~~Her indirme için satır (`StackPanel`)~~ → `ItemsRepeater` | **Giderildi** (KDDM-W-006, Faz 6). |
| P-8 | Boşta CPU | Panel kapalı %0,03; açık %0,1 (Debug) | Kurulu 1.10.9 panel kapalı %0,55, açık %0,36 (VM) | .NET/WinUI taban yükü; uygulama kodu 30 sn'de ~94 ms. Hata sayılmadı; gerçek donanımda ayrıca bakılmalı. |
| P-9 | Panel kapanınca ekran | Tek `NSHostingView` panel boyunca yaşıyor; kapanınca yalnızca gizleniyor | ~~Her açılışta yeni liste sayfası (odak almış sayfa WinUI'de serbest kalmıyor)~~ → tek sayfa yeniden kullanılıyor | **Giderildi** (KDDM-W-008, Faz 6). Mac'te 12 → 42 aç/kapa: 60 → 61 MB, `leaks` 0. |
| P-10 | Güncelleme notları | Biçimlendirilmiş (başlık, madde, kalın) | ~~Ham Markdown, 600 karakterde kesik~~ → aynı biçim | **Giderildi** (KDDM-W-009, Faz 7). |
| P-11 | Güncelleme hata metni | Sistemin dilinde (`localizedDescription`) | ~~.NET İngilizce metni~~ → kendi cümlesi | **Giderildi** (KDDM-W-011, Faz 7). |
| P-12 | Bildirim altyapısı | `UNUserNotificationCenter` | Windows App SDK kaydı bu derlemede başarısız (`0x8007007E`); tepsi balonu | İkisi de çalışıyor; balona tıklamak Mac gibi biten dosyayı gösteriyor, diğerlerinde paneli açıyor. Kayıt hatasının nedeni (paketlenmemiş, kendi içinde .NET) ayrıca incelenebilir. |
| P-13 | Tek kopya | Paket kimliğiyle; her konumdaki kopya yakalanıyor (KDDM-M-001) | ~~Yalnızca aynı .exe~~ → veri klasörü kilidiyle her konum | **Giderildi** (KDDM-W-013, Faz 8). |
| P-14 | Kod imzası | Developer ID + noter onayı | İmzasız (SmartScreen uyarısı) | Bilinen; Windows için kod imzalama sertifikası gerekiyor. |
| P-15 | Gömülü araçların kaynağı | Sabit sürümlü kaynaklardan, macOS 14.0 için derleniyor (`build-tools.sh`, KDDM-M-004) | Sabit sürümlü indirmeler | İki tarafta da sabit sürüm ve SHA-256. Mac ffmpeg'i LGPL ve libx264'süz (video yeniden kodlanmıyor). |
| P-16 | Kaldırıp yeniden kurunca "oturum açınca başlat" | Uygulama çöpe atılınca giriş öğesi sistemde kalıyor | Kaldırıcı Run kaydını siliyor; yeniden kurulumda kapalı (anahtar gerçek durumu gösteriyor) | Tasarım farkı; hata sayılmadı. |

## Tasarım gereği farklı (hata değil)

- **Dosya adı sınırı:** Mac 200 bayt (UTF-8), Windows 150 karakter (MAX_PATH payı).
- **Rezerve aygıt adları:** CON, COM1… yalnızca Windows'ta.
- **Sondaki nokta / boşluk:** Yalnızca Windows'ta atılıyor; Windows bunları sessizce düşürüyor.
