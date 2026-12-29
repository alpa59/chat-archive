using System.Text;
using ChatArchive.Core;

namespace ChatArchive.Tests;

public class BackupTests
{
    static readonly string Personal = WhatsAppVariant.Personal.Domain();
    static readonly string Business = WhatsAppVariant.Business.Domain();
    static byte[] Bytes(string text) => Encoding.UTF8.GetBytes(text);
    /// Longer than one read, and not a whole number of blocks.
    static readonly byte[] Long = Enumerable.Range(0, 3_000_001).Select(n => (byte)(n * 31)).ToArray();

    static Dictionary<string, string> Contents(string folder) =>
        Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories)
            .ToDictionary(p => p, p => Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(File.ReadAllBytes(p))));

    static void Extract(Action<string> fill, Action<Extraction>? check = null, bool encrypted = false,
        string? password = null, bool running = false, long freeSpace = long.MaxValue)
    {
        using var root = new TempFolder();
        var folder = Fixtures.Backup(root.At("Backup"), running: running);
        fill(folder);
        if (encrypted) Fixtures.Encrypt(folder);
        var before = Contents(folder);
        try
        {
            var result = BackupExtractor.Extract(Fixtures.Find(root.At("Backup")), root.At("Work"), password, _ => freeSpace);
            check?.Invoke(result);
        }
        finally { Assert.Equal(before, Contents(folder)); }
    }

    static ImportErrorKind Failure(Action action) => Assert.Throws<ImportException>(action).Kind;

    [Fact] public void FixtureUsesApplesFileId() =>
        Assert.Equal("7c7fba66680ef796b916b067077cc246adacf01d", Fixtures.FileId(Personal, "ChatStorage.sqlite"));

    [Fact] public void FinishedBackupIsRead()
    {
        using var root = new TempFolder();
        Fixtures.Backup(root.Path);
        var backup = Assert.Single(BackupLocator.Backups([root.Path, root.At("no such folder")]));
        Assert.Equal((Fixtures.Day1, "Test iPhone", "19.2", "PHONE-1", false),
            (backup.FinishedAt!.Value, backup.DeviceName, backup.IosVersion, backup.DeviceId, backup.IsEncrypted));
    }

    [Fact] public void NewestFirstUnfinishedLastDamagedSkipped()
    {
        using var root = new TempFolder();
        Fixtures.Backup(root.Path, "A");
        Fixtures.Backup(root.Path, "B", running: true);
        Fixtures.Backup(root.Path, "C", finished: Fixtures.Day1.AddDays(2));
        File.WriteAllText(Path.Combine(Fixtures.Backup(root.Path, "D"), "Info.plist"), "not a plist");
        File.Delete(Path.Combine(Fixtures.Backup(root.Path, "E", finished: Fixtures.Day1.AddDays(9)), "Status.plist"));
        Directory.CreateDirectory(root.At("Something else"));
        var found = BackupLocator.Backups([root.Path]);
        Assert.Equal(["C", "A"], found.Take(2).Select(b => b.DeviceId));
        Assert.Equal(["B", "E"], found.Skip(2).Select(b => b.DeviceId).Order());
        Assert.All(found.Skip(2), b => Assert.Null(b.FinishedAt));
    }

    [Fact] public void ChatsAndContactsAreCopied() => Extract(b =>
    {
        Fixtures.AddFile(Bytes("b"), Business, "ChatStorage.sqlite", b);
        Fixtures.AddFile(Bytes("p"), Personal, "ChatStorage.sqlite", b);
        Fixtures.AddFile(Bytes("contacts"), Personal, "ContactsV2.sqlite", b);
        Fixtures.AddFile(Bytes("wal"), Personal, "ChatStorage.sqlite-wal", b);
    }, result =>
    {
        Assert.Equal([WhatsAppVariant.Personal, WhatsAppVariant.Business], result.Databases.Select(d => d.Variant));
        Assert.Equal(["p", "b"], result.Databases.Select(d => File.ReadAllText(d.Chats)));
        Assert.Equal("contacts", File.ReadAllText(result.Databases[0].Contacts!));
        Assert.Equal("wal", File.ReadAllText(result.Databases[0].Chats + "-wal"));
        Assert.Null(result.Databases[1].Contacts);
        Assert.Empty(result.WithoutChats);
    });

    [Fact] public void VariantWithoutChatsIsReported() => Extract(b =>
    {
        Fixtures.AddFile(Bytes("p"), Personal, "ChatStorage.sqlite", b);
        Fixtures.AddFile(Bytes("x"), Business, "other.plist", b);
    }, result => Assert.Equal([WhatsAppVariant.Business], result.WithoutChats));

    static void AddLong(string backup)
    {
        Fixtures.AddFile(Long, Personal, "ChatStorage.sqlite", backup);
        Fixtures.AddFile(new byte[16], Personal, "ContactsV2.sqlite", backup);
    }

    [Fact] public void EncryptedBackupIsReadWithItsPassword() => Extract(AddLong, result =>
    {
        Assert.True(Long.AsSpan().SequenceEqual(File.ReadAllBytes(result.Databases[0].Chats)));
        Assert.Equal(new byte[16], File.ReadAllBytes(result.Databases[0].Contacts!));
    }, encrypted: true, password: Fixtures.Password);

    [Fact] public void ProblemsAreNamed()
    {
        Assert.Equal(ImportErrorKind.WrongPassword, Failure(() => Extract(AddLong, encrypted: true, password: "another")));
        Assert.Equal(ImportErrorKind.BackupEncrypted, Failure(() => Extract(AddLong, encrypted: true)));
        Assert.Equal(ImportErrorKind.BackupUnfinished, Failure(() => Extract(AddLong, running: true)));
        Assert.Equal(ImportErrorKind.NotEnoughSpace, Failure(() => Extract(AddLong, freeSpace: 10)));
        Assert.Equal(ImportErrorKind.ChatsMissing,
            Failure(() => Extract(b => Fixtures.AddFile([], Personal, "other.plist", b))));
        Assert.Equal(ImportErrorKind.WhatsAppNotFound,
            Failure(() => Extract(b => Fixtures.AddFile([], "HomeDomain", "other.plist", b))));
        // Finished, but without Manifest.db.
        Assert.Equal(ImportErrorKind.Unreadable, Failure(() => Extract(_ => { })));
    }

    [Fact] public void DamagedKeysAreUnreadable()
    {
        using var root = new TempFolder();
        Fixtures.Backup(root.At("Backup"), encrypted: true); // Says it is encrypted, but has no keys.
        var error = Assert.Throws<ImportException>(() =>
            BackupExtractor.Extract(Fixtures.Find(root.At("Backup")), root.At("Work"), "any"));
        Assert.Equal((ImportErrorKind.Unreadable, 11), (error.Kind, error.Code));
    }

    /// The example in RFC 3394, section 4.6.
    [Fact] public void KeyUnwrappingFollowsTheStandard()
    {
        var with = Convert.FromHexString("000102030405060708090A0B0C0D0E0F101112131415161718191A1B1C1D1E1F");
        var wrapped = Convert.FromHexString(
            "28C9F404C4B810F4CBCCB35CFB87F8263F5786E2D80ED326CBC7F0E71A99F43BFB988B9B7A02DD21");
        Assert.Equal("00112233445566778899AABBCCDDEEFF000102030405060708090A0B0C0D0E0F",
            Convert.ToHexString(BackupKeys.Unwrap(wrapped, with)!));
        wrapped[5] ^= 1;
        Assert.Null(BackupKeys.Unwrap(wrapped, with));
    }
}
