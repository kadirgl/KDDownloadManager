using System.Diagnostics;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;
using Xunit.Abstractions;

namespace KDDownloadManager.Tests;

/// <summary>QA phase 5: cancel while ffmpeg merges the separately downloaded picture and sound. No ffmpeg may stay
/// running, no half output (".mp4", ".temp.mp4", ".part", fragments) or temporary folder may be left. ~250 MB of picture
/// is made so the merge can be caught (Mac: MergeCancelTests.swift). Windows only.</summary>
public class MergeCancelTests(ITestOutputHelper output)
{
    static void MakeFixture(string folder, string ffmpeg)
    {
        (string[] Input, string[] Codec, string Name, string Segment)[] jobs =
        [
            (["-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30"], ["-c:v", "libx264", "-preset", "ultrafast", "-b:v", "30M", "-g", "60"], "video", "v_%d.ts"),
            (["-f", "lavfi", "-i", "sine=frequency=440"], ["-c:a", "aac"], "audio", "a_%d.aac"),
        ];
        foreach (var job in jobs)
        {
            var info = new ProcessStartInfo(ffmpeg) { WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true };
            foreach (var a in (string[])["-loglevel", "error", "-y", .. job.Input, "-t", "60", .. job.Codec, "-f", "hls", "-hls_time", "4",
                "-hls_playlist_type", "vod", "-hls_segment_filename", job.Segment, job.Name + ".m3u8"])
                info.ArgumentList.Add(a);
            using var process = Process.Start(info)!;
            process.WaitForExit();
            Assert.Equal(0, process.ExitCode);
        }
        File.WriteAllText(Path.Combine(folder, "master.m3u8"), """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Ses",LANGUAGE="tr",DEFAULT=YES,AUTOSELECT=YES,URI="audio.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=30000000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",AUDIO="aud"
            video.m3u8

            """.Replace("\r\n", "\n"));
    }

    static int FfmpegCount() => Process.GetProcessesByName("ffmpeg").Length;

    [WindowsFact]
    public Task CancelWhileMerging() => UiThread.Run(async () =>
    {
        var ffmpeg = Tools.Find("ffmpeg");
        Assert.NotNull(Tools.Find("yt-dlp"));
        Assert.NotNull(ffmpeg);
        var fixture = TestEnvironment.Scratch();
        MakeFixture(fixture, ffmpeg!);
        using var server = new TestServer();
        foreach (var file in Directory.GetFiles(fixture))
        {
            var name = Path.GetFileName(file);
            var type = name.EndsWith(".m3u8") ? "application/vnd.apple.mpegurl" : name.EndsWith(".ts") ? "video/mp2t" : "audio/aac";
            server.Route("/film/" + name, TestServer.Response.File(File.ReadAllBytes(file), new() { ["Content-Type"] = type }));
        }
        // Whether the cancel lands while ffmpeg runs is timing (the merge can take ~1 s under load): up to 3 tries
        // until it does. Cleanup is checked on every try.
        var atCancel = 0;
        for (var attempt = 1; attempt <= 3; attempt++)
        {
            var ffmpegBefore = FfmpegCount();
            var store = new DownloadStore(new YtDlpEngine(), null);
            store.Add([new DownloadRequest(server.Url("/film/master.m3u8")) { Video = true, SaveAs = "Birlesme Testi" }]);
            var item = store.Items[0];
            var folder = item.Folder;
            var sawProcessing = false;
            var deadline = DateTime.UtcNow.AddSeconds(180);
            while (DateTime.UtcNow < deadline && !item.IsCompleted && !item.IsFailed)
            {
                if (item.Status.Kind == StatusKind.Processing) { sawProcessing = true; break; }
                await Task.Delay(20);
            }
            // "Processing" comes when yt-dlp announces the merge; wait for ffmpeg to start.
            await TestEnvironment.WaitUntil(() => FfmpegCount() > ffmpegBefore, 5);
            atCancel = FfmpegCount() - ffmpegBefore;
            store.Cancel(item);
            var caches = Path.Combine(AppFolders.Caches, "yt-dlp");
            var own = Path.Combine(caches, item.Id.ToString().ToUpperInvariant());
            var cancelled = DateTime.UtcNow;
            // The download folder is shared with the other tests: only this download's files count.
            string[] OwnFiles() => Directory.GetFiles(folder, "Birlesme Testi*");
            var cleaned = await TestEnvironment.WaitUntil(() => FfmpegCount() <= ffmpegBefore && OwnFiles().Length == 0, 10);
            var tempGone = await TestEnvironment.WaitUntil(() => !Directory.Exists(own), 20);
            var tempSeconds = (DateTime.UtcNow - cancelled).TotalSeconds;
            var left = OwnFiles().Select(Path.GetFileName).ToList();
            var temporary = Directory.Exists(own) ? Directory.GetFileSystemEntries(own).Select(Path.GetFileName).ToList() : [];
            output.WriteLine($"QA merge-cancel #{attempt}: processing={sawProcessing} ffmpegAtCancel={atCancel} left=[{string.Join(",", left)}] tempGone={tempGone} after {tempSeconds:0.0}s, in it=[{string.Join(",", temporary.Take(8))}] ({temporary.Count})");
            Assert.True(sawProcessing, $"merge not caught ({item.Status.Kind})");
            Assert.True(cleaned, $"left after cancel: {string.Join(", ", left)}; ffmpeg running: {FfmpegCount() - ffmpegBefore}");
            Assert.True(tempGone, $"temporary folder left: {temporary.Count} entries");
            Assert.Empty(store.Items);
            if (atCancel > 0) break;
        }
        Assert.True(atCancel > 0, "no merging ffmpeg when cancelled in 3 tries");
    });
}
