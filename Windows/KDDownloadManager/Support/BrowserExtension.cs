using System.Diagnostics;
using System.Text.Json.Nodes;
using Microsoft.Win32;

namespace KDDownloadManager;

/// <summary>
/// Installing the browser extension (macOS: BrowserExtension). Chromium browsers (Chrome, Edge, Brave, Vivaldi,
/// Opera) all use the same extension, installed from the Chrome Web Store. For those who can't use the store the app
/// copies the bundled extension to %LOCALAPPDATA%\KDDownloadManager\BrowserExtension, which the user loads as an
/// unpacked extension; that copy is refreshed when the app updates and reloads itself on a version change. The two
/// copies have different IDs and both are accepted.
/// </summary>
public static class BrowserExtension
{
    /// <param name="SignalNames">Names the extension reports from this browser (navigator.userAgentData brand; Beta/Canary
    /// channels report the stable one's, brandless browsers <see cref="UnnamedBrowser"/>).</param>
    public sealed record Browser(string Name, string Exe, string ProcessName, string ExtensionsPage, string DataFolder, string[]? SignalNames = null)
    {
        public string[] Signals => SignalNames ?? [Name];

        public bool IsRunning => Process.GetProcessesByName(ProcessName).Length > 0;
    }

    /// <summary>
    /// The ID the Chrome Web Store gave the extension (Developer Dashboard > item > Package). Filled in once the
    /// item exists (<c>scripts/chrome-store.sh set-id &lt;id&gt;</c> fills in the macOS one too). While empty, the
    /// setup screens show the developer-mode install.
    /// </summary>
    public const string StoreExtensionId = "cfpaffdmeoohjngkkfabjdcjhlgjaedd";

    /// <summary>The bundled unpacked copy's ID, fixed in every browser by the repository manifest's "key".</summary>
    public const string UnpackedExtensionId = "necbfaijhfnnoikbppjdjcpfjekefdbk";

    /// <summary>Extension IDs the app accepts requests from (ExtensionBridge.AllowedOrigins).</summary>
    public static readonly string[] ExtensionIds = new[] { StoreExtensionId, UnpackedExtensionId }.Where(id => id.Length > 0).ToArray();

    /// <summary>The extension's Chrome Web Store page; null until the store ID is filled in.</summary>
    // Mağaza kaydı incelemeden geçip yayımlandı mı? Yayımlanana kadar kurulum ekranları uygulamayla gelen kopyayı
    // (geliştirici modu) gösterir; mağaza kimliği yine de kabul edilir. Onaydan sonra true yapılır
    // (scripts/chrome-store.sh live macOS'takini de değiştirir).
    public const bool StoreListingLive = true;

    public static string? StoreUrl => !StoreListingLive || StoreExtensionId.Length == 0 ? null : "https://chromewebstore.google.com/detail/" + StoreExtensionId;

    /// <summary>Opens the store page in that browser (Edge and Opera can install from the Chrome Web Store too).</summary>
    public static bool OpenStorePage(Browser browser)
    {
        if (StoreUrl is not { } url) return false;
        try { Process.Start(new ProcessStartInfo(browser.Exe) { ArgumentList = { url } }); }
        catch { Shell.OpenUrl(url); }
        return true;
    }

    public static void OpenExtensionsPage(Browser browser)
    {
        try { Process.Start(new ProcessStartInfo(browser.Exe) { ArgumentList = { browser.ExtensionsPage } }); } catch { }
    }

    static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string Roaming = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);

    static readonly string ProgramFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
    static readonly string ProgramFilesX86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);

    /// <summary>Browsers that report themselves without a brand name.</summary>
    public const string UnnamedBrowser = "Chromium tabanlı tarayıcı";

    /// <summary>
    /// Known Chromium browsers. <c>exe</c> is looked up in App Paths (stable channels register it); <c>folders</c> are
    /// the usual install folders, relative to Program Files / Program Files (x86) / %LOCALAPPDATA% — per-user installs
    /// (Opera, Opera GX, Vivaldi, Yandex) and Beta/Dev/Canary channels often don't register App Paths at all.
    /// </summary>
    static readonly (string name, string exe, string[] folders, string page, string data, string[] signal)[] Candidates =
    [
        ("Google Chrome", "chrome.exe", [@"Google\Chrome\Application"], "chrome://extensions", Path.Combine(Local, @"Google\Chrome\User Data"), ["Google Chrome"]),
        ("Google Chrome Beta", "chrome.exe", [@"Google\Chrome Beta\Application"], "chrome://extensions", Path.Combine(Local, @"Google\Chrome Beta\User Data"), ["Google Chrome"]),
        ("Google Chrome Dev", "chrome.exe", [@"Google\Chrome Dev\Application"], "chrome://extensions", Path.Combine(Local, @"Google\Chrome Dev\User Data"), ["Google Chrome"]),
        ("Google Chrome Canary", "chrome.exe", [@"Google\Chrome SxS\Application"], "chrome://extensions", Path.Combine(Local, @"Google\Chrome SxS\User Data"), ["Google Chrome"]),
        ("Microsoft Edge", "msedge.exe", [@"Microsoft\Edge\Application"], "edge://extensions", Path.Combine(Local, @"Microsoft\Edge\User Data"), ["Microsoft Edge"]),
        ("Microsoft Edge Beta", "msedge.exe", [@"Microsoft\Edge Beta\Application"], "edge://extensions", Path.Combine(Local, @"Microsoft\Edge Beta\User Data"), ["Microsoft Edge"]),
        ("Microsoft Edge Dev", "msedge.exe", [@"Microsoft\Edge Dev\Application"], "edge://extensions", Path.Combine(Local, @"Microsoft\Edge Dev\User Data"), ["Microsoft Edge"]),
        ("Microsoft Edge Canary", "msedge.exe", [@"Microsoft\Edge SxS\Application"], "edge://extensions", Path.Combine(Local, @"Microsoft\Edge SxS\User Data"), ["Microsoft Edge"]),
        ("Brave", "brave.exe", [@"BraveSoftware\Brave-Browser\Application"], "brave://extensions", Path.Combine(Local, @"BraveSoftware\Brave-Browser\User Data"), ["Brave"]),
        ("Brave Beta", "brave.exe", [@"BraveSoftware\Brave-Browser-Beta\Application"], "brave://extensions", Path.Combine(Local, @"BraveSoftware\Brave-Browser-Beta\User Data"), ["Brave"]),
        ("Brave Nightly", "brave.exe", [@"BraveSoftware\Brave-Browser-Nightly\Application"], "brave://extensions", Path.Combine(Local, @"BraveSoftware\Brave-Browser-Nightly\User Data"), ["Brave"]),
        ("Vivaldi", "vivaldi.exe", [@"Vivaldi\Application"], "vivaldi://extensions", Path.Combine(Local, @"Vivaldi\User Data"), [UnnamedBrowser]),
        ("Opera", "opera.exe", [@"Programs\Opera", "Opera"], "opera://extensions", Path.Combine(Roaming, @"Opera Software\Opera Stable"), ["Opera"]),
        ("Opera GX", "opera.exe", [@"Programs\Opera GX", "Opera GX"], "opera://extensions", Path.Combine(Roaming, @"Opera Software\Opera GX Stable"), ["Opera GX"]),
        ("Yandex Browser", "browser.exe", [@"Yandex\YandexBrowser\Application"], "browser://extensions", Path.Combine(Local, @"Yandex\YandexBrowser\User Data"), ["YaBrowser", "Yandex"]),
        ("Chromium", "chrome.exe", [@"Chromium\Application"], "chrome://extensions", Path.Combine(Local, @"Chromium\User Data"), [UnnamedBrowser]),
    ];

    static (DateTimeOffset date, List<Browser> browsers)? cache;

    public static List<Browser> InstalledBrowsers
    {
        get
        {
            if (cache is { } c && DateTimeOffset.Now - c.date < TimeSpan.FromSeconds(30)) return c.browsers;
            var browsers = new List<Browser>();
            foreach (var (name, exe, folders, page, data, signal) in Candidates)
            {
                // The usual install folder first: App Paths names only the stable channel (chrome.exe of Beta and Canary
                // would resolve to Chrome's).
                var path = FindInFolders(exe, folders);
                if (path == null && (name is "Google Chrome" or "Microsoft Edge" or "Brave" or "Vivaldi" or "Opera" or "Yandex Browser"
                                     || (name == "Chromium" && Directory.Exists(data))))
                    path = FindExe(exe);
                if (name == "Google Chrome" && path != null && !Directory.Exists(Path.Combine(Local, @"Google\Chrome")) && path.Contains("Chromium")) path = null;
                if (path != null && !browsers.Any(b => string.Equals(b.Exe, path, StringComparison.OrdinalIgnoreCase)))
                    browsers.Add(new Browser(name, path, Path.GetFileNameWithoutExtension(exe), page, data, signal));
            }
            cache = (DateTimeOffset.Now, browsers);
            return browsers;
        }
    }

    static string? FindInFolders(string exe, string[] folders)
    {
        foreach (var root in new[] { ProgramFiles, ProgramFilesX86, Local })
            foreach (var folder in folders)
            {
                if (string.IsNullOrEmpty(root)) continue;
                var path = Path.Combine(root, folder, exe);
                if (File.Exists(path)) return path;
            }
        return null;
    }

    static string? FindExe(string exe)
    {
        foreach (var hive in new[] { Registry.CurrentUser, Registry.LocalMachine })
        {
            using var key = hive.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\App Paths\" + exe);
            if (key?.GetValue(null) is string path && File.Exists(path.Trim('"'))) return path.Trim('"');
        }
        return null;
    }

    public enum InstallState { Installed, Disabled, NotInstalled, Unknown }

    /// <summary>Install state; when the browser last wrote it; whether the store copy and the unpacked copy are enabled.</summary>
    public readonly record struct Install(InstallState State, DateTimeOffset? Written, bool FromStore = false, bool Unpacked = false);

    /// <summary>
    /// Whether the browser profile's (Secure) Preferences list the extension. These are settings files, not the
    /// cookie store; only the extension's own entry is looked at.
    /// </summary>
    public static Install InstallInfo(Browser browser)
    {
        if (!Directory.Exists(browser.DataFolder)) return new(InstallState.Unknown, null);
        var profiles = new List<string> { browser.DataFolder };
        try
        {
            profiles.AddRange(Directory.GetDirectories(browser.DataFolder)
                .Where(d => Path.GetFileName(d) == "Default" || Path.GetFileName(d).StartsWith("Profile ")));
        }
        catch { }
        bool readAny = false, disabled = false, fromStore = false, unpacked = false;
        DateTimeOffset? written = null;
        foreach (var profile in profiles)
        {
            foreach (var file in new[] { "Secure Preferences", "Preferences" })
            {
                if (ExtensionSettings(Path.Combine(profile, file)) is not { } entry) continue;
                readAny = true;
                written = written is { } w && w > entry.modified ? w : entry.modified;
                foreach (var id in ExtensionIds)
                {
                    if (entry.settings[id] is not JsonObject ext || (ext["path"] == null && ext["location"] == null)) continue;
                    if (IsDisabled(ext)) disabled = true;
                    else if (id == UnpackedExtensionId) unpacked = true;
                    else fromStore = true;
                }
            }
        }
        var state = fromStore || unpacked ? InstallState.Installed
            : disabled ? InstallState.Disabled
            : readAny ? InstallState.NotInstalled : InstallState.Unknown;
        return new(state, written, fromStore, unpacked);
    }

    static bool IsDisabled(JsonObject entry)
    {
        if (entry["state"] is JsonValue s && s.TryGetValue<int>(out var state) && state == 0) return true;
        if (entry["disable_reasons"] is JsonValue r && r.TryGetValue<int>(out var reasons)) return reasons != 0;
        if (entry["disable_reasons"] is JsonArray list) return list.Count > 0;
        return false;
    }

    static readonly Dictionary<string, (DateTimeOffset modified, JsonObject settings)> parsed = new();

    static (JsonObject settings, DateTimeOffset modified)? ExtensionSettings(string file)
    {
        try
        {
            if (!File.Exists(file)) return null;
            DateTimeOffset modified = File.GetLastWriteTimeUtc(file);
            if (parsed.TryGetValue(file, out var cached) && cached.modified == modified) return (cached.settings, modified);
            using var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var settings = (JsonNode.Parse(stream)?["extensions"]?["settings"] as JsonObject) ?? new JsonObject();
            parsed[file] = (modified, settings);
            return (settings, modified);
        }
        catch { return null; }
    }

    // Developer-mode install (for those who can't use the store)

    /// <summary>The folder the browser loads (unpacked).</summary>
    public static string Folder => Path.Combine(AppFolders.Support, "BrowserExtension");

    /// <summary>The extension shipped with the app (next to the exe), or the repository's copy in a dev build.</summary>
    static string? Source
    {
        get
        {
            var bundled = Path.Combine(AppFolders.AppDir, "BrowserExtension");
            if (File.Exists(Path.Combine(bundled, "manifest.json"))) return bundled;
#if DEBUG
            for (var dir = new DirectoryInfo(AppFolders.AppDir); dir != null; dir = dir.Parent)
            {
                var repo = Path.Combine(dir.FullName, "ChromeExtension");
                if (File.Exists(Path.Combine(repo, "manifest.json"))) return repo;
            }
#endif
            return null;
        }
    }

    public static bool RefreshFolder()
    {
        if (Source is not { } source) return false;
        if (Version(Folder) is { } current && current == Version(source)) return true;
        try
        {
            var staging = Folder + ".new";
            if (Directory.Exists(staging)) Directory.Delete(staging, true);
            CopyDirectory(source, staging);
            if (Directory.Exists(Folder)) Directory.Delete(Folder, true);
            Directory.Move(staging, Folder);
            return true;
        }
        catch { return false; }
    }

    static void CopyDirectory(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (var file in Directory.GetFiles(from)) File.Copy(file, Path.Combine(to, Path.GetFileName(file)), true);
        foreach (var dir in Directory.GetDirectories(from)) CopyDirectory(dir, Path.Combine(to, Path.GetFileName(dir)));
    }

    public static string? InstalledVersion => Version(Folder);

    static string? Version(string folder)
    {
        try { return JsonNode.Parse(File.ReadAllText(Path.Combine(folder, "manifest.json")))?["version"]?.GetValue<string>(); }
        catch { return null; }
    }

    /// <summary>Prepares the folder, copies its path, shows it in Explorer and opens the browser's extensions page.</summary>
    public static bool BeginInstall(Browser browser)
    {
        if (!RefreshFolder()) return false;
        Shell.Copy(Folder);
        Shell.Reveal(Folder, Folder);
        try { Process.Start(new ProcessStartInfo(browser.Exe) { ArgumentList = { browser.ExtensionsPage } }); } catch { }
        return true;
    }
}
