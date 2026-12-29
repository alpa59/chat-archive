namespace ChatArchive.Core;

public sealed record ExtractedDatabases(WhatsAppVariant Variant, string Chats, string? Contacts, string? Calls, BackupFiles Files);

/// `WithoutChats` is installed on the phone, but its chats are not in the backup.
public sealed record Extraction(List<ExtractedDatabases> Databases, List<WhatsAppVariant> WithoutChats);

/// Copies WhatsApp's databases out of a backup, decrypted when it is encrypted. The backup is only read, and SQLite only sees the copies.
public static class BackupExtractor
{
    public static Extraction Extract(BackupInfo backup, string workFolder, string? password = null,
        Func<string, long>? freeSpace = null)
    {
        if (backup.FinishedAt == null) throw new ImportException(ImportErrorKind.BackupUnfinished);
        if (backup.IsEncrypted && password == null) throw new ImportException(ImportErrorKind.BackupEncrypted);
        freeSpace ??= folder => new DriveInfo(Path.GetFullPath(folder)).AvailableFreeSpace;
        try { return Copy(backup, workFolder, password, freeSpace); }
        // File errors carry paths, so only a code goes on.
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { throw ImportException.Unreadable(10); }
    }

    static Extraction Copy(BackupInfo backup, string workFolder, string? password, Func<string, long> freeSpace)
    {
        var keys = backup.IsEncrypted ? new BackupKeys(backup.Folder, password!) : null;
        Directory.CreateDirectory(workFolder);
        var source = Path.Combine(backup.Folder, "Manifest.db");
        var copy = Path.Combine(workFolder, "Manifest.db");
        CheckSpace([source], workFolder, freeSpace);
        if (keys != null) keys.DecryptManifest(source, copy);
        else using (var output = File.Create(copy)) BackupFiles.CopyPlain(source, output);

        var databases = new List<ExtractedDatabases>();
        var withoutChats = new List<WhatsAppVariant>();
        var copies = new List<(BackupFiles Files, string Path, string To)>();
        using (var manifest = new SqliteFile(copy))
        {
            foreach (var variant in Enum.GetValues<WhatsAppVariant>())
            {
                var files = new BackupFiles(Entries(variant, manifest, backup.Folder), keys);
                if (files.Entries.Count == 0) continue;
                if (!files.Entries.ContainsKey("ChatStorage.sqlite"))
                {
                    withoutChats.Add(variant);
                    continue;
                }
                var folder = Path.Combine(workFolder, variant.ToString());
                Directory.CreateDirectory(folder);
                foreach (var name in new[] { "ChatStorage.sqlite", "ContactsV2.sqlite", "CallHistory.sqlite" })
                foreach (var suffix in new[] { "", "-wal", "-shm" })
                    if (files.Entries.ContainsKey(name + suffix))
                        copies.Add((files, name + suffix, Path.Combine(folder, name + suffix)));
                databases.Add(new ExtractedDatabases(variant, Path.Combine(folder, "ChatStorage.sqlite"),
                    files.Entries.ContainsKey("ContactsV2.sqlite") ? Path.Combine(folder, "ContactsV2.sqlite") : null,
                    files.Entries.ContainsKey("CallHistory.sqlite") ? Path.Combine(folder, "CallHistory.sqlite") : null, files));
            }
        }
        if (databases.Count == 0)
            throw new ImportException(withoutChats.Count == 0 ? ImportErrorKind.WhatsAppNotFound : ImportErrorKind.ChatsMissing);
        CheckSpace(copies.Select(c => c.Files.Entries[c.Path].Source), workFolder, freeSpace);
        foreach (var (files, path, to) in copies) files.Copy(path, to);
        return new Extraction(databases, withoutChats);
    }

    /// Where each of the app's files is in the backup, by its path on the phone.
    static Dictionary<string, BackupFiles.Entry> Entries(WhatsAppVariant variant, SqliteFile manifest, string backup)
    {
        var files = new Dictionary<string, BackupFiles.Entry>();
        manifest.Query("SELECT fileID, relativePath, file FROM Files WHERE domain = $1 AND flags = 1", row =>
        {
            // The ID becomes part of a path, so nothing but a hash is accepted.
            if (row.Text(0) is not { Length: 40 } id || !id.All(char.IsAsciiHexDigit) || row.Text(1) is not { } path)
                throw ImportException.Damaged;
            files[path] = new BackupFiles.Entry(Path.Combine(backup, id[..2], id), row.Blob(2) ?? []);
        }, variant.Domain());
        return files;
    }

    static void CheckSpace(IEnumerable<string> files, string workFolder, Func<string, long> freeSpace)
    {
        var needed = files.Sum(file => new FileInfo(file).Length);
        if (freeSpace(workFolder) < needed) throw new ImportException(ImportErrorKind.NotEnoughSpace) { NeededBytes = needed };
    }
}
