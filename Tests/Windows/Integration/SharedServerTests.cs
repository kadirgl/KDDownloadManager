using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using KDDownloadManager.Engine;
using KDDownloadManager.Models;
using KDDownloadManager.Store;
using Xunit;
using Xunit.Abstractions;

namespace KDDownloadManager.Tests;

/// <summary>
/// QA phase 3: the shared test server (Tests/Server/kdtest_server.py) scenarios with the real aria2, the same list
/// (Tests/Server/scenarios.json) the Mac tests run. The server is started separately; skipped without
/// KD_TEST_SERVER (for the VM: http://192.168.206.1:47700). KD_TEST_RESULTS, if set, collects one JSON line per
/// scenario for the report.
/// </summary>
public sealed class SharedServerFactAttribute : FactAttribute
{
    public SharedServerFactAttribute()
    {
        if (!OperatingSystem.IsWindows()) Skip = "Windows only";
        else if (SharedServer.Base == null) Skip = "KD_TEST_SERVER not set";
    }
}

public static class SharedServer
{
    public static readonly Uri? Base = Uri.TryCreate(Environment.GetEnvironmentVariable("KD_TEST_SERVER"), UriKind.Absolute, out var url) ? url : null;
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(60) };

    public sealed record Scenario(string Id, string Url, string Expect, string Name, long? Size, string? Seed,
        string? Message, int? MaxSeconds);

    public static List<Scenario> Scenarios()
    {
        var path = Path.Combine(TestEnvironment.Repository, "Tests", "Server", "scenarios.json");
        var list = JsonNode.Parse(File.ReadAllText(path))!["scenarios"]!.AsArray();
        // KD_SCENARIO="drop-always,cd-utf8": only these (to repeat one scenario).
        var only = Environment.GetEnvironmentVariable("KD_SCENARIO")?.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        return list.Select(n => new Scenario((string)n!["id"]!, (string)n["url"]!, (string)n["expect"]!, (string)n["name"]!,
            (long?)n["size"], (string?)n["seed"], (string?)n["message"], (int?)n["maxSeconds"]))
            .Where(s => only is not { Length: > 0 } || only.Contains(s.Id)).ToList();
    }

    public static string Resolve(string template) => template
        .Replace("{http}", $"http://{Base!.Host}:{Base.Port}")
        .Replace("{https}", $"https://{Base.Host}:{Base.Port + 1}")
        .Replace("{expired}", $"https://{Base.Host}:{Base.Port + 2}");

    public static async Task<string> ExpectedHash(long size, string seed)
    {
        var json = await http.GetStringAsync(Resolve($"{{http}}/_sha?size={size}&seed={seed}"));
        return (string)JsonNode.Parse(json)!["sha256"]!;
    }

    public static void Record(Dictionary<string, object?> fields)
    {
        if (Environment.GetEnvironmentVariable("KD_TEST_RESULTS") is not { Length: > 0 } path) return;
        fields["platform"] = "windows-" + System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant();
        lock (http) File.AppendAllText(path, JsonSerializer.Serialize(fields) + "\n");
    }
}

public class SharedServerTests(ITestOutputHelper output)
{
    /// <summary>Every scenario at once, each with its own store and aria2 (as on the Mac, where they run in parallel).</summary>
    [SharedServerFact]
    public async Task Scenarios()
    {
        var problems = new List<string>();
        await UiThread.Run(async () =>
        {
            var runs = SharedServer.Scenarios().Select(Run).ToList();
            foreach (var problem in await Task.WhenAll(runs)) if (problem != null) problems.Add(problem);
        });
        foreach (var problem in problems) output.WriteLine(problem);
        Assert.Empty(problems);
    }

    static async Task<string?> Run(SharedServer.Scenario scenario)
    {
        var started = DateTime.UtcNow;
        var store = new DownloadStore(new Aria2Engine(), null);
        store.AddLinks(SharedServer.Resolve(scenario.Url));
        var item = store.Items[0];
        var ended = await TestEnvironment.WaitUntil(() => item.IsCompleted || item.IsFailed, scenario.Expect == "complete" ? 60 : 300);
        var seconds = (int)(DateTime.UtcNow - started).TotalSeconds;

        var file = Path.Combine(TestEnvironment.Downloads, scenario.Name);
        bool? hashMatches = null;
        if (item.IsCompleted && scenario.Size is { } size)
        {
            var expected = await SharedServer.ExpectedHash(size, scenario.Seed ?? "1");
            hashMatches = File.Exists(file) && Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(file))) == expected;
        }
        var status = item.IsCompleted ? "completed" : item.IsFailed ? "failed" : item.Status.Kind.ToString().ToLowerInvariant();
        var fields = new Dictionary<string, object?>
        {
            ["id"] = scenario.Id, ["expect"] = scenario.Expect, ["ended"] = ended, ["status"] = status, ["seconds"] = seconds,
            ["file"] = item.Destination is { } d ? Path.GetFileName(d) : item.FileName, ["message"] = item.Status.Message,
            ["hashMatches"] = hashMatches,
            ["bytesOnDisk"] = item.Destination is { } on && File.Exists(on) ? new FileInfo(on).Length : null,
        };
        SharedServer.Record(fields);
        store.Cancel(item);

        var summary = $"{scenario.Id}: {JsonSerializer.Serialize(fields)}";
        if (scenario.Expect == "complete")
        {
            if (!item.IsCompleted || hashMatches != true || Path.GetFileName(item.Destination ?? "") != scenario.Name) return summary;
            // QA phase 3: the "came from the internet" mark browsers add, so SmartScreen checks it.
            if (!File.Exists(item.Destination + ":Zone.Identifier")) return summary + " (no Zone.Identifier)";
        }
        else if (!item.IsFailed) return summary;
        if (scenario.MaxSeconds is { } max && seconds > max) return $"{summary} (over {max} s)";
        if (scenario.Message is { } words && !(item.Status.Message ?? "").Contains(words, StringComparison.OrdinalIgnoreCase))
            return $"{summary} (message should contain \"{words}\")";
        return null;
    }
}
