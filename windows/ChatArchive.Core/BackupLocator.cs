using Claunia.PropertyList;

namespace ChatArchive.Core;

/// `FinishedAt` is null while the backup is running or was interrupted.
public sealed record BackupInfo(string Folder, string DeviceId, string DeviceName, string IosVersion,
    DateTimeOffset? FinishedAt, bool IsEncrypted);

public static class BackupLocator
{
    /// Where Apple's programs for Windows keep their backups: Apple Devices, and iTunes from Apple's website.
    public static string[] DefaultRoots() =>
    [
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Apple", "MobileSync", "Backup"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Apple Computer", "MobileSync", "Backup"),
    ];

    /// Newest first, unfinished last. Folders that are missing or not readable backups are skipped.
    public static List<BackupInfo> Backups(IEnumerable<string> roots) => roots
        .Where(Directory.Exists).SelectMany(Directory.GetDirectories).Select(Backup).OfType<BackupInfo>()
        .OrderByDescending(b => b.FinishedAt ?? DateTimeOffset.MinValue).ToList();

    static BackupInfo? Backup(string folder)
    {
        if (Plist(folder, "Info.plist") is not { } info) return null;
        var status = Plist(folder, "Status.plist");
        var finished = Value(status, "SnapshotState") as string == "finished";
        return new BackupInfo(
            folder,
            Value(info, "Unique Identifier") as string ?? Path.GetFileName(folder),
            Value(info, "Device Name") as string ?? "iPhone",
            Value(info, "Product Version") as string ?? "",
            finished && Value(status, "Date") is DateTime date ? new DateTimeOffset(date.ToUniversalTime()) : null,
            Value(Plist(folder, "Manifest.plist"), "IsEncrypted") is true);
    }

    static object? Value(NSDictionary? values, string key) =>
        values != null && values.TryGetValue(key, out var value) ? value.ToObject() : null;

    internal static NSDictionary? Plist(string folder, string name)
    {
        try { return PropertyListParser.Parse(File.ReadAllBytes(Path.Combine(folder, name))) as NSDictionary; }
        catch (Exception) { return null; } // The parser has no common error type, and a damaged backup is skipped.
    }
}
