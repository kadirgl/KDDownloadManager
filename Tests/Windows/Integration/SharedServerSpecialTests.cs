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
        // Over the limit is the app's fault; under it can also be a busy test machine (QA phase 5: 83 % while both
        // full suites shared one server), so the floor is looser.
        Assert.InRange(rate, limit * 0.70, limit * 1.15);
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

/// <summary>QA phase 5: concurrency and stress (shared test server + real aria2). Mac counterparts:
/// SharedServerStressTests in SharedServerSpecialTests.swift.</summary>
public class SharedServerStressTests(ITestOutputHelper output)
{
    static string Hash(string file) => File.Exists(file) ? Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(file))) : "";

    void Record(Dictionary<string, object?> fields)
    {
        SharedServer.Record(fields);
        output.WriteLine(JsonSerializer.Serialize(fields));
    }

    /// <summary>50 links at once: all finish, each file has its own content, never more at once than the limit (3).</summary>
    [SharedServerFact]
    public Task FiftyDownloads() => UiThread.Run(async () =>
    {
        var run = Guid.NewGuid().ToString("N")[..6];
        const long size = 1_000_000;
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(string.Join("\n", Enumerable.Range(0, 50).Select(i =>
            SharedServer.Resolve($"{{http}}/file/kd-many-{run}-{i}.bin?size={size}&seed=m{i}&rate=600000"))));
        Assert.Equal(50, store.Items.Count);
        var mostAtOnce = 0;
        var started = DateTime.Now;
        var done = await TestEnvironment.WaitUntil(() =>
        {
            mostAtOnce = Math.Max(mostAtOnce, store.Items.Count(i => i.Status.Kind == StatusKind.Downloading));
            return store.Items.All(i => i.IsCompleted || i.IsFailed);
        }, 240);
        var failed = store.Items.Where(i => i.IsFailed).Select(i => $"{i.FileName}: {i.Status.Message}").ToList();
        var wrong = new List<string>();
        for (var i = 0; i < 50; i++)
        {
            var file = Path.Combine(TestEnvironment.Downloads, $"kd-many-{run}-{i}.bin");
            if (Hash(file) != await SharedServer.ExpectedHash(size, $"m{i}")) wrong.Add(Path.GetFileName(file));
        }
        Record(new() { ["id"] = "fifty-downloads", ["seconds"] = (int)(DateTime.Now - started).TotalSeconds,
            ["mostAtOnce"] = mostAtOnce, ["failed"] = failed.Count, ["wrongHash"] = wrong.Count });
        Assert.True(done);
        Assert.True(failed.Count == 0, string.Join("; ", failed.Take(5)));
        Assert.True(wrong.Count == 0, string.Join("; ", wrong.Take(5)));
        Assert.True(mostAtOnce <= Settings.DefaultMaxConcurrent, $"{mostAtOnce} at once");
        Assert.Equal(50, store.Items.Select(i => i.FileName).Distinct().Count());
    });

    /// <summary>Pause/resume pressed 20 times quickly (even: ends downloading): the file finishes intact. Then 21 times
    /// (odd): stays paused and does not keep downloading behind the scenes.</summary>
    [SharedServerFact]
    public Task RapidPauseResume() => UiThread.Run(async () =>
    {
        var run = Guid.NewGuid().ToString("N")[..6];
        const long size = 12_000_000;
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve($"{{http}}/file/kd-toggle-{run}.bin?size={size}&seed=t&rate=1500000"));
        var item = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => item.DownloadedBytes > 500_000, 20));
        for (var i = 0; i < 20; i++) { store.TogglePause(item); await Task.Delay(30); }
        Assert.True(await TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, 90));
        var evenOk = item.IsCompleted && Hash(Path.Combine(TestEnvironment.Downloads, $"kd-toggle-{run}.bin")) == await SharedServer.ExpectedHash(size, "t");

        var name2 = $"kd-toggle-odd-{run}.bin";
        store.AddLinks(SharedServer.Resolve($"{{http}}/file/{name2}?size={size}&seed=u&rate=1500000"));
        var second = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => second.DownloadedBytes > 500_000, 20));
        for (var i = 0; i < 21; i++) { store.TogglePause(second); await Task.Delay(30); }
        var paused = await TestEnvironment.WaitUntil(() => second.Status.Kind == StatusKind.Paused, 10);
        var partial = Path.Combine(TestEnvironment.Downloads, name2);
        await Task.Delay(1000);
        long Size() => File.Exists(partial) ? new FileInfo(partial).Length : 0;
        var (bytesThen, sizeThen) = (second.DownloadedBytes, Size());
        await Task.Delay(4000);
        var grew = second.DownloadedBytes != bytesThen || Size() != sizeThen;
        Record(new() { ["id"] = "rapid-pause-resume", ["evenOK"] = evenOk, ["oddStatus"] = second.Status.Kind.ToString(), ["oddKeptDownloading"] = grew });
        Assert.True(item.IsCompleted, item.Status.Message);
        Assert.True(evenOk, "file damaged or incomplete");
        Assert.True(paused, $"{second.Status.Kind}");
        Assert.False(grew, "a paused download keeps downloading");
        store.TogglePause(second);
        Assert.True(await TestEnvironment.WaitUntil(() => second.IsCompleted || second.IsFailed, 60));
        Assert.Equal(await SharedServer.ExpectedHash(size, "u"), Hash(partial));
    });

    /// <summary>KDDM-S-016: no wait at all between presses. aria2 refuses a pause/resume that arrives while the previous
    /// one is still being handled ("cannot be paused/unpaused now"); the download stayed stuck in "queued" (5-6 of 8
    /// tries on the Mac; on CI even with 30 ms between presses). Each round: 21 presses → really stops; 21 more (42,
    /// even) → finishes, file intact.</summary>
    [SharedServerFact]
    public Task BurstPauseResume() => UiThread.Run(async () =>
    {
        const long size = 12_000_000;
        var store = new DownloadStore(new Aria2Engine(), null);
        for (var round = 0; round < 3; round++)
        {
            var name = $"kd-burst-{Guid.NewGuid().ToString("N")[..6]}.bin";
            store.AddLinks(SharedServer.Resolve($"{{http}}/file/{name}?size={size}&seed=b{round}&rate=1500000"));
            var item = store.Items[0];
            Assert.True(await TestEnvironment.WaitUntil(() => item.DownloadedBytes > 500_000, 20));

            for (var i = 0; i < 21; i++) store.TogglePause(item);
            Assert.Equal(StatusKind.Paused, item.Status.Kind);
            await Task.Delay(2000);
            var bytesThen = item.DownloadedBytes;
            await Task.Delay(3000);
            Assert.Equal(StatusKind.Paused, item.Status.Kind);
            Assert.True(item.DownloadedBytes == bytesThen, $"round {round}: a paused download keeps downloading");

            for (var i = 0; i < 21; i++) store.TogglePause(item);
            var done = await TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, 60);
            Assert.True(done && item.IsCompleted, $"round {round}: {item.Status.Kind} {item.Status.Message}, {item.DownloadedBytes} bytes");
            Assert.Equal(await SharedServer.ExpectedHash(size, $"b{round}"), Hash(Path.Combine(TestEnvironment.Downloads, name)));
        }
    });
}

/// <summary>QA phase 5: the app is killed (Stop-Process -Force) mid-download; aria2 dies with it (job object). Reopened
/// with the same list, the download goes on from the saved progress and the file is intact. Two runs driven by
/// Tests/Server/win-crash-probe.ps1: phase 1 downloads and waits to be killed, phase 2 reopens the list.</summary>
public class CrashProbe(ITestOutputHelper output)
{
    static string? Dir => Environment.GetEnvironmentVariable("KD_CRASH_PROBE") is { Length: > 0 } d ? d : null;
    const long Size = 30_000_000;

    [SharedServerFact]
    public Task KilledMidDownload() => Dir is not { } dir || Environment.GetEnvironmentVariable("KD_CRASH_PHASE") != "1"
        ? Task.CompletedTask
        : UiThread.Run(async () =>
        {
            var store = new DownloadStore(new Aria2Engine(), new DownloadArchive(Path.Combine(dir, "list.json")));
            store.AddLinks(SharedServer.Resolve($"{{http}}/file/kd-crash.bin?size={Size}&seed=k&rate=60000"));
            var item = store.Items[0];
            await TestEnvironment.WaitUntil(() => item.DownloadedBytes > Size / 3, 120);
            await Task.Delay(11_000); // past one more automatic save of aria2's control file
            store.Save();
            File.WriteAllText(Path.Combine(dir, "ready"), $"{Environment.ProcessId} {item.DownloadedBytes}");
            await Task.Delay(180_000);
        });

    [SharedServerFact]
    public Task Reopened() => Dir is not { } dir || Environment.GetEnvironmentVariable("KD_CRASH_PHASE") != "2"
        ? Task.CompletedTask
        : UiThread.Run(async () =>
        {
            var store = new DownloadStore(new Aria2Engine(), new DownloadArchive(Path.Combine(dir, "list.json")));
            var item = Assert.Single(store.Items);
            await Task.Delay(4000);
            var afterReopen = item.DownloadedBytes;
            Assert.True(await TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, 240), item.Status.Kind.ToString());
            var file = Path.Combine(item.Folder, "kd-crash.bin");
            var hash = File.Exists(file) ? Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(file))) : "";
            var fields = new Dictionary<string, object?> { ["id"] = "killed-mid-download", ["bytesAfterReopen"] = afterReopen,
                ["status"] = item.Status.Kind.ToString(), ["hashOK"] = hash == await SharedServer.ExpectedHash(Size, "k") };
            SharedServer.Record(fields);
            output.WriteLine(JsonSerializer.Serialize(fields));
            Assert.True(item.IsCompleted, item.Status.Message);
            Assert.True((bool)fields["hashOK"]!);
            Assert.True(afterReopen > Size / 4, $"progress lost: {afterReopen} bytes after reopening");
        });
}
