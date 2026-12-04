// Uygulaması olmayan kullanıcılar: eklentiyi doğrudan Chrome Web Mağazası'ndan kuranların bilgisayarında
// KD Download Manager uygulaması olmayabiliyor; eklenti uygulama olmadan hiçbir şey indiremez. Bu durumda
// açılır pencere ve sayfadaki İndir menüsü "uygulamayı kurun" der ve sistemin paketini sunar; eklenti ilk
// kurulduğunda uygulamaya ulaşılamazsa kurulum sayfası (welcome.html) bir kez açılır.
//
// Uygulamanın kurulu olup olmadığını eklenti doğrudan bilemiyor; uygulama bir kez cevap verdiyse (appSeen)
// kurulu sayılır ve yalnızca "uygulamayı açın" denir.
import { isAppRunning, t } from "./app.js";

export const SITE_URL = "https://kddownloadmanager.com";
export const RELEASES_URL = "https://github.com/kadirgl/KDDownloadManager/releases";
const API = "https://api.github.com/repos/kadirgl/KDDownloadManager/releases";
export const WELCOME_PAGE = "welcome.html";

// İndirme bağlantıları birkaç saat saklanır: açılır pencere her açılışta GitHub'a sormasın.
const DOWNLOADS_MAX_AGE = 6 * 60 * 60 * 1000;

// chrome.runtime.getPlatformInfo: os "mac" | "win" | "linux" | "cros" | "android" | "openbsd" | "fuchsia";
// arch "arm" | "arm64" | "x86-32" | "x86-64".
export async function platformInfo() {
  try {
    return await chrome.runtime.getPlatformInfo();
  } catch {
    return { os: "unknown", arch: "" };
  }
}

// Kullanıcının indirmesi gereken paket: "mac", "win-x64", "win-arm64"; uygulaması olmayan sistemlerde
// "unsupported". Mac uygulaması Apple Silicon istiyor; Intel Mac'te paket yine sunulur ama uyarı gösterilir.
// x64 Chrome'u ARM bir Windows'ta öykünmeyle çalışıyorsa x86-64 der; x64 paketi orada da çalışır.
export function systemFor({ os, arch } = {}) {
  if (os === "mac") return { id: "mac", intelMac: /^x86/.test(arch ?? "") };
  if (os === "win") return { id: /^arm/.test(arch ?? "") ? "win-arm64" : "win-x64", intelMac: false };
  return { id: "unsupported", intelMac: false };
}

// Sürümlerin paketleri; sitedeki (docs/index.html) kuralla aynı: her paket onu içeren en yeni sürümden.
// macOS'ta kurulum diski (.dmg), Windows'ta Setup.exe; eski sürümlerde zip.
const PATTERNS = {
  mac: [/^KDDownloadManager-\d[\d.]*\.dmg$/, /^KDDownloadManager-\d[\d.]*\.zip$/],
  "win-x64": [/^KDDownloadManager-Windows-x64-[\d.]+-Setup\.exe$/, /^KDDownloadManager-Windows-x64-[\d.]+\.zip$/],
  "win-arm64": [/^KDDownloadManager-Windows-arm64-[\d.]+-Setup\.exe$/, /^KDDownloadManager-Windows-arm64-[\d.]+\.zip$/],
};

export function findDownloads(releases) {
  const usable = (Array.isArray(releases) ? releases : []).filter((r) => r && !r.draft && !r.prerelease);
  const found = {};
  for (const [id, patterns] of Object.entries(PATTERNS)) {
    search: for (const release of usable) {
      for (const pattern of patterns) {
        const asset = release.assets?.find((a) => pattern.test(a.name));
        if (asset && /^https:\/\/github\.com\//.test(asset.browser_download_url ?? "")) {
          found[id] = { url: asset.browser_download_url, tag: release.tag_name, name: asset.name };
          break search;
        }
      }
    }
  }
  return found;
}

// Son sürümün paketleri: önce kayıtlı (taze) liste, yoksa GitHub'ın herkese açık API'si (kişisel veri
// gönderilmez). GitHub'ın listesi yeni sürümü bazen dakikalarca göstermiyor; "latest" de sorulur.
// Ulaşılamazsa eldeki eski liste, o da yoksa boş nesne (düğmeler sitenin indirme bölümüne gider).
export async function latestDownloads({ refresh = false } = {}) {
  const { appDownloads } = await chrome.storage.local.get("appDownloads");
  if (!refresh && appDownloads && Date.now() - appDownloads.at < DOWNLOADS_MAX_AGE) return appDownloads.found;
  const json = (url) => fetch(url, { signal: AbortSignal.timeout(8000) })
    .then((r) => (r.ok ? r.json() : null)).catch(() => null);
  const [list, latest] = await Promise.all([json(`${API}?per_page=10`), json(`${API}/latest`)]);
  const all = Array.isArray(list) ? [...list] : [];
  if (latest?.tag_name && !all.some((r) => r.tag_name === latest.tag_name)) all.unshift(latest);
  const found = findDownloads(all);
  if (Object.keys(found).length === 0) return appDownloads?.found ?? {};
  await chrome.storage.local.set({ appDownloads: { at: Date.now(), found } });
  return found;
}

// Sistemin indirme bağlantısı; paket bulunamadıysa sitenin indirme bölümü.
export function downloadFor(system, found = {}) {
  const asset = found[system.id];
  return asset ? { url: asset.url, tag: asset.tag, direct: true } : { url: `${SITE_URL}/#download`, tag: "", direct: false };
}

export function downloadLabel(system) {
  return { mac: t("installMac"), "win-x64": t("installWindows"), "win-arm64": t("installWindowsArm") }[system.id] ?? "";
}

// Uygulamanın durumu: "connected" (çalışıyor), "offline" (kurulu ama kapalı), "install" (hiç görülmedi,
// büyük ihtimalle kurulu değil) ya da "unsupported" (macOS ve Windows dışı sistem).
export function installState({ running, seen, system }) {
  if (running) return "connected";
  if (seen) return "offline";
  return system.id === "unsupported" ? "unsupported" : "install";
}

// Uygulama hiç cevap verdi mi. Uygulamayla gelen paketlenmemiş kopya her zaman uygulamayla birlikte kurulu.
export async function appSeen() {
  const { appSeen: seen } = await chrome.storage.local.get("appSeen");
  return seen === true || await isUnpacked();
}

async function isUnpacked() {
  try {
    return (await chrome.management.getSelf()).installType === "development";
  } catch {
    return false;
  }
}

// Açılır pencere ve sayfadaki menü için tek seferde: uygulamanın durumu ve sistemin bilgisi.
export async function appStatus(running) {
  const system = systemFor(await platformInfo());
  const state = installState({ running, seen: running || await appSeen(), system });
  return { state, system };
}

export function welcomeUrl() {
  return chrome.runtime.getURL(WELCOME_PAGE);
}

// Kurulum sayfasını açar (açılır penceredeki ya da sayfadaki "Uygulamayı kur" tıklanınca).
export function openWelcome() {
  return chrome.tabs.create({ url: welcomeUrl() });
}

// chrome.runtime.onInstalled: eklenti ilk kurulduğunda uygulamaya ulaşılamıyorsa kurulum sayfası bir kez açılır.
// Güncellemede ve yeniden yüklemede açılmaz; eklenti kaldırılıp yeniden kurulursa (depo silindiği için) yine
// bir kez açılır. Önceki sürümlerde uygulamaya ulaşmış eklentilerde vurgu rengi kayıtlı: onlar uygulamayı
// görmüş sayılır (bu sürüme güncellenince "uygulamayı kurun" demesin).
export async function handleInstalled(details) {
  const { accent, appSeen: seen } = await chrome.storage.local.get(["accent", "appSeen"]);
  if (!seen && accent) await chrome.storage.local.set({ appSeen: true });
  if (details?.reason !== "install") return false;
  if (await isAppRunning()) return false;
  if (await isUnpacked()) return false;
  const { welcomeShown } = await chrome.storage.local.get("welcomeShown");
  if (welcomeShown) return false;
  await chrome.storage.local.set({ welcomeShown: true });
  await openWelcome();
  return true;
}
