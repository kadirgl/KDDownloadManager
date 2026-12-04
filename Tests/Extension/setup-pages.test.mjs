// Açılır pencere (popup.html) ve kurulum sayfası (welcome.html) uygulama yokken: gerçek bir Chrome'da (başsız,
// geçici profil) eklentinin kendi dosyalarıyla, sahte bir chrome nesnesi ve sahte fetch ile (uygulamanın gerçek
// portuna ve GitHub'a istek gitmez). Chrome (Windows'ta Chrome ya da Edge) kurulu değilse atlanır.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, extname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as sleep } from "node:timers/promises";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "ChromeExtension");
const CHROME = [
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "/Applications/Chromium.app/Contents/MacOS/Chromium",
  "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
  "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
].find((path) => existsSync(path));
const skip = !CHROME && "Chrome yok";

const asset = (name) => ({ name, browser_download_url: `https://github.com/kadirgl/KDDownloadManager/releases/download/v1.10.4/${name}` });
const RELEASES = [{
  tag_name: "v1.10.4",
  assets: [
    asset("KDDownloadManager-1.10.4.dmg"),
    asset("KDDownloadManager-Windows-x64-1.10.4-Setup.exe"),
    asset("KDDownloadManager-Windows-arm64-1.10.4-Setup.exe"),
  ],
}];

// Sahte chrome; senaryo adresin sorgusundan: ?os=mac&arch=arm&seen=1&running=1. Sayfa açıkken
// window.__scenario.running değiştirilerek uygulama "açılabilir".
const STUB = `
const MESSAGES = ${readFileSync(join(root, "_locales/en/messages.json"), "utf8")};
const MANIFEST = ${readFileSync(join(root, "manifest.json"), "utf8")};
const RELEASES = ${JSON.stringify(RELEASES)};
const query = new URLSearchParams(location.search);
window.__scenario = { os: query.get("os") ?? "mac", arch: query.get("arch") ?? "arm", running: query.get("running") === "1" };
window.__opened = [];
window.__removed = [];
const store = { intercept: true, ...(query.get("seen") === "1" ? { appSeen: true } : {}) };
const pick = (keys) => {
  const list = keys == null ? Object.keys(store) : typeof keys === "string" ? [keys] : Array.isArray(keys) ? keys : Object.keys(keys);
  return Object.fromEntries(list.filter((key) => key in store).map((key) => [key, store[key]]));
};
globalThis.chrome = {
  i18n: {
    getMessage: (key, subs = []) => key === "@@ui_locale" ? "en"
      : (MESSAGES[key]?.message ?? "").replace(/\\$[A-Z]+\\$/g, () => [].concat(subs)[0] ?? ""),
    getUILanguage: () => "en",
  },
  runtime: {
    id: "test",
    getManifest: () => MANIFEST,
    getURL: (path) => "chrome-extension://test/" + path,
    getPlatformInfo: async () => ({ os: window.__scenario.os, arch: window.__scenario.arch }),
    onMessage: { addListener() {} },
  },
  management: { getSelf: async () => ({ installType: "normal" }) },
  storage: {
    local: { get: async (keys) => pick(keys), set: async (values) => { Object.assign(store, values); } },
    session: { get: async () => ({}) },
  },
  tabs: {
    query: async () => [{ id: 7, url: "https://example.com/page", title: "Example" }],
    sendMessage: async () => null,
    create: async ({ url }) => { window.__opened.push(url); return { id: 99 }; },
    getCurrent: async () => ({ id: 42 }),
    remove: async (id) => { window.__removed.push(id); },
  },
};
window.fetch = async (url) => {
  const address = String(url);
  if (address.startsWith("http://127.0.0.1:47615/")) {
    if (!window.__scenario.running) throw new TypeError("Failed to fetch");
    return new Response(address.endsWith("/formats") ? "null" : "{}", { status: 200 });
  }
  if (address.startsWith("https://api.github.com/")) {
    return new Response(JSON.stringify(address.endsWith("/latest") ? RELEASES[0] : RELEASES), { status: 200 });
  }
  throw new TypeError("beklenmeyen istek: " + address);
};
window.close = () => { window.__closed = true; };
`;

// Sayfadaki İndir butonu (menu.js, videos.js): arka planın "video-status" cevabı sorgudan (?state=install).
// Menü kapalı gölge DOM'da; test içine bakabilsin diye gölge kökleri açık oluşturuluyor.
const PAGE_STUB = `
const MESSAGES = ${readFileSync(join(root, "_locales/en/messages.json"), "utf8")};
const state = new URLSearchParams(location.search).get("state");
window.__sent = [];
const attachShadow = Element.prototype.attachShadow;
Element.prototype.attachShadow = function (options) { return attachShadow.call(this, { ...options, mode: "open" }); };
globalThis.chrome = {
  runtime: {
    id: "test", lastError: null,
    sendMessage(message, callback) {
      window.__sent.push(message);
      const answers = { "video-status": { running: false, state }, "streams": [], "page-title": null, "video-formats": null, "open-setup": true };
      setTimeout(() => callback?.(answers[message.type] ?? null), 0);
    },
  },
  i18n: { getMessage: (key) => MESSAGES[key]?.message ?? "", getUILanguage: () => "en" },
  storage: { local: { get: async () => ({}) }, onChanged: { addListener() {} } },
};`;

const VIDEO_PAGE = `<!doctype html><html><head><meta charset="utf-8"><title>Video</title><script>${PAGE_STUB}</script></head>
<body style="margin:0;padding:80px 20px"><video id="v" style="display:block;width:480px;height:270px;background:#222"></video>
<script src="/ext/menu.js"></script><script src="/ext/videos.js"></script></body></html>`;

const TYPES = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".png": "image/png", ".json": "application/json" };

let server;
let origin;
let chrome;
let profile;
let socket;
let nextId = 0;
const pending = new Map();

function cdp(method, params = {}) {
  const id = ++nextId;
  socket.send(JSON.stringify({ id, method, params }));
  return new Promise((resolve, reject) => {
    pending.set(id, (message) => (message.error ? reject(new Error(message.error.message)) : resolve(message.result)));
  });
}

async function evaluate(expression) {
  const result = await cdp("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
  if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? "evaluate");
  return result.result.value;
}

async function waitFor(expression, timeout = 5000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await evaluate(expression).catch(() => false)) return true;
    await sleep(50);
  }
  assert.fail(`beklenen olmadı: ${expression}`);
}

async function open(page, query) {
  await cdp("Page.navigate", { url: `${origin}/ext/${page}?${query}` });
  await sleep(100);
  await waitFor("document.readyState === 'complete'");
}

// Görünür mü (kendisi ya da bir atası gizli değil).
const visible = (selector) => `(() => { const e = document.querySelector(${JSON.stringify(selector)}); return !!e && e.getClientRects().length > 0; })()`;
const text = (selector) => evaluate(`document.querySelector(${JSON.stringify(selector)})?.textContent.trim() ?? null`);

before(async () => {
  if (!CHROME) return;
  server = createServer((request, response) => {
    const path = new URL(request.url, "http://x").pathname;
    if (path === "/video") {
      response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
      response.end(VIDEO_PAGE);
      return;
    }
    const file = join(root, path.slice(5));
    if (!path.startsWith("/ext/") || !file.startsWith(root) || !existsSync(file)) {
      response.writeHead(404);
      response.end();
      return;
    }
    let body = readFileSync(file);
    if (extname(file) === ".html") body = body.toString().replace("<head>", `<head><script>${STUB}</script>`);
    response.writeHead(200, { "content-type": `${TYPES[extname(file)] ?? "application/octet-stream"}; charset=utf-8` });
    response.end(body);
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  origin = `http://127.0.0.1:${server.address().port}`;

  profile = mkdtempSync(join(tmpdir(), "kd-setup-"));
  chrome = spawn(CHROME, [
    "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run",
    "--no-default-browser-check", "--disable-background-networking", "--disable-component-update", "--disable-sync",
    "--window-size=1000,900", "about:blank",
  ], { stdio: "ignore" });
  const portFile = join(profile, "DevToolsActivePort");
  for (let i = 0; i < 100 && !existsSync(portFile); i++) await sleep(100);
  const port = readFileSync(portFile, "utf8").split("\n")[0];
  let page;
  for (let i = 0; i < 50 && !page; i++) {
    const targets = await fetch(`http://127.0.0.1:${port}/json/list`).then((r) => r.json()).catch(() => []);
    page = targets.find((target) => target.type === "page");
    if (!page) await sleep(100);
  }
  socket = new WebSocket(page.webSocketDebuggerUrl);
  socket.onmessage = (event) => {
    const message = JSON.parse(event.data);
    pending.get(message.id)?.(message);
    pending.delete(message.id);
  };
  await new Promise((resolve) => { socket.onopen = resolve; });
  await cdp("Page.enable");
});

after(async () => {
  socket?.close();
  chrome?.kill();
  await new Promise((resolve) => (server ? server.close(resolve) : resolve()));
  if (profile) {
    await sleep(300);
    rmSync(profile, { recursive: true, force: true });
  }
});

test("açılır pencere, uygulama hiç görülmemiş: kurulum kartı ve Mac paketi", { skip }, async () => {
  await open("popup.html", "os=mac");
  await waitFor(`document.getElementById("install-download").href.endsWith(".dmg")`);
  assert.equal(await text("#status-text"), "App not found");
  assert.equal(await text("#install-title"), "Install the KD Download Manager app");
  assert.equal(await text("#install-download"), "Download for macOS");
  assert.equal(await evaluate(`document.getElementById("install-download").href`),
    RELEASES[0].assets[0].browser_download_url);
  assert.equal(await evaluate(visible("#intercept-card")), false, "uygulama olmadan işe yaramayan anahtar gizli");
  assert.equal(await evaluate(visible("#install-warning")), false);
  assert.equal(await text("#message"), "");

  await evaluate(`document.getElementById("install-guide").click()`);
  await waitFor("window.__opened.length === 1");
  assert.deepEqual(await evaluate("window.__opened"), ["chrome-extension://test/welcome.html"]);
});

test("açılır pencere, Windows ARM ve Intel Mac", { skip }, async () => {
  await open("popup.html", "os=win&arch=arm64");
  await waitFor(`document.getElementById("install-download").href.endsWith("-Setup.exe")`);
  assert.match(await evaluate(`document.getElementById("install-download").href`), /Windows-arm64-1\.10\.4-Setup\.exe$/);
  assert.equal(await text("#install-download"), "Download for Windows (ARM64)");

  await open("popup.html", "os=mac&arch=x86-64");
  await waitFor(visible("#install-warning"));
  assert.match(await text("#install-warning"), /Apple silicon/);
});

test("açılır pencere, uygulama kurulu ama kapalı: eskisi gibi 'açın'", { skip }, async () => {
  await open("popup.html", "os=mac&seen=1");
  await waitFor(`document.getElementById("status").dataset.state === "offline"`);
  assert.equal(await text("#status-text"), "App isn't running");
  assert.equal(await evaluate(visible("#install")), false);
  assert.equal(await evaluate(visible("#intercept-card")), true);
  assert.match(await text("#message"), /^Open KD Download Manager/);
});

test("açılır pencere, Linux: uygulamanın bu sistem için olmadığı, indirme yok", { skip }, async () => {
  await open("popup.html", "os=linux&arch=x86-64");
  await waitFor(visible("#install"));
  assert.equal(await text("#install-title"), "Only for macOS and Windows");
  assert.equal(await evaluate(visible("#install-download")), false);
  assert.equal(await evaluate(visible("#install-guide")), false);
});

test("kurulum sayfası: sistemin paketi, uygulama açılınca 'bağlandı'", { skip }, async () => {
  await open("welcome.html", "os=win&arch=x86-64");
  await waitFor(`document.getElementById("download").href.endsWith("-Setup.exe")`);
  assert.match(await evaluate(`document.getElementById("download").href`), /Windows-x64-1\.10\.4-Setup\.exe$/);
  assert.equal(await evaluate(`document.getElementById("download").target`), "", "paket aynı sekmede iner, sayfa açık kalır");
  assert.equal(await text("#download-label"), "Download for Windows");
  assert.equal(await text("#version"), "v1.10.4");
  assert.equal(await evaluate(visible("#other-win-x64")), false, "ana düğmenin paketi 'diğer sistemler'de tekrar etmiyor");
  assert.equal(await evaluate(visible("#other-mac")), true);
  assert.match(await text("#install-detail"), /Setup file/);
  await waitFor(`document.getElementById("status").dataset.state === "waiting"`);
  assert.equal(await evaluate(visible("#connected")), false);

  await evaluate("window.__scenario.running = true");
  await waitFor(`document.getElementById("status").dataset.state === "connected"`, 6000);
  assert.equal(await evaluate(visible("#connected")), true);
  assert.equal(await evaluate(visible("#setup")), false);
  assert.equal(await text("#status-text"), "Connected to the app");
  await evaluate(`document.getElementById("close").click()`);
  await waitFor("window.__removed.length === 1");
});

test("kurulum sayfası, ChromeOS: yalnızca macOS ve Windows", { skip }, async () => {
  await open("welcome.html", "os=cros&arch=x86-64");
  await waitFor(visible("#unsupported"));
  assert.equal(await evaluate(visible("#setup")), false);
  assert.match(await text("#unsupported"), /macOS and Windows/);
});

// Videonun üzerine gelir, beliren İndir butonuna basar; menünün yazısını döndürür.
async function openVideoMenu(state) {
  await cdp("Page.navigate", { url: `${origin}/video?state=${state}` });
  await sleep(100);
  await waitFor("document.readyState === 'complete' && !!globalThis.KDMenu");
  const mouse = (x, y) => cdp("Input.dispatchMouseEvent", { type: "mouseMoved", x, y });
  await mouse(250, 200);
  await sleep(150);
  await mouse(260, 210);
  const host = `[...document.documentElement.children].find((e) => e.tagName === "DIV" && e.style.position === "fixed" && !e.hidden)`;
  await waitFor(`!!${host}`);
  await evaluate(`${host}.shadowRoot.querySelector(".button").click()`);
  await waitFor(`!${host}.shadowRoot.querySelector(".menu .loading")`);
  return { host, menu: await evaluate(`${host}.shadowRoot.querySelector(".menu").textContent`) };
}

test("sayfadaki İndir menüsü, uygulama yok: 'Uygulamayı kur' kurulum sayfasını açtırır", { skip }, async () => {
  const { host, menu } = await openVideoMenu("install");
  assert.match(menu, /install the free KD Download Manager app/);
  assert.match(menu, /Install the app/);
  assert.ok(!(await evaluate("window.__sent")).some((m) => m.type === "open-setup"), "kendiliğinden açılmıyor");
  await evaluate(`${host}.shadowRoot.querySelector(".menu .option").click()`);
  await waitFor(`window.__sent.some((m) => m.type === "open-setup")`);
});

test("sayfadaki İndir menüsü: kurulu ama kapalıysa 'açın', Linux'ta 'yalnızca macOS ve Windows'", { skip }, async () => {
  assert.match((await openVideoMenu("offline")).menu, /isn't running\. Open the app/);
  const linux = await openVideoMenu("unsupported");
  assert.match(linux.menu, /desktop app for macOS and Windows/);
  assert.equal(await evaluate(`${linux.host}.shadowRoot.querySelector(".menu .option")`), null);
});
