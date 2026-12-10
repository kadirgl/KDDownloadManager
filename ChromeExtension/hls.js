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

// Bazı siteler listeyi resim, stil ya da sayfa kılığında sunuyor ("master.png", "index.css", türü "image/png" ya da
// "text/html"). Sayfa bunları <img> ya da <link> ile değil oynatıcının XHR/fetch isteğiyle aldığında (webRequest'te
// "xmlhttprequest") liste olabilirler; içeriklerinin ilk baytlarına bakılır (readPlaylist yalnızca başını okur, liste
// değilse bırakır). JSON API'leri sayılmaz: her API çağrısını yeniden istemek gereksiz yük olurdu.
const DISGUISE_EXTENSIONS = new Set([
  "png", "jpg", "jpeg", "gif", "webp", "avif", "bmp", "ico", "svg", "css", "js", "html", "htm", "xml", "woff", "woff2", "ttf",
  "dat", "bin", "data",
]);
const DISGUISE_TYPES = /^(?:image\/[\w.+-]+|text\/(?:html|css|javascript|xml)|application\/(?:javascript|x-javascript|xml)|font\/[\w.+-]+)$/;

const header = (headers, name) => headers.find((h) => h.name.toLowerCase() === name)?.value ?? "";

// Uzun yoklama (long polling) kanalları: sunucu yanıtı açık tutup olay geldikçe yazıyor ve oturumda tek bir bekleyen
// istek kabul ediyor. Aynı adresi ikinci kez istemek sayfanın kendi bağlantısını koparıyordu (Google'ın WebChannel'ı:
// Gemini "Bir hata oluştu", Gmail, Docs; Socket.IO, SignalR, SockJS, CometD). Bunlar hiçbir zaman video listesi değil.
export function isLongPoll(url) {
  let parsed;
  try {
    parsed = typeof url === "string" ? new URL(url) : url;
  } catch {
    return false;
  }
  const query = parsed.searchParams;
  // WebChannel / BrowserChannel: ?VER=8&RID=…&SID=…&TYPE=xmlhttp
  if (query.has("RID") && (query.has("VER") || query.has("SID"))) return true;
  if (/^(?:xmlhttp|longpoll)$/i.test(query.get("TYPE") ?? "")) return true;
  // Socket.IO / Engine.IO (?transport=polling), SignalR (?transport=longPolling)
  if (/^(?:polling|longpolling)$/i.test(query.get("transport") ?? "")) return true;
  return /\/(?:socket\.io|engine\.io|signalr|sockjs|cometd|bayeux)(?:\/|$)|\/(?:xhr_streaming|xhr_send|longpoll)$/i
    .test(parsed.pathname);
}

// Bir ağ yanıtı içeriğine bakılması gereken bir HLS listesi olabilir mi (uzantısı ya da türü belli olmayanlar).
// `requestType`: webRequest'in istek türü; "xmlhttprequest" ise (oynatıcının XHR/fetch'i) kılıklı adlar da sayılır.
// Arka plan bunu yalnızca GET isteklerinde ve videosu ya da sesi olan çerçevelerde sorar (background.js).
export function mightBePlaylist(url, headers = [], requestType = "") {
  let parsed;
  try {
    parsed = new URL(url);
  } catch {
    return false;
  }
  if (!/^https?:$/.test(parsed.protocol)) return false;
  if (isLongPoll(parsed)) return false;
  const length = Number(header(headers, "content-length"));
  if (length > MAX_PLAYLIST_BYTES) return false;
  const file = parsed.pathname.split("/").pop() ?? "";
  const extension = file.includes(".") ? file.split(".").pop().toLowerCase() : "";
  const type = header(headers, "content-type").split(";")[0].trim().toLowerCase();
  if (MAYBE_EXTENSIONS.has(extension) && MAYBE_TYPES.has(type)) return true;
  if (requestType !== "xmlhttprequest") return false;
  const extensionOk = MAYBE_EXTENSIONS.has(extension) || DISGUISE_EXTENSIONS.has(extension);
  const typeOk = MAYBE_TYPES.has(type) || DISGUISE_TYPES.test(type);
  return extensionOk && typeOk;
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

// Bir #EXT-X-KEY / #EXT-X-SESSION-KEY satırının öznitelikleri DRM mi gösteriyor. Standart HLS şifrelemesi
// (METHOD=AES-128, anahtar düz bir adresten) DRM değildir: yt-dlp anahtarı indirip parçaları kendisi çözer.
// SAMPLE-AES (FairPlay'in ve Widevine'ın HLS'teki yöntemi), anahtarı bir DRM sisteminden isteyen KEYFORMAT'lar
// (Widevine, PlayReady, FairPlay) ve "skd://" anahtarları korumalıdır; bunlar indirilemez.
export function isProtectedKey(attributes) {
  const method = String(attributes.METHOD ?? "").toUpperCase();
  if (!method || method === "NONE") return false;
  if (method !== "AES-128") return true;
  const format = String(attributes.KEYFORMAT ?? "identity").toLowerCase();
  return format !== "identity" || /^skd:/i.test(attributes.URI ?? "");
}

// DASH manifestosu DRM'li mi: <ContentProtection> içeren her MPD şifreli (CENC); yt-dlp bunları indiremiyor.
export function isProtectedManifest(text) {
  return typeof text === "string" && /<(?:\w+:)?ContentProtection\b/.test(text);
}

// Altyazı parçalarının uzantıları: parçalarının hepsi böyle olan medya listesi video değil, altyazı listesi.
const SUBTITLE_EXTENSIONS = new Set(["vtt", "webvtt", "srt", "ttml", "dfxp", "ass", "ssa", "sub"]);

function extensionOf(uri, baseUrl) {
  try {
    const file = new URL(uri, baseUrl).pathname.split("/").pop() ?? "";
    return file.includes(".") ? file.split(".").pop().toLowerCase() : "";
  } catch {
    return "";
  }
}

// Liste içeriği → ana liste ya da medya listesi; HLS değilse null. `drm`: liste DRM'li bir anahtar gösteriyor.
// Medya listesinde `subtitles`: parçalarının hepsi altyazı (.vtt, .srt…); böyle bir liste video olarak sunulmaz.
//   master: { type: "master", variants: [{ url, bandwidth, width, height, codecs, audio }],
//             audio: [{ url, group, name, language, default }], subtitles: [{ url, name, language }], drm }
//   media:  { type: "media", duration, segments, drm }
export function parsePlaylist(text, baseUrl) {
  if (!isPlaylistText(text)) return null;
  const lines = text.replace(/^﻿/, "").split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
  const variants = [];
  const audio = [];
  const subtitles = [];
  let duration = 0;
  let segments = 0;
  let pending = null;
  let drm = false;
  let subtitleSegments = 0;
  let afterInf = false;
  for (const line of lines) {
    const key = line.match(/^#EXT-X-(?:SESSION-)?KEY:(.*)$/);
    if (key) {
      drm ||= isProtectedKey(parseAttributes(key[1]));
    } else if (line.startsWith("#EXT-X-STREAM-INF:")) {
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
      afterInf = true;
    } else if (!line.startsWith("#") && afterInf) {
      if (SUBTITLE_EXTENSIONS.has(extensionOf(line, baseUrl))) subtitleSegments++;
      afterInf = false;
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
  if (variants.length) return { type: "master", variants, audio, subtitles, drm };
  const media = { type: "media", duration: Math.round(duration), segments, drm };
  return segments > 0 && subtitleSegments === segments ? { ...media, subtitles: true } : media;
}

// Ana listenin gösterdiği bütün alt listeler (kaliteler, ses, altyazı).
export function childUrls(playlist) {
  if (playlist?.type !== "master") return [];
  return [...playlist.variants, ...playlist.audio, ...playlist.subtitles].map((p) => p.url).filter(Boolean);
}

// Akış DRM'li mi: kendi listesi ya da (ana listeyse) alt listelerinden biri DRM'li bir anahtar gösterdi.
const isDrm = (stream) => Boolean(stream?.drm || stream?.playlist?.drm);

// Sayfada yakalanan akışlar → menüde gösterilecekler: ana listelerin alt listeleri çıkarılır, ana listeler
// öne alınır. Alt listelerden öğrenilen süre ve DRM bilgisi ana listeye taşınır (anahtar çoğu zaman alt listede).
export function groupStreams(streams) {
  const masters = streams.filter((s) => s.playlist?.type === "master");
  const children = new Map();
  for (const master of masters) for (const url of childUrls(master.playlist)) children.set(url, master);
  const durations = new Map();
  const protectedOwners = new Set();
  for (const stream of streams) {
    const owner = children.get(stream.url);
    if (!owner) continue;
    if (stream.playlist?.type === "media" && stream.playlist.duration && !durations.has(owner.url)) {
      durations.set(owner.url, stream.playlist.duration);
    }
    if (isDrm(stream)) protectedOwners.add(owner.url);
  }
  const visible = streams.filter((s) => !children.has(s.url));
  const ordered = [...visible.filter((s) => s.playlist?.type === "master"), ...visible.filter((s) => s.playlist?.type !== "master")];
  return ordered.map((s) => {
    const duration = durations.get(s.url) ?? s.duration;
    let result = duration && !s.duration ? { ...s, duration } : s;
    if (protectedOwners.has(s.url) && !result.drm) result = { ...result, drm: true };
    return result;
  });
}

// Yakalanan bir akışı sekmenin listesine ekler; liste değişmediyse null. Bir ana listenin alt listesi ayrı
// video olarak eklenmez (yalnızca süresi ve DRM bilgisi ana listeye geçer); ana liste gelince önceden eklenmiş alt
// listeleri çıkarılır. Aynı adres önce türü belli olmadan, sonra içeriği okunarak gelebilir.
export function addStream(streams, stream, limit = 15) {
  let list = [...streams];
  const known = list.find((s) => s.url === stream.url);
  if (known) {
    if (!stream.playlist || known.playlist) return null;
    list = list.filter((s) => s !== known);
  }
  const owner = list.find((s) => s.playlist?.type === "master" && childUrls(s.playlist).includes(stream.url));
  if (owner) {
    const patch = {};
    if (!owner.duration && stream.playlist?.duration) patch.duration = stream.playlist.duration;
    if (!owner.drm && isDrm(stream)) patch.drm = true;
    if (!Object.keys(patch).length) return null;
    return list.map((s) => (s === owner ? { ...s, ...patch } : s));
  }
  let added = stream;
  if (stream.playlist?.type === "master") {
    const children = new Set(childUrls(stream.playlist));
    const known = list.filter((s) => children.has(s.url));
    const duration = known.find((s) => s.playlist?.duration)?.playlist.duration;
    if (duration && !stream.duration) added = { ...added, duration };
    if (!isDrm(added) && known.some(isDrm)) added = { ...added, drm: true };
    list = list.filter((s) => !children.has(s.url));
  }
  return trim([added, ...list], limit);
}

// Sınır aşılınca önce en eski tek dosyalar düşer, listeler (HLS/DASH) kalır: oynatıcının XHR'la aldığı ".mp4"
// adlı parçalar da tek dosya gibi görünüyor ve çoğalınca asıl listeyi dışarı itiyordu.
function trim(list, limit) {
  const result = [...list];
  for (let i = result.length - 1; result.length > limit && i >= 0; i--) {
    if (result[i].kind === "file") result.splice(i, 1);
  }
  return result.slice(0, limit);
}

// Yanıtın gövdesi HLS listesiyse metni, değilse null. Önce yalnızca başı okunur: liste değilse (kılıklı bir video
// parçası, gerçek bir resim) indirme orada kesilir; listeyse en fazla MAX_PLAYLIST_BYTES.
export async function playlistBody(response) {
  if (!response.ok || Number(response.headers.get("content-length")) > MAX_PLAYLIST_BYTES || !response.body) return null;
  const reader = response.body.getReader();
  const chunks = [];
  let size = 0;
  let checked = false;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      size += value.byteLength;
      if (!checked && size >= 64) {
        checked = true;
        if (!isPlaylistText(new TextDecoder().decode(concat(chunks, size).subarray(0, 64)))) return null;
      }
      if (size > MAX_PLAYLIST_BYTES) return null;
    }
  } finally {
    reader.cancel().catch(() => {});
  }
  const text = new TextDecoder().decode(concat(chunks, size));
  return isPlaylistText(text) ? text : null;
}

function concat(chunks, size) {
  const all = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    all.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return all;
}

// Bir adresin içeriğini okur; HLS listesiyse metni, değilse (ya da çok büyükse, okunamazsa) null.
export async function readPlaylist(url, { fetcher = fetch, timeout = 5000, init = {} } = {}) {
  return playlistBody(await fetcher(url, { credentials: "include", signal: AbortSignal.timeout(timeout), ...init }));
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

// Akışın indirme isteğine giden kısa bilgisi: tür, adres, uzantı, boyut ve tarayıcının o akışı isterken gönderdiği
// Referer ve Origin ile isteği yapan çerçevenin (gömülü oynatıcı) adresi; sunucular videoyu çoğu zaman ancak
// oynatıcıdan gelmiş gibi görünen isteklere veriyor.
export function streamInfo(stream) {
  const info = { kind: stream.kind, url: stream.url };
  for (const key of ["extension", "size", "referer", "origin", "documentUrl", "captured"]) {
    if (stream[key]) info[key] = stream[key];
  }
  return info;
}

// Menüde gösterilecek videolar: her biri `stream` (streamInfo), varsa süre, ana listeyse kalite satırları ve ses
// parçaları; DRM'liyse `drm` (menü indirme yerine "korumalı" der).
export function streamChoices(streams) {
  return groupStreams(streams).map((stream) => {
    const duration = stream.duration ?? stream.playlist?.duration ?? null;
    return {
      stream: streamInfo(stream),
      duration,
      qualities: masterQualities(stream.playlist, duration),
      audio: audioTracks(stream.playlist),
      drm: isDrm(stream),
    };
  });
}

// --- Hangi video --------------------------------------------------------------------------------
// Sekmede yakalanan akışlar sayfa adresi değişene kadar birikiyor; X'in akışı gibi sonsuz kaydırılan sayfalarda
// önceden geçilen videolarınkiler de. Sayfadaki buton yalnızca üzerine gelinen videonunkini sunar: videonun
// kapak resminin ve adresinin kimliği (X: amplify_video_thumb/<kimlik> ↔ amplify_video/<kimlik>) akışın
// adresinde geçiyorsa o; geçmiyorsa süresi tutan; o da yoksa süresi bilinmeyenler (elenemez).

const RESOLUTION = /^\d{2,5}x\d{2,5}$/;

// Bir adresin videoya özgü parçaları: uzun sayılar (medya kimliği) ve harf-rakam karışık uzun kimlikler.
export function idTokens(url) {
  let path;
  try {
    const parsed = new URL(url);
    if (!/^https?:$/.test(parsed.protocol)) return [];
    path = parsed.pathname;
  } catch {
    return [];
  }
  const tokens = path.split("/").map((part) => part.replace(/\.[a-z0-9]{2,5}$/i, "")).filter((part) => {
    if (/^\d{8,}$/.test(part)) return true;
    return part.length >= 8 && /^[\w-]+$/.test(part) && /\d/.test(part) && /[a-z]/i.test(part) && !RESOLUTION.test(part);
  });
  return [...new Set(tokens)];
}

const withoutQuery = (url) => {
  try {
    const parsed = new URL(url);
    return parsed.origin + parsed.pathname;
  } catch {
    return url;
  }
};

// Aynı adres (sorgu parametreleri farklı da olsa) bir kez; eksik süre ve boyut öbüründen tamamlanır.
function uniqueChoices(choices) {
  const byPath = new Map();
  for (const choice of choices) {
    const key = withoutQuery(choice.stream.url);
    const known = byPath.get(key);
    if (!known) {
      byPath.set(key, choice);
    } else if (!known.duration && choice.duration) {
      byPath.set(key, {
        ...known, duration: choice.duration, qualities: known.qualities.length ? known.qualities : choice.qualities,
        drm: known.drm || choice.drm,
      });
    } else if (choice.drm && !known.drm) {
      byPath.set(key, { ...known, drm: true });
    }
  }
  return [...byPath.values()];
}

// Aynı videonun farklı adreslerden gelen kopyaları (tür, süre ve kaliteler aynı) bir kez; ilk (en yeni) kalır.
function oncePerVideo(choices) {
  const seen = new Set();
  return choices.filter((choice) => {
    const key = [choice.stream.kind, choice.duration ?? "", choice.qualities.map((q) => q.height).join(",")].join("|");
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

const closeDuration = (a, b) => Math.abs(a - b) <= Math.max(2, b * 0.02);

// Videoya ait olduğu bilinen akışlar: kimliği ya da adresi tutanlar; yoksa süresi tutanlar.
function matchVideo(choices, video) {
  const urls = new Set((video.urls ?? []).filter(Boolean));
  const tokens = new Set([...urls].flatMap(idTokens));
  const byId = choices.filter((c) => urls.has(c.stream.url) || idTokens(c.stream.url).some((t) => tokens.has(t)));
  if (byId.length) return { by: "id", list: oncePerVideo(byId) };
  const duration = Number(video.duration);
  if (!Number.isFinite(duration) || duration <= 0) return { by: null, list: [] };
  return { by: "duration", list: choices.filter((c) => c.duration && closeDuration(c.duration, duration)) };
}

// Sayfadaki butonun menüsü: `video` { urls (kapak resmi, adresi), duration } üzerine gelinen video; yoksa
// (bilgisi alınamadıysa) yakalananların hepsi, aynı adres bir kez. Süresi tutan birden fazla akıştan yalnızca
// en yenisi (o sırada oynayan) kalır.
export function choicesForVideo(choices, video) {
  const unique = uniqueChoices(choices);
  if (!video) return unique;
  const { by, list } = matchVideo(unique, video);
  if (by === "id") return list;
  if (by === "duration") return list.length ? list.slice(0, 1) : unique.filter((c) => !c.duration);
  return unique;
}

// Açılır pencere: sayfada şu an olan videolara (`videos`) ait akışlar; hiçbiri tanınmıyorsa (gömülü oynatıcı)
// hepsi, aynı adres bir kez.
export function choicesForPage(choices, videos) {
  const unique = uniqueChoices(choices);
  const keep = new Set();
  for (const video of videos ?? []) {
    if (video) for (const choice of matchVideo(unique, video).list) keep.add(choice);
  }
  return keep.size ? unique.filter((c) => keep.has(c)) : unique;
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

// Sitelerin başlığın başına koyduğu okunmamış bildirim sayısı: "(5) Ana Sayfa / X", "(12+) Facebook".
const withoutCount = (title) => normalized(title).replace(/^\(\d+\+?\)\s*/, "");

// "Film Adı izle | SiteAdı" → "Film Adı"; "SiteAdı - Film Adı" → "Film Adı". Sitenin adına benzeyen parçalar
// baştan ve sondan atılır.
export function cleanTitle(title, { host, siteName } = {}) {
  title = withoutCount(title);
  let parts = normalized(title).split(SEPARATORS).map(normalized).filter(Boolean);
  while (parts.length > 1 && looksLikeSite(parts[parts.length - 1], host, siteName)) parts.pop();
  while (parts.length > 1 && looksLikeSite(parts[0], host, siteName)) parts.shift();
  let result = parts.join(" - ");
  if (parts.length === 1 && looksLikeSite(result, host, siteName) && !siteName) result = normalized(title);
  return result.replace(WATCH_WORDS, "").trim() || normalized(title);
}

// Oynatıcıların ve sayfaların "başlık yok" anlamına gelen başlıkları.
const MEANINGLESS = /^(?:(?:embedded )?video|player|untitled|loading\.*|watch|home|index|master|playlist|embed|iframe|null|undefined|jw ?player|video\.?js|plyr|clappr|hls)$/i;

function useful(title, context) {
  const text = normalized(title);
  if (text.length < 2 || MEANINGLESS.test(text) || /^https?:\/\//i.test(text)) return null;
  const cleaned = cleanTitle(text, context);
  return MEANINGLESS.test(cleaned) || looksLikeSite(cleaned, context.host, context.siteName) ? null : cleaned;
}

// Sayfanın ve oynatıcının bilgilerinden videonun adı. Sıra: gönderinin metni (postTitle), oynatıcının bildirdiği başlık (Media Session),
// og:title / twitter:title, JSON-LD'deki video adı, <video>'nun title'ı, sayfanın başlığı (site adı atılmış).
// Oynatıcı gömülü (iframe) ise üst sayfanınkiler de verilir (`top`); gömülü sayfanın kendi başlığı çoğu zaman
// "Player" gibi anlamsız olduğu için önce oynatıcının bildirdiği, sonra üst sayfanın bilgileri denenir.
export function videoTitle(frame = {}, top = null, tabTitle = "") {
  // Gönderinin kendi metni (tweet, Reddit gönderisinin başlığı): sayfanın değil o videonun adı.
  const post = normalized(frame.postTitle);
  if (post.length >= 2) return post;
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
