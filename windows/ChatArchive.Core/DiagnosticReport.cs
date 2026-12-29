namespace ChatArchive.Core;

/// What the person can copy and send. It is built from codes, counts and versions only.
public static class DiagnosticReport
{
    public static string Text(ImportException error, string? iosVersion, ReadSummary? summary)
    {
        var lines = new List<string>
        {
            "Chat Archive error report",
            "Error: " + Name(error),
            "Windows: " + Environment.OSVersion.Version,
            "iOS: " + (iosVersion ?? "unknown"),
        };
        if (summary != null)
        {
            lines.Add($"Read: {summary.Read}, imported: {summary.Delivered}, poll votes: {summary.PollVotes}, "
                + $"status updates: {summary.StatusUpdates}, without chat: {summary.WithoutChat}, "
                + $"calls without chat: {summary.CallsWithoutChat}");
            lines.Add(string.Join(", ", Enum.GetValues<Extra>().Select(e => $"{e}: {summary.Found.GetValueOrDefault(e)}")));
            lines.AddRange(summary.UnknownTypes.OrderBy(t => t.Key).Select(t => $"Unknown type {t.Key}: {t.Value}"));
        }
        return string.Join(Environment.NewLine, lines);
    }

    static string Name(ImportException error) => error.Kind switch
    {
        ImportErrorKind.BackupUnfinished => "backup unfinished",
        ImportErrorKind.BackupEncrypted => "backup encrypted",
        ImportErrorKind.WrongPassword => "wrong backup password",
        ImportErrorKind.ChatsMissing => "chats missing",
        ImportErrorKind.WhatsAppNotFound => "WhatsApp not found",
        ImportErrorKind.UnfamiliarDatabase => "unfamiliar database, missing " + string.Join(", ", error.Missing),
        ImportErrorKind.NotEnoughSpace => $"not enough space, {error.NeededBytes} bytes needed",
        _ => $"unreadable, code {error.Code}",
    };
}
