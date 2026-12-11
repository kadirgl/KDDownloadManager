#if DEBUG
using System.Globalization;

namespace KDDownloadManager.Views;

/// <summary>QA phase 6: with KD_PERF set, how long each list refresh takes, one line each in Support\perf.log
/// ("12:00:01.250 refresh 3.10ms items=… rows=… ws=…MB"; refreshes are coalesced to at most one per 60 ms).</summary>
static class PerfLog
{
    static readonly bool enabled = Environment.GetEnvironmentVariable("KD_PERF") != null;

    public static void Add(string what, double milliseconds, int items, int rows)
    {
        if (!enabled) return;
        var line = string.Create(CultureInfo.InvariantCulture,
            $"{DateTime.Now:HH:mm:ss.fff} {what} {milliseconds:0.00}ms items={items} rows={rows} ws={Environment.WorkingSet / 1048576}MB\n");
        try { File.AppendAllText(Path.Combine(AppFolders.Support, "perf.log"), line); } catch { }
    }
}
#endif
