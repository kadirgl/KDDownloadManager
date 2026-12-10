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

// Bir videonun kimliği ve ait olduğu gönderi (eklenti hls.js'teki choicesForVideo ile eşleştirir): kapak
// resminin ve oynatıcının adresleri, süresi; akış sayfalarında (X, Reddit, Instagram…) gönderinin adresi (yt-dlp
// sayfanın değil o gönderinin videosunu bulsun) ve metni (dosyanın adı). Oynatıcı gölge DOM'daysa (Reddit)
// kapsayan bileşenlerin öznitelikleri de okunur.
(() => {
  const ATTRIBUTES = ["poster", "src", "preview", "thumbnail", "data-src", "data-poster"];
  const TITLE_LIMIT = 100;

  // Videoyu ve onu gölge DOM'unda taşıyan bileşenler.
  function hosts(video) {
    const list = [video];
    let root = video.getRootNode?.();
    while (root?.host && list.length < 6) {
      list.push(root.host);
      root = root.host.getRootNode?.();
    }
    return list;
  }

  // Gölge DOM'un dışına da çıkan closest.
  function closestAcross(node, selector) {
    for (const element of hosts(node)) {
      const found = element.closest(selector);
      if (found) return found;
    }
    return null;
  }

  function absolute(value) {
    try {
      const url = new URL(value, location.href);
      return /^https?:$/.test(url.protocol) ? url.href : "";
    } catch {
      return "";
    }
  }

  const bare = (hostname) => hostname.replace(/^(?:www|m|mobile|old|new)\./, "");
  const sameSite = (url) => {
    try {
      const a = bare(new URL(url).hostname);
      const b = bare(location.hostname);
      return a === b || a.endsWith(`.${b}`) || b.endsWith(`.${a}`);
    } catch {
      return false;
    }
  };

  // Görünen metin; emojiler (X onları resim olarak koyuyor) alt metinleriyle.
  function readable(element) {
    let text = "";
    const walk = (node) => {
      for (const child of node.childNodes) {
        if (child.nodeType === Node.TEXT_NODE) text += child.data;
        else if (child.nodeName === "IMG") text += child.getAttribute("alt") ?? "";
        else if (child.nodeName === "BR") text += " ";
        else if (child.nodeType === Node.ELEMENT_NODE) walk(child);
      }
    };
    if (element) walk(element);
    return text.replace(/\s+/g, " ").trim();
  }

  function short(text, limit = TITLE_LIMIT) {
    if (text.length <= limit) return text;
    const cut = text.slice(0, limit);
    const space = cut.lastIndexOf(" ");
    return (space > limit / 2 ? cut.slice(0, space) : cut).trim();
  }

  // Gönderinin kendi bağlantısı: içinde zamanı (<time>) olan, aynı siteye giden link (X, Instagram, Mastodon…).
  function timeLink(box) {
    return [...box.querySelectorAll("a[href]")].find((a) => a.querySelector("time") && sameSite(a.href)) ?? null;
  }

  // X: tweet'in adresi (fotoğraf/video ekleri olmadan) ve "Yazar - tweet metni".
  function xPost(article) {
    const link = timeLink(article);
    const path = link ? new URL(link.href).pathname.match(/^\/[^/]+\/status\/\d+/)?.[0] : null;
    const author = (article.querySelector('[data-testid="User-Name"]')?.innerText ?? "").split("\n")[0].trim();
    const text = short(readable(article.querySelector('[data-testid="tweetText"]')));
    return {
      url: path ? `${location.origin}${path}` : null,
      title: author && text ? `${author} - ${text}` : text || author,
    };
  }

  // Reddit: gönderinin adresi ve başlığı (oynatıcı gölge DOM'da, gönderi onu kapsayan <shreddit-post>).
  function redditPost(post) {
    const permalink = post.getAttribute("permalink");
    return {
      url: permalink ? absolute(permalink) || null : null,
      title: short((post.getAttribute("post-title") ?? "").replace(/\s+/g, " ").trim()),
    };
  }

  // Diğer akışlar (Instagram, Facebook, Mastodon…): gönderinin zaman bağlantısı; metni güvenilir bulunamıyor.
  function feedPost(box) {
    const link = timeLink(box);
    return link ? { url: absolute(link.href) || null, title: "" } : null;
  }

  // Siteler sayfanın yapısından tanınır (x.com, twitter.com, gömülü sürümleri aynı düzende).
  function post(video) {
    const reddit = closestAcross(video, "shreddit-post");
    if (reddit) return redditPost(reddit);
    const box = closestAcross(video, "article, [role=article]");
    if (!box) return null;
    if (box.querySelector('[data-testid="tweetText"], [data-testid="User-Name"]')) return xPost(box);
    return feedPost(box);
  }

  globalThis.KDVideoInfo = (video) => {
    if (!video) return null;
    const urls = new Set();
    const add = (value) => {
      const url = value ? absolute(value) : "";
      if (url) urls.add(url);
    };
    add(video.currentSrc);
    for (const source of video.querySelectorAll("source[src]")) add(source.getAttribute("src"));
    for (const element of hosts(video)) for (const name of ATTRIBUTES) add(element.getAttribute(name));
    let found = null;
    try {
      found = post(video);
    } catch {
      found = null; // Sitenin düzeni beklenmedik; gönderisiz devam.
    }
    let drm = false;
    try {
      // Oynatıcı videoyu tarayıcının DRM modülüyle (EME: Widevine, PlayReady, FairPlay) çözüyorsa indirilemez.
      drm = Boolean(video.mediaKeys);
    } catch {
      drm = false;
    }
    return {
      urls: [...urls],
      duration: Number.isFinite(video.duration) ? video.duration : null,
      postUrl: found?.url ?? null,
      postTitle: found?.title ?? "",
      drm,
    };
  };
})();

// Bu çerçevede video ya da ses öğesi var mı (gölge DOM'dakiler de). Arka plan türü belirsiz bir yanıtı ancak öyle bir
// çerçevede liste diye yeniden ister (background.js frameHasMedia). Oynatıcı listeyi öğeyi koymadan hemen önce
// isteyebildiği için yoksa kısa bir süre beklenir.
(() => {
  const MEDIA = "video, audio";
  const WAIT = 2000;
  const STEP = 250;

  function inShadow() {
    const walker = document.createTreeWalker(document.documentElement ?? document, NodeFilter.SHOW_ELEMENT);
    for (let node = walker.currentNode, count = 0; node && count < 20000; node = walker.nextNode(), count++) {
      const root = chrome.dom?.openOrClosedShadowRoot?.(node) ?? node.shadowRoot;
      if (root?.querySelector(MEDIA)) return true;
    }
    return false;
  }

  const hasMedia = () => Boolean(document.querySelector(MEDIA)) || inShadow();

  globalThis.KDHasMedia = async () => {
    if (hasMedia()) return true;
    for (let waited = 0; waited < WAIT; waited += STEP) {
      await new Promise((resolve) => setTimeout(resolve, STEP));
      if (document.querySelector(MEDIA)) return true;
    }
    return inShadow();
  };
})();

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (sender.id !== chrome.runtime.id) return false;
  if (message?.type === "kd-has-media") {
    globalThis.KDHasMedia().then(sendResponse, () => sendResponse(false));
    return true;
  }
  if (message?.type === "kd-page-meta") {
    sendResponse(globalThis.KDPageMeta());
    return false;
  }
  if (message?.type === "kd-videos") {
    // Açılır pencere: sayfada şu an olan videolar (sonsuz akışta geçilip silinenlerin akışları gösterilmesin).
    sendResponse([...document.getElementsByTagName("video")].slice(0, 50).map((video) => globalThis.KDVideoInfo(video)));
    return false;
  }
  if (message?.type === "kd-playlist" && /^https?:/i.test(message.url ?? "")) {
    // Oynatıcının yaptığı gibi bu sayfanın kökeninden (referrer ve Origin'le) istenir; yalnızca HLS listesi döner.
    // Oynatıcılar (hls.js gibi) listeyi çoğu zaman çerezsiz ister ve CDN'ler de çerezsiz CORS izni veriyor; çerezli
    // istek orada CORS'a takılıyor. Önce oynatıcının varsayılanı, olmazsa çerezlerle denenir.
    // Kılıklı adlı bir video parçası da olabilir: önce yalnızca başı okunur, liste değilse indirme kesilir.
    const MAX = 2 * 1024 * 1024;
    const isList = (text) => /^\uFEFF?\s*#EXTM3U/.test(text.slice(0, 64));
    const read = async (credentials) => {
      const response = await fetch(message.url, { credentials, signal: AbortSignal.timeout(5000) });
      if (!response.ok || Number(response.headers.get("content-length")) > MAX || !response.body) return null;
      const reader = response.body.getReader();
      const decoder = new TextDecoder();
      let text = "";
      let size = 0;
      try {
        for (;;) {
          const { done, value } = await reader.read();
          if (done) break;
          size += value.byteLength;
          text += decoder.decode(value, { stream: true });
          if (text.length >= 64 && !isList(text)) return null;
          if (size > MAX) return null;
        }
      } finally {
        reader.cancel().catch(() => {});
      }
      text += decoder.decode();
      return isList(text) ? text : null;
    };
    read("same-origin")
      .catch(() => null)
      .then((text) => text ?? read("include"))
      .then(sendResponse, () => sendResponse(null));
    return true;
  }
  return false;
});
