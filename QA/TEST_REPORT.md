# KD Download Manager — QA Test Raporu

**Dal:** `test/qa-pass` (main'den 55 commit; 9 [mac], 17 [win], 29 [shared]). **Temel sürüm:** 1.10.10.
**Ortam:** Mac: macOS 27.2.1, Apple Silicon. Windows: VMware Fusion'da Windows 11 Pro 26300 ARM64 (Türkçe). x64:
aynı VM'de emülasyonla; gerçek x64 donanım yok (bkz. GitHub Actions).
**Ayrıntılar:** [BUGS.md](BUGS.md) (her hata: tekrar üretme, kök neden, düzeltme, test), [PARITY.md](PARITY.md)
(platform farkları), [RISK_MAP.md](RISK_MAP.md), [ARCHITECTURE.md](ARCHITECTURE.md),
[STATIC_ANALYSIS.md](STATIC_ANALYSIS.md).

## Özet

- **32 hata kaydı:** P0 0 · P1 5 · P2 13 · P3 14. **29'u düzeltildi**, her birine regresyon testi ya da prob betiği
  eklendi. Açık kalan 3'ü karar ya da gözlem: KDDM-S-004 (P2), KDDM-S-009 (P3), KDDM-S-014 (P3).
- **P1'ler (hepsi düzeltildi):**
  - KDDM-S-001: Yazılamayan indirme listesi kaydedildi sayılıyordu.
  - KDDM-S-006: Aynı adlı dosyanın üzerine yazılıyordu.
  - KDDM-S-008: İnen dosyalarda karantina / Mark of the Web yoktu.
  - KDDM-W-008: Windows panelinin her açılışı belleği şişiriyordu (10 açılışta 183 MB → 1,17 GB).
  - KDDM-M-004: Gömülü araçlar macOS 26/27 istiyordu; uygulama "macOS 14+" diyordu.
- **Testler (bu dalın son hali):**

  | Paket | Başlangıç (Faz 1) | Şimdi |
  | --- | --- | --- |
  | Mac (`swift test`, ortak sunucu açık) | 158 | **187/187** (1 bilinen sorun: KDDM-S-004) |
  | Windows, VM ARM64 (`scripts/win-test.sh`, ortak sunucu açık) | 159/159 | **221/221** |
  | Windows mantık katmanı, Mac'te (`dotnet test`) | 145 + 10 atlanan | 190 + 27 atlanan (Windows'a özgü) |
  | Chrome eklentisi (`node --test`, başsız Chrome dahil) | 83 | **83/83** (eklenti kodu bu dalda değişmedi) |

## Kod kapsamı (satır)

| | Önce (Faz 1) | Sonra |
| --- | --- | --- |
| **Mac, toplam** | %27,1 | **%28,2** (arayüz kodu hâlâ neredeyse hiç kapsanmıyor) |
| Mac RoutingEngine | %21 | **%88** |
| Mac Aria2Engine | %73 | %81 |
| Mac YtDlpEngine | %84 | %86 |
| Mac DownloadStore / DownloadArchive / LinkProbe | %83 / %93 / %91 | %84 / %93 / %91 |
| Mac ExtensionBridge / AppUpdater / Notifier | %70 / %64 / %29 | %70 / %64 / %29 |
| **Windows mantık katmanı, toplam** (VM, coverlet; testlerin kendi kodu hariç) | %75,0 | **%78,8** |
| Win RoutingEngine | %24 | **%81** |
| Win Aria2Engine | %51 | **%81** |
| Win YtDlpEngine / DownloadStore / LinkProbe | %77 / %81 / %79 | %79 / %82 / %79 |
| Win ExtensionBridge / AppUpdater / DownloadArchive | %76 / %66 / %97 | %76 / %67 / %97 |
| Win DownloadCategory / L (çeviri) | %41 / %35 | %41 / %34 |
| Eklenti | ölçülmedi | ölçülmedi |

Ölçüm: Mac `swift test --enable-code-coverage` + `llvm-cov report`. Windows `scripts/win-test.sh --coverage`.

## Test matrisi

✓ geçti · ✗→✓ hata bulundu, düzeltildi, regresyon testiyle geçiyor · — uygulanmaz · ○ çalıştırılmadı.
"x64 (emülasyon)": ARM VM'de x64 derleme. ARM64 paketindeki `aria2c.exe` ve `qjs.exe` de x64 olduğu için ARM64
sütunundaki her aria2 indirmesi aslında emülasyonla çalışan aria2'yi de sınar.

| Senaryo | Mac | Windows ARM64 | Windows x64 (emülasyon) |
| --- | --- | --- | --- |
| **HTTP (Faz 3, ortak sunucu)** | | | |
| Range / Range yok / chunked / 0 bayt | ✓ | ✓ | ○ (CI) |
| 301/302/307/308, yönlendirme döngüsü | ✓ | ✓ | ○ (CI) |
| 403/404/416, 429/500/503 yeniden deneme | ✓ | ✓ | ○ (CI) |
| Kopan bağlantı, kaldığı yerden devam (SHA-256) | ✓ | ✓ | ○ (CI) |
| Kısa gövde, istenmemiş gzip | ✓ | ✓ | ○ (CI) |
| Content-Disposition çeşitleri, Türkçe ve ham UTF-8 adlar | ✗→✓ S-003 | ✗→✓ S-003 | ○ (CI) |
| Aynı adlı dosya klasörde | ✗→✓ S-006 | ✗→✓ S-006 | ○ (CI) |
| Duraklatılmışken sunucudaki dosya değişti (aynı boyut) | ✗ **S-004 açık** | ✗ **S-004 açık** | ○ |
| Sertifika hatası (kendinden imzalı, süresi dolmuş) | ✗→✓ S-005 | ✗→✓ S-005 | ○ (CI) |
| Yarım dosya silindi | ✗→✓ S-007 | ✗→✓ S-007 | ○ (CI) |
| Disk dolu | ✓ (20 MB imaj) | ✓ (10 GiB senaryosu, erken "disk dolu") | ○ |
| Hız sınırı ±%10 | ~ −6…−12 % (S-009 gözlem) | ~ −10…−14 % (S-009 gözlem) | ○ |
| **Dosya sistemi ve güvenlik (Faz 2–4)** | | | |
| Rezerve adlar, RTL/sıfır genişlikli işaretler, sonda nokta | — | ✗→✓ W-001/002/003 | ○ (CI) |
| Yol aşımı (`..`, `%2F`, magnet `dn`) | ✗→✓ S-010/S-011 | ✗→✓ S-010/S-011 | ○ (CI) |
| Karantina / Mark of the Web | ✗→✓ S-008 | ✗→✓ S-008 | ○ (CI) |
| Yazılamayan liste dosyası | ✗→✓ S-001 | ✗→✓ S-001 | ○ (CI) |
| Komut enjeksiyonu, köprü Origin'i, aria2 RPC anahtarı | ✓ | ✓ | ○ |
| Araçların çalışma klasörü (DLL ele geçirme) | — | ✗→✓ W-004 | ○ |
| Güncelleme paketi imzası (Ed25519) | ✓ | ✓ | ○ (CI) |
| **Eşzamanlılık ve dayanıklılık (Faz 5)** | | | |
| 50 eşzamanlı indirme | ✓ 50/50 | ✓ 50/50 | ○ |
| Duraklat/devam'a 20–21 kez hızlı basma | ✓ | ✓ | ○ (CI) |
| Uygulama öldürülüp açıldı, kaldığı yerden | ✗→✓ M-002 | ✓ | ○ |
| İki kopya aynı anda | ✗→✓ M-001 | ✗→✓ W-013 (başka klasör) | ✗→✓ W-013 (x64 kopya) |
| Bozuk / boş liste dosyası | ✓ | ✓ | ○ (CI) |
| Birleştirme sırasında iptal | ✗→✓ S-012 | ✗→✓ W-005 | ○ |
| İndirme sürerken Windows yeniden başlatıldı | — | ✓ | ○ |
| Thread / Address Sanitizer | ✓ 0 uyarı | — | — |
| **Performans (Faz 6)** | | | |
| Soğuk açılış | ✓ ~145 ms | ✓ 2,1–2,5 sn (VM) | ○ |
| 500 öğede panel | ✓ kaydırma p95 < 3 ms | ✗→✓ W-006 | ○ |
| 1 saatlik indirmede sızıntı | ✓ | ✗→✓ W-007, W-008 | ○ |
| **Arayüz ve sistem (Faz 7)** | | | |
| TR/EN × açık/koyu, taşma | ✓ | ✗→✓ W-010 | ○ |
| Türkçe arama (I/ı/İ) | ✗→✓ S-013 | ✗→✓ S-013 | ○ (CI) |
| Ekran okuyucu adları | ✓ (statik) | ✗→✓ W-012 | ○ |
| Güncelleme notları, hata metinleri | ✓ | ✗→✓ W-009, W-011 | ○ |
| Yüksek Karşıtlık, %100/150/200 ölçek | — | ✓ | ○ |
| Bildirimler kapalı, Explorer yeniden başladı | ○ (kod incelemesi) | ✓ | ○ |
| **Dağıtım (Faz 8)** | | | |
| İmza, hardened runtime, noter | ✓ | ✗ imzasız (bilinen, SmartScreen) | ✗ imzasız |
| Paketteki her dosya en eski desteklenen OS'ta çalışır | ✗→✓ M-004 (14.0, `check-min-os.sh`) | ✓ | ✓ |
| Self-contained (.NET, App SDK) | — | ✓ | ✓ |
| Uygulama açılır, indirir (SHA-256), araçlar başlar | ✓ | ✓ | ✓ (50 MB, 8 bağlantı) |
| Otomatik güncelleme uçtan uca | ○ (gerçek uygulamaya dokunulmadı; `UpdaterTests` ✓) | ✓ 1.10.9 → 1.10.10 | ○ |
| Sessiz kaldırma | — | ✓ | ○ |
| Site linkleri ve SHA-256 | ✓ | ✓ | ✓ |
| Temiz sistemde kurulum, SmartScreen | ○ | ○ (snapshot'a dönüş onayı gerekiyor) | ○ |
| macOS 14 / 15 / 26'da çalıştırma | ○ | — | — |
| **Test altyapısı** | ✗→✓ S-015 (geçici klasörde 5,3 GB) | ✗→✓ S-015 (8,8 GB) | — |

"○ (CI)": `.github/workflows/tests.yml` x64 runner'da bu testleri koşacak; iş akışı henüz push edilmediği için bir kez
bile çalışmadı.

## Teslim edilenler

| Çıktı | Yer | Durum |
| --- | --- | --- |
| Test raporu | `QA/TEST_REPORT.md` | Bu dosya |
| Hata ve eşlik kayıtları | `QA/BUGS.md`, `QA/PARITY.md` | Güncel |
| Otomatik test paketleri | `Tests/Mac` (`swift test`), `Tests/Windows` (`dotnet test`), `Tests/Extension` (`node --test`); hepsi `scripts/test.sh` | Var. Mac SwiftPM paketi olduğu için `xcodebuild test` değil `swift test` |
| Ortak test sunucusu | `Tests/Server/kdtest_server.py`, `scenarios.json`; kullanım `Tests/README.md` › Ortak test sunucusu | Var |
| Windows'u Mac'ten test etme | `scripts/win-test.sh [filtre] [--coverage]` | Var; VM'de 221/221, sonuçlar `dist/test-results/` altına TRX olarak geliyor. Kaynaklar git yerine `vm-sync.sh` ile kopyalanıyor (VM'de paylaşılan klasör ve "mac" remote'u yok; kaydedilmemiş değişiklikler de denenebiliyor) |
| UI otomasyonu (XCUITest / FlaUI) | — | **Yapılmadı, karar gerekiyor** (aşağıda) |
| GitHub Actions | `.github/workflows/tests.yml`: macos-latest (Mac + eklenti), windows-latest x64 (mantık katmanı) | Yazıldı, YAML geçerli; **push edilmedi, hiç çalışmadı** |
| Prob betikleri (Windows arayüzü, çökme, yeniden başlatma, sızıntı, performans) | `Tests/Server/win-*.ps1` | Var; VM'de zamanlanmış görevle |

### UI otomasyonu neden yapılmadı

İkisi de mimariye ek ve dış bağımlılık ya da sistem izni istiyor:

- **Mac, XCUITest:** Uygulama SwiftPM paketi; XCUITest için bir Xcode projesi ve UI test hedefi gerekiyor. Ayrıca test
  çalıştırıcısına Erişilebilirlik / otomasyon izni (sistem ayarı) verilmeli. Uygulama menü çubuğu paneli olduğu için
  akışlar simge tıklamasından başlıyor.
- **Windows, FlaUI:** NuGet'ten FlaUI.Core ve FlaUI.UIA3 indirilmeli, ayrı bir test projesi gerekiyor. Testler
  ekranlı oturumda (zamanlanmış görevle) koşmalı. Bağımlılıksız seçenek: aynı UIA'yı .NET'in `UIAutomationClient`'ı
  ile kullanmak (`win-uia-names-probe.ps1` bunu yapıyor).
- **Şimdiki karşılığı:** İndirme başlat / duraklat-devam / iptal akışları iki platformda da mantık katmanında
  uçtan uca test ediliyor (gerçek aria2 ve yt-dlp ile). Arayüz Faz 7'de elle ve prob betikleriyle denendi. Ekranın
  kendisi (düğmenin doğru komutu çağırması) otomatik sınanmıyor.

## Sürüme hazır mı?

### Mac: **Evet, koşullu**

Bu dal 1.10.10'dan belirgin şekilde daha sağlam (P1: S-001, S-006, S-008, M-004 düzeltildi).

**Sürümden önce:**
1. **Tam paketleme ve noter onayı:** Yeni derlenen araçlar Developer ID ile imzalanıp noter onayından geçmeli.
   `release.sh` bunu yapıyor; bu dalda yalnızca ad-hoc paket denendi.
2. **Eski bir macOS'ta bir kez açıp indirme yapmak (en az 14 ya da 15):** M-004'ün asıl kanıtı bu. `minos` 14.0
   doğrulandı ama araçlar eski sistemde çalıştırılmadı.
3. **CI'ın bir kez yeşil geçmesi.**

**Kalan riskler:**
- **S-004 (P2):** Duraklatılmışken sunucudaki dosya aynı boyutta değişirse karışık dosya "tamamlandı" sayılıyor. Seyrek;
  düzeltmesi her indirmeye bir istek ekliyor, karar gerekiyor.
- **Arayüz kodu otomatik testsiz** (kapsam ~%0).
- Otomatik güncelleme Mac'te uçtan uca çalıştırılmadı.
- Temiz kullanıcı hesabında ilk kurulum denenmedi.

### Windows: **Evet, koşullu**

P1 bellek sızıntısı (W-008) dahil Windows'a özgü 13 hatanın hepsi düzeltildi. Güncelleme uçtan uca çalışıyor.

**Sürümden önce:**
1. **CI'daki gerçek x64 koşusunun yeşil geçmesi:** x64 şimdiye kadar yalnızca emülasyonda denendi.
2. **Önerilen:** "clean-before-qa" snapshot'ına dönüp siteden indirilen kurulum ile temiz kurulum ve etkileşimli
   kaldırma.

**Kalan riskler:**
- **İmza:** Uygulama ve araçlar imzasız; SmartScreen "tanınmayan uygulama" uyarısı veriyor. README'de anlatılıyor,
  kod imzalama sertifikası olmadan çözülmez.
- **S-004 (P2):** Mac ile aynı.
- **Gerçek donanım:** VM ölçümleri (açılış 2,1–2,5 sn, boşta CPU) gerçek donanımı yansıtmıyor.
- **Windows 10:** VM'si olmadığı için denenmedi.

### Chrome eklentisi: **Değişiklik yok**

Bu dalda eklenti kodu değişmedi; 83/83 test geçiyor. Mağazadaki sürümle aynı.

## Açık kararlar

1. **KDDM-S-004:** Devamdan önce ETag / Last-Modified denetimi eklensin mi?
2. **KDDM-S-014:** Hata metni yerine hata kodu saklansın mı? Liste biçimi değişir; önerim ertelemek.
3. **KDDM-S-009:** Gözlem. aria2'nin sınırlayıcısı; gerçek bağlantıda ölçülmeli.
4. **UI otomasyonu:** Seçenekler yukarıda.
5. **Push ve CI'ın ilk koşusu:** Push sizin onayınızla.
6. **Temizlik:** Bu iş için ayrılan yerler. `~/Downloads/KD-Canli-Test` (802 MB), VM snapshot'ları (~32 GB ve
   ~11 GB), `.build` (2,3 GB). Silmek sizin onayınızla.
