// YouTube dışındaki sitelerde, fare bir videonun üzerine gelince videonun hemen üstünde, sağ kenarına
// hizalı bir "İndir" butonu gösterir. Menüde iki yol var: yt-dlp'nin sayfadan bulduğu kaliteler
// (~1.800 site tanınıyor) ve sayfa oynatırken ağ trafiğinden yakalanan akışlar (HLS/DASH listeleri,
// doğrudan video dosyaları). Buton oynatıcının içine değil sayfanın üstüne konuyor (oynatıcıların kendi
// düzenini bozmamak için). Görünüm ve menü menu.js'te.
//
// Buton sayfadaki yazıların ya da düğmelerin üstüne gelmesin diye önce videonun üstünde, sonra altında boş
// yer aranır; ikisi de doluysa videonun sağ üst köşesine girer. Yine de istenmeyen bir yerde çıkarsa
// yanındaki × ile o videoda gizlenir; ardından çıkan bildirimden "Bu sitede kapat" seçilebilir (açılır
// pencereden geri açılır). Oynatıcıların kendi düğmeleri gibi fare videonun üzerinde birkaç saniye
// hareketsiz kalınca (tam ekranda da) kaybolur, fare oynayınca geri gelir.
(() => {
  // Önizleme ve reklam gibi küçük videolarda buton çıkmasın.
  const MIN_WIDTH = 240;
  const MIN_HEIGHT = 135;
  const HIDE_DELAY = 1500;
  // Fare videonun üzerinde bu kadar hareketsiz kalınca buton gizlenir.
  const IDLE_DELAY = 2500;
  const BUTTON_HEIGHT = 34;
  const GAP = 8;

  const {
    create, send, note, loading, header, option, qualityRows, chips, footer, appMissing, element, formatSize, formatDuration, t, TAGS,
  } = globalThis.KDMenu;

  // Bu sürelerden sık olmamak üzere butonun yerinin boş olup olmadığına yeniden bakılır.
  const ROOM_CHECK_INTERVAL = 800;

  const videos = document.getElementsByTagName("video");
  // × ile butonu gizlenen videolar (sayfa yenilenene kadar).
  const dismissed = new WeakSet();
  // Videonun üstündeki ve altındaki yer dolu mu (yazı, link, düğme); her videonun son ölçümü.
  const room = new WeakMap();
  let siteHidden = false;
  let menu = null;
  let target = null; // Butonun bağlı olduğu <video>.
  let hideTimer = null;
  let lastMove = 0;
  // yt-dlp'nin cevapları adres başına (akış sayfalarında her gönderinin kendi adresi var); son birkaçı.
  const formatsCache = new Map();
  const FORMATS_CACHE_SIZE = 8;

  // Kullanıcının "bu site" dediği yer: gömülü oynatıcılarda (iframe) da üstteki sayfanın adresi.
  function siteName() {
    const origins = location.ancestorOrigins;
    const top = origins?.length ? origins[origins.length - 1] : location.origin;
    try {
      return new URL(top).hostname.replace(/^www\./, "");
    } catch {
      return location.hostname.replace(/^www\./, "");
    }
  }

  const site = siteName();

  async function loadSiteSetting() {
    try {
      const { hiddenSites = [] } = await chrome.storage.local.get("hiddenSites");
      siteHidden = hiddenSites.includes(site);
    } catch {
      siteHidden = false; // Eklenti yeniden yüklendiyse bu betik eskidi.
    }
    if (siteHidden) hide();
  }

  // ×: bu videoda butonu hemen gizle (sayfa yenilenene kadar). Önceden birkaç saniye "Geri al / Bu sitede kapat"
  // sorusu çıkıyordu; kullanıcılar sorulmadan kapanmasını istedi. Bütün sitede kapatmak eklenti penceresindeki
  // "bu sitede" anahtarıyla yapılıyor.
  function dismiss() {
    const video = target;
    if (!video) return;
    dismissed.add(video);
    hide();
  }

  function createMenu() {
    menu = create("fixed", { onDismiss: dismiss });
    menu.host.hidden = true;
    menu.button.addEventListener("click", toggleMenu);
    menu.host.addEventListener("pointerenter", () => clearTimeout(hideTimer));
  }

  const menuOpen = () => menu?.open ?? false;

  // Adres başına tek istek. Başarısız olduysa fare hareketleriyle değil, yalnızca menü açılınca
  // (`retry`) yeniden sorulur.
  function loadFormats(url, { retry = false } = {}) {
    let entry = formatsCache.get(url);
    if (!entry || (retry && entry.failed)) {
      entry = { failed: false };
      entry.promise = send({ type: "video-formats", url }).then((data) => {
        if (!data) entry.failed = true;
        return data;
      });
    }
    formatsCache.delete(url);
    formatsCache.set(url, entry);
    if (formatsCache.size > FORMATS_CACHE_SIZE) formatsCache.delete(formatsCache.keys().next().value);
    return entry.promise;
  }

  // Videonun kimliği ve gönderisi (content.js). Akış sayfalarında (X, Reddit, Instagram…) kalite listesi
  // sayfanın değil videonun ait olduğu gönderinin adresinden istenir.
  const videoInfo = (video) => globalThis.KDVideoInfo?.(video) ?? null;
  const formatsUrl = (info) => info?.postUrl || location.href;
  const withoutCount = (title) => title.replace(/^\(\d+\+?\)\s*/, "");

  // Oynatılan videonun doğrudan adresi (blob: değilse): yakalanan akışlarda yoksa o da listelenir.
  function directStream(video) {
    const src = video?.currentSrc || video?.src || "";
    if (!/^https?:/i.test(src)) return null;
    if (/\.m3u8(\?|$)/i.test(src)) return { kind: "hls", url: src };
    if (/\.mpd(\?|$)/i.test(src)) return { kind: "dash", url: src };
    const extension = src.match(/\.(mp4|webm|m4v|mov|mkv)(\?|$)/i)?.[1]?.toLowerCase() ?? "mp4";
    return { kind: "file", url: src, extension };
  }

  // Kalitesi bilinmeyen bir akışın satırı: türü ve süresi (adresin "index.txt" gibi son parçası değil).
  function streamName(choice) {
    const kind = { hls: t("streamHls"), dash: t("streamDash"), file: t("streamFile") }[choice.stream.kind];
    const duration = formatDuration(choice.duration);
    return duration ? `${kind} · ${duration}` : kind;
  }

  // Bulunan videoların satırları. HLS ana listesi tek video: kaliteleri (yüksekten düşüğe) ve ayrılmış
  // "Sadece ses"; birden fazla ses parçası varsa (dublaj / orijinal) üstte seçilir, seçilmezse varsayılan
  // parça gider. Birden fazla video varsa her biri "Video 2 · 1:42:10" gibi bir başlıkla ayrılır.
  function streamRows(choices, meta, title) {
    const rows = [];
    const videos = choices.slice(0, 4);
    videos.forEach((choice, index) => {
      if (!choice.qualities.length) {
        rows.push(option(menu, { name: streamName(choice), size: formatSize(choice.stream.size), glyph: "stream" },
          { type: "stream-download", stream: choice.stream, meta }));
        return;
      }
      if (videos.length > 1) {
        const subtitle = [t("videoNumber", String(index + 1)), formatDuration(choice.duration)].filter(Boolean).join(" · ");
        rows.push(element("div", "subheading", subtitle));
      }
      const fallback = choice.audio.find((track) => track.default) ?? null;
      const messages = [];
      if (choice.audio.length > 1) {
        rows.push(chips(t("audioTrack"), choice.audio.map((track) => ({
          label: track.name || track.language.toUpperCase(), selected: track === fallback,
        })), (picked) => {
          for (const message of messages) message.audio = choice.audio[picked];
        }));
      }
      const message = (extra) => {
        const entry = { type: "stream-download", stream: choice.stream, meta, title, audio: fallback, ...extra };
        messages.push(entry);
        return entry;
      };
      for (const quality of choice.qualities) {
        rows.push(option(menu, { name: `${quality.height}p`, tag: TAGS[quality.quality], size: formatSize(quality.size), glyph: "stream" },
          message({ quality: quality.quality, height: quality.height })));
      }
      rows.push(option(menu, { name: t("qualityAudio"), tag: "MP3", audio: true }, message({ quality: "audio" })));
    });
    return rows;
  }

  async function toggleMenu() {
    if (menuOpen()) {
      menu.close();
      return;
    }
    const video = target;
    const info = videoInfo(video);
    const pageUrl = formatsUrl(info);
    // Hepsi aynı anda başlar: kalite listesi (çoğu zaman buton belirdiğinde başlamış olur), uygulamanın
    // durumu ve yakalanan akışlar. Menü beklemeden iskeletiyle açılır.
    const formatsRequest = loadFormats(pageUrl, { retry: true });
    const searching = loading(t("loadingQualities"));
    menu.show();
    menu.panel.replaceChildren(header(info?.postTitle || withoutCount(document.title)), searching);

    // Gönderinin metni varsa videonun adı o (sayfanın başlığı değil).
    const pageMeta = globalThis.KDPageMeta?.() ?? null;
    const meta = pageMeta && info?.postTitle ? { ...pageMeta, postTitle: info.postTitle } : pageMeta;
    // Yakalanan akışlardan yalnızca bu videonunkiler (sekmede önceden geçilen videolarınkiler de birikiyor).
    const identity = info ? { urls: info.urls, duration: info.duration } : null;
    const [status, captured, title] = await Promise.all([
      send({ type: "video-status" }),
      send({ type: "streams", direct: directStream(video), video: identity }),
      send({ type: "page-title", meta }),
    ]);
    if (!menuOpen()) return;
    if (status?.accent) menu.accent(status.accent);
    if (!status?.running) {
      menu.panel.replaceChildren(...appMissing(menu, status));
      menu.panel.querySelector(".option")?.focus();
      return;
    }

    // Yakalanan videolar hemen gösterilir; yt-dlp'nin kaliteleri gelince üste eklenir.
    const choices = captured ?? [];
    const pageTitle = title || withoutCount(document.title);
    const duration = choices.length === 1 ? choices[0].duration : null;
    const streamSection = [];
    if (choices.length > 0) {
      streamSection.push(element("div", "heading", t("foundVideos")), ...streamRows(choices, meta, title || undefined));
      // Akışlar varken iskelet kısa tutulur; asıl seçenekler zaten görünüyor.
      searching.querySelectorAll(".skeleton").forEach((row, index) => { if (index > 0) row.remove(); });
      menu.panel.replaceChildren(header(pageTitle, duration), searching, ...streamSection, footer());
    } else {
      menu.panel.replaceChildren(header(pageTitle), searching);
    }

    const formats = await formatsRequest;
    if (!menuOpen() || !searching.isConnected) return; // Menü kapandı ya da bir seçenek seçildi.
    if (!formats?.options?.length && streamSection.length === 0) {
      menu.panel.replaceChildren(note(t("videoUrlNotFound")));
      return;
    }
    if (formats?.options?.length) {
      // yt-dlp gönderinin kendisini bulduysa yakalanan akış aynı video: ikinci kez sunulmaz.
      const extra = info?.postUrl ? [] : streamSection;
      menu.panel.replaceChildren(
        header(formats.title ?? pageTitle, formats.duration),
        ...qualityRows(menu, pageUrl, formats),
        ...extra,
        footer(),
      );
    } else {
      searching.remove();
    }
    menu.panel.querySelector(".option")?.focus();
  }

  function eligible(video) {
    const rect = video.getBoundingClientRect();
    return rect.width >= MIN_WIDTH && rect.height >= MIN_HEIGHT && getComputedStyle(video).visibility !== "hidden";
  }

  // Bir noktada sayfanın yazısı var mı: imlecin o noktaya düşeceği metnin satır kutuları noktayı içeriyorsa.
  function textAt(x, y) {
    const range = document.caretRangeFromPoint?.(x, y);
    const node = range?.startContainer;
    if (!node || node.nodeType !== Node.TEXT_NODE || !node.data.trim()) return false;
    const lines = document.createRange();
    lines.selectNodeContents(node);
    for (const box of lines.getClientRects()) {
      if (x >= box.left - 2 && x <= box.right + 2 && y >= box.top - 2 && y <= box.bottom + 2) return true;
    }
    return false;
  }

  // Bir noktada tıklanabilir bir şey (link, düğme, alan) var mı; videoyu da içine alan link sayılmaz
  // (bazı sitelerde bütün kart bir link).
  function controlAt(x, y, video) {
    const hit = document.elementFromPoint(x, y)?.closest("a, button, input, select, textarea, [role=button], [role=link]");
    return Boolean(hit && !hit.contains(video));
  }

  // Butonun kaplayacağı alanda (çevresinde biraz pay bırakarak) yazı ya da düğme var mı; 5×4 noktaya
  // bakılır. Ölçerken buton tıklamaları almasın ki kendisini "dolu" saymasın.
  const CLEARANCE = 6;
  function occupied(box, video) {
    const left = box.left - CLEARANCE;
    const width = box.right - box.left + 2 * CLEARANCE;
    const top = box.top - CLEARANCE;
    const height = box.bottom - box.top + 2 * CLEARANCE;
    const xs = [0, 0.25, 0.5, 0.75, 1].map((f) => left + f * width);
    const ys = [0, 1 / 3, 2 / 3, 1].map((f) => top + f * height);
    menu.host.style.pointerEvents = "none";
    try {
      return xs.some((x) => ys.some((y) => textAt(x, y) || controlAt(x, y, video)));
    } finally {
      menu.host.style.pointerEvents = "";
    }
  }

  // Videonun üstü ve altı dolu mu; ölçüm pahalı olmasın diye en fazla ROOM_CHECK_INTERVAL'da bir ve yalnızca
  // fare hareketinde (kaydırırken eski ölçüm kullanılır).
  function measureRoom(video, rect, width, viewportWidth) {
    const known = room.get(video);
    const now = performance.now();
    if (known && now - known.at < ROOM_CHECK_INTERVAL) return known;
    const right = viewportWidth - Math.max(viewportWidth - rect.right, GAP);
    const box = (top) => ({ left: right - width, right, top, bottom: top + BUTTON_HEIGHT });
    const measured = {
      at: now,
      above: occupied(box(rect.top - GAP - BUTTON_HEIGHT), video),
      below: occupied(box(rect.bottom + GAP), video),
    };
    room.set(video, measured);
    return measured;
  }

  // Buton videonun dışında, sağa hizalı: üstünde boş yer varsa üst kenarın, yoksa alt kenarın hemen dışında.
  // Oynatıcıların köşelerinde kendi butonları (ses, paylaş, kapat) olduğu için videonun içine yalnızca
  // dışarıda yer kalmadığında ya da dışarısı yazı/düğmeyle doluysa girer (sağ üst köşe).
  function place({ measure = false } = {}) {
    if (!menu || !target) return;
    if (!target.isConnected || !eligible(target)) {
      if (!menuOpen()) hide();
      return;
    }
    const rect = target.getBoundingClientRect();
    const viewportWidth = document.documentElement.clientWidth;
    const viewportHeight = document.documentElement.clientHeight;
    const width = menu.host.getBoundingClientRect().width || 90;
    const fitsAbove = rect.top - GAP - BUTTON_HEIGHT >= 0;
    const fitsBelow = rect.bottom + GAP + BUTTON_HEIGHT <= viewportHeight;
    const busy = measure && (fitsAbove || fitsBelow)
      ? measureRoom(target, rect, width, viewportWidth)
      : room.get(target) ?? { above: false, below: false };
    let top;
    let right = Math.max(viewportWidth - rect.right, GAP);
    if (fitsAbove && !busy.above) {
      top = rect.top - GAP - BUTTON_HEIGHT;
    } else if (fitsBelow && !busy.below) {
      top = rect.bottom + GAP;
    } else {
      top = Math.max(rect.top, 0) + 12;
      right = Math.max(viewportWidth - rect.right, 0) + 12;
    }
    menu.host.style.top = `${top}px`;
    menu.host.style.right = `${right}px`;
  }

  function show(video) {
    if (siteHidden || dismissed.has(video)) return;
    if (!menu) createMenu();
    // Tam ekranda yalnızca tam ekran öğesi ve içindekiler görünüyor.
    const parent = document.fullscreenElement && !(document.fullscreenElement instanceof HTMLVideoElement)
      ? document.fullscreenElement
      : document.documentElement;
    if (menu.host.parentElement !== parent) parent.appendChild(menu.host);
    if (target !== video) {
      menu.close();
      target = video;
    }
    menu.host.hidden = false;
    place({ measure: true });
    // Kalite listesi yt-dlp ile birkaç saniye sürüyor: buton belirir belirmez sorulur ki tıklanınca hazır
    // olsun (sayfa başına bir kez; uygulama da 10 dakika hatırlıyor).
    loadFormats(formatsUrl(videoInfo(video)));
  }

  function hide() {
    if (menu) {
      menu.close();
      menu.host.hidden = true;
    }
    target = null;
  }

  function scheduleHide(delay = HIDE_DELAY) {
    clearTimeout(hideTimer);
    hideTimer = setTimeout(() => {
      if (!menuOpen()) hide();
    }, delay);
  }

  // Videoların üstünde çoğu zaman oynatıcının kendi katmanları olduğu için fare olayının hedefine
  // değil konumuna bakılıyor.
  const covers = (video, x, y) => {
    const rect = video.getBoundingClientRect();
    return x >= rect.left && x <= rect.right && y >= rect.top && y <= rect.bottom;
  };

  // Bileşenlerin gölge DOM'undaki videolar (Reddit'in oynatıcısı gibi): imlecin altındaki öğelerin açık gölge
  // köklerinde, iç içe olanlar da.
  function shadowVideoAt(path, x, y) {
    const queue = [...path];
    const seen = new Set();
    for (let i = 0; i < queue.length && i < 300; i++) {
      const root = queue[i] instanceof Element ? queue[i].shadowRoot : null;
      if (!root || seen.has(root)) continue;
      seen.add(root);
      for (const video of root.querySelectorAll("video")) if (covers(video, x, y)) return video;
      queue.push(...root.elementsFromPoint(x, y));
    }
    return null;
  }

  function onPointerMove(event) {
    if (siteHidden) return;
    const now = performance.now();
    if (now - lastMove < 100) return;
    lastMove = now;
    const path = event.composedPath();
    if (menu && path.includes(menu.host)) return;
    const { clientX: x, clientY: y } = event;
    const usable = (v) => v && covers(v, x, y) && eligible(v) && !dismissed.has(v);
    const light = [...videos].find(usable);
    const video = light ?? shadowVideoAt(path, x, y);
    if (usable(video)) {
      show(video);
      scheduleHide(IDLE_DELAY);
      return;
    }
    if (target && !menuOpen()) scheduleHide();
  }

  loadSiteSetting();
  // Açılır pencereden bu site için yeniden açılır ya da kapatılırsa hemen uygulanır.
  chrome.storage.onChanged.addListener((changes, area) => {
    if (area === "local" && changes.hiddenSites) loadSiteSetting();
  });

  document.addEventListener("pointermove", onPointerMove, { passive: true, capture: true });
  addEventListener("scroll", () => {
    if (target) place();
  }, { passive: true, capture: true });
  addEventListener("resize", () => {
    if (target) place();
  }, { passive: true });
  document.addEventListener("fullscreenchange", () => {
    if (target) show(target);
  });
})();
