using ChatArchive.Core;

namespace ChatArchive.Tests;

public class ReaderTests
{
    const string Pedro = "4512345678@s.whatsapp.net", Group = "120363000000000001@g.us";

    static (List<SourceChat> Chats, List<SourceMessage> Messages, ReadSummary Summary) Read(Action<ChatDatabase> fill,
        Action<string>? contacts = null, string? leavingOut = null, string[]? only = null)
    {
        using var folder = new TempFolder();
        using (var database = new ChatDatabase(folder.At("ChatStorage.sqlite"), leavingOut)) fill(database);
        contacts?.Invoke(folder.At("ContactsV2.sqlite"));
        using var reader = new WhatsAppReader(folder.At("ChatStorage.sqlite"), contacts == null ? null : folder.At("ContactsV2.sqlite"));
        var chats = reader.Chats();
        var messages = new List<SourceMessage>();
        var summary = reader.Messages((only ?? chats.Select(c => c.Jid)).ToHashSet(), messages.Add);
        return (chats, messages, summary);
    }

    [Theory]
    [InlineData("ZWAMESSAGE.ZSTANZAID", "ZWAMESSAGE.ZSTANZAID")]
    [InlineData("ZWAGROUPMEMBER", "ZWAGROUPMEMBER.ZMEMBERJID,ZWAGROUPMEMBER.Z_PK")]
    public void MissingPartsStopTheImport(string leavingOut, string missing)
    {
        var error = Assert.Throws<ImportException>(() => Read(_ => { }, leavingOut: leavingOut));
        Assert.Equal((ImportErrorKind.UnfamiliarDatabase, missing), (error.Kind, string.Join(",", error.Missing)));
    }

    [Fact] public void DatesTextAndEmojiSurvive()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Message(1, 1, "Rødkål på Ærø 🚲\nto linjer");
            d.Message(2, 1, "a", date: null);
        });
        Assert.Equal("Rødkål på Ærø 🚲\nto linjer", result.Messages[0].Text);
        Assert.Equal(978_307_200, AppleTime.Date(result.Messages[0].SentAt).ToUnixTimeSeconds());
        Assert.Equal(0, AppleTime.Date(result.Messages[1].SentAt).ToUnixTimeSeconds());
        Assert.Equal("+4512345678", result.Chats[0].Name);
    }

    [Theory]
    [InlineData(Pedro, null, true)]
    [InlineData("4512345678", null, true)]
    [InlineData(Pedro, null, false)]
    public void ContactNameWins(string id, string? hidden, bool column)
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro, "Pedro");
            d.PushName(Pedro, "PA");
            d.Message(1, 1, "a");
        }, path => ChatDatabase.Contacts(path, id, "\u200EPedro Almeida ", hidden, column));
        Assert.Equal(("Pedro Almeida", "Pedro Almeida"), (result.Chats[0].Name, result.Messages[0].SenderName));
    }

    [Fact] public void GroupSenders()
    {
        void Fill(ChatDatabase d)
        {
            d.Chat(1, Group, "Book club", true);
            d.Member(1, "99@lid");
            d.Member(2, Pedro);
            d.PushName(Pedro, "PA");
            d.Message(1, 1, "a", member: 1);
            d.Message(2, 1, "b", member: 2);
            d.Message(3, 1, "c", fromMe: true);
        }
        var result = Read(Fill);
        Assert.True(result.Chats[0].IsGroup);
        Assert.Equal(["Unknown member", "PA", null], result.Messages.Select(m => m.SenderName));
        Assert.Equal([false, false, true], result.Messages.Select(m => m.IsFromMe));
        var named = Read(Fill, path => ChatDatabase.Contacts(path, Pedro, "Pedro Almeida", "99@lid"));
        Assert.Equal("Pedro Almeida", named.Messages[0].SenderName);
    }

    [Fact] public void KindsAndTheirText()
    {
        var result = Read(d =>
        {
            d.Chat(1, Group, "Book club", true);
            d.Message(1, 1, type: 1, title: "Label", file: "/Media/p/a.jpg");
            d.Message(2, 1, "secret", type: 14);
            d.Message(3, 1, Pedro, type: 6);
            d.Message(4, 1, """{"a":1}""", type: 6);
            d.Message(5, 1, "admin_add", type: 6);
            d.Message(6, 1, "Books and tea", type: 6);
            d.Message(7, 1, "pedro_code", type: 10);
            d.Message(8, 1, type: 28);
            d.Message(9, 1, "Your parcel is on its way", type: 19);
            d.Message(10, 1, "a", type: 99);
        });
        Assert.Equal([MessageKind.Photo, MessageKind.Deleted, MessageKind.GroupEvent, MessageKind.GroupEvent,
            MessageKind.GroupEvent, MessageKind.GroupEvent, MessageKind.System, MessageKind.System, MessageKind.Text,
            MessageKind.Unsupported], result.Messages.Select(m => m.Kind));
        Assert.Equal(["Label", null, null, null, null, "Books and tea", null, null, "Your parcel is on its way", "a"],
            result.Messages.Select(m => m.Text));
        Assert.Equal("Message/Media/p/a.jpg", result.Messages[0].MediaPath);
        Assert.Null(result.Messages[5].SenderName);
        Assert.Equal(new Dictionary<long, int> { [99] = 1 }, result.Summary.UnknownTypes);
    }

    [Fact] public void EveryRowIsAccountedFor()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Chat(2, "status@broadcast");
            d.Chat(3, null);
            d.Message(1, 1, "a");
            d.Message(2, 1, "b", type: 99);
            d.Message(3, 1, type: 66);
            d.Message(4, 2, "status");
            d.Message(5, null, "lost");
            d.Message(6, 77, "lost");
            d.Message(7, 3, "lost");
        });
        var s = result.Summary;
        Assert.Equal((7, 2, 1, 1, 3), (s.Read, s.Delivered, s.PollVotes, s.StatusUpdates, s.WithoutChat));
        Assert.Equal(2, Assert.Single(result.Chats).MessageCount);
    }

    [Fact] public void OnlyChosenChatsAreRead()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Chat(2, Group, "Book club", true);
            d.Message(1, 1, "chosen", date: 1);
            d.Message(2, 2, "not chosen", date: 2);
        }, only: [Pedro]);
        Assert.Equal([Group, Pedro], result.Chats.Select(c => c.Jid));
        Assert.Equal("chosen", Assert.Single(result.Messages).Text);
        Assert.Equal(1, result.Summary.Read);
    }

    [Fact] public void MissingMessageIdGetsAStableKey()
    {
        List<string> Keys() => Read(d =>
        {
            d.Chat(1, Pedro);
            d.Message(1, 1, "a", withoutId: true);
            d.Message(2, 1, "b", withoutId: true);
            d.Message(3, 1, "b", withoutId: true);
        }).Messages.Select(m => m.Key).ToList();
        Assert.Equal(3, Keys().Distinct().Count());
        Assert.Equal(Keys(), Keys());
    }

    [Fact] public void RepliesAndForwardsAreRead()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Message(1, 1, "question");
            // Field 1 as a number, field 2 with 2 bytes, field 5 "ID1", field 17 with 2.
            d.Message(2, 1, "answer", metadata: "0801" + "1202FFFF" + "2A03494431" + "880102");
            d.Message(3, 1, "sent on", metadata: "880101");
            d.Message(4, 1, type: 14, metadata: "2A03494431");
        });
        Assert.Equal([null, "ID1", null, null], result.Messages.Select(m => m.ReplyTo));
        Assert.Equal([false, true, true, false], result.Messages.Select(m => m.IsForwarded));
        Assert.Equal((1, 2), (result.Summary.Replies, result.Summary.Forwarded));
    }

    [Theory]
    [InlineData("")] [InlineData("2A")] [InlineData("2A05494431")] [InlineData("2AFFFFFFFFFFFFFFFFFF01")] [InlineData("2A02FFFE")]
    [InlineData("2A00")] [InlineData("FFFFFFFFFFFFFFFFFFFFFF")] [InlineData("09")] [InlineData("0D01")] [InlineData("07")]
    public void DamagedMetadataIsNoReply(string hex) =>
        Assert.Equal((null, false), WhatsAppReader.Link(Convert.FromHexString(hex)));

    [Fact] public void GroupMembersHaveNamesAndNumbers()
    {
        var result = Read(d =>
        {
            d.Chat(1, Group, "Book club", true);
            d.Chat(2, Pedro);
            d.Member(1, "77@lid", 1);
            d.Member(2, Pedro, 1);
            d.Member(3, "351911111111@s.whatsapp.net", 1);
            d.Member(4, "99@lid", 1);
            d.Message(1, 1, "a", date: 2);
            d.Message(2, 2, "b", date: 1);
        }, path => ChatDatabase.Contacts(path, Pedro, "Pedro Almeida", "77"));
        Assert.Equal([new Member(Pedro, "Pedro Almeida"), new Member("351911111111@s.whatsapp.net", "+351911111111"),
            new Member("99@lid", "Unknown member")], result.Chats[0].Members);
        Assert.Empty(result.Chats[1].Members);
    }

    [Theory]
    [InlineData("ZWAMEDIAITEM.ZMETADATA")]
    [InlineData("ZWAGROUPMEMBER.ZCHATSESSION")]
    public void ChatsAreReadWithoutReplyAndMemberColumns(string leavingOut)
    {
        var result = Read(d =>
        {
            d.Chat(1, Group, isGroup: true);
            d.Message(1, 1, "a");
        }, leavingOut: leavingOut);
        Assert.Equal("a", Assert.Single(result.Messages).Text);
        Assert.Empty(result.Chats[0].Members);
    }
}
