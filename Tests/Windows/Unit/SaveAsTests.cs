using System.Text.Json;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;

namespace KDDownloadManager.Tests;

/// <summary>
/// Chrome's "Ask where to save each file" is on: the user picks a place in the "Save as" dialog and the extension sends
/// that path (savePath); the file must go exactly there (Mac: SaveAsTests.swift).
/// </summary>
public class SaveAsTests
{
    readonly RecordingEngine engine = new();
    readonly DownloadStore store;

    public SaveAsTests() => store = new DownloadStore(engine, null);

    static DownloadRequest Request(string savePath, string url = "https://handbrake.fr/rotation.php?file=HandBrake-1.11.2.dmg") =>
        new(url, "HandBrake-1.11.2.dmg") { FromBrowserDownload = true, SavePath = savePath };

    [Fact]
    public void DownloadsToChosenPlace()
    {
        var folder = TestEnvironment.Scratch();
        store.Add([Request(Path.Combine(folder, "Kurulumlar HandBrake.exe"))]);
        var item = store.Items[0];
        Assert.Equal(Path.GetFullPath(folder), Path.GetFullPath(item.Folder));
        Assert.Equal("Kurulumlar HandBrake.exe", item.FileName);
        Assert.Equal("Kurulumlar HandBrake.exe", item.PreferredName);
    }

    [Fact]
    public void ReplacesExistingFileIntoRecycleBin()
    {
        var folder = TestEnvironment.Scratch();
        var target = Path.Combine(folder, "HandBrake.exe");
        File.WriteAllText(target, "eski");
        store.Add([Request(target)]);
        Assert.Equal("HandBrake.exe", store.Items[0].FileName);
        Assert.False(File.Exists(target));
        Assert.Contains(RecycleBin.Sent, sent => Path.GetFileName(sent) == "HandBrake.exe"
            && Path.GetFullPath(Path.GetDirectoryName(sent)!) == Path.GetFullPath(folder));
    }

    [Fact]
    public void KeepsADownloadStillWritingTheSameFile()
    {
        var folder = TestEnvironment.Scratch();
        var target = Path.Combine(folder, "A.zip");
        store.Add([Request(target, "https://a.example/A.zip")]);
        File.WriteAllText(target, "yarım");
        store.Add([Request(target, "https://b.example/A.zip")]);
        Assert.Equal("A (1).zip", store.Items[0].FileName);
        Assert.True(File.Exists(target));
    }

    [Theory]
    [InlineData("Downloads/relative.zip")]
    [InlineData("")]
    public void InvalidPathFallsBack(string path)
    {
        store.Add([Request(path)]);
        Assert.Equal(Path.GetFullPath(Settings.DownloadFolder), Path.GetFullPath(store.Items[0].Folder));
    }

    [Fact]
    public void MissingFolderOrFolderPathIsIgnored()
    {
        var folder = TestEnvironment.Scratch();
        Assert.Null(DownloadStore.BrowserSaveLocation(Path.Combine(folder, "yok", "a.zip")));
        Assert.Null(DownloadStore.BrowserSaveLocation(folder));
        Assert.Equal("x.zip", DownloadStore.BrowserSaveLocation(Path.Combine(folder, "x.zip"))?.Name);
    }

    [Fact]
    public void ReadsSavePathFromTheExtension()
    {
        using var json = JsonDocument.Parse("""{"url":"https://a/b.exe","savePath":"C:\\Users\\kadir\\Desktop\\b.exe"}""");
        Assert.Equal("C:\\Users\\kadir\\Desktop\\b.exe", DownloadRequest.FromJson(json.RootElement)!.SavePath);
    }
}

/// <summary>Real aria2c.exe: the file lands at the chosen place (Windows only).</summary>
public class SaveAsDownloadTests : IDisposable
{
    readonly TestServer server = new();
    public void Dispose() => server.Dispose();

    [WindowsFact]
    public async Task SavesToChosenPlace()
    {
        Assert.NotNull(Tools.Find("aria2c"));
        var folder = TestEnvironment.Scratch();
        var content = TestServer.Pattern(1_800_000, 5);
        server.Route("/", TestServer.Response.File(content, new() { ["Content-Disposition"] = "attachment; filename=HandBrake-1.11.2.exe" }));
        var store = new DownloadStore(new Aria2Engine(), null);
        store.Add([new DownloadRequest(server.Url("/?file=HandBrake-1.11.2.exe"), "HandBrake-1.11.2.exe")
            { FromBrowserDownload = true, SavePath = Path.Combine(folder, "Benim HandBrake'im.exe") }]);
        var item = store.Items[0];
        Assert.True(await TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, 30));
        Assert.True(item.IsCompleted, item.Status.Message);
        Assert.Equal(content, File.ReadAllBytes(Path.Combine(folder, "Benim HandBrake'im.exe")));
    }
}
