using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace ChatArchive.Core;

/// Reads the working copies of WhatsApp's databases. Their layout is undocumented, see the spec.
public sealed class WhatsAppReader : IDisposable
{
    static readonly (string Table, string[] Columns)[] Layout =
    [
        ("ZWACHATSESSION", ["Z_PK", "ZCONTACTJID", "ZPARTNERNAME", "ZGROUPINFO"]),
        ("ZWAMESSAGE", ["Z_PK", "ZCHATSESSION", "ZGROUPMEMBER", "ZISFROMME", "ZMESSAGEDATE", "ZTEXT", "ZMESSAGETYPE", "ZSTANZAID"]),
        ("ZWAGROUPMEMBER", ["Z_PK", "ZMEMBERJID"]),
        ("ZWAMEDIAITEM", ["ZMESSAGE", "ZTITLE", "ZMEDIALOCALPATH"]),
        ("ZWAPROFILEPUSHNAME", ["ZJID", "ZPUSHNAME"]),
    ];
    static readonly Dictionary<long, MessageKind> Kinds = new()
    {
        [0] = MessageKind.Text, [1] = MessageKind.Photo, [2] = MessageKind.Video, [3] = MessageKind.Voice,
        [4] = MessageKind.Contact, [5] = MessageKind.Location, [6] = MessageKind.GroupEvent, [7] = MessageKind.Link,
        [8] = MessageKind.Document, [10] = MessageKind.System, [11] = MessageKind.Gif, [14] = MessageKind.Deleted,
        [15] = MessageKind.Sticker, [19] = MessageKind.Text, [28] = MessageKind.System, [46] = MessageKind.Poll,
    };
    const long PollVote = 66;

    readonly SqliteFile database;
    readonly Dictionary<string, string> contactNames = [], chatNames = [], pushNames = [];
    /// The JID with the phone number, by hidden ID.
    readonly Dictionary<string, string> numberJids = [];
    readonly bool hasMetadata, hasMembers;

    public WhatsAppReader(string chats, string? contacts)
    {
        database = new SqliteFile(chats);
        try
        {
            using var contactFile = contacts == null ? null : new SqliteFile(contacts);
            var missing = Layout.SelectMany(t => Missing(t.Table, t.Columns, database)).ToList();
            if (contactFile != null) missing.AddRange(Missing("ZWAADDRESSBOOKCONTACT", ["ZWHATSAPPID", "ZFULLNAME"], contactFile));
            if (missing.Count > 0) throw new ImportException(ImportErrorKind.UnfamiliarDatabase) { Missing = missing };

            // Without these the chats can still be imported, only without replies or member lists.
            hasMetadata = database.Columns("ZWAMEDIAITEM").Contains("ZMETADATA");
            hasMembers = database.Columns("ZWAGROUPMEMBER").Contains("ZCHATSESSION");

            if (contactFile != null) ReadContacts(contactFile);
            ReadNames("SELECT ZCONTACTJID, ZPARTNERNAME FROM ZWACHATSESSION", chatNames);
            ReadNames("SELECT ZJID, ZPUSHNAME FROM ZWAPROFILEPUSHNAME", pushNames);
        }
        catch
        {
            database.Dispose();
            throw;
        }
    }

    public void Dispose() => database.Dispose();

    /// Latest first. Chats without messages are left out.
    public List<SourceChat> Chats()
    {
        var members = Members();
        var chats = new List<SourceChat>();
        database.Query("""
            SELECT s.ZCONTACTJID, max(s.ZGROUPINFO IS NOT NULL), count(*), max(m.ZMESSAGEDATE)
            FROM ZWACHATSESSION s JOIN ZWAMESSAGE m ON m.ZCHATSESSION = s.Z_PK
            WHERE s.ZCONTACTJID IS NOT NULL AND m.ZMESSAGETYPE IS NOT $1
            GROUP BY s.ZCONTACTJID ORDER BY max(m.ZMESSAGEDATE) DESC
            """, row =>
        {
            var jid = row.Text(0)!;
            if (IsStatus(jid)) return;
            var isGroup = row.Int(1) == 1;
            chats.Add(new SourceChat(jid, isGroup ? chatNames.GetValueOrDefault(jid, "Unnamed group") : NameOf(jid),
                isGroup, (int)(row.Int(2) ?? 0), row.Real(3)) { Members = members.GetValueOrDefault(jid, []) });
        }, PollVote);
        return chats;
    }

    /// By the group's JID.
    Dictionary<string, List<Member>> Members()
    {
        var members = new Dictionary<string, List<Member>>();
        if (!hasMembers) return members;
        var seen = new HashSet<(string, string)>();
        database.Query("""
            SELECT s.ZCONTACTJID, g.ZMEMBERJID
            FROM ZWAGROUPMEMBER g JOIN ZWACHATSESSION s ON s.Z_PK = g.ZCHATSESSION
            WHERE s.ZGROUPINFO IS NOT NULL ORDER BY g.Z_PK
            """, row =>
        {
            if (row.Text(0) is not { } group || NonEmpty(row.Text(1)) is not { } member) return;
            var jid = numberJids.GetValueOrDefault(member, member);
            if (!seen.Add((group, jid))) return;
            if (!members.TryGetValue(group, out var list)) members[group] = list = [];
            list.Add(new Member(jid, NameOf(member)));
        });
        return members;
    }

    /// Counts the rows of the chosen chats and those that belong to no chat or to status updates.
    public ReadSummary Messages(HashSet<string> chats, Action<SourceMessage> each)
    {
        var summary = new ReadSummary();
        var timesSeen = new Dictionary<string, int>();
        database.Query($"""
            SELECT s.ZCONTACTJID, s.ZGROUPINFO IS NOT NULL, g.ZMEMBERJID, m.ZISFROMME, m.ZMESSAGEDATE,
                m.ZTEXT, m.ZMESSAGETYPE, m.ZSTANZAID, i.title, i.path, i.metadata
            FROM ZWAMESSAGE m
            LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
            LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
            LEFT JOIN (
                SELECT ZMESSAGE, max(ZTITLE) AS title, max(ZMEDIALOCALPATH) AS path,
                    {(hasMetadata ? "max(ZMETADATA)" : "NULL")} AS metadata
                FROM ZWAMEDIAITEM GROUP BY ZMESSAGE) i
                ON i.ZMESSAGE = m.Z_PK
            ORDER BY m.Z_PK
            """, row =>
        {
            if (row.Text(0) is not { } chat)
            {
                summary.Read++;
                summary.WithoutChat++;
                return;
            }
            if (IsStatus(chat))
            {
                summary.Read++;
                summary.StatusUpdates++;
                return;
            }
            if (!chats.Contains(chat)) return;
            summary.Read++;

            var type = row.Int(6) ?? -1;
            if (type == PollVote)
            {
                summary.PollVotes++;
                return;
            }
            var kind = Kinds.GetValueOrDefault(type, MessageKind.Unsupported);
            if (kind == MessageKind.Unsupported) summary.UnknownTypes[type] = summary.UnknownTypes.GetValueOrDefault(type) + 1;

            var isFromMe = row.Int(3) == 1;
            var sender = isFromMe ? null : row.Int(1) == 1 ? row.Text(2) : chat;
            var text = NonEmpty(row.Text(5)) ?? NonEmpty(row.Text(8));
            var date = row.Real(4);

            var key = Key(NonEmpty(row.Text(7)), isFromMe, sender, date, type, text);
            var times = timesSeen[$"{chat} {key}"] = timesSeen.GetValueOrDefault($"{chat} {key}") + 1;
            if (times > 1) key += $" #{times}";

            var (replyTo, isForwarded) = Link(kind is MessageKind.Deleted or MessageKind.GroupEvent or MessageKind.System ? null : row.Blob(10));
            if (replyTo != null) summary.Replies++;
            if (isForwarded) summary.Forwarded++;

            each(new SourceMessage(key, chat, date ?? AppleTime.Unknown, isFromMe, SenderName(sender, isFromMe, kind), kind,
                Shown(text, kind), MediaPath(row.Text(9)), replyTo, isForwarded));
            summary.Delivered++;
        });
        return summary;
    }

    // Names

    void ReadNames(string sql, Dictionary<string, string> names) => database.Query(sql, row =>
    {
        if (row.Text(0) is { } jid && Name(row.Text(1)) is { } name) names[jid] = name;
    });

    void ReadContacts(SqliteFile contacts)
    {
        var hidden = contacts.Columns("ZWAADDRESSBOOKCONTACT").Contains("ZLID") ? "ZLID" : "NULL";
        contacts.Query($"SELECT ZWHATSAPPID, ZFULLNAME, {hidden} FROM ZWAADDRESSBOOKCONTACT", row =>
        {
            if (Name(row.Text(1)) is not { } name) return;
            if (NonEmpty(row.Text(0)) is { } id) contactNames[id.Contains('@') ? id : id + "@s.whatsapp.net"] = name;
            if (NonEmpty(row.Text(2)) is not { } lid) return;
            var hiddenId = lid.Contains('@') ? lid : lid + "@lid";
            contactNames[hiddenId] = name;
            if (NonEmpty(row.Text(0)) is { } number) numberJids[hiddenId] = number.Contains('@') ? number : number + "@s.whatsapp.net";
        });
    }

    string NameOf(string jid) => contactNames.GetValueOrDefault(jid) ?? chatNames.GetValueOrDefault(jid)
        ?? pushNames.GetValueOrDefault(jid) ?? PhoneNumber(jid) ?? "Unknown member";

    public static string? PhoneNumber(string jid)
    {
        const string ending = "@s.whatsapp.net";
        if (!jid.EndsWith(ending, StringComparison.Ordinal)) return null;
        var number = jid[..^ending.Length];
        return number.Length > 0 && number.All(char.IsAsciiDigit) ? "+" + number : null;
    }

    string? SenderName(string? sender, bool isFromMe, MessageKind kind)
    {
        if (isFromMe) return null;
        if (sender != null) return NameOf(sender);
        return kind is MessageKind.GroupEvent or MessageKind.System ? null : "Unknown member";
    }

    // Values

    static IEnumerable<string> Missing(string table, string[] columns, SqliteFile database)
    {
        var found = database.Columns(table);
        return columns.Where(c => !found.Contains(c)).Select(c => $"{table}.{c}").Order(StringComparer.Ordinal);
    }

    static bool IsStatus(string jid) => jid == "status@broadcast" || jid.EndsWith("@status", StringComparison.Ordinal);

    static string Key(string? stanza, bool isFromMe, string? sender, double? date, long type, string? text)
    {
        var origin = $"{(isFromMe ? "out" : "in")} {sender}";
        if (stanza != null) return $"{stanza} {origin}";
        var content = string.Create(CultureInfo.InvariantCulture, $"{date ?? 0:R} {origin} {type} {text}");
        return Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(content)));
    }

    static string? Shown(string? text, MessageKind kind) => kind switch
    {
        MessageKind.Deleted => null,
        MessageKind.GroupEvent or MessageKind.System => text == null || IsCode(text) ? null : text,
        _ => text,
    };

    /// Reads protobuf fields 5 (the ID of the message answered) and 17 (times forwarded), and skips the rest.
    /// Stops at anything it cannot follow.
    public static (string? ReplyTo, bool IsForwarded) Link(byte[]? metadata)
    {
        var rest = (metadata ?? []).AsSpan();
        string? replyTo = null;
        var isForwarded = false;
        while (Number(ref rest) is { } tag)
        {
            var length = 0ul;
            switch (tag & 7)
            {
                case 0:
                    if (Number(ref rest) is not { } value) return (replyTo, isForwarded);
                    if (tag >> 3 == 17) isForwarded = value > 0;
                    break;
                case 1: length = 8; break;
                case 2:
                    if (Number(ref rest) is not { } size) return (replyTo, isForwarded);
                    length = size;
                    break;
                case 5: length = 4; break;
                default: return (replyTo, isForwarded);
            }
            if (length > (ulong)rest.Length) break;
            if (tag >> 3 == 5 && (tag & 7) == 2)
            {
                try { replyTo = NonEmpty(StrictUtf8.GetString(rest[..(int)length])); }
                catch (DecoderFallbackException) { replyTo = null; }
            }
            rest = rest[(int)length..];
        }
        return (replyTo, isForwarded);
    }

    static readonly UTF8Encoding StrictUtf8 = new(false, throwOnInvalidBytes: true);

    static ulong? Number(ref Span<byte> rest)
    {
        ulong value = 0;
        for (var shift = 0; shift < 64 && rest.Length > 0; shift += 7)
        {
            var part = rest[0];
            rest = rest[1..];
            value |= (ulong)(part & 0x7F) << shift;
            if (part < 0x80) return value;
        }
        return null;
    }

    /// Stored relative to the folder Message, which the backup's paths include.
    static string? MediaPath(string? stored) => NonEmpty(stored) is not { } path ? null
        : path.StartsWith("Message/", StringComparison.Ordinal) ? path
        : "Message/" + (path[0] == '/' ? path[1..] : path);

    /// Group events hold IDs, JSON or words like "admin_add" where other messages hold text.
    static bool IsCode(string text) => text[0] is '{' or '['
        || text.Contains("@s.whatsapp.net") || text.Contains("@g.us") || text.Contains("@lid")
        || text.All(c => char.IsAsciiLetterLower(c) || c == '_' || char.IsNumber(c));

    /// WhatsApp puts invisible direction marks around some names.
    static string? Name(string? text)
    {
        if (text == null) return null;
        int start = 0, end = text.Length;
        static bool Skip(char c) => char.IsWhiteSpace(c) || c is '\u200E' or '\u200F';
        while (start < end && Skip(text[start])) start++;
        while (end > start && Skip(text[end - 1])) end--;
        return NonEmpty(text[start..end]);
    }

    static string? NonEmpty(string? text) => string.IsNullOrEmpty(text) ? null : text;
}
