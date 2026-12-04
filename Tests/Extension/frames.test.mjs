// Başka bir siteden gömülen oynatıcı (iframe): "İndir" butonu ve menüsü iframe'in içinde değil üst sayfada açılır.
// Gerçek bir Chrome'da (başsız, geçici profil) üst sayfa 127.0.0.1'den, oynatıcı localhost'tan gelir (farklı köken;
// sayfa iframe'in içine erişemez). Eklentinin content.js, menu.js ve videos.js betikleri iki çerçevede de sahte bir
// chrome nesnesiyle yükleniyor; arka plana giden istekler kaydediliyor (çerçevenin kayıtları üst sayfaya postMessage
// ile bildiriliyor). Üst sayfada eklenti betiği yoksa buton eskisi gibi çerçevenin içinde çıkar.
// Chrome (Windows'ta Chrome ya da Edge) kurulu değilse atlanır. KD_TEST_CDP / KD_TEST_PORT: feeds.test.mjs'teki gibi.
const REMOTE = process.env.KD_TEST_CDP;
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as sleep } from "node:timers/promises";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "ChromeExtension");
const CHROME = [
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "/Applications/Chromium.app/Contents/MacOS/Chromium",
  "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
  "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
].find((path) => REMOTE || existsSync(path));

// Sahte chrome. Üst sayfada "frame-video" cevabı çerçevenin bilgileri (arka planın çerçeveden alıp verdiği gibi).
const stub = (frame) => `
window.__sent = [];
globalThis.chrome = {
  runtime: {
    id: "test", lastError: null,
    sendMessage(message, callback) {
      window.__sent.push(message);
      ${frame ? 'parent.postMessage({ testSent: message }, "*");' : ""}
      const answers = {
        "video-status": { running: true }, "streams": [], "page-title": null, "video-formats": null, "frame-hover": true,
        "frame-video": { info: { urls: [], duration: 42, drm: false }, direct: null, meta: { title: "Player" }, url: window.__embed },
      };
      setTimeout(() => callback?.(answers[message.type] ?? null), 0);
    },
    onMessage: { addListener() {} },
  },
  i18n: { getMessage: (key) => key, getUILanguage: () => "tr" },
  storage: { local: { get: async () => ({}) }, onChanged: { addListener() {} } },
};`;

const scripts = (base) => `<script src="${base}/ext/content.js"></script><script src="${base}/ext/menu.js"></script><script src="${base}/ext/videos.js"></script>`;

const EMBED = (base) => `<!doctype html><html><head><meta charset="utf-8"><title>Player</title><script>${stub(true)}</script></head>
<body style="margin:0;overflow:hidden"><video id="v" style="display:block;width:480px;height:270px;background:#222"></video>
${scripts(base)}</body></html>`;

// Üst sayfa: iframe'in üstünde boş yer var (buton oraya, iframe'in sağ kenarına hizalı gelmeli).
const TOP = (embed, withScripts) => `<!doctype html><html><head><meta charset="utf-8"><title>Konferans Kaydı - Örnek Site</title>
<script>window.__frameSent = []; addEventListener("message", (e) => { if (e.data?.testSent) window.__frameSent.push(e.data.testSent); });</script>
${withScripts ? `<script>${stub(false)}; window.__embed = ${JSON.stringify(embed)};</script>` : ""}
</head><body style="margin:0;padding:120px 0 0 100px;font:14px sans-serif">
<iframe id="player" src="${embed}" style="width:480px;height:270px;border:2px solid #000;padding:0" allow="fullscreen"></iframe>
<div style="height:1200px"></div>
${withScripts ? scripts("") : ""}
</body></html>`;

let server;
let origin;
let embedOrigin;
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

const mouse = (type, x, y) => cdp("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: type === "mouseMoved" ? 0 : 1 });

async function load(path) {
  await cdp("Page.navigate", { url: `${origin}${path}` });
  for (let i = 0; i < 50; i++) {
    const ready = await evaluate(`document.readyState === "complete" && window.__frameSent.some((m) => m) !== undefined
      && document.getElementById("player")?.contentWindow != null`).catch(() => false);
    if (ready) break;
    await sleep(100);
  }
  await sleep(500); // Çerçevenin betikleri.
}

// Üst sayfadaki butonun kutusu (görünürse).
const topButton = () => evaluate(`(() => {
  const host = [...document.documentElement.children].find((e) => e.tagName === "DIV" && e.style.position === "fixed" && !e.hidden);
  if (!host) return null;
  const r = host.getBoundingClientRect();
  return { left: r.left, top: r.top, right: r.right, bottom: r.bottom };
})()`);

const frameRect = () => evaluate(`(() => {
  const r = document.getElementById("player").getBoundingClientRect();
  return { left: r.left, top: r.top, right: r.right, bottom: r.bottom };
})()`);

async function hoverVideo() {
  const r = await frameRect();
  const x = (r.left + r.right) / 2;
  const y = (r.top + r.bottom) / 2;
  await mouse("mouseMoved", x - 5, y);
  await sleep(150);
  await mouse("mouseMoved", x, y);
  await sleep(250);
}

before(async () => {
  if (!CHROME) return;
  server = createServer((request, response) => {
    const url = new URL(request.url, "http://x");
    const html = (body) => {
      response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
      response.end(body);
    };
    if (url.pathname.startsWith("/ext/")) {
      response.writeHead(200, { "content-type": "text/javascript; charset=utf-8", "access-control-allow-origin": "*" });
      response.end(readFileSync(join(root, url.pathname.slice(5))));
    } else if (url.pathname === "/embed/42") {
      html(EMBED(embedOrigin));
    } else if (url.pathname === "/watch") {
      html(TOP(`${embedOrigin}/embed/42`, true));
    } else if (url.pathname === "/bare") {
      html(TOP(`${embedOrigin}/embed/42`, false));
    } else {
      response.writeHead(404);
      response.end();
    }
  });
  await new Promise((resolve) => server.listen(Number(process.env.KD_TEST_PORT ?? 0), "127.0.0.1", resolve));
  const port = server.address().port;
  origin = `http://127.0.0.1:${port}`;
  embedOrigin = `http://localhost:${port}`;

  let devtools = REMOTE;
  if (!devtools) {
    profile = mkdtempSync(join(tmpdir(), "kd-frames-"));
    chrome = spawn(CHROME, [
      "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run",
      "--no-default-browser-check", "--disable-background-networking", "--disable-component-update", "--disable-sync",
      "--window-size=1200,900", "about:blank",
    ], { stdio: "ignore" });
    const portFile = join(profile, "DevToolsActivePort");
    for (let i = 0; i < 100 && !existsSync(portFile); i++) await sleep(100);
    devtools = readFileSync(portFile, "utf8").split("\n")[0];
  }
  let page;
  for (let i = 0; i < 50 && !page; i++) {
    const targets = await fetch(`http://127.0.0.1:${devtools}/json/list`).then((r) => r.json()).catch(() => []);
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

test("gömülü oynatıcı: buton üst sayfada, iframe'in sağ kenarına hizalı; menü üst sayfada, çerçevenin bilgileriyle", { skip: !CHROME && "Chrome yok" }, async () => {
  await load("/watch");
  await hoverVideo();
  const button = await topButton();
  const frame = await frameRect();
  assert.ok(button, "buton üst sayfada belirdi");
  assert.ok(Math.abs(button.right - (frame.right - 2)) <= 3, `sağ kenar hizalı: ${button.right} / ${frame.right}`);
  assert.ok(button.bottom <= frame.top, "iframe'in üstündeki boş yerde");

  const frameSent = await evaluate("window.__frameSent");
  const hover = frameSent.find((m) => m.type === "frame-hover");
  assert.ok(hover?.token, "çerçeve kendini kaydetti");
  assert.ok(!frameSent.some((m) => m.type === "video-status"), "çerçevede ayrıca buton oluşmadı");

  // Butona tıkla: üst sayfa çerçevenin bilgilerini ister, kalite listesini oynatıcının adresinden sorar.
  await evaluate("window.__sent.length = 0");
  const x = button.left + 20;
  const y = (button.top + button.bottom) / 2;
  await mouse("mouseMoved", x, y);
  await mouse("mousePressed", x, y);
  await mouse("mouseReleased", x, y);
  await sleep(400);
  const sent = await evaluate("window.__sent");
  const last = (type) => sent.filter((m) => m.type === type).at(-1);
  assert.equal(last("frame-video")?.frame, hover.token);
  assert.equal(last("video-formats")?.url, `${embedOrigin}/embed/42`);
  assert.equal(last("streams")?.frame, hover.token);
  assert.equal(last("streams")?.video?.duration, 42, "videonun kimliği çerçeveden");
  assert.equal(last("page-title")?.frame, hover.token);
  assert.deepEqual(last("page-title")?.meta, { title: "Player" });
  const menuOpen = await evaluate(`[...document.documentElement.children].some((e) => e.tagName === "DIV" && e.style.position === "fixed" && !e.hidden)`);
  assert.ok(menuOpen);
});

test("üst sayfa kayınca buton iframe'le birlikte gider", { skip: !CHROME && "Chrome yok" }, async () => {
  await load("/watch");
  await hoverVideo();
  const before = await topButton();
  assert.ok(before);
  await evaluate("window.scrollBy(0, 60)");
  await sleep(150);
  const after = await topButton();
  assert.ok(after, "buton hâlâ görünür");
  assert.ok(Math.abs(after.top - (before.top - 60)) <= 2, `kaydı: ${before.top} → ${after.top}`);
});

test("üst sayfada eklenti betiği yoksa buton çerçevenin içinde çıkar", { skip: !CHROME && "Chrome yok" }, async () => {
  await load("/bare");
  await hoverVideo();
  await sleep(600); // "Aldım" beklenir, gelmeyince çerçeve kendisi gösterir.
  await mouse("mouseMoved", ...(await frameRect().then((r) => [(r.left + r.right) / 2 + 3, (r.top + r.bottom) / 2])));
  await sleep(250);
  const frameSent = await evaluate("window.__frameSent");
  assert.ok(frameSent.some((m) => m.type === "frame-hover"));
  assert.ok(frameSent.some((m) => m.type === "video-status"), "buton çerçevede oluşturuldu");
});
