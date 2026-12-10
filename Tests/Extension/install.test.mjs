// Uygulaması olmayan kullanıcılar (ChromeExtension/install.js ve background.js): eklenti mağazadan kurulup
// uygulamaya ulaşılamazsa kurulum sayfası bir kez açılır; açılır pencere ve sayfadaki menü "uygulamayı kurun"
// der ve sistemin paketini sunar. Arka plan betiğinin tamamı sahte bir chrome nesnesiyle yükleniyor; uygulamanın
// gerçek portuna ve GitHub'a istek gitmiyor (fetch sahte).
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "ChromeExtension");
const messages = JSON.parse(readFileSync(join(root, "_locales/en/messages.json"), "utf8"));
const manifest = JSON.parse(readFileSync(join(root, "manifest.json"), "utf8"));

// --- Sahte Chrome -----------------------------------------------------------------------------------------------
let local; // chrome.storage.local
let session = {}; // chrome.storage.session
const alarms = {}; // chrome.alarms
let hellos = 0; // uygulamaya giden "buradayım" sinyalleri
let opened; // chrome.tabs.create ile açılan adresler
let appRunning;
let platform;
let installType;
let githubCalls;
let githubUp;

const listeners = {};
function event(name) {
  return { addListener: (fn) => { (listeners[name] ??= []).push(fn); } };
}

function pick(store, keys) {
  if (keys === undefined || keys === null) return { ...store };
  const list = typeof keys === "string" ? [keys] : Array.isArray(keys) ? keys : Object.keys(keys);
  return Object.fromEntries(list.filter((key) => key in store).map((key) => [key, store[key]]));
}

globalThis.chrome = {
  i18n: { getMessage: (key) => messages[key]?.message ?? "", getUILanguage: () => "en" },
  runtime: {
    id: "test",
    getManifest: () => manifest,
    getURL: (path) => `chrome-extension://test/${path}`,
    getPlatformInfo: async () => ({ ...platform }),
    reload() {},
    onInstalled: event("onInstalled"),
    onStartup: event("onStartup"),
    onMessage: event("onMessage"),
  },
  management: { getSelf: async () => ({ installType }) },
  storage: {
    local: {
      get: async (keys) => pick(local, keys),
      set: async (values) => { Object.assign(local, values); },
    },
    session: {
      get: async (keys) => pick(session, keys),
      set: async (values) => { Object.assign(session, values); },
      remove: async (keys) => { for (const key of [keys].flat()) delete session[key]; },
    },
    onChanged: event("storage.onChanged"),
  },
  tabs: {
    create: async ({ url }) => { opened.push(url); return { id: opened.length }; },
    sendMessage: async () => null,
    onUpdated: event("tabs.onUpdated"),
    onActivated: event("tabs.onActivated"),
    onRemoved: event("tabs.onRemoved"),
    onReplaced: event("tabs.onReplaced"),
  },
  contextMenus: { removeAll: async () => {}, create: (props, callback) => callback?.(), update() {}, onClicked: event("contextMenus.onClicked") },
  alarms: {
    create(name, info) { alarms[name] = { name, scheduledTime: Date.now() + info.periodInMinutes * 60000, ...info }; },
    get: async (name) => alarms[name],
    clear: async (name) => delete alarms[name],
    onAlarm: event("alarms.onAlarm"),
  },
  windows: { WINDOW_ID_NONE: -1, onFocusChanged: event("windows.onFocusChanged") },
  action: { setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {} },
  cookies: { getAll: async () => [] },
  downloads: { onCreated: event("downloads.onCreated"), onChanged: event("downloads.onChanged") },
  webRequest: { onSendHeaders: event("webRequest.onSendHeaders"), onHeadersReceived: event("webRequest.onHeadersReceived") },
};

const asset = (name) => ({ name, browser_download_url: `https://github.com/kadirgl/KDDownloadManager/releases/download/v/${name}` });
// 1.10.4 yalnızca macOS için çıkmış: Windows paketleri bir önceki sürümden gelmeli.
const RELEASES = [
  { tag_name: "v1.11.0-beta", prerelease: true, assets: [asset("KDDownloadManager-1.11.0.dmg")] },
  { tag_name: "v1.10.4", assets: [asset("KDDownloadManager-1.10.4.dmg"), asset("KDDownloadManager-1.10.4.zip")] },
  {
    tag_name: "v1.10.3",
    assets: [
      asset("KDDownloadManager-1.10.3.dmg"),
      asset("KDDownloadManager-Windows-x64-1.10.3-Setup.exe"), asset("KDDownloadManager-Windows-x64-1.10.3.zip"),
      asset("KDDownloadManager-Windows-arm64-1.10.3-Setup.exe"), asset("KDDownloadManager-Windows-arm64-1.10.3.zip"),
    ],
  },
];

globalThis.fetch = async (url) => {
  const address = String(url);
  if (address.startsWith("http://127.0.0.1:47615/")) {
    if (address.endsWith("/hello")) hellos++;
    if (!appRunning) throw new TypeError("Failed to fetch");
    return { ok: true, json: async () => ({ accent: "#F08A2E" }) };
  }
  if (address.startsWith("https://api.github.com/")) {
    githubCalls++;
    if (!githubUp) throw new TypeError("Failed to fetch");
    const body = address.endsWith("/latest") ? RELEASES[1] : RELEASES;
    return { ok: true, json: async () => structuredClone(body) };
  }
  throw new Error(`beklenmeyen istek: ${address}`);
};

const background = await import(pathToFileURL(join(root, "background.js")).href);
const install = await import(pathToFileURL(join(root, "install.js")).href);

beforeEach(() => {
  local = {};
  session = {};
  hellos = 0;
  opened = [];
  appRunning = false;
  platform = { os: "mac", arch: "arm" };
  installType = "normal";
  githubCalls = 0;
  githubUp = true;
});

// Arka planın onInstalled dinleyicilerini çalıştırır (Chrome'un yaptığı gibi).
async function fireInstalled(reason) {
  for (const listener of listeners.onInstalled) await listener({ reason });
}

// Arka plana içerik betiğinden gelmiş gibi bir mesaj gönderir; cevabı döndürür.
function ask(message) {
  return new Promise((resolve) => {
    for (const listener of listeners.onMessage) {
      if (listener(message, { tab: { id: 1, url: "https://example.com/" } }, resolve) === true) return;
    }
    resolve(undefined);
  });
}

const WELCOME = "chrome-extension://test/welcome.html";

test("mağazadan ilk kurulum, uygulama yok: kurulum sayfası bir kez açılır", async () => {
  await fireInstalled("install");
  assert.deepEqual(opened, [WELCOME]);
  assert.equal(local.welcomeShown, true);
  assert.equal(local.intercept, true, "varsayılan ayarlar yine yazılıyor");

  // Chrome olayı tekrar gönderse de, eklenti güncellense ya da yeniden yüklense de yeni sekme açılmaz.
  await fireInstalled("install");
  await fireInstalled("update");
  await fireInstalled("chrome_update");
  assert.deepEqual(opened, [WELCOME]);
});

test("ilk kurulum, uygulama çalışıyor: sekme açılmaz, uygulama görüldü sayılır", async () => {
  appRunning = true;
  await fireInstalled("install");
  assert.deepEqual(opened, []);
  assert.equal(local.appSeen, true);
  assert.equal(local.welcomeShown, undefined, "sonra uygulama kaldırılırsa sayfa bir kez açılabilir");
});

test("uygulamayla gelen paketlenmemiş kopya ve güncellemeler kurulum sayfası açmaz", async () => {
  installType = "development";
  await fireInstalled("install");
  assert.deepEqual(opened, []);
  installType = "normal";
  await fireInstalled("update");
  assert.deepEqual(opened, []);
});

test("önceki sürümde uygulamaya ulaşmış eklenti güncellenince 'kurun' değil 'açın' der", async () => {
  local.accent = "#F08A2E"; // Yalnızca uygulama cevap verdiyse kayıtlı.
  await fireInstalled("update");
  assert.equal(local.appSeen, true);
  assert.equal((await ask({ type: "video-status" })).state, "offline");
});

test("sayfadaki menü: uygulama yokken durum 'install', kurulum sayfası yalnızca tıklanınca açılır", async () => {
  const status = await ask({ type: "video-status" });
  assert.equal(status.running, false);
  assert.equal(status.state, "install");
  assert.deepEqual(opened, [], "durum sormak sekme açmıyor");
  assert.equal(await ask({ type: "open-setup" }), true);
  assert.deepEqual(opened, [WELCOME]);

  appRunning = true;
  assert.deepEqual(await ask({ type: "video-status" }), { running: true, state: "connected", accent: "#F08A2E" });
  appRunning = false;
  assert.equal((await ask({ type: "video-status" })).state, "offline", "bir kez görülen uygulama kurulu sayılır");
});

test("açılır pencere: uygulama kapalıyken sistemin paketi", async () => {
  const mac = await install.appStatus(false);
  assert.equal(mac.state, "install");
  assert.equal(mac.system.id, "mac");
  const found = await install.latestDownloads();
  assert.deepEqual(install.downloadFor(mac.system, found),
    { url: RELEASES[1].assets[0].browser_download_url, tag: "v1.10.4", direct: true });
  assert.equal(install.downloadLabel(mac.system), "Download for macOS");

  platform = { os: "win", arch: "arm64" };
  const arm = await install.appStatus(false);
  assert.equal(arm.system.id, "win-arm64");
  assert.match(install.downloadFor(arm.system, found).url, /Windows-arm64-1\.10\.3-Setup\.exe$/);
  assert.equal(install.downloadLabel(arm.system), "Download for Windows (ARM64)");

  platform = { os: "win", arch: "x86-64" };
  assert.match(install.downloadFor((await install.appStatus(false)).system, found).url, /Windows-x64-1\.10\.3-Setup\.exe$/);
});

test("macOS ve Windows dışı sistemler: indirme yok, 'yalnızca macOS ve Windows'", async () => {
  for (const os of ["linux", "cros", "android", "openbsd"]) {
    platform = { os, arch: "x86-64" };
    assert.equal((await install.appStatus(false)).state, "unsupported", os);
    assert.equal(install.downloadLabel(install.systemFor(platform)), "");
  }
  assert.equal((await install.appStatus(true)).state, "connected");
  await fireInstalled("install");
  assert.deepEqual(opened, [WELCOME], "kurulum sayfası yine bir kez açılıp durumu anlatır");
});

test("Intel Mac'e uyarı; durum tablosu", () => {
  assert.deepEqual(install.systemFor({ os: "mac", arch: "x86-64" }), { id: "mac", intelMac: true });
  assert.deepEqual(install.systemFor({ os: "mac", arch: "arm64" }), { id: "mac", intelMac: false });
  assert.deepEqual(install.systemFor({ os: "win", arch: "arm" }), { id: "win-arm64", intelMac: false });
  assert.deepEqual(install.systemFor({}), { id: "unsupported", intelMac: false });
  const mac = { id: "mac" };
  assert.equal(install.installState({ running: true, seen: false, system: mac }), "connected");
  assert.equal(install.installState({ running: false, seen: true, system: mac }), "offline");
  assert.equal(install.installState({ running: false, seen: false, system: mac }), "install");
  assert.equal(install.installState({ running: false, seen: false, system: { id: "unsupported" } }), "unsupported");
});

test("paket listesi saklanır; GitHub'a ulaşılamazsa site", async () => {
  await install.latestDownloads();
  await install.latestDownloads();
  assert.equal(githubCalls, 2, "liste ve 'latest' bir kez soruldu, ikinci açılış kayıttan");

  local = {};
  githubUp = false;
  const found = await install.latestDownloads();
  assert.deepEqual(found, {});
  assert.deepEqual(install.downloadFor({ id: "mac" }, found), { url: "https://kddownloadmanager.com/#download", tag: "", direct: false });
});

test("paketler yalnızca GitHub'dan; taslak ve ön sürümler atlanır", () => {
  const found = install.findDownloads([
    { tag_name: "v2", draft: true, assets: [asset("KDDownloadManager-2.0.0.dmg")] },
    { tag_name: "v1.9.3", assets: [asset("KDDownloadManager-Windows-x64-1.9.3.zip"), asset("KDDownloadManager-1.9.3.zip")] },
    { tag_name: "kötü", assets: [{ name: "KDDownloadManager-1.0.0.dmg", browser_download_url: "https://evil.example/x.dmg" }] },
  ]);
  assert.equal(found.mac.tag, "v1.9.3", "dmg yoksa zip");
  assert.equal(found["win-x64"].name, "KDDownloadManager-Windows-x64-1.9.3.zip");
  assert.equal(found["win-arm64"], undefined);
  assert.deepEqual(install.findDownloads(null), {});
});

// Mac uykudan uyanınca Chrome zamanlayıcıyı bazen bir daha çalıştırmıyor (kaydın zamanı geçmişte kalıyor).
test("stuck hello alarm is rebuilt when the background wakes", async () => {
  alarms["kd-hello"] = { name: "kd-hello", periodInMinutes: 1, scheduledTime: Date.now() - 3 * 3600 * 1000 };
  assert.equal(await background.ensureHeartbeat(), true);
  assert.ok(alarms["kd-hello"].scheduledTime > Date.now());
  // Sağlam bir zamanlayıcıya dokunulmaz.
  const scheduled = alarms["kd-hello"].scheduledTime;
  assert.equal(await background.ensureHeartbeat(), false);
  assert.equal(alarms["kd-hello"].scheduledTime, scheduled);
  // Hiç yoksa kurulur.
  delete alarms["kd-hello"];
  assert.equal(await background.ensureHeartbeat(), true);
  assert.ok(alarms["kd-hello"]);
});

test("browser activity says hello, at most every 30 seconds", async () => {
  appRunning = true;
  assert.equal(await background.helloOnActivity(), true);
  assert.equal(hellos, 1);
  // Sekme değişimi, sayfa yüklenmesi, pencere odağı: hemen ardından gelenler sinyal göndermez.
  for (const listener of listeners["tabs.onActivated"]) await listener({ tabId: 1 });
  for (const listener of listeners["windows.onFocusChanged"]) await listener(3);
  await new Promise((resolve) => setTimeout(resolve, 10));
  assert.equal(hellos, 1);
  session.lastHello = Date.now() - 31000;
  for (const listener of listeners["tabs.onUpdated"]) await listener(1, { status: "complete" });
  await new Promise((resolve) => setTimeout(resolve, 10));
  assert.equal(hellos, 2);
  // Odak tarayıcıdan çıkınca sinyal yok.
  session.lastHello = 0;
  for (const listener of listeners["windows.onFocusChanged"]) await listener(-1);
  await new Promise((resolve) => setTimeout(resolve, 10));
  assert.equal(hellos, 2);
});
