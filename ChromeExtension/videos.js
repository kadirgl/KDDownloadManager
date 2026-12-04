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
//
// Başka bir siteden gömülen oynatıcıda (iframe) buton ve menü üst sayfada açılır: iframe'in içinde menü kesiliyor,
// küçük oynatıcılarda hiç sığmıyordu. Çerçevedeki betik videonun konumunu üst çerçeveye postMessage ile bildirir
// (aradaki çerçeveler konumu kendi koordinatlarına çevirip yukarı iletir); üst sayfa butonu iframe'in üzerine koyar
// ve "aldım" der. Cevap gelmezse (üst sayfada betik yok) ya da video tam ekransa buton eskisi gibi çerçevenin
// içinde çıkar. Videonun bilgileri (kimliği, adresi, sayfa bilgileri) üst sayfaya arka plan üzerinden gelir.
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
  // Üst çerçeve bu kadar sürede "aldım" demezse buton çerçevenin içinde gösterilir.
  const ACK_TIMEOUT = 400;
  const IN_FRAME = window !== window.top;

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
  const formatsUrl = (info, pageUrl = location.href) => info?.postUrl || pageUrl;
  const isProxy = (video) => Boolean(video) && !(video instanceof Element);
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
  // DRM'li videolar (Widevine, FairPlay, PlayReady, SAMPLE-AES) indirme seçeneği yerine bir notla gösterilir.
  function streamRows(choices, meta, title, frame) {
    const rows = [];
    const videos = choices.slice(0, 4);
    videos.forEach((choice, index) => {
      if (choice.drm) {
        rows.push(note(`${streamName(choice)} · ${t("drmProtected")}`, "error"));
        return;
      }
      if (!choice.qualities.length) {
        rows.push(option(menu, { name: streamName(choice), size: formatSize(choice.stream.size), glyph: "stream" },
          { type: "stream-download", stream: choice.stream, meta, frame }));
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
        const entry = { type: "stream-download", stream: choice.stream, meta, title, audio: fallback, frame, ...extra };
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

  // Menünün ihtiyaç duyduğu bilgiler: videonun kimliği, doğrudan adresi, sayfa bilgileri ve sayfanın adresi. Gömülü
  // oynatıcının videosunda (üst sayfadaki buton) bunlar çerçeveden gelir; `frame` arka plana videonun çerçevesini söyler.
  async function videoContext(video) {
    if (!isProxy(video)) {
      return { info: videoInfo(video), direct: directStream(video), pageMeta: globalThis.KDPageMeta?.() ?? null, pageUrl: location.href };
    }
    video.data ??= send({ type: "frame-video", frame: video.token }).then((data) => {
      if (!data) video.data = null; // Bir sonraki denemede yeniden sorulsun.
      return data;
    });
    const data = await video.data;
    return { info: data?.info ?? null, direct: data?.direct ?? null, pageMeta: data?.meta ?? null, pageUrl: data?.url ?? location.href, frame: video.token };
  }

  async function toggleMenu() {
    if (menuOpen()) {
      menu.close();
      return;
    }
    const video = target;
    // Gömülü oynatıcıda bilgiler tıklanınca yeniden alınır (süre, DRM oynatma başlayınca belli oluyor).
    if (isProxy(video)) video.data = undefined;
    const context = await videoContext(video);
    if (target !== video) return;
    const { info, frame } = context;
    const pageUrl = formatsUrl(info, context.pageUrl);
    // Hepsi aynı anda başlar: kalite listesi (çoğu zaman buton belirdiğinde başlamış olur), uygulamanın
    // durumu ve yakalanan akışlar. Menü beklemeden iskeletiyle açılır.
    const formatsRequest = loadFormats(pageUrl, { retry: true });
    const searching = loading(t("loadingQualities"));
    menu.show();
    menu.panel.replaceChildren(header(info?.postTitle || withoutCount(document.title)), searching);

    // Gönderinin metni varsa videonun adı o (sayfanın başlığı değil).
    const pageMeta = context.pageMeta;
    const meta = pageMeta && info?.postTitle ? { ...pageMeta, postTitle: info.postTitle } : pageMeta;
    // Yakalanan akışlardan yalnızca bu videonunkiler (sekmede önceden geçilen videolarınkiler de birikiyor).
    const identity = info ? { urls: info.urls, duration: info.duration } : null;
    const [status, captured, title] = await Promise.all([
      send({ type: "video-status" }),
      send({ type: "streams", direct: context.direct, video: identity, frame }),
      send({ type: "page-title", meta, frame }),
    ]);
    if (!menuOpen()) return;
    if (status?.accent) menu.accent(status.accent);
    if (!status?.running) {
      menu.panel.replaceChildren(...appMissing(menu, status));
      menu.panel.querySelector(".option")?.focus();
      return;
    }

    // Yakalanan videolar hemen gösterilir; yt-dlp'nin kaliteleri gelince üste eklenir. Oynatıcı videoyu DRM
    // modülüyle çözüyorsa (EME) onun akışları da DRM'li.
    const choices = (captured ?? []).map((choice) => (info?.drm ? { ...choice, drm: true } : choice));
    const pageTitle = title || withoutCount(document.title);
    const duration = choices.length === 1 ? choices[0].duration : null;
    const streamSection = [];
    if (choices.length > 0) {
      streamSection.push(element("div", "heading", t("foundVideos")), ...streamRows(choices, meta, title || undefined, frame));
      // Akışlar varken iskelet kısa tutulur; asıl seçenekler zaten görünüyor.
      searching.querySelectorAll(".skeleton").forEach((row, index) => { if (index > 0) row.remove(); });
      menu.panel.replaceChildren(header(pageTitle, duration), searching, ...streamSection, footer());
    } else {
      menu.panel.replaceChildren(header(pageTitle), searching);
    }

    const formats = await formatsRequest;
    if (!menuOpen() || !searching.isConnected) return; // Menü kapandı ya da bir seçenek seçildi.
    if (!formats?.options?.length && streamSection.length === 0) {
      menu.panel.replaceChildren(note(info?.drm ? t("drmProtectedVideo") : t("videoUrlNotFound"), info?.drm ? "error" : ""));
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
    if (isProxy(video)) {
      const rect = rectOf(video);
      return rect.width > 0 && rect.height > 0;
    }
    const rect = video.getBoundingClientRect();
    return rect.width >= MIN_WIDTH && rect.height >= MIN_HEIGHT && getComputedStyle(video).visibility !== "hidden";
  }

  // iframe'in içeriğinin (kenarlık ve dolgu dışında kalan) bu sayfadaki yeri.
  function contentBox(frame) {
    const rect = frame.getBoundingClientRect();
    const style = getComputedStyle(frame);
    const left = rect.left + frame.clientLeft + (Number.parseFloat(style.paddingLeft) || 0);
    const top = rect.top + frame.clientTop + (Number.parseFloat(style.paddingTop) || 0);
    const width = frame.clientWidth - (Number.parseFloat(style.paddingLeft) || 0) - (Number.parseFloat(style.paddingRight) || 0);
    const height = frame.clientHeight - (Number.parseFloat(style.paddingTop) || 0) - (Number.parseFloat(style.paddingBottom) || 0);
    return { left, top, right: left + Math.max(width, 0), bottom: top + Math.max(height, 0) };
  }

  // Çerçevenin bildirdiği (kendi koordinatlarındaki) dikdörtgen → bu sayfadaki yeri; iframe'in görünen alanıyla sınırlı.
  function translate(frame, inner) {
    const box = contentBox(frame);
    const left = Math.max(box.left + inner.left, box.left);
    const top = Math.max(box.top + inner.top, box.top);
    const right = Math.min(box.left + inner.right, box.right);
    const bottom = Math.min(box.top + inner.bottom, box.bottom);
    return { left, top, right: Math.max(right, left), bottom: Math.max(bottom, top), width: Math.max(right - left, 0), height: Math.max(bottom - top, 0) };
  }

  // Butonun bağlandığı şeyin yeri: sayfadaki <video> ya da gömülü oynatıcıdaki videonun vekili.
  const rectOf = (video) => (isProxy(video) ? translate(video.frame, video.inner) : video.getBoundingClientRect());
  const alive = (video) => (isProxy(video) ? video.frame.isConnected : video.isConnected);
  // Tıklanabilir öğe aranırken videoyu kapsayan öğeler sayılmaz; gömülü oynatıcıda video iframe'in kendisi.
  const element_ = (video) => (isProxy(video) ? video.frame : video);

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
    return Boolean(hit && !hit.contains(element_(video)));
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
    if (!alive(target) || !eligible(target)) {
      if (!menuOpen()) hide();
      return;
    }
    const rect = rectOf(target);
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
    if (isProxy(video)) {
      videoContext(video).then((context) => {
        if (context.info || context.pageUrl !== location.href) loadFormats(formatsUrl(context.info, context.pageUrl));
      });
    } else {
      loadFormats(formatsUrl(videoInfo(video)));
    }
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
      // Fare butonun üzerindeyse kalır (gömülü oynatıcıda "çerçeveden çıktı" haberi butona gelince geliyor).
      if (!menuOpen() && !menu?.host.matches(":hover")) hide();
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
      if (relay(video)) return;
      show(video);
      scheduleHide(IDLE_DELAY);
      return;
    }
    leaveRelay();
    if (target && !menuOpen()) scheduleHide();
  }

  // --- Gömülü oynatıcılar: butonu üst sayfaya taşıma -------------------------------------------------

  // Çerçeve tarafı. Her video için rastgele bir belirteç; üst sayfa "aldım" dediyse buton orada, demediyse burada.
  const tokens = new WeakMap();
  const byToken = new Map();
  const acked = new Set();
  const local = new WeakSet();
  let relayed = null;

  function tokenFor(video) {
    let token = tokens.get(video);
    if (!token) {
      token = Array.from(crypto.getRandomValues(new Uint8Array(12)), (b) => b.toString(16).padStart(2, "0")).join("");
      tokens.set(video, token);
      byToken.set(token, video);
      if (byToken.size > 50) byToken.delete(byToken.keys().next().value);
    }
    return token;
  }

  // Videonun çerçevedeki yeri üst çerçeveye; buton bu çerçevede gösterilecekse false.
  function relay(video, op = "hover") {
    if (!IN_FRAME || local.has(video) || document.fullscreenElement) return false;
    const token = tokenFor(video);
    const r = video.getBoundingClientRect();
    if (relayed !== video) {
      leaveRelay();
      relayed = video;
      send({ type: "frame-hover", token });
      if (!acked.has(token)) {
        setTimeout(() => {
          if (acked.has(token) || relayed !== video) return;
          // Üst sayfa cevap vermedi (betiği yok): buton bu çerçevede.
          local.add(video);
          relayed = null;
          show(video);
          scheduleHide(IDLE_DELAY);
        }, ACK_TIMEOUT);
      }
    }
    if (target) hide();
    window.parent.postMessage({ kd: "kd-video", op, token, rect: { left: r.left, top: r.top, right: r.right, bottom: r.bottom } }, "*");
    return true;
  }

  function leaveRelay() {
    if (!relayed) return;
    window.parent.postMessage({ kd: "kd-video", op: "leave", token: tokenFor(relayed) }, "*");
    relayed = null;
  }

  if (IN_FRAME) {
    // Fare çerçeveden çıktı.
    document.addEventListener("pointerout", (event) => {
      if (!event.relatedTarget) leaveRelay();
    }, { passive: true });
    // Çerçeve kayınca video da kayar.
    addEventListener("scroll", () => {
      if (relayed) relay(relayed, "move");
    }, { passive: true, capture: true });
    // Üst sayfadaki buton tıklandı: videonun bilgileri (arka plan üzerinden).
    chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
      if (sender.id !== chrome.runtime.id || message?.type !== "kd-frame-video") return false;
      const video = byToken.get(message.token);
      if (!video) return false;
      sendResponse({
        info: videoInfo(video), direct: directStream(video), meta: globalThis.KDPageMeta?.() ?? null, url: location.href,
      });
      return false;
    });
  }

  // Bir mesajı gönderen alt çerçevenin bu sayfadaki <iframe>'i.
  function frameOf(source) {
    if (!source) return null;
    for (const frame of document.querySelectorAll("iframe, frame")) {
      try {
        if (frame.contentWindow === source) return frame;
      } catch {
        // Erişilemeyen çerçeve.
      }
    }
    return null;
  }

  // Üst sayfa tarafı: alt çerçevedeki videonun vekili (belirteç başına bir tane; × ile gizlenmesi de ona bağlı).
  const proxies = new Map();
  // Aradaki çerçeveler: belirteç → "aldım"ın iletileceği alt çerçeve.
  const children = new Map();

  function frameVideo(frame, data, source) {
    let proxy = proxies.get(data.token);
    if (!proxy) {
      proxy = { token: data.token, frame, inner: data.rect ?? { left: 0, top: 0, right: 0, bottom: 0 }, data: undefined };
      proxies.set(data.token, proxy);
      if (proxies.size > 50) proxies.delete(proxies.keys().next().value);
    }
    proxy.frame = frame;
    if (data.rect) proxy.inner = data.rect;
    // Site kapalı ya da video gizlenmiş olsa da "aldım": buton çerçevede de çıkmasın.
    if (data.op !== "leave") source.postMessage({ kd: "kd-video-ack", token: data.token }, "*");
    if (data.op === "leave") {
      if (target === proxy && !menuOpen()) scheduleHide();
    } else if (data.op === "move") {
      if (target === proxy) place();
    } else if (!siteHidden && !dismissed.has(proxy)) {
      show(proxy);
      scheduleHide(IDLE_DELAY);
    }
  }

  const finite = (rect) => rect && ["left", "top", "right", "bottom"].every((k) => Number.isFinite(rect[k]));

  addEventListener("message", (event) => {
    const data = event.data;
    if (!data || typeof data !== "object" || typeof data.token !== "string" || !/^[0-9a-f]{24}$/.test(data.token)) return;
    if (data.kd === "kd-video-ack") {
      if (event.source !== window.parent) return;
      const child = children.get(data.token);
      if (child) child.postMessage(data, "*");
      else if (byToken.has(data.token)) acked.add(data.token);
      return;
    }
    if (data.kd !== "kd-video" || !["hover", "move", "leave"].includes(data.op)) return;
    if (data.op !== "leave" && !finite(data.rect)) return;
    const frame = frameOf(event.source);
    if (!frame) return;
    if (IN_FRAME) {
      // Aradaki çerçeve: konumu kendi koordinatlarına çevirip yukarı iletir.
      children.set(data.token, event.source);
      if (children.size > 50) children.delete(children.keys().next().value);
      const forwarded = { ...data };
      if (data.rect) {
        const box = contentBox(frame);
        forwarded.rect = { left: box.left + data.rect.left, top: box.top + data.rect.top, right: box.left + data.rect.right, bottom: box.top + data.rect.bottom };
      }
      window.parent.postMessage(forwarded, "*");
      return;
    }
    frameVideo(frame, data, event.source);
  });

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
