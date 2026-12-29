using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;
using ChatArchive.Core;
using Claunia.PropertyList;

namespace ChatArchive.Tests;

/// Invented backups in a temporary folder. Nothing here comes from a real phone.
sealed class TempFolder : IDisposable
{
    public string Path { get; } = Directory.CreateTempSubdirectory("ChatArchiveTests-").FullName;
    public string At(params string[] parts) => System.IO.Path.Combine([Path, .. parts]);
    public void Dispose() => Directory.Delete(Path, true);
}

static class Fixtures
{
    public const string Password = "invented password";
    /// The key for that password with the salts and rounds below, from Python's hashlib and not from the app's code.
    const string PasswordKey = "c218c8e63b7f3dcd8f1485533f658b8e6a6ae90c707ddab7362dafb38e783396";
    /// Written by Apple's NSKeyedArchiver, with the bytes 200...243 where the key goes.
    static readonly byte[] FileRecord = Convert.FromBase64String(
        "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGl" +
        "CwwTFx5VJG51bGzTDQ4PEBESXUVuY3J5cHRpb25LZXlfEA9Qcm90ZWN0aW9uQ2xhc3NWJGNsYXNzgAIQA4AE0hQPFRZXTlMuZGF0YU8QLMjJysvM" +
        "zc7P0NHS09TV1tfY2drb3N3e3+Dh4uPk5ebn6Onq6+zt7u/w8fLzgAPSGBkaG1okY2xhc3NuYW1lWCRjbGFzc2VzXU5TTXV0YWJsZURhdGGjGhwd" +
        "Vk5TRGF0YVhOU09iamVjdNEYH1ZNQkZpbGUACAARABoAJAApADIANwBJAEwAUQBTAFkAXwBmAHQAhgCNAI8AkQCTAJgAoADPANEA1gDhAOoA+AD8" +
        "AQMBDAEPAAAAAAAAAgEAAAAAAAAAIAAAAAAAAAAAAAAAAAAAARY=");

    public static BackupInfo Info(string id = "PHONE-1") =>
        new("/nowhere", id, "Test iPhone", "19.2", DateTimeOffset.UtcNow, false);

    /// `date` is in seconds since 2001.
    public static SourceMessage Message(string key, string? text, string chat = "a", double date = 0,
        bool fromMe = false, MessageKind kind = MessageKind.Text, string? replyTo = null, bool forwarded = false) =>
        new(key, chat, date, fromMe, fromMe ? null : "Pedro", kind, text, null, replyTo, forwarded);

    public static ImportCounts Import(ArchiveStore store, IEnumerable<SourceMessage> messages, BackupInfo? from = null,
        bool failing = false)
    {
        var all = messages.ToList();
        var chats = all.Select(m => m.ChatJid).Distinct().Order()
            .Select(jid => new SourceChat(jid, "Chat " + jid, false, 0, null)).ToList();
        return store.ImportMessages(from ?? Info(), [new ImportSource(WhatsAppVariant.Personal, chats, null)], (_, deliver) =>
        {
            foreach (var message in all) deliver(message);
            if (failing) throw ImportException.Unreadable(1);
            return new ReadSummary();
        }).Counts;
    }

    public static BackupInfo WhatsAppBackup(string root, Action<ChatDatabase>? personal,
        Action<ChatDatabase>? business = null, string id = "PHONE-1", string name = "Test iPhone")
    {
        var folder = Backup(root, id, name);
        foreach (var (variant, fill) in new[] { (WhatsAppVariant.Personal, personal), (WhatsAppVariant.Business, business) })
        {
            if (fill == null) continue;
            using var temporary = new TempFolder();
            using (var database = new ChatDatabase(temporary.At("ChatStorage.sqlite"))) fill(database);
            AddFile(File.ReadAllBytes(temporary.At("ChatStorage.sqlite")), variant.Domain(), "ChatStorage.sqlite", folder);
        }
        return Find(root, id);
    }

    public static BackupInfo Find(string root, string id = "PHONE-1") =>
        BackupLocator.Backups([root]).First(b => b.DeviceId == id);

    public static readonly DateTimeOffset Day1 = DateTimeOffset.FromUnixTimeSeconds(1_767_225_600);

    /// Info.plist is XML and Status.plist binary, as in a real backup.
    public static string Backup(string root, string id = "PHONE-1", string name = "Test iPhone",
        DateTimeOffset? finished = null, bool running = false, bool encrypted = false)
    {
        var folder = Path.Combine(root, id);
        Directory.CreateDirectory(folder);
        var info = new NSDictionary { { "Device Name", name }, { "Product Version", "19.2" }, { "Unique Identifier", id } };
        File.WriteAllText(Path.Combine(folder, "Info.plist"), info.ToXmlPropertyList());
        WritePlist(Path.Combine(folder, "Status.plist"), new NSDictionary
        {
            { "SnapshotState", running ? "uploading" : "finished" },
            { "Date", new NSDate((finished ?? Day1).UtcDateTime) },
        });
        WritePlist(Path.Combine(folder, "Manifest.plist"), new NSDictionary { { "IsEncrypted", encrypted } });
        return folder;
    }

    static void WritePlist(string path, NSDictionary values) =>
        File.WriteAllBytes(path, BinaryPropertyListWriter.WriteToArray(values));

    public static string FileId(string domain, string path) =>
        Convert.ToHexStringLower(SHA1.HashData(Encoding.UTF8.GetBytes($"{domain}-{path}")));

    public static void AddFile(byte[] data, string domain, string path, string backup)
    {
        var id = FileId(domain, path);
        Directory.CreateDirectory(Path.Combine(backup, id[..2]));
        File.WriteAllBytes(Path.Combine(backup, id[..2], id), data);
        using var manifest = new SqliteFile(Path.Combine(backup, "Manifest.db"));
        manifest.Execute("""
            CREATE TABLE IF NOT EXISTS Files (
                fileID TEXT PRIMARY KEY, domain TEXT, relativePath TEXT, flags INTEGER, file BLOB)
            """);
        manifest.Execute("INSERT INTO Files (fileID, domain, relativePath, flags) VALUES ($1, $2, $3, 1)", id, domain, path);
    }

    /// Turns a finished backup into an encrypted one, laid out as the spec describes.
    public static void Encrypt(string backup)
    {
        var classKeys = new Dictionary<uint, byte[]>
        {
            [3] = RandomNumberGenerator.GetBytes(32), [4] = RandomNumberGenerator.GetBytes(32),
        };
        byte[] Wrapped(byte[] key, uint id)
        {
            var prefix = new byte[4];
            BinaryPrimitives.WriteUInt32LittleEndian(prefix, id);
            return [.. prefix, .. Wrap(key, classKeys[id])];
        }
        var bag = new List<byte>();
        void Tag(string tag, byte[] value)
        {
            bag.AddRange(Encoding.ASCII.GetBytes(tag));
            bag.AddRange(Number((uint)value.Length));
            bag.AddRange(value);
        }
        Tag("VERS", Number(5)); Tag("TYPE", Number(1)); Tag("UUID", new byte[16]); Tag("WRAP", Number(0));
        Tag("SALT", Enumerable.Repeat((byte)2, 20).ToArray()); Tag("ITER", Number(100));
        Tag("DPIC", Number(1_000)); Tag("DPSL", Enumerable.Repeat((byte)1, 20).ToArray());
        foreach (var (id, key) in classKeys)
        {
            Tag("UUID", new byte[16]); Tag("CLAS", Number(id)); Tag("WRAP", Number(2)); Tag("KTYP", Number(0));
            Tag("WPKY", Wrap(key, Convert.FromHexString(PasswordKey)));
        }

        var manifestPath = Path.Combine(backup, "Manifest.db");
        using (var manifest = new SqliteFile(manifestPath))
        {
            var ids = new List<string>();
            manifest.Query("SELECT fileID FROM Files", row => ids.Add(row.Text(0)!));
            foreach (var id in ids)
            {
                var key = RandomNumberGenerator.GetBytes(32);
                var path = Path.Combine(backup, id[..2], id);
                File.WriteAllBytes(path, Aes(File.ReadAllBytes(path), key, PaddingMode.PKCS7));
                var record = FileRecord.ToArray();
                var place = record.AsSpan().IndexOf(Enumerable.Range(200, 44).Select(n => (byte)n).ToArray());
                Wrapped(key, 3).CopyTo(record, place);
                manifest.Execute("UPDATE Files SET file = $1 WHERE fileID = $2", record, id);
            }
        }
        var manifestKey = RandomNumberGenerator.GetBytes(32);
        File.WriteAllBytes(manifestPath, Aes(File.ReadAllBytes(manifestPath), manifestKey, PaddingMode.None));
        WritePlist(Path.Combine(backup, "Manifest.plist"), new NSDictionary
        {
            { "IsEncrypted", true }, { "BackupKeyBag", new NSData(bag.ToArray()) },
            { "ManifestKey", new NSData(Wrapped(manifestKey, 4)) },
        });
    }

    static byte[] Number(uint value)
    {
        var bytes = new byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(bytes, value);
        return bytes;
    }

    static byte[] Aes(byte[] data, byte[] key, PaddingMode padding)
    {
        using var aes = System.Security.Cryptography.Aes.Create();
        aes.Key = key;
        return aes.EncryptCbc(data, new byte[16], padding);
    }

    /// RFC 3394, wrapping. The app only unwraps.
    static byte[] Wrap(byte[] key, byte[] with)
    {
        using var aes = System.Security.Cryptography.Aes.Create();
        aes.Key = with;
        var a = Enumerable.Repeat((byte)0xA6, 8).ToArray();
        var r = key.ToArray();
        for (int j = 0, t = 1; j < 6; j++)
        for (var i = 0; i < r.Length; i += 8, t++)
        {
            var b = aes.EncryptEcb([.. a, .. r[i..(i + 8)]], PaddingMode.None);
            a = b[..8];
            a[7] ^= (byte)t;
            b[8..].CopyTo(r, i);
        }
        return [.. a, .. r];
    }
}

/// Writes an invented ChatStorage.sqlite with the tables the spec lists.
sealed class ChatDatabase : IDisposable
{
    static readonly (string Table, string[] Columns)[] Tables =
    [
        ("ZWACHATSESSION", ["Z_PK", "ZCONTACTJID", "ZPARTNERNAME", "ZGROUPINFO"]),
        ("ZWAMESSAGE", ["Z_PK", "ZCHATSESSION", "ZGROUPMEMBER", "ZISFROMME", "ZMESSAGEDATE", "ZTEXT", "ZMESSAGETYPE", "ZSTANZAID",
            "ZFROMJID", "ZSTARRED", "ZPUSHNAME", "ZMESSAGEINFO"]),
        ("ZWAMESSAGEINFO", ["Z_PK", "ZRECEIPTINFO"]),
        ("ZWAGROUPMEMBER", ["Z_PK", "ZMEMBERJID", "ZCHATSESSION"]),
        ("ZWAMEDIAITEM", ["ZMESSAGE", "ZTITLE", "ZMEDIALOCALPATH", "ZMETADATA", "ZVCARDNAME", "ZVCARDSTRING", "ZLATITUDE", "ZLONGITUDE"]),
        ("ZWAPROFILEPUSHNAME", ["ZJID", "ZPUSHNAME"]),
    ];

    public SqliteFile File { get; }

    /// `leavingOut` is "TABLE" or "TABLE.COLUMN".
    public ChatDatabase(string path, string? leavingOut = null)
    {
        File = new SqliteFile(path);
        foreach (var (table, columns) in Tables)
            if (table != leavingOut)
                File.Execute($"CREATE TABLE {table} ({string.Join(", ", columns.Where(c => $"{table}.{c}" != leavingOut))})");
    }

    public void Chat(long id, string? jid, string? name = null, bool isGroup = false) =>
        File.Execute("INSERT INTO ZWACHATSESSION VALUES ($1, $2, $3, $4)", id, jid, name, isGroup ? 1L : null);

    public void Member(long id, string jid, long? chat = null) =>
        File.Execute("INSERT INTO ZWAGROUPMEMBER VALUES ($1, $2, $3)", id, jid, chat);

    public void PushName(string jid, string name) =>
        File.Execute("INSERT INTO ZWAPROFILEPUSHNAME VALUES ($1, $2)", jid, name);

    /// `metadata` is in hexadecimal.
    public void Message(long id, long? chat, string? body = null, long type = 0, double? date = 0, bool fromMe = false,
        long? member = null, string? title = null, string? file = null, bool withoutId = false, string? metadata = null)
    {
        File.Execute("""
            INSERT INTO ZWAMESSAGE (Z_PK, ZCHATSESSION, ZGROUPMEMBER, ZISFROMME, ZMESSAGEDATE, ZTEXT, ZMESSAGETYPE, ZSTANZAID)
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
            """,
            id, chat, member, fromMe ? 1L : 0L, date, body, type, withoutId ? null : "ID" + id);
        if (title != null || file != null || metadata != null)
            File.Execute("INSERT INTO ZWAMEDIAITEM (ZMESSAGE, ZTITLE, ZMEDIALOCALPATH, ZMETADATA) VALUES ($1, $2, $3, $4)", id, title, file,
                metadata == null ? null : Convert.FromHexString(metadata));
    }

    /// `receipt` is in hexadecimal.
    public void Receipt(long message, string receipt)
    {
        File.Execute("INSERT INTO ZWAMESSAGEINFO VALUES ($1, $2)", 1_000 + message, Convert.FromHexString(receipt));
        File.Execute("UPDATE ZWAMESSAGE SET ZMESSAGEINFO = $1 WHERE Z_PK = $2", 1_000 + message, message);
    }

    public void Dispose() => File.Dispose();

    /// Writes an invented CallHistory.sqlite.
    public static void Calls(string path, params (string Jid, string? Stanza, double Date, long Outcome, double Seconds, bool IsVideo, bool IsIncoming, string? Group)[] calls)
    {
        using var file = new SqliteFile(path);
        file.Execute("CREATE TABLE ZWACDCALLEVENT (Z1CALLEVENTS, ZCALLIDSTRING, ZDATE, ZOUTCOME, ZDURATION, ZGROUPJIDSTRING, ZGROUPCALLCREATORUSERJIDSTRING)");
        file.Execute("CREATE TABLE ZWAAGGREGATECALLEVENT (Z_PK, ZVIDEO, ZINCOMING)");
        file.Execute("CREATE TABLE ZWACDCALLEVENTPARTICIPANT (Z1PARTICIPANTS, ZJIDSTRING)");
        foreach (var (c, n) in calls.Select((c, n) => (c, (long)n)))
        {
            file.Execute("INSERT INTO ZWACDCALLEVENT VALUES ($1, $2, $3, $4, $5, $6, $7)", n, c.Stanza, c.Date, c.Outcome, c.Seconds, c.Group, c.Jid);
            file.Execute("INSERT INTO ZWAAGGREGATECALLEVENT VALUES ($1, $2, $3)", n, c.IsVideo ? 1L : 0L, c.IsIncoming ? 1L : 0L);
            file.Execute("INSERT INTO ZWACDCALLEVENTPARTICIPANT VALUES ($1, $2)", n, c.Jid);
        }
    }

    public static void Contacts(string path, string id, string name, string? hiddenId = null, bool hasHiddenIds = true, bool wal = false)
    {
        using var file = new SqliteFile(path);
        file.Execute($"CREATE TABLE ZWAADDRESSBOOKCONTACT (ZWHATSAPPID, ZFULLNAME{(hasHiddenIds ? ", ZLID" : "")})");
        file.Execute("INSERT INTO ZWAADDRESSBOOKCONTACT (ZWHATSAPPID, ZFULLNAME) VALUES ($1, $2)", id, name);
        if (hiddenId != null) file.Execute("UPDATE ZWAADDRESSBOOKCONTACT SET ZLID = $1", hiddenId);
        if (wal) file.Execute("PRAGMA journal_mode = WAL");
    }
}

/// Protobuf in hexadecimal, for the columns WhatsApp packs.
static class Packed
{
    static string Varint(int value) => value < 128 ? $"{value:x2}" : $"{value & 127 | 128:x2}" + Varint(value >> 7);
    public static string Number(int field, int value) => Varint(field << 3) + Varint(value);
    public static string Text(int field, string text) => Message(field, Convert.ToHexString(Encoding.UTF8.GetBytes(text)));
    public static string Message(int field, params string[] parts)
    {
        var content = string.Concat(parts);
        return Varint(field << 3 | 2) + Varint(content.Length / 2) + content;
    }
}
