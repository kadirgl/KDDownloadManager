using System.Diagnostics;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;

namespace KDDownloadManager.Tests;

/// <summary>
/// HLS with the real yt-dlp.exe and ffmpeg.exe: a local server serves the playlists the way some sites do, named ".txt"
/// and typed "text/plain" (master: 360p and 720p, two audio tracks "Türkçe Dublaj" and "Original"). The request the
/// extension sends (name, quality, audio track) goes to the app; the server's log shows which quality and audio track were
/// downloaded, the disk shows the file's name (Mac: Tests/Mac/Integration/HLSDownloadTests.swift). Windows only.
/// </summary>
public class HlsDownloadTests
{
    const string Master = """
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Türkçe Dublaj",LANGUAGE="tr",DEFAULT=YES,AUTOSELECT=YES,URI="sublist_aud1.txt"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Original",LANGUAGE="en",DEFAULT=NO,AUTOSELECT=YES,URI="sublist_aud2.txt"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.64001e,mp4a.40.2",AUDIO="aud"
        sublist_1.txt
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",AUDIO="aud"
        sublist_2.txt

        """;

    static void MakeFixture(string folder, string ffmpeg)
    {
        (string[] Input, string[] Codec, string Name, string Segment)[] jobs =
        [
            (["-f", "lavfi", "-i", "testsrc=size=640x360:rate=25"], ["-c:v", "libx264", "-g", "25"], "sublist_1", "v360_%d.ts"),
            (["-f", "lavfi", "-i", "testsrc=size=1280x720:rate=25"], ["-c:v", "libx264", "-g", "25"], "sublist_2", "v720_%d.ts"),
            (["-f", "lavfi", "-i", "sine=frequency=440"], ["-c:a", "aac"], "sublist_aud1", "a1_%d.aac"),
            (["-f", "lavfi", "-i", "sine=frequency=880"], ["-c:a", "aac"], "sublist_aud2", "a2_%d.aac"),
        ];
        foreach (var job in jobs)
        {
            var info = new ProcessStartInfo(ffmpeg) { WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true };
            foreach (var a in (string[])["-loglevel", "error", "-y", .. job.Input, "-t", "4", .. job.Codec, "-f", "hls", "-hls_time", "2",
                "-hls_playlist_type", "vod", "-hls_segment_filename", job.Segment, job.Name + ".m3u8"])
                info.ArgumentList.Add(a);
            using var process = Process.Start(info)!;
            process.WaitForExit();
            Assert.Equal(0, process.ExitCode);
            File.Move(Path.Combine(folder, job.Name + ".m3u8"), Path.Combine(folder, job.Name + ".txt"));
        }
        File.WriteAllText(Path.Combine(folder, "master.txt"), Master.Replace("\r\n", "\n"));
    }

    [WindowsFact]
    public async Task DownloadsChosenRenditionFromTxtPlaylist()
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
            var type = name.EndsWith(".txt") ? "text/plain; charset=utf-8" : name.EndsWith(".ts") ? "video/mp2t" : "audio/aac";
            server.Route("/film/" + name, TestServer.Response.File(File.ReadAllBytes(file), new() { ["Content-Type"] = type }));
        }

        var store = new DownloadStore(new YtDlpEngine(), null);
        store.Add([new DownloadRequest(server.Url("/film/master.txt"), quality: VideoQuality.P360)
        {
            Video = true,
            SaveAs = "Noel Baba Filmi",
            Height = 360,
            AudioTrack = new AudioTrack { Name = "Original", Language = "en" },
            Referrer = server.Url("/sayfa.html"),
        }]);
        var item = store.Items[0];
        var names = new HashSet<string>();
        await TestEnvironment.WaitUntil(() =>
        {
            names.Add(item.FileName);
            return item.IsCompleted || item.IsFailed;
        }, 120);
        Assert.True(item.IsCompleted, item.Status.Message);
        Assert.DoesNotContain("master", names);
        Assert.Equal("Noel Baba Filmi.mp4", Path.GetFileName(item.Destination));
        Assert.True(File.Exists(item.Destination));

        var paths = server.Requests.Select(r => r.Path).ToList();
        Assert.Contains(paths, p => p.StartsWith("/film/a2_"));
        Assert.DoesNotContain(paths, p => p.StartsWith("/film/a1_"));
        Assert.Contains(paths, p => p.StartsWith("/film/v360_"));
        Assert.DoesNotContain(paths, p => p.StartsWith("/film/v720_"));
    }
}
