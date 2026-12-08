using KDDownloadManager.Store;

namespace KDDownloadManager;

/// <summary>Whether the extension is connected in each browser (macOS: DownloadStore.extensionStatus).</summary>
public static class ExtensionStatus
{
    public enum Kind { Connected, BrowserClosed, NotConnected, NotInstalled }
    public enum ProblemKind { NotInstalled, NotConnected }

    /// <summary>The extension says hello once a minute; a little slack before it counts as gone.</summary>
    public static readonly TimeSpan ConnectedWindow = TimeSpan.FromSeconds(150);

    /// <summary>The newest signal under any name the browser reports (brandless ones: the shared name).</summary>
    public static DateTimeOffset? LastSignal(DownloadStore store, BrowserExtension.Browser browser) =>
        browser.Signals.Prepend(browser.Name)
            .Select(name => store.ExtensionSeen.TryGetValue(name, out var seen) ? seen : (DateTimeOffset?)null)
            .Max();

    /// <summary>
    /// Only the extension's own signal counts; the app doesn't read browser profiles. A recent one means installed and
    /// on (a removed or disabled extension sends none); an old one means it was set up there but isn't answering now.
    /// Channels that report the same name (Chrome and Chrome Beta) share their signal.
    /// </summary>
    public static (Kind kind, DateTimeOffset? seen) Of(DownloadStore store, BrowserExtension.Browser browser, DateTimeOffset? now = null)
    {
        var seen = LastSignal(store, browser);
        if (seen == null) return (Kind.NotInstalled, null);
        if ((now ?? DateTimeOffset.Now) - seen < ConnectedWindow) return (Kind.Connected, seen);
        return (browser.IsRunning ? Kind.NotConnected : Kind.BrowserClosed, seen);
    }

    /// <summary>Which copies of the extension answered from this browser lately (store, developer-mode).</summary>
    public static (bool fromStore, bool unpacked) Copies(DownloadStore store, BrowserExtension.Browser browser, DateTimeOffset? now = null)
    {
        bool Recent(Dictionary<string, DateTimeOffset> seen) => browser.Signals.Prepend(browser.Name)
            .Any(name => seen.TryGetValue(name, out var date) && (now ?? DateTimeOffset.Now) - date < ConnectedWindow);
        return (Recent(store.StoreCopySeen), Recent(store.UnpackedCopySeen));
    }

    public static ProblemKind? Problem(DownloadStore store)
    {
        // A recent signal from any browser (unlisted ones too: Dia, Comet…) means the extension works.
        if (store.ExtensionSeen.Values.Any(seen => DateTimeOffset.Now - seen < ConnectedWindow)) return null;
        var statuses = BrowserExtension.InstalledBrowsers.Select(b => Of(store, b).kind).ToList();
        if (statuses.Count == 0) return null;
        if (statuses.All(k => k is Kind.NotInstalled)) return ProblemKind.NotInstalled;
        if (statuses.Contains(Kind.NotConnected)) return ProblemKind.NotConnected;
        return null;
    }
}
