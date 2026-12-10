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
  assert.deepEqual(choice.stream, { kind: "hls", url: `${base}/film/master.txt` });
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

// --- Hangi video: sayfadaki buton yalnızca üzerine gelinen videoyu sunar ---------------------------------
// X'in akışı gibi sonsuz kaydırılan sayfalarda adres değişmiyor; sekmede önceden geçilen videoların akışları da
// birikiyor. Gerçek X adresleri gibi: ana liste video.twimg.com/amplify_video/<kimlik>/pl/…, kapak resmi
// pbs.twimg.com/amplify_video_thumb/<kimlik>/img/…; aynı ana liste bazen farklı sorgu parametresiyle iki kez gelir.
const X_MASTER = (id) => hls.parsePlaylist(`#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2176000,RESOLUTION=720x1280
/amplify_video/${id}/pl/avc1/720x1280/Hq9.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=950000,RESOLUTION=480x852
/amplify_video/${id}/pl/avc1/480x852/Lq2.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=632000,RESOLUTION=320x568
/amplify_video/${id}/pl/avc1/320x568/Mq7.m3u8`, `https://video.twimg.com/amplify_video/${id}/pl/x.m3u8`);
const OLD = "1863200000000000001"; // Önceden kaydırılıp geçilen tweet'in videosu (0:14).
const NOW = "1863300000000000002"; // Üzerine gelinen tweet'in videosu (0:14).
const OTHER = "1863400000000000003"; // Akışta oynamış başka bir video (0:41).
const feed = () => {
  let list = [];
  const add = (stream) => { list = hls.addStream(list, stream) ?? list; };
  for (const [id, duration] of [[OLD, 14], [OTHER, 41], [NOW, 14]]) {
    add({ kind: "hls", url: `https://video.twimg.com/amplify_video/${id}/pl/Tu7Vh.m3u8?tag=16&v=1`, playlist: X_MASTER(id) });
    add({ kind: "hls", url: `https://video.twimg.com/amplify_video/${id}/pl/avc1/720x1280/Hq9.m3u8`, playlist: { type: "media", duration } });
  }
  // Aynı video ikinci kez, farklı sorguyla.
  add({ kind: "hls", url: `https://video.twimg.com/amplify_video/${NOW}/pl/Tu7Vh.m3u8?tag=16&v=2`, playlist: X_MASTER(NOW) });
  return hls.streamChoices(list);
};
const xVideo = (id, duration = 14.2) => ({
  urls: [`https://pbs.twimg.com/amplify_video_thumb/${id}/img/Zx81kQ.jpg`, "blob:https://x.com/3f2a"],
  duration,
});

test("X akışı: menüde yalnızca üzerine gelinen video, bir kez (geçilen ve aynı videonun ikinci adresi yok)", () => {
  const all = feed();
  assert.ok(all.length >= 3, "sekmede birden fazla video birikmiş");
  const picked = hls.choicesForVideo(all, xVideo(NOW));
  assert.equal(picked.length, 1);
  assert.match(picked[0].stream.url, new RegExp(`/amplify_video/${NOW}/`));
  assert.deepEqual(picked[0].qualities.map((q) => q.height), [1280, 852, 568]);
  assert.equal(picked[0].duration, 14);
  // Eski tweet'e geri dönülünce onunki.
  assert.match(hls.choicesForVideo(all, xVideo(OLD))[0].stream.url, new RegExp(`/${OLD}/`));
  assert.equal(hls.choicesForVideo(all, xVideo(OLD)).length, 1);
});

test("kimliği eşleşmeyen videoda süreye bakılır; süresi tutmayan akışlar gösterilmez", () => {
  const all = feed();
  // Kapak resmi akış adresiyle ortak bir şey taşımıyor; süre 0:41.
  const byDuration = hls.choicesForVideo(all, { urls: ["https://cdn.example/poster.jpg"], duration: 40.6 });
  assert.equal(byDuration.length, 1);
  assert.match(byDuration[0].stream.url, new RegExp(`/${OTHER}/`));
  // Hiçbir akışla süresi tutmayan video: yakalanan videolar onun değil.
  assert.deepEqual(hls.choicesForVideo(all, { urls: [], duration: 300 }), []);
  // Süresi bilinmeyen akışlar (DASH, doğrudan dosya) elenemez.
  const dash = { stream: { kind: "dash", url: "https://cdn.example/a/manifest.mpd" }, duration: null, qualities: [], audio: [] };
  assert.deepEqual(hls.choicesForVideo([...all, dash], { urls: [], duration: 300 }), [dash]);
  // Videonun bilgisi yoksa (açılır pencere) hepsi, ama aynı adres bir kez.
  assert.equal(hls.choicesForVideo(all, null).length, 3);
});

test("oynatılan videonun doğrudan adresi kendi satırıyla eşleşir", () => {
  const file = (name, size) => ({ stream: { kind: "file", url: `https://cdn.example/v/${name}.mp4`, extension: "mp4", size }, duration: null, qualities: [], audio: [] });
  const choices = [file("kedi-2025", 5e6), file("kopek-2025", 7e6)];
  const picked = hls.choicesForVideo(choices, { urls: ["https://cdn.example/v/kopek-2025.mp4"], duration: 12 });
  assert.deepEqual(picked.map((c) => c.stream.url), ["https://cdn.example/v/kopek-2025.mp4"]);
});

test("açılır pencere: sayfada artık olmayan videoların akışları gösterilmez", () => {
  const all = feed();
  const present = [xVideo(NOW), { urls: [], duration: Number.NaN }];
  assert.deepEqual(hls.choicesForPage(all, present).map((c) => c.stream.url.split("/")[4]), [NOW]);
  // Sayfadaki videolar tanınmıyorsa (gömülü oynatıcı) hepsi.
  assert.equal(hls.choicesForPage(all, [{ urls: [], duration: Number.NaN }]).length, 3);
  assert.equal(hls.choicesForPage(all, null).length, 3);
});

test("adresin videoya özgü parçaları: uzun kimlikler; çözünürlük, kısa ve sıradan parçalar değil", () => {
  assert.deepEqual(hls.idTokens(`https://video.twimg.com/amplify_video/${NOW}/pl/avc1/720x1280/Hq9.m3u8`), [NOW]);
  assert.deepEqual(hls.idTokens(`https://pbs.twimg.com/ext_tw_video_thumb/${OLD}/pu/img/Zx81kQ.jpg`), [OLD]);
  assert.deepEqual(hls.idTokens("https://v.redd.it/k3j9x2b7mq4e1/HLSPlaylist.m3u8?a=1"), ["k3j9x2b7mq4e1"]);
  assert.deepEqual(hls.idTokens("https://cdn.example/hls/2024/12/master.m3u8"), []);
  assert.deepEqual(hls.idTokens("blob:https://x.com/3f2a"), []);
});

test("bildirim sayısı (\"(5) …\") başlıktan atılır; X'in oynatıcı etiketi başlık sayılmaz", () => {
  assert.equal(hls.cleanTitle("(5) #karyağışı - Search / X", { host: "x.com" }), "#karyağışı");
  assert.equal(hls.cleanTitle("(12+) Ana Sayfa", { host: "facebook.com" }), "Ana Sayfa");
  assert.equal(hls.videoTitle({ host: "x.com", title: "(5) #karyağışı - Search / X", videoTitle: "Embedded video" }), "#karyağışı");
  // Gönderinin kendi metni (tweet, Reddit başlığı) sayfanın başlığından önce gelir, olduğu gibi.
  const post = { host: "x.com", title: "(5) Home / X", postTitle: "Kadir - İstanbul'da kar: Boğaz | 3 Aralık" };
  assert.equal(hls.videoTitle(post), "Kadir - İstanbul'da kar: Boğaz | 3 Aralık");
});

// --- DRM ve şifreleme -----------------------------------------------------------------------------

const keyed = (key) => `#EXTM3U\n#EXT-X-TARGETDURATION:6\n${key}\n#EXTINF:6,\nseg0.jpg\n#EXTINF:6,\nseg1\n#EXT-X-ENDLIST\n`;

test("standart AES-128 (düz anahtar adresi) DRM sayılmaz; SAMPLE-AES, Widevine, PlayReady, FairPlay sayılır", () => {
  const drm = (key) => hls.parsePlaylist(keyed(key), "https://cdn.test/v/index.txt").drm;
  assert.equal(drm('#EXT-X-KEY:METHOD=AES-128,URI="https://cdn.test/key.bin",IV=0x0000000000000000000000000000000A'), false);
  assert.equal(drm('#EXT-X-KEY:METHOD=AES-128,URI="k/key",KEYFORMAT="identity"'), false);
  assert.equal(drm("#EXT-X-KEY:METHOD=NONE"), false);
  assert.equal(drm('#EXT-X-KEY:METHOD=SAMPLE-AES,URI="k/key"'), true);
  assert.equal(drm('#EXT-X-KEY:METHOD=SAMPLE-AES-CTR,URI="data:text/plain;base64,AAAA",KEYFORMAT="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"'), true);
  assert.equal(drm('#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://abc",KEYFORMAT="com.apple.streamingkeydelivery"'), true);
  assert.equal(drm('#EXT-X-KEY:METHOD=AES-128,URI="skd://abc"'), true);
  assert.equal(drm('#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="x",KEYFORMAT="com.microsoft.playready"'), true);
  // Uzantısız ve ".jpg" adlı parçalar da sayılır.
  assert.equal(hls.parsePlaylist(keyed("#EXT-X-KEY:METHOD=NONE"), "https://cdn.test/v/index.txt").segments, 2);
});

test("DRM bilgisi alt listeden ana listeye geçer; menüde DRM'li video işaretli", () => {
  const master = { kind: "hls", url: base + "/film/master.txt", playlist: hls.parsePlaylist(MASTER, base + "/film/master.txt") };
  const child = { kind: "hls", url: base + "/film/sublist_1.txt", playlist: { type: "media", duration: 600, drm: true }, drm: true };
  // Ana liste önce, alt liste sonra.
  let streams = hls.addStream([], master);
  streams = hls.addStream(streams, child);
  assert.equal(streams.length, 1);
  assert.equal(streams[0].drm, true);
  assert.equal(hls.streamChoices(streams)[0].drm, true);
  // Alt liste önce, ana liste sonra.
  const reversed = hls.addStream(hls.addStream([], child), master);
  assert.equal(reversed.length, 1);
  assert.equal(hls.streamChoices(reversed)[0].drm, true);
  // Şifresiz video işaretsiz.
  assert.equal(hls.streamChoices(hls.addStream([], master))[0].drm, false);
});

test("DASH: ContentProtection içeren manifesto DRM'li", () => {
  assert.equal(hls.isProtectedManifest('<MPD><Period><AdaptationSet><ContentProtection schemeIdUri="urn:mpeg:dash:mp4protection:2011" value="cenc"/></AdaptationSet></Period></MPD>'), true);
  assert.equal(hls.isProtectedManifest("<MPD><Period><AdaptationSet><Representation/></AdaptationSet></Period></MPD>"), false);
});

test("akışın tarayıcıdan yakalanan Referer/Origin'i ve çerçevesi menüye ve indirme isteğine taşınır", () => {
  const stream = {
    kind: "hls", url: "https://cdn.test/v/master.m3u8", referer: "https://player.test/", origin: "https://player.test",
    documentUrl: "https://player.test/embed/42", captured: true, time: 1, playlist: { type: "media", duration: 60 },
  };
  assert.deepEqual(hls.streamChoices([stream])[0].stream, {
    kind: "hls", url: "https://cdn.test/v/master.m3u8", referer: "https://player.test/", origin: "https://player.test",
    documentUrl: "https://player.test/embed/42", captured: true,
  });
});

// --- Yalnızca altyazının bulunduğu sayfalar ---------------------------------------------------------------
// Bazı oynatıcılar listeyi resim ya da sayfa kılığında alıyor ("master.png", türü "image/png"), parçaları da ".jpg"
// adıyla; altyazı listesi ise sıradan ".m3u8". Eskiden yalnızca altyazı listesi yakalanıyor ve "video" diye
// sunuluyordu.
const typed = (type) => [{ name: "Content-Type", value: type }];

test("kılıklı liste adları yalnızca oynatıcının XHR/fetch isteğinde okunur", () => {
  const xhr = "xmlhttprequest";
  assert.ok(hls.mightBePlaylist("https://cdn.x/v/master.png", typed("image/png"), xhr));
  assert.ok(hls.mightBePlaylist("https://cdn.x/v/index.html", typed("text/html; charset=utf-8"), xhr));
  assert.ok(hls.mightBePlaylist("https://cdn.x/v/list.css", typed("text/css"), xhr));
  assert.ok(hls.mightBePlaylist("https://cdn.x/v/playlist", typed("image/jpeg"), xhr), "uzantısız, resim türünde");
  assert.ok(hls.mightBePlaylist("https://cdn.x/v/x.bin", typed("application/octet-stream"), xhr));
  // Sayfanın kendi resimleri, stilleri, betikleri (<img>, <link>, <script>) okunmaz.
  assert.ok(!hls.mightBePlaylist("https://cdn.x/logo.png", typed("image/png"), "image"));
  assert.ok(!hls.mightBePlaylist("https://cdn.x/site.css", typed("text/css"), "stylesheet"));
  assert.ok(!hls.mightBePlaylist("https://cdn.x/v/master.png", typed("image/png")));
  // JSON API'leri ve büyük yanıtlar XHR'da da okunmaz.
  assert.ok(!hls.mightBePlaylist("https://cdn.x/api/list", typed("application/json"), xhr));
  assert.ok(!hls.mightBePlaylist("https://cdn.x/v/seg.jpg", [...typed("image/jpeg"), { name: "Content-Length", value: String(5 * 1048576) }], xhr));
  // Video türleri liste değil (parça).
  assert.ok(!hls.mightBePlaylist("https://cdn.x/v/seg.jpg", typed("video/mp2t"), xhr));
});

test("parçalarının hepsi altyazı olan medya listesi 'altyazı' diye işaretlenir; video listesi işaretlenmez", () => {
  const url = "https://cdn.x/v/subs.m3u8";
  assert.equal(hls.parsePlaylist(media(4, "vtt"), url).subtitles, true);
  assert.equal(hls.parsePlaylist(media(4, "webvtt"), url).subtitles, true);
  assert.equal(hls.parsePlaylist(media(2, "srt?token=1"), url).subtitles, true, "uzantı sorgudan önce");
  assert.equal(hls.parsePlaylist(media(4, "srt").replaceAll("seg_", "https://subs.y/seg_"), url).subtitles, true);
  assert.equal(hls.parsePlaylist(media(4, "jpg"), url).subtitles, undefined);
  assert.equal(hls.parsePlaylist(media(4, "ts"), url).subtitles, undefined);
  // Karışık (video ve altyazı parçaları) liste video sayılır.
  const mixed = media(2, "ts") + "\n" + media(1, "vtt");
  assert.equal(hls.parsePlaylist(mixed, url).subtitles, undefined);
  assert.equal(hls.parsePlaylist("#EXTM3U\n#EXT-X-ENDLIST\n", url).subtitles, undefined, "boş liste");
});

test("liste okunurken yalnızca başına bakılır: kılıklı büyük bir video parçası baştan kesilir", async () => {
  let sent = 0;
  let cancelled = false;
  const big = new ReadableStream({
    pull(controller) {
      if (sent > 50 * 1048576) return controller.close();
      sent += 65536;
      controller.enqueue(new Uint8Array(65536).fill(0x47));
    },
    cancel() {
      cancelled = true;
    },
  });
  const fetcher = async () => new Response(big, { headers: { "Content-Type": "image/jpeg" } });
  assert.equal(await hls.readPlaylist("https://cdn.x/v/seg.jpg", { fetcher }), null);
  assert.ok(cancelled, "akış kesildi");
  assert.ok(sent < 1048576, `yalnızca baş okundu (${sent} bayt)`);

  // Parça parça gelen gerçek liste (ilk parça 64 bayttan kısa) eksiksiz okunur.
  const text = media(30, "jpg");
  const pieces = [text.slice(0, 10), text.slice(10, 100), text.slice(100)];
  const chunked = new ReadableStream({
    pull(controller) {
      const next = pieces.shift();
      if (next === undefined) controller.close();
      else controller.enqueue(new TextEncoder().encode(next));
    },
  });
  assert.equal(await hls.readPlaylist("https://cdn.x/v/master.png", { fetcher: async () => new Response(chunked) }), text);
});

test("sınır aşılınca önce eski tek dosyalar düşer; yakalanan liste parçaların arasında kaybolmaz", () => {
  const master = { kind: "hls", url: "https://c/master.png", playlist: hls.parsePlaylist(MASTER, "https://c/master.png") };
  let list = hls.addStream([], master, 15);
  for (let i = 0; i < 40; i++) list = hls.addStream(list, { kind: "file", url: `https://c/frag${i}.mp4`, extension: "mp4" }, 15);
  assert.equal(list.length, 15);
  assert.ok(list.some((s) => s.url === "https://c/master.png"), "ana liste kaldı");
  assert.equal(list[0].url, "https://c/frag39.mp4");
});

test("uzun yoklama kanalları (WebChannel, Socket.IO, SignalR…) liste sayılmaz", () => {
  const plain = typed("text/plain; charset=utf-8");
  const xhr = "xmlhttprequest";
  // Gemini'nin canlı bağlantısı (signaler-pa …/channel): el sıkışma ve bekleyen istek.
  const gemini = "https://signaler-pa.clients6.google.com/punctual/multi-watch/channel";
  assert.ok(hls.isLongPoll(`${gemini}?VER=8&gsessionid=g&key=k&RID=54939&CVER=22&zx=a&t=1`));
  assert.ok(hls.isLongPoll(`${gemini}?VER=8&gsessionid=g&key=k&RID=rpc&SID=s&AID=6&CI=0&TYPE=xmlhttp&zx=b&t=1`));
  assert.ok(!hls.mightBePlaylist(`${gemini}?VER=8&RID=rpc&SID=s&AID=6&CI=0&TYPE=xmlhttp&zx=b&t=1`, plain, xhr));
  assert.ok(!hls.mightBePlaylist("https://chat.x/socket.io/?EIO=4&transport=polling&t=P1&sid=abc", plain, xhr));
  assert.ok(!hls.mightBePlaylist("https://chat.x/hub/poll?transport=longPolling&connectionToken=t", plain, xhr));
  assert.ok(!hls.mightBePlaylist("https://chat.x/signalr/poll?id=1", plain, xhr));
  assert.ok(!hls.mightBePlaylist("https://chat.x/sockjs/123/abc/xhr_streaming", plain, xhr));
  assert.ok(!hls.mightBePlaylist("https://chat.x/cometd/connect", plain, xhr));
  // Sıradan liste adresleri etkilenmez (sorgudaki "sid" küçük harfli oturum kimliği WebChannel değil).
  assert.ok(!hls.isLongPoll("https://cdn.x/hls/playlist?sid=abc&token=1"));
  assert.ok(hls.mightBePlaylist("https://cdn.x/hls/playlist?sid=abc&token=1", plain, xhr));
  assert.ok(hls.mightBePlaylist("https://cdn.x/v/master.txt?rid=5", plain, xhr));
});
