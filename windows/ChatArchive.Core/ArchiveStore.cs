using Microsoft.Data.Sqlite;

namespace ChatArchive.Core;

/// Written by a later version of the app.
public sealed class NewerArchiveException : Exception;

/// The imported history, in one folder on this PC. Safe to call from any thread, one call at a time gets in.
public sealed class ArchiveStore : IDisposable
{
    readonly SqliteFile database;
    readonly Lock gate = new();

    public ArchiveStore(string folder)
    {
        Directory.CreateDirectory(folder);
        database = new SqliteFile(Path.Combine(folder, "Archive.sqlite"));
        try { Prepare(); }
        catch
        {
            database.Dispose();
            throw;
        }
    }

    public void Dispose()
    {
        lock (gate) database.Dispose();
    }

    void Prepare()
    {
        long version = 0;
        database.Query("PRAGMA user_version", row => version = row.Int(0) ?? 0);
        // The numbers are those of the same layouts on the Mac.
        if (version is not (0 or 2 or 3 or 4)) throw new NewerArchiveException();
        database.Execute("PRAGMA journal_mode = WAL");
        database.Execute("PRAGMA secure_delete = ON");
        database.Execute("PRAGMA foreign_keys = ON");
        if (version == 4) return;
        database.Transaction(() =>
        {
            if (version == 0) CreateFirstTables();
            if (version < 3) AddLinksAndMembers();
            database.Execute("ALTER TABLE messages ADD COLUMN edited INTEGER NOT NULL DEFAULT 0");
            database.Execute("ALTER TABLE messages ADD COLUMN starred INTEGER NOT NULL DEFAULT 0");
            database.Execute("ALTER TABLE messages ADD COLUMN reactions TEXT");
            database.Execute("PRAGMA user_version = 4");
        });
    }

    void AddLinksAndMembers()
    {
        database.Execute("ALTER TABLE messages ADD COLUMN reply_to TEXT");
        database.Execute("ALTER TABLE messages ADD COLUMN forwarded INTEGER NOT NULL DEFAULT 0");
        database.Execute("CREATE INDEX messages_by_reply ON messages (chat_id, reply_to) WHERE reply_to IS NOT NULL");
        database.Execute("""
            CREATE TABLE members (
                chat_id INTEGER NOT NULL REFERENCES chats ON DELETE CASCADE, jid TEXT NOT NULL, name TEXT NOT NULL,
                PRIMARY KEY (chat_id, jid)) WITHOUT ROWID
            """);
    }

    /// The layout of version 2.
    void CreateFirstTables()
    {
        database.Execute("""
            CREATE TABLE phones (
                id INTEGER PRIMARY KEY, device_id TEXT NOT NULL, variant TEXT NOT NULL, name TEXT NOT NULL,
                last_import REAL NOT NULL, UNIQUE (device_id, variant))
            """);
        database.Execute("""
            CREATE TABLE chats (
                id INTEGER PRIMARY KEY, phone_id INTEGER NOT NULL REFERENCES phones ON DELETE CASCADE,
                jid TEXT NOT NULL, name TEXT NOT NULL, is_group INTEGER NOT NULL, UNIQUE (phone_id, jid))
            """);
        database.Execute("""
            CREATE TABLE messages (
                id INTEGER PRIMARY KEY, chat_id INTEGER NOT NULL REFERENCES chats ON DELETE CASCADE,
                key TEXT NOT NULL, sent_at REAL NOT NULL, is_from_me INTEGER NOT NULL, sender TEXT,
                kind TEXT NOT NULL, text TEXT, media TEXT, UNIQUE (chat_id, key))
            """);
        database.Execute("CREATE INDEX messages_by_date ON messages (chat_id, sent_at, id)");
        database.Execute("CREATE VIRTUAL TABLE message_text USING fts5(body, tokenize = 'unicode61 remove_diacritics 0')");
    }

    // Browse

    public List<ArchivedPhone> Phones()
    {
        lock (gate)
        {
            var phones = new List<ArchivedPhone>();
            database.Query("SELECT id, device_id, name, variant, last_import FROM phones ORDER BY name, id", row => phones.Add(
                new ArchivedPhone(row.GetInt64(0), row.GetString(1), row.GetString(2),
                    Enum.Parse<WhatsAppVariant>(row.GetString(3)), row.GetDouble(4))));
            return phones;
        }
    }

    /// Latest first. Null means every phone.
    public List<ArchivedChat> Chats(long? phone)
    {
        lock (gate)
        {
            var chats = new List<ArchivedChat>();
            database.Query("""
                SELECT c.id, c.phone_id, c.jid, c.name, c.is_group, count(m.id), max(m.sent_at)
                FROM chats c LEFT JOIN messages m ON m.chat_id = c.id
                WHERE $1 IS NULL OR c.phone_id = $1
                GROUP BY c.id ORDER BY max(m.sent_at) DESC, c.id
                """, row => chats.Add(new ArchivedChat(row.GetInt64(0), row.GetInt64(1), row.GetString(2), row.GetString(3),
                    row.GetInt64(4) == 1, (int)row.GetInt64(5), row.Real(6))), phone);
            return chats;
        }
    }

    public HashSet<string> ImportedChats(string deviceId, WhatsAppVariant variant)
    {
        lock (gate)
        {
            var jids = new HashSet<string>();
            database.Query("""
                SELECT c.jid FROM chats c JOIN phones p ON p.id = c.phone_id WHERE p.device_id = $1 AND p.variant = $2
                """, row => jids.Add(row.GetString(0)), deviceId, variant.ToString());
            return jids;
        }
    }

    /// Oldest first, with the message in the middle, or the end of the chat when it is null.
    public List<ArchivedMessage> Messages(long chat, long? around, int limit)
    {
        if (around is not { } message)
        {
            var last = Read("WHERE chat_id = $1 ORDER BY sent_at DESC, id DESC LIMIT $2", chat, limit);
            last.Reverse();
            return last;
        }
        return
        [
            .. MessagesBefore(chat, message, limit / 2),
            .. Read("""
                WHERE chat_id = $1 AND (sent_at, id) >= (SELECT sent_at, id FROM messages WHERE id = $2)
                ORDER BY sent_at, id LIMIT $3
                """, chat, message, limit - limit / 2),
        ];
    }

    public List<ArchivedMessage> MessagesBefore(long chat, long message, int limit)
    {
        var earlier = Read("""
            WHERE chat_id = $1 AND (sent_at, id) < (SELECT sent_at, id FROM messages WHERE id = $2)
            ORDER BY sent_at DESC, id DESC LIMIT $3
            """, chat, message, limit);
        earlier.Reverse();
        return earlier;
    }

    public List<ArchivedMessage> MessagesAfter(long chat, long message, int limit) => Read("""
        WHERE chat_id = $1 AND (sent_at, id) > (SELECT sent_at, id FROM messages WHERE id = $2)
        ORDER BY sent_at, id LIMIT $3
        """, chat, message, limit);

    /// A key starts with WhatsApp's ID and a space.
    /// The + keeps SQLite on messages_by_reply. By date it would go through the whole chat for each message.
    public MessageLinks Links(ArchivedMessage message) => new(
        message.ReplyTo is { } id
            ? Read("WHERE chat_id = $1 AND key >= $2 AND key < $3 ORDER BY key LIMIT 1", message.ChatId, id + " ", id + "!").FirstOrDefault()
            : null,
        Read("""
            WHERE chat_id = $1 AND reply_to = (SELECT substr(key, 1, instr(key, ' ') - 1) FROM messages WHERE id = $2)
            ORDER BY +sent_at, id
            """, message.ChatId, message.Id));

    /// By name, those with only a number last.
    public List<Member> Members(long chat)
    {
        lock (gate)
        {
            var members = new List<Member>();
            database.Query("SELECT jid, name FROM members WHERE chat_id = $1 ORDER BY name LIKE '+%', name COLLATE NOCASE, jid",
                row => members.Add(new Member(row.GetString(0), row.GetString(1))), chat);
            return members;
        }
    }

    /// `clause` is one of this class's own constants, never input.
    List<ArchivedMessage> Read(string clause, params object?[] values)
    {
        lock (gate)
        {
            var messages = new List<ArchivedMessage>();
            database.Query($"""
                SELECT id, chat_id, sent_at, is_from_me, sender, kind, text, media, reply_to, forwarded, edited, starred, reactions
                FROM messages {clause}
                """,
                row => messages.Add(new ArchivedMessage(row.GetInt64(0), row.GetInt64(1), row.GetDouble(2), row.GetInt64(3) == 1,
                    row.Text(4), Enum.Parse<MessageKind>(row.GetString(5)), row.Text(6), MediaFile.FromJson(row.Text(7)),
                    row.Text(8), row.GetInt64(9) == 1) { IsEdited = row.GetInt64(10) == 1, IsStarred = row.GetInt64(11) == 1, Reactions = row.Text(12) }), values);
            return messages;
        }
    }

    // Search

    const string FilterCondition = """
        ($1 IS NULL OR c.phone_id = $1) AND ($2 IS NULL OR m.chat_id = $2)
        AND ($3 IS NULL OR m.sent_at >= $3) AND ($4 IS NULL OR m.sent_at < $4)
        """;

    static object?[] Values(SearchFilter filter) =>
    [
        filter.PhoneId, filter.ChatId, filter.From is { } from ? AppleTime.Seconds(from) : null,
        filter.To is { } to ? AppleTime.Seconds(to) : null,
    ];

    /// One entry per chat, the one with the newest hit first.
    public List<ChatHits> Search(SearchQuery query, SearchFilter filter)
    {
        lock (gate)
        {
            var (table, condition, values) = query.Condition(5);
            var found = new List<(long Chat, int Count, long Latest)>();
            database.Query($"""
                SELECT m.chat_id, count(*), m.id, max(m.sent_at)
                FROM {table} CROSS JOIN messages m ON m.id = found.rowid JOIN chats c ON c.id = m.chat_id
                WHERE {condition} AND {FilterCondition}
                GROUP BY m.chat_id ORDER BY max(m.sent_at) DESC
                """, row => found.Add((row.GetInt64(0), (int)row.GetInt64(1), row.GetInt64(2))), [.. Values(filter), .. values]);
            if (found.Count == 0) return [];
            var chats = Chats(filter.PhoneId).ToDictionary(c => c.Id);
            return found.Select(f => new ChatHits(chats[f.Chat], f.Count, Read("WHERE id = $1", f.Latest)[0])).ToList();
        }
    }

    /// Newest first. `before` is the last hit of the page already shown.
    public List<ArchivedMessage> Hits(SearchQuery query, SearchFilter filter, long chat, long? before, int limit)
    {
        var (table, condition, values) = query.Condition(7);
        return Read($"""
            WHERE id IN (
                SELECT m.id FROM {table}
                CROSS JOIN messages m ON m.id = found.rowid JOIN chats c ON c.id = m.chat_id
                WHERE {condition} AND {FilterCondition})
            AND ($5 IS NULL OR (sent_at, id) < (SELECT sent_at, id FROM messages WHERE id = $5))
            ORDER BY sent_at DESC, id DESC LIMIT $6
            """, [.. Values(filter with { ChatId = chat }), before, limit, .. values]);
    }

    // Change

    /// All or nothing. `read` delivers a source's messages one by one; when it throws, the archive stays as it was.
    public (ImportCounts Counts, ReadSummary Summary) ImportMessages(BackupInfo backup, IReadOnlyList<ImportSource> sources,
        Func<ImportSource, Action<SourceMessage>, ReadSummary> read)
    {
        lock (gate)
        {
            var counts = new ImportCounts();
            var summary = new ReadSummary();
            database.Transaction(() =>
            {
                foreach (var source in sources)
                {
                    var chats = SaveChats(source, backup, ref counts);
                    summary.Add(read(source, message => Save(message, chats[message.ChatJid], source.Files, ref counts)));
                }
            });
            return (counts, summary);
        }
    }

    Dictionary<string, long> SaveChats(ImportSource source, BackupInfo backup, ref ImportCounts counts)
    {
        var phone = Id("""
            INSERT INTO phones (device_id, variant, name, last_import) VALUES ($1, $2, $3, $4)
            ON CONFLICT DO UPDATE SET name = excluded.name, last_import = excluded.last_import RETURNING id
            """, backup.DeviceId, source.Variant.ToString(), backup.DeviceName, AppleTime.Seconds(DateTimeOffset.UtcNow));
        var ids = new Dictionary<string, long>();
        foreach (var chat in source.Chats)
        {
            var id = ids[chat.Jid] = Id("""
                INSERT INTO chats (phone_id, jid, name, is_group) VALUES ($1, $2, $3, $4)
                ON CONFLICT DO UPDATE SET name = excluded.name, is_group = excluded.is_group RETURNING id
                """, phone, chat.Jid, chat.Name, chat.IsGroup ? 1L : 0L);
            if (chat.Members.Count == 0) continue;
            database.Execute("DELETE FROM members WHERE chat_id = $1", id);
            foreach (var member in chat.Members)
                database.Execute("INSERT INTO members (chat_id, jid, name) VALUES ($1, $2, $3)", id, member.Jid, member.Name);
            counts = counts with { Members = counts.Members + chat.Members.Count };
        }
        return ids;
    }

    void Save(SourceMessage message, long chat, BackupFiles? files, ref ImportCounts counts)
    {
        var existing = Read("WHERE chat_id = $1 AND key = $2", chat, message.Key).FirstOrDefault();
        var found = message.MediaPath == null ? null : files?.Media(message.MediaPath);
        if (found == null && message.Kind is MessageKind.Photo or MessageKind.Video or MessageKind.Voice or MessageKind.Document
            or MessageKind.Gif or MessageKind.Sticker) counts = counts with { FilesMissing = counts.FilesMissing + 1 };
        var media = message.Kind == MessageKind.Deleted ? null : found ?? existing?.Media;
        if (existing != null)
        {
            if (existing.SentAt == message.SentAt && existing.SenderName == message.SenderName && existing.Kind == message.Kind
                && existing.Text == message.Text && existing.Media == media
                && existing.ReplyTo == message.ReplyTo && existing.IsForwarded == message.IsForwarded
                && existing.IsEdited == message.IsEdited && existing.IsStarred == message.IsStarred && existing.Reactions == message.Reactions)
            {
                counts = counts with { Unchanged = counts.Unchanged + 1 };
                return;
            }
            database.Execute("DELETE FROM message_text WHERE rowid = $1", existing.Id);
            counts = counts with { Updated = counts.Updated + 1 };
        }
        else counts = counts with { Added = counts.Added + 1 };

        var id = Id("""
            INSERT INTO messages (chat_id, key, sent_at, is_from_me, sender, kind, text, media, reply_to, forwarded, edited,
                starred, reactions)
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
            ON CONFLICT DO UPDATE SET sent_at = excluded.sent_at, sender = excluded.sender, kind = excluded.kind,
                text = excluded.text, media = excluded.media, reply_to = excluded.reply_to,
                forwarded = excluded.forwarded, edited = excluded.edited, starred = excluded.starred,
                reactions = excluded.reactions RETURNING id
            """, chat, message.Key, message.SentAt, message.IsFromMe ? 1L : 0L, message.SenderName, message.Kind.ToString(),
            message.Text, media?.ToJson(), message.ReplyTo, message.IsForwarded ? 1L : 0L,
            message.IsEdited ? 1L : 0L, message.IsStarred ? 1L : 0L, message.Reactions);
        if (message.Text != null)
            database.Execute("INSERT INTO message_text (rowid, body) VALUES ($1, $2)", id, TextFolding.Fold(message.Text));
    }

    public void DeletePhone(long id)
    {
        lock (gate)
        {
            database.Transaction(() =>
            {
                database.Execute("""
                    DELETE FROM message_text WHERE rowid IN (
                        SELECT m.id FROM messages m JOIN chats c ON c.id = m.chat_id WHERE c.phone_id = $1)
                    """, id);
                database.Execute("DELETE FROM phones WHERE id = $1", id);
            });
            // Without these the deleted words stay readable in the index, in free pages and in the log.
            database.Execute("INSERT INTO message_text (message_text) VALUES ('rebuild')");
            database.Execute("VACUUM");
            database.Execute("PRAGMA wal_checkpoint(TRUNCATE)");
        }
    }

    long Id(string sql, params object?[] values)
    {
        long id = 0;
        database.Query(sql, row => id = row.GetInt64(0), values);
        return id;
    }
}
