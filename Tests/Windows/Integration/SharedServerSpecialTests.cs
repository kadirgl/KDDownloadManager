using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text.Json;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;
using Xunit.Abstractions;

namespace KDDownloadManager.Tests;

/// <summary>
/// QA phase 3: step-by-step scenarios that do not fit the table (shared test server + real aria2). The Mac
/// counterparts are in SharedServerSpecialTests.swift. Each runs on its own test UI thread with its own store.
/// </summary>
public class SharedServerSpecialTests(ITestOutputHelper output)
{
    static string Unique(string name) =>
        Path.GetFileNameWithoutExtension(name) + "-" + Guid.NewGuid().ToString("N")[..6] + Path.GetExtension(name);

    static Task<bool> Finished(DownloadItem item, double seconds) => TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, seconds);

    static async Task<string> Json(string path) => await new HttpClient().GetStringAsync(SharedServer.Resolve("{http}" + path));

    static string Hash(string file) => Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(file)));

    void Record(Dictionary<string, object?> fields)
    {
        SharedServer.Record(fields);
        output.WriteLine(JsonSerializer.Serialize(fields));
    }

    /// <summary>The file changed on the server while paused (new ETag). A mix of the old and new file must not count
    /// as completed (silent corruption). Known open issue KDDM-S-004: recorded, not asserted.</summary>
    [SharedServerFact]
    public Task ContentChangedWhilePaused() => UiThread.Run(async () =>
    {
        var name = Unique("kd-change.bin");
        const long size = 16_000_000;
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve($"{{http}}/changing/{name}?size={size}&rate=300000"));
        var item = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => item.DownloadedBytes > size / 4, 30));
        var before = $"{item.Status.Kind} {item.DownloadedBytes}/{item.TotalBytes}";
        store.TogglePause(item);
        var paused = await TestEnvironment.WaitUntil(() => item.Status.Kind == StatusKind.Paused, 10);
        Assert.True(paused, $"before pause: {before}; now: {item.Status.Kind} {item.Status.Message} {item.DownloadedBytes}/{item.TotalBytes}");
        await Json($"/_flip/{name}");
        store.TogglePause(item);
        Assert.True(await Finished(item, 120));
        var file = Path.Combine(TestEnvironment.Downloads, name);
        var hash = File.Exists(file) ? Hash(file) : "";
        var outcome = !item.IsCompleted ? "failed"
            : hash == await SharedServer.ExpectedHash(size, "1.1") ? "new"
            : hash == await SharedServer.ExpectedHash(size, "1.0") ? "old" : "mixed";
        Record(new() { ["id"] = "content-changed-while-paused", ["status"] = item.Status.Kind.ToString(), ["outcome"] = outcome });
        store.Cancel(item);
    });

    /// <summary>The server sends the headers and 64 KiB, then nothing. The download must not stay "downloading · 0 B/s".</summary>
    [SharedServerFact]
    public Task StalledServer() => UiThread.Run(async () =>
    {
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve($"{{http}}/stall/{Unique("kd-stall.bin")}?size=5000000"));
        var item = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => item.DownloadedBytes > 0, 15));
        var started = DateTime.UtcNow;
        var noticed = await TestEnvironment.WaitUntil(() => item.Status.Kind != StatusKind.Downloading, 150);
        Record(new() { ["id"] = "stalled-server", ["status"] = item.Status.Kind.ToString(), ["secondsUntilNoticed"] = (int)(DateTime.UtcNow - started).TotalSeconds });
        Assert.True(noticed);
        Assert.False(item.IsCompleted);
        store.Cancel(item);
    });

    /// <summary>A very large file: the size shows right and cancelling removes the partial file. The disk space it
    /// takes is recorded (NTFS fills the gaps up to the farthest segment with zeros). 4 GiB on the VM, which has
    /// ~15 GB free; KD_TEST_HUGE_BYTES overrides it (10 GiB = 10737418240).</summary>
    [SharedServerFact]
    public Task HugeFile() => UiThread.Run(async () =>
    {
        var total = long.TryParse(Environment.GetEnvironmentVariable("KD_TEST_HUGE_BYTES"), out var bytes) ? bytes : 4L << 30;
        var name = Unique("kd-huge.bin");
        var drive = new DriveInfo(Path.GetPathRoot(TestEnvironment.Downloads)!);
        var freeBefore = drive.AvailableFreeSpace;
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve($"{{http}}/huge/{name}?size={total}&rate=1000000"));
        var item = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => item.TotalBytes == total && item.DownloadedBytes > 5_000_000, 60));
        await Task.Delay(3000);
        drive = new DriveInfo(drive.Name);
        var used = freeBefore - drive.AvailableFreeSpace;
        var file = Path.Combine(TestEnvironment.Downloads, name);
        Record(new() { ["id"] = "huge-file", ["total"] = total, ["diskUsed"] = used, ["length"] = new FileInfo(file).Length });
        store.Cancel(item);
        Assert.True(await TestEnvironment.WaitUntil(() => !File.Exists(file) && !File.Exists(file + ".aria2"), 30));
    });

    /// <summary>A 1 MiB/s limit on one download. Target ±10%; the test stops at ±15% (see the Mac test) and records
    /// the measured speed.</summary>
    [SharedServerFact]
    public Task SpeedLimitAccuracy() => UiThread.Run(async () =>
    {
        const long limit = 1_048_576;
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve($"{{http}}/file/{Unique("kd-limit.bin")}?size=80000000"), speedLimit: limit);
        var item = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => item.DownloadedBytes > 0, 15));
        await Task.Delay(5000);
        var (startBytes, startTime) = (item.DownloadedBytes, DateTime.UtcNow);
        await Task.Delay(20000);
        var rate = (item.DownloadedBytes - startBytes) / (DateTime.UtcNow - startTime).TotalSeconds;
        Record(new() { ["id"] = "speed-limit", ["limit"] = limit, ["measured"] = (long)rate });
        Assert.InRange(rate, limit * 0.85, limit * 1.15);
        store.Cancel(item);
    });

    /// <summary>A file with the same name is in the folder: the old one stays intact, the new one gets another name.</summary>
    [SharedServerFact]
    public Task NameConflict() => UiThread.Run(async () =>
    {
        var name = Unique("kd-conflict.bin");
        var old = Path.Combine(TestEnvironment.Downloads, name);
        File.WriteAllText(old, "eski dosya");
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve($"{{http}}/file/{name}?seed=21"));
        var item = store.Items[0];
        Assert.True(await Finished(item, 60));
        Assert.True(item.IsCompleted, item.Status.Message);
        Assert.Equal("eski dosya", File.ReadAllText(old));
        Record(new() { ["id"] = "name-conflict", ["file"] = Path.GetFileName(item.Destination) });
        Assert.NotEqual(name, Path.GetFileName(item.Destination));
        Assert.Equal(await SharedServer.ExpectedHash(3_000_000, "21"), Hash(item.Destination!));
        store.Cancel(item);
    });

    /// <summary>The user deletes the partial file during the download. On Windows aria2 keeps it open, so the delete
    /// may be refused; either way no "completed" row for a file that is not there.</summary>
    [SharedServerFact]
    public Task PartialFileDeleted() => UiThread.Run(async () =>
    {
        var name = Unique("kd-deleted.bin");
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve($"{{http}}/file/{name}?size=8000000&rate=400000"));
        var item = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => item.DownloadedBytes > 1_000_000, 20));
        string deletion;
        try { File.Delete(Path.Combine(TestEnvironment.Downloads, name)); deletion = "deleted"; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { deletion = "refused: " + e.GetType().Name; }
        await Finished(item, 90);
        var exists = item.Destination is { } d && File.Exists(d);
        Record(new() { ["id"] = "partial-deleted", ["deletion"] = deletion, ["status"] = item.Status.Kind.ToString(), ["message"] = item.Status.Message,
            ["destination"] = item.Destination, ["fileExists"] = exists, ["folder"] = string.Join(",", Directory.GetFiles(TestEnvironment.Downloads, Path.GetFileNameWithoutExtension(name) + "*").Select(Path.GetFileName)) });
        Assert.True(!item.IsCompleted || exists, "completed, but the file is not there");
        store.Cancel(item);
    });

    /// <summary>"Save as" into a folder the user cannot write to: recorded (the Mac falls back to the download folder).</summary>
    [SharedServerFact]
    public Task UnwritableFolder() => UiThread.Run(async () =>
    {
        var locked = TestEnvironment.Scratch();
        var info = new DirectoryInfo(locked);
        var security = info.GetAccessControl();
        var deny = new FileSystemAccessRule(WindowsIdentity.GetCurrent().User!,
            FileSystemRights.CreateFiles | FileSystemRights.WriteData | FileSystemRights.AppendData, AccessControlType.Deny);
        security.AddAccessRule(deny);
        info.SetAccessControl(security);
        try
        {
            var store = new DownloadStore(new Aria2Engine(), null);
            store.Add([new DownloadRequest(SharedServer.Resolve("{http}/file/kd-locked.bin"), "kd-locked.bin")
                { FromBrowserDownload = true, SavePath = Path.Combine(locked, "kd-locked.bin") }]);
            var item = store.Items[0];
            Assert.True(await Finished(item, 60));
            Record(new() { ["id"] = "unwritable-folder", ["status"] = item.Status.Kind.ToString(), ["message"] = item.Status.Message, ["destination"] = item.Destination });
            store.Cancel(item);
        }
        finally
        {
            security.RemoveAccessRule(deny);
            info.SetAccessControl(security);
        }
    });
}

/// <summary>
/// QA phase 3, orphan processes: run only by Tests/Server/win-orphan-probe.ps1 (KD_ORPHAN_PROBE=token). Starts two
/// yt-dlp downloads from the shared server, cancels the second after 4 s and then waits; the script kills this test
/// process (as a crash would) and lists the yt-dlp/aria2c/ffmpeg processes still alive.
/// </summary>
public class OrphanProbe
{
    [SharedServerFact]
    public Task YtDlpChildrenFollowTheApp() => Environment.GetEnvironmentVariable("KD_ORPHAN_PROBE") is not { Length: > 0 } token
        ? Task.CompletedTask
        : UiThread.Run(async () =>
        {
            var store = new DownloadStore(new RoutingEngine(new Aria2Engine(), new YtDlpEngine()), null);
            store.AddLinks(SharedServer.Resolve($"{{http}}/file/v-crash-{token}.mp4?size=100000000&rate=100000") + "\n"
                + SharedServer.Resolve($"{{http}}/file/v-cancel-{token}.mp4?size=100000000&rate=100000"));
            await Task.Delay(4000);
            store.Cancel(store.Items.First(i => i.Url.Contains("v-cancel-")));
            Console.WriteLine("ORPHAN-PROBE cancelled");
            await Task.Delay(120_000);
        });
}
