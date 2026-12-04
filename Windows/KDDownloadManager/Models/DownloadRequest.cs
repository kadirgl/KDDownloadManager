using System.Text.Json;
using System.Text.Json.Serialization;

namespace KDDownloadManager.Models;

/// <summary>A cookie as the browser extension sends it (chrome.cookies fields).</summary>
public sealed record BrowserCookie
{
    [JsonPropertyName("domain")] public string Domain { get; init; } = "";
    [JsonPropertyName("path")] public string Path { get; init; } = "/";
    [JsonPropertyName("name")] public string Name { get; init; } = "";
    [JsonPropertyName("value")] public string Value { get; init; } = "";
    [JsonPropertyName("secure")] public bool Secure { get; init; }
    [JsonPropertyName("httpOnly")] public bool? HttpOnly { get; init; }
    [JsonPropertyName("hostOnly")] public bool? HostOnly { get; init; }
    [JsonPropertyName("expirationDate")] public double? ExpirationDate { get; init; }
}

/// <summary>
/// The audio track picked from an HLS master playlist (dubbed, original language…): its NAME and LANGUAGE. yt-dlp looks for
/// it by name first, then by language (see <see cref="Engine.YtDlpEngine.AudioSelectors"/>).
/// </summary>
public sealed record AudioTrack
{
    [JsonPropertyName("name")] public string Name { get; init; } = "";
    [JsonPropertyName("language")] public string Language { get; init; } = "";
    [JsonIgnore] public bool IsEmpty => Name.Length == 0 && Language.Length == 0;
}

/// <summary>
/// A download request from the panel or the browser extension (same JSON as the macOS app's DownloadRequest).
/// Fields the extension may add later are ignored; an unknown quality counts as automatic.
/// </summary>
public sealed class DownloadRequest
{
    public string Url { get; set; } = "";
    public string? Filename { get; set; }
    public string? Referrer { get; set; }
    /// <summary>
    /// The Origin the browser sent when it fetched the stream ("https://player.example"); servers of players embedded from
    /// another site often hand out the playlist and segments only with it. Ignored unless it is scheme + host (+ port).
    /// </summary>
    public string? Origin { get; set; }
    public string? UserAgent { get; set; }
    public string? Cookies { get; set; }
    public VideoQuality? Quality { get; set; }
    public List<BrowserCookie>? CookieJar { get; set; }
    public bool? Video { get; set; }
    public string? SaveAs { get; set; }
    public bool? FromBrowserDownload { get; set; }
    public string? Mime { get; set; }
    /// <summary>The full path the user picked in Chrome's "Save as" dialog (folder + name); the file goes there.</summary>
    public string? SavePath { get; set; }
    /// <summary>The exact height of the quality picked from an HLS master playlist (e.g. 540); Quality is only the nearest step.</summary>
    public int? Height { get; set; }
    /// <summary>The audio track picked (or the default one) from an HLS master playlist.</summary>
    public AudioTrack? AudioTrack { get; set; }

    public DownloadRequest() { }
    public DownloadRequest(string url, string? filename = null, VideoQuality? quality = null)
    {
        Url = url;
        Filename = filename;
        Quality = quality;
    }

    /// <summary>"https://site.com" or "http://site.com:8080": no path, spaces or line breaks (it goes to yt-dlp and aria2 as a header).</summary>
    public static string? ValidOrigin(string? value) =>
        value is { Length: <= 300 } && System.Text.RegularExpressions.Regex.IsMatch(value, @"\Ahttps?://[A-Za-z0-9.\-\[\]:]+\z") ? value : null;

    /// <summary>Lenient parse of one entry of /add's "links" array; null if there is no url.</summary>
    public static DownloadRequest? FromJson(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty("url", out var url) || url.ValueKind != JsonValueKind.String)
            return null;
        string? Str(string key) => e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
        bool? Bool(string key) => e.TryGetProperty(key, out var v) && v.ValueKind is JsonValueKind.True or JsonValueKind.False ? v.GetBoolean() : null;
        var request = new DownloadRequest
        {
            Url = url.GetString()!,
            Filename = Str("filename"),
            Referrer = Str("referrer"),
            UserAgent = Str("userAgent"),
            Cookies = Str("cookies"),
            Quality = VideoQualities.Parse(Str("quality")),
            Video = Bool("video"),
            SaveAs = Str("saveAs"),
            FromBrowserDownload = Bool("fromBrowserDownload"),
            Mime = Str("mime"),
            SavePath = Str("savePath"),
            Origin = ValidOrigin(Str("origin")),
        };
        if (e.TryGetProperty("height", out var height) && height.ValueKind == JsonValueKind.Number
            && height.TryGetInt32(out var h) && h is > 0 and <= 8640)
            request.Height = h;
        if (e.TryGetProperty("audioTrack", out var audio) && audio.ValueKind == JsonValueKind.Object)
        {
            string Field(string key) => audio.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";
            var track = new AudioTrack { Name = Field("name"), Language = Field("language") };
            if (!track.IsEmpty) request.AudioTrack = track;
        }
        if (e.TryGetProperty("cookieJar", out var jar) && jar.ValueKind == JsonValueKind.Array)
        {
            try { request.CookieJar = jar.Deserialize<List<BrowserCookie>>(); } catch (JsonException) { }
        }
        return request;
    }
}
