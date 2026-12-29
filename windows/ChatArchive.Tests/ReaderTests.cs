using ChatArchive.Core;

namespace ChatArchive.Tests;

public class ReaderTests
{
    const string Pedro = "4512345678@s.whatsapp.net", Group = "120363000000000001@g.us";

    static (List<SourceChat> Chats, List<SourceMessage> Messages, ReadSummary Summary) Read(Action<ChatDatabase> fill,
        Action<string>? contacts = null, string? leavingOut = null, string[]? only = null, Action<string>? calls = null)
    {
        using var folder = new TempFolder();
        using (var database = new ChatDatabase(folder.At("ChatStorage.sqlite"), leavingOut)) fill(database);
        calls?.Invoke(folder.At("CallHistory.sqlite"));
        contacts?.Invoke(folder.At("ContactsV2.sqlite"));
        using var reader = new WhatsAppReader(folder.At("ChatStorage.sqlite"), contacts == null ? null : folder.At("ContactsV2.sqlite"),
            calls == null ? null : folder.At("CallHistory.sqlite"));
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
        Assert.Equal(["Label", null, null, null, null, "Books and tea", null, null, "Your parcel is on its way", "Type 99: a"],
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
        Assert.Equal((7, 6, 1, 0, 0), (s.Read, s.Delivered, s.PollVotes, s.StatusUpdates, s.WithoutChat));
        Assert.Equal([("+4512345678", 2), ("Status updates", 1), ("Messages without a chat", 3)], result.Chats.Select(c => (c.Name, c.MessageCount)));
    }

    [Fact] public void OnlyChosenChatsAreRead()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Chat(2, Group, "Book club", true);
            d.Message(1, 1, "chosen", date: 1);
            d.Message(2, 2, "not chosen", date: 2);
            d.Chat(3, "status@broadcast");
            d.Message(3, 3, "status");
            d.Message(4, null, "lost");
        }, only: [Pedro]);
        Assert.Equal([Group, Pedro, "status@broadcast", "none"], result.Chats.Select(c => c.Jid));
        Assert.Equal("chosen", Assert.Single(result.Messages).Text);
        Assert.Equal((3, 1, 1), (result.Summary.Read, result.Summary.StatusUpdates, result.Summary.WithoutChat));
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
        Assert.Equal((1, 2), (result.Summary.Found[Extra.Replies], result.Summary.Found[Extra.Forwarded]));
    }

    [Theory]
    [InlineData("")] [InlineData("2A")] [InlineData("2A05494431")] [InlineData("2AFFFFFFFFFFFFFFFFFF01")] [InlineData("2A02FFFE")]
    [InlineData("2A00")] [InlineData("FFFFFFFFFFFFFFFFFFFFFF")] [InlineData("09")] [InlineData("0D01")] [InlineData("07")]
    public void DamagedMetadataIsNoReply(string hex) =>
        Assert.Equal((null, false), WhatsAppFormats.Link(Convert.FromHexString(hex)));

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
    [InlineData("ZWAMESSAGEINFO")]
    [InlineData("ZWAMESSAGE.ZFROMJID")]
    [InlineData("ZWAMESSAGE.ZMESSAGEINFO")]
    [InlineData("ZWAMEDIAITEM.ZVCARDSTRING")]
    public void ChatsAreReadWithoutTheExtraColumns(string leavingOut)
    {
        var result = Read(d =>
        {
            d.Chat(1, Group, isGroup: true);
            d.Message(1, 1, "a");
        }, leavingOut: leavingOut);
        Assert.Equal("a", Assert.Single(result.Messages).Text);
        Assert.Empty(result.Chats[0].Members);
    }

    [Fact] public void StatusUpdatesAreOneChatWithTheirSenders()
    {
        var result = Read(d =>
        {
            d.Chat(1, "status@broadcast");
            d.Chat(2, "351911111111@status");
            d.Message(1, 1, "a", date: 1);
            d.Message(2, 2, "b", date: 2);
            d.File.Execute("UPDATE ZWAMESSAGE SET ZFROMJID = $1 WHERE Z_PK = 1", Pedro);
        });
        var chat = Assert.Single(result.Chats);
        Assert.Equal((2, 2.0), (chat.MessageCount, chat.LastMessageAt));
        Assert.Equal(["+4512345678", "+351911111111"], result.Messages.Select(m => m.SenderName));
    }

    [Fact] public void ReactionsHaveNamesInOrder()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Message(1, 1, "a");
            d.Receipt(1, Packed.Message(7,
                Packed.Message(2, Packed.Text(1, "K2"), Packed.Text(2, "👍"), Packed.Number(3, 2_000)),
                Packed.Message(1, Packed.Text(1, "K1"), Packed.Text(2, Pedro), Packed.Text(3, "❤️"), Packed.Number(4, 1_000)),
                Packed.Message(1, Packed.Text(1, "K3"), Packed.Text(2, Pedro), Packed.Text(3, "")))); // Taken back.
            d.Message(2, 1, "b");
            d.Receipt(2, Packed.Message(7, Packed.Message(3, Packed.Message(1, Packed.Text(1, "🚲"), Packed.Number(2, 12)))));
            d.Message(3, 1, "c");
            d.Receipt(3, Packed.Message(2, Packed.Text(1, "x")));
        }, path => ChatDatabase.Contacts(path, Pedro, "Pedro"));
        Assert.Equal(["❤️ Pedro, 👍 You", "🚲 12", null], result.Messages.Select(m => m.Reactions));
        Assert.Equal(new Dictionary<Extra, int> { [Extra.Reactions] = 2 }, result.Summary.Found);
    }

    [Fact] public void PollsShowWhoChoseWhat()
    {
        var result = Read(d =>
        {
            d.Chat(1, Group, isGroup: true);
            d.Message(1, 1, "Which book?", type: 46);
            d.Receipt(1, Packed.Message(8,
                Packed.Text(2, "Which book?"), Packed.Message(3, Packed.Text(1, "The lighthouse")),
                Packed.Message(3, Packed.Text(1, "The windmill")), Packed.Message(3, Packed.Text(1, "Neither")),
                Packed.Message(5, Packed.Number(1, 0), Packed.Number(1, 1), Packed.Text(4, "77@lid")),
                Packed.Message(6, Packed.Number(1, 1), Packed.Number(1, 9))));
            d.Message(2, 1, "Old poll", type: 46);
        }, path => ChatDatabase.Contacts(path, Pedro, "Pedro", "77"));
        Assert.Equal(["Which book?\n• The lighthouse: Pedro\n• The windmill: Pedro, You\n• Neither", "Old poll"], result.Messages.Select(m => m.Text));
        Assert.Equal(new Dictionary<Extra, int> { [Extra.Polls] = 1 }, result.Summary.Found);
    }

    [Fact] public void ContactsPlacesAndBusinessMessagesHaveText()
    {
        const string cards = "BEGIN:VCARD\r\nN:Sousa;Maria;;;\r\nFN:Maria Sousa\\, Lisbon\r\nitem1.TEL;waid=351911111111:+351 911 111 111\r\n"
            + "EMAIL:maria@\r\n example.com\r\nEND:VCARD_$!<VCard-Separator>!$_BEGIN:VCARD\nFN:Jens\nEND:VCARD";
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Message(1, 1, type: 4, title: "");
            d.Message(2, 1, type: 4, title: "");
            d.Message(3, 1, type: 5, title: "The lighthouse");
            d.Message(4, 1, type: 5, title: "");
            d.Message(5, 1, type: 19, metadata: Packed.Message(24, Packed.Message(1, Packed.Text(6, "Your parcel is on its way"),
                Packed.Message(8, Packed.Message(2, Packed.Text(1, "Follow it"), Packed.Text(2, "https://example.com"))))));
            d.File.Execute("UPDATE ZWAMEDIAITEM SET ZVCARDNAME = 'x', ZVCARDSTRING = $1 WHERE ZMESSAGE = 1", cards);
            d.File.Execute("UPDATE ZWAMEDIAITEM SET ZVCARDNAME = 'Only a name' WHERE ZMESSAGE = 2");
            d.File.Execute("UPDATE ZWAMEDIAITEM SET ZLATITUDE = 38.5, ZLONGITUDE = -9.25 WHERE ZMESSAGE = 3");
        });
        Assert.Equal(["Maria Sousa, Lisbon: +351 911 111 111, maria@example.com\nJens", "Only a name", "The lighthouse\n38.50000, -9.25000",
            null, "Your parcel is on its way\n[Follow it]\nhttps://example.com"], result.Messages.Select(m => m.Text));
        Assert.Equal(new Dictionary<Extra, int> { [Extra.Contacts] = 2, [Extra.Places] = 1, [Extra.Business] = 1 }, result.Summary.Found);
    }

    [Fact] public void EditedAndStarredAreMarked()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Message(1, 1, "a");
            d.Message(2, 1, "b");
            // Field 7 with one byte, then field 1 only.
            d.File.Execute("UPDATE ZWAMESSAGE SET ZPUSHNAME = 'OgEB', ZSTARRED = 1 WHERE Z_PK = 1");
            d.File.Execute("UPDATE ZWAMESSAGE SET ZPUSHNAME = 'CAE=', ZSTARRED = 0 WHERE Z_PK = 2");
        });
        Assert.Equal([(true, true), (false, false)], result.Messages.Select(m => (m.IsEdited, m.IsStarred)));
    }

    [Fact] public void CallsAreShownInTheirChat()
    {
        var result = Read(d =>
        {
            d.Chat(1, Pedro);
            d.Chat(2, Group, isGroup: true);
            d.Message(1, 1, type: 59);
            d.Message(2, 1, type: 59);
            d.Message(3, 2, "a");
        }, path => ChatDatabase.Contacts(path, Pedro, "Pedro", "77"), calls: path => ChatDatabase.Calls(path,
            (Pedro, "ID1", 0, 1, 0, false, true, null), ("77@lid", "ELSEWHERE", 50, 0, 724, true, false, null),
            ("4599999999@s.whatsapp.net", "NOCHAT", 0, 0, 0, false, true, null), (Pedro, null, 60, 4, 0, false, true, Group),
            (Pedro, "GROUP2", 70, 0, 3_725, false, true, Group)));
        Assert.Equal([("Missed voice call", Pedro, "Pedro"), ("Call", Pedro, "Pedro"), ("a", Group, "Unknown member"),
            ("Voice call, declined", Group, "Pedro"), ("Video call, 12:04", Pedro, null), ("Voice call, 1:02:05", Group, "Pedro")],
            result.Messages.Select(m => (m.Text!, m.ChatJid, m.SenderName)));
        Assert.Empty(result.Summary.UnknownTypes);
        Assert.Equal((5, 1, 6, 6), (result.Summary.Found[Extra.Calls], result.Summary.CallsWithoutChat, result.Summary.Read, result.Summary.Delivered));
    }

    [Fact] public void UnknownCallListLeavesTheChatsAlone() => Assert.Equal("a", Assert.Single(Read(d =>
    {
        d.Chat(1, Pedro);
        d.Message(1, 1, "a");
    }, calls: path => File.WriteAllText(path, new string('x', 5_000))).Messages).Text);
}
