namespace KDDownloadManager;

/// <summary>
/// Gives a finished download the "came from the internet" mark browsers add (the Zone.Identifier stream, ZoneId=3).
/// Without it SmartScreen and Office's Protected View did not check a downloaded program or document: aria2/yt-dlp
/// write the file, not a browser. A folder (torrent) gets every file inside marked. The address is written as scheme +
/// host + path only (the query and user info can carry session keys). Ignored where streams are not supported (FAT32).
/// </summary>
public static class MarkOfTheWeb
{
    public static void Apply(string path, string? origin)
    {
        if (!OperatingSystem.IsWindows()) return;
        var files = Directory.Exists(path) ? Directory.EnumerateFiles(path, "*", SearchOption.AllDirectories) : [path];
        var text = "[ZoneTransfer]\r\nZoneId=3\r\n" + (CleanedOrigin(origin) is { } url ? $"HostUrl={url}\r\n" : "");
        foreach (var file in files)
        {
            try { File.WriteAllText(file + ":Zone.Identifier", text); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or NotSupportedException) { }
        }
    }

    public static string? CleanedOrigin(string? link)
    {
        if (!Uri.TryCreate(link, UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https" or "ftp")) return null;
        return new UriBuilder(uri) { UserName = "", Password = "", Query = "", Fragment = "" }.Uri.AbsoluteUri;
    }
}
