using System.Text;
using ChatArchive.Core;
using static ChatArchive.Tests.Fixtures;

namespace ChatArchive.Tests;

public sealed class ArchiveTests : IDisposable
{
    readonly TempFolder folder = new();
    readonly ArchiveStore store;
    public ArchiveTests() => store = new ArchiveStore(folder.Path);
    public void Dispose() { store.Dispose(); folder.Dispose(); }

    IEnumerable<string?> Texts(string jid = "a") =>
        store.Messages(store.Chats(null).First(c => c.Jid == jid).Id, null, 1_000).Select(m => m.Text);

    long Indexed(string word)
    {
        using var file = new SqliteFile(folder.At("Archive.sqlite"));
        long count = -1;
        file.Query("SELECT count(*) FROM message_text WHERE message_text MATCH $1", r => count = r.Int(0)!.Value, word);
        return count;
    }

    bool FilesContain(string word) => Directory.GetFiles(folder.Path).Any(path =>
    {
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        var bytes = new byte[stream.Length];
        stream.ReadExactly(bytes);
        return bytes.AsSpan().IndexOf(Encoding.UTF8.GetBytes(word)) >= 0;
    });

    [Fact] public void ImportThenBrowse()
    {
        Assert.Equal(new ImportCounts(3, 0, 0, 0), Import(store,
            [Message("2", "second", date: 20, fromMe: true), Message("1", "first", date: 10), Message("3", "other", "b", 30)]));
        var phone = Assert.Single(store.Phones());
        var chats = store.Chats(phone.Id);
        Assert.Equal(["Chat b", "Chat a"], chats.Select(c => c.Name));
        Assert.Equal([1, 2], chats.Select(c => c.MessageCount));
        var messages = store.Messages(chats[1].Id, null, 10);
        Assert.Equal(["first", "second"], messages.Select(m => m.Text));
        Assert.Equal(["Pedro", null], messages.Select(m => m.SenderName));
        Assert.Equal(["a", "b"], store.ImportedChats("PHONE-1", WhatsAppVariant.Personal).Order());
        Assert.Empty(store.ImportedChats("PHONE-1", WhatsAppVariant.Business));
    }

    [Theory]
    [InlineData("4512345678@s.whatsapp.net", "+4512345678")]
    [InlineData("120363000000000001@g.us", null)]
    [InlineData("99@lid", null)]
    [InlineData("@s.whatsapp.net", null)]
    public void ChatHasItsNumber(string jid, string? number) => Assert.Equal(number, WhatsAppReader.PhoneNumber(jid));

    [Fact] public void RepeatEditAndDelete()
    {
        var three = Enumerable.Range(1, 3).Select(n => Message($"{n}", $"m{n}", date: n + 0.123456789)).ToList();
        Import(store, three);
        Assert.Equal(new ImportCounts(1, 0, 3, 0), Import(store, [.. three, Message("4", "lighthouse", date: 4.5)]));
        Assert.Equal(new ImportCounts(0, 1, 0, 0), Import(store, [Message("4", "windmill", date: 4.5)]));
        Assert.Equal((0, 1), (Indexed("lighthouse"), Indexed("windmill")));
        Import(store, [Message("4", null, date: 4.5, kind: MessageKind.Deleted)]);
        Assert.Equal(["m1", "m2", "m3", null], Texts());
        Assert.Equal(0, Indexed("windmill"));
    }

    [Fact] public void FailureLeavesArchiveUntouched()
    {
        Import(store, [Message("1", "before")]);
        Assert.Throws<ImportException>(() => Import(store, [Message("1", "changed"), Message("9", "new", "b")], failing: true));
        Assert.Equal(["before"], Texts());
        Assert.Equal("a", Assert.Single(store.Chats(null)).Jid);
        Assert.Equal(0, Indexed("changed"));
    }

    [Fact] public void DeletePhoneRemovesEverything()
    {
        Import(store, [Message("1", "zanzibar")]);
        Import(store, [Message("1", "kept", "b")], Info("PHONE-2"));
        Assert.True(FilesContain("zanzibar"));
        store.DeletePhone(store.Phones().First(p => p.DeviceId == "PHONE-1").Id);
        Assert.Equal("PHONE-2", Assert.Single(store.Phones()).DeviceId);
        Assert.Equal(["kept"], Texts("b"));
        Assert.Equal((1, 0), (Indexed("kept"), Indexed("zanzibar")));
        Assert.False(FilesContain("zanzibar"));
    }

    [Fact] public void PagesAroundAMessage()
    {
        Import(store, Enumerable.Range(1, 100).Select(n => Message($"{n}", $"{n}", date: n / 4)));
        var chat = store.Chats(null)[0].Id;
        var all = store.Messages(chat, null, 100);
        var page = store.Messages(chat, all[49].Id, 20);
        Assert.Equal(all.Skip(39).Take(20), page);
        Assert.Equal(all.Skip(29).Take(10), store.MessagesBefore(chat, page[0].Id, 10));
        Assert.Equal(all.Skip(59).Take(10), store.MessagesAfter(chat, page[^1].Id, 10));
    }

    [Fact] public void RepliesAreLinkedBothWays()
    {
        Import(store,
        [
            Message("Q in x", "question", date: 1), Message("QQ in x", "another", date: 2),
            Message("A1 out ", "first", date: 3, fromMe: true, replyTo: "Q"), Message("A2 in x", "second", date: 4, replyTo: "Q"),
            Message("A3 in x", "lost", date: 5, replyTo: "GONE"), Message("Q in x", "same ID", "b", 6),
        ]);
        var links = store.Messages(store.Chats(null).First(c => c.Jid == "a").Id, null, 10).Select(store.Links).ToList();
        Assert.Equal([null, null, "question", "question", null], links.Select(l => l.Original?.Text));
        Assert.Equal(["first", "second"], links[0].Answers.Select(a => a.Text));
        Assert.All(links.Skip(1), l => Assert.Empty(l.Answers));
    }

    [Fact] public void ImportingAgainAddsLinksToAnOlderArchive()
    {
        using var other = new TempFolder();
        using (var old = new ArchiveStore(other.Path)) Import(old, [Message("Q in x", "question", date: 1), Message("A out ", "answer", date: 2)]);
        using (var file = new SqliteFile(other.At("Archive.sqlite")))
            foreach (var sql in new[]
            {
                "DROP TABLE members", "DROP INDEX messages_by_reply", "ALTER TABLE messages DROP COLUMN reply_to",
                "ALTER TABLE messages DROP COLUMN forwarded", "ALTER TABLE messages DROP COLUMN edited",
                "ALTER TABLE messages DROP COLUMN starred", "ALTER TABLE messages DROP COLUMN reactions", "PRAGMA user_version = 2",
            }) file.Execute(sql);
        using var upgraded = new ArchiveStore(other.Path);
        Assert.Equal(new ImportCounts(0, 1, 1, 0), Import(upgraded,
            [Message("Q in x", "question", date: 1), Message("A out ", "answer", date: 2, replyTo: "Q", forwarded: true)]));
        var answer = upgraded.Messages(upgraded.Chats(null)[0].Id, null, 10)[1];
        Assert.Equal(("question", true), (upgraded.Links(answer).Original?.Text, answer.IsForwarded));
    }

    [Fact] public void MarksAreAddedToAnArchiveOfVersion3()
    {
        using var other = new TempFolder();
        using (var old = new ArchiveStore(other.Path)) Import(old, [Message("1", "a")]);
        using (var file = new SqliteFile(other.At("Archive.sqlite")))
            foreach (var sql in new[]
            {
                "ALTER TABLE messages DROP COLUMN edited", "ALTER TABLE messages DROP COLUMN starred",
                "ALTER TABLE messages DROP COLUMN reactions", "PRAGMA user_version = 3",
            }) file.Execute(sql);
        using var upgraded = new ArchiveStore(other.Path);
        var message = Message("1", "a") with { IsEdited = true, IsStarred = true, Reactions = "👍 You" };
        Assert.Equal(new ImportCounts(0, 1, 0, 0), Import(upgraded, [message]));
        Assert.Equal(new ImportCounts(0, 0, 1, 0), Import(upgraded, [message]));
        var read = Assert.Single(upgraded.Messages(upgraded.Chats(null)[0].Id, null, 10));
        Assert.Equal((true, true, "👍 You"), (read.IsEdited, read.IsStarred, read.Reactions));
    }

    [Fact] public void MembersFollowThePhoneAndGoWithIt()
    {
        List<Member> Members(params Member[] members)
        {
            store.ImportMessages(Info(), [new ImportSource(WhatsAppVariant.Personal, [new SourceChat("g", "Book club", true, 0, null) { Members = members }], null)],
                (_, _) => new ReadSummary());
            return store.Members(store.Chats(null)[0].Id);
        }
        var number = new Member("4512345678@s.whatsapp.net", "+4512345678");
        Assert.Equal([new Member("9@lid", "zanzibar"), number], Members(number, new Member("9@lid", "zanzibar")));
        Assert.Equal([number], Members(number));
        Assert.Equal([number], Members());
        store.DeletePhone(store.Phones()[0].Id);
        Assert.False(FilesContain("4512345678"));
    }

    [Fact] public void NewerArchiveIsRefused()
    {
        using var other = new TempFolder();
        new ArchiveStore(other.Path).Dispose();
        using (var file = new SqliteFile(other.At("Archive.sqlite"))) file.Execute("PRAGMA user_version = 5");
        Assert.Throws<NewerArchiveException>(() => new ArchiveStore(other.Path));
    }

    // Search

    List<string?> Found(string text, params string[] texts)
    {
        Import(store, texts.Select((t, n) => Message($"{text} {n}", t, date: n)));
        if (SearchQuery.Parse(text) is not { } query) return [];
        var hits = store.Search(query, new SearchFilter());
        if (hits.Count == 0) return [];
        var messages = store.Hits(query, new SearchFilter(), hits[0].Chat.Id, null, 100);
        Assert.Equal((hits[0].Count, hits[0].Latest), (messages.Count, messages[0]));
        return messages.Select(m => m.Text).ToList();
    }

    [Fact] public void AllWordsInAnyOrder() =>
        Assert.Equal(["2 tickets lighthouse in April"], Found("april lighthouse", "2 tickets lighthouse in April", "lighthouse in May"));

    [Fact] public void LastWordMatchesTheStart()
    {
        Assert.Equal(["lighthouse april"], Found("light", "lighthouse april"));
        Assert.Empty(Found("light april"));
    }

    [Fact] public void AccentsBothWays()
    {
        Assert.Equal(["rødkål"], Found("rodkal", "rødkål"));
        Assert.Equal(["rødkål"], Found("RØDKÅL"));
    }

    [Theory]
    [InlineData("\"")] [InlineData("a*")] [InlineData("-")] [InlineData("NOT")] [InlineData("a AND b")] [InlineData("(")]
    [InlineData("price:")] [InlineData("body:x")] [InlineData("x' OR 1=1 --")] [InlineData("%")] [InlineData("NEAR(a b)")]
    public void SpecialCharactersAreSafe(string text) => Assert.Empty(Found(text, "something else"));

    [Fact] public void ScriptsWithoutSpaces()
    {
        Assert.Equal(["我们要去灯塔吗"], Found("灯塔", "我们要去灯塔吗", "你好"));
        Assert.Equal(["อยากไปทะเลกัน"], Found("ทะเล", "อยากไปทะเลกัน"));
    }

    [Fact] public void RightToLeft() => Assert.Equal(["القطار غدا 2400"], Found("القطار 2400", "القطار غدا 2400"));

    [Fact] public void Folding()
    {
        foreach (var (text, folded) in new[] { ("Rødkål", "rodkal"), ("ÆRØ", "aero"), ("José", "jose"), ("Jose\u0301", "jose"),
            ("２ TICKETS\r\nok", "2 tickets\r\nok"), ("한국", "한국"), ("🚲", "🚲") })
            Assert.Equal(folded, TextFolding.Fold(text));
        Assert.Null(SearchQuery.Parse("  ?! "));
        Assert.Equal(["rodkal", "2", "tickets"], SearchQuery.Parse("Rødkål, 2 tickets")!.Words);
    }

    [Fact] public void CountsAreCompleteAndPaged()
    {
        Import(store, Enumerable.Range(1, 700).Select(n => Message($"{n}", $"lighthouse {n}", date: n)));
        var query = SearchQuery.Parse("lighthouse")!;
        var hit = Assert.Single(store.Search(query, new SearchFilter()));
        Assert.Equal((700, 700), (hit.Count, hit.Chat.MessageCount));
        var page = store.Hits(query, new SearchFilter(), hit.Chat.Id, null, 100);
        Assert.Equal("lighthouse 600", store.Hits(query, new SearchFilter(), hit.Chat.Id, page[^1].Id, 100)[0].Text);
    }

    [Fact] public void FiltersCombine()
    {
        foreach (var phone in new[] { "PHONE-1", "PHONE-2" })
            Import(store, from chat in new[] { "a", "b" } from date in new[] { 10, 20, 30 }
                select Message($"{date}", "boat", chat, date), Info(phone));
        var id = store.Phones()[0].Id;
        var b = store.Chats(id).First(c => c.Jid == "b").Id;
        int Count(SearchFilter filter) => store.Search(SearchQuery.Parse("boat")!, filter).Sum(h => h.Count);
        Assert.Equal(12, Count(new()));
        Assert.Equal(6, Count(new(id)));
        Assert.Equal(3, Count(new(id, b)));
        Assert.Equal(8, Count(new(From: AppleTime.Date(20))));
        Assert.Equal(1, Count(new(id, b, AppleTime.Date(20), AppleTime.Date(30))));
    }
}
