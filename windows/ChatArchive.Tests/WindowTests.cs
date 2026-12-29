using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.VisualTree;
using ChatArchive.App;
using ChatArchive.Core;

namespace ChatArchive.Tests;

/// Uses the real window on invented data. With SNAPSHOTS set to a folder it also saves a picture of each step.
public class WindowTests
{
    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App.App>().UseSkia()
        .UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false });

    const string Pedro = "351911111111@s.whatsapp.net";

    static void Sample(ChatDatabase d)
    {
        string[] talk = ["Good morning, any news about the train?", "It leaves on Tuesday", "How far is the lighthouse from the station?", "About 12 km along the coast"];
        d.Chat(1, Pedro, "Pedro Almeida");
        d.File.Transaction(() =>
        {
            for (var n = 0; n < 600; n++) d.Message(n + 1, 1, talk[n % 4], date: 750_000_000 + n * 22_000, fromMe: n % 2 == 1);
        });
        d.Message(700, 1, type: 1, date: 763_630_000, title: "View of the lighthouse", file: "Media/photo.png");
        d.Message(701, 1, type: 3, date: 763_631_000, file: "Media/voice.opus");
        d.Message(702, 1, type: 14, date: 763_632_000);
        d.Message(703, 1, "Can we get 2 tickets to the lighthouse in April", date: 763_638_000, metadata: "2A03494431" + "880101"); // Answers ID1.
        d.Message(704, 1, "[not a link](https://example.com) **plain**", date: 763_638_100, fromMe: true);
        d.File.Execute("UPDATE ZWAMESSAGE SET ZSTARRED = 1 WHERE Z_PK = 703");
        d.Receipt(703, Packed.Message(7, Packed.Message(1, Packed.Text(2, Pedro), Packed.Text(3, "❤️")), Packed.Message(2, Packed.Text(2, "👍"))));
        d.Chat(2, "120363000000000001@g.us", "Book club", true);
        d.Member(1, "4512345678@s.whatsapp.net", 2);
        d.Member(2, "99@lid", 2);
        d.Message(801, 2, "Rødkål efter lighthouse-turen 🚲", date: 763_600_000, member: 1);
        d.Chat(3, "971500000001@s.whatsapp.net", "أحمد منصور");
        d.Message(901, 3, "صباح الخير، هل لديك 2 تذكرة إلى lighthouse لشهر أبريل؟", date: 763_500_000);
        d.Chat(4, "4587654321@s.whatsapp.net");
        d.Message(951, 4, string.Concat(Enumerable.Repeat("One long message about trains and weather. ", 120)), date: 763_400_000);
    }

    static byte[] Photo()
    {
        using var bitmap = new RenderTargetBitmap(new PixelSize(1200, 800));
        using (var draw = bitmap.CreateDrawingContext())
        {
            void Paint(string colour, params Rect[] rects) { foreach (var r in rects) draw.FillRectangle(Brush.Parse(colour), r); }
            Paint("#A8CCE6", new Rect(0, 0, 1200, 800));
            Paint("#336B8C", new Rect(0, 560, 1200, 240));
            Paint("#597352", new Rect(640, 510, 560, 130));
            Paint("#F7F7F2", new Rect(820, 180, 120, 330));
            Paint("#BF382E", new Rect(820, 260, 120, 60), new Rect(820, 380, 120, 60), new Rect(840, 80, 80, 30));
            Paint("#FAD966", new Rect(845, 110, 70, 70));
        }
        using var stream = new MemoryStream();
        bitmap.Save(stream, new PngBitmapEncoderOptions());
        return stream.ToArray();
    }

    static async Task<T> Find<T>(Window window, Func<T, bool> matches) where T : Control
    {
        for (var tries = 0; tries < 500; tries++)
        {
            if (window.GetVisualDescendants().OfType<T>().FirstOrDefault(c => c.IsEffectivelyVisible && c.IsEffectivelyEnabled && matches(c)) is { } found) return found;
            await Task.Delay(20);
        }
        throw new TimeoutException($"No {typeof(T).Name} found. Shown: "
            + string.Join(" | ", window.GetVisualDescendants().OfType<TextBlock>().Select(t => t.Text).Take(60)));
    }

    static Task<TextBlock> Words(Window window, string start) => Find<TextBlock>(window, t => t.Text?.StartsWith(start) == true);

    static async Task Click(Window window, string label)
    {
        var button = await Find<Button>(window, b => b.Content as string == label);
        button.RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent));
    }

    static async Task Snapshot(Window window, string name)
    {
        if (Environment.GetEnvironmentVariable("SNAPSHOTS") is not { } folder) return;
        foreach (var theme in new[] { ThemeVariant.Light, ThemeVariant.Dark })
        {
            Application.Current!.RequestedThemeVariant = theme;
            await Task.Delay(300);
            window.CaptureRenderedFrame()!.Save(Path.Combine(folder, $"{name}-{theme}.png"), new PngBitmapEncoderOptions());
        }
    }

    [Fact] public async Task FromBackupToSearchAndBack()
    {
        using var session = HeadlessUnitTestSession.StartNew(typeof(WindowTests));
        Assert.True(await session.Dispatch(async () =>
        {
            using var root = new TempFolder();
            using var store = new ArchiveStore(root.At("Archive"));
            var service = new ImportService(store, root.At("Work"));
            var window = new MainWindow(store, service, [root.At("Backup")]);
            window.Show();

            // Before the first backup, then one appears by itself.
            await Words(window, "No backup found yet");
            await Snapshot(window, "1-guide");
            var backup = Fixtures.WhatsAppBackup(root.At("Ready"), Sample, name: "Sam's iPhone").Folder;
            Fixtures.AddFile(Photo(), WhatsAppVariant.Personal.Domain(), "Message/Media/photo.png", backup);
            Fixtures.AddFile([1, 2, 3], WhatsAppVariant.Personal.Domain(), "Message/Media/voice.opus", backup);
            Fixtures.Encrypt(backup);
            Fixtures.Backup(root.At("Ready"), "PHONE-2", "Old iPhone", running: true);
            Directory.Move(root.At("Ready"), root.At("Backup"));

            (await Find<TextBox>(window, t => t.PasswordChar != 0)).Text = "another";
            (await Find<ScrollViewer>(window, s => s.Content is StackPanel)).ScrollToEnd();
            await Snapshot(window, "2-password");
            await Click(window, "Open backup");
            await Words(window, "The password is not right");
            await Snapshot(window, "3-wrong-password");
            await Click(window, "Try again");
            (await Find<TextBox>(window, t => t.PasswordChar != 0)).Text = Fixtures.Password;
            await Click(window, "Open backup");

            await Click(window, "Select all");
            await Snapshot(window, "4-chats");
            await Click(window, "Import 4 chats");
            await Words(window, "608 messages imported");
            await Snapshot(window, "5-result");
            await Click(window, "Search your chats");

            // Whole chats, then a search.
            await Words(window, "Choose a chat");
            (await Find<TextBox>(window, t => t.PlaceholderText == "Search")).Text = "lighthouse";
            var list = await Find<ListBox>(window, l => l.ItemCount == 3);
            list.SelectedIndex = 0;
            await Words(window, "Hit 1 of 152");
            await Words(window, "+351911111111");
            await Words(window, "[not a link](https://example.com) **plain**");
            await Find<Image>(window, i => i.Source != null);
            await Snapshot(window, "6-search");

            // From an answer to its original and back.
            async Task Follow(string start) => (await Find<Button>(window, b => AutomationProperties.GetName(b)?.StartsWith(start) == true))
                .RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent));
            await Words(window, "Forwarded · Starred");
            await Words(window, "❤️ Pedro Almeida, 👍 You");
            await Follow("Show the message this answers. Pedro Almeida: Good morning");
            await Words(window, "Answered by Pedro Almeida");
            await Snapshot(window, "6b-original");
            await Follow("Show the answer");
            await Words(window, "Pedro Almeida: Good morning");

            await Click(window, "Older");
            await Words(window, "Hit 2 of 152");
            await Click(window, "Show earlier messages");
            await Click(window, "Show later messages");

            var photo = await Find<Button>(window, b => b.Content is Image);
            photo.RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent));
            await Find<Image>(window, i => i.Source?.Size.Width == 1200);
            await Snapshot(window, "7-photo");
            await Click(window, "Close");

            list.SelectedItem = list.Items.Cast<object>().Single(i => i.ToString()!.Contains("Book club"));
            await Click(window, "Members");
            await Words(window, "2 members");
            await Words(window, "Number hidden");
            await Snapshot(window, "7b-members");
            await Click(window, "Done");
            list.SelectedIndex = 0;
            await Words(window, "Hit 1 of 152");
            await Click(window, "Older");
            await Words(window, "Hit 2 of 152");

            // The backup is deleted: the chats stay, the photo says so.
            Directory.Delete(root.At("Backup"), true);
            await Click(window, "Newer");
            await Words(window, "Hit 1 of 152");
            await Words(window, "The file is no longer in the backup");

            await Click(window, "Phones");
            await Click(window, "Delete history");
            await Words(window, "608 messages are deleted from this PC");
            await Snapshot(window, "8-delete");
            await Click(window, "Delete history");
            await Words(window, "Import from an iPhone");
            Assert.Empty(store.Phones());
            window.Close();
            return true; // Without a result Dispatch does not wait for the end.
        }, CancellationToken.None));
    }

    [Fact] public async Task ChoosesAllOrNoneOfOneApp()
    {
        using var session = HeadlessUnitTestSession.StartNew(typeof(WindowTests));
        Assert.True(await session.Dispatch(async () =>
        {
            using var root = new TempFolder();
            using var store = new ArchiveStore(root.At("Archive"));
            Fixtures.WhatsAppBackup(root.At("Backup"), Sample, business: d =>
            {
                d.Chat(1, Pedro, "Pedro Almeida");
                d.Message(1, 1, "The invoice is paid");
            });
            var window = new MainWindow(store, new ImportService(store, root.At("Work")), [root.At("Backup")]);
            window.Show();
            async Task Press(string name) => (await Find<Button>(window, b => AutomationProperties.GetName(b) == name))
                .RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent));

            await Click(window, "Open backup");
            await Press("Select all, WhatsApp Business");
            await Find<Button>(window, b => b.Content as string == "Import 1 chat");
            await Snapshot(window, "9-two-apps");
            await Press("Select all, WhatsApp");
            await Find<Button>(window, b => b.Content as string == "Import 5 chats");
            await Press("Select none, WhatsApp Business");
            await Find<Button>(window, b => b.Content as string == "Import 4 chats");
            window.Close();
            return true;
        }, CancellationToken.None));
    }
}
