import {
  QUALITIES, accentColor, describe, fetchFormats, isAppRunning, isDownloadable, isVideoPage, resolveVideoTitle,
  sendStream, sendToApp, streamLabel, t,
} from "./app.js";
import { choicesForPage, streamChoices } from "./hls.js";
import { appStatus, downloadFor, downloadLabel, latestDownloads, openWelcome } from "./install.js";

const status = document.getElementById("status");
const statusText = document.getElementById("status-text");
const intercept = document.getElementById("intercept");
const video = document.getElementById("video");
const videoTile = document.getElementById("video-tile");
const videoTitle = document.getElementById("video-title");
const videoSubtitle = document.getElementById("video-subtitle");
const qualities = document.getElementById("qualities");
const sendPage = document.getElementById("send-page");
const streams = document.getElementById("streams");
const streamList = document.getElementById("stream-list");
const message = document.getElementById("message");
const siteCard = document.getElementById("site-card");
const siteNote = document.getElementById("site-note");
const siteButton = document.getElementById("site-button");

// Sayfadaki menüyle aynı küçük ikonlar (24×24, dolu).
const SVG = "http://www.w3.org/2000/svg";
const PATHS = {
  download: "M12 3a1 1 0 0 1 1 1v9.59l3.3-3.3a1 1 0 1 1 1.4 1.42l-5 5a1 1 0 0 1-1.4 0l-5-5a1 1 0 1 1 1.4-1.42l3.3 3.3V4a1 1 0 0 1 1-1ZM5 19h14a1 1 0 1 1 0 2H5a1 1 0 1 1 0-2Z",
  check: "M20.7 6.3a1 1 0 0 1 0 1.4l-10 10a1 1 0 0 1-1.4 0l-5-5a1 1 0 1 1 1.4-1.4l4.3 4.29 9.3-9.3a1 1 0 0 1 1.4 0Z",
  play: "M8 5.2v13.6a1 1 0 0 0 1.5.86l11-6.8a1 1 0 0 0 0-1.72l-11-6.8A1 1 0 0 0 8 5.2z",
  note: "M19 3.5v11.25a3.25 3.25 0 1 1-2-3V7.6l-8 1.8v7.35a3.25 3.25 0 1 1-2-3V6.5a1 1 0 0 1 .78-.98l10-2.25A1 1 0 0 1 19 4.25Z",
  arrow: "M13.3 5.3a1 1 0 0 1 1.4 0l6 6a1 1 0 0 1 0 1.4l-6 6a1 1 0 0 1-1.4-1.4L17.58 13H4a1 1 0 1 1 0-2h13.58l-4.3-4.3a1 1 0 0 1 0-1.4Z",
  stream: "M4 6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6Zm6 3.2v5.6a.6.6 0 0 0 .9.52l4.6-2.8a.6.6 0 0 0 0-1.04l-4.6-2.8a.6.6 0 0 0-.9.52Z",
};

function icon(name) {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("fill", "currentColor");
  svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(SVG, "path");
  path.setAttribute("d", PATHS[name]);
  svg.append(path);
  return svg;
}

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

const TAGS = { 2160: "4K", 1440: "2K", 1080: "HD" };

function showMessage(text, kind) {
  message.textContent = text;
  message.dataset.kind = kind ?? "";
}

function formatSize(bytes) {
  if (!bytes) return "";
  const mb = bytes / 1048576;
  const gb = (mb / 1024).toLocaleString(chrome.i18n.getUILanguage(), { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  return mb >= 1024 ? `~${gb} GB` : `~${Math.round(mb)} MB`;
}

function formatDuration(seconds) {
  if (!seconds) return "";
  const total = Math.round(seconds);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = String(total % 60).padStart(2, "0");
  return h ? `${h}:${String(m).padStart(2, "0")}:${s}` : `${m}:${s}`;
}

// Uygulamada seçilen vurgu rengi; düğme yazısı koyu ya da beyaz, hangisi daha okunaklıysa (sayfadaki menüyle aynı kural).
function applyAccent(hex) {
  const channel = (i) => {
    const value = parseInt(hex.slice(i, i + 2), 16) / 255;
    return value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  };
  const luminance = 0.2126 * channel(1) + 0.7152 * channel(3) + 0.0722 * channel(5);
  document.documentElement.style.setProperty("--accent", hex);
  // Koyu yazının (#1D1D1F, parlaklığı 0,0124) ve beyazın kontrast oranı karşılaştırılıyor; uygulamadaki kuralla aynı.
  const onAccent = (luminance + 0.05) / 0.0624 >= 1.05 / (luminance + 0.05) ? "#1D1D1F" : "#FFFFFF";
  document.documentElement.style.setProperty("--on-accent", onAccent);
}

// video: adres bilinen bir video sitesi olmasa da yt-dlp ile video olarak indirilsin.
async function send(url, quality, video) {
  const ok = await sendToApp([await describe(url, { referrer: url, quality, video })]);
  showMessage(ok ? t("sentToApp") : t("appUnreachable"), ok ? "ok" : "error");
  return ok;
}

// Bir satır: soldaki işaret, ad (etiketiyle) ve sağda boyut. Tıklanınca `action` çalışır; başarılıysa
// pencere kapanır.
function optionRow({ name, strong, tag, detail, size, selected = false, audio = false, glyph }, action) {
  const button = element("button", "option" + (selected ? " selected" : "") + (audio ? " audio" : ""));
  button.type = "button";
  const mark = element("span", "mark");
  if (selected) mark.append(icon("check"));
  else if (audio) mark.append(icon("note"));
  else if (glyph) mark.append(icon(glyph));
  const label = element("span", "name");
  if (strong) label.append(element("strong", "", strong), document.createTextNode(name ? ` ${name}` : ""));
  else label.textContent = name;
  if (tag) label.append(element("span", "tag", tag));
  if (detail) label.append(element("small", "", detail));
  button.append(mark, label, element("span", "size", size ?? ""));
  button.addEventListener("click", async () => {
    const rows = button.parentElement.querySelectorAll(".option");
    rows.forEach((b) => { b.disabled = true; });
    const ok = await action();
    if (ok) setTimeout(() => window.close(), 900);
    else rows.forEach((b) => { b.disabled = false; });
  });
  return button;
}

function skeleton(rows) {
  return Array.from({ length: rows }, () => element("div", "skeleton"));
}

// Kalite satırlarını çizer; uygulama listeyi veremezse sabit liste kullanılır.
function renderQualities(url, options, video) {
  const rows = [];
  for (const choice of options) {
    const action = () => send(url, choice.quality, video);
    const size = formatSize(choice.size);
    if (choice.quality === "audio") {
      rows.push(element("div", "divider"));
      rows.push(optionRow({ name: t("qualityAudio"), tag: "MP3", size, audio: true }, action));
    } else if (choice.quality === "auto") {
      rows.push(optionRow({ strong: t("qualityAuto"), name: t("qualityRecommended"), size, selected: true }, action));
    } else {
      rows.push(optionRow({ name: `${choice.quality}p`, tag: TAGS[choice.quality], size }, action));
    }
  }
  const footer = element("div", "footer");
  footer.append(icon("arrow"), element("span", "", t("sendsToApp")));
  qualities.replaceChildren(...rows, footer);
}

function showHeader(title, duration) {
  videoTitle.textContent = title;
  videoSubtitle.textContent = [formatDuration(duration), t("chooseQuality")].filter(Boolean).join(" · ");
}

// Video sitesi: kaliteler gelene kadar iskelet; uygulama listeyi veremezse sabit liste.
async function showVideo(url, formatsRequest, title) {
  video.hidden = false;
  showHeader(title || t("videoFallbackTitle"), null);
  qualities.replaceChildren(...skeleton(6));
  const formats = await formatsRequest;
  if (formats?.options?.length) {
    showHeader(formats.title, formats.duration);
    renderQualities(url, formats.options);
  } else {
    renderQualities(url, QUALITIES.map((q) => ({ quality: q.id, size: null })));
  }
}

// Video sitesi olmayan sayfa: yt-dlp sayfada video bulabilirse kaliteleri gösterilir, bulamazsa
// "Bu sayfayı indir" düğmesi. Sayfa oynatırken yakalanan akışlar ayrıca listelenir.
async function showAnyPage(tab, formatsRequest) {
  video.hidden = false;
  showHeader(t("searchingVideo"), null);
  qualities.replaceChildren(...skeleton(3));
  const [formats] = await Promise.all([formatsRequest, showStreams(tab)]);
  if (formats?.options?.length) {
    showHeader(formats.title, formats.duration);
    renderQualities(tab.url, formats.options, true);
    return;
  }
  video.hidden = true;
  sendPage.hidden = false;
  sendPage.prepend(icon("download"));
  sendPage.addEventListener("click", async () => {
    sendPage.disabled = true;
    await send(tab.url);
    sendPage.disabled = false;
  });
}

// Sayfada yakalanan videolar (sayfadaki menüyle aynı düzen): HLS ana listesi tek video, kaliteleri ve
// birden fazla ses parçası varsa seçimiyle; diğer akışlar türü ve süresiyle.
async function showStreams(tab) {
  // Türü belirsiz yanıtlar ancak şimdi (pencere açılınca) okunur (background.js readCandidates).
  await chrome.runtime.sendMessage({ type: "read-candidates", tabId: tab.id }).catch(() => null);
  const key = `streams:${tab.id}`;
  const found = (await chrome.storage.session.get(key))[key] ?? [];
  // Sonsuz akışlarda (X gibi) geçilip sayfadan silinen videoların akışları gösterilmez.
  const present = await chrome.tabs.sendMessage(tab.id, { type: "kd-videos" }, { frameId: 0 }).catch(() => null);
  const choices = choicesForPage(streamChoices(found), Array.isArray(present) ? present : null).slice(0, 4);
  if (choices.length === 0) return;
  const title = await resolveVideoTitle({ tabId: tab.id, tabTitle: tab.title, pageUrl: tab.url });
  const download = (choice, options) => async () => {
    const ok = await sendStream(choice.stream, { pageUrl: tab.url, title, ...options });
    showMessage(ok ? t("sentToApp") : t("appUnreachable"), ok ? "ok" : "error");
    return ok;
  };
  const rows = [];
  choices.forEach((choice, index) => {
    if (choice.drm) {
      // DRM'li video (Widevine, FairPlay, PlayReady ya da SAMPLE-AES): indirme seçeneği sunulmaz.
      const detail = [streamLabel(choice.stream).kind, formatDuration(choice.duration), t("drmProtected")].filter(Boolean);
      rows.push(element("p", "subheading", detail.join(" · ")));
      return;
    }
    if (!choice.qualities.length) {
      const label = streamLabel(choice.stream);
      const detail = formatDuration(choice.duration) || label.name;
      const row = optionRow({ name: label.kind, detail, size: label.size.replace(" · ", "~"), glyph: "stream" },
        download(choice, {}));
      row.title = choice.stream.url;
      rows.push(row);
      return;
    }
    if (choices.length > 1) {
      const subtitle = [t("videoNumber", String(index + 1)), formatDuration(choice.duration)].filter(Boolean).join(" · ");
      rows.push(element("p", "subheading", subtitle));
    }
    let audio = choice.audio.find((track) => track.default) ?? null;
    if (choice.audio.length > 1) rows.push(audioChips(choice.audio, audio, (track) => { audio = track; }));
    for (const quality of choice.qualities) {
      rows.push(optionRow({ name: `${quality.height}p`, tag: TAGS[quality.quality], size: formatSize(quality.size), glyph: "stream" },
        () => download(choice, { quality: quality.quality, height: quality.height, audio })()));
    }
    rows.push(optionRow({ name: t("qualityAudio"), tag: "MP3", audio: true },
      () => download(choice, { quality: "audio", audio })()));
  });
  streams.hidden = false;
  streamList.replaceChildren(...rows);
}

// Ses parçası seçimi (dublaj / orijinal): tek seçimli kapsüller.
function audioChips(tracks, selected, onSelect) {
  const row = element("div", "chips");
  row.setAttribute("role", "radiogroup");
  row.setAttribute("aria-label", t("audioTrack"));
  row.append(element("span", "chips-label", t("audioTrack")));
  const buttons = tracks.map((track) => {
    const label = track.name || track.language.toUpperCase();
    const chip = element("button", "chip", label);
    chip.type = "button";
    chip.title = label;
    chip.setAttribute("role", "radio");
    chip.setAttribute("aria-checked", String(track === selected));
    chip.addEventListener("click", () => {
      buttons.forEach((b) => b.setAttribute("aria-checked", String(b === chip)));
      onSelect(track);
    });
    return chip;
  });
  row.append(...buttons);
  return row;
}

// Videoların üstündeki "İndir" butonu bu sitede açık mı (sayfada "Bu sitede kapat" ile kapatılabiliyor;
// buradan geri açılır). YouTube'da buton oynatıcının üstünde değil düğme satırında olduğu için orada yok.
async function showSiteSwitch(url) {
  let site;
  try {
    const parsed = new URL(url ?? "");
    if (!/^https?:$/.test(parsed.protocol) || /(^|\.)youtube\.com$/.test(parsed.hostname)) return;
    site = parsed.hostname.replace(/^www\./, "");
  } catch {
    return;
  }
  const { hiddenSites = [] } = await chrome.storage.local.get("hiddenSites");
  siteButton.checked = !hiddenSites.includes(site);
  siteNote.textContent = t("siteButtonNote", site);
  siteCard.hidden = false;
  siteButton.addEventListener("change", async () => {
    const { hiddenSites: current = [] } = await chrome.storage.local.get("hiddenSites");
    const next = current.filter((s) => s !== site);
    if (!siteButton.checked) next.push(site);
    await chrome.storage.local.set({ hiddenSites: next });
  });
}

// popup.html'deki sabit metinler: data-i18n="anahtar".
function localize() {
  document.documentElement.lang = chrome.i18n.getMessage("@@ui_locale").split("_")[0] === "tr" ? "tr" : "en";
  for (const node of document.querySelectorAll("[data-i18n]")) node.textContent = t(node.dataset.i18n);
}

async function init() {
  localize();
  videoTile.append(icon("play"));
  applyAccent(await accentColor());
  const stored = await chrome.storage.local.get("intercept");
  intercept.checked = stored.intercept !== false;
  intercept.addEventListener("change", () => {
    chrome.storage.local.set({ intercept: intercept.checked });
  });

  // Sekmenin adresi http/https site izniyle okunabiliyor (chrome:// gibi sayfalarda boş gelir). Kalite listesi uygulamanın
  // durumu beklenmeden istenir; uygulama kapalıysa istek zaten hemen düşer.
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  const page = tab?.url && isDownloadable(tab.url) ? tab : null;
  // YouTube'da liste önce sayfanın kendisinden istenir (anında); olmazsa uygulamadan (yt-dlp).
  const formatsRequest = page
    ? (isVideoPage(page.url) ? pageFormats(page) : Promise.resolve(null)).then((found) => found ?? fetchFormats(page.url))
    : null;
  showSiteSwitch(tab?.url);

  const running = await isAppRunning();
  applyAccent(await accentColor());
  const { state, system } = await appStatus(running);
  status.dataset.state = state === "install" || state === "unsupported" ? "missing" : state;
  statusText.textContent = t({
    connected: "statusConnected", offline: "statusOffline", install: "statusNotFound", unsupported: "statusUnsupported",
  }[state]);
  if (state === "offline") {
    showMessage(t("openAppHint"));
    return;
  }
  if (state !== "connected") {
    showInstall(state, system);
    return;
  }
  if (!page) return;
  if (isVideoPage(page.url)) {
    showVideo(page.url, formatsRequest, page.title?.replace(/^\(\d+\)\s*/, "").replace(/ - YouTube$/, ""));
  } else {
    showAnyPage(page, formatsRequest);
  }
}

// Uygulama yok: kurulum kartı (sistemin paketi ve kurulum rehberi) ya da macOS ve Windows dışı sistemlerde
// uygulamanın bu sistem için olmadığı. Devralma ve "bu sitede" anahtarları uygulama olmadan işe yaramıyor.
async function showInstall(state, system) {
  document.body.classList.add("no-app");
  const card = document.getElementById("install");
  const link = document.getElementById("install-download");
  const guide = document.getElementById("install-guide");
  card.hidden = false;
  if (state === "unsupported") {
    document.getElementById("install-title").textContent = t("unsupportedTitle");
    document.getElementById("install-body").textContent = t("unsupportedBody");
    link.hidden = true;
    guide.hidden = true;
    return;
  }
  document.getElementById("install-warning").hidden = !system.intelMac;
  link.replaceChildren(icon("download"), element("span", "", downloadLabel(system)));
  guide.addEventListener("click", () => {
    openWelcome();
    window.close();
  });
  const target = downloadFor(system, await latestDownloads());
  link.href = target.url;
}

// Sekmedeki youtube.js'in sayfadan okuduğu kalite listesi; YouTube değilse ya da cevap gelmezse null.
async function pageFormats(tab) {
  if (!/^https:\/\/(www|m)\.youtube\.com\//.test(tab.url)) return null;
  try {
    return await Promise.race([
      chrome.tabs.sendMessage(tab.id, { type: "page-formats", url: tab.url }),
      new Promise((resolve) => setTimeout(() => resolve(null), 800)),
    ]);
  } catch {
    return null; // Betik henüz yüklenmemiş (sayfa eklenti kurulmadan önce açılmış).
  }
}

init();
