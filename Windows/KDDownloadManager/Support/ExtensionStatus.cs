using KDDownloadManager.Store;

namespace KDDownloadManager;

/// <summary>Whether the extension is connected in each browser (macOS: DownloadStore.extensionStatus).</summary>
public static class ExtensionStatus
{
    public enum Kind { Connected, BrowserClosed, NotConnected, Disabled, NotInstalled }
    public enum ProblemKind { NotInstalled, NotConnected }

    /// <summary>The extension says hello once a minute; a little slack before it counts as gone.</summary>
    public static readonly TimeSpan ConnectedWindow = TimeSpan.FromSeconds(150);

    /// <summary>The newest signal under any name the browser reports (brandless ones: the shared name).</summary>
    public static DateTimeOffset? LastSignal(DownloadStore store, BrowserExtension.Browser browser) =>
        browser.Signals.Prepend(browser.Name)
            .Select(name => store.ExtensionSeen.TryGetValue(name, out var seen) ? seen : (DateTimeOffset?)null)
            .Max();

    /// <summary>
    /// A recent signal proves the extension is installed and on (a removed or disabled one sends none), even when the
    /// profile settings don't show it (unreadable profile, unfamiliar folder layout). If another installed browser
    /// reports the same name (Chrome and Chrome Beta) the signal could be from either; then the profile settings, where
    /// a removal shows at once, come first.
    /// </summary>
    public static (Kind kind, DateTimeOffset? seen) Of(DownloadStore store, BrowserExtension.Browser browser,
        IReadOnlyList<BrowserExtension.Browser>? browsers = null, DateTimeOffset? now = null)
    {
        var seen = LastSignal(store, browser);
        var recent = seen is { } s && (now ?? DateTimeOffset.Now) - s < ConnectedWindow;
        var sharing = (browsers ?? BrowserExtension.InstalledBrowsers)
            .Any(b => b.Name != browser.Name && b.Signals.Intersect(browser.Signals).Any());
        if (recent && !sharing) return (Kind.Connected, seen);
        var (state, written, _, _) = BrowserExtension.InstallInfo(browser);
        switch (state)
        {
            case BrowserExtension.InstallState.NotInstalled or BrowserExtension.InstallState.Disabled:
                if (recent && written is { } w && seen > w) return (Kind.Connected, seen);
                return (state == BrowserExtension.InstallState.Disabled ? Kind.Disabled : Kind.NotInstalled, seen);
            case BrowserExtension.InstallState.Unknown when seen == null:
                return (Kind.NotInstalled, seen);
        }
        if (recent) return (Kind.Connected, seen);
        return (browser.IsRunning ? Kind.NotConnected : Kind.BrowserClosed, seen);
    }

    public static ProblemKind? Problem(DownloadStore store)
    {
        // A recent signal from any browser (unlisted ones too: Dia, Comet…) means the extension works.
        if (store.ExtensionSeen.Values.Any(seen => DateTimeOffset.Now - seen < ConnectedWindow)) return null;
        var statuses = BrowserExtension.InstalledBrowsers.Select(b => Of(store, b).kind).ToList();
        if (statuses.Count == 0 || statuses.Contains(Kind.Connected)) return null;
        if (statuses.All(k => k is Kind.NotInstalled or Kind.Disabled)) return ProblemKind.NotInstalled;
        if (statuses.Contains(Kind.NotConnected)) return ProblemKind.NotConnected;
        return null;
    }
}
