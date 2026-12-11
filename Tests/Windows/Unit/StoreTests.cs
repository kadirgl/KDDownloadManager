using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;

namespace KDDownloadManager.Tests;

/// <summary>Listenin davranışı, sahte motorla (Mac: StoreTests.swift).</summary>
public class StoreTests
{
    readonly RecordingEngine engine = new();
    readonly DownloadStore store;

    public StoreTests() => store = new DownloadStore(engine, null);

    [Fact]
    public void AddLinks()
    {
        store.AddLinks("https://a.example/1.zip\nmerhaba\nhttps://a.example/2.pdf");
        Assert.Equal(["2.pdf", "1.zip"], store.Items.Select(i => i.FileName));
        Assert.Equal(2, engine.Calls.Count(c => c.StartsWith("start:")));
        Assert.Equal(ListTab.Active, store.Tab);
    }

    [Fact]
    public void SettingsCloseWithPanel()
    {
        store.AddLinks("https://a.example/1.zip");
        store.Selection = store.Items[0].Id;
        store.PanelVisible = true;
        store.Route = Route.Settings;
        store.PanelDidClose();
        Assert.Equal(Route.List, store.Route);
        Assert.False(store.PanelVisible);
        Assert.Null(store.Selection);
        // Add Link keeps its draft.
        store.Route = Route.AddLink;
        store.PanelDidClose();
        Assert.Equal(Route.AddLink, store.Route);
    }

    [Fact]
    public void SaveAsIsSanitized()
    {
        store.AddLinks("https://a.example/x", saveAs: "Yeni/Ad.pdf");
        Assert.Equal("Yeni-Ad.pdf", store.Items[0].FileName);
        Assert.Equal("Yeni-Ad.pdf", store.Items[0].PreferredName);
    }

    [Fact]
    public void BrowserNameGoesToAria2()
    {
        store.Add([new DownloadRequest("https://download.example.com/?file=abc123", "VMware-Fusion.dmg") { FromBrowserDownload = true }]);
        Assert.Equal("VMware-Fusion.dmg", store.Items[0].FileName);
        Assert.Equal("VMware-Fusion.dmg", store.Items[0].PreferredName);
        Assert.Equal(DownloadCategory.App, store.Items[0].Category);

        store.Add([new DownloadRequest("https://www.youtube.com/watch?v=1", "watch")]);
        Assert.Null(store.Items[0].PreferredName);
    }

    [Fact]
    public void DuplicateRequestIgnored()
    {
        var request = new DownloadRequest("https://a.example/tekrar.zip");
        store.Add([request]);
        store.Add([request]);
        Assert.Single(store.Items);
        store.Add([new DownloadRequest("https://www.youtube.com/watch?v=1", quality: VideoQuality.P720),
                   new DownloadRequest("https://www.youtube.com/watch?v=1", quality: VideoQuality.Audio)]);
        Assert.Equal(3, store.Items.Count);
    }

    [Fact]
    public void UniqueNamesIgnoreCase()
    {
        store.AddLinks("https://a.example/rapor.pdf");
        store.AddLinks("https://b.example/rapor.pdf");
        store.AddLinks("https://c.example/RAPOR.pdf");
        Assert.Equal(["RAPOR (2).pdf", "rapor (1).pdf", "rapor.pdf"], store.Items.Select(i => i.FileName));
    }

    [Fact]
    public void FreshNameChecksDisk()
    {
        var folder = TestEnvironment.Scratch();
        File.WriteAllBytes(Path.Combine(folder, "a (1).zip"), []);
        Assert.Equal("a (2).zip", store.FreshName("a.zip", folder));
        Assert.Equal("video (1)", store.FreshName("video", folder, keepExtension: false));
    }

    [Fact]
    public void StartPausedAndLimits()
    {
        store.AddLinks("https://a.example/bekle.zip", startPaused: true);
        Assert.Equal(StatusKind.Paused, store.Items[0].Status.Kind);
        Assert.DoesNotContain(engine.Calls, c => c.StartsWith("start:"));

        store.AddLinks("https://a.example/s.zip", speedLimit: 512_000);
        Assert.Equal(512_000, store.Items[0].SpeedLimit);
        store.SetSpeedLimit(null, store.Items[0]);
        Assert.Equal($"limit:{store.Items[0].Id}:", engine.Calls[^1]);
    }

    [Fact]
    public void PauseResumeRetry()
    {
        store.AddLinks("https://a.example/1.zip\nhttps://a.example/2.zip");
        var first = store.Items[0];
        store.TogglePause(first);
        Assert.Equal(StatusKind.Paused, first.Status.Kind);
        store.TogglePause(first);
        Assert.Equal(StatusKind.Downloading, first.Status.Kind);
        store.PauseAll();
        Assert.True(store.AllActivePaused);
        store.ResumeAll();
        Assert.All(store.Items, i => Assert.Equal(StatusKind.Downloading, i.Status.Kind));
        store.Items[1].SetStatus(DownloadStatus.Failed("x"));
        Assert.True(store.HasFailures);
        store.RetryFailed();
        Assert.False(store.HasFailures);
    }

    [Fact]
    public void DeleteAndUndo()
    {
        store.AddLinks("https://a.example/1.zip\nhttps://a.example/2.zip\nhttps://a.example/3.zip");
        var middle = store.Items[1];
        store.Delete(middle);
        Assert.DoesNotContain(middle, store.Items);
        Assert.Equal(middle, store.Pending?.Item);
        Assert.Contains("pause:" + middle.Id, engine.Calls);
        store.UndoDelete();
        Assert.Equal(middle, store.Items[1]);
        Assert.Null(store.Pending);
        Assert.Equal("resume:" + middle.Id, engine.Calls[^1]);
    }

    [Fact]
    public void DeletingCompletedSendsFileToRecycleBin()
    {
        var file = Path.Combine(TestEnvironment.Scratch(), "bitti.txt");
        File.WriteAllText(file, "x");
        store.AddLinks("https://a.example/bitti.txt");
        var item = store.Items[0];
        item.SetStatus(DownloadStatus.Completed);
        item.Destination = file;
        store.Delete(item);
        Assert.True(File.Exists(file));
        store.CommitPendingDeletion();
        Assert.False(File.Exists(file));
        Assert.Contains(file, RecycleBin.Sent);
    }

    [Fact]
    public void VisibleItemsFilterSortSearch()
    {
        store.AddLinks("https://a.example/b-film.mp4\nhttps://cdn.site.example/a-rapor.pdf\nhttps://a.example/c-sarki.mp3\nhttps://a.example/inen.zip");
        var byName = store.Items.ToDictionary(i => i.FileName);
        foreach (var (name, size, day) in new[] { ("b-film.mp4", 300, 1), ("a-rapor.pdf", 100, 3), ("c-sarki.mp3", 200, 2) })
        {
            var item = byName[name];
            item.SetStatus(DownloadStatus.Completed);
            item.TotalBytes = size;
            item.CompletedAt = DateTimeOffset.FromUnixTimeSeconds(day * 86_400);
        }
        store.Tab = ListTab.Active;
        Assert.Equal(["inen.zip"], store.VisibleItems.Select(i => i.FileName));
        store.Tab = ListTab.Completed;
        store.CompletedSort = CompletedSort.Newest;
        Assert.Equal(["a-rapor.pdf", "c-sarki.mp3", "b-film.mp4"], store.VisibleItems.Select(i => i.FileName));
        store.CompletedSort = CompletedSort.Name;
        Assert.Equal(["a-rapor.pdf", "b-film.mp4", "c-sarki.mp3"], store.VisibleItems.Select(i => i.FileName));
        store.CompletedSort = CompletedSort.Size;
        Assert.Equal(["b-film.mp4", "c-sarki.mp3", "a-rapor.pdf"], store.VisibleItems.Select(i => i.FileName));
        store.Category = DownloadCategory.Music;
        Assert.Equal(["c-sarki.mp3"], store.VisibleItems.Select(i => i.FileName));
        store.Category = DownloadCategory.All;
        store.SearchText = "site.example";
        Assert.Equal(["a-rapor.pdf"], store.VisibleItems.Select(i => i.FileName));
    }

    /// <summary>QA phase 7, KDDM-S-013: on a Turkish system "install" did not find "INSTALL.TXT" (Turkish casing: I ↔ ı),
    /// on an English one "istanbul" did not find "İstanbul.pdf". The search treats I, İ, ı and i as the same letter.</summary>
    [Theory]
    [InlineData("tr-TR")]
    [InlineData("en-US")]
    public void SearchIgnoresDottedAndDotlessI(string culture)
    {
        var previous = System.Globalization.CultureInfo.CurrentCulture;
        System.Globalization.CultureInfo.CurrentCulture = new System.Globalization.CultureInfo(culture);
        try
        {
            store.AddLinks("https://a.example/1.txt\nhttps://a.example/2.pdf\nhttps://a.example/3.mp3\nhttps://a.example/4.pdf");
            var names = new[] { "INSTALL.TXT", "İstanbul.pdf", "Ilık.mp3", "rapor.pdf" };
            for (var n = 0; n < names.Length; n++)
            {
                store.Items[n].FileName = names[n];
                store.Items[n].SetStatus(DownloadStatus.Completed);
            }
            store.Tab = ListTab.Completed;
            string[] Found(string query)
            {
                store.SearchText = query;
                return store.VisibleItems.Select(i => i.FileName).ToArray();
            }
            Assert.Equal(["INSTALL.TXT"], Found("install"));
            Assert.Equal(["INSTALL.TXT"], Found("İNSTALL"));
            Assert.Equal(["İstanbul.pdf"], Found("istanbul"));
            Assert.Equal(["İstanbul.pdf"], Found("ISTANBUL"));
            Assert.Equal(["Ilık.mp3"], Found("ılık"));
            Assert.Equal(["Ilık.mp3"], Found("ilik"));
            Assert.Equal(["rapor.pdf"], Found("RAPOR"));
            Assert.Empty(Found("xyz"));
        }
        finally { System.Globalization.CultureInfo.CurrentCulture = previous; }
    }

    [Fact]
    public void WebPageInsteadOfFile()
    {
        var folder = TestEnvironment.Scratch();
        DownloadItem Item(string name, string content)
        {
            var file = Path.Combine(folder, name);
            File.WriteAllText(file, content);
            return new DownloadItem("https://a.example/" + name, folder: folder) { Status = DownloadStatus.Completed, Destination = file };
        }
        Assert.NotNull(DownloadStore.WebPageInsteadOfFile(Item("setup.zip", "  <!DOCTYPE html><html>Giriş yapın")));
        Assert.Null(DownloadStore.WebPageInsteadOfFile(Item("gercek.zip", "PK\u0003\u0004...")));
        Assert.Null(DownloadStore.WebPageInsteadOfFile(Item("sayfa.html", "<html>")));
        Assert.Null(DownloadStore.WebPageInsteadOfFile(Item("adsız", "<html>")));
    }

    [Fact]
    public void PageBecomesVideo()
    {
        // Several links pasted: a page of a site not on the list came down as HTML; its video replaces it (Mac: pageBecomesVideo).
        var folder = TestEnvironment.Scratch();
        store.AddLinks("https://haber.example/konusma\nhttps://haber.example/sayfa.html");
        var page = store.Items.First(i => i.Url.EndsWith("/konusma"));
        var html = store.Items.First(i => i.Url.EndsWith("/sayfa.html"));
        foreach (var (item, name) in new[] { (page, "konusma"), (html, "sayfa.html") })
        {
            var file = Path.Combine(folder, name);
            File.WriteAllText(file, "<!DOCTYPE html><html><video src=v.mp4>");
            item.Destination = file;
            item.Status = DownloadStatus.Completed;
        }
        var video = store.Items.First(i => i.Url == "https://haber.example/konusma");
        Assert.Equal(DownloadSource.Video, video.Source);
        Assert.NotEqual(page.Id, video.Id);
        Assert.Equal(2, store.Items.Count);
        Assert.False(File.Exists(Path.Combine(folder, "konusma")));
        Assert.Contains("cancel:" + page.Id, engine.Calls);
        Assert.Contains("start:" + video.Id, engine.Calls);
        Assert.Contains(store.Items, i => i.Id == html.Id && i.Status.Kind == StatusKind.Completed);
        Assert.True(File.Exists(Path.Combine(folder, "sayfa.html")));
    }

    [Fact]
    public void SameVideoTwice()
    {
        // The same video from another address: yt-dlp finished on the existing file; it's downloaded again as its own copy.
        var folder = TestEnvironment.Scratch();
        var file = Path.Combine(folder, "Klip.mp4");
        File.WriteAllText(file, "video");
        store.AddLinks("https://www.youtube.com/watch?v=abc\nhttps://youtu.be/abc");
        var first = store.Items.First(i => i.Url.Contains("watch"));
        var second = store.Items.First(i => i.Url.Contains("youtu.be"));
        first.FileName = "Klip.mp4";
        first.Destination = file;
        first.Status = DownloadStatus.Completed;
        second.FileName = "Klip.mp4";
        second.Destination = file;
        second.Status = DownloadStatus.Completed;
        Assert.Equal(StatusKind.Completed, first.Status.Kind);
        Assert.Equal(file, first.Destination);
        Assert.Equal("Klip (1)", second.PreferredName);
        Assert.Equal("Klip (1).mp4", second.FileName);
        Assert.Null(second.Destination);
        Assert.Equal(2, engine.Calls.Count(c => c == "start:" + second.Id));
        Assert.True(File.Exists(file));
    }

    [Fact]
    public void LoadsArchiveAndResumesQueued()
    {
        var archive = new DownloadArchive(Path.Combine(TestEnvironment.Scratch(), "downloads.json"));
        var queued = new DownloadItem("https://a.example/devam.zip") { Status = DownloadStatus.Downloading };
        var paused = new DownloadItem("https://a.example/bekle.zip") { Status = DownloadStatus.Paused };
        archive.Write(archive.Encode([queued, paused]));
        var engine = new RecordingEngine();
        var store = new DownloadStore(engine, archive);
        Assert.Equal(2, store.Items.Count);
        Assert.Contains("start:" + queued.Id, engine.Calls);
        Assert.DoesNotContain("start:" + paused.Id, engine.Calls);
        store.Cancel(store.Items[0]);
        Assert.Single(archive.Load());
    }

    /// <summary>QA SA-01: a list that could not be written (disk full, another process's lock, a file where the folder
    /// should be) was still counted as saved; the same list was never written again and the last changes were lost.</summary>
    [Fact]
    public void FailedSaveIsRetried()
    {
        var blocker = Path.Combine(TestEnvironment.Scratch(), "KDDownloadManager");
        File.WriteAllText(blocker, ""); // A file where the folder should be: the list can't be written.
        var archive = new DownloadArchive(Path.Combine(blocker, "downloads.json"));
        var store = new DownloadStore(new RecordingEngine(), archive);
        store.AddLinks("https://a.example/kayit.zip");
        store.Save();
        Assert.Empty(archive.Load());

        File.Delete(blocker);
        store.Save();
        Assert.Equal(["https://a.example/kayit.zip"], archive.Load().Select(i => i.Url));
    }

    /// <summary>QA SA-01: a read-only list file (UnauthorizedAccessException) escaped Save; on exit the engine was then
    /// never shut down.</summary>
    [WindowsFact]
    public void ReadOnlyArchiveDoesNotThrow()
    {
        var path = Path.Combine(TestEnvironment.Scratch(), "downloads.json");
        File.WriteAllText(path, "[]");
        File.SetAttributes(path, FileAttributes.ReadOnly);
        try
        {
            var store = new DownloadStore(new RecordingEngine(), new DownloadArchive(path));
            store.AddLinks("https://a.example/salt-okunur.zip");
            var error = Record.Exception(store.Save);
            Assert.Null(error);
        }
        finally { File.SetAttributes(path, FileAttributes.Normal); }
    }

    /// <summary>QA phase 4: a name from the extension or the server cannot point outside the download folder; when the
    /// same name comes a second time, the "(1)" name must come from the cleaned name too.</summary>
    [Theory]
    [InlineData("../../kacak.txt")]
    [InlineData("..\\..\\AppData\\kacak.txt")]
    [InlineData("C:\\Windows\\kacak.txt")]
    [InlineData("alt/../../kacak.txt")]
    [InlineData("..")]
    [InlineData("\\\\server\\share\\kacak.txt")]
    public void TraversalNames(string name)
    {
        for (var index = 1; index <= 2; index++)
        {
            store.Add([new DownloadRequest($"https://a.example/{index}-{Guid.NewGuid()}", name)]);
            var item = store.Items[0];
            foreach (var candidate in new[] { item.PreferredName, item.FileName }.OfType<string>())
            {
                Assert.True(candidate.IndexOfAny(['/', '\\', ':']) < 0 && !candidate.StartsWith('.'), candidate);
                Assert.Equal(Path.GetFullPath(item.Folder), Path.GetDirectoryName(Path.GetFullPath(Path.Combine(item.Folder, candidate))));
            }
        }
    }

    /// <summary>A name taken from the address (a magnet's dn, a percent-encoded "/") cannot point outside the folder
    /// either: "Delete with file" and the completion checks build the file's path from it.</summary>
    [Theory]
    [InlineData("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=..%2F..%2F.zshrc")]
    [InlineData("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=..%5C..%5CAppData%5Ckacak")]
    [InlineData("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=..")]
    [InlineData("https://a.example/indir/..%2F..%2F.zshrc")]
    [InlineData("https://a.example/indir/..%5C..%5Ckacak.exe")]
    [InlineData("https://a.example/indir/%2E%2E")]
    public void TraversalFromAddress(string url)
    {
        var folder = TestEnvironment.Scratch();
        var item = new DownloadItem(url, folder: folder);
        Assert.True(item.FileName.IndexOfAny(['/', '\\', ':']) < 0 && !item.FileName.StartsWith('.') && item.FileName.Length > 0, item.FileName);
        Assert.Equal(Path.GetFullPath(folder).TrimEnd(Path.DirectorySeparatorChar),
                     Path.GetDirectoryName(Path.GetFullPath(Path.Combine(folder, item.FileName))));
    }

    [Fact]
    public void CleanupNeverTouchesFolders()
    {
        var folder = TestEnvironment.Scratch();
        Directory.CreateDirectory(Path.Combine(folder, "alt"));
        Assert.True(DownloadStore.IsPlainFile(Path.Combine(folder, "a.zip"), folder));
        Assert.False(DownloadStore.IsPlainFile(Path.Combine(folder, ".."), folder));
        Assert.False(DownloadStore.IsPlainFile(Path.Combine(folder, "alt"), folder));
        Assert.False(DownloadStore.IsPlainFile(Path.Combine(folder, "x", "..", "..", "b.zip"), folder));
    }

    /// <summary>QA state machine: invalid transitions must never reach the engine.</summary>
    [Fact]
    public void BulkCommandsRespectStates()
    {
        store.AddLinks("https://a.example/1.zip\nhttps://a.example/2.zip\nhttps://a.example/3.zip");
        var (done, failed, running) = (store.Items[0], store.Items[1], store.Items[2]);
        done.SetStatus(DownloadStatus.Completed);
        failed.SetStatus(DownloadStatus.Failed("x"));
        engine.Calls.Clear();

        store.PauseAll();
        Assert.Equal(["pause:" + running.Id], engine.Calls);
        engine.Calls.Clear();
        store.ResumeAll();
        Assert.Equal(["resume:" + running.Id], engine.Calls);
        engine.Calls.Clear();
        store.RetryFailed();
        Assert.Equal(["resume:" + failed.Id], engine.Calls);
        Assert.True(done.IsCompleted);
    }

    /// <summary>A click on the old row of a download no longer in the list (cancelled, or deleted and waiting for undo)
    /// must not restart it in the engine: the file would keep downloading without showing in the list.</summary>
    [Fact]
    public void StaleRowDoesNotResurrect()
    {
        store.AddLinks("https://a.example/1.zip\nhttps://a.example/2.zip");
        var cancelled = store.Items[0];
        store.TogglePause(cancelled);
        store.Cancel(cancelled);
        var pending = store.Items[0];
        store.Delete(pending);
        engine.Calls.Clear();

        store.TogglePause(cancelled);
        store.TogglePause(pending);
        Assert.Empty(engine.Calls);
    }

    static BrowserExtension.Browser FakeBrowser(string name, string[] signal) =>
        new(name, "x.exe", "kd-no-such-process", "chrome://extensions", signal);

    [Fact]
    public void StatusFromSignalOnly()
    {
        var gx = FakeBrowser("Opera GX Test", ["Opera GX Test"]);
        Assert.Equal(ExtensionStatus.Kind.NotInstalled, ExtensionStatus.Of(store, gx).kind);
        store.ExtensionDidConnect("Opera GX Test");
        Assert.Equal(ExtensionStatus.Kind.Connected, ExtensionStatus.Of(store, gx).kind);
        // An old signal: set up there, but the browser isn't running now.
        Assert.Equal(ExtensionStatus.Kind.BrowserClosed, ExtensionStatus.Of(store, gx, DateTimeOffset.Now.AddMinutes(10)).kind);
    }

    [Fact]
    public void SharedSignalCountsForEachChannel()
    {
        // Chrome Beta reports Chrome's name.
        store.ExtensionDidConnect("Chrome Test");
        var beta = FakeBrowser("Chrome Test Beta", ["Chrome Test"]);
        Assert.Equal(ExtensionStatus.Kind.Connected, ExtensionStatus.Of(store, beta).kind);
    }

    [Fact]
    public void CopiesFromOrigin()
    {
        var brave = FakeBrowser("Brave Test", ["Brave Test"]);
        store.ExtensionDidConnect("Brave Test", unpacked: true);
        Assert.Equal((false, true), ExtensionStatus.Copies(store, brave));
        store.ExtensionDidConnect("Brave Test");
        Assert.Equal((true, true), ExtensionStatus.Copies(store, brave));
        Assert.Equal((false, false), ExtensionStatus.Copies(store, brave, DateTimeOffset.Now.AddMinutes(10)));
    }

    [Fact]
    public void NamedFromProcessNotBrand()
    {
        // Vivaldi tells the extension it's Chrome; the bridge names it from the process that connected (PeerProcess).
        var vivaldi = FakeBrowser("Vivaldi Test", [BrowserExtension.UnnamedBrowser + " Test"]);
        var chrome = FakeBrowser("Kanal Test", ["Kanal Test"]);
        var beta = FakeBrowser("Kanal Test Beta", ["Kanal Test"]);
        store.ExtensionDidConnect("Vivaldi Test");
        store.ExtensionDidConnect("Kanal Test Beta");
        Assert.Equal(ExtensionStatus.Kind.Connected, ExtensionStatus.Of(store, vivaldi).kind);
        Assert.Equal(ExtensionStatus.Kind.Connected, ExtensionStatus.Of(store, beta).kind);
        Assert.Equal(ExtensionStatus.Kind.NotInstalled, ExtensionStatus.Of(store, chrome).kind);
        // Windows keeps ports in network byte order: 47615 is 0xB9FF, stored as FF B9.
        Assert.Equal(47615, PeerProcess.Port(0xFFB9));
        Assert.Equal(47615, PeerProcess.Port(unchecked((int)0x1234FFB9)));
    }

    [Theory]
    [InlineData(@"C:\Program Files\Google\Chrome\Application\chrome.exe", "Google Chrome", "Google Chrome")]
    [InlineData(@"C:\Users\a\AppData\Local\Google\Chrome SxS\Application\chrome.exe", "Google Chrome Canary", "Google Chrome")]
    [InlineData(@"C:\Program Files (x86)\Microsoft\Edge Beta\Application\msedge.exe", "Microsoft Edge Beta", "Microsoft Edge")]
    [InlineData(@"C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe", "Brave Nightly", "Brave")]
    [InlineData(@"C:\Users\a\AppData\Local\Programs\Opera GX\launcher.exe", "Opera GX", "Opera GX")]
    [InlineData(@"C:\Users\a\AppData\Local\Programs\Opera\launcher.exe", "Opera", "Opera")]
    [InlineData(@"C:\Users\a\AppData\Local\Yandex\YandexBrowser\Application\browser.exe", "Yandex Browser", "YaBrowser")]
    [InlineData(@"C:\Users\a\AppData\Local\Vivaldi\Application\vivaldi.exe", "Vivaldi", BrowserExtension.UnnamedBrowser)]
    [InlineData(@"C:\Users\a\AppData\Local\Chromium\Application\chrome.exe", "Chromium", BrowserExtension.UnnamedBrowser)]
    public void ClassifiesBrowsers(string exe, string name, string signal)
    {
        var browser = BrowserExtension.Classify(exe);
        Assert.Equal(name, browser?.Name);
        Assert.Contains(signal, browser!.Signals);
    }

    [Fact]
    public void FindsEdgeInWindowsBrowserList()
    {
        if (!OperatingSystem.IsWindows()) return;
        Assert.Contains(BrowserExtension.InstalledBrowsers, b => b.Name == "Microsoft Edge" && File.Exists(b.Exe));
    }

    [Fact]
    public void SkipsOtherBrowsers()
    {
        Assert.Null(BrowserExtension.Classify(@"C:\Program Files\Mozilla Firefox\firefox.exe"));
        Assert.Null(BrowserExtension.Classify(@"C:\Program Files\Some\launcher.exe"));
        Assert.Null(BrowserExtension.Classify(@"C:\Program Files\Some\browser.exe"));
    }

    [Fact]
    public void NoBannerWhenAnySignal()
    {
        store.ExtensionDidConnect("Dia Test");
        Assert.Null(ExtensionStatus.Problem(store));
    }
}
