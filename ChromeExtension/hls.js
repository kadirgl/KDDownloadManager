// Sayfalarda yakalanan HLS listelerini tanıma, gruplama ve videonun adını bulma. Saf işlevler: arka plan,
// açılır pencere ve testler (Node) kullanıyor.
//
// Siteler listeleri her zaman ".m3u8" adıyla sunmuyor (".txt", uzantısız, "text/plain"); liste içeriğinin
// "#EXTM3U" ile başlamasından tanınır. Bir video çoğu zaman bir ana liste (master: kaliteler, ses ve altyazı
// parçaları) ve onun gösterdiği alt listelerden oluşur. Menüde yalnızca ana liste görünür; alt listeler
// (tek kalite, yalnızca ses, altyazı) ayrı video sayılmaz.

// İçeriğine bakılacak kadar küçük ve türü belirsiz yanıtlar. Liste olabilecek uzantılar: uzantısız, .txt,
// .m3u, betik çıktıları (.php…) ve bazı sitelerin kullandığı .json/.js gibi kılıklar değil (onlar çok sık).
const MAYBE_EXTENSIONS = new Set(["", "txt", "m3u", "m3u8", "php", "asp", "aspx", "jsp", "cgi", "do", "view"]);
const MAYBE_TYPES = new Set([
  "", "text/plain", "application/octet-stream", "binary/octet-stream", "application/x-mpegurl",
  "application/vnd.apple.mpegurl", "audio/mpegurl", "audio/x-mpegurl", "application/mpegurl", "text/x-mpegurl",
]);
export const MAX_PLAYLIST_BYTES = 2 * 1024 * 1024;

const header = (headers, name) => headers.find((h) => h.name.toLowerCase() === name)?.value ?? "";

// Bir ağ yanıtı içeriğine bakılması gereken bir HLS listesi olabilir mi (uzantısı ya da türü belli olmayanlar).
export function mightBePlaylist(url, headers = []) {
  let parsed;
  try {
    parsed = new URL(url);
  } catch {
    return false;
  }
  if (!/^https?:$/.test(parsed.protocol)) return false;
  const file = parsed.pathname.split("/").pop() ?? "";
  const extension = file.includes(".") ? file.split(".").pop().toLowerCase() : "";
  if (!MAYBE_EXTENSIONS.has(extension)) return false;
  const type = header(headers, "content-type").split(";")[0].trim().toLowerCase();
  if (!MAYBE_TYPES.has(type)) return false;
  const length = Number(header(headers, "content-length"));
  return !(length > MAX_PLAYLIST_BYTES);
}

// Metin bir HLS listesi mi (başında BOM ya da boşluk olabilir).
export function isPlaylistText(text) {
  return typeof text === "string" && /^﻿?\s*#EXTM3U/.test(text.slice(0, 64));
}

// `KEY=değer,KEY2="değer, virgüllü"` → { KEY: "değer", KEY2: "değer, virgüllü" }
export function parseAttributes(text) {
  const attributes = {};
  for (const match of String(text).matchAll(/([A-Z0-9-]+)=("[^"]*"|[^,]*)/g)) {
    attributes[match[1]] = match[2].startsWith('"') ? match[2].slice(1, -1) : match[2];
  }
  return attributes;
}

function resolve(uri, base) {
  try {
    return new URL(uri, base).href;
  } catch {
    return null;
  }
}

// Liste içeriği → ana liste ya da medya listesi; HLS değilse null.
//   master: { type: "master", variants: [{ url, bandwidth, width, height, codecs, audio }],
//             audio: [{ url, group, name, language, default }], subtitles: [{ url, name, language }] }
//   media:  { type: "media", duration, segments }
export function parsePlaylist(text, baseUrl) {
  if (!isPlaylistText(text)) return null;
  const lines = text.replace(/^﻿/, "").split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
  const variants = [];
  const audio = [];
  const subtitles = [];
  let duration = 0;
  let segments = 0;
  let pending = null;
  for (const line of lines) {
    if (line.startsWith("#EXT-X-STREAM-INF:")) {
      pending = parseAttributes(line.slice("#EXT-X-STREAM-INF:".length));
    } else if (line.startsWith("#EXT-X-MEDIA:")) {
      const media = parseAttributes(line.slice("#EXT-X-MEDIA:".length));
      const url = media.URI ? resolve(media.URI, baseUrl) : null;
      const track = {
        url, group: media["GROUP-ID"] ?? "", name: media.NAME ?? "", language: media.LANGUAGE ?? "",
        default: media.DEFAULT === "YES",
      };
      if (media.TYPE === "AUDIO") audio.push(track);
      else if (media.TYPE === "SUBTITLES" && url) subtitles.push({ url, name: track.name, language: track.language });
    } else if (line.startsWith("#EXTINF:")) {
      duration += Number.parseFloat(line.slice("#EXTINF:".length)) || 0;
      segments++;
    } else if (!line.startsWith("#") && pending) {
      const url = resolve(line, baseUrl);
      const [width, height] = (pending.RESOLUTION ?? "").split("x").map(Number);
      if (url) {
        variants.push({
          url,
          bandwidth: Number(pending["AVERAGE-BANDWIDTH"] ?? pending.BANDWIDTH) || 0,
          width: width || null,
          height: height || null,
          codecs: pending.CODECS ?? "",
          audio: pending.AUDIO ?? "",
        });
      }
      pending = null;
    }
  }
  if (variants.length) return { type: "master", variants, audio, subtitles };
  return { type: "media", duration: Math.round(duration), segments };
}

// Ana listenin gösterdiği bütün alt listeler (kaliteler, ses, altyazı).
export function childUrls(playlist) {
  if (playlist?.type !== "master") return [];
  return [...playlist.variants, ...playlist.audio, ...playlist.subtitles].map((p) => p.url).filter(Boolean);
}

// Sayfada yakalanan akışlar → menüde gösterilecekler: ana listelerin alt listeleri çıkarılır, ana listeler
// öne alınır. Alt listelerden öğrenilen süre ana listeye taşınır (boyut tahmini için).
export function groupStreams(streams) {
  const masters = streams.filter((s) => s.playlist?.type === "master");
  const children = new Map();
  for (const master of masters) for (const url of childUrls(master.playlist)) children.set(url, master);
  const durations = new Map();
  for (const stream of streams) {
    const owner = children.get(stream.url);
    if (owner && stream.playlist?.type === "media" && stream.playlist.duration && !durations.has(owner.url)) {
      durations.set(owner.url, stream.playlist.duration);
    }
  }
  const visible = streams.filter((s) => !children.has(s.url));
  const ordered = [...visible.filter((s) => s.playlist?.type === "master"), ...visible.filter((s) => s.playlist?.type !== "master")];
  return ordered.map((s) => {
    const duration = durations.get(s.url) ?? s.duration;
    return duration && !s.duration ? { ...s, duration } : s;
  });
}

// Yakalanan bir akışı sekmenin listesine ekler; liste değişmediyse null. Bir ana listenin alt listesi ayrı
// video olarak eklenmez (yalnızca süresi ana listeye geçer); ana liste gelince önceden eklenmiş alt listeleri
// çıkarılır. Aynı adres önce türü belli olmadan, sonra içeriği okunarak gelebilir.
export function addStream(streams, stream, limit = 15) {
  let list = [...streams];
  const known = list.find((s) => s.url === stream.url);
  if (known) {
    if (!stream.playlist || known.playlist) return null;
    list = list.filter((s) => s !== known);
  }
  const owner = list.find((s) => s.playlist?.type === "master" && childUrls(s.playlist).includes(stream.url));
  if (owner) {
    if (owner.duration || !stream.playlist?.duration) return null;
    return list.map((s) => (s === owner ? { ...s, duration: stream.playlist.duration } : s));
  }
  let added = stream;
  if (stream.playlist?.type === "master") {
    const children = new Set(childUrls(stream.playlist));
    const duration = list.find((s) => children.has(s.url) && s.playlist?.duration)?.playlist.duration;
    if (duration && !stream.duration) added = { ...stream, duration };
    list = list.filter((s) => !children.has(s.url));
  }
  return [added, ...list].slice(0, limit);
}

// Bir adresin içeriğini okur; HLS listesiyse metni, değilse (ya da çok büyükse, okunamazsa) null.
export async function readPlaylist(url, { fetcher = fetch, timeout = 5000, init = {} } = {}) {
  const response = await fetcher(url, { credentials: "include", signal: AbortSignal.timeout(timeout), ...init });
  if (!response.ok || Number(response.headers.get("content-length")) > MAX_PLAYLIST_BYTES) return null;
  const text = await response.text();
  return isPlaylistText(text) ? text : null;
}

// Uygulamanın tanıdığı kalite basamakları; formats.js ve VideoFormats ile aynı kural (yüksekliğin %90'ı).
const BUCKETS = [2160, 1440, 1080, 720, 480, 360];
export function qualityFor(height) {
  return BUCKETS.find((h) => height >= Math.trunc(h * 0.9)) ?? null;
}

// Ana listenin menüdeki kalite satırları: her farklı yükseklik bir kez, yüksekten düşüğe; boyut, süre
// biliniyorsa bant genişliğinden tahmin edilir. `height` uygulamaya tam olarak gider (540p gibi basamak
// dışındaki kaliteler de doğru seçilsin), `quality` en yakın basamak.
export function masterQualities(playlist, duration) {
  if (playlist?.type !== "master") return [];
  const best = new Map();
  for (const variant of playlist.variants) {
    if (!variant.height) continue;
    const known = best.get(variant.height);
    if (!known || variant.bandwidth > known.bandwidth) best.set(variant.height, variant);
  }
  return [...best.values()]
    .sort((a, b) => b.height - a.height)
    .map((v) => ({
      height: v.height,
      quality: String(qualityFor(v.height) ?? "auto"),
      size: duration && v.bandwidth ? Math.round((v.bandwidth * duration) / 8) : null,
    }));
}

// Ses parçaları (dublaj, orijinal dil…): aynı ad ve dil bir kez; varsayılan (DEFAULT=YES) işaretli.
// Birden fazla değilse seçtirmeye gerek yok.
export function audioTracks(playlist) {
  if (playlist?.type !== "master") return [];
  const seen = new Set();
  const tracks = [];
  for (const track of playlist.audio) {
    const key = `${track.name}|${track.language}`;
    if (seen.has(key) || (!track.name && !track.language)) continue;
    seen.add(key);
    tracks.push({ name: track.name, language: track.language, default: track.default });
  }
  if (tracks.length && !tracks.some((t) => t.default)) tracks[0].default = true;
  return tracks;
}

// Menüde gösterilecek videolar: her biri `stream` (indirme isteğine giden kısa bilgi: tür, adres, uzantı,
// boyut), varsa süre, ana listeyse kalite satırları ve ses parçaları.
export function streamChoices(streams) {
  return groupStreams(streams).map((stream) => {
    const duration = stream.duration ?? stream.playlist?.duration ?? null;
    return {
      stream: { kind: stream.kind, url: stream.url, extension: stream.extension, size: stream.size },
      duration,
      qualities: masterQualities(stream.playlist, duration),
      audio: audioTracks(stream.playlist),
    };
  });
}

// --- Videonun adı -------------------------------------------------------------------------------

const SEPARATORS = /\s+[|\-–—·•:»]\s+|\s+::\s+/;
// Sayfa başlıklarına sitelerin eklediği "izle", "watch online" gibi kuyruklar.
const WATCH_WORDS = /\s+(?:full\s+)?(?:hd\s+)?(?:izle|watch(?:\s+online)?|online\s+izle|stream(?:ing)?|free)\s*$/i;

function normalized(text) {
  return String(text ?? "").replace(/\s+/g, " ").trim();
}

// Sitenin adı mı: alan adının ana parçasına (www.ornek-site.com → "orneksite") benziyor mu, ya da sitenin
// og:site_name'i mi.
function looksLikeSite(part, host, siteName) {
  // Alan adlarında Türkçe harf olmuyor: "ÖrnekFilm" ile "ornekfilm.com" aynı sayılsın.
  const plain = (s) => normalized(s).toLowerCase().replace(/ı/g, "i").normalize("NFD").replace(/[^\p{L}\p{N}]|\p{M}/gu, "");
  const value = plain(part);
  if (!value) return true;
  if (siteName && value === plain(siteName)) return true;
  const labels = String(host ?? "").toLowerCase().replace(/^www\./, "").split(".");
  const main = plain(labels.length > 1 ? labels[labels.length - 2] : labels[0]);
  const full = plain(labels.join(""));
  return Boolean(main) && (value === main || value === full || value.includes(main) && value.length <= main.length + 6);
}

// "Film Adı izle | SiteAdı" → "Film Adı"; "SiteAdı - Film Adı" → "Film Adı". Sitenin adına benzeyen parçalar
// baştan ve sondan atılır.
export function cleanTitle(title, { host, siteName } = {}) {
  let parts = normalized(title).split(SEPARATORS).map(normalized).filter(Boolean);
  while (parts.length > 1 && looksLikeSite(parts[parts.length - 1], host, siteName)) parts.pop();
  while (parts.length > 1 && looksLikeSite(parts[0], host, siteName)) parts.shift();
  let result = parts.join(" - ");
  if (parts.length === 1 && looksLikeSite(result, host, siteName) && !siteName) result = normalized(title);
  return result.replace(WATCH_WORDS, "").trim() || normalized(title);
}

// Oynatıcıların ve sayfaların "başlık yok" anlamına gelen başlıkları.
const MEANINGLESS = /^(?:video|player|untitled|loading\.*|watch|home|index|master|playlist|embed|iframe|null|undefined|jw ?player|video\.?js|plyr|clappr|hls)$/i;

function useful(title, context) {
  const text = normalized(title);
  if (text.length < 2 || MEANINGLESS.test(text) || /^https?:\/\//i.test(text)) return null;
  const cleaned = cleanTitle(text, context);
  return MEANINGLESS.test(cleaned) || looksLikeSite(cleaned, context.host, context.siteName) ? null : cleaned;
}

// Sayfanın ve oynatıcının bilgilerinden videonun adı. Sıra: oynatıcının bildirdiği başlık (Media Session),
// og:title / twitter:title, JSON-LD'deki video adı, <video>'nun title'ı, sayfanın başlığı (site adı atılmış).
// Oynatıcı gömülü (iframe) ise üst sayfanınkiler de verilir (`top`); gömülü sayfanın kendi başlığı çoğu zaman
// "Player" gibi anlamsız olduğu için önce oynatıcının bildirdiği, sonra üst sayfanın bilgileri denenir.
export function videoTitle(frame = {}, top = null, tabTitle = "") {
  const sources = [frame, top].filter(Boolean);
  const context = (meta) => ({ host: meta.host, siteName: meta.siteName });
  const candidates = [
    ...sources.map((m) => [m.mediaTitle, m]),
    ...sources.flatMap((m) => [[m.ogTitle, m], [m.twitterTitle, m], [m.ldName, m], [m.videoTitle, m]]),
    ...(top ? [[top.title, top], [frame.title, frame]] : [[frame.title, frame]]),
    [tabTitle, top ?? frame],
  ];
  for (const [title, meta] of candidates) {
    const found = title && useful(title, context(meta));
    if (found) return found;
  }
  return null;
}

// Dosya adında olamayan karakterler atılır (uygulama da ayrıca temizliyor), uzunluk sınırlanır.
export function safeName(title, limit = 120) {
  return normalized(String(title ?? "").replace(/[\\/:*?"<>|\u0000-\u001f]+/g, " ")).slice(0, limit).trim();
}
