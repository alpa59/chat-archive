namespace ChatArchive.Core;

public sealed record PreparedSource(WhatsAppVariant Variant, List<SourceChat> Chats, HashSet<string> AlreadyImported);

/// `WithoutChats` is installed on the phone, but its chats are not in the backup.
public sealed record PreparedImport(BackupInfo Backup, List<PreparedSource> Sources, List<WhatsAppVariant> WithoutChats);

public sealed record ImportResult(ImportCounts Counts, ReadSummary Summary);

/// Runs one import. The working copies exist from `Prepare` until `Run` ends, an error or `Discard`.
public sealed class ImportService(ArchiveStore store, string workFolder)
{
    List<ExtractedDatabases> databases = [];

    /// `password` is only used when the backup is encrypted, and not kept.
    public PreparedImport Prepare(BackupInfo backup, string? password)
    {
        Discard();
        try
        {
            var extraction = BackupExtractor.Extract(backup, workFolder, password);
            databases = extraction.Databases;
            var sources = databases.Select(files =>
            {
                using var reader = new WhatsAppReader(files.Chats, files.Contacts, files.Calls);
                return new PreparedSource(files.Variant, reader.Chats(), store.ImportedChats(backup.DeviceId, files.Variant));
            }).ToList();
            return new PreparedImport(backup, sources, extraction.WithoutChats);
        }
        catch
        {
            Discard();
            throw;
        }
    }

    /// `progress` gets the number of messages done and the total.
    public ImportResult Run(PreparedImport prepared, IReadOnlyDictionary<WhatsAppVariant, HashSet<string>> chosen,
        Action<int, int> progress)
    {
        try
        {
            var files = databases.ToDictionary(d => d.Variant);
            var sources = prepared.Sources
                .Select(s => new ImportSource(s.Variant,
                    s.Chats.Where(c => chosen.TryGetValue(s.Variant, out var jids) && jids.Contains(c.Jid)).ToList(),
                    files[s.Variant].Files))
                .Where(s => s.Chats.Count > 0).ToList();
            var total = sources.Sum(s => s.Chats.Sum(c => c.MessageCount));
            var done = 0;
            var (counts, summary) = store.ImportMessages(prepared.Backup, sources, (source, deliver) =>
            {
                progress(done, total);
                using var reader = new WhatsAppReader(files[source.Variant].Chats, files[source.Variant].Contacts, files[source.Variant].Calls);
                return reader.Messages(source.Chats.Select(c => c.Jid).ToHashSet(), message =>
                {
                    deliver(message);
                    if (++done % 1_000 == 0) progress(Math.Min(done, total), total); // Calls without a message are not in the total.
                });
            });
            return new ImportResult(counts, summary);
        }
        finally { Discard(); }
    }

    /// Removes working copies, also those of a run that crashed.
    public void Discard()
    {
        databases = [];
        try { if (Directory.Exists(workFolder)) Directory.Delete(workFolder, true); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { } // Tried again at the next start.
    }
}
