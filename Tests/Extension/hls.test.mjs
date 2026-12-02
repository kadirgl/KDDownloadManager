// HLS listelerinin tanınması, gruplanması ve videonun adı (ChromeExtension/hls.js).
// Siteler listeleri ".txt" adıyla ve "text/plain" türüyle de sunuyor; yerel bir sunucu böyle bir video sunar:
// bir ana liste (iki kalite, iki ses parçası: dublaj ve orijinal, bir altyazı) ve alt listeleri.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "ChromeExtension");
const hls = await import(pathToFileURL(join(root, "hls.js")).href);

const media = (count, extension = "ts") => [
  "#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:6", "#EXT-X-PLAYLIST-TYPE:VOD",
  ...Array.from({ length: count }, (_, i) => `#EXTINF:6.000,\nseg_${i}.${extension}`),
  "#EXT-X-ENDLIST",
].join("\n");

const MASTER = `#EXTM3U
#EXT-X-INDEPENDENT-SEGMENTS
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Türkçe Dublaj",LANGUAGE="tr",DEFAULT=YES,AUTOSELECT=YES,URI="sublist_aud1.txt"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Original",LANGUAGE="en",DEFAULT=NO,AUTOSELECT=YES,URI="sublist_aud2.txt"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Türkçe",LANGUAGE="tr",URI="sublist_sub.txt"
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.64001e,mp4a.40.2",AUDIO="aud",SUBTITLES="subs"
sublist_1.txt
#EXT-X-STREAM-INF:BANDWIDTH=2400000,AVERAGE-BANDWIDTH=2000000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",AUDIO="aud",SUBTITLES="subs"
sublist_2.txt
`;

const FILES = {
  "/film/master.txt": MASTER,
  "/film/sublist_1.txt": media(100),
  "/film/sublist_2.txt": media(100),
  "/film/sublist_aud1.txt": media(100, "aac"),
  "/film/sublist_aud2.txt": media(100, "aac"),
  "/film/sublist_sub.txt": media(100, "vtt"),
  // Liste olmayan bir metin dosyası ve BOM'lu bir liste.
  "/notes.txt": "Bu bir liste değil.\n#EXTM3U ortada",
  "/bom/index": "﻿#EXTM3U\n#EXTINF:4,\na.ts\n",
};

let server;
let base;
before(async () => {
  server = createServer((request, response) => {
    const body = FILES[new URL(request.url, "http://x").pathname];
    if (body === undefined) {
      response.writeHead(404).end();
      return;
    }
    response.writeHead(200, { "Content-Type": "text/plain; charset=utf-8" }).end(body);
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const textPlain = [{ name: "Content-Type", value: "text/plain; charset=utf-8" }];

// Arka planın yaptığı gibi: yanıt liste olabilir mi, içeriği okunur, ayrıştırılır ve sekmenin listesine eklenir.
async function capture(streams, path) {
  const url = base + path;
  if (!hls.mightBePlaylist(url, textPlain)) return streams;
  const text = await hls.readPlaylist(url);
  const playlist = text ? hls.parsePlaylist(text, url) : null;
  if (!playlist) return streams;
  const kept = playlist.type === "master" ? playlist : { type: "media", duration: playlist.duration };
  return hls.addStream(streams, { kind: "hls", url, playlist: kept }) ?? streams;
}

test("liste içeriğinden tanınır: .txt, text/plain, BOM; liste olmayan metin sayılmaz", async () => {
  assert.ok(hls.mightBePlaylist(`${base}/film/master.txt`, textPlain));
  assert.ok(hls.mightBePlaylist("https://cdn.x/hls/playlist", []));
  assert.ok(!hls.mightBePlaylist("https://cdn.x/app.js", textPlain), "betikler okunmaz");
  assert.ok(!hls.mightBePlaylist("https://cdn.x/api/list", [{ name: "Content-Type", value: "application/json" }]));
  assert.ok(!hls.mightBePlaylist("https://cdn.x/big.txt", [...textPlain, { name: "Content-Length", value: String(50 * 1048576) }]));
  assert.ok(!hls.mightBePlaylist("blob:https://x/1", []));
  assert.equal(await hls.readPlaylist(`${base}/notes.txt`), null);
  assert.equal(await hls.readPlaylist(`${base}/yok.txt`), null);
  assert.equal(hls.parsePlaylist(await hls.readPlaylist(`${base}/bom/index`), `${base}/bom/index`).type, "media");
});

test("ana liste: kaliteler, ses parçaları ve altyazı; adresler ana listeye göre çözülür", async () => {
  const url = `${base}/film/master.txt`;
  const playlist = hls.parsePlaylist(await hls.readPlaylist(url), url);
  assert.equal(playlist.type, "master");
  assert.deepEqual(playlist.variants.map((v) => [v.height, v.bandwidth, v.url]), [
    [360, 800000, `${base}/film/sublist_1.txt`],
    [720, 2000000, `${base}/film/sublist_2.txt`],
  ]);
  assert.deepEqual(playlist.audio.map((a) => [a.name, a.language, a.default, a.url]), [
    ["Türkçe Dublaj", "tr", true, `${base}/film/sublist_aud1.txt`],
    ["Original", "en", false, `${base}/film/sublist_aud2.txt`],
  ]);
  assert.deepEqual(playlist.subtitles.map((s) => s.url), [`${base}/film/sublist_sub.txt`]);
  assert.equal(hls.childUrls(playlist).length, 5);
  assert.deepEqual(hls.parseAttributes('A=1,B="x, y",C=z'), { A: "1", B: "x, y", C: "z" });
});

test("menüde tek video: alt listeler (tek kalite, yalnızca ses, altyazı) ayrı video olarak görünmez", async () => {
  // Oynatıcının sırası: ana liste, seçtiği kalite ve ses, altyazı.
  let streams = [];
  for (const path of ["/film/master.txt", "/film/sublist_2.txt", "/film/sublist_aud1.txt", "/film/sublist_aud2.txt", "/film/sublist_sub.txt"]) {
    streams = await capture(streams, path);
  }
  assert.deepEqual(streams.map((s) => s.url), [`${base}/film/master.txt`]);
  const [choice, ...rest] = hls.streamChoices(streams);
  assert.equal(rest.length, 0);
  assert.equal(choice.duration, 600, "süre alt listeden alınır");
  assert.deepEqual(choice.qualities, [
    { height: 720, quality: "720", size: 150_000_000 },
    { height: 360, quality: "360", size: 60_000_000 },
  ]);
  assert.deepEqual(choice.audio, [
    { name: "Türkçe Dublaj", language: "tr", default: true },
    { name: "Original", language: "en", default: false },
  ]);
  assert.deepEqual(choice.stream, { kind: "hls", url: `${base}/film/master.txt`, extension: undefined, size: undefined });
});

test("alt listeler ana listeden önce okunursa ana liste gelince çıkarılır", async () => {
  let streams = [];
  for (const path of ["/film/sublist_aud2.txt", "/film/sublist_1.txt", "/film/master.txt", "/film/sublist_2.txt"]) {
    streams = await capture(streams, path);
  }
  assert.deepEqual(streams.map((s) => s.url), [`${base}/film/master.txt`]);
  assert.equal(streams[0].duration, 600);
  // Aynı liste yeniden gelirse (canlı yayın, oynatıcı yeniden istedi) liste değişmez.
  assert.equal(hls.addStream(streams, { kind: "hls", url: `${base}/film/master.txt`, playlist: streams[0].playlist }), null);
});

test("gruplama: ana listeler öne, başka akışlar kalır; sınır aşılmaz", () => {
  const master = { kind: "hls", url: "https://c/m.txt", playlist: hls.parsePlaylist(MASTER, "https://c/m.txt") };
  const child = { kind: "hls", url: "https://c/sublist_1.txt", playlist: { type: "media", duration: 90 } };
  const file = { kind: "file", url: "https://c/trailer.mp4", size: 5e6, extension: "mp4" };
  const lone = { kind: "hls", url: "https://other/live.m3u8", playlist: { type: "media", duration: 0 } };
  const grouped = hls.groupStreams([file, child, lone, master]);
  assert.deepEqual(grouped.map((s) => s.url), ["https://c/m.txt", "https://c/trailer.mp4", "https://other/live.m3u8"]);
  assert.equal(grouped[0].duration, 90);
  let list = [];
  for (let i = 0; i < 30; i++) list = hls.addStream(list, { kind: "file", url: `https://c/${i}.mp4` }, 15);
  assert.equal(list.length, 15);
  assert.equal(list[0].url, "https://c/29.mp4");
});

test("kalite basamağı ve basamak dışı yükseklikler (540p tam yüksekliğiyle gider)", () => {
  assert.equal(hls.qualityFor(1080), 1080);
  assert.equal(hls.qualityFor(1036), 1080);
  assert.equal(hls.qualityFor(540), 480);
  assert.equal(hls.qualityFor(240), null);
  const playlist = hls.parsePlaylist(`#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=960x540
a.txt
#EXT-X-STREAM-INF:BANDWIDTH=2,RESOLUTION=960x540
b.txt
#EXT-X-STREAM-INF:BANDWIDTH=3,RESOLUTION=426x240
c.txt
#EXT-X-STREAM-INF:BANDWIDTH=4
d.txt`, "https://c/x");
  assert.deepEqual(hls.masterQualities(playlist, null), [
    { height: 540, quality: "480", size: null },
    { height: 240, quality: "auto", size: null },
  ]);
  // Tek ses parçası varsayılan sayılır; parçası olmayan listede seçim yok.
  assert.deepEqual(hls.audioTracks(playlist), []);
  const single = hls.parsePlaylist('#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Main",URI="x.txt"\n#EXT-X-STREAM-INF:BANDWIDTH=1,AUDIO="a"\nv.txt', "https://c/");
  assert.deepEqual(hls.audioTracks(single), [{ name: "Main", language: "", default: true }]);
});

test("sayfa başlığından site adı ve 'izle' gibi kuyruklar atılır", () => {
  const host = "www.ornekfilm.com";
  assert.equal(hls.cleanTitle("Noel Baba'nın Torbası izle | ÖrnekFilm", { host }), "Noel Baba'nın Torbası");
  assert.equal(hls.cleanTitle("ÖrnekFilm - Noel Baba'nın Torbası (2025) Full HD izle", { host }), "Noel Baba'nın Torbası (2025)");
  assert.equal(hls.cleanTitle("Konferans: Açılış · Kanal X", { host: "kanalx.tv" }), "Konferans: Açılış");
  assert.equal(hls.cleanTitle("Star Wars: Episode IV - A New Hope", { host: "example.com" }), "Star Wars: Episode IV - A New Hope");
  assert.equal(hls.cleanTitle("Big Buck Bunny — Blender Studio", { host: "studio.blender.org", siteName: "Blender Studio" }), "Big Buck Bunny");
  assert.equal(hls.cleanTitle("ÖrnekFilm", { host }), "ÖrnekFilm", "yalnızca site adıysa olduğu gibi kalır");
});

test("videonun adı: oynatıcı başlığı > og:title > JSON-LD > sayfa başlığı; gömülü oynatıcıda üst sayfanınki", () => {
  const top = {
    host: "www.ornekfilm.com", title: "Noel Baba'nın Torbası izle | ÖrnekFilm", ogTitle: "", twitterTitle: "", siteName: "",
    ldName: "", videoTitle: "", mediaTitle: "",
  };
  const frame = { host: "player.cdn.net", title: "Player", ogTitle: "", ldName: "", videoTitle: "", mediaTitle: "" };
  assert.equal(hls.videoTitle(frame, top, top.title), "Noel Baba'nın Torbası");
  assert.equal(hls.videoTitle({ ...frame, mediaTitle: "Bölüm 3 - Kar" }, top), "Bölüm 3 - Kar");
  assert.equal(hls.videoTitle({ ...top, ogTitle: "Noel Baba'nın Torbası (2025) | ÖrnekFilm" }), "Noel Baba'nın Torbası (2025)");
  assert.equal(hls.videoTitle({ ...top, title: "ÖrnekFilm", ldName: "Dizi - Bölüm 1" }), "Dizi - Bölüm 1");
  // Hiçbir şey anlamlı değilse null (eklenti site adından bir ad verir).
  assert.equal(hls.videoTitle({ host: "x.com", title: "Video" }, null, "x.com"), null);
  assert.equal(hls.safeName('Maç: "Özet" / 2026'), "Maç Özet 2026");
});
