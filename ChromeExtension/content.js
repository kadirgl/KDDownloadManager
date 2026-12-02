// Sayfalardaki magnet: linklerine tıklamayı yakalar. Tarayıcı bu linkleri indirme olarak değil,
// "hangi uygulama açsın" sorusu olarak ele aldığı için indirme dinleyicisi bunları göremiyor.
// Uygulama kabul etmezse (kapalıysa) link normal şekilde açılır.
(() => {
  const MAGNET = /^magnet:/i;

  function magnetLink(event) {
    const link = event.target instanceof Element ? event.target.closest("a[href]") : null;
    return link && MAGNET.test(link.href) ? link.href : null;
  }

  async function handle(event) {
    // Sadece sol ve orta tık; değiştirici tuşlarla tıklayan kullanıcı tarayıcının davranışını istiyor olabilir.
    if (event.button > 1 || event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return;
    const url = magnetLink(event);
    if (!url) return;

    event.preventDefault();
    event.stopImmediatePropagation();
    let accepted = false;
    try {
      accepted = await chrome.runtime.sendMessage({ type: "magnet", url, referrer: location.href });
    } catch {
      // Eklenti yeniden yüklendiyse bu sayfadaki betik eski kalır; normal açılışa bırak.
    }
    if (!accepted) {
      location.href = url;
    }
  }

  document.addEventListener("click", handle, true);
  document.addEventListener("auxclick", handle, true);
})();

// Sayfanın video adı için bilgileri (eklenti adı hls.js'teki videoTitle ile seçer) ve eklentinin HLS listesini
// bu çerçeveden okuması. Bütün içerik betikleri aynı yalıtılmış ortamı paylaştığı için videos.js de
// `KDPageMeta`'yı kullanıyor.
globalThis.KDPageMeta = () => {
  const meta = (...selectors) => {
    for (const selector of selectors) {
      const value = document.querySelector(selector)?.getAttribute("content")?.trim();
      if (value) return value;
    }
    return "";
  };
  // JSON-LD'deki video/film/bölüm adı; bölümse dizinin adıyla birlikte.
  let ldName = "";
  const kinds = /^(VideoObject|Movie|TVEpisode|Episode|TVSeries|Clip|MovieClip)$/;
  const visit = (node, depth = 0) => {
    if (ldName || !node || typeof node !== "object" || depth > 4) return;
    if (Array.isArray(node)) return node.forEach((child) => visit(child, depth + 1));
    const types = [].concat(node["@type"] ?? []);
    if (types.some((type) => kinds.test(type)) && typeof node.name === "string" && node.name.trim()) {
      const series = node.partOfSeries?.name;
      ldName = series && !node.name.includes(series) ? `${series} - ${node.name}` : node.name;
      return;
    }
    for (const key of ["@graph", "mainEntity", "video", "subjectOf"]) visit(node[key], depth + 1);
  };
  for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
    try {
      visit(JSON.parse(script.textContent));
    } catch {
      // Bozuk JSON-LD.
    }
  }
  const video = [...document.getElementsByTagName("video")].find((v) => v.title || v.getAttribute("aria-label"));
  let mediaTitle = "";
  try {
    mediaTitle = navigator.mediaSession?.metadata?.title ?? "";
  } catch {
    mediaTitle = "";
  }
  return {
    host: location.hostname,
    title: document.title,
    ogTitle: meta('meta[property="og:title"]', 'meta[name="og:title"]'),
    twitterTitle: meta('meta[name="twitter:title"]', 'meta[property="twitter:title"]'),
    siteName: meta('meta[property="og:site_name"]', 'meta[name="application-name"]'),
    ldName,
    videoTitle: video?.title || video?.getAttribute("aria-label") || "",
    mediaTitle,
  };
};

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (sender.id !== chrome.runtime.id) return false;
  if (message?.type === "kd-page-meta") {
    sendResponse(globalThis.KDPageMeta());
    return false;
  }
  if (message?.type === "kd-playlist" && /^https?:/i.test(message.url ?? "")) {
    // Oynatıcının yaptığı gibi bu sayfanın kökeninden (referrer ve çerezlerle) istenir; yalnızca HLS listesi döner.
    fetch(message.url, { credentials: "include", signal: AbortSignal.timeout(5000) })
      .then(async (response) => {
        if (!response.ok || Number(response.headers.get("content-length")) > 2 * 1024 * 1024) return null;
        const text = await response.text();
        return /^﻿?\s*#EXTM3U/.test(text.slice(0, 64)) ? text : null;
      })
      .then(sendResponse, () => sendResponse(null));
    return true;
  }
  return false;
});
