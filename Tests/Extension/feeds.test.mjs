// Akış sayfalarında (X, Reddit, Instagram) videonun üzerindeki "İndir" butonu: gerçek bir Chrome'da (başsız,
// geçici profil) yerel bir sayfa. Sayfada bu sitelerin düzenini taklit eden gönderiler var; eklentinin content.js,
// menu.js ve videos.js betikleri sahte bir chrome nesnesiyle yükleniyor. Fare videonun üzerine götürülüp butona
// tıklanıyor; butonun arka plana gönderdiği istekler (kalite listesi hangi adresten, hangi videonun akışları, adı
// ne) kontrol ediliyor. Chrome (Windows'ta Chrome ya da Edge) kurulu değilse atlanır.
//
// Başka bir makinedeki Chrome ile (Windows sanal makinesi, SSH tüneliyle): KD_TEST_CDP=<DevTools portu> o Chrome'a
// bağlanır, KD_TEST_PORT=<port> sayfayı bu portta sunar (tünel iki portu da karşıya taşır).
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

const NOW = "1863300000000000002";
const OLD = "1863200000000000001";
const box = 'style="display:block;width:480px;height:270px;background:#222"';

// Sahte chrome: arka plana giden istekler window.__sent'e yazılır; uygulama açık sayılır.
const STUB = `
window.__sent = [];
globalThis.chrome = {
  runtime: {
    id: "test", lastError: null,
    sendMessage(message, callback) {
      window.__sent.push(message);
      const answers = { "video-status": { running: true }, "streams": [], "page-title": null, "video-formats": null };
      setTimeout(() => callback?.(answers[message.type] ?? null), 0);
    },
    onMessage: { addListener() {} },
  },
  i18n: { getMessage: (key) => key, getUILanguage: () => "tr" },
  storage: { local: { get: async () => ({}) }, onChanged: { addListener() {} } },
};`;

const tweet = (id, name, text) => `
<article data-testid="tweet" style="margin:40px 0">
  <div data-testid="User-Name"><div><span>${name}</span></div><div><a href="/kadir"><span>@kadir</span></a></div></div>
  <a href="/kadir/status/${id}"><time datetime="2026-12-03T08:00:00Z">2s</time></a>
  <div data-testid="tweetText"><span>${text}</span></div>
  <video id="x${id}" poster="/amplify_video_thumb/${id}/img/Zx81kQ.jpg" aria-label="Embedded video" ${box}></video>
  <a href="/kadir/status/${id}/analytics">İstatistik</a>
</article>`;

const PAGE = `<!doctype html><html><head><meta charset="utf-8"><title>(5) #karyağışı - Search / X</title>
<script>${STUB}</script>
<script src="/ext/content.js"></script>
<script>
customElements.define("shreddit-player-2", class extends HTMLElement {
  connectedCallback() {
    const shadow = this.attachShadow({ mode: "open" });
    shadow.innerHTML = '<div style="position:relative"><video id="reddit" ${box.replace(/"/g, "&quot;")}></video>'
      + '<div style="position:absolute;inset:0"></div></div>';
  }
});
</script>
</head><body style="margin:0;padding:20px;font:14px sans-serif">
${tweet(OLD, "Eski Hesap", "Dünkü video")}
${tweet(NOW, "Kadir Gül", "İstanbul'da kar <img alt=\"❄️\" src=\"data:,\"> #karyağışı")}
<shreddit-post permalink="/r/istanbul/comments/1h5abc/bogazda_kar/" post-title="Boğaz'da kar" style="display:block;margin:40px 0">
  <shreddit-player-2 src="https://v.redd.it/k3j9x2b7mq4e1/HLSPlaylist.m3u8?a=1" style="display:block"></shreddit-player-2>
</shreddit-post>
<article style="margin:40px 0"><header><a href="/kadir.gul/">kadir.gul</a></header>
  <video id="insta" ${box}></video>
  <a href="/p/DCabc123xyz/"><time datetime="2026-12-03T08:00:00Z">1g</time></a>
</article>
<video id="plain" ${box}></video>
<div style="height:1200px"></div>
<script src="/ext/menu.js"></script>
<script src="/ext/videos.js"></script>
</body></html>`;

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

const mouse = (type, x, y) => cdp("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: type === "mouseMoved" ? 0 : 1 });

// Videoyu ekranın ortasına getirir, farenin üzerine götürür, beliren butona tıklar; arka plana gidenleri döndürür.
async function openMenu(find) {
  await evaluate("window.__sent.length = 0");
  const rect = await evaluate(`(() => {
    const video = ${find};
    video.scrollIntoView({ block: "center" });
    const r = video.getBoundingClientRect();
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
  })()`);
  await mouse("mouseMoved", rect.x - 5, rect.y);
  await sleep(150);
  await mouse("mouseMoved", rect.x, rect.y);
  await sleep(150);
  const button = await evaluate(`(() => {
    const host = [...document.documentElement.children].find((e) => e.tagName === "DIV" && e.style.position === "fixed" && !e.hidden);
    if (!host) return null;
    const r = host.getBoundingClientRect();
    return { x: r.left + Math.min(30, r.width / 3), y: r.top + r.height / 2 };
  })()`);
  assert.ok(button, "buton belirdi");
  await mouse("mousePressed", button.x, button.y);
  await mouse("mouseReleased", button.x, button.y);
  await sleep(300);
  const sent = await evaluate("window.__sent");
  // Menüyü kapat (bir sonraki videoya geçerken açık kalmasın).
  await mouse("mousePressed", button.x, button.y);
  await mouse("mouseReleased", button.x, button.y);
  const last = (type) => sent.filter((m) => m.type === type).at(-1);
  return { formats: last("video-formats")?.url, streams: last("streams"), title: last("page-title")?.meta };
}

before(async () => {
  if (!CHROME) return;
  server = createServer((request, response) => {
    const path = new URL(request.url, "http://x").pathname;
    if (path.startsWith("/ext/")) {
      response.writeHead(200, { "content-type": "text/javascript; charset=utf-8" });
      response.end(readFileSync(join(root, path.slice(5))));
    } else if (path === "/feed") {
      response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
      response.end(PAGE);
    } else {
      response.writeHead(404);
      response.end();
    }
  });
  await new Promise((resolve) => server.listen(Number(process.env.KD_TEST_PORT ?? 0), "127.0.0.1", resolve));
  origin = `http://127.0.0.1:${server.address().port}`;

  let port = REMOTE;
  if (!port) {
    profile = mkdtempSync(join(tmpdir(), "kd-feeds-"));
    chrome = spawn(CHROME, [
      "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run",
      "--no-default-browser-check", "--disable-background-networking", "--disable-component-update", "--disable-sync",
      "--window-size=1200,900", "about:blank",
    ], { stdio: "ignore" });
    const portFile = join(profile, "DevToolsActivePort");
    for (let i = 0; i < 100 && !existsSync(portFile); i++) await sleep(100);
    port = readFileSync(portFile, "utf8").split("\n")[0];
  }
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
  await cdp("Page.navigate", { url: `${origin}/feed` });
  for (let i = 0; i < 50; i++) {
    if (await evaluate("document.readyState === 'complete' && typeof globalThis.KDVideoInfo === 'function'").catch(() => false)) break;
    await sleep(100);
  }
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

test("X: menü üzerine gelinen tweet'in videosunu, tweet'in adresinden ve metniyle ister", { skip: !CHROME && "Chrome yok" }, async () => {
  const now = await openMenu(`document.getElementById("x${NOW}")`);
  assert.equal(now.formats, `${origin}/kadir/status/${NOW}`);
  assert.ok(now.streams.video.urls.includes(`${origin}/amplify_video_thumb/${NOW}/img/Zx81kQ.jpg`));
  assert.ok(!now.streams.video.urls.some((url) => url.includes(OLD)), "önceki tweet'in videosu karışmıyor");
  assert.equal(now.title.postTitle, "Kadir Gül - İstanbul'da kar ❄️ #karyağışı");

  const old = await openMenu(`document.getElementById("x${OLD}")`);
  assert.equal(old.formats, `${origin}/kadir/status/${OLD}`);
  assert.equal(old.title.postTitle, "Eski Hesap - Dünkü video");
});

test("Reddit: gölge DOM'daki oynatıcıda da buton çıkar; gönderinin adresi ve başlığı", { skip: !CHROME && "Chrome yok" }, async () => {
  const reddit = await openMenu(`document.querySelector("shreddit-player-2").shadowRoot.querySelector("video")`);
  assert.equal(reddit.formats, `${origin}/r/istanbul/comments/1h5abc/bogazda_kar/`);
  assert.ok(reddit.streams.video.urls.includes("https://v.redd.it/k3j9x2b7mq4e1/HLSPlaylist.m3u8?a=1"));
  assert.equal(reddit.title.postTitle, "Boğaz'da kar");
});

test("Instagram benzeri akış: gönderinin zaman bağlantısı; gönderisiz videoda sayfanın adresi", { skip: !CHROME && "Chrome yok" }, async () => {
  const insta = await openMenu(`document.getElementById("insta")`);
  assert.equal(insta.formats, `${origin}/p/DCabc123xyz/`);
  assert.equal(insta.title.postTitle, undefined);
  const plain = await openMenu(`document.getElementById("plain")`);
  assert.equal(plain.formats, `${origin}/feed`);
});

test("açılır pencere için sayfadaki videoların bilgisi", { skip: !CHROME && "Chrome yok" }, async () => {
  const infos = await evaluate(`[...document.getElementsByTagName("video")].map((v) => globalThis.KDVideoInfo(v))`);
  assert.equal(infos.length, 4, "gölge DOM dışındaki videolar");
  assert.equal(infos[1].postUrl, `${origin}/kadir/status/${NOW}`);
  assert.equal(infos[1].duration, null, "yüklenmemiş videonun süresi bilinmiyor");
});
