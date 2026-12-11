using System.Diagnostics;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using FlaUI.Core.AutomationElements;
using FlaUI.Core.Input;
using FlaUI.UIA3;
using Xunit;

[assembly: CollectionBehavior(DisableTestParallelization = true)]

namespace KDDownloadManager.UITests;

static class UiEnv
{
    /// <summary>Uygulamanın Debug derlemesi (test kancaları, KD_SUPPORT_DIR vb., yalnızca Debug'da).</summary>
    public static string? App => Environment.GetEnvironmentVariable("KD_UI_APP") is { Length: > 0 } p ? p : null;
    public static string? Server => Environment.GetEnvironmentVariable("KD_TEST_SERVER") is { Length: > 0 } s ? s.TrimEnd('/') : null;
}

public sealed class UiFactAttribute : FactAttribute
{
    public UiFactAttribute()
    {
        if (!OperatingSystem.IsWindows()) Skip = "Yalnızca Windows'ta, ekranlı oturumda";
        else if (UiEnv.App == null) Skip = "KD_UI_APP yok (uygulamanın Debug derlemesi)";
        else if (UiEnv.Server == null) Skip = "KD_TEST_SERVER yok (Tests/Server/kdtest_server.py)";
    }
}

/// <summary>
/// Uygulamanın bir kopyası: kendi ayar klasörü, listesi, indirme klasörü ve köprü portuyla (kurulu uygulamaya ve
/// gerçek listeye dokunulmaz). Arayüz Türkçe. Kapatılınca süreç ve geçici klasör silinir.
/// </summary>
public sealed class AppSession : IDisposable
{
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(30) };

    public string Root { get; }
    public string Downloads { get; }
    readonly Process process;
    readonly UIA3Automation automation = new();

    /// <summary>Adım günlüğü (TRX'e yazılır).</summary>
    public Action<string> Log { get; init; } = _ => { };

    public AppSession()
    {
        Root = Path.Combine(Path.GetTempPath(), "KDDownloadManagerUITests-" + Guid.NewGuid().ToString("N")[..8]);
        var support = Path.Combine(Root, "support");
        Downloads = Path.Combine(Root, "dl");
        Directory.CreateDirectory(support);
        Directory.CreateDirectory(Downloads);
        File.WriteAllText(Path.Combine(support, "settings.json"),
            """{"onboardingSkipped":true,"firstRunDefaultsApplied":true,"language":"tr"}""");
        var info = new ProcessStartInfo(UiEnv.App!) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(UiEnv.App)! };
        info.Environment["KD_SUPPORT_DIR"] = support;
        info.Environment["KD_ARCHIVE"] = Path.Combine(Root, "downloads.json");
        info.Environment["KD_DOWNLOAD_FOLDER"] = Downloads;
        info.Environment["KD_BRIDGE_PORT"] = "47697";
        // Güncelleme denetimi GitHub'a değil test sunucusuna gider (404: güncelleme yok).
        info.Environment["KD_UPDATE_API"] = Url("/status/404/latest");
        // Elle açılış (argümansız): panel açılır.
        process = Process.Start(info)!;
    }

    /// <summary>
    /// Uygulamanın pencerelerinde AutomationId'si <paramref name="id"/> olan, ekranda görünen ilk öğe (yoksa null).
    /// Liste (ItemsRepeater) kaldırılan satırları yeniden kullanmak için ağaçta ekran dışında tutuyor; onlar sayılmaz.
    /// </summary>
    public AutomationElement? Find(string id) => FindWhere(cf => cf.ByAutomationId(id));

    public AutomationElement? FindByName(string name) => FindWhere(cf => cf.ByName(name));

    AutomationElement? FindWhere(Func<FlaUI.Core.Conditions.ConditionFactory, FlaUI.Core.Conditions.ConditionBase> condition)
    {
        foreach (var window in automation.GetDesktop().FindAllChildren(cf => cf.ByProcessId(process.Id)))
        {
            foreach (var found in window.FindAllDescendants(condition))
            {
                if (!found.IsOffscreen) return found;
            }
        }
        return null;
    }

    /// <summary>Koşul sağlanana kadar bekler (öğeler yeniden çizilince eski başvurular geçersizleşir: hatalar yutulur).</summary>
    public static T Wait<T>(Func<T?> probe, double seconds, string what) where T : class
    {
        var deadline = DateTime.UtcNow.AddSeconds(seconds);
        Exception? last = null;
        while (DateTime.UtcNow < deadline)
        {
            try { if (probe() is { } value) return value; }
            catch (Exception error) { last = error; }
            Thread.Sleep(200);
        }
        throw new TimeoutException($"{seconds} sn içinde olmadı: {what}" + (last != null ? $" (son hata: {last.Message})" : ""));
    }

    public static void WaitUntil(Func<bool> condition, double seconds, string what) =>
        Wait(() => condition() ? "ok" : null, seconds, what);

    /// <summary><see cref="WaitUntil"/>; olmazsa hata ekranda görünen düğmeleri ve metinleri de yazar.</summary>
    public void Expect(Func<bool> condition, double seconds, string what)
    {
        try { WaitUntil(condition, seconds, what); }
        catch (TimeoutException error) { throw new TimeoutException(error.Message + " | Ekranda: " + Describe(), error); }
    }

    /// <summary>Görünen düğmeler ve metinler: "[Kimlik] Ad" listesi.</summary>
    public string Describe()
    {
        var parts = new List<string>();
        try
        {
            foreach (var window in automation.GetDesktop().FindAllChildren(cf => cf.ByProcessId(process.Id)))
            {
                foreach (var e in window.FindAllDescendants(cf => cf.ByControlType(FlaUI.Core.Definitions.ControlType.Button)
                             .Or(cf.ByControlType(FlaUI.Core.Definitions.ControlType.Text))))
                {
                    if (e.IsOffscreen) continue;
                    var id = e.Properties.AutomationId.ValueOrDefault;
                    parts.Add((string.IsNullOrEmpty(id) ? "" : $"[{id}] ") + e.Name);
                }
            }
        }
        catch (Exception error) { parts.Add("(okunamadı: " + error.Message + ")"); }
        return string.Join(" · ", parts);
    }

    /// <summary>
    /// Düğmeye <paramref name="done"/> sağlanana kadar basar. Satır her ilerleme yenilemesinde düğmelerini yeniden
    /// oluşturuyor; az önce kaldırılmış düğmeye basmak hatasız ama etkisiz olabilir.
    /// </summary>
    public void Press(string id, Func<bool> done, string what, double seconds = 15)
    {
        var deadline = DateTime.UtcNow.AddSeconds(seconds);
        var attempt = 0;
        while (DateTime.UtcNow < deadline)
        {
            attempt++;
            try
            {
                var button = Find(id);
                Log($"{id} #{attempt}: {(button == null ? "yok" : "basıldı")}");
                button?.AsButton().Invoke();
            }
            catch (Exception error) { Log($"{id} #{attempt}: {error.Message}"); }
            var settle = DateTime.UtcNow.AddSeconds(2);
            while (DateTime.UtcNow < settle)
            {
                if (done()) return;
                Thread.Sleep(150);
            }
            Log("  ekranda: " + Describe());
        }
        throw new TimeoutException($"{seconds} sn içinde olmadı: {id} → {what} | Ekranda: " + Describe());
    }

    /// <summary>"Link ekle" ekranında adresi yazar ve "İndir"e basar (düğme bağlantı denetlenince etkinleşir).</summary>
    public void AddLink(string url)
    {
        Press("AddLink", () => Find("AddLinkUrl") != null, "Link ekle ekranı");
        var editor = Wait(() => Find("AddLinkUrl")?.AsTextBox(), 15, "Link ekle ekranı");
        editor.Text = url;
        var download = Wait(() => Find("AddLinkDownload") is { IsEnabled: true } b ? b.AsButton() : null, 20, "etkin İndir düğmesi");
        download.Invoke();
    }

    /// <summary>Öğeye fareyle tıklar (satırı seçmek için: ikincil düğmeler, sil ve hız sınırı, yalnızca seçili ya da
    /// fare üzerindeyken görünür).</summary>
    public void ClickName(string name) =>
        Wait(() => { Mouse.Click(FindByName(name)!.GetClickablePoint()); return "ok"; }, 10, $"\"{name}\" tıklaması");

    public string? Text(string id) => Find(id)?.Name;

    public string FilePath(string name) => Path.Combine(Downloads, name);

    public static string Url(string path) => UiEnv.Server + path;

    public static async Task<string> ExpectedHash(long size, string seed)
    {
        var json = await http.GetStringAsync(Url($"/_sha?size={size}&seed={seed}"));
        return (string)JsonNode.Parse(json)!["sha256"]!;
    }

    public static string Hash(string file)
    {
        using var stream = File.OpenRead(file);
        return Convert.ToHexStringLower(SHA256.HashData(stream));
    }

    /// <summary>Sunucunun gördüğü, yolu <paramref name="pathPart"/> içeren istek sayısı.</summary>
    public static async Task<int> RequestCount(string pathPart)
    {
        var json = JsonNode.Parse(await http.GetStringAsync(Url("/_requests")))!.AsArray();
        return json.Count(r => r?["path"]?.ToString().Contains(pathPart) == true);
    }

    public void Dispose()
    {
        try
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
            process.WaitForExit(10_000);
        }
        catch (InvalidOperationException) { }
        automation.Dispose();
        // Uygulamanın kendi hata günlüğü (yakalanan istisnalar) teşhis için teste yazılır.
        var appLog = Path.Combine(Root, "support", "app.log");
        if (File.Exists(appLog)) Log("app.log:\n" + File.ReadAllText(appLog));
        for (var attempt = 0; attempt < 10 && Directory.Exists(Root); attempt++)
        {
            try { Directory.Delete(Root, true); }
            catch (IOException) { Thread.Sleep(500); }
            catch (UnauthorizedAccessException) { Thread.Sleep(500); }
        }
    }
}
