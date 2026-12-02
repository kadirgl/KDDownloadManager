// Chrome indirmelerini uygulamaya devretme (ChromeExtension/takeover.js), sahte bir chrome.downloads ile.
// Asıl durum: "İndirmeden önce her dosyanın nereye kaydedileceğini sor" açıkken uygulama kullanıcı "Farklı kaydet"
// penceresinde yer seçene kadar beklemeli, sonra dosyayı tam o yere indirmeli.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "ChromeExtension");
const messages = JSON.parse(readFileSync(join(root, "_locales/en/messages.json"), "utf8"));
const manifest = JSON.parse(readFileSync(join(root, "manifest.json"), "utf8"));
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// --- Sahte Chrome -----------------------------------------------------------------------------------------------
let downloads; // id → indirme
let calls; // chrome.downloads çağrıları: "pause:1", "cancel:1"…
let sent; // uygulamaya giden istekler
let appAccepts;
let session;

globalThis.chrome = {
  i18n: { getMessage: (key) => messages[key]?.message ?? "", getUILanguage: () => "en" },
  runtime: { getManifest: () => manifest, id: "test" },
  cookies: { getAll: async () => [] },
  action: { setBadgeBackgroundColor() {}, setBadgeText() {}, setBadgeTextColor() {} },
  storage: {
    local: { get: async () => ({}) },
    session: {
      get: async (key) => (key in session ? { [key]: session[key] } : {}),
      set: async (values) => Object.assign(session, values),
      remove: async (key) => { delete session[key]; },
    },
  },
  downloads: {
    onCreated: { addListener() {} },
    onChanged: { addListener() {} },
    pause: async (id) => { calls.push(`pause:${id}`); },
    resume: async (id) => { calls.push(`resume:${id}`); },
    cancel: async (id) => { calls.push(`cancel:${id}`); downloads[id].state = "interrupted"; },
    erase: async ({ id }) => { calls.push(`erase:${id}`); },
    search: async ({ id }) => (downloads[id] ? [{ ...downloads[id] }] : []),
  },
};
globalThis.fetch = async (url, options) => {
  sent.push(...JSON.parse(options.body).links);
  return { ok: appAccepts };
};

const { onCreated, onChanged, PROMPT_THRESHOLD } = await import(pathToFileURL(join(root, "takeover.js")).href);

beforeEach(() => {
  downloads = {};
  calls = [];
  sent = [];
  session = {};
  appAccepts = true;
});

function newDownload(id, extra = {}) {
  downloads[id] = {
    id, state: "in_progress", incognito: false, filename: "", mime: "application/x-apple-diskimage",
    url: "https://handbrake.fr/rotation.php?file=HandBrake-1.11.2.dmg", referrer: "https://handbrake.fr/downloads.php",
    ...extra,
  };
  return { ...downloads[id] };
}

// Chrome dosyanın yerini belirledi (pencere yoksa hemen, varsa kullanıcı seçince).
async function determine(id, path) {
  downloads[id].filename = path;
  await onChanged({ id, filename: { previous: "", current: path } });
}

test("pencere yok: yer hemen belli oluyor, uygulamanın kendi klasörüne iner (savePath gönderilmez)", async () => {
  await onCreated(newDownload(1));
  assert.deepEqual(calls, ["pause:1"]);
  await sleep(20);
  await determine(1, "/Users/kadir/Downloads/HandBrake-1.11.2.dmg");
  assert.equal(sent.length, 1);
  assert.equal(sent[0].filename, "HandBrake-1.11.2.dmg");
  assert.equal(sent[0].savePath, undefined);
  assert.equal(sent[0].fromBrowserDownload, true);
  assert.deepEqual(calls, ["pause:1", "cancel:1", "erase:1"]);
});

test("Farklı kaydet penceresi: kullanıcı seçene kadar uygulamaya bir şey gitmez, sonra seçtiği yer gönderilir", async () => {
  await onCreated(newDownload(2));
  // Pencere açık: Chrome'unki duraklatıldı ama uygulamaya henüz gönderilmedi (eskiden bu anda iniyordu).
  await sleep(PROMPT_THRESHOLD + 100);
  assert.equal(sent.length, 0);
  assert.deepEqual(calls, ["pause:2"]);

  await determine(2, "/Users/kadir/Desktop/Kurulumlar/HandBrake Kopya.dmg");
  assert.equal(sent.length, 1);
  assert.equal(sent[0].savePath, "/Users/kadir/Desktop/Kurulumlar/HandBrake Kopya.dmg");
  assert.equal(sent[0].filename, "HandBrake Kopya.dmg");
  assert.deepEqual(calls, ["pause:2", "cancel:2", "erase:2"]);
});

test("Windows yolu da olduğu gibi gönderilir", async () => {
  await onCreated(newDownload(3));
  await sleep(PROMPT_THRESHOLD + 100);
  await determine(3, "C:\\Users\\kadir\\Desktop\\HandBrake.exe");
  assert.equal(sent[0].savePath, "C:\\Users\\kadir\\Desktop\\HandBrake.exe");
  assert.equal(sent[0].filename, "HandBrake.exe");
});

test("pencerede vazgeçildi: hiçbir şey indirilmez", async () => {
  await onCreated(newDownload(4));
  await sleep(50);
  downloads[4].state = "interrupted";
  await onChanged({ id: 4, state: { previous: "in_progress", current: "interrupted" } });
  assert.equal(sent.length, 0);
  assert.equal(Object.keys(session).length, 0, "bekleyen kayıt silinmeli");
  // Geç gelen bir yer olayı da bir şey başlatmaz.
  await determine(4, "/Users/kadir/Desktop/x.dmg");
  assert.equal(sent.length, 0);
});

test("uygulama reddederse Chrome'unki kaldığı yerden sürer (seçilen yere Chrome indirir)", async () => {
  appAccepts = false;
  await onCreated(newDownload(5));
  await sleep(PROMPT_THRESHOLD + 100);
  await determine(5, "/Users/kadir/Desktop/HandBrake.dmg");
  assert.equal(sent.length, 1);
  assert.deepEqual(calls, ["pause:5", "resume:5"]);
});

test("yer oluşturulurken zaten belliyse hemen devralınır", async () => {
  await onCreated(newDownload(6, { filename: "/Users/kadir/Downloads/a.zip" }));
  assert.equal(sent.length, 1);
  assert.equal(sent[0].filename, "a.zip");
  assert.equal(sent[0].savePath, undefined);
});

test("aynı anda gelen iki yer olayı tek indirme başlatır", async () => {
  await onCreated(newDownload(7));
  await sleep(20);
  downloads[7].filename = "/Users/kadir/Downloads/b.zip";
  const delta = { id: 7, filename: { previous: "", current: "/Users/kadir/Downloads/b.zip" } };
  await Promise.all([onChanged(delta), onChanged(delta)]);
  assert.equal(sent.length, 1);
});

test("kullanıcı seçerken Chrome indirmeyi bitirdiyse devralınmaz", async () => {
  await onCreated(newDownload(8));
  await sleep(20);
  downloads[8].state = "complete";
  await determine(8, "/Users/kadir/Desktop/c.zip");
  assert.equal(sent.length, 0);
});
