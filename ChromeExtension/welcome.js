// Kurulum sayfası (welcome.html): eklenti ilk kurulduğunda uygulamaya ulaşılamazsa bir kez açılır; açılır
// pencereden ve sayfadaki menüden de açılabilir. Sistemin paketini sunar, uygulama açılana kadar birkaç
// saniyede bir yoklar ve açılınca "Bağlandı" der.
import { isAppRunning, sayHello, t } from "./app.js";
import { downloadFor, downloadLabel, latestDownloads, platformInfo, systemFor } from "./install.js";

const POLL_INTERVAL = 2000;

const status = document.getElementById("status");
const statusText = document.getElementById("status-text");
const setup = document.getElementById("setup");
const unsupported = document.getElementById("unsupported");
const connected = document.getElementById("connected");
const download = document.getElementById("download");
const downloadText = document.getElementById("download-label");
const version = document.getElementById("version");
const requirement = document.getElementById("requirement");
const installDetail = document.getElementById("install-detail");

function localize() {
  const lang = chrome.i18n.getMessage("@@ui_locale").split("_")[0] === "tr" ? "tr" : "en";
  document.documentElement.lang = lang;
  document.title = t("welcomeDocumentTitle");
  for (const node of document.querySelectorAll("[data-i18n]")) node.textContent = t(node.dataset.i18n);
}

function setStatus(state) {
  status.dataset.state = state;
  statusText.textContent = t({ checking: "welcomeChecking", waiting: "welcomeWaiting", connected: "statusConnected" }[state]);
}

// Doğrudan paket bağlantısı aynı sekmede açılır (dosya iner, sayfa yerinde kalır ve "Bağlandı"yı gösterebilir);
// paket bulunamadıysa sitenin indirme bölümü yeni sekmede.
function setLink(link, target) {
  link.href = target.url;
  if (target.direct) {
    link.removeAttribute("target");
    link.removeAttribute("rel");
  } else {
    link.target = "_blank";
    link.rel = "noopener";
  }
}

async function showSetup(system) {
  setup.hidden = false;
  downloadText.textContent = downloadLabel(system);
  const mac = system.id === "mac";
  installDetail.textContent = mac ? t("welcomeInstallMac") : t("welcomeInstallWindows");
  requirement.textContent = system.intelMac ? t("intelMacNote") : mac ? t("welcomeRequirementMac") : t("welcomeRequirementWindows");
  requirement.classList.toggle("warn", system.intelMac);
  // "Diğer sistemler" ana düğmenin indirdiğini tekrar etmesin.
  document.getElementById(`other-${system.id}`).hidden = true;

  const found = await latestDownloads();
  const main = downloadFor(system, found);
  setLink(download, main);
  version.textContent = main.tag;
  for (const id of ["mac", "win-x64", "win-arm64"]) setLink(document.getElementById(`other-${id}`), downloadFor({ id }, found));
}

function showConnected() {
  setStatus("connected");
  setup.hidden = true;
  unsupported.hidden = true;
  connected.hidden = false;
  document.getElementById("close").focus();
  // Uygulamanın Ayarlar ekranı eklentiyi hemen "bağlı" göstersin (yoksa bir dakika sonraki sinyali bekler).
  sayHello();
}

// Uygulama açılana kadar yoklanır; açılınca durur.
async function watchApp() {
  if (await isAppRunning()) {
    showConnected();
    return;
  }
  setStatus("waiting");
  setTimeout(watchApp, POLL_INTERVAL);
}

async function init() {
  localize();
  document.getElementById("close").addEventListener("click", async () => {
    const tab = await chrome.tabs.getCurrent();
    if (tab?.id !== undefined) chrome.tabs.remove(tab.id);
    else window.close();
  });
  const system = systemFor(await platformInfo());
  if (await isAppRunning()) {
    showConnected();
    return;
  }
  if (system.id === "unsupported") {
    unsupported.hidden = false;
  } else {
    showSetup(system);
  }
  watchApp();
}

init();
