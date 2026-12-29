namespace ChatArchive.Core;

// Port of Sources/ArchiveCore. A fix in one belongs in the other.

public enum WhatsAppVariant { Personal, Business }

public static class WhatsAppVariants
{
    public static string Domain(this WhatsAppVariant variant) => variant == WhatsAppVariant.Personal
        ? "AppDomainGroup-group.net.whatsapp.WhatsApp.shared"
        : "AppDomainGroup-group.net.whatsapp.WhatsAppSMB.shared";
}

public enum ImportErrorKind
{
    BackupUnfinished, BackupEncrypted, WrongPassword, ChatsMissing, WhatsAppNotFound, UnfamiliarDatabase, NotEnoughSpace,
    Unreadable,
}

/// Carries codes, table and column names and sizes only, never anything from a chat or a path.
public sealed class ImportException(ImportErrorKind kind) : Exception(kind.ToString())
{
    public ImportErrorKind Kind { get; } = kind;
    public IReadOnlyList<string> Missing { get; init; } = [];
    public long NeededBytes { get; init; }
    public int Code { get; init; }

    public static ImportException Unreadable(int code) => new(ImportErrorKind.Unreadable) { Code = code };
    internal static ImportException Damaged => Unreadable(11); // SQLITE_CORRUPT
}

/// Dates are kept as Apple stores them, in seconds since 2001, so that nothing is lost in rounding.
public static class AppleTime
{
    static readonly DateTimeOffset Start = new(2001, 1, 1, 0, 0, 0, TimeSpan.Zero);
    public static readonly double Unknown = (DateTimeOffset.UnixEpoch - Start).TotalSeconds;

    public static double Seconds(DateTimeOffset date) => (date - Start).TotalSeconds;

    /// A nonsense date must not stop the app.
    public static DateTimeOffset Date(double seconds) =>
        seconds is > -6e10 and < 2.5e11 ? Start.AddSeconds(seconds) : DateTimeOffset.UnixEpoch;
}

public sealed record SourceChat(string Jid, string Name, bool IsGroup, int MessageCount, double? LastMessageAt)
{
    /// Empty when it is not a group.
    public IReadOnlyList<Member> Members { get; init; } = [];
}

/// `Jid` is the one with the phone number, when the contacts tell which number belongs to a hidden ID.
public sealed record Member(string Jid, string Name)
{
    /// Null for hidden IDs.
    public string? PhoneNumber => WhatsAppReader.PhoneNumber(Jid);
}

public enum MessageKind
{
    Text, Photo, Video, Voice, Contact, Location, GroupEvent, Link, Document, Gif, Deleted, Sticker, Poll, System, Unsupported,
    Call,
}

/// What was recognised in the messages. The result shows each with its count, because the owner's phone is the only real test.
public enum Extra { Replies, Forwarded, Reactions, Polls, Calls, Contacts, Places, Edited, Starred, Business }

/// `Key` is the same for the same message in every backup. `MediaPath` is the file's path on the phone.
/// `ReplyTo` is WhatsApp's ID of the message this one answers.
public sealed record SourceMessage(string Key, string ChatJid, double SentAt, bool IsFromMe, string? SenderName,
    MessageKind Kind, string? Text, string? MediaPath, string? ReplyTo = null, bool IsForwarded = false)
{
    public bool IsEdited { get; init; }
    public bool IsStarred { get; init; }
    /// Ready to show, "❤️ Pedro, 👍 You".
    public string? Reactions { get; init; }
}

/// `Read` is always the sum of `Delivered` and the three reasons for leaving a row out.
/// A call that only the phone's call list has counts as a row.
public sealed class ReadSummary
{
    public int Read, Delivered, PollVotes, StatusUpdates, WithoutChat;
    /// Calls with someone who has no chat on the phone.
    public int CallsWithoutChat;
    public Dictionary<Extra, int> Found { get; } = [];
    /// WhatsApp's type number and how many messages had it. These are delivered as Unsupported.
    public Dictionary<long, int> UnknownTypes { get; } = [];

    internal void Count(Extra extra, int by = 1) => Found[extra] = Found.GetValueOrDefault(extra) + by;

    internal void Add(ReadSummary other)
    {
        Read += other.Read;
        Delivered += other.Delivered;
        PollVotes += other.PollVotes;
        StatusUpdates += other.StatusUpdates;
        WithoutChat += other.WithoutChat;
        CallsWithoutChat += other.CallsWithoutChat;
        foreach (var (extra, count) in other.Found) Count(extra, count);
        foreach (var (type, count) in other.UnknownTypes) UnknownTypes[type] = UnknownTypes.GetValueOrDefault(type) + count;
    }
}

/// The chosen chats of one WhatsApp app on a phone.
public sealed record ImportSource(WhatsAppVariant Variant, IReadOnlyList<SourceChat> Chats, BackupFiles? Files);

public sealed record ArchivedPhone(long Id, string DeviceId, string Name, WhatsAppVariant Variant, double LastImport);

public sealed record ArchivedChat(long Id, long PhoneId, string Jid, string Name, bool IsGroup, int MessageCount,
    double? LastMessageAt)
{
    /// Null for groups and hidden IDs.
    public string? PhoneNumber => WhatsAppReader.PhoneNumber(Jid);
}

public sealed record ArchivedMessage(long Id, long ChatId, double SentAt, bool IsFromMe, string? SenderName,
    MessageKind Kind, string? Text, MediaFile? Media, string? ReplyTo = null, bool IsForwarded = false)
{
    public bool IsEdited { get; init; }
    public bool IsStarred { get; init; }
    public string? Reactions { get; init; }
}

/// A message with both ends of its replies. `Original` is null when it is not in the archive, `Answers` are oldest first.
public sealed record MessageLinks(ArchivedMessage? Original, IReadOnlyList<ArchivedMessage> Answers);

/// `FilesMissing` counts messages whose photo or other file is not in the backup.
public readonly record struct ImportCounts(int Added, int Updated, int Unchanged, int FilesMissing, int Members = 0);
