using System.Diagnostics;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;

namespace KDDownloadManager.Tests;

/// <summary>
/// Generic HLS cases with the real yt-dlp.exe, ffmpeg.exe (and aria2c.exe when segmented); a local server, a 6-second video
/// made by ffmpeg (Mac: Tests/Mac/Integration/HLSProtectionTests.swift). Windows only.
/// - standard HLS encryption (METHOD=AES-128, the key from a plain URL; not DRM) and segments named ".jpg", ".html" or
///   with no extension, as some sites do,
/// - a server that hands out the playlist, key and segments only to requests that look like the embedded player's
///   (Referer and Origin): the headers the extension captured must reach yt-dlp and aria2c,
/// - DRM playlists (SAMPLE-AES, Widevine, FairPlay): the download fails as "protected", not with an "ffmpeg" error.
/// </summary>
public class HlsProtectionTests
{
    const string Player = "http://player.test";
    static readonly string[] SegmentNames = ["seg/a.jpg", "seg/b", "seg/c.html"];
    const string AesKey = "#EXT-X-KEY:METHOD=AES-128,URI=\"k/key.bin\",IV=0x00000000000000000000000000000000";

    /// <summary>An AES-128 encrypted playlist of three segments served as ".jpg", extensionless and ".html".</summary>
    static (string Playlist, Dictionary<string, byte[]> Files) MakeFixture()
    {
        var ffmpeg = Tools.Find("ffmpeg");
        Assert.NotNull(Tools.Find("yt-dlp"));
        Assert.NotNull(ffmpeg);
        var folder = TestEnvironment.Scratch();
        var key = System.Security.Cryptography.RandomNumberGenerator.GetBytes(16);
        File.WriteAllBytes(Path.Combine(folder, "key.bin"), key);
        File.WriteAllText(Path.Combine(folder, "keyinfo.txt"), $"k/key.bin\n{Path.Combine(folder, "key.bin")}\n");
        var info = new ProcessStartInfo(ffmpeg!) { WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true };
        foreach (var a in (string[])["-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=320x180:rate=25", "-f", "lavfi",
            "-i", "sine=frequency=440", "-t", "6", "-c:v", "libx264", "-g", "25", "-c:a", "aac", "-f", "hls", "-hls_time", "2",
            "-hls_playlist_type", "vod", "-hls_key_info_file", "keyinfo.txt", "-hls_segment_filename", "part_%d.ts", "index.m3u8"])
            info.ArgumentList.Add(a);
        using (var process = Process.Start(info)!)
        {
            process.WaitForExit();
            Assert.Equal(0, process.ExitCode);
        }
        var playlist = File.ReadAllText(Path.Combine(folder, "index.m3u8")).Replace("\r\n", "\n");
        Assert.Contains(AesKey, playlist);
        var files = new Dictionary<string, byte[]> { ["k/key.bin"] = key };
        for (var i = 0; i < SegmentNames.Length; i++)
        {
            playlist = playlist.Replace($"part_{i}.ts", SegmentNames[i]);
            files[SegmentNames[i]] = File.ReadAllBytes(Path.Combine(folder, $"part_{i}.ts"));
        }
        return (playlist, files);
    }

    /// <summary>Everything under /cdn/ only with the player's Referer and Origin (403 otherwise).</summary>
    static TestServer Serve(string playlist, Dictionary<string, byte[]> files)
    {
        var server = new TestServer();
        Func<TestServer.Request, TestServer.Response> Guarded(TestServer.Response response) => request =>
            request.Headers.GetValueOrDefault("origin") == Player && request.Headers.GetValueOrDefault("referer")?.StartsWith(Player + "/") == true
                ? response
                : TestServer.Response.Code(403);
        server.Route("/cdn/index.txt", Guarded(TestServer.Response.Text(playlist)));
        foreach (var (name, data) in files)
        {
            var type = name.EndsWith(".jpg") ? "image/jpeg" : name.EndsWith(".html") ? "text/html" : "application/octet-stream";
            server.Route("/cdn/" + name, Guarded(TestServer.Response.File(data, new() { ["Content-Type"] = type })));
        }
        return server;
    }

    static async Task<DownloadItem> Download(DownloadRequest request)
    {
        var store = new DownloadStore(new YtDlpEngine(), null);
        store.Add([request]);
        var item = store.Items[0];
        await TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, 120);
        return item;
    }

    /// <summary>A 40-second HLS stream with separate video and audio playlists (1-second segments v000–v039.ts,
    /// a000–a039.ts) at /s/master.m3u8. <paramref name="handler"/> may answer for a segment (null: the file itself).</summary>
    static void ServeSplitStream(TestServer server, Func<string, TestServer.Response, Func<TestServer.Request, TestServer.Response>?> handler)
    {
        var ffmpeg = Tools.Find("ffmpeg");
        Assert.NotNull(ffmpeg);
        var folder = TestEnvironment.Scratch();
        foreach (var (input, codec, prefix) in new[] {
            ("testsrc=size=320x180:rate=25", new[] { "-c:v", "libx264", "-g", "25", "-an" }, "v"),
            ("sine=frequency=440", new[] { "-c:a", "aac" }, "a") })
        {
            var info = new ProcessStartInfo(ffmpeg!) { WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true };
            foreach (var a in new[] { "-loglevel", "error", "-y", "-f", "lavfi", "-i", input, "-t", "40" }.Concat(codec)
                .Concat(["-f", "hls", "-hls_time", "1", "-hls_playlist_type", "vod", "-hls_segment_filename", $"{prefix}%03d.ts", $"{prefix}.m3u8"]))
                info.ArgumentList.Add(a);
            using var process = Process.Start(info)!;
            process.WaitForExit();
            Assert.Equal(0, process.ExitCode);
        }
        const string master = "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"Türkçe\",DEFAULT=YES,AUTOSELECT=YES,URI=\"a.m3u8\"\n"
            + "#EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=320x180,CODECS=\"avc1.64000d,mp4a.40.2\",AUDIO=\"aud\"\nv.m3u8\n";
        server.Route("/s/master.m3u8", TestServer.Response.Text(master, new() { ["Content-Type"] = "application/vnd.apple.mpegurl" }));
        foreach (var path in Directory.GetFiles(folder).Where(f => f.EndsWith(".m3u8") || f.EndsWith(".ts")))
        {
            var name = Path.GetFileName(path);
            var file = TestServer.Response.File(File.ReadAllBytes(path),
                new() { ["Content-Type"] = name.EndsWith(".ts") ? "video/mp2t" : "application/vnd.apple.mpegurl" });
            if (handler(name, file) is { } custom) server.Route("/s/" + name, custom);
            else server.Route("/s/" + name, file);
        }
    }

    /// <summary>
    /// yt-dlp's resume record (.ytdl) can disagree with .part in parallel downloads: threads race on the fragment number,
    /// or a stop lands after the data is written but before the record is. The record is corrupted by hand (ahead:
    /// 31–36 would be skipped; behind: 26–30 would be appended twice); the resumed download must still be exactly 40 s.
    /// </summary>
    [WindowsTheory]
    [InlineData(36)]
    [InlineData(25)]
    public async Task PauseResumeIgnoresWrongResumeRecord(int recordedIndex)
    {
        using var server = new TestServer();
        var refusals = 0;
        var held = 1;
        // The 31st audio segment doesn't come until the download is paused: .part has 1–30, later ones are fragment files.
        ServeSplitStream(server, (name, file) => name != "a030.ts" ? null
            : _ => { if (Volatile.Read(ref held) == 0) return file; Interlocked.Increment(ref refusals); return TestServer.Response.Code(403); });
        var sleep = YtDlpEngine.FragmentRetrySleep;
        YtDlpEngine.FragmentRetrySleep = "fragment:2";
        try
        {
            var store = new DownloadStore(new YtDlpEngine(), null);
            store.Add([new DownloadRequest(server.Url("/s/master.m3u8")) { Video = true, SaveAs = $"Duraklatılan {recordedIndex}" }]);
            var item = store.Items[0];
            Assert.True(await TestEnvironment.WaitUntil(() => Volatile.Read(ref refusals) > 0, 60), "the audio segment was not requested");
            await Task.Delay(1000);
            store.TogglePause(item);
            Assert.Equal(StatusKind.Paused, item.Status.Kind);
            await Task.Delay(1500);

            var temporary = Path.Combine(AppFolders.Caches, "yt-dlp", item.Id.ToString().ToUpperInvariant());
            var record = Directory.GetFiles(temporary, "*.ytdl").FirstOrDefault();
            Assert.NotNull(record);
            File.WriteAllText(record!, $"{{\"downloader\": {{\"current_fragment\": {{\"index\": {recordedIndex}}}}}}}");

            Volatile.Write(ref held, 0);
            store.TogglePause(item);
            await TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, 120);
            Assert.True(item.IsCompleted, item.Status.Message);
            var audio = AudioDuration(item.Destination!);
            Assert.True(Math.Abs(audio - 40) < 0.5, $"audio {audio} s (should be 40)");
        }
        finally { YtDlpEngine.FragmentRetrySleep = sleep; }
    }

    /// <summary>Real length of the file's audio in seconds: AAC packets × 1024 samples / sample rate. The stream's
    /// duration comes from timestamps, where skipped segments stay as a hole without shortening it.</summary>
    static double AudioDuration(string file)
    {
        var ffprobe = Tools.Find("ffprobe") ?? Path.Combine(Path.GetDirectoryName(Tools.Find("ffmpeg")!)!, "ffprobe.exe");
        var info = new ProcessStartInfo(ffprobe) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true };
        foreach (var a in (string[])["-v", "error", "-select_streams", "a", "-count_packets",
                     "-show_entries", "stream=sample_rate,nb_read_packets", "-of", "csv=p=0", file])
            info.ArgumentList.Add(a);
        using var process = Process.Start(info)!;
        var values = process.StandardOutput.ReadToEnd().Trim().Split(',')
            .Select(v => double.Parse(v, System.Globalization.CultureInfo.InvariantCulture)).ToArray();
        process.WaitForExit();
        return values[1] * 1024 / values[0];
    }

    /// <summary>ffmpeg decodes the whole file without errors (a wrongly decrypted file would not).</summary>
    static bool DecodesCleanly(string file)
    {
        var info = new ProcessStartInfo(Tools.Find("ffmpeg")!) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardError = true };
        foreach (var a in (string[])["-v", "error", "-i", file, "-f", "null", "-"]) info.ArgumentList.Add(a);
        using var process = Process.Start(info)!;
        var errors = process.StandardError.ReadToEnd();
        process.WaitForExit();
        return process.ExitCode == 0 && errors.Trim().Length == 0;
    }

    [WindowsFact]
    public async Task EncryptedOddSegmentsWithOrigin()
    {
        var (playlist, files) = MakeFixture();
        using var server = Serve(playlist, files);
        var item = await Download(new DownloadRequest(server.Url("/cdn/index.txt"))
        {
            Video = true,
            SaveAs = "Konferans Kaydı",
            Referrer = Player + "/",
            Origin = Player,
            UserAgent = "Mozilla/5.0 Test",
        });
        Assert.True(item.IsCompleted, item.Status.Message);
        Assert.Equal("Konferans Kaydı.mp4", Path.GetFileName(item.Destination));
        Assert.True(DecodesCleanly(item.Destination!), "the file decodes without errors");
        foreach (var path in new[] { "/cdn/index.txt", "/cdn/k/key.bin" }.Concat(SegmentNames.Select(n => "/cdn/" + n)))
        {
            var sent = server.RequestsTo(path).ToList();
            Assert.True(sent.Count > 0, $"{path} not requested");
            Assert.All(sent, r => Assert.Equal(Player, r.Headers.GetValueOrDefault("origin")));
        }
    }

    [WindowsFact]
    public async Task WithoutOriginTheServerRefuses()
    {
        var (playlist, files) = MakeFixture();
        using var server = Serve(playlist, files);
        var item = await Download(new DownloadRequest(server.Url("/cdn/index.txt")) { Video = true, SaveAs = "Konferans Kaydı", Referrer = Player + "/" });
        Assert.True(item.IsFailed);
        Assert.Contains("403", item.Status.Message);
    }

    /// <summary>
    /// Video and audio in separate playlists (EXT-X-MEDIA); one audio segment is refused for the given number of requests
    /// (an expired link, a temporary 403). yt-dlp used to fail with "[Errno 2] … -FragN" downloading in parallel and to
    /// skip the segment silently on the next run (a gap in the audio). Now the download stops and resumes and the
    /// segment arrives in the end; when it never does, the last attempt skips it and the file still arrives.
    /// </summary>
    [WindowsTheory]
    [InlineData(22)]
    [InlineData(int.MaxValue)]
    public async Task ResumesAfterMissingFragment(int refused)
    {
        using var server = new TestServer();
        var refusals = 0;
        ServeSplitStream(server, (name, file) => name != "a020.ts" ? null
            // yt-dlp tries a fragment 11 times (1 + 10 retries).
            : _ => Interlocked.Increment(ref refusals) <= refused ? TestServer.Response.Code(403) : file);
        var sleep = YtDlpEngine.FragmentRetrySleep;
        YtDlpEngine.FragmentRetrySleep = "fragment:0";
        try
        {
            var item = await Download(new DownloadRequest(server.Url("/s/master.m3u8")) { Video = true, SaveAs = $"Kesintili {refused}" });
            Assert.True(item.IsCompleted, item.Status.Message);
            // In parallel downloads yt-dlp can record the wrong resume point; resuming must not drop seconds of audio.
            var audio = AudioDuration(item.Destination!);
            if (refused < int.MaxValue)
            {
                Assert.True(Volatile.Read(ref refusals) > refused, $"the segment was skipped ({refusals} requests)");
                Assert.True(audio > 39.5, $"audio {audio} s (should be 40)");
            }
            else
            {
                Assert.Equal(44, Volatile.Read(ref refusals)); // the first run + 3 resumes, 11 attempts each
                Assert.True(audio > 38.5, $"audio {audio} s (should be 39: only the skipped segment)");
            }
        }
        finally { YtDlpEngine.FragmentRetrySleep = sleep; }
    }

    [WindowsTheory]
    [InlineData("#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"k/key.bin\",IV=0x00000000000000000000000000000000")]
    [InlineData("#EXT-X-KEY:METHOD=SAMPLE-AES-CTR,URI=\"data:text/plain;base64,AAAA\",KEYFORMAT=\"urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed\",KEYFORMATVERSIONS=\"1\"")]
    [InlineData("#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://abc\",KEYFORMAT=\"com.apple.streamingkeydelivery\",KEYFORMATVERSIONS=\"1\"")]
    public async Task DrmPlaylistsFailAsProtected(string key)
    {
        var (playlist, files) = MakeFixture();
        using var server = Serve(playlist.Replace(AesKey, key), files);
        var item = await Download(new DownloadRequest(server.Url("/cdn/index.txt"))
        {
            Video = true,
            SaveAs = "Korumalı",
            Referrer = Player + "/",
            Origin = Player,
        });
        Assert.True(item.IsFailed);
        Assert.Equal("Video DRM ile korunuyor; indirilemez", item.Status.Message);
    }
}
