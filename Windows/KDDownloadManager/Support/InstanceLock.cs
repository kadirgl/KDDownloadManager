namespace KDDownloadManager;

/// <summary>
/// One copy of the app per data folder. <c>AppInstance</c> only finds a running copy of the same .exe: a copy in
/// another folder (the portable zip next to the installed app, the x64 package on an ARM PC) started next to it,
/// and both loaded the same list and downloaded the same files (QA phase 8, KDDM-W-013; Mac: KDDM-M-001).
/// The first copy keeps <c>instance.lock</c> in the data folder open, with its own path written in it; a later copy
/// that cannot open the file reads that path and hands its launch over to it.
/// </summary>
public sealed class InstanceLock : IDisposable
{
    public const string FileName = "instance.lock";
    readonly FileStream stream;

    InstanceLock(FileStream stream) => this.stream = stream;

    /// <summary>
    /// Takes the lock for <paramref name="folder"/>. Returns the lock, or null and the path of the copy that holds it
    /// (null when it cannot be read: the caller then runs as before).
    /// </summary>
    public static InstanceLock? Acquire(string folder, string executable, out string? holder)
    {
        holder = null;
        var path = Path.Combine(folder, FileName);
        try
        {
            var stream = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read);
            stream.SetLength(0);
            var bytes = System.Text.Encoding.UTF8.GetBytes(executable);
            stream.Write(bytes);
            stream.Flush();
            return new InstanceLock(stream);
        }
        catch (IOException)
        {
            try
            {
                using var reader = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                using var text = new StreamReader(reader, System.Text.Encoding.UTF8);
                holder = text.ReadToEnd().Trim() is { Length: > 0 } value ? value : null;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            return null;
        }
        catch (UnauthorizedAccessException) { return null; }
    }

    public void Dispose() => stream.Dispose();
}
