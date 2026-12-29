using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Data.Sqlite;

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
        [59] = MessageKind.Call,
    };
    /// 19 is text from a business template.
    const long PollVote = 66, TemplateType = 19;
    /// The second is not a JID, so it cannot be a real chat.
    const string StatusChat = "status@broadcast", LostChat = "none";
    static readonly Dictionary<string, string> SpecialChats = new() { [StatusChat] = "Status updates", [LostChat] = "Messages without a chat" };

    readonly SqliteFile database;
    readonly Dictionary<string, string> contactNames = [], chatNames = [], pushNames = [];
    /// The JID with the phone number, by hidden ID.
    readonly Dictionary<string, string> numberJids = [];
    /// By ID. `otherCalls` have none.
    readonly Dictionary<string, Call> calls = [];
    readonly List<Call> otherCalls = [];
    readonly Dictionary<string, HashSet<string>> columns;

    public WhatsAppReader(string chats, string? contacts, string? callList = null)
    {
        database = new SqliteFile(chats);
        try
        {
            using var contactFile = contacts == null ? null : new SqliteFile(contacts);
            var missing = Layout.SelectMany(t => Missing(t.Table, t.Columns, database)).ToList();
            if (contactFile != null) missing.AddRange(Missing("ZWAADDRESSBOOKCONTACT", ["ZWHATSAPPID", "ZFULLNAME"], contactFile));
            if (missing.Count > 0) throw new ImportException(ImportErrorKind.UnfamiliarDatabase) { Missing = missing };

            columns = new[] { "ZWAMESSAGE", "ZWAMEDIAITEM", "ZWAGROUPMEMBER", "ZWAMESSAGEINFO" }.ToDictionary(t => t, database.Columns);

            if (contactFile != null) ReadContacts(contactFile);
            ReadNames("SELECT ZCONTACTJID, ZPARTNERNAME FROM ZWACHATSESSION", chatNames);
            ReadNames("SELECT ZJID, ZPUSHNAME FROM ZWAPROFILEPUSHNAME", pushNames);
            if (callList == null) return;
            try
            {
                using var file = new SqliteFile(callList);
                ReadCalls(file);
            }
            catch (ImportException)
            {
                calls.Clear();
                otherCalls.Clear();
            }
        }
        catch
        {
            database.Dispose();
            throw;
        }
    }

    public void Dispose() => database.Dispose();

    /// For the columns that are not in `Layout`. Without them the chats can still be imported, only with less in them.
    bool HasColumn(string table, string column) => columns[table].Contains(column);

    /// Latest first, then status updates and messages without a chat. Chats without messages are left out.
    public List<SourceChat> Chats()
    {
        var members = Members();
        var chats = new List<SourceChat>();
        var special = new Dictionary<string, SourceChat>();
        database.Query("""
            SELECT s.ZCONTACTJID, max(s.ZGROUPINFO IS NOT NULL), count(*), max(m.ZMESSAGEDATE)
            FROM ZWAMESSAGE m LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
            WHERE m.ZMESSAGETYPE IS NOT $1
            GROUP BY s.ZCONTACTJID ORDER BY max(m.ZMESSAGEDATE) DESC
            """, row =>
        {
            var jid = ChatId(row.Text(0));
            var count = (int)(row.Int(2) ?? 0);
            if (SpecialChats.TryGetValue(jid, out var name))
            {
                // The latest comes first, so its date stays.
                var earlier = special.GetValueOrDefault(jid);
                special[jid] = new SourceChat(jid, name, false, count + (earlier?.MessageCount ?? 0), earlier?.LastMessageAt ?? row.Real(3));
                return;
            }
            var isGroup = row.Int(1) == 1;
            chats.Add(new SourceChat(jid, isGroup ? chatNames.GetValueOrDefault(jid, "Unnamed group") : NameOf(jid),
                isGroup, count, row.Real(3)) { Members = members.GetValueOrDefault(jid, []) });
        }, PollVote);
        chats.AddRange(new[] { StatusChat, LostChat }.Where(special.ContainsKey).Select(jid => special[jid]));
        return chats;
    }

    /// By the group's JID.
    Dictionary<string, List<Member>> Members()
    {
        var members = new Dictionary<string, List<Member>>();
        if (!HasColumn("ZWAGROUPMEMBER", "ZCHATSESSION")) return members;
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

    /// Counts the rows of the chosen chats, and those of status updates and without a chat when these are not chosen.
    public ReadSummary Messages(HashSet<string> chats, Action<SourceMessage> each)
    {
        var summary = new ReadSummary();
        var timesSeen = new Dictionary<string, int>();
        HashSet<string> chatsSeen = [], callsSeen = [];
        string Item(string column) => HasColumn("ZWAMEDIAITEM", column) ? $"max({column})" : "NULL";
        string Message(string column) => HasColumn("ZWAMESSAGE", column) ? $"m.{column}" : "NULL";
        var hasReceipts = HasColumn("ZWAMESSAGE", "ZMESSAGEINFO") && HasColumn("ZWAMESSAGEINFO", "ZRECEIPTINFO");

        database.Query($"""
            SELECT s.ZCONTACTJID, s.ZGROUPINFO IS NOT NULL, g.ZMEMBERJID, m.ZISFROMME, m.ZMESSAGEDATE,
                m.ZTEXT, m.ZMESSAGETYPE, m.ZSTANZAID, i.title, i.path, i.metadata,
                {Message("ZFROMJID")}, {Message("ZSTARRED")}, {Message("ZPUSHNAME")},
                {(hasReceipts ? "r.ZRECEIPTINFO" : "NULL")}, i.names, i.cards, i.latitude, i.longitude
            FROM ZWAMESSAGE m
            LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
            LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
            {(hasReceipts ? "LEFT JOIN ZWAMESSAGEINFO r ON r.Z_PK = m.ZMESSAGEINFO" : "")}
            LEFT JOIN (
                SELECT ZMESSAGE, max(ZTITLE) AS title, max(ZMEDIALOCALPATH) AS path, {Item("ZMETADATA")} AS metadata,
                    {Item("ZVCARDNAME")} AS names, {Item("ZVCARDSTRING")} AS cards,
                    {Item("ZLATITUDE")} AS latitude, {Item("ZLONGITUDE")} AS longitude
                FROM ZWAMEDIAITEM GROUP BY ZMESSAGE) i
                ON i.ZMESSAGE = m.Z_PK
            ORDER BY m.Z_PK
            """, row =>
        {
            var chat = ChatId(row.Text(0));
            chatsSeen.Add(chat);
            var stanza = NonEmpty(row.Text(7));
            var call = stanza == null ? null : calls.GetValueOrDefault(stanza);
            if (call != null) callsSeen.Add(stanza!);
            if (!chats.Contains(chat))
            {
                if (!SpecialChats.ContainsKey(chat)) return;
                summary.Read++;
                if (chat == StatusChat) summary.StatusUpdates++; else summary.WithoutChat++;
                return;
            }
            summary.Read++;

            var type = row.Int(6) ?? -1;
            if (type == PollVote)
            {
                summary.PollVotes++;
                return;
            }
            var kind = call != null ? MessageKind.Call : Kinds.GetValueOrDefault(type, MessageKind.Unsupported);
            if (kind == MessageKind.Unsupported) summary.UnknownTypes[type] = summary.UnknownTypes.GetValueOrDefault(type) + 1;

            var isFromMe = row.Int(3) == 1;
            var sender = isFromMe ? null
                : SpecialChats.ContainsKey(chat) ? row.Text(2) ?? Person(row.Text(11)) ?? Person(row.Text(0))
                : row.Int(1) == 1 ? row.Text(2) : chat;
            var text = NonEmpty(row.Text(5)) ?? NonEmpty(row.Text(8));
            var date = row.Real(4);

            var key = Key(stanza, isFromMe, sender, date, type, text);
            var times = timesSeen[$"{chat} {key}"] = timesSeen.GetValueOrDefault($"{chat} {key}") + 1;
            if (times > 1) key += $" #{times}";

            if (kind == MessageKind.Call) summary.Count(Extra.Calls);
            var message = new SourceMessage(key, chat, date ?? AppleTime.Unknown, isFromMe, SenderName(sender, isFromMe, kind), kind,
                call?.Words(isFromMe) ?? Shown(text, kind, type, row, summary), MediaPath(row.Text(9)));
            each(kind is MessageKind.Deleted or MessageKind.GroupEvent or MessageKind.System ? message : Marked(message, row, summary));
            summary.Delivered++;
        });

        foreach (var call in otherCalls.Concat(calls.Where(c => !callsSeen.Contains(c.Key)).Select(c => c.Value).OrderBy(c => c.Date)))
        {
            if (call.Places.FirstOrDefault(chatsSeen.Contains) is not { } chat)
            {
                summary.CallsWithoutChat++;
                continue;
            }
            if (!chats.Contains(chat)) continue;
            var sender = call.IsFromMe ? null : chat.EndsWith("@g.us", StringComparison.Ordinal) ? call.Creator : chat;
            var words = call.Words(call.IsFromMe);
            each(new SourceMessage(Key(call.Id, call.IsFromMe, "call", call.Date, -1, words), chat, call.Date, call.IsFromMe,
                SenderName(sender, call.IsFromMe, MessageKind.Call), MessageKind.Call, words, null));
            summary.Read++;
            summary.Delivered++;
            summary.Count(Extra.Calls);
        }
        return summary;
    }

    /// Adds replies, reactions and the like.
    SourceMessage Marked(SourceMessage message, SqliteDataReader row, ReadSummary summary)
    {
        var (replyTo, isForwarded) = WhatsAppFormats.Link(row.Blob(10));
        message = message with
        {
            ReplyTo = replyTo, IsForwarded = isForwarded, IsStarred = row.Int(12) == 1,
            IsEdited = message.Kind == MessageKind.Text && WhatsAppFormats.IsEdited(row.Text(13)),
            Reactions = WhatsAppFormats.Reactions(new Protobuf(row.Blob(14)), NameOf),
        };
        if (replyTo != null) summary.Count(Extra.Replies);
        if (isForwarded) summary.Count(Extra.Forwarded);
        if (message.IsStarred) summary.Count(Extra.Starred);
        if (message.IsEdited) summary.Count(Extra.Edited);
        if (message.Reactions != null) summary.Count(Extra.Reactions);
        return message;
    }

    /// The text to show and search, put together where WhatsApp keeps it in other columns.
    string? Shown(string? text, MessageKind kind, long type, SqliteDataReader row, ReadSummary summary)
    {
        if (kind == MessageKind.Deleted) return null;
        if (kind is MessageKind.GroupEvent or MessageKind.System) return text == null || IsCode(text) ? null : text;
        // The phone's call list no longer has it.
        if (kind == MessageKind.Call) return text ?? "Call";
        if (kind == MessageKind.Unsupported) return text == null ? $"Type {type}" : $"Type {type}: {text}";
        var (extra, built) = kind switch
        {
            MessageKind.Poll => (Extra.Polls, WhatsAppFormats.Poll(new Protobuf(row.Blob(14)), NameOf)),
            MessageKind.Contact => (Extra.Contacts, WhatsAppFormats.Contacts(row.Text(15), row.Text(16))),
            MessageKind.Location => (Extra.Places, Place(text, NonEmpty(row.Text(15)), row.Real(17), row.Real(18))),
            MessageKind.Text when type == TemplateType && text == null => (Extra.Business, WhatsAppFormats.Template(row.Blob(10))),
            _ => default,
        };
        if (built == null) return text;
        summary.Count(extra);
        return built;
    }

    static string? Place(string? text, string? name, double? latitude, double? longitude) =>
        latitude is not { } north || longitude is not { } east || (north == 0 && east == 0) ? null
        : string.Join("\n", new[] { text, name == text ? null : name, string.Create(CultureInfo.InvariantCulture, $"{north:F5}, {east:F5}") }.OfType<string>());

    // Calls

    /// `Places` are the chats it can belong to, best first.
    sealed record Call(string? Id, double Date, long? Outcome, double Seconds, bool? IsVideo, bool IsFromMe, string? Creator, string[] Places)
    {
        public string Words(bool isFromMe) => WhatsAppFormats.Call(IsVideo, isFromMe, Outcome, Seconds);
    }

    /// The phone's call list. It is extra, so a layout the app does not know only leaves the calls out.
    void ReadCalls(SqliteFile file)
    {
        HashSet<string> events = file.Columns("ZWACDCALLEVENT"), groups = file.Columns("ZWAAGGREGATECALLEVENT"), people = file.Columns("ZWACDCALLEVENTPARTICIPANT");
        if (!events.IsSupersetOf(["ZDATE", "Z1CALLEVENTS"]) || !groups.Contains("Z_PK") || !people.IsSupersetOf(["Z1PARTICIPANTS", "ZJIDSTRING"])) return;
        string E(string column) => events.Contains(column) ? "e." + column : "NULL";
        string A(string column) => groups.Contains(column) ? "a." + column : "NULL";
        var hiddenIds = numberJids.GroupBy(n => n.Value).ToDictionary(g => g.Key, g => g.First().Key);
        file.Query($"""
            SELECT {E("ZCALLIDSTRING")}, e.ZDATE, {E("ZOUTCOME")}, {E("ZDURATION")}, {A("ZVIDEO")}, {A("ZINCOMING")},
                {E("ZGROUPCALLCREATORUSERJIDSTRING")}, {E("ZGROUPJIDSTRING")}, p.jid
            FROM ZWACDCALLEVENT e
            LEFT JOIN ZWAAGGREGATECALLEVENT a ON a.Z_PK = e.Z1CALLEVENTS
            LEFT JOIN (
                SELECT Z1PARTICIPANTS, min(ZJIDSTRING) AS jid FROM ZWACDCALLEVENTPARTICIPANT
                GROUP BY Z1PARTICIPANTS HAVING count(DISTINCT ZJIDSTRING) = 1) p ON p.Z1PARTICIPANTS = e.Z1CALLEVENTS
            WHERE e.ZDATE IS NOT NULL ORDER BY e.ZDATE
            """, row =>
        {
            var place = NonEmpty(row.Text(7)) ?? NonEmpty(row.Text(8));
            string?[] places = place == null ? [] : [place, numberJids.GetValueOrDefault(place), hiddenIds.GetValueOrDefault(place)];
            var call = new Call(NonEmpty(row.Text(0)), row.GetDouble(1), row.Int(2), row.Real(3) ?? 0,
                row.Int(4) is { } video ? video == 1 : null, row.Int(5) == 0, NonEmpty(row.Text(6)), [.. places.OfType<string>()]);
            if (call.Id != null) calls[call.Id] = call; else otherCalls.Add(call);
        });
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
        return kind is MessageKind.GroupEvent or MessageKind.System or MessageKind.Call ? null : "Unknown member";
    }

    // Values

    static IEnumerable<string> Missing(string table, string[] columns, SqliteFile database)
    {
        var found = database.Columns(table);
        return columns.Where(c => !found.Contains(c)).Select(c => $"{table}.{c}").Order(StringComparer.Ordinal);
    }

    /// Status updates are one chat, and so are messages without a chat.
    static string ChatId(string? jid) => jid == null ? LostChat : jid.EndsWith("@status", StringComparison.Ordinal) ? StatusChat : jid;

    /// Null for groups and the like.
    static string? Person(string? jid) => jid == null ? null
        : jid.EndsWith("@status", StringComparison.Ordinal) ? jid.Replace("@status", "@s.whatsapp.net")
        : jid.EndsWith("@s.whatsapp.net", StringComparison.Ordinal) || jid.EndsWith("@lid", StringComparison.Ordinal) ? jid : null;

    static string Key(string? stanza, bool isFromMe, string? sender, double? date, long type, string? text)
    {
        var origin = $"{(isFromMe ? "out" : "in")} {sender}";
        if (stanza != null) return $"{stanza} {origin}";
        var content = string.Create(CultureInfo.InvariantCulture, $"{date ?? 0:R} {origin} {type} {text}");
        return Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(content)));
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
