using System.Text.Json;
using System.Text.Json.Nodes;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;

namespace KDDownloadManager.Tests;

/// <summary>Linkin hangi motora gideceği ve indirme satırının ilk adı (Mac: LinkTests.swift).</summary>
public class LinkTests
{
    [Theory]
    [InlineData("https://www.youtube.com/watch?v=abc")]
    [InlineData("https://youtu.be/abc")]
    [InlineData("https://m.youtube.com/watch?v=1")]
    [InlineData("https://vimeo.com/1234")]
    [InlineData("https://x.com/user/status/1")]
    [InlineData("HTTPS://WWW.YOUTUBE.COM/watch?v=CAPS")]
    public void VideoSites(string link)
    {
        Assert.Equal(DownloadSource.Video, DownloadSources.Detect(link));
        Assert.True(DownloadSources.IsKnownVideoSite(link));
    }

    [Fact]
    public void VimeoPlayerAddress()
    {
        // Girişsiz vimeo.com/ID yt-dlp'de "web client only works when logged-in" veriyor; oynatıcı adresi iniyor.
        BrowserCookie[] loggedIn = [new() { Domain = ".vimeo.com", Path = "/", Name = "vimeo", Value = "x", Secure = true }];
        Assert.Equal("https://player.vimeo.com/video/1253348279", DownloadSources.YtDlpAddress("https://vimeo.com/1253348279", null));
        Assert.Equal("https://player.vimeo.com/video/76979871", DownloadSources.YtDlpAddress("https://www.vimeo.com/76979871/", []));
        Assert.Equal("https://player.vimeo.com/video/123?h=abc9f", DownloadSources.YtDlpAddress("https://vimeo.com/123/abc9f", null));
        foreach (var link in new[] { "https://vimeo.com/channels/staffpicks/1253616377", "https://vimeo.com/showcase/1/video/2",
                     "https://player.vimeo.com/video/5", "https://www.youtube.com/watch?v=1" })
            Assert.Equal(link, DownloadSources.YtDlpAddress(link, null));
        Assert.Equal("https://vimeo.com/1253348279", DownloadSources.YtDlpAddress("https://vimeo.com/1253348279", loggedIn));
    }

    [Fact]
    public void StreamsTorrentsAndFiles()
    {
        Assert.Equal(DownloadSource.Video, DownloadSources.Detect("https://cdn.example.com/live/master.m3u8?token=1"));
        Assert.Equal(DownloadSource.Video, DownloadSources.Detect("https://cdn.example.com/a/manifest.mpd"));
        Assert.False(DownloadSources.IsKnownVideoSite("https://cdn.example.com/live/master.m3u8"));
        Assert.Equal(DownloadSource.Torrent, DownloadSources.Detect("magnet:?xt=urn:btih:abc&dn=ubuntu.iso"));
        Assert.Equal(DownloadSource.Torrent, DownloadSources.Detect("https://releases.ubuntu.com/a.iso.torrent"));
        Assert.Equal(DownloadSource.Direct, DownloadSources.Detect("https://example.com/file.zip"));
        Assert.Equal(DownloadSource.Direct, DownloadSources.Detect("https://notyoutube.com/a.mp4"));
        Assert.Equal(DownloadSource.Direct, DownloadSources.Detect("https://youtube.com.evil.example/a"));
    }

    [Fact]
    public void LooksLikeLink()
    {
        foreach (var link in new[] { "http://a.b", "https://a.b/c", "  https://a.b  ", "FTP://x/y", "magnet:?xt=1" })
            Assert.True(DownloadSources.LooksLikeLink(link), link);
        foreach (var text in new[] { "", "www.example.com", "javascript:alert(1)", "file:///etc/passwd", "merhaba" })
            Assert.False(DownloadSources.LooksLikeLink(text), text);
    }

    [Fact]
    public void SuggestedNames()
    {
        Assert.Equal("Yillik Rapor.pdf", new DownloadItem("https://example.com/files/Yillik%20Rapor.pdf").FileName);
        Assert.Equal("a.zip", new DownloadItem("https://example.com/files/a.zip?x=1").FileName);
        // Broadcom'un "/?file=…" adresleri: adreste ad yok.
        Assert.Equal("İndirme", new DownloadItem("https://example.com/?file=VMware-Fusion.dmg").FileName);
        Assert.Equal("ubuntu-24.04.iso", new DownloadItem("magnet:?xt=urn:btih:0000&dn=ubuntu-24.04.iso").FileName);
        Assert.Equal("YouTube videosu", new DownloadItem("https://www.youtube.com/watch?v=x").FileName);
    }

    [Fact]
    public void CategoryFollowsNameAndQuality()
    {
        var file = new DownloadItem("https://example.com/download");
        Assert.Equal(DownloadCategory.Other, file.Category);
        file.FileName = "kurulum.exe";
        Assert.Equal(DownloadCategory.App, file.Category);

        var video = new DownloadItem("https://www.youtube.com/watch?v=x");
        video.Quality = VideoQuality.Audio;
        Assert.Equal(DownloadCategory.Music, video.Category);
        video.Quality = VideoQuality.P720;
        Assert.Equal(DownloadCategory.Video, video.Category);
    }

    [Fact]
    public void ProgressAndRemaining()
    {
        var item = new DownloadItem("https://example.com/a.bin") { TotalBytes = 1_000, DownloadedBytes = 250 };
        Assert.Equal(0.25, item.Progress);
        Assert.Null(item.RemainingSeconds);
        item.Speed = 75;
        Assert.Equal(10, item.RemainingSeconds);
        item.DownloadedBytes = 5_000;
        Assert.Equal(1, item.Progress);
    }

    [Theory]
    [InlineData("film.MKV", DownloadCategory.Video)]
    [InlineData("şarkı.mp3", DownloadCategory.Music)]
    [InlineData("foto.HEIC", DownloadCategory.Image)]
    [InlineData("Kurulum.dmg", DownloadCategory.App)]
    [InlineData("setup.msi", DownloadCategory.App)]
    [InlineData("a.7z", DownloadCategory.Archive)]
    [InlineData("yedek.tar.gz", DownloadCategory.Archive)]
    [InlineData("rapor.pdf", DownloadCategory.Document)]
    [InlineData("adsız", DownloadCategory.Other)]
    [InlineData("video.mp4.part", DownloadCategory.Other)]
    public void Categories(string name, DownloadCategory category) => Assert.Equal(category, DownloadCategories.ForFile(name));

    [Fact]
    public void Tabs()
    {
        Assert.True(ListTab.Completed.Includes(DownloadStatus.Completed));
        foreach (var status in new[] { DownloadStatus.Queued, DownloadStatus.Downloading, DownloadStatus.Paused, DownloadStatus.Failed("x") })
        {
            Assert.True(ListTab.Active.Includes(status));
            Assert.False(ListTab.Completed.Includes(status));
        }
    }
}

public class FileNameTests
{
    [Fact]
    public void Sanitize()
    {
        Assert.Equal("a-b-c-d-e-f-g-h-i.pdf", DownloadStore.SanitizedFileName("a<b>c:d\"e/f\\g|h?i.pdf"));
        Assert.Equal("a-b-c.pdf", DownloadStore.SanitizedFileName("a/b:c.pdf"));
        Assert.Equal("a-b-c-d.txt", DownloadStore.SanitizedFileName("a<b>c|d.txt"));
        Assert.Equal("Rapor.pdf", DownloadStore.SanitizedFileName("  Rapor.pdf  "));
        Assert.Equal("satır-sonu.txt", DownloadStore.SanitizedFileName("satır\nsonu.txt"));
        Assert.Equal("gizli.txt", DownloadStore.SanitizedFileName("...gizli.txt"));
        // Windows'ta ayrılmış adlar dosya olarak açılamaz.
        Assert.Equal("_CON.txt", DownloadStore.SanitizedFileName("CON.txt"));
        Assert.Equal("_nul", DownloadStore.SanitizedFileName("nul"));
    }

    /// <summary>QA phase 2 edge cases: "." and ".." are the folder itself/its parent; the right-to-left override
    /// (U+202E) shows "fatura\u202Efdp.exe" as "faturaexe.pdf" and hides the real extension; zero-width marks are
    /// invisible. Windows also drops a trailing dot or space silently, so the file would not be where we expect.</summary>
    [Fact]
    public void SanitizeEdgeCases()
    {
        foreach (var name in new[] { ".", "..", " . ", "...." })
            Assert.Equal("", DownloadStore.SanitizedFileName(name));
        foreach (var mark in new[] { '\u202E', '\u202D', '\u2066', '\u200B', '\u200F', '\uFEFF' })
            Assert.DoesNotContain(mark, DownloadStore.SanitizedFileName("fatura" + mark + "fdp.exe"));
        Assert.Equal("Çığ Öğüş İı.mp4", DownloadStore.SanitizedFileName("Çığ Öğüş İı.mp4"));
        Assert.Equal("Film 🎬 (2024).mkv", DownloadStore.SanitizedFileName("Film 🎬 (2024).mkv"));
        // Cut at the limit right after a dot, no usable extension: must not end with "." or " ".
        var cut = DownloadStore.SanitizedFileName(new string('a', 149) + ". " + new string('b', 30));
        Assert.True(cut.Length <= 150);
        Assert.False(cut.EndsWith('.') || cut.EndsWith(' '), cut);
    }

    [Fact]
    public void MarkOfTheWebOrigin()
    {
        Assert.Equal("https://cdn.example/a/b.exe", MarkOfTheWeb.CleanedOrigin("https://ali:gizli@cdn.example/a/b.exe?token=xyz#x"));
        Assert.Null(MarkOfTheWeb.CleanedOrigin("magnet:?xt=urn:btih:abc"));
    }

    /// <summary>The mark is an NTFS stream: on a finished file and on every file in a finished folder (torrent).</summary>
    [WindowsFact]
    public void MarkOfTheWebIsWritten()
    {
        var folder = TestEnvironment.Scratch();
        var inner = Directory.CreateDirectory(Path.Combine(folder, "alt", "klasör")).FullName;
        var file = Path.Combine(inner, "kur.exe");
        File.WriteAllText(file, "x");
        MarkOfTheWeb.Apply(folder, "https://a.example/t.torrent?k=1");
        Assert.Equal("[ZoneTransfer]\r\nZoneId=3\r\nHostUrl=https://a.example/t.torrent\r\n", File.ReadAllText(file + ":Zone.Identifier"));
    }

    /// <summary>QA SA-03: COM5-9, LPT4-9 and the superscript forms were missing, and only the last extension was
    /// dropped ("con.tar.gz" passed). Windows opens the device instead of a file for all of these.</summary>
    [Theory]
    [InlineData("con.tar.gz", "_con.tar.gz")]
    [InlineData("nul.part.mp4", "_nul.part.mp4")]
    [InlineData("COM5.txt", "_COM5.txt")]
    [InlineData("com9", "_com9")]
    [InlineData("LPT4.log", "_LPT4.log")]
    [InlineData("lpt9.zip", "_lpt9.zip")]
    [InlineData("COM\u00B9.txt", "_COM\u00B9.txt")]
    [InlineData("LPT\u00B3", "_LPT\u00B3")]
    [InlineData("CONIN$", "_CONIN$")]
    [InlineData("conout$.txt", "_conout$.txt")]
    [InlineData("aux .mp4", "_aux .mp4")]
    // Not reserved: longer words, numbers outside 1-9.
    [InlineData("console.mp4", "console.mp4")]
    [InlineData("COM10.txt", "COM10.txt")]
    [InlineData("COM0.txt", "COM0.txt")]
    [InlineData("icon.png", "icon.png")]
    [InlineData("auxiliary.pdf", "auxiliary.pdf")]
    public void ReservedDeviceNames(string name, string expected) =>
        Assert.Equal(expected, DownloadStore.SanitizedFileName(name));

    [Fact]
    public void Limit()
    {
        var limited = DownloadStore.LimitedFileName(new string('ğ', 300) + ".mp4");
        Assert.True(limited.Length <= 150);
        Assert.EndsWith(".mp4", limited);
        Assert.Equal("kısa.pdf", DownloadStore.LimitedFileName("kısa.pdf"));
    }

    [Fact]
    public void ParseLinks()
    {
        var text = "https://a.example/1.zip\r\n  https://a.example/2.zip \nnot bir link\nmagnet:?xt=urn:btih:1\n\nftp://x/y";
        Assert.Equal(["https://a.example/1.zip", "https://a.example/2.zip", "magnet:?xt=urn:btih:1", "ftp://x/y"], DownloadStore.ParseLinks(text));
    }

    [Theory]
    [InlineData("attachment; filename=\"Rapor.pdf\"", "Rapor.pdf")]
    [InlineData("attachment; filename=Rapor.pdf", "Rapor.pdf")]
    [InlineData("attachment; filename*=UTF-8''Y%C4%B1ll%C4%B1k%20Rapor.pdf", "Yıllık Rapor.pdf")]
    [InlineData("attachment; filename=\"fallback.pdf\"; filename*=UTF-8''ger%C3%A7ek.pdf", "gerçek.pdf")]
    // Broadcom: tür olmadan yalnızca filename= (aria2 bunu okumuyordu).
    [InlineData("filename=VMware-Fusion-26H1u1_universal.dmg", "VMware-Fusion-26H1u1_universal.dmg")]
    public void ContentDisposition(string header, string name) => Assert.Equal(name, LinkProbe.FileNameFromDisposition(header));

    [Fact]
    public void ContentDispositionWithoutName()
    {
        Assert.Null(LinkProbe.FileNameFromDisposition("attachment"));
        Assert.Null(LinkProbe.FileNameFromDisposition(""));
    }
}

public class FormatTests
{
    static string Normalized(string text) => text.Replace(',', '.');

    [Theory]
    [InlineData(0, "0 B")]
    [InlineData(512, "512 B")]
    [InlineData(1_536, "1.5 KB")]
    [InlineData(10 * 1_024, "10 KB")]
    [InlineData(1_048_576, "1.0 MB")]
    [InlineData(1_073_741_824, "1.0 GB")]
    public void Size(long bytes, string text) => Assert.Equal(text, Normalized(ByteFormat.Size(bytes)));

    [Theory]
    [InlineData(0, "")]
    [InlineData(12.2, "~13 sn")]
    [InlineData(61, "~2 dk")]
    [InlineData(3_600, "~1 sa")]
    [InlineData(7_500, "~2 sa 5 dk")]
    public void Remaining(double seconds, string text) => Assert.Equal(text, ByteFormat.Remaining(seconds));

    [Theory]
    [InlineData("1.5.10", "1.5.9", true)]
    [InlineData("1.10.0", "1.9.9", true)]
    [InlineData("1.9.5", "1.9.5", false)]
    [InlineData("1.9.4", "1.9.5", false)]
    [InlineData("1.9.5", "1.9.5.0", false)]
    [InlineData("2026.10.21.1", "2026.10.21", true)]
    public void Versions(string candidate, string other, bool newer)
    {
        Assert.Equal(newer, AppUpdater.IsNewer(candidate, other));
    }

    /// <summary>QA phase 7, KDDM-W-009: the release notes were shown as raw Markdown ("## Değişiklikler", "**…**",
    /// "- "). As on macOS: install notes after "---" dropped, headings bold, list items "•", **bold** spans.</summary>
    [Fact]
    public void ReleaseNotesForDisplay()
    {
        var notes = "## Değişiklikler\n\n- **WhatsApp Web** düzeltildi.\n* İkinci madde\nDüz satır\n\n---\nKurulum: Setup.exe'yi çalıştırın.";
        var lines = AppUpdater.DisplayNotes(notes);
        string Show(IEnumerable<(string Text, bool Bold)> runs) => string.Concat(runs.Select(r => r.Bold ? "[" + r.Text + "]" : r.Text));
        Assert.Equal(["[Değişiklikler]", "", "•  [WhatsApp Web] düzeltildi.", "•  İkinci madde", "Düz satır"], lines.Select(Show));
        Assert.Empty(AppUpdater.DisplayNotes("  \n---\nyalnızca kurulum"));
        Assert.Equal(["a ** b"], AppUpdater.DisplayNotes("a ** b").Select(Show));
    }

    /// <summary>QA phase 8, KDDM-W-013: a copy from another folder must find the running copy of the same data folder.</summary>
    [WindowsFact]
    public void InstanceLockNamesTheRunningCopy()
    {
        var folder = TestEnvironment.Scratch();
        const string installed = @"C:\Programs\KD\KDDownloadManager.exe";
        const string portable = @"C:\Users\me\Downloads\KD\KDDownloadManager.exe";
        using (var first = InstanceLock.Acquire(folder, installed, out var none))
        {
            Assert.NotNull(first);
            Assert.Null(none);
            Assert.Null(InstanceLock.Acquire(folder, portable, out var holder));
            Assert.Equal(installed, holder);
        }
        // Released (that copy quit): the next copy takes it and writes its own path.
        using var second = InstanceLock.Acquire(folder, portable, out _);
        Assert.NotNull(second);
        Assert.Null(InstanceLock.Acquire(folder, installed, out var now));
        Assert.Equal(portable, now);
    }

    /// <summary>QA phase 8, KDDM-S-015: plain <c>dotnet test</c> runs left their temp root behind.</summary>
    [Fact]
    public void StaleRootsOfFinishedRunsAreRemoved()
    {
        var parent = TestEnvironment.Scratch();
        using var finished = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(OperatingSystem.IsWindows() ? "cmd.exe" : "/usr/bin/true")
        { Arguments = OperatingSystem.IsWindows() ? "/c exit" : "", UseShellExecute = false })!;
        finished.WaitForExit();
        var names = new[]
        {
            TestEnvironment.RootPrefix + finished.Id,                 // removed
            TestEnvironment.RootPrefix + Environment.ProcessId,       // this run: kept
            TestEnvironment.RootPrefix + "abc",                       // not a number: kept
            "SomethingElse-1",                                        // kept
        };
        foreach (var name in names) Directory.CreateDirectory(Path.Combine(parent, name, "scratch"));
        TestEnvironment.SweepStale(parent);
        Assert.Equal(names.Skip(1).Order(), Directory.EnumerateDirectories(parent).Select(Path.GetFileName).Order());
    }

    /// <summary>QA phase 7, KDDM-W-011: a failed update check showed .NET's English text ("No such host is known.",
    /// "The request was canceled due to the configured HttpClient.Timeout…", "'<' is an invalid start of a value…").</summary>
    [Fact]
    public async Task UpdateErrorsAreReadable()
    {
        using var client = new HttpClient();
        var refused = await Assert.ThrowsAnyAsync<HttpRequestException>(() => client.GetAsync("http://127.0.0.1:9/"));
        Assert.Equal("Güncelleme sunucusuna bağlanılamadı; internet bağlantınızı kontrol edin", AppUpdater.Describe(refused));
        var noHost = new HttpRequestException("No such host is known. (api.github.com:443)", new System.Net.Sockets.SocketException(11001));
        Assert.Equal("Güncelleme sunucusuna bağlanılamadı; internet bağlantınızı kontrol edin", AppUpdater.Describe(noHost));
        var timeout = new TaskCanceledException("The request was canceled due to the configured HttpClient.Timeout of 30 seconds elapsing.", new TimeoutException());
        Assert.Equal("Güncelleme sunucusu yanıt vermedi; biraz sonra tekrar deneyin", AppUpdater.Describe(timeout));
        var html = Assert.ThrowsAny<System.Text.Json.JsonException>(() => System.Text.Json.Nodes.JsonNode.Parse("<html>giriş</html>"));
        Assert.Equal("Güncelleme bilgisi okunamadı", AppUpdater.Describe(html));
        Assert.Equal("Diskte yer kalmadı", AppUpdater.Describe(new IOException("There is not enough space on the disk.", unchecked((int)0x80070070))));
        Assert.Equal("başka bir şey", AppUpdater.Describe(new InvalidOperationException("başka bir şey")));
    }

    [Fact]
    public void ErrorTexts()
    {
        Assert.Equal("Dosya sunucuda bulunamadı (404)", ErrorText.Aria2("3", "x", null));
        Assert.Contains("403", ErrorText.Aria2("22", "Response status is not successful. status=403", null));
        Assert.Equal("Diskte yer kalmadı", ErrorText.Aria2("9", null, null));
        // QA phase 3: aria2's English messages do not reach the user; a certificate error is not retried.
        foreach (var tls in new[] { "SSL/TLS handshake failure: Invalid certificate chain",
                     "SSL/TLS handshake failure: Error: Sertifika zinciri güvenilmeyen bir yetkili tarafından verildi. (80090325)" })
        {
            Assert.Contains("sertifika", ErrorText.Aria2("1", tls, null));
            Assert.True(ErrorText.IsCertificateError(tls));
        }
        Assert.False(ErrorText.IsCertificateError("No URI available."));
        Assert.StartsWith("Sunucuyla bağlantı", ErrorText.Aria2("1", "No URI available.", null));
        Assert.StartsWith("Diskte yer kalmadı · ", ErrorText.Aria2("1", "not enough disk space", 2_048));
        Assert.Equal("bilinmeyen", ErrorText.Aria2("999", "bilinmeyen", null));
        Assert.Equal("Video gizli; yalnızca sahibi izleyebilir", ErrorText.YtDlp("ERROR: [youtube] x: Private video. Sign in", 1));
        Assert.Equal("Bu sayfada indirilebilir video bulunamadı", ErrorText.YtDlp("ERROR: Unsupported URL: https://a", 1));
        Assert.Equal("garip bir sorun", ErrorText.YtDlp("[generic] abc: garip bir sorun", 1));
        Assert.Equal("Video DRM ile korunuyor; indirilemez", ErrorText.YtDlp("[generic] master: This video is DRM protected", 1));
        // SAMPLE-AES / Widevine: yt-dlp hands over to ffmpeg; the engine turns the message into "DRM protected" from the warning.
        Assert.Equal("Video DRM ile korunuyor; indirilemez", ErrorText.YtDlp("DRM protected: ffmpeg exited with code 183", 1));
        // The server refused: its code, not "check your internet connection".
        Assert.Contains("403", ErrorText.YtDlp("[generic] index: Unable to download webpage: HTTP Error 403: Forbidden (caused by <HTTPError 403: Forbidden>)", 1));
        Assert.Equal("Siteye bağlanılamadı; internet bağlantınızı kontrol edin",
            ErrorText.YtDlp("[generic] x: Unable to download webpage: <urlopen error [Errno 11001] getaddrinfo failed>", 1));
        Assert.StartsWith("DNS sunucusu sitenin adresini vermedi", ErrorText.YtDlp("[vimeo] 1: Unable to download webpage: Failed to perform, curl: (6) " +
            "Could not resolve host: vimeo.com (DNS server returned answer with no data). See https://curl.se/libcurl/c/libcurl-errors.html", 1));
    }

    [Fact]
    public void FormatsFailureReason()
    {
        // Kalite listesi alınamayınca yt-dlp'nin sebebi gösterilir (Mac: formatsFailureReason).
        var vimeo = "WARNING: [vimeo] eski sürüm\r\nERROR: [vimeo] 1253348279: The web client only works when logged-in. Use --cookies, " +
            "--cookies-from-browser, --username and --password, --netrc-cmd, or --netrc (vimeo) to provide account credentials.\r\n";
        Assert.Equal("Video giriş gerektiriyor; sayfayı Chrome'da açıp eklentiyle indirin", VideoFormats.FailureReason(vimeo));
        Assert.Equal("Video gizli; yalnızca sahibi izleyebilir", VideoFormats.FailureReason("ERROR: [youtube] abc: Private video. Sign in if you've been granted access"));
        Assert.Equal("Bu sayfada indirilebilir video bulunamadı", VideoFormats.FailureReason("ERROR: [generic] Unsupported URL: https://example.com/"));
        Assert.Null(VideoFormats.FailureReason("WARNING: yalnızca uyarı\n"));
        Assert.Null(VideoFormats.FailureReason(null));
        Assert.Equal(220, VideoFormats.FailureReason("ERROR: [site] 1: " + new string('x', 500))!.Length);
    }

    [Fact]
    public void MissingFragment()
    {
        const string error = "ERROR: Unable to download video: [Errno 2] No such file or directory: 'C:\\Users\\a\\x.fgroup-Turkish.mp4.part-Frag297'";
        Assert.True(YtDlpEngine.IsMissingFragment(error));
        Assert.True(YtDlpEngine.IsMissingFragment("fragment 31 not found, unable to continue"));
        Assert.True(YtDlpEngine.IsMissingFragment("write to closed file"));
        Assert.False(YtDlpEngine.IsMissingFragment("ERROR: [Errno 2] No such file or directory: 'C:\\a\\cookies.txt'"));
        Assert.False(YtDlpEngine.IsMissingFragment("ERROR: [generic] x: HTTP Error 403: Forbidden"));
        Assert.Equal("Videonun bir parçası sunucudan alınamadı; yeniden deneyin, kaldığı yerden sürer", ErrorText.YtDlp(error, 1));
    }

    [Fact]
    public void DrmWarnings()
    {
        Assert.True(YtDlpEngine.IndicatesDrm("WARNING: Unsupported features have been detected; extraction will be delegated to ffmpeg"));
        Assert.True(YtDlpEngine.IndicatesDrm("WARNING: [generic] This format is DRM protected; Try selecting another format"));
        Assert.True(YtDlpEngine.IndicatesDrm("ERROR: [generic] fp: This video is DRM protected"));
        Assert.False(YtDlpEngine.IndicatesDrm("WARNING: [generic] Falling back on generic information extractor"));
        Assert.False(YtDlpEngine.IndicatesDrm("WARNING: Live streams are not supported by the native downloader"));
    }

    [Theory]
    [InlineData("https://player.test", "https://player.test")]
    [InlineData("http://localhost:8080", "http://localhost:8080")]
    [InlineData("https://player.test/embed", null)]
    [InlineData("https://player.test\\r\\nX-Evil: 1", null)]
    [InlineData("javascript:alert(1)", null)]
    [InlineData("null", null)]
    public void OriginFromExtension(string value, string? expected)
    {
        using var json = System.Text.Json.JsonDocument.Parse($$"""{"url": "https://cdn.test/a.m3u8", "origin": "{{value}}"}""");
        Assert.Equal(expected, DownloadRequest.FromJson(json.RootElement)!.Origin);
    }

    [Fact]
    public void Shares()
    {
        Assert.Equal([300, 300, 300], RoutingEngine.Shares(900, [null, null, null]));
        Assert.Equal([100, 400, 400], RoutingEngine.Shares(900, [100, null, null]));
        Assert.Equal([100, 200, 600], RoutingEngine.Shares(900, [100, 200, null]));
        Assert.Empty(RoutingEngine.Shares(900, []));
    }

    /// <summary>QA phase 2: routing had 24% coverage; which link goes to which engine and how the overall limit is
    /// shared.</summary>
    [Fact]
    public void RoutingAndSharing()
    {
        var files = new RecordingEngine();
        var videos = new RecordingEngine();
        var routing = new RoutingEngine(files, videos);
        var zip = new DownloadItem("https://a.example/a.zip");
        var iso = new DownloadItem("https://a.example/b.iso");
        var clip = new DownloadItem("https://www.youtube.com/watch?v=abc");
        foreach (var item in new[] { zip, iso, clip }) routing.Start(item);
        Assert.Equal(["start:" + zip.Id, "start:" + iso.Id], files.Calls);
        Assert.Equal(["start:" + clip.Id], videos.Calls);

        // 900: 300 each; aria2 gets the sum of its two, the yt-dlp process its own share.
        routing.SetGlobalSpeedLimit(900);
        Assert.Equal("global:600", files.Calls[^1]);
        Assert.Equal("global:300", videos.Calls[^1]);

        // A paused download drops out; its budget goes to the others.
        routing.Pause(iso);
        Assert.Equal("pause:" + iso.Id, files.Calls[^1]);
        routing.SetSpeedLimit(null, zip);
        Assert.Equal("global:450", files.Calls[^1]);
        Assert.Equal("global:450", videos.Calls[^1]);

        routing.SetGlobalSpeedLimit(null);
        Assert.Equal("global:", files.Calls[^1]);
        Assert.Equal("global:", videos.Calls[^1]);
        routing.Cancel(clip);
        Assert.Equal("cancel:" + clip.Id, videos.Calls[^1]);
    }

    [Fact]
    public void YtDlpFormatArguments()
    {
        Assert.Equal(["-f", "b"], YtDlpEngine.FormatArguments(VideoQuality.Auto, null));
        Assert.Equal(["-f", "ba[ext=m4a]/ba/b"], YtDlpEngine.FormatArguments(VideoQuality.Audio, null));
        var auto = YtDlpEngine.FormatArguments(VideoQuality.Auto, @"C:\tools\ffmpeg.exe");
        Assert.Contains("bv*+ba/b", auto);
        Assert.Contains(YtDlpEngine.FormatArguments(VideoQuality.Audio, @"C:\ffmpeg.exe"), a => a == "mp3");
    }
}

public class ParsingTests
{
    static JsonNode Format(string id, string vcodec, string acodec = "none", int? width = null, int? height = null, long? size = null, int tbr = 0)
    {
        var node = new JsonObject { ["format_id"] = id, ["vcodec"] = vcodec, ["acodec"] = acodec, ["tbr"] = tbr };
        if (width is { } w) node["width"] = w;
        if (height is { } h) node["height"] = h;
        if (size is { } s) node["filesize"] = s;
        return node;
    }

    [Fact]
    public void VideoFormatsLikeYouTube()
    {
        var info = new JsonObject
        {
            ["title"] = "Deneme",
            ["duration"] = 212,
            ["formats"] = new JsonArray(
                Format("140", "none", "mp4a.40.2", size: 3_000_000, tbr: 128),
                Format("18", "avc1.42001E", "mp4a.40.2", 640, 360, 9_000_000, 500),
                Format("134", "avc1.4d401e", width: 640, height: 360, size: 5_000_000, tbr: 300),
                Format("136", "avc1.4d401f", width: 1280, height: 720, size: 20_000_000, tbr: 1_200),
                Format("137", "avc1.640028", width: 1920, height: 1080, size: 40_000_000, tbr: 2_500),
                Format("313", "vp9", width: 3840, height: 2160, size: 200_000_000, tbr: 15_000)),
        };
        // yt-dlp çıktısı gibi metinden çözülmüş olsun (sayılar JsonElement).
        var formats = VideoFormats.Parse(JsonNode.Parse(info.ToJsonString())!);
        Assert.Equal("Deneme", formats.Title);
        Assert.Equal(212, formats.Duration);
        Assert.Equal([VideoQuality.Auto, VideoQuality.P2160, VideoQuality.P1080, VideoQuality.P720, VideoQuality.P360, VideoQuality.Audio],
            formats.Options.Select(o => o.Quality));
        var size = formats.Options.GroupBy(o => o.Quality).ToDictionary(g => g.Key, g => g.First().Size);
        Assert.Equal(43_000_000, size[VideoQuality.Auto]);
        Assert.Equal(23_000_000, size[VideoQuality.P720]);
        Assert.Equal(8_000_000, size[VideoQuality.P360]);
        Assert.Equal(3_000_000, size[VideoQuality.Audio]);
    }

    [Fact]
    public void RequestFromJson()
    {
        using var doc = JsonDocument.Parse("""
            {"url":"https://a/b.pdf","filename":"b.pdf","quality":"720","video":true,"saveAs":"Başlık",
             "fromBrowserDownload":true,"mime":"application/pdf",
             "cookieJar":[{"domain":".a","path":"/","name":"n","value":"v","secure":true}]}
            """);
        var request = DownloadRequest.FromJson(doc.RootElement)!;
        Assert.Equal("b.pdf", request.Filename);
        Assert.Equal(VideoQuality.P720, request.Quality);
        Assert.True(request.Video);
        Assert.True(request.FromBrowserDownload);
        Assert.Equal("n", request.CookieJar![0].Name);

        // Eklentinin daha yeni sürümünden tanınmayan değerler isteği bozmaz; adres yoksa reddedilir.
        using var odd = JsonDocument.Parse("""{"url":"https://a/b","quality":"8k","video":"evet","cookieJar":"bozuk"}""");
        var tolerant = DownloadRequest.FromJson(odd.RootElement)!;
        Assert.Null(tolerant.Quality);
        Assert.Null(tolerant.Video);
        Assert.Null(tolerant.CookieJar);
        using var missing = JsonDocument.Parse("""{"filename":"a"}""");
        Assert.Null(DownloadRequest.FromJson(missing.RootElement));
    }

    [Fact]
    public void CookieSitesAndNetscapeFile()
    {
        Assert.Equal("youtube.com", CookieVault.Site("https://www.youtube.com/watch?v=1"));
        Assert.Equal("youtube.com", CookieVault.Site("https://youtu.be/x"));
        Assert.Equal("example.com", CookieVault.Site("https://WWW.Example.com/a"));
        Assert.Null(CookieVault.Site("bozuk"));

        var file = Path.Combine(TestEnvironment.Scratch(), "a", "cookies.txt");
        CookieVault.WriteNetscapeFile([
            new BrowserCookie { Domain = ".youtube.com", Path = "/", Name = "SID", Value = "abc", Secure = true, HttpOnly = true, HostOnly = false, ExpirationDate = 1_900_000_000.7 },
            new BrowserCookie { Domain = "www.youtube.com", Path = "/", Name = "PREF", Value = "x", HostOnly = true },
            new BrowserCookie { Domain = ".youtube.com", Path = "/", Name = "BAD", Value = "a\tb" },
        ], file);
        Assert.Equal([
            "# Netscape HTTP Cookie File",
            "#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t1900000000\tSID\tabc",
            "www.youtube.com\tFALSE\t/\tFALSE\t0\tPREF\tx",
        ], File.ReadAllLines(file));
    }

    [Fact]
    public void FileSignatures()
    {
        string? Sniff(params byte[] bytes)
        {
            var file = Path.Combine(TestEnvironment.Scratch(), "adsız");
            File.WriteAllBytes(file, [.. bytes, .. new byte[32]]);
            return FileType.SniffExtension(file);
        }
        byte[] Ascii(string text) => System.Text.Encoding.ASCII.GetBytes(text);
        Assert.Equal("jpg", Sniff(0xFF, 0xD8, 0xFF, 0xE0));
        Assert.Equal("png", Sniff(0x89, 0x50, 0x4E, 0x47));
        Assert.Equal("pdf", Sniff(Ascii("%PDF-1.7")));
        Assert.Equal("zip", Sniff(0x50, 0x4B, 0x03, 0x04));
        Assert.Equal("webp", Sniff([.. Ascii("RIFF"), 0, 0, 0, 0, .. Ascii("WEBP")]));
        Assert.Equal("mp4", Sniff([0, 0, 0, 0x18, .. Ascii("ftypisom")]));
        Assert.Null(Sniff(Ascii("merhaba dünya")));
        Assert.Null(FileType.SniffExtension(Path.Combine(TestEnvironment.Root, "yok", "böyle")));
    }

    [Fact]
    public void ArchiveRoundTrip()
    {
        var archive = new DownloadArchive(Path.Combine(TestEnvironment.Scratch(), "downloads.json"));
        var folder = TestEnvironment.Scratch();
        var active = new DownloadItem("https://a.example/big.iso", folder: folder) { TotalBytes = 100, DownloadedBytes = 40, SpeedLimit = 1_048_576 };
        active.Status = DownloadStatus.Downloading;
        active.Referrer = "https://a.example/";
        active.Cookies = "session=GİZLİ";
        active.PreferredName = "big.iso";
        var failed = new DownloadItem("https://a.example/f.zip", folder: folder) { Status = DownloadStatus.Failed("Sunucu hatası (503)") };
        var done = new DownloadItem("https://a.example/d.pdf", folder: folder) { Status = DownloadStatus.Completed, CompletedAt = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000) };
        var video = new DownloadItem("https://www.youtube.com/watch?v=1") { Quality = VideoQuality.Audio };
        var pageVideo = new DownloadItem("https://news.example/sayfa", forceVideo: true);

        var json = archive.Encode([active, failed, done, video, pageVideo]);
        Assert.DoesNotContain("GİZLİ", json);
        archive.Write(json);
        var loaded = archive.Load();
        Assert.Equal(new[] { active, failed, done, video, pageVideo }.Select(i => i.Id), loaded.Select(i => i.Id));
        Assert.Equal(StatusKind.Queued, loaded[0].Status.Kind);
        Assert.Equal(DownloadStatus.Failed("Sunucu hatası (503)"), loaded[1].Status);
        Assert.Equal(StatusKind.Completed, loaded[2].Status.Kind);
        Assert.Equal(done.CompletedAt, loaded[2].CompletedAt);
        Assert.Equal(1_048_576, loaded[0].SpeedLimit);
        Assert.Null(loaded[0].Cookies);
        Assert.Equal("big.iso", loaded[0].PreferredName);
        Assert.Equal(DownloadCategory.Music, loaded[3].Category);
        Assert.Equal(DownloadSource.Video, loaded[4].Source);
        Assert.Equal(archive.Encode(loaded), archive.Encode(loaded));
    }

    [Fact]
    public void ArchiveSkipsBrokenRecords()
    {
        var archive = new DownloadArchive(Path.Combine(TestEnvironment.Scratch(), "downloads.json"));
        Assert.Empty(archive.Load());
        var good = archive.Encode([new DownloadItem("https://a.example/ok.zip") { Status = DownloadStatus.Completed }]);
        var records = JsonNode.Parse(good)!.AsArray();
        records.Add(new JsonObject { ["id"] = "bozuk", ["state"] = "uçuyor" });
        archive.Write(records.ToJsonString());
        Assert.Equal(["https://a.example/ok.zip"], archive.Load().Select(i => i.Url));
        archive.Write("{bu json değil");
        Assert.Empty(archive.Load());
    }

    /// <summary>QA phase 5: a list cut off while writing (half), empty (0 bytes after a power cut) or full of garbage.
    /// The app opens, the unreadable file is backed up and the first save does not remove the backup.</summary>
    [Theory]
    [InlineData("half")]
    [InlineData("empty")]
    [InlineData("garbage")]
    public void DamagedListFile(string kind)
    {
        var folder = TestEnvironment.Scratch();
        var archive = new DownloadArchive(Path.Combine(folder, "downloads.json"));
        var whole = archive.Encode(Enumerable.Range(0, 20).Select(i => new DownloadItem($"https://a.example/{i}.zip") { Status = DownloadStatus.Completed }).ToList());
        var content = kind switch
        {
            "half" => System.Text.Encoding.UTF8.GetBytes(whole)[..(whole.Length / 2)],
            "empty" => [],
            _ => Enumerable.Range(0, 4096).Select(i => (byte)(i * 131)).ToArray(),
        };
        File.WriteAllBytes(archive.Path, content);
        var store = new DownloadStore(new RecordingEngine(), archive);
        Assert.Empty(store.Items);
        var backups = Directory.GetFiles(folder, "*bozuk-*");
        Assert.Single(backups);
        store.Add([new DownloadRequest("https://a.example/yeni.zip")]);
        store.Save();
        Assert.Equal(["https://a.example/yeni.zip"], archive.Load().Select(i => i.Url));
        Assert.Equal(content, File.ReadAllBytes(backups[0]));
    }

    /// <summary>QA phase 4 (DLL search order): helper tools never start in the app's current folder, which can be the
    /// Downloads folder when the app is opened from a .torrent file.</summary>
    [Fact]
    public void ToolsStartOutsideCurrentFolder()
    {
        var info = Tools.StartInfo("aria2c", ["--version"]);
        Assert.Equal(AppContext.BaseDirectory, info.WorkingDirectory);
        Assert.False(info.UseShellExecute);
    }
}
