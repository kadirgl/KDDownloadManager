import {
  QUALITIES, VIDEO_HOSTS, accentColor, classifyStream, describe, fetchFormats, flashBadge, isAppRunning,
  isDownloadable, isVideoPage, resolveVideoTitle, sayHello, sendStream, sendToApp, streamSaveAs, t,
} from "./app.js";
import {
  MAX_PLAYLIST_BYTES, addStream, choicesForVideo, isProtectedManifest, mightBePlaylist, parsePlaylist, readPlaylist,
  streamChoices, streamInfo,
} from "./hls.js";
import { appStatus, handleInstalled, openWelcome } from "./install.js";
import { registerTakeover } from "./takeover.js";

const MENU_LINK = "kd-link";
const MENU_MEDIA = "kd-media";
// Kalite alt menüleri: "kd-page:1080", "kd-video-link:audio" gibi.
const MENU_PAGE = "kd-page";
const MENU_VIDEO_LINK = "kd-video-link";
const HELLO_ALARM = "kd-hello";

const VIDEO_PATTERNS = VIDEO_HOSTS.flatMap((host) => [`*://${host}/*`, `*://*.${host}/*`]);

chrome.runtime.onInstalled.addListener(async (details) => {
  // Varsayılan: Chrome indirmelerini ve magnet linklerini uygulamaya devret.
  const { intercept } = await chrome.storage.local.get("intercept");
  if (intercept === undefined) {
    await chrome.storage.local.set({ intercept: true });
  }
  await createMenus();
  startHeartbeat();
  // Mağazadan ilk kez kurulduysa ve uygulama yoksa kurulum sayfası (yalnızca bir kez).
  await handleInstalled(details);
});

chrome.runtime.onStartup.addListener(startHeartbeat);

// Uygulamanın Ayarlar ekranı eklentinin bağlı olduğunu bu sinyalden anlıyor.
function startHeartbeat() {
  chrome.alarms.create(HELLO_ALARM, { periodInMinutes: 1 });
  greet();
}

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === HELLO_ALARM) greet();
});

// Mac uykudan uyanınca Chrome dakikalık zamanlayıcıyı bazen bir daha hiç çalıştırmıyor: kaydı duruyor ama zamanı
// geçmişte kalıyor ve eklenti uygulamaya saatlerce "buradayım" demiyordu (uygulama eklentiyi bağlı değil sanıyor,
// tarayıcı çerezini bekleyen YouTube indirmesi de takılı kalıyordu). Arka plan her uyandığında (sayfa istekleri,
// sekme olayları) zamanlayıcı denetlenip gerekirse yeniden kurulur; tarayıcı kullanılırken sinyal de gönderilir.
export const HELLO_STALE_MS = 90 * 1000;
const ACTIVITY_HELLO_MS = 30 * 1000;

export async function ensureHeartbeat(now = Date.now()) {
  try {
    const alarm = await chrome.alarms.get(HELLO_ALARM);
    if (alarm && alarm.scheduledTime > now - HELLO_STALE_MS) return false;
    await chrome.alarms.clear(HELLO_ALARM);
    chrome.alarms.create(HELLO_ALARM, { periodInMinutes: 1 });
    return true;
  } catch {
    return false;
  }
}

async function greet() {
  await chrome.storage.session.set({ lastHello: Date.now() }).catch(() => {});
  await sayHello();
}

export async function helloOnActivity() {
  const { lastHello = 0 } = await chrome.storage.session.get("lastHello").catch(() => ({}));
  if (Date.now() - lastHello < ACTIVITY_HELLO_MS) return false;
  await ensureHeartbeat();
  await greet();
  return true;
}

ensureHeartbeat().then((repaired) => { if (repaired) greet(); });
chrome.tabs.onActivated?.addListener(() => { helloOnActivity(); });
chrome.windows?.onFocusChanged?.addListener((windowId) => {
  if (windowId !== chrome.windows.WINDOW_ID_NONE) helloOnActivity();
});

// Menüler sırayla kurulur: iki kurulum üst üste binerse (eklenti güncellenip kendini yeniden yüklerken
// olabiliyor) biri temizledikten sonra diğeri aynı kimlikleri oluşturuyor ve Chrome her madde için
// "duplicate id" hatası kaydediyordu.
let menusReady = Promise.resolve();

function createMenus() {
  menusReady = menusReady.then(buildMenus, buildMenus);
  return menusReady;
}

async function buildMenus() {
  // Eklenti yeniden yüklendiğinde menüler Chrome'da kalıyor; aynı kimlikle tekrar oluşturmamak için önce temizle.
  await chrome.contextMenus.removeAll();
  // Linklerde ve resimlerde. Resim bir linkin içindeyse (Google Görseller gibi) linkin götürdüğü sayfa
  // değil resmin kendisi indirilir.
  addMenu({
    id: MENU_LINK,
    title: t("menuDownloadLink"),
    contexts: ["link", "image"],
  });
  addMenu({
    id: MENU_MEDIA,
    title: t("menuDownloadMedia"),
    contexts: ["video", "audio"],
  });

  // Herhangi bir sayfadaki videoyu kalite seçerek indirme (yt-dlp ~1.800 siteyi tanıyor) ve video
  // sitelerindeki video linkleri (örn. küçük resimler).
  addMenu({
    id: MENU_PAGE,
    title: t("menuDownloadPageVideo"),
    contexts: ["page"],
    documentUrlPatterns: ["http://*/*", "https://*/*"],
  });
  addMenu({
    id: MENU_VIDEO_LINK,
    title: t("menuVideoLinkQuality"),
    contexts: ["link"],
    targetUrlPatterns: VIDEO_PATTERNS,
  });
  for (const quality of QUALITIES) {
    for (const parentId of [MENU_PAGE, MENU_VIDEO_LINK]) {
      addMenu({
        id: `${parentId}:${quality.id}`,
        parentId,
        title: quality.title,
        contexts: parentId === MENU_PAGE ? ["page"] : ["link"],
      });
    }
  }
}

// Madde zaten varsa (temizlikten sonra başka bir yerden oluşturulduysa) hata yerine günceller; böylece
// Chrome eklentinin Hatalar sayfasına "Unchecked runtime.lastError" yazmaz.
function addMenu(properties) {
  chrome.contextMenus.create(properties, () => {
    if (!chrome.runtime.lastError) return;
    const { id, ...rest } = properties;
    chrome.contextMenus.update(id, rest, () => void chrome.runtime.lastError);
  });
}

// Sağ tık menüsü
chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  const [menu, quality] = String(info.menuItemId).split(":");
  let url;
  switch (menu) {
    case MENU_LINK:
      if (info.mediaType === "image" && info.srcUrl) {
        flashBadge(await downloadImage(info.srcUrl, { pageUrl: info.pageUrl, pageTitle: tab?.title }));
        return;
      }
      url = info.linkUrl;
      break;
    case MENU_MEDIA: {
      // Doğrudan bir dosya oynatılıyorsa onu indir; oynatıcı blob: adresi kullanıyorsa (çoğu site) ya da
      // site yt-dlp'nin özel olarak tanıdığı bir siteyse sayfanın kendisini yt-dlp'ye gönder.
      if (isDownloadable(info.srcUrl) && !isVideoPage(info.pageUrl)) {
        const extension = info.srcUrl.match(/\.(mp4|webm|m4v|mov|mkv|mp3|m4a|ogg|wav)(\?|$)/i)?.[1] ?? "mp4";
        const title = await resolveVideoTitle({
          tabId: tab?.id, frameId: info.frameId ?? 0, tabTitle: tab?.title, pageUrl: info.pageUrl,
        });
        const saveAs = streamSaveAs({ kind: "file", extension }, title);
        flashBadge(await sendToApp([await describe(info.srcUrl, { referrer: info.pageUrl, saveAs })]));
        return;
      }
      flashBadge(await sendToApp([await describe(info.pageUrl, { referrer: info.pageUrl, video: true })]));
      return;
    }
    case MENU_PAGE:
      flashBadge(await sendToApp([await describe(info.pageUrl, { referrer: info.pageUrl, video: true, quality })]));
      return;
    case MENU_VIDEO_LINK:
      url = info.linkUrl;
      break;
    default:
      return;
  }
  if (!isDownloadable(url)) {
    flashBadge(false);
    return;
  }
  const ok = await sendToApp([await describe(url, { referrer: tab?.url, quality })]);
  flashBadge(ok);
});

// --- Resim indirme ------------------------------------------------------------------------------

const IMAGE_TYPES = {
  "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/gif": "gif", "image/avif": "avif",
  "image/svg+xml": "svg", "image/bmp": "bmp", "image/tiff": "tiff", "image/heic": "heic", "image/x-icon": "ico",
};

// Sağ tıklanan resmi indirir. Adresinde uzantı yoksa (örn. "images?q=…") türü sunucudan öğrenilir ve
// ad sayfanın başlığından verilir. data:/blob: resimleri uygulama açamadığı için Chrome indirir.
async function downloadImage(src, { pageUrl, pageTitle }) {
  if (!/^https?:/i.test(src)) {
    try {
      const extension = IMAGE_TYPES[src.match(/^data:([^;,]+)/i)?.[1]?.toLowerCase()] ?? "png";
      await chrome.downloads.download({ url: src, filename: `${imageBaseName(pageTitle)}.${extension}` });
      return true;
    } catch {
      return false;
    }
  }
  const request = await describe(src, { referrer: pageUrl });
  const fromPath = decodeURIComponent(new URL(src).pathname.split("/").pop() || "");
  if (!/\.(jpe?g|png|webp|gif|avif|svg|bmp|tiff?|heic|ico)$/i.test(fromPath)) {
    request.saveAs = `${imageBaseName(pageTitle)}.${await imageExtension(src)}`;
  }
  return sendToApp([request]);
}

function imageBaseName(pageTitle) {
  const title = (pageTitle || "").replace(/[\\/:*?"<>|]+/g, " ").replace(/\s+/g, " ").trim().slice(0, 60);
  return title || t("imageFallbackName");
}

async function imageExtension(src) {
  try {
    const response = await fetch(src, { method: "HEAD", signal: AbortSignal.timeout(3000) });
    const type = (response.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
    return IMAGE_TYPES[type] ?? "jpg";
  } catch {
    return "jpg";
  }
}

// Sayfadaki "İndir" butonları (YouTube ve diğer sitelerdeki videolar) ve açılır pencere: uygulama
// durumu, kalite listesi, yakalanan akışlar ve indirme. İçerik betikleri sayfanın kökeninde çalıştığı
// için uygulamaya istekleri arka plan yapıyor.
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  const isPage = (url) => /^https?:/i.test(url ?? "");
  // İsteği gönderen çerçeve; gömülü oynatıcının videosu için buton üst sayfada olduğundan üst sayfa videonun
  // çerçevesini belirteciyle (`frame`) bildirir.
  const frame = () => frameVideo(sender.tab?.id, message.frame) ?? { frameId: sender.frameId ?? 0, url: sender.url };
  const handlers = {
    // state: "connected", "offline" (kurulu ama kapalı), "install" (uygulama yok) ya da "unsupported" (macOS ve
    // Windows dışı sistem); sayfadaki menü buna göre "açın" ya da "kurun" der.
    "video-status": async () => {
      const running = await isAppRunning();
      const { state } = await appStatus(running);
      return { running, state, accent: await accentColor() };
    },
    // Sayfadaki menüde "Uygulamayı kur" tıklandı: kurulum sayfası yeni sekmede (içerik betikleri eklenti
    // sayfasını kendileri açamıyor).
    "open-setup": async () => {
      await openWelcome();
      return true;
    },
    // yt-dlp bu sayfada video bulabiliyor mu; bulamazsa null.
    "video-formats": async () => (isPage(message.url) ? fetchFormats(message.url) : null),
    "video-download": async () => {
      if (!isPage(message.url)) return false;
      const ok = await sendToApp([await describe(message.url, {
        referrer: sender.tab?.url ?? message.url, quality: message.quality, video: true,
      })]);
      flashBadge(ok);
      return ok;
    },
    // Bu sekmede yakalanan videolar, menüde gösterilecek biçimde: ana listeler kaliteleri ve ses parçalarıyla,
    // alt listeler (tek kalite, yalnızca ses, altyazı) olmadan (açılır pencere sekme kimliğini kendisi gönderiyor).
    // Sayfadaki buton oynatılan videonun doğrudan adresini (`direct`) ve kimliğini (`video`: kapak resmi ve
    // adresleri, süresi) gönderir; sekmede biriken akışlardan yalnızca o videonunkiler döner.
    "streams": async () => {
      await readCandidates(message.tabId ?? sender.tab?.id);
      const streams = await tabStreams(message.tabId ?? sender.tab?.id);
      const direct = directInfo(message.direct, frame().url);
      if (direct && !streams.some((s) => s.url === direct.url)) streams.push(direct);
      return choicesForVideo(streamChoices(streams), message.video ?? null);
    },
    // Açılır pencere açıldı: sekmenin türü belirsiz yanıtları okunur (sayfadan gelirse yalnızca kendi sekmesi).
    "read-candidates": async () => {
      await readCandidates(sender.tab ? sender.tab.id : message.tabId);
      return true;
    },
    // Videonun adı: oynatıcının çerçevesinin bilgileri (`meta`), üst sayfanınkiler ve sekmenin başlığı.
    "page-title": async () => resolveVideoTitle({
      tabId: message.tabId ?? sender.tab?.id, frameId: message.tabId ? 0 : frame().frameId,
      meta: message.meta ?? null, tabTitle: message.tabTitle ?? sender.tab?.title, pageUrl: sender.tab?.url ?? message.pageUrl,
    }),
    // Gömülü oynatıcıdaki fare videonun üzerinde: çerçeve kendini bir belirteçle kaydeder (videos.js).
    "frame-hover": async () => rememberFrameVideo(sender, message.token),
    // Üst sayfadaki buton tıklandı: videonun bilgileri (kimliği, doğrudan adresi, sayfa bilgileri) çerçevesinden.
    "frame-video": async () => {
      const found = frameVideo(sender.tab?.id, message.frame);
      if (!found) return null;
      try {
        return await chrome.tabs.sendMessage(sender.tab.id, { type: "kd-frame-video", token: message.frame },
          { frameId: found.frameId }) ?? null;
      } catch {
        return null;
      }
    },
    "stream-download": async () => {
      const { frameId, url: frameUrl } = frame();
      const title = message.title ?? await resolveVideoTitle({
        tabId: sender.tab?.id, frameId, meta: message.meta ?? null,
        tabTitle: sender.tab?.title ?? message.pageTitle, pageUrl: sender.tab?.url ?? message.pageUrl,
      });
      // Akış yakalanırken tarayıcının gönderdiği Referer/Origin kayıtlı akıştan alınır (sayfadan gelen mesaja
      // güvenilmez); yoksa gömülü oynatıcının (iframe) adresi referrer olur, sunucular genelde onu bekliyor.
      const stored = (await tabStreams(sender.tab?.id)).find((s) => s.url === message.stream?.url);
      const stream = stored ? streamInfo(stored) : directInfo(message.stream, frameUrl);
      if (!stream) return false;
      const ok = await sendStream(stream, {
        pageUrl: frameUrl ?? sender.tab?.url ?? message.pageUrl,
        title,
        quality: message.quality,
        height: message.height,
        audio: message.audio,
      });
      flashBadge(ok);
      return ok;
    },
  };
  const handler = handlers[message?.type];
  if (!handler) return false;
  handler().then(sendResponse, () => sendResponse(null));
  return true; // Cevap asenkron.
});

// Oynatıcının doğrudan oynattığı (yakalanmamış) adres: yalnızca http(s), bilinen türler.
function directInfo(stream, documentUrl) {
  if (!stream?.url || !/^https?:/i.test(stream.url) || !["hls", "dash", "file"].includes(stream.kind)) return null;
  const info = { kind: stream.kind, url: stream.url };
  if (stream.kind === "file") info.extension = /^[a-z0-9]{2,4}$/i.test(stream.extension ?? "") ? stream.extension : "mp4";
  if (/^https?:/i.test(documentUrl ?? "")) info.documentUrl = documentUrl;
  return info;
}

// --- Gömülü oynatıcılar (iframe) -----------------------------------------------------------------
// Başka bir siteden gömülen oynatıcının videosunun butonu ve menüsü üst sayfada açılır (iframe'in içinde
// kesilmesin). Çerçeve fare videonun üzerindeyken kendini bir belirteçle kaydeder; üst sayfa bu belirteçle
// videonun bilgilerini çerçeveden ister, indirmede referrer olarak da çerçevenin adresi kullanılır. Hizmet
// çalışanı yeniden başlarsa kayıt kaybolur; çerçeve her yeni üzerine gelişte yeniden kaydeder.
const frameVideos = new Map();
const frameKey = (tabId, token) => `${tabId}:${token}`;

function rememberFrameVideo(sender, token) {
  if (!sender.tab || !sender.frameId || typeof token !== "string" || !/^[\w-]{8,64}$/.test(token)) return false;
  frameVideos.delete(frameKey(sender.tab.id, token));
  frameVideos.set(frameKey(sender.tab.id, token), { frameId: sender.frameId, url: sender.url });
  if (frameVideos.size > 200) frameVideos.delete(frameVideos.keys().next().value);
  return true;
}

function frameVideo(tabId, token) {
  if (tabId === undefined || typeof token !== "string") return null;
  return frameVideos.get(frameKey(tabId, token)) ?? null;
}

// İçerik betiğinden gelen magnet tıklamaları; cevap false ise sayfa linki normal şekilde açar.
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (message?.type !== "magnet") return false;
  (async () => {
    const { intercept } = await chrome.storage.local.get("intercept");
    if (intercept === false || sender.tab?.incognito || !isDownloadable(message.url)) {
      sendResponse(false);
      return;
    }
    const ok = await sendToApp([{ url: message.url, referrer: message.referrer }]);
    if (ok) flashBadge(true);
    sendResponse(ok);
  })();
  return true; // Cevap asenkron.
});

// Chrome'un başlattığı indirmeleri uygulamaya devretme (takeover.js).
registerTakeover();

// --- Sayfalarda oynatılan video akışlarını yakalama ---------------------------------------------
// yt-dlp'nin tanımadığı sitelerde video, sayfanın açtığı HLS/DASH listesi ya da doğrudan dosya olarak
// gelir; bunlar ağ trafiğinden yakalanıp sekme başına (en fazla 15) saklanır. Araç çubuğu ikonunda o
// sekmede bulunan video sayısı görünür.
//
// HLS listeleri içeriğinden ("#EXTM3U") tanınır: siteler onları ".txt" ya da uzantısız da sunuyor. Liste
// okunur; ana listeyse kaliteleri ve ses parçaları saklanır, onun alt listeleri (tek kalite, yalnızca ses,
// altyazı) ayrı video olarak saklanmaz.

const STREAM_LIMIT = 15;
const streamKey = (tabId) => `streams:${tabId}`;

async function tabStreams(tabId) {
  if (tabId === undefined || tabId < 0) return [];
  const stored = await chrome.storage.session.get(streamKey(tabId));
  return stored[streamKey(tabId)] ?? [];
}

// Oynatıcı ana listeyi ve kalite listelerini aynı anda ister; okuyup yazma sıraya alınmazsa biri kaybolur.
let streamQueue = Promise.resolve();

function rememberStream(tabId, stream) {
  streamQueue = streamQueue.then(() => saveStream(tabId, stream)).catch(() => {});
}

async function saveStream(tabId, stream) {
  const updated = addStream(await tabStreams(tabId), stream, STREAM_LIMIT);
  if (!updated) return;
  await chrome.storage.session.set({ [streamKey(tabId)]: updated });
  await showStreamCount(tabId, updated.length);
}

// Okunan liste adresleri (sekme + adres): canlı yayınlarda oynatıcı aynı listeyi birkaç saniyede bir yeniden
// istiyor; her seferinde yeniden okunmasın.
const inspected = new Set();

// İsteği yapan çerçevede video ya da ses öğesi var mı. Çerçevede betiğimiz yoksa (eklenti güncellendi, sayfa
// yenilenmedi) yok sayılır.
async function frameHasMedia(details) {
  try {
    const answer = await chrome.tabs.sendMessage(details.tabId, { type: "kd-has-media" }, { frameId: details.frameId ?? 0 });
    return answer === true;
  } catch {
    return false;
  }
}

// --- Türü belirsiz yanıtlar: yalnızca kullanıcı isteyince okunur -----------------------------------
// Uzantısız, text/plain ya da resim/betik kılığındaki küçük bir yanıt bir HLS listesi olabilir, ama çoğu zaman sitenin
// kendi API isteğidir. Eklenti bunları sayfa açıkken kendiliğinden yeniden istediğinde siteler bozuluyordu: Gemini'nin
// canlı bağlantısı kopuyor ("Bir hata oluştu"), WhatsApp'ın ve Facebook'un oturum sayaçlı istekleri tekrarlanıyordu.
// Artık yalnızca "aday" olarak not edilir (adres ve tarayıcının gönderdiği başlıklar; ağa istek yok). Kullanıcı bir
// videonun İndir menüsünü ya da eklenti penceresini açınca, videosu olan çerçevelerin adayları okunur.
const MAX_CANDIDATES = 40;
const READ_CANDIDATES = 12;
const candidateKey = (tabId) => `candidates:${tabId}`;

async function tabCandidates(tabId) {
  if (tabId === undefined || tabId < 0) return [];
  const stored = await chrome.storage.session.get(candidateKey(tabId));
  return stored[candidateKey(tabId)] ?? [];
}

function rememberCandidate(details, request) {
  const candidate = { url: details.url, frameId: details.frameId ?? 0, request, time: Date.now() };
  streamQueue = streamQueue.then(async () => {
    const list = (await tabCandidates(details.tabId)).filter((c) => c.url !== candidate.url);
    list.push(candidate);
    await chrome.storage.session.set({ [candidateKey(details.tabId)]: list.slice(-MAX_CANDIDATES) });
  }).catch(() => {});
}

// Menü ya da açılır pencere açıldı: bu sekmenin adayları (en yenileri) okunur, liste olanlar akışlara katılır.
async function readCandidates(tabId) {
  if (tabId === undefined || tabId < 0) return;
  const candidates = await tabCandidates(tabId);
  if (!candidates.length) return;
  await chrome.storage.session.remove(candidateKey(tabId));
  const recent = candidates.slice(-READ_CANDIDATES);
  const media = new Map();
  for (const frameId of new Set(recent.map((c) => c.frameId))) {
    media.set(frameId, await frameHasMedia({ tabId, frameId }));
  }
  await Promise.all(recent.filter((c) => media.get(c.frameId))
    .map((c) => inspectStream({ tabId, frameId: c.frameId, url: c.url }, null, c.request, { cookieless: true })));
  await streamQueue;
}

// Testler için (gerçek eklentiyle uçtan uca): bir sekmenin adaylarını okutup akışlarını verir.
globalThis.kdReadCandidates = async (tabId) => {
  await readCandidates(tabId);
  return tabStreams(tabId);
};

// Liste olabilecek bir yanıtın içeriği okunur. Önce eklentinin kendisi ister; sunucu reddederse (referrer ya
// da çerez bekleyen sunucular) videonun oynadığı çerçeve, oynatıcının yaptığı gibi ister.
// `cookieless`: türü belirsiz aday (kullanıcı menüyü açınca okunuyor). Çerezsiz istenir; sitenin kendi API isteğiyse
// bile oturumuna dokunmaz (oynatıcılar listeyi zaten çoğunlukla çerezsiz alıyor).
async function inspectStream(details, stream, request, { cookieless = false } = {}) {
  const key = `${details.tabId} ${details.url}`;
  if (inspected.has(key)) return;
  if (inspected.size > 2000) inspected.clear();
  inspected.add(key);
  const text = await playlistText(details.url, cookieless) ?? await framePlaylistText(details, cookieless);
  const playlist = text ? parsePlaylist(text, details.url) : null;
  if (!playlist) {
    // Okunamayan .m3u8 yine de listelenir (eskisi gibi); türü belli olmayan yanıt ise video değildi.
    if (stream) rememberStream(details.tabId, { ...stream, ...request, url: details.url, time: Date.now() });
    return;
  }
  // Yalnızca altyazı parçaları olan liste video değil: ana listesi (kılıklı adıyla) henüz yakalanmamış bir videonun
  // altyazısı. Video olarak sunulursa kullanıcı videoyu değil altyazıyı indiriyordu; ana liste gelince altyazı zaten
  // onun parçası olarak iner.
  if (playlist.type === "media" && playlist.subtitles) return;
  const kept = playlist.type === "master" ? playlist : { type: "media", duration: playlist.duration };
  const found = { kind: "hls", ...request, url: details.url, time: Date.now(), playlist: kept };
  rememberStream(details.tabId, playlist.drm ? { ...found, drm: true } : found);
}

// DASH manifestosu: DRM'li mi diye içeriğine bakılır (bir kez).
async function inspectManifest(details, stream, request) {
  const key = `${details.tabId} ${details.url}`;
  if (inspected.has(key)) return;
  if (inspected.size > 2000) inspected.clear();
  inspected.add(key);
  let drm = false;
  try {
    const response = await fetch(details.url, { credentials: "include", signal: AbortSignal.timeout(5000) });
    if (response.ok && !(Number(response.headers.get("content-length")) > MAX_PLAYLIST_BYTES)) {
      drm = isProtectedManifest(await response.text());
    }
  } catch {
    drm = false; // Okunamadı; yine de listelenir.
  }
  const found = { ...stream, ...request, url: details.url, time: Date.now() };
  rememberStream(details.tabId, drm ? { ...found, drm: true } : found);
}

// Tarayıcının akışı isterken gönderdiği Referer ve Origin (istek kimliğine göre, yanıt gelene kadar). Sunucular
// videoyu çoğu zaman yalnızca oynatıcıdan gelmiş gibi görünen isteklere veriyor; uygulama aynılarını gönderir.
// Referer ve Origin Chrome'da yalnızca "extraHeaders" ile görünüyor.
const sentHeaders = new Map();

function requestInfo(details) {
  const sent = sentHeaders.get(details.requestId);
  sentHeaders.delete(details.requestId);
  const info = {};
  if (sent?.referer) info.referer = sent.referer;
  if (sent?.origin) info.origin = sent.origin;
  if (sent) info.captured = true;
  // İsteği yapan belge: gömülü oynatıcıda (iframe) oynatıcının sayfası.
  if (/^https?:/i.test(details.documentUrl ?? "")) info.documentUrl = details.documentUrl;
  return info;
}

async function playlistText(url, cookieless = false) {
  try {
    return await readPlaylist(url, cookieless ? { init: { credentials: "omit" } } : {});
  } catch {
    return null;
  }
}

async function framePlaylistText(details, cookieless = false) {
  try {
    const text = await chrome.tabs.sendMessage(details.tabId, { type: "kd-playlist", url: details.url, cookieless },
      { frameId: details.frameId ?? 0 });
    return typeof text === "string" ? text : null;
  } catch {
    return null;
  }
}

// Sekme bu arada kapanmış olabilir; arka planda önceden yüklenen (prerender) sayfaların sekmesi de henüz
// yoktur. Chrome ikisinde de "No tab with id" ile reddeder; bu hata eklentinin Hatalar sayfasına düşmesin.
async function showStreamCount(tabId, count) {
  const color = await accentColor();
  await chrome.action.setBadgeBackgroundColor({ tabId, color }).catch(() => {});
  await chrome.action.setBadgeText({ tabId, text: count ? String(count) : "" }).catch(() => {});
}

async function forgetStreams(tabId) {
  for (const key of inspected) if (key.startsWith(`${tabId} `)) inspected.delete(key);
  await chrome.storage.session.remove([streamKey(tabId), candidateKey(tabId)]);
  chrome.action.setBadgeText({ tabId, text: "" }).catch(() => {});
}

// Önceden yüklenen sayfa açılınca Chrome onu yeni kimlikli bir sekmeyle değiştirir; o sırada yakalanan
// akışlar yeni sekmeye taşınır.
async function moveStreams(addedTabId, removedTabId) {
  const [streams, candidates] = [await tabStreams(removedTabId), await tabCandidates(removedTabId)];
  await chrome.storage.session.remove([streamKey(removedTabId), candidateKey(removedTabId)]);
  if (candidates.length) await chrome.storage.session.set({ [candidateKey(addedTabId)]: candidates });
  if (!streams.length) return;
  await chrome.storage.session.set({ [streamKey(addedTabId)]: streams });
  await showStreamCount(addedTabId, streams.length);
}

const STREAM_FILTER = { urls: ["http://*/*", "https://*/*"], types: ["media", "xmlhttprequest", "other"] };

// Sayfanın service worker'ının yaptığı istekler (bazı oynatıcılar akışı onun üzerinden alıyor) bir sekmeye bağlı
// gelmiyor (tabId -1). İsteği başlatan köken (initiator) tek bir açık sekmenin kökeniyse akış o sekmeye yazılır.
const fromWorker = (details) => details.tabId < 0 && /^https?:\/\//.test(details.initiator ?? "");

async function tabForInitiator(initiator) {
  try {
    const tabs = (await chrome.tabs.query({})).filter((tab) => {
      try {
        return new URL(tab.url).origin === initiator;
      } catch {
        return false;
      }
    });
    return tabs.length === 1 ? tabs[0].id : -1;
  } catch {
    return -1;
  }
}

chrome.webRequest.onSendHeaders.addListener(
  (details) => {
    if (details.tabId < 0 && !fromWorker(details)) return;
    const header = (name) => details.requestHeaders?.find((h) => h.name.toLowerCase() === name)?.value ?? "";
    sentHeaders.set(details.requestId, { referer: header("referer"), origin: header("origin") });
    // Yanıtı hiç gelmeyen (iptal edilen) isteklerin kayıtları birikmesin.
    if (sentHeaders.size > 500) sentHeaders.delete(sentHeaders.keys().next().value);
  },
  STREAM_FILTER,
  ["requestHeaders", "extraHeaders"],
);

chrome.webRequest.onHeadersReceived.addListener(
  (details) => {
    // Oynatıcılar listeyi ve videoyu GET ile ister. POST'un (Gemini'nin cevap akışı, kayıt istekleri) yanıtı GET'le
    // yeniden istenemez; istenirse de sitenin API'sine boş yere ikinci bir istek gider.
    if ((details.tabId < 0 && !fromWorker(details)) || details.statusCode >= 400 || details.method !== "GET") {
      sentHeaders.delete(details.requestId);
      return;
    }
    const stream = classifyStream(details.url, details.responseHeaders);
    const maybe = !stream && mightBePlaylist(details.url, details.responseHeaders, details.type);
    // Yönlendirmede istek aynı kimlikle sürüyor; başlıklar asıl yanıta kalsın.
    const request = details.statusCode >= 300 && details.statusCode < 400 ? {} : stream || maybe ? requestInfo(details) : null;
    if (!request) {
      sentHeaders.delete(details.requestId);
      return;
    }
    const handle = (found) => {
      if (stream?.kind === "hls") {
        inspectStream(found, stream, request);
      } else if (maybe) {
        rememberCandidate(found, request);
      } else if (stream?.kind === "dash") {
        inspectManifest(found, stream, request);
      } else if (stream) {
        rememberStream(found.tabId, { ...stream, ...request, url: found.url, time: Date.now() });
      }
    };
    if (details.tabId >= 0) {
      handle(details);
    } else {
      // Service worker'ın isteği: çerçevesi bilinmiyor, liste eklentinin kendisince okunur.
      tabForInitiator(details.initiator).then((tabId) => {
        if (tabId >= 0) handle({ ...details, tabId, frameId: 0 });
      });
    }
  },
  STREAM_FILTER,
  ["responseHeaders"],
);

// Sayfa değişince (tek sayfalık uygulamalarda adres değişince de) eski sayfanın akışları silinir.
chrome.tabs.onUpdated.addListener((tabId, change) => {
  if (change.url) forgetStreams(tabId);
  if (change.status === "complete") helloOnActivity();
});
chrome.tabs.onRemoved.addListener((tabId) => forgetStreams(tabId));
chrome.tabs.onReplaced.addListener((addedTabId, removedTabId) => {
  streamQueue = streamQueue.then(() => moveStreams(addedTabId, removedTabId)).catch(() => {});
});
