using System.Text.Json;

namespace ChatArchive.Core;

/// One app's files in a backup, by their path on the phone. The keys stay in memory until the import ends.
public sealed class BackupFiles(Dictionary<string, BackupFiles.Entry> entries, BackupKeys? keys)
{
    /// `Record` holds the key when the backup is encrypted.
    public sealed record Entry(string Source, byte[] Record);

    internal Dictionary<string, Entry> Entries => entries;

    internal void Copy(string path, string destination)
    {
        var entry = entries[path];
        using var output = File.Create(destination);
        if (keys?.FileKey(entry.Record) is { } key) BackupKeys.Decrypt(entry.Source, key, output);
        else CopyPlain(entry.Source, output);
    }

    /// Not File.Copy, which would also copy a read-only mark.
    internal static void CopyPlain(string source, Stream output)
    {
        using var input = File.OpenRead(source);
        input.CopyTo(output);
    }

    /// Null when the backup does not have the file, or its key cannot be opened.
    internal MediaFile? Media(string path)
    {
        if (!entries.TryGetValue(path, out var entry)) return null;
        byte[]? key = null;
        if (keys != null)
        {
            try { key = keys.FileKey(entry.Record); }
            catch (ImportException) { return null; }
        }
        // Only the ending comes from the phone, and only when it is a plain one.
        var dot = path.LastIndexOf('.');
        var ending = dot > path.LastIndexOf('/') ? path[(dot + 1)..].ToLowerInvariant() : "";
        if (ending.Length > 10 || !ending.All(char.IsAsciiLetterOrDigit)) ending = "";
        var id = Path.GetFileName(entry.Source);
        var backup = Path.GetFileName(Path.GetDirectoryName(Path.GetDirectoryName(entry.Source)))!;
        return new MediaFile($"{backup}/{id[..2]}/{id}", ending, key == null ? null : Convert.ToBase64String(key));
    }
}

/// A photo or other file that stays in the iPhone backup. The archive only knows where it is and how to open it.
/// `Location` starts from the folder that holds all backups, `Key` opens this one file of an encrypted backup.
public sealed record MediaFile(string Location, string Ending, string? Key)
{
    /// Throws when the backup is gone, or was made again and the file changed.
    public byte[] Read(IEnumerable<string> roots)
    {
        var source = roots.Select(root => Path.Combine([root, .. Location.Split('/')])).FirstOrDefault(File.Exists)
            ?? throw new FileNotFoundException();
        if (Key == null) return File.ReadAllBytes(source);
        using var data = new MemoryStream();
        BackupKeys.Decrypt(source, Convert.FromBase64String(Key), data);
        return data.ToArray();
    }

    internal string ToJson() => JsonSerializer.Serialize(this);

    internal static MediaFile? FromJson(string? json)
    {
        try { return json == null ? null : JsonSerializer.Deserialize<MediaFile>(json); }
        catch (JsonException) { return null; }
    }
}
