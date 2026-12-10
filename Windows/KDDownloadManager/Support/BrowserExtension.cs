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
    public sealed record Browser(string Name, string Exe, string ProcessName, string ExtensionsPage, string[]? SignalNames = null)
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

    /// <summary>Browsers that report themselves without a brand name.</summary>
    public const string UnnamedBrowser = "Chromium tabanlı tarayıcı";

    /// <summary>Supported browsers in the order they're listed; anything else Windows knows is skipped (Firefox…).</summary>
    static readonly string[] Order =
    [
        "Google Chrome", "Google Chrome Beta", "Google Chrome Dev", "Google Chrome Canary",
        "Microsoft Edge", "Microsoft Edge Beta", "Microsoft Edge Dev", "Microsoft Edge Canary",
        "Brave", "Brave Beta", "Brave Nightly", "Vivaldi", "Opera", "Opera GX", "Yandex Browser", "Chromium",
    ];

    /// <summary>
    /// Which supported browser an executable is, from its file name and install folder. Only the program's path is
    /// looked at; the app never opens browser profile folders.
    /// </summary>
    public static Browser? Classify(string exe)
    {
        var path = exe.Replace('/', '\\').ToLowerInvariant();
        var file = path[(path.LastIndexOf('\\') + 1)..];
        bool In(string part) => path.Contains(part);
        Browser Make(string name, string process, string page, params string[] signals) =>
            new(name, exe, process, page, signals.Length == 0 ? [name] : signals);
        switch (file)
        {
            case "chrome.exe":
                if (In(@"\chrome sxs\")) return Make("Google Chrome Canary", "chrome", "chrome://extensions", "Google Chrome");
                if (In(@"\chrome beta\")) return Make("Google Chrome Beta", "chrome", "chrome://extensions", "Google Chrome");
                if (In(@"\chrome dev\")) return Make("Google Chrome Dev", "chrome", "chrome://extensions", "Google Chrome");
                if (In(@"\google\chrome\")) return Make("Google Chrome", "chrome", "chrome://extensions");
                return Make("Chromium", "chrome", "chrome://extensions", UnnamedBrowser);
            case "msedge.exe":
                if (In(@"\edge sxs\")) return Make("Microsoft Edge Canary", "msedge", "edge://extensions", "Microsoft Edge");
                if (In(@"\edge beta\")) return Make("Microsoft Edge Beta", "msedge", "edge://extensions", "Microsoft Edge");
                if (In(@"\edge dev\")) return Make("Microsoft Edge Dev", "msedge", "edge://extensions", "Microsoft Edge");
                return Make("Microsoft Edge", "msedge", "edge://extensions");
            case "brave.exe":
                if (In("-beta")) return Make("Brave Beta", "brave", "brave://extensions", "Brave");
                if (In("-nightly")) return Make("Brave Nightly", "brave", "brave://extensions", "Brave");
                return Make("Brave", "brave", "brave://extensions");
            case "vivaldi.exe":
                // Vivaldi reports no brand of its own or Chrome's; the bridge names it from its process (PeerProcess).
                return Make("Vivaldi", "vivaldi", "vivaldi://extensions", UnnamedBrowser);
            case "opera.exe" or "launcher.exe" when In("opera"):
                return In("opera gx") ? Make("Opera GX", "opera", "opera://extensions") : Make("Opera", "opera", "opera://extensions");
            case "browser.exe" when In("yandex"):
                return Make("Yandex Browser", "browser", "browser://extensions", "YaBrowser", "Yandex");
        }
        return null;
    }

    /// <summary>The supported browser connecting to the bridge from <paramref name="clientPort"/> (PeerProcess); null when
    /// it isn't found or isn't one of ours, then the name the extension reports is used.</summary>
    public static string? ConnectingBrowser(int clientPort, int serverPort)
    {
        try
        {
            return PeerProcess.Pid(clientPort, serverPort) is { } pid && PeerProcess.ExePath(pid) is { } exe ? Classify(exe)?.Name : null;
        }
        catch { return null; }
    }

    static (DateTimeOffset date, List<Browser> browsers)? cache;

    /// <summary>
    /// Installed supported browsers, from Windows' own list of browsers (Clients\StartMenuInternet, which every
    /// browser and channel registers, per-user installs under HKCU), plus App Paths for the stable channels.
    /// </summary>
    public static List<Browser> InstalledBrowsers
    {
        get
        {
            if (cache is { } c && DateTimeOffset.Now - c.date < TimeSpan.FromSeconds(30)) return c.browsers;
            var browsers = new List<Browser>();
            foreach (var exe in RegisteredBrowserPrograms())
            {
                if (Classify(exe) is not { } browser || browsers.Any(b => b.Name == browser.Name)) continue;
                browsers.Add(browser);
            }
            browsers = browsers.OrderBy(b => Array.IndexOf(Order, b.Name)).ToList();
            cache = (DateTimeOffset.Now, browsers);
            return browsers;
        }
    }

    static IEnumerable<string> RegisteredBrowserPrograms()
    {
        var found = new List<string>();
        if (!OperatingSystem.IsWindows()) return found;
        foreach (var hive in new[] { Registry.CurrentUser, Registry.LocalMachine })
            foreach (var root in new[] { @"Software\Clients\StartMenuInternet", @"Software\WOW6432Node\Clients\StartMenuInternet" })
            {
                try
                {
                    using var clients = hive.OpenSubKey(root);
                    if (clients == null) continue;
                    foreach (var name in clients.GetSubKeyNames())
                    {
                        using var command = clients.OpenSubKey(name + @"\shell\open\command");
                        if (ProgramPath(command?.GetValue(null) as string) is { } exe) found.Add(exe);
                    }
                }
                catch { }
            }
        foreach (var exe in new[] { "chrome.exe", "msedge.exe", "brave.exe", "vivaldi.exe", "opera.exe" })
            foreach (var hive in new[] { Registry.CurrentUser, Registry.LocalMachine })
            {
                try
                {
                    using var key = hive.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\App Paths\" + exe);
                    if (ProgramPath(key?.GetValue(null) as string) is { } path) found.Add(path);
                }
                catch { }
            }
        return found;
    }

    /// <summary>The program in a registry command line (<c>"C:\…\chrome.exe" --flag</c>), if it exists.</summary>
    internal static string? ProgramPath(string? command)
    {
        if (string.IsNullOrWhiteSpace(command)) return null;
        command = Environment.ExpandEnvironmentVariables(command.Trim());
        string path;
        if (command.StartsWith('"'))
        {
            var end = command.IndexOf('"', 1);
            path = end > 0 ? command[1..end] : command.Trim('"');
        }
        else
        {
            var exe = command.IndexOf(".exe", StringComparison.OrdinalIgnoreCase);
            path = exe > 0 ? command[..(exe + 4)] : command;
        }
        return File.Exists(path) ? path : null;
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
