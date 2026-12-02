// Chrome'un başlattığı indirmeleri uygulamaya devretme: uygulama kabul ederse Chrome'unki iptal edilir; uygulama
// kapalıysa ya da reddederse Chrome normal şekilde indirmeye devam eder.
//
// "İndirmeden önce her dosyanın nereye kaydedileceğini sor" açıkken Chrome indirmeyi başlatıp "Farklı kaydet"
// penceresini açıyor; dosyanın yeri kullanıcı seçene kadar belli değil. Eskiden indirme hemen devralınıyordu:
// uygulama dosyayı İndirilenler'e indiriyor, pencere açık kalıyor, kullanıcı Kaydet'e basınca da "bu adda dosya
// zaten var" uyarısı çıkıyordu. Artık yer belli olana kadar beklenir; kullanıcı pencerede bir yer seçtiyse
// uygulama dosyayı tam oraya (o klasöre, o adla) indirir. Pencerede vazgeçerse hiçbir şey indirilmez.
import { describe, flashBadge, isDownloadable, sendToApp } from "./app.js";

// Uygulama adresi yoklayıp (aynı çerez ve referrer'la) yeniden indirilemiyorsa reddediyor; o zaman Chrome'un
// indirmesi kaldığı yerden sürer. Uygulama yoklamayı bundan önce bitiriyor; bu süre ondan uzun olmalı, yoksa geç
// gelen "kabul" Chrome'unki sürerken uygulamada da indirme başlatır.
export const TAKE_OVER_WAIT = 15000;

// Chrome dosyanın yerini kendisi belirliyorsa (pencere yok) bu, indirme oluştuktan sonra milisaniyeler içinde olur.
// Yer bundan geç belli olduysa kullanıcı "Farklı kaydet" penceresinde seçmiştir; o yer uygulamaya iletilir.
export const PROMPT_THRESHOLD = 1500;

// Yeri henüz belli olmayan indirmeler. Pencere uzun süre açık kalabilir; bu arada Chrome eklentinin arka plan
// betiğini kapatabildiği için bellek yerine oturum deposunda tutulur.
const PENDING = "takeover:";
// Aynı indirme için iki olay aynı anda gelirse (oluşturulma ve yer belirleme) bir kez devralınsın.
const inFlight = new Set();

const succeeds = (promise) => promise.then(() => true, () => false);

export function registerTakeover() {
  chrome.downloads.onCreated.addListener(onCreated);
  chrome.downloads.onChanged.addListener(onChanged);
}

export async function onCreated(download) {
  if (!shouldTake(download)) return;
  const { intercept } = await chrome.storage.local.get("intercept");
  if (intercept === false) return;

  // Uygulama adresi yoklarken (birkaç saniye) Chrome hızlı inen dosyayı (Google Drive gibi) bitirmiş
  // oluyordu; iptal boşa gidip dosya hem Chrome'da hem uygulamada iniyordu. Önce duraklatılır; bu arada
  // bitmiş ya da iptal edilmişse Chrome'unki kalır, uygulamaya gönderilmez.
  if (!(await succeeds(chrome.downloads.pause(download.id)))) return;

  if (download.filename) {
    await takeOver(download, download.filename, null);
    return;
  }
  await chrome.storage.session.set({ [PENDING + download.id]: { created: Date.now() } });
  // Yer, oluşturulma olayı işlenirken belirlenmiş olabilir (o olay kaçmış olur).
  const [current] = await chrome.downloads.search({ id: download.id });
  if (current?.filename) await placeDetermined(current.id, current.filename);
}

export async function onChanged(delta) {
  if (delta.filename?.current) {
    await placeDetermined(delta.id, delta.filename.current);
  } else if (delta.state?.current && delta.state.current !== "in_progress") {
    // Pencerede vazgeçildi (indirme iptal edildi) ya da indirme başka bir nedenle bitti.
    await chrome.storage.session.remove(PENDING + delta.id);
  }
}

async function placeDetermined(id, path) {
  const key = PENDING + id;
  // Beklemeden (await) önce işaretlenir; yoksa aynı anda gelen iki olay ikisi de buradan geçiyordu.
  if (inFlight.has(id)) return;
  inFlight.add(id);
  try {
    const pending = (await chrome.storage.session.get(key))[key];
    if (!pending) return;
    await chrome.storage.session.remove(key);
    const [download] = await chrome.downloads.search({ id });
    if (!download || download.state !== "in_progress") return;
    const chosen = Date.now() - pending.created >= PROMPT_THRESHOLD ? path : null;
    await takeOver(download, path, chosen);
  } finally {
    inFlight.delete(id);
  }
}

async function takeOver(download, path, chosenPath) {
  const url = download.finalUrl || download.url;
  const filename = path ? path.split(/[\\/]/).pop() : undefined;
  const request = await describe(url, { referrer: download.referrer, filename });
  request.fromBrowserDownload = true;
  if (download.mime) request.mime = download.mime;
  // Kullanıcının "Farklı kaydet" penceresinde seçtiği yer (tam yol): uygulama oraya indirir.
  if (chosenPath) request.savePath = chosenPath;
  const ok = await sendToApp([request], { timeout: TAKE_OVER_WAIT });
  if (!ok) {
    await succeeds(chrome.downloads.resume(download.id));
    return;
  }
  await succeeds(chrome.downloads.cancel(download.id));
  await succeeds(chrome.downloads.erase({ id: download.id }));
  flashBadge(true);
}

// Dosyayı sayfanın içinde (service worker ya da şifre çözme ile) üreten siteler: adres sunucudan yeniden
// istenince dosya değil sayfa geliyor. Bunların indirmeleri hiç devralınmaz, Chrome indirir.
const IN_PAGE_DOWNLOAD_HOSTS = ["web.whatsapp.com", "web.telegram.org", "mega.nz", "mega.io", "app.element.io"];

function downloadsInPage(download) {
  const host = (url) => { try { return new URL(url).hostname; } catch { return ""; } };
  return [download.finalUrl, download.url, download.referrer].some((url) =>
    IN_PAGE_DOWNLOAD_HOSTS.some((h) => host(url) === h || host(url).endsWith("." + h)));
}

function shouldTake(download) {
  return download.state === "in_progress"
    && !download.incognito // Gizli pencerede indirilenler uygulamanın listesine düşmesin.
    && isDownloadable(download.finalUrl || download.url)
    && !downloadsInPage(download);
}
