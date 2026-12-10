// Gerçek eklentiyle uçtan uca: eklenti (geçici bir kopyası; uygulama adresi sahte bir uygulamaya yönlendirilmiş, kurulu
// uygulamaya dokunulmaz) başsız Chrome'a yüklenir. Üst sayfa 127.0.0.1'den, oynatıcı localhost'tan (başka bir site)
// gelir; oynatıcı HLS listesini CORS ile ister ve sunucu listeyi yalnızca oynatıcının Origin'iyle verir (çerezsiz CORS
// izni, CDN'lerin çoğu gibi). Denetlenenler:
//   - akış, tarayıcının gönderdiği Referer ve Origin'le saklanır (webRequest + extraHeaders),
//   - buton ve menü iframe'in değil üst sayfanın içinde açılır, kaliteler listeden gelir,
//   - seçilen kalite uygulamaya referrer, origin, yükseklik ve üst sayfanın başlığından adla gider,
//   - DRM'li anahtar gösteren listede menü indirme yerine "DRM" der,
//   - liste resim kılığında ("master.png", image/png), parçaları ".jpg" ya da ".mp4" adlı MPEG-TS, altyazı listesi
//     sıradan ".m3u8" olduğunda: video bulunur, altyazı ayrı "video" olarak sunulmaz,
//   - yalnızca altyazı listesi yakalanmışsa menü altyazıyı değil "videoyu oynatın" notunu gösterir.
// Chrome yoksa ya da başka makinedeki Chrome kullanılıyorsa (KD_TEST_CDP; eklenti yükleme yalnızca yerel boruyla)
// atlanır.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as sleep } from "node:timers/promises";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "ChromeExtension");
const CHROME = process.env.KD_TEST_CDP ? null : [
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "/Applications/Chromium.app/Contents/MacOS/Chromium",
  "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
  "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
].find((path) => existsSync(path));
const skip = !CHROME && "Chrome yok (ya da başka makinedeki Chrome)";

const added = [];
const seen = [];
// Sitenin kendi isteklerinin kaçar kez geldiği ("GET /api/state" → 1).
const hits = new Map();
const cookies = new Map();
let app;
let pages;
let port;
let chrome;
let work;
let extensionId;
let sessionId;
let cdp;

const media = (key = "") => `#EXTM3U\n#EXT-X-TARGETDURATION:6\n${key}\n#EXTINF:6,\nseg0.jpg\n#EXTINF:6,\nseg1\n#EXT-X-ENDLIST\n`;
const MASTER = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\nv360.txt\n#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720\nv720.txt\n";
const FAIRPLAY = '#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://x",KEYFORMAT="com.apple.streamingkeydelivery"';
// Kılıklı oynatıcı: ana liste "master.png", kalite listeleri ".png", parçalar ".jpg"; altyazı ".m3u8" + ".vtt".
const DISGUISED_MASTER = `#EXTM3U
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Türkçe",LANGUAGE="tr",URI="subs.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,SUBTITLES="subs"
v360.png
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720,SUBTITLES="subs"
v720.png
`;
const SUBTITLES = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nsub0.vtt\n#EXTINF:6,\nsub1.vtt\n#EXT-X-ENDLIST\n";
const DISGUISED = {
  "master.png": ["image/png", DISGUISED_MASTER],
  "v360.png": ["image/png", media().replace("seg1", "seg1.jpg")],
  "subs.m3u8": ["application/vnd.apple.mpegurl", SUBTITLES],
  // Parçalar: resim adıyla ve türüyle MPEG-TS baytları; ".mp4" adlı ama türü video/mp2t olan parçalar.
  "seg0.jpg": ["image/jpeg", Buffer.alloc(300 * 1024, 0x47)],
  "seg1.jpg": ["image/jpeg", Buffer.alloc(300 * 1024, 0x47)],
  "frag0.mp4": ["video/mp2t", Buffer.alloc(1200 * 1024, 0x47)],
  "frag1.mp4": ["video/mp2t", Buffer.alloc(1200 * 1024, 0x47)],
};
// Oynatıcıların sırası: önce altyazı (bazıları onu önce yüklüyor), sonra ana liste, kalite listesi ve parçalar.
const PLAYERS = {
  disguised: ["subs.m3u8", "master.png", "v360.png", "seg0.jpg", "seg1.jpg", "frag0.mp4", "frag1.mp4"],
  subs: ["subs.m3u8"],
};

function listen(server) {
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server.address().port)));
}

before(async () => {
  if (!CHROME) return;
  // Sahte uygulama: /add isteklerini kaydeder.
  app = createServer((request, response) => {
    let body = "";
    request.on("data", (chunk) => { body += chunk; });
    request.on("end", () => {
      const reply = (status, value) => {
        response.writeHead(status, { "content-type": "application/json" });
        response.end(JSON.stringify(value));
      };
      if (request.url === "/ping") return reply(200, { accent: "#F08A2E" });
      if (request.url === "/add") {
        added.push(...JSON.parse(body).links);
        return reply(200, { added: 1 });
      }
      if (request.url === "/formats") return reply(502, { error: "yok" });
      return reply(200, {});
    });
  });
  const appPort = await listen(app);

  pages = createServer((request, response) => {
    const url = new URL(request.url, "http://x");
    const html = (body) => {
      response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
      response.end(body);
    };
    const drm = url.pathname.endsWith("-drm");
    if (url.pathname.startsWith("/watch")) {
      return html(`<!doctype html><title>Konferans Kaydı - Örnek Site</title><meta property="og:title" content="Konferans Kaydı 2026">
        <body style="margin:0;padding:120px 0 0 100px"><iframe src="http://localhost:${port}/embed${url.pathname.slice("/watch".length)}"
        style="width:480px;height:270px;border:0"></iframe><div style="height:900px"></div>`);
    }
    // Akışı service worker'ı üzerinden alan sayfa (webRequest'te sekmesiz, tabId -1).
    if (url.pathname === "/sw-page") {
      return html(`<!doctype html><title>Servis Çalışanlı Sayfa</title><body style="margin:0">
        <video style="display:block;width:480px;height:270px;background:#222"></video>
        <script>(async () => {
          await navigator.serviceWorker.register("/sw.js");
          await navigator.serviceWorker.ready;
          if (!navigator.serviceWorker.controller) await new Promise((r) => navigator.serviceWorker.addEventListener("controllerchange", r, { once: true }));
          await fetch("/sw-cdn/master.png").then((r) => r.text());
        })();</script>`);
    }
    if (url.pathname === "/sw.js") {
      response.writeHead(200, { "content-type": "text/javascript" });
      return response.end(`self.addEventListener("install", () => self.skipWaiting());
        self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
        self.addEventListener("fetch", (e) => { if (e.request.url.includes("/sw-cdn/")) e.respondWith(fetch(e.request)); });`);
    }
    if (url.pathname === "/sw-cdn/master.png") {
      response.writeHead(200, { "content-type": "image/png" });
      return response.end(DISGUISED_MASTER);
    }
    // Sitenin kendi istekleri (yeniden istenmemeli): videosuz sayfada belirsiz türlü GET'ler ve POST; videolu
    // sayfada uzun yoklama kanalları (WebChannel: Gemini, Gmail; Socket.IO).
    if (url.pathname === "/quiet") {
      return html(`<!doctype html><title>Sohbet</title><body>
        <script>fetch("/api/state").then((r) => r.text());
          fetch("/api/pixel.png").then((r) => r.text());
          fetch("/api/send", { method: "POST", body: "merhaba" }).then((r) => r.text());</script>`);
    }
    if (url.pathname === "/live") {
      return html(`<!doctype html><title>Canlı</title><body>
        <video style="display:block;width:480px;height:270px;background:#222"></video>
        <script>fetch("/channel?VER=8&RID=rpc&SID=s1&AID=3&TYPE=xmlhttp&zx=a1").then((r) => r.text());
          fetch("/socket.io/?EIO=4&transport=polling&sid=s2").then((r) => r.text());</script>`);
    }
    // Oynatıcı listeyi <video> öğesini koymadan hemen önce istiyor.
    if (url.pathname === "/late-video") {
      return html(`<!doctype html><title>Geç Gelen Video</title><body>
        <script>document.cookie = "session=gizli; path=/"; fetch("/late/master.txt").then((r) => r.text());
          setTimeout(() => document.body.append(document.createElement("video")), 600);</script>`);
    }
    if (/^\/(?:api|channel|socket\.io|late)(?:\/|$)/.test(url.pathname)) {
      const key = `${request.method} ${request.url}`;
      hits.set(key, (hits.get(key) ?? 0) + 1);
      cookies.set(key, [...(cookies.get(key) ?? []), request.headers.cookie ?? ""]);
      response.writeHead(200, { "content-type": request.url.includes("pixel.png") ? "image/png" : "text/plain" });
      return response.end(url.pathname === "/late/master.txt" ? MASTER : "ok");
    }
    const player = PLAYERS[url.pathname.slice("/embed-".length)];
    if (player) {
      return html(`<!doctype html><title>Player</title><body style="margin:0">
        <video style="display:block;width:480px;height:270px;background:#222"></video>
        <script>(async () => {
          for (const name of ${JSON.stringify(player)}) await fetch("http://127.0.0.1:${port}/cdn-x/" + name).then((r) => r.arrayBuffer());
        })();</script>`);
    }
    if (url.pathname.startsWith("/cdn-x/")) {
      const name = url.pathname.slice("/cdn-x/".length);
      seen.push({ path: url.pathname, referer: request.headers.referer, origin: request.headers.origin });
      if (request.headers.origin !== `http://localhost:${port}` || !DISGUISED[name]) {
        response.writeHead(request.headers.origin ? 404 : 403);
        return response.end();
      }
      const [type, body] = DISGUISED[name];
      response.writeHead(200, { "content-type": type, "content-length": Buffer.byteLength(body), "access-control-allow-origin": `http://localhost:${port}` });
      return response.end(body);
    }
    if (url.pathname.startsWith("/embed")) {
      const dir = drm ? "cdn-drm" : "cdn";
      return html(`<!doctype html><title>Player</title><body style="margin:0">
        <video style="display:block;width:480px;height:270px;background:#222"></video>
        <script>fetch("http://127.0.0.1:${port}/${dir}/master.txt").then((r) => r.text())
          .then(() => fetch("http://127.0.0.1:${port}/${dir}/v360.txt"));</script>`);
    }
    if (url.pathname.startsWith("/cdn")) {
      seen.push({ path: url.pathname, referer: request.headers.referer, origin: request.headers.origin });
      // Yalnızca oynatıcının sitesinden (Origin) gelen isteklere; çerezsiz CORS izni.
      if (request.headers.origin !== `http://localhost:${port}`) {
        response.writeHead(403);
        return response.end();
      }
      response.writeHead(200, { "content-type": "text/plain", "access-control-allow-origin": `http://localhost:${port}` });
      return response.end(url.pathname.endsWith("master.txt") ? MASTER : media(url.pathname.startsWith("/cdn-drm") ? FAIRPLAY : ""));
    }
    response.writeHead(404);
    response.end();
  });
  port = await listen(pages);

  // Eklentinin kopyası: uygulama adresi sahte uygulamaya.
  work = mkdtempSync(join(tmpdir(), "kd-real-ext-"));
  const extension = join(work, "extension");
  cpSync(root, extension, { recursive: true });
  for (const file of ["app.js", "manifest.json"]) {
    const path = join(extension, file);
    writeFileSync(path, readFileSync(path, "utf8").replaceAll("127.0.0.1:47615", `127.0.0.1:${appPort}`));
  }

  chrome = spawn(CHROME, [
    "--headless=new", "--remote-debugging-pipe", "--enable-unsafe-extension-debugging", `--user-data-dir=${join(work, "profile")}`,
    "--no-first-run", "--no-default-browser-check", "--disable-background-networking", "--disable-component-update",
    "--disable-sync", "--window-size=1200,900", "about:blank",
  ], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });
  const [toChrome, fromChrome] = [chrome.stdio[3], chrome.stdio[4]];
  let buffer = "";
  let nextId = 0;
  const pending = new Map();
  fromChrome.on("data", (chunk) => {
    buffer += chunk.toString();
    for (let end = buffer.indexOf("\0"); end >= 0; end = buffer.indexOf("\0")) {
      const message = JSON.parse(buffer.slice(0, end));
      buffer = buffer.slice(end + 1);
      pending.get(message.id)?.(message);
      pending.delete(message.id);
    }
  });
  cdp = (method, params = {}, session) => new Promise((resolve, reject) => {
    const id = ++nextId;
    pending.set(id, (message) => (message.error ? reject(new Error(`${method}: ${message.error.message}`)) : resolve(message.result)));
    toChrome.write(JSON.stringify({ id, method, params, ...(session ? { sessionId: session } : {}) }) + "\0");
  });
  ({ id: extensionId } = await cdp("Extensions.loadUnpacked", { path: extension }));
  await sleep(800);
  const { targetId } = await cdp("Target.createTarget", { url: "about:blank" });
  ({ sessionId } = await cdp("Target.attachToTarget", { targetId, flatten: true }));
});

after(async () => {
  chrome?.kill();
  await Promise.all([app, pages].map((server) => new Promise((resolve) => (server ? server.close(resolve) : resolve()))));
  if (work) {
    await sleep(300);
    rmSync(work, { recursive: true, force: true });
  }
});

async function evaluate(expression, session = sessionId) {
  const result = await cdp("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true }, session);
  if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
  return result.result.value;
}

const mouse = (type, x, y) => cdp("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: type === "mouseMoved" ? 0 : 1 }, sessionId);

async function storedStreams() {
  const { targetInfos } = await cdp("Target.getTargets");
  const worker = targetInfos.find((t) => t.type === "service_worker" && t.url.includes(extensionId));
  const { sessionId: session } = await cdp("Target.attachToTarget", { targetId: worker.targetId, flatten: true });
  const stored = await evaluate("chrome.storage.session.get(null)", session);
  return Object.entries(stored).filter(([key]) => key.startsWith("streams:")).flatMap(([, value]) => value);
}

// Kullanıcı eklenti penceresini ya da bir videonun menüsünü açmış gibi: sekmelerin adayları okunur, akışlar döner.
async function readStreams() {
  const { targetInfos } = await cdp("Target.getTargets");
  const worker = targetInfos.find((t) => t.type === "service_worker" && t.url.includes(extensionId));
  const { sessionId: session } = await cdp("Target.attachToTarget", { targetId: worker.targetId, flatten: true });
  return evaluate("chrome.tabs.query({}).then((tabs) => Promise.all(tabs.map((t) => kdReadCandidates(t.id)))).then((l) => l.flat())", session);
}

// Kapalı gölge DOM'daki menünün metinleri ve öğeleri (DOM.getDocument pierce ile).
async function menuNodes() {
  const { root: document } = await cdp("DOM.getDocument", { depth: -1, pierce: true }, sessionId);
  const nodes = [];
  const walk = (node, parent) => {
    nodes.push({ node, parent });
    for (const child of [...(node.children ?? []), ...(node.shadowRoots ?? [])]) walk(child, node);
  };
  walk(document, null);
  return nodes;
}

async function openMenu(path) {
  await cdp("Page.navigate", { url: `http://127.0.0.1:${port}${path}` }, sessionId);
  await sleep(2000);
  await mouse("mouseMoved", 330, 250);
  await sleep(150);
  await mouse("mouseMoved", 340, 255);
  await sleep(600);
  const button = await evaluate(`(() => {
    const host = [...document.documentElement.children].find((e) => e.tagName === "DIV" && e.style.position === "fixed" && !e.hidden);
    if (!host) return null;
    const r = host.getBoundingClientRect();
    return { x: r.left + 20, y: r.top + r.height / 2 };
  })()`);
  assert.ok(button, "buton üst sayfada");
  await mouse("mouseMoved", button.x, button.y);
  await mouse("mousePressed", button.x, button.y);
  await mouse("mouseReleased", button.x, button.y);
  await sleep(2000);
  const nodes = await menuNodes();
  const texts = nodes.filter(({ node }) => node.nodeType === 3).map(({ node }) => node.nodeValue.trim()).filter(Boolean);
  return { nodes, texts };
}

test("gömülü oynatıcının akışı Referer/Origin'iyle yakalanır; üst sayfadaki menüden seçilen kalite uygulamaya gider", { skip }, async () => {
  const { nodes, texts } = await openMenu("/watch");
  const streams = await storedStreams();
  const master = streams.find((s) => s.url.endsWith("/cdn/master.txt"));
  assert.ok(master, "ana liste saklandı (çerezsiz CORS veren sunucudan, oynatıcının çerçevesinden okunarak)");
  assert.equal(master.origin, `http://localhost:${port}`);
  assert.match(master.referer, new RegExp(`^http://localhost:${port}/`));
  assert.equal(streams.length, 1, "alt liste ayrı video değil");

  assert.ok(texts.includes("Konferans Kaydı 2026"), "ad üst sayfanın og:title'ından");
  assert.ok(texts.includes("720p") && texts.includes("360p"), `kaliteler: ${texts.join(" | ")}`);

  const option = nodes.find(({ node }) => node.nodeType === 3 && node.nodeValue.trim() === "360p");
  const label = nodes.find(({ node }) => node === option.parent);
  const { model } = await cdp("DOM.getBoxModel", { nodeId: label.node.nodeId }, sessionId);
  const [x1, y1, , , x3, y3] = model.content;
  await mouse("mousePressed", (x1 + x3) / 2, (y1 + y3) / 2);
  await mouse("mouseReleased", (x1 + x3) / 2, (y1 + y3) / 2);
  await sleep(1500);
  const request = added.at(-1);
  assert.ok(request, "uygulamaya istek gitti");
  assert.equal(request.url, `http://127.0.0.1:${port}/cdn/master.txt`);
  assert.equal(request.origin, `http://localhost:${port}`);
  assert.match(request.referrer, new RegExp(`^http://localhost:${port}/`));
  assert.equal(request.height, 360);
  assert.equal(request.saveAs, "Konferans Kaydı 2026");
  assert.equal(request.video, true);
});

test("DRM'li anahtar gösteren listede menü indirme sunmaz, DRM der", { skip }, async () => {
  const { texts } = await openMenu("/watch-drm");
  const streams = await storedStreams();
  assert.equal(streams.find((s) => s.url.endsWith("/cdn-drm/master.txt"))?.drm, true);
  assert.ok(texts.some((text) => text.includes("DRM")), `menü: ${texts.join(" | ")}`);
  assert.ok(!texts.includes("360p"), "kalite satırı yok");
});

test("kılıklı liste (master.png, image/png) ve .jpg/.mp4 adlı parçalar: video bulunur, altyazı ayrı video değil", { skip }, async () => {
  const { texts } = await openMenu("/watch-disguised");
  const streams = await storedStreams();
  assert.deepEqual(streams.map((s) => s.url), [`http://127.0.0.1:${port}/cdn-x/master.png`],
    "yalnızca ana liste: altyazı listesi, kalite listesi ve parçalar ayrı video değil");
  assert.equal(streams[0].origin, `http://localhost:${port}`);
  assert.ok(texts.includes("720p") && texts.includes("360p"), `kaliteler: ${texts.join(" | ")}`);
  assert.ok(!texts.some((text) => /subs\.m3u8|vtt/i.test(text)), `menü: ${texts.join(" | ")}`);
});

test("yalnızca altyazı listesi yakalanmışsa menü altyazıyı sunmaz, videoyu oynatmayı söyler", { skip }, async () => {
  const { texts } = await openMenu("/watch-subs");
  assert.ok(seen.some((r) => r.path === "/cdn-x/subs.m3u8"), "oynatıcı altyazıyı istedi");
  assert.deepEqual(await storedStreams(), [], "altyazı listesi video olarak saklanmadı");
  // Uygulama (sahte) yt-dlp'yle de bulamıyor: not "videoyu birkaç saniye oynatın".
  await sleep(1500);
  const after = (await menuNodes()).filter(({ node }) => node.nodeType === 3).map(({ node }) => node.nodeValue.trim()).filter(Boolean);
  assert.ok(after.some((text) => /Play it for a few seconds|birkaç saniye oynatıp/.test(text)), `menü: ${after.join(" | ")} (önce: ${texts.join(" | ")})`);
});

test("sayfanın service worker'ının aldığı liste (sekmesiz istek) o sayfanın sekmesine yazılır", { skip }, async () => {
  await cdp("Page.navigate", { url: `http://127.0.0.1:${port}/sw-page` }, sessionId);
  let streams = [];
  for (let i = 0; i < 20 && !streams.length; i++) {
    await sleep(250);
    streams = await readStreams();
  }
  assert.deepEqual(streams.map((s) => s.url), [`http://127.0.0.1:${port}/sw-cdn/master.png`]);
  assert.equal(streams[0].playlist.type, "master");
});

// Gemini'de "Bir hata oluştu", WhatsApp'ta Meta AI: eklenti sitenin kendi isteklerini (canlı bağlantı kanalı, oturum
// sayaçlı API istekleri) liste mi diye aynı adresten yeniden istiyordu. Artık türü belirsiz yanıtlar yalnızca not
// ediliyor; kullanıcı menüyü ya da eklenti penceresini açınca, yalnızca videosu olan çerçevelerinkiler okunuyor.
async function settle(path, keys) {
  await cdp("Page.navigate", { url: `http://127.0.0.1:${port}${path}` }, sessionId);
  for (let i = 0; i < 20 && !keys.every((key) => hits.has(key)); i++) await sleep(250);
  await sleep(2500); // Eklenti kendiliğinden yeniden isteseydi bu arada gelirdi.
  return Object.fromEntries(keys.map((key) => [key, hits.get(key) ?? 0]));
}
const once = (keys) => Object.fromEntries(keys.map((key) => [key, 1]));

test("videosuz sayfanın kendi istekleri (belirsiz türlü GET'ler, POST) menü açılsa da yeniden istenmez", { skip }, async () => {
  const keys = ["GET /api/state", "GET /api/pixel.png", "POST /api/send"];
  assert.deepEqual(await settle("/quiet", keys), once(keys));
  assert.deepEqual(await readStreams(), []);
  await sleep(500);
  assert.deepEqual(Object.fromEntries(keys.map((key) => [key, hits.get(key)])), once(keys), "pencere açılınca da istenmedi");
});

test("videolu sayfada da uzun yoklama kanalları (WebChannel, Socket.IO) yeniden istenmez", { skip }, async () => {
  const keys = ["GET /channel?VER=8&RID=rpc&SID=s1&AID=3&TYPE=xmlhttp&zx=a1", "GET /socket.io/?EIO=4&transport=polling&sid=s2"];
  assert.deepEqual(await settle("/live", keys), once(keys));
  assert.deepEqual(await readStreams(), []);
  await sleep(500);
  assert.deepEqual(Object.fromEntries(keys.map((key) => [key, hits.get(key)])), once(keys), "pencere açılınca da istenmedi");
});

test("türü belirsiz liste kendiliğinden yeniden istenmez; menü açılınca okunur ve video bulunur", { skip }, async () => {
  const key = "GET /late/master.txt";
  assert.deepEqual(await settle("/late-video", [key]), { [key]: 1 }, "sayfa açıkken yalnızca oynatıcının isteği");
  const streams = await readStreams();
  assert.deepEqual(streams.map((s) => s.url), [`http://127.0.0.1:${port}/late/master.txt`]);
  assert.equal(streams[0].playlist.type, "master");
  assert.equal(hits.get(key), 2, "menü açılınca bir kez okundu");
  assert.deepEqual(cookies.get(key), ["session=gizli", ""], "sayfanın isteği çerezli, eklentininki çerezsiz");
});
