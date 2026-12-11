using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Text.Json.Serialization;

namespace KDDownloadManager.Models;

/// <summary>Which engine handles a download (macOS: DownloadSource).</summary>
public enum DownloadSource { Direct, Video, Torrent }

public static class DownloadSources
{
    public static readonly string[] VideoHosts = BuildVideoHosts();

    static string[] BuildVideoHosts()
    {
        var hosts = new List<string> { "youtube.com", "youtu.be", "vimeo.com", "dailymotion.com", "twitch.tv",
            "twitter.com", "x.com", "instagram.com", "tiktok.com", "facebook.com" };
#if DEBUG
        // Lets tests run the yt-dlp path without YouTube.
        if (Environment.GetEnvironmentVariable("KD_VIDEO_HOSTS") is { } extra)
            hosts.AddRange(extra.Split(',', StringSplitOptions.RemoveEmptyEntries));
#endif
        return hosts.ToArray();
    }

    public static string? Host(string link) =>
        Uri.TryCreate(link.Trim(), UriKind.Absolute, out var uri) && !string.IsNullOrEmpty(uri.Host) ? uri.Host.ToLowerInvariant() : null;

    static bool MatchesVideoHost(string? host) =>
        host != null && VideoHosts.Any(h => host == h || host.EndsWith("." + h));

    public static DownloadSource Detect(string link)
    {
        var lower = link.Trim().ToLowerInvariant();
        if (lower.StartsWith("magnet:") || lower.EndsWith(".torrent")) return DownloadSource.Torrent;
        if (MatchesVideoHost(Host(lower))) return DownloadSource.Video;
        // HLS/DASH streams caught by the extension are downloaded and joined by yt-dlp.
        if (Uri.TryCreate(lower, UriKind.Absolute, out var uri))
        {
            var path = uri.AbsolutePath;
            if (path.EndsWith(".m3u8") || path.EndsWith(".mpd")) return DownloadSource.Video;
        }
        return DownloadSource.Direct;
    }

    public static bool IsKnownVideoSite(string link) => MatchesVideoHost(Host(link));

    /// <summary>
    /// The address given to yt-dlp. Without a sign-in yt-dlp can't read <c>vimeo.com/123</c> (or unlisted
    /// <c>vimeo.com/123/abc</c>: "web client only works when logged-in"); the same video downloads from the player
    /// address (player.vimeo.com). Signed in to Vimeo (a "vimeo" cookie) the address is kept (macOS: ytDlpAddress).
    /// </summary>
    public static string YtDlpAddress(string link, IEnumerable<BrowserCookie>? cookies)
    {
        if (!Uri.TryCreate(link, UriKind.Absolute, out var uri) || uri.Host.ToLowerInvariant() is not ("vimeo.com" or "www.vimeo.com")
            || cookies?.Any(c => c.Name == "vimeo") == true) return link;
        var parts = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length is < 1 or > 2 || !parts[0].All(char.IsAsciiDigit)) return link;
        if (parts.Length == 2)
            return parts[1].All(char.IsAsciiLetterOrDigit) ? $"https://player.vimeo.com/video/{parts[0]}?h={parts[1]}" : link;
        return $"https://player.vimeo.com/video/{parts[0]}";
    }

    /// <summary>
    /// A file name from a stream playlist's address (HLS/DASH): ".../film-adi/master.txt" → "film adi". The playlist's own
    /// name if it means something ("konferans.m3u8" → "konferans"); for "master", "index", "sublist_2" and the like the
    /// nearest meaningful folder, else "site.com video". Null when the address isn't a playlist (a page): yt-dlp finds
    /// the page's title itself.
    /// </summary>
    public static string? StreamName(string link)
    {
        if (!Uri.TryCreate(link.Trim(), UriKind.Absolute, out var uri) || string.IsNullOrEmpty(uri.Host) || IsKnownVideoSite(link)) return null;
        var parts = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries).Select(Uri.UnescapeDataString).ToList();
        if (parts.Count == 0) return null;
        var file = parts[^1];
        var dot = file.LastIndexOf('.');
        if (dot < 0 || !new[] { "m3u8", "m3u", "mpd", "txt" }.Contains(file[(dot + 1)..].ToLowerInvariant())) return null;
        var stem = file[..dot];
        if (!IsGenericStreamName(stem)) return Readable(stem);
        var folder = parts.Take(parts.Count - 1).Reverse().FirstOrDefault(p => !IsGenericStreamName(p) && !IsGenericFolder(p));
        if (folder != null) return Readable(folder);
        var host = uri.Host.StartsWith("www.") ? uri.Host[4..] : uri.Host;
        return L.F("%@ videosu", host);
    }

    static readonly System.Text.RegularExpressions.Regex GenericStream = new(
        @"^(master|index|playlist|manifest|main|prog_index|mono|stereo|source|default|live|chunklist|sublist|media|stream|video|hls|dash|output|list|tracks?|audio|subs?|segments?|init|iframes?|[va][0-9]+)([-_ .]?([0-9]+[a-z]{0,2}|[a-z]{1,5}[0-9]+|aud|audio|vid|video|subs?|hd|sd|[va]))*$",
        System.Text.RegularExpressions.RegexOptions.CultureInvariant);
    static readonly System.Text.RegularExpressions.Regex Uuid = new(
        "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", System.Text.RegularExpressions.RegexOptions.CultureInvariant);

    /// <summary>Playlist and folder names players and servers use: they say nothing about the video.</summary>
    public static bool IsGenericStreamName(string name)
    {
        var lower = name.ToLowerInvariant();
        if (lower.Length < 3 || lower.All(c => char.IsAsciiDigit(c) || c == 'p')) return true;
        if (lower.Length >= 12 && lower.All(char.IsAsciiHexDigit)) return true;
        return Uuid.IsMatch(lower) || GenericStream.IsMatch(lower);
    }

    static readonly HashSet<string> GenericFolders = ["videos", "vod", "content", "cdn", "files", "static", "assets", "hls", "dash",
        "streams", "movies", "film", "films", "media", "uploads", "storage", "public", "embed", "player", "play", "watch"];

    static bool IsGenericFolder(string name) =>
        name.Length > 80 || !name.Any(char.IsLetter) || GenericFolders.Contains(name.ToLowerInvariant());

    static string Readable(string name) => System.Text.RegularExpressions.Regex.Replace(name, "[-_+.]+", " ").Trim();

    public static bool LooksLikeLink(string text)
    {
        var lower = text.Trim().ToLowerInvariant();
        return lower.StartsWith("http://") || lower.StartsWith("https://") || lower.StartsWith("ftp://") || lower.StartsWith("magnet:");
    }
}

public enum StatusKind { Queued, Downloading, Processing, Paused, Completed, Failed }

/// <summary>Status plus the error message for failures (macOS: DownloadStatus).</summary>
public readonly record struct DownloadStatus(StatusKind Kind, string? Message = null)
{
    public static readonly DownloadStatus Queued = new(StatusKind.Queued);
    public static readonly DownloadStatus Downloading = new(StatusKind.Downloading);
    public static readonly DownloadStatus Processing = new(StatusKind.Processing);
    public static readonly DownloadStatus Paused = new(StatusKind.Paused);
    public static readonly DownloadStatus Completed = new(StatusKind.Completed);
    public static DownloadStatus Failed(string message) => new(StatusKind.Failed, message);
    public bool IsRunning => Kind is StatusKind.Downloading or StatusKind.Queued or StatusKind.Processing;
}

[JsonConverter(typeof(JsonStringEnumConverter<VideoQuality>))]
public enum VideoQuality
{
    [JsonStringEnumMemberName("auto")] Auto,
    [JsonStringEnumMemberName("2160")] P2160,
    [JsonStringEnumMemberName("1440")] P1440,
    [JsonStringEnumMemberName("1080")] P1080,
    [JsonStringEnumMemberName("720")] P720,
    [JsonStringEnumMemberName("480")] P480,
    [JsonStringEnumMemberName("360")] P360,
    [JsonStringEnumMemberName("audio")] Audio,
}

public static class VideoQualities
{
    public static readonly VideoQuality[] All = Enum.GetValues<VideoQuality>();

    public static string Raw(this VideoQuality q) => q switch
    {
        VideoQuality.Auto => "auto", VideoQuality.Audio => "audio",
        _ => q.ToString()[1..],
    };

    public static VideoQuality? Parse(string? raw) => All.Cast<VideoQuality?>().FirstOrDefault(q => q!.Value.Raw() == raw);

    public static string Title(this VideoQuality q) => q switch
    {
        VideoQuality.Auto => L.T("Otomatik"),
        VideoQuality.P2160 => "2160p (4K)",
        VideoQuality.Audio => L.T("Sadece ses (MP3)"),
        _ => q.Raw() + "p",
    };

    public static int? MaxHeight(this VideoQuality q) => q is VideoQuality.Auto or VideoQuality.Audio ? null : int.Parse(q.Raw());
}

/// <summary>One download in the list. Changed on the UI thread only; raises PropertyChanged for the views.</summary>
public sealed class DownloadItem : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    public Guid Id { get; }
    public string Url { get; }
    public DownloadSource Source { get; }
    public string Folder { get; set; }

    string _fileName;
    /// <summary>May change while downloading (the server's real name); the category follows it.</summary>
    public string FileName
    {
        get => _fileName;
        set
        {
            if (_fileName == value) return;
            _fileName = value;
            if (Source != DownloadSource.Video) Category = DownloadCategories.ForFile(value);
            Raise();
        }
    }

    DownloadCategory _category;
    public DownloadCategory Category { get => _category; set => Set(ref _category, value); }

    long _total;
    public long TotalBytes { get => _total; set { if (Set(ref _total, value)) Raise(nameof(Progress)); } }

    long _done;
    public long DownloadedBytes { get => _done; set { if (Set(ref _done, value)) Raise(nameof(Progress)); } }

    long _speed;
    public long Speed { get => _speed; set => Set(ref _speed, value); }

    long? _limit;
    public long? SpeedLimit { get => _limit; set => Set(ref _limit, value); }

    DownloadStatus _status;
    public DownloadStatus Status { get => _status; set { if (Set(ref _status, value)) Raise(nameof(Progress)); } }

    string? _destination;
    public string? Destination { get => _destination; set => Set(ref _destination, value); }

    public string? Referrer { get; set; }
    /// <summary>Origin header for the stream's requests (the embedded player's site); see DownloadRequest.Origin.</summary>
    public string? Origin { get; set; }
    public string? UserAgent { get; set; }
    /// <summary>Never written to disk.</summary>
    public string? Cookies { get; set; }
    public string? PreferredName { get; set; }
    public DateTimeOffset? CompletedAt { get; set; }
    /// <summary>The exact height and audio track picked from an HLS master playlist (sent by the extension).</summary>
    public int? VideoHeight { get; set; }
    public AudioTrack? AudioTrack { get; set; }

    VideoQuality _quality = VideoQuality.Auto;
    public VideoQuality Quality
    {
        get => _quality;
        set
        {
            if (!Set(ref _quality, value)) return;
            if (Source == DownloadSource.Video) Category = value == VideoQuality.Audio ? DownloadCategory.Music : DownloadCategory.Video;
        }
    }

    public double Progress => Status.Kind == StatusKind.Completed ? 1 : TotalBytes <= 0 ? 0 : Math.Min((double)DownloadedBytes / TotalBytes, 1);
    public bool IsFailed => Status.Kind == StatusKind.Failed;
    public bool IsCompleted => Status.Kind == StatusKind.Completed;

    public double? RemainingSeconds => Speed > 0 && TotalBytes > DownloadedBytes ? (double)(TotalBytes - DownloadedBytes) / Speed : null;

    public DownloadItem(string url, string? fileName = null, string? folder = null, Guid? id = null,
        long totalBytes = 0, long downloadedBytes = 0, DownloadStatus? status = null, bool forceVideo = false)
    {
        Id = id ?? Guid.NewGuid();
        Url = url;
        Source = forceVideo ? DownloadSource.Video : DownloadSources.Detect(url);
        Folder = folder ?? Settings.DownloadFolder;
        _fileName = fileName ?? SuggestedName(url, Source);
        _category = Source == DownloadSource.Video ? DownloadCategory.Video : DownloadCategories.ForFile(_fileName);
        _total = totalBytes;
        _done = downloadedBytes;
        _status = status ?? DownloadStatus.Queued;
    }

    /// <summary>Engines' status update; unchanged values do not notify.</summary>
    public void SetStatus(DownloadStatus status, long speed = 0)
    {
        Status = status;
        Speed = speed;
    }

    /// <summary>The name taken from the address is cleaned: a magnet's "dn=../../x" or a percent-encoded "/" pointed
    /// outside the folder once combined with it ("Delete with file" and the completion checks build the path from it).</summary>
    public static string SuggestedName(string url, DownloadSource source)
    {
        var name = Store.DownloadStore.SanitizedFileName(RawName(url, source));
        return name.Length > 0 ? name : source == DownloadSource.Torrent ? "Torrent" : L.T("İndirme");
    }

    static string RawName(string url, DownloadSource source)
    {
        switch (source)
        {
            case DownloadSource.Torrent:
                var dn = QueryValue(url, "dn");
                if (!string.IsNullOrEmpty(dn)) return dn;
                return Uri.TryCreate(url, UriKind.Absolute, out var t) ? Path.GetFileName(Uri.UnescapeDataString(t.AbsolutePath)) is { Length: > 0 } n ? n : "Torrent" : "Torrent";
            case DownloadSource.Video:
                return L.F("%@ videosu", SiteName(url));
            default:
                if (!Uri.TryCreate(url, UriKind.Absolute, out var u)) return L.T("İndirme");
                var name = Path.GetFileName(u.AbsolutePath.TrimEnd('/'));
                if (string.IsNullOrEmpty(name) || u.AbsolutePath == "/") return L.T("İndirme");
                return Uri.UnescapeDataString(name);
        }
    }

    public static string? QueryValue(string url, string key)
    {
        var q = url.IndexOf('?');
        if (q < 0) return null;
        foreach (var part in url[(q + 1)..].Split('&'))
        {
            var eq = part.IndexOf('=');
            var k = eq < 0 ? part : part[..eq];
            if (k == key) return Uri.UnescapeDataString((eq < 0 ? "" : part[(eq + 1)..]).Replace('+', ' '));
        }
        return null;
    }

    static string SiteName(string url)
    {
        var host = (DownloadSources.Host(url) ?? "").Replace("www.", "");
        var names = new Dictionary<string, string>
        {
            ["youtube.com"] = "YouTube", ["youtu.be"] = "YouTube", ["m.youtube.com"] = "YouTube",
            ["vimeo.com"] = "Vimeo", ["dailymotion.com"] = "Dailymotion", ["twitch.tv"] = "Twitch",
            ["twitter.com"] = "X", ["x.com"] = "X", ["instagram.com"] = "Instagram",
            ["tiktok.com"] = "TikTok", ["facebook.com"] = "Facebook",
        };
        return names.TryGetValue(host, out var n) ? n : host.Length == 0 ? "Video" : host;
    }

    bool Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        Raise(name);
        return true;
    }

    void Raise([CallerMemberName] string? name = null) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
