using System.Text.Json;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;

namespace KDDownloadManager.Tests;

/// <summary>
/// HLS videos caught on pages: the quality (exact height) and audio track the extension sends reach yt-dlp, the video's
/// name (the title the extension found) isn't replaced by yt-dlp's "master", and playlist addresses added without a name
/// get a meaningful one (Mac: Tests/Mac/Unit/HLSTests.swift).
/// </summary>
public class HlsTests
{
    const string Ffmpeg = @"C:\tools\ffmpeg\ffmpeg.exe";

    [Fact]
    public void DecodesRequest()
    {
        var json = """
        [{"url": "https://cdn.example/film/master.txt", "video": true, "saveAs": "Film Adı", "quality": "480",
          "height": 540, "audioTrack": {"name": "Türkçe Dublaj", "language": "tr"}},
         {"url": "https://cdn.example/b.txt", "height": -3, "audioTrack": {"name": "", "language": ""}},
         {"url": "https://cdn.example/c.txt", "height": "720", "audioTrack": "tr"}]
        """;
        var requests = JsonDocument.Parse(json).RootElement.EnumerateArray().Select(DownloadRequest.FromJson).ToList();
        Assert.Equal(540, requests[0]!.Height);
        Assert.Equal(new AudioTrack { Name = "Türkçe Dublaj", Language = "tr" }, requests[0]!.AudioTrack);
        Assert.Equal(VideoQuality.P480, requests[0]!.Quality);
        foreach (var request in requests.Skip(1))
        {
            Assert.Null(request!.Height);
            Assert.Null(request.AudioTrack);
        }
    }

    [Fact]
    public void AudioTrackSelection()
    {
        var track = new AudioTrack { Name = "Türkçe Dublaj", Language = "tr" };
        var auto = YtDlpEngine.FormatArguments(VideoQuality.Auto, Ffmpeg, audioTrack: track);
        Assert.Contains("bv*+ba[format_note~=\"^Türkçe Dublaj(, .*)?$\"]/bv*+ba[language=tr]/bv*+ba/b", auto);
        Assert.Contains("vcodec:h264,res,acodec:aac", auto);
        var audio = YtDlpEngine.FormatArguments(VideoQuality.Audio, Ffmpeg, audioTrack: track);
        Assert.Contains("ba[format_note~=\"^Türkçe Dublaj(, .*)?$\"]/ba[language=tr]/ba/b", audio);
        Assert.Contains("mp3", audio);
        // Pattern characters, quotes and backslashes are escaped; a value that isn't a language code stays out of the filter.
        Assert.Equal([@"ba[format_note~=""^Say \""Hi\"" \\ \(2\)(, .*)?$""]"],
            YtDlpEngine.AudioSelectors(new AudioTrack { Name = @"Say ""Hi"" \ (2)", Language = "en]; rm" }));
        Assert.Equal(["ba[language=pt-BR]"], YtDlpEngine.AudioSelectors(new AudioTrack { Language = "pt-BR" }));
        Assert.Empty(YtDlpEngine.AudioSelectors(null));
        // Without an audio track nothing changes.
        Assert.Contains("bv*+ba/b", YtDlpEngine.FormatArguments(VideoQuality.Auto, Ffmpeg));
    }

    [Fact]
    public void ExactHeight()
    {
        Assert.Contains("res:540,vcodec:h264,acodec:aac", YtDlpEngine.FormatArguments(VideoQuality.P480, Ffmpeg, height: 540));
        Assert.Contains("res:240,vcodec:h264,acodec:aac", YtDlpEngine.FormatArguments(VideoQuality.Auto, Ffmpeg, height: 240));
        Assert.Equal(["-f", "b", "-S", "res:540"], YtDlpEngine.FormatArguments(VideoQuality.P480, null, height: 540));
        Assert.Equal(["-f", "b", "-S", "res:540"], YtDlpEngine.FormatArguments(VideoQuality.Auto, null, height: 540));
    }

    [Fact]
    public void StreamNames()
    {
        Assert.Equal("noel baba filmi", DownloadSources.StreamName("https://cdn.example/vod/noel-baba_filmi/master.txt"));
        Assert.Equal("konferans 2026", DownloadSources.StreamName("https://cdn.example/hls/konferans-2026.m3u8"));
        Assert.Equal(L.F("%@ videosu", "cdn.example"), DownloadSources.StreamName("https://cdn.example/a1b2c3d4e5f6a7b8/1080/sublist_aud2.txt?t=1"));
        Assert.Equal(L.F("%@ videosu", "cdn.example"), DownloadSources.StreamName("https://www.cdn.example/x/9f86d081884c7d65/index.m3u8"));
        Assert.Equal("avatar", DownloadSources.StreamName("https://cdn.example/avatar/master.m3u8"));
        Assert.Null(DownloadSources.StreamName("https://site.example/watch/123"));
        Assert.Null(DownloadSources.StreamName("https://www.youtube.com/master.m3u8"));
        foreach (var generic in new[] { "master", "index", "playlist", "sublist_2", "sublist_aud1", "chunklist_w123456", "video_1080p", "v720", "prog_index", "720p" })
            Assert.True(DownloadSources.IsGenericStreamName(generic), generic);
        foreach (var meaningful in new[] { "avatar", "videotutorial", "mediathek", "interview" })
            Assert.False(DownloadSources.IsGenericStreamName(meaningful), meaningful);
    }

    [Fact]
    public void StoreKeepsChoice()
    {
        var archive = new DownloadArchive(Path.Combine(TestEnvironment.Scratch(), "downloads.json"));
        var store = new DownloadStore(new RecordingEngine(), archive);
        store.Add([new DownloadRequest("https://cdn.example/film/master.txt", quality: VideoQuality.P480)
        {
            Video = true,
            SaveAs = "Noel Baba Torba",
            Height = 540,
            AudioTrack = new AudioTrack { Name = "Original", Language = "en" },
        }]);
        store.Add([new DownloadRequest("https://cdn.example/noel-baba/master.m3u8")]);

        var named = store.Items.Single(i => i.Url.EndsWith("master.txt"));
        Assert.Equal(DownloadSource.Video, named.Source);
        Assert.Equal("Noel Baba Torba", named.PreferredName);
        Assert.Equal(540, named.VideoHeight);
        Assert.Equal(new AudioTrack { Name = "Original", Language = "en" }, named.AudioTrack);
        Assert.Equal("noel baba", store.Items.Single(i => i.Url.EndsWith("master.m3u8")).PreferredName);

        var reloaded = archive.Load().Single(i => i.Id == named.Id);
        Assert.Equal(540, reloaded.VideoHeight);
        Assert.Equal(new AudioTrack { Name = "Original", Language = "en" }, reloaded.AudioTrack);
        Assert.Equal("Noel Baba Torba", reloaded.PreferredName);
        Assert.Equal(DownloadSource.Video, reloaded.Source);
    }
}
