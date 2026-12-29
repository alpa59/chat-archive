using System.Text;
using ChatArchive.Core;

namespace ChatArchive.Tests;

public sealed class ImportTests : IDisposable
{
    const string Pedro = "4512345678@s.whatsapp.net", Maria = "351911111111@s.whatsapp.net";
    static readonly byte[] Photo = Enumerable.Range(0, 50_000).Select(n => (byte)(n * 7)).ToArray();

    readonly TempFolder root = new();
    readonly ArchiveStore store;
    readonly ImportService service;
    string Backups => root.At("Backup");

    public ImportTests()
    {
        store = new ArchiveStore(root.At("Archive"));
        service = new ImportService(store, root.At("Work"));
    }
    public void Dispose() { store.Dispose(); root.Dispose(); }

    static void Conversation(ChatDatabase d)
    {
        d.Chat(1, Pedro, "Pedro Almeida");
        d.Chat(2, Maria, "Maria");
        d.Message(1, 1, "Can we get 2 tickets to the lighthouse in April", date: 10);
        d.Message(2, 1, "Yes, I will book tomorrow", date: 20, fromMe: true);
        d.Message(3, 2, "zanzibar", date: 30);
        d.Message(4, 1, type: 66, date: 40);
    }

    static Dictionary<WhatsAppVariant, HashSet<string>> Choose(params string[] jids) =>
        new() { [WhatsAppVariant.Personal] = [.. jids], [WhatsAppVariant.Business] = [.. jids] };

    int Count(string text) => store.Search(SearchQuery.Parse(text)!, new SearchFilter()).Sum(h => h.Count);

    [Theory] [InlineData(false)] [InlineData(true)]
    public void EndToEnd(bool encrypted)
    {
        var backup = Fixtures.WhatsAppBackup(Backups, Conversation, Conversation);
        if (encrypted)
        {
            Fixtures.Encrypt(backup.Folder);
            backup = Fixtures.Find(Backups);
            Assert.Equal(ImportErrorKind.WrongPassword,
                Assert.Throws<ImportException>(() => service.Prepare(backup, "another")).Kind);
            Assert.False(Directory.Exists(root.At("Work")));
        }
        var prepared = service.Prepare(backup, Fixtures.Password);
        Assert.Equal(["Maria", "Pedro Almeida"], prepared.Sources[0].Chats.Select(c => c.Name));
        Assert.Empty(prepared.Sources[0].AlreadyImported);
        var progress = new List<(int, int)>();
        var result = service.Run(prepared, Choose(Pedro), (done, total) => progress.Add((done, total)));
        Assert.Equal((new ImportCounts(4, 0, 0, 0), 6, 2), (result.Counts, result.Summary.Read, result.Summary.PollVotes));
        Assert.Equal([(0, 4), (2, 4)], progress);
        Assert.Equal((2, 0), (Count("lighthouse"), Count("zanzibar")));
        Assert.False(Directory.Exists(root.At("Work")));

        prepared = service.Prepare(backup, Fixtures.Password);
        Assert.Equal([Pedro], prepared.Sources[0].AlreadyImported);
        Assert.Equal(new ImportCounts(0, 0, 4, 0), service.Run(prepared, Choose(Pedro), (_, _) => { }).Counts);
    }

    /// WhatsApp's databases are in WAL mode, and a backup can hold them without their -wal and -shm files.
    [Fact] public void WalDatabasesWithoutTheirSideFilesAreRead()
    {
        var backup = Fixtures.WhatsAppBackup(Backups, d => { Conversation(d); d.File.Execute("PRAGMA journal_mode = WAL"); });
        ChatDatabase.Contacts(root.At("ContactsV2.sqlite"), Pedro, "Pedro from contacts", wal: true);
        Fixtures.AddFile(File.ReadAllBytes(root.At("ContactsV2.sqlite")), WhatsAppVariant.Personal.Domain(),
            "ContactsV2.sqlite", backup.Folder);
        using (var manifest = new SqliteFile(Path.Combine(backup.Folder, "Manifest.db"))) manifest.Execute("PRAGMA journal_mode = WAL");
        Assert.Equal(["Maria", "Pedro from contacts"], service.Prepare(backup, null).Sources[0].Chats.Select(c => c.Name));
    }

    [Fact] public void WorkFolderIsEmptyAfterFailure()
    {
        var backup = Fixtures.WhatsAppBackup(Backups, d => d.File.Execute("DROP TABLE ZWAMEDIAITEM"));
        Assert.Equal(ImportErrorKind.UnfamiliarDatabase, Assert.Throws<ImportException>(() => service.Prepare(backup, null)).Kind);
        Assert.False(Directory.Exists(root.At("Work")));
    }

    static void OnePhoto(ChatDatabase d)
    {
        d.Chat(1, Pedro);
        d.Message(1, 1, type: 1, title: "Label", file: "Media/p/a.JPG");
        d.Message(2, 1, type: 3, date: 2, file: "Media/p/gone.opus");
    }

    ImportCounts RunWithPhoto(bool encrypted, bool withFile = true)
    {
        if (Directory.Exists(Backups)) Directory.Delete(Backups, true);
        var backup = Fixtures.WhatsAppBackup(Backups, OnePhoto);
        if (withFile) Fixtures.AddFile(Photo, WhatsAppVariant.Personal.Domain(), "Message/Media/p/a.JPG", backup.Folder);
        if (encrypted) Fixtures.Encrypt(backup.Folder);
        return service.Run(service.Prepare(Fixtures.Find(Backups), Fixtures.Password), Choose(Pedro), (_, _) => { }).Counts;
    }

    [Theory] [InlineData(false)] [InlineData(true)]
    public void PhotosAreShownFromTheBackup(bool encrypted)
    {
        Assert.Equal(new ImportCounts(2, 0, 0, 2), RunWithPhoto(encrypted, withFile: false));
        Assert.Equal(new ImportCounts(0, 1, 1, 1), RunWithPhoto(encrypted));
        if (!encrypted) Assert.Equal(new ImportCounts(0, 0, 2, 1), RunWithPhoto(encrypted));
        var messages = store.Messages(store.Chats(null)[0].Id, null, 10);
        Assert.Equal("jpg", messages[0].Media!.Ending);
        Assert.Equal(Photo, messages[0].Media!.Read([root.At("no such folder"), Backups]));
        Assert.Null(messages[1].Media);

        store.Dispose();
        foreach (var path in Directory.GetFiles(root.At("Archive")))
            Assert.True(File.ReadAllBytes(path).AsSpan().IndexOf(Photo.AsSpan(0, 200)) < 0);
        Directory.Delete(Backups, true);
        Assert.ThrowsAny<IOException>(() => messages[0].Media!.Read([Backups]));
    }

    [Fact] public void ReportHoldsNoPrivateData()
    {
        var backup = Fixtures.WhatsAppBackup(Backups, d => { Conversation(d); d.Message(9, 1, "secret", type: 99); }, name: "Sam's iPhone");
        var summary = service.Run(service.Prepare(backup, null), Choose(Pedro, Maria), (_, _) => { }).Summary;
        foreach (var kind in Enum.GetValues<ImportErrorKind>())
        {
            var text = DiagnosticReport.Text(new ImportException(kind) { Missing = ["ZWAMESSAGE.ZSTANZAID"] }, backup.IosVersion, summary);
            foreach (var secret in new[] { "Sam", "Pedro", "Maria", "4512345678", "lighthouse", "secret", "PHONE-1", "/", "\\" })
                Assert.DoesNotContain(secret, text);
            Assert.Contains("19.2", text);
            Assert.Contains("type 99: 1", text);
        }
    }
}
