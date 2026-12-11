using FlaUI.Core.AutomationElements;
using Xunit;

namespace KDDownloadManager.UITests;

/// <summary>
/// En kritik üç akış arayüzden: indirme başlatma, duraklat/devam, iptal. Her test uygulamanın yeni, boş bir kopyasını
/// açar; düğmeler dile bağlı olmayan AutomationId'lerle bulunur (AddLink, AddLinkUrl, AddLinkDownload, RowToggle,
/// RowDelete, RowPercent). Dosyalar ortak test sunucusundan iner; içerik SHA-256 ile denetlenir.
/// </summary>
public class FlowTests(Xunit.Abstractions.ITestOutputHelper output)
{
    AppSession Open() => new() { Log = output.WriteLine };

    [UiFact]
    public async Task StartDownloadFromAddLink()
    {
        using var app = Open();
        const long size = 6_000_000;
        var name = $"ui-start-{Guid.NewGuid():N}.bin";
        app.AddLink(AppSession.Url($"/file/{name}?size={size}&seed=ui-start"));

        var file = app.FilePath(name);
        app.Expect(() => File.Exists(file) && !File.Exists(file + ".aria2") && new FileInfo(file).Length == size, 60,
            "dosyanın tamamlanması");
        Assert.Equal(await AppSession.ExpectedHash(size, "ui-start"), AppSession.Hash(file));
        // Biten indirme "Tamamlanan"a geçer (liste "Link ekle"den dönünce de yenilenmeli, KDDM-W-014); satırında
        // duraklat/devam düğmesi olmaz.
        app.Expect(() => app.Find("RowToggle") == null && app.FindByName("Tamamlanan, 1 dosya") != null, 15,
            "Tamamlanan sekmesinde görünmesi");
    }

    [UiFact]
    public async Task PauseAndResumeFromRow()
    {
        using var app = Open();
        const long size = 4_000_000;
        var name = $"ui-pause-{Guid.NewGuid():N}.bin";
        // Saniyede 250 KB: ~16 sn; duraklatmaya zaman kalır.
        app.AddLink(AppSession.Url($"/slow/{name}?size={size}&seed=ui-pause&rate=250000"));

        app.Expect(() => app.Find("RowToggle")?.Name == "Duraklat" && Percent(app) is > 0 and < 60, 30,
            "indirmenin başlaması");
        app.Press("RowToggle", () => app.Find("RowToggle")?.Name == "Devam et", "duraklatılmış görünmesi");

        // Duraklatılmışken ilerleme durur ve sunucuya yeni istek gitmez.
        await Task.Delay(1500);
        var (percent, requests) = (Percent(app), await AppSession.RequestCount(name));
        await Task.Delay(4000);
        Assert.Equal(percent, Percent(app));
        Assert.Equal(requests, await AppSession.RequestCount(name));
        Assert.True(percent < 100, $"duraklatıldığında %{percent}");

        app.Press("RowToggle", () => app.Find("RowToggle")?.Name == "Duraklat" || File.Exists(app.FilePath(name)) && !File.Exists(app.FilePath(name) + ".aria2"),
            "devam etmesi");
        var file = app.FilePath(name);
        app.Expect(() => File.Exists(file) && !File.Exists(file + ".aria2") && new FileInfo(file).Length == size, 60,
            "dosyanın tamamlanması");
        // Kaldığı yerden sürdü (baştan değil) ve parçalar doğru yere yazıldı.
        Assert.Equal(await AppSession.ExpectedHash(size, "ui-pause"), AppSession.Hash(file));
    }

    [UiFact]
    public async Task CancelFromRow()
    {
        using var app = Open();
        const long size = 4_000_000;
        var name = $"ui-cancel-{Guid.NewGuid():N}.bin";
        app.AddLink(AppSession.Url($"/slow/{name}?size={size}&seed=ui-cancel&rate=150000"));

        app.Expect(() => Percent(app) is > 0 and < 60 && File.Exists(app.FilePath(name)), 30, "indirmenin başlaması");
        // "İndirmeyi sil" satır seçiliyken görünür: kullanıcı gibi satırın adına tıklanır (sağdaki yüzdeye tıklamak,
        // fare gelince açılan düğmeler yüzünden düğmelerden birine denk gelebiliyor).
        app.ClickName(name);
        app.Press("RowDelete", () => app.FindByName("Geri al") != null, "\"Geri al\" düğmesi");
        app.Expect(() => app.Find("RowToggle") == null, 10, "satırın listeden kalkması");

        // Geri alma süresi (5 sn) bitince yarım dosya ve aria2'nin kontrol dosyası silinir, sunucuya istek gitmez.
        app.Expect(() => !Directory.EnumerateFiles(app.Downloads, name + "*").Any(), 20, "yarım dosyanın silinmesi");
        var requests = await AppSession.RequestCount(name);
        await Task.Delay(3000);
        Assert.Equal(requests, await AppSession.RequestCount(name));
        Assert.Null(app.FindByName("Geri al"));
    }

    /// <summary>Satırdaki yüzde ("%42"), yoksa -1.</summary>
    static int Percent(AppSession app) =>
        app.Text("RowPercent") is { } text && int.TryParse(new string(text.Where(char.IsDigit).ToArray()), out var value) ? value : -1;
}
