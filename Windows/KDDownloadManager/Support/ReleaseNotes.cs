namespace KDDownloadManager;

public sealed partial class AppUpdater
{
    /// <summary>
    /// GitHub release notes for the Settings screen, line by line as (text, bold) runs, as on macOS
    /// (AppUpdateSettings.displayNotes): the install notes after "---" are dropped, "#" headings are bold, "- "/"* "
    /// items start with "•", **text** is bold. Shown as raw Markdown before (QA phase 7, KDDM-W-009).
    /// Empty when nothing is left.
    /// </summary>
    public static List<List<(string Text, bool Bold)>> DisplayNotes(string notes)
    {
        var separator = notes.IndexOf("\n---", StringComparison.Ordinal);
        var body = separator >= 0 ? notes[..separator] : notes;
        var lines = body.Replace("\r\n", "\n").Split('\n').Select(l => l.Trim()).ToList();
        while (lines.Count > 0 && lines[0].Length == 0) lines.RemoveAt(0);
        while (lines.Count > 0 && lines[^1].Length == 0) lines.RemoveAt(lines.Count - 1);
        return lines.Select(line =>
        {
            if (line.StartsWith('#')) return new List<(string, bool)> { (line.TrimStart('#').Trim(), true) };
            if (line.StartsWith("- ", StringComparison.Ordinal) || line.StartsWith("* ", StringComparison.Ordinal))
                return Inline("•  " + line[2..]);
            return Inline(line);
        }).ToList();
    }

    /// <summary>**bold** spans; an unpaired "**" stays as written.</summary>
    static List<(string Text, bool Bold)> Inline(string line)
    {
        var parts = line.Split("**");
        if (parts.Length % 2 == 0) return line.Length == 0 ? [] : [(line, false)];
        var runs = new List<(string, bool)>();
        for (var n = 0; n < parts.Length; n++)
            if (parts[n].Length > 0) runs.Add((parts[n], n % 2 == 1));
        return runs;
    }
}
