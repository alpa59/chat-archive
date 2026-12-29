using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Templates;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using ChatArchive.Core;

namespace ChatArchive.App;

sealed class SearchPage : UserControl
{
    const int PageSize = 200;

    /// A line in a menu. Null is "Any".
    sealed record Choice(long? Id, string Name) { public override string ToString() => Name; }
    sealed record Listed(ArchivedChat Chat, int Hits, ArchivedMessage? Latest);

    readonly ArchiveStore store;
    readonly string[] roots;
    readonly Action import;
    readonly TextBox text = new TextBox { PlaceholderText = "Search" }.Named("Search");
    readonly ComboBox phone = new ComboBox { Width = 170 }.Named("Phone");
    readonly ComboBox chat = new ComboBox { Width = 190 }.Named("Chat");
    readonly CalendarDatePicker from = new CalendarDatePicker { PlaceholderText = "From", Width = 130 }.Named("From");
    readonly CalendarDatePicker until = new CalendarDatePicker { PlaceholderText = "Until", Width = 130 }.Named("Until");
    readonly ListBox list = new ListBox { Background = Brushes.Transparent }.Named("Chats");
    readonly ContentControl conversation = new();
    readonly Panel layers = new();
    readonly DispatcherTimer typing = new() { Interval = TimeSpan.FromMilliseconds(200) };

    SearchQuery? query;
    SearchFilter filter = new();
    /// Counts the updates, so that a late answer to an earlier one is dropped.
    int update;
    bool filling;
    ArchivedChat? open;
    int hitCount;
    int hitIndex;
    List<ArchivedMessage> hits = [];
    CancellationTokenSource pictures = new();

    public SearchPage(ArchiveStore store, string[] roots, Action import)
    {
        (this.store, this.roots, this.import) = (store, roots, import);
        var phones = new Button { Content = "Phones" };
        phones.Click += (_, _) => ShowPhones();
        var bar = Ui.Columns("*,Auto,Auto,Auto,Auto,Auto", text, phone, chat, from, until, phones);
        (bar.ColumnSpacing, bar.Margin) = (8, new Thickness(24, 12));
        list.ItemTemplate = new FuncDataTemplate<Listed>((item, _) => item == null ? null : ChatRow(item));
        var bottom = Ui.Columns("300,1,*", list, new Border().With(Border.BackgroundProperty, "Hairline"), conversation);
        var rule = Ui.Rule();
        DockPanel.SetDock(bar, Dock.Top);
        DockPanel.SetDock(rule, Dock.Top);
        layers.Children.Add(new DockPanel { Children = { bar, rule, bottom } });
        Content = layers;

        text.TextChanged += (_, _) => { typing.Stop(); typing.Start(); };
        typing.Tick += async (_, _) => { typing.Stop(); await Update(); };
        phone.SelectionChanged += async (_, _) => { if (!filling) { FillChats(); await Update(); } };
        chat.SelectionChanged += async (_, _) => { if (!filling) await Update(); };
        from.SelectedDateChanged += async (_, _) => await Update();
        until.SelectedDateChanged += async (_, _) => await Update();
        list.SelectionChanged += async (_, _) => { if (list.SelectedItem is Listed item) await Open(item); };
        FillPhones();
        _ = Update();
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        text.Focus();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        typing.Stop();
        pictures.Cancel();
        base.OnDetachedFromVisualTree(e);
    }

    protected override async void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.Key == Key.F && e.KeyModifiers == KeyModifiers.Control) { text.Focus(); text.SelectAll(); }
        else if (e.Key == Key.Escape && layers.Children.Count > 1) CloseLayer();
        else if (e.Key == Key.Escape) text.Text = "";
        else if (e.Key == Key.F3) await MoveHit(e.KeyModifiers == KeyModifiers.Shift ? -1 : 1);
    }

    // Filters and the list

    void Fill(ComboBox box, IEnumerable<Choice> choices)
    {
        filling = true;
        box.ItemsSource = choices.ToList();
        box.SelectedIndex = 0;
        filling = false;
    }

    void FillPhones()
    {
        var phones = store.Phones();
        Fill(phone, [new Choice(null, "Any phone"), .. phones.Select(p => new Choice(p.Id, p.Title()))]);
        phone.IsVisible = phones.Count > 1;
        FillChats();
    }

    void FillChats() => Fill(chat, [new Choice(null, "Any chat"), .. store.Chats((phone.SelectedItem as Choice)?.Id).Select(c => new Choice(c.Id, c.Name))]);

    internal async Task Update()
    {
        var number = ++update;
        query = SearchQuery.Parse(text.Text ?? "");
        // The dates narrow a search. Without one the list shows whole chats.
        from.IsEnabled = until.IsEnabled = query != null;
        filter = new SearchFilter((phone.SelectedItem as Choice)?.Id, (chat.SelectedItem as Choice)?.Id,
            Midnight(from.SelectedDate), Midnight(until.SelectedDate?.AddDays(1)));
        var (q, f) = (query, filter);
        var found = await Task.Run(() => q == null
            ? store.Chats(f.PhoneId).Where(c => f.ChatId == null || c.Id == f.ChatId).Select(c => new Listed(c, 0, null)).ToList()
            : store.Search(q, f).Select(h => new Listed(h.Chat, h.Count, h.Latest)).ToList());
        if (number != update) return;
        var keep = open?.Id;
        list.ItemsSource = found;
        list.SelectedItem = found.FirstOrDefault(item => item.Chat.Id == keep);
        if (list.SelectedItem != null) return; // Its selection opens the conversation.
        open = null;
        pictures.Cancel();
        conversation.Content = Centred(found.Count == 0 ? "No messages found" : "Choose a chat");
    }

    static DateTimeOffset? Midnight(DateTime? day) =>
        day is { } date ? new DateTimeOffset(DateTime.SpecifyKind(date.Date, DateTimeKind.Local)) : null;

    static TextBlock Centred(string words)
    {
        var block = Ui.Text(words, "Secondary");
        block.HorizontalAlignment = HorizontalAlignment.Center;
        return block;
    }

    static Control ChatRow(Listed item)
    {
        var date = item.Latest?.SentAt ?? item.Chat.LastMessageAt;
        var second = item.Latest == null
            ? Ui.Stamp($"{Ui.Count(item.Chat.MessageCount)} messages")
            : Ui.Line(item.Latest.Text ?? item.Latest.Kind.Title(), "Secondary");
        var count = Ui.Stamp(item.Hits > 0 ? Ui.Count(item.Hits) : "", "Secondary");
        return Ui.Column(4,
            Ui.Columns("*,Auto", Ui.Line(item.Chat.Name, medium: true), Ui.Stamp(date is { } d ? Ui.Day(AppleTime.Date(d)) : "")),
            Ui.Columns("*,Auto", second, count));
    }

    // Conversation

    async Task Open(Listed item)
    {
        (open, hitCount, hitIndex, hits) = (item.Chat, item.Hits, 0, []);
        if (query != null) hits = await LoadHits(null);
        if (open == item.Chat) await Show(hits.FirstOrDefault()?.Id);
    }

    Task<List<ArchivedMessage>> LoadHits(long? before)
    {
        var (q, f, id) = (query!, filter, open!.Id);
        return Task.Run(() => store.Hits(q, f, id, before, PageSize));
    }

    /// 1 is an older hit, -1 a newer one.
    async Task MoveHit(int by)
    {
        if (hitIndex + by < 0 || hitIndex + by >= hitCount || open is not { } chat) return;
        if (hitIndex + by >= hits.Count)
        {
            var more = await LoadHits(hits[^1].Id);
            if (open != chat || more.Count == 0) return;
            hits.AddRange(more);
        }
        hitIndex += by;
        await Show(hits[hitIndex].Id);
    }

    /// Shows a page of the open chat around a message, or its end. A click on a reply marks the message it leads to.
    async Task Show(long? around, bool mark = false)
    {
        if (open is not { } chat) return;
        var (messages, links, earlier, later) = await Task.Run(() =>
        {
            var page = store.Messages(chat.Id, around, PageSize);
            return (page, page.Select(store.Links).ToList(), page.Count > 0 && store.MessagesBefore(chat.Id, page[0].Id, 1).Count > 0,
                page.Count > 0 && store.MessagesAfter(chat.Id, page[^1].Id, 1).Count > 0);
        });
        if (open != chat) return;
        pictures.Cancel();
        pictures = new CancellationTokenSource();

        var current = mark ? around : hits.Count > 0 ? hits[hitIndex].Id : (long?)null;
        var loads = new List<Func<Task>>();
        var column = new StackPanel { Margin = new Thickness(0, 8) };
        Control? target = null;
        if (earlier) column.Children.Add(More("Show earlier messages", messages[0].Id));
        foreach (var (message, linked) in messages.Zip(links))
        {
            var row = MessageRow(message, linked, message.Id == current, loads);
            if (message.Id == around) target = row;
            column.Children.Add(row);
        }
        if (later) column.Children.Add(More("Show later messages", messages[^1].Id));

        var scroll = new ScrollViewer { Content = column };
        var header = Header(chat);
        DockPanel.SetDock(header, Dock.Top);
        conversation.Content = new DockPanel { Children = { header, scroll } };
        Dispatcher.UIThread.Post(() =>
        {
            if (target == null) scroll.ScrollToEnd();
            // In the middle, unless it is so long that its first lines would be out of sight.
            else scroll.Offset = new Vector(0, target.Bounds.Top - Math.Max(0, (scroll.Viewport.Height - target.Bounds.Height) / 2));
        }, DispatcherPriority.Loaded);
        var stop = pictures.Token;
        foreach (var load in loads)
        {
            if (stop.IsCancellationRequested) return;
            await load();
        }
    }

    Button More(string label, long message)
    {
        var button = Ui.Button(label, () => Show(message));
        button.Margin = new Thickness(24, 8);
        return button;
    }

    Control Header(ArchivedChat chat)
    {
        var name = Ui.Line(chat.Name, medium: true);
        name.FontSize = 18;
        var number = Ui.Stamp(chat.PhoneNumber is { } n && n != chat.Name ? n : "", "Secondary");
        var right = Ui.Row(8);
        if (chat.IsGroup) right.Children.Add(Ui.Button("Members", () => ShowMembers(chat)));
        if (hitCount > 0)
        {
            var older = Ui.Button("Older", () => MoveHit(1));
            var newer = Ui.Button("Newer", () => MoveHit(-1));
            (older.IsEnabled, newer.IsEnabled) = (hitIndex + 1 < hitCount, hitIndex > 0);
            right.Children.AddRange([Ui.Stamp($"Hit {Ui.Count(hitIndex + 1)} of {Ui.Count(hitCount)}", "Secondary"), older, newer]);
        }
        var grid = Ui.Columns("Auto,*,Auto", name, number, right);
        (grid.ColumnSpacing, grid.Margin) = (12, new Thickness(24, 8));
        name.MaxWidth = 320;
        return Ui.Column(0, grid, Ui.Rule());
    }

    Border MessageRow(ArchivedMessage message, MessageLinks links, bool isHit, List<Func<Task>> loads)
    {
        var words = new StackPanel { Spacing = 4 };
        var isPlain = IsPlain(message);
        var marks = new[] { (message.IsForwarded, "Forwarded"), (message.IsEdited, "Edited"), (message.IsStarred, "Starred") }.Where(m => m.Item1).Select(m => m.Item2).ToList();
        if (marks.Count > 0) words.Children.Add(Ui.Text(string.Join(" · ", marks), "Secondary", 12));
        if (message.ReplyTo != null)
            words.Children.Add(new Border
            {
                BorderThickness = new Thickness(2, 0, 0, 0), Padding = new Thickness(8, 0, 0, 0),
                Child = links.Original is { } original
                    ? Linked($"{Sender(original)}: {Start(original)}", original, "Show the message this answers")
                    : Ui.Text("Answers a message that is not here", "Secondary", 12),
            }.With(Border.BorderBrushProperty, "Muted"));
        if (message.Text == null || !isPlain)
            words.Children.Add(Ui.Text(message.Kind == MessageKind.Unsupported && message.Media != null ? "File" : message.Kind.Title(), "Secondary"));
        if (message.Text != null)
            words.Children.Add(new SelectableTextBlock { Text = message.Text, FontSize = 14, TextWrapping = TextWrapping.Wrap }
                .With(TextBlock.ForegroundProperty, "Text"));
        if (message.Media is { } media) words.Children.Add(MediaView(message, media, loads));
        if (message.Reactions is { } reactions) words.Children.Add(Ui.Text(reactions, "Secondary", 12).Named("Reactions: " + reactions));
        foreach (var answer in links.Answers)
            words.Children.Add(Linked($"Answered by {Sender(answer)}, {Ui.Full(AppleTime.Date(answer.SentAt))}", answer, "Show the answer"));

        var stamp = Ui.Stamp(Ui.Full(AppleTime.Date(message.SentAt)), isHit ? "Text" : "Muted");
        var sender = Ui.Line(message.IsFromMe ? "You" : message.SenderName ?? "", message.IsFromMe ? "Secondary" : "Text", true);
        stamp.VerticalAlignment = sender.VerticalAlignment = VerticalAlignment.Top;
        stamp.Margin = new Thickness(0, 2, 0, 0);
        var grid = Ui.Columns("150,130,*", stamp, sender, words);
        grid.ColumnSpacing = 12;
        var row = new Border { Padding = new Thickness(24, 4), Child = grid };
        return isHit ? row.With(Border.BackgroundProperty, "Raised") : row;
    }

    /// The text is enough without the kind before it.
    static bool IsPlain(ArchivedMessage message) => message.Kind is MessageKind.Text or MessageKind.Link or MessageKind.Call;

    static string Sender(ArchivedMessage message) => message.IsFromMe ? "You" : message.SenderName ?? "Unknown member";

    /// The start of the text, or what it is when it has none.
    static string Start(ArchivedMessage message)
    {
        if (message.Text is not { } text) return message.Kind.Title();
        var start = text.Length > 200 ? text[..(char.IsHighSurrogate(text[199]) ? 199 : 200)] : text;
        return IsPlain(message) ? start : $"{message.Kind.Title()}  {start}";
    }

    /// One line that leads to the other end of a reply.
    Button Linked(string words, ArchivedMessage other, string hint)
    {
        var line = Ui.Line(words, "Secondary");
        line.FontSize = 12;
        var button = Ui.Button("", () => Show(other.Id, true)).Named($"{hint}. {words}");
        (button.Content, button.Padding, button.Background, button.Cursor) = (line, new Thickness(0), Brushes.Transparent, new Cursor(StandardCursorType.Hand));
        ToolTip.SetTip(button, hint);
        return button;
    }

    // Photos and other files. They are read from the backup when shown.

    Control MediaView(ArchivedMessage message, MediaFile media, List<Func<Task>> loads)
    {
        var place = new ContentControl { HorizontalAlignment = HorizontalAlignment.Left, Content = Save(message, media) };
        if (message.Kind is not (MessageKind.Photo or MessageKind.Sticker)) return place;
        loads.Add(async () =>
        {
            var (picture, isMissing) = await Task.Run(() => Picture(media, 240));
            if (isMissing) place.Content = Ui.Text("The file is no longer in the backup", "Secondary");
            if (picture == null) return;
            var button = Ui.Button("", () => ShowPicture(message, media)).Named("Show photo");
            (button.Padding, button.Background) = (new Thickness(0), Brushes.Transparent);
            button.Content = new Image { Source = picture, MaxWidth = 160, MaxHeight = 120 };
            place.Content = button;
        });
        return place;
    }

    /// No picture when the format is one that cannot be shown. The file can then still be saved.
    (Bitmap? Picture, bool IsMissing) Picture(MediaFile media, int? width)
    {
        byte[] data;
        try { data = media.Read(roots); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ImportException) { return (null, true); }
        try
        {
            using var stream = new MemoryStream(data);
            return (width is { } w ? Bitmap.DecodeToWidth(stream, w) : new Bitmap(stream), false);
        }
        catch (Exception) { return (null, false); } // The decoder has no common error type.
    }

    async Task ShowPicture(ArchivedMessage message, MediaFile media)
    {
        var (picture, _) = await Task.Run(() => Picture(media, null));
        if (picture == null) return;
        var buttons = Ui.Row(8, Save(message, media), Ui.Button("Close", CloseLayer, true));
        buttons.HorizontalAlignment = HorizontalAlignment.Right;
        buttons.Margin = new Thickness(0, 0, 0, 12);
        DockPanel.SetDock(buttons, Dock.Top);
        ShowLayer(new DockPanel { Margin = new Thickness(24), Children = { buttons, new Image { Source = picture, StretchDirection = StretchDirection.DownOnly } } });
    }

    StackPanel Save(ArchivedMessage message, MediaFile media)
    {
        var problem = Ui.Text("", "Problem");
        return Ui.Row(8, Ui.Button("Save a copy", async () =>
        {
            problem.Text = "";
            if (TopLevel.GetTopLevel(this)?.StorageProvider is not { } storage) return;
            var name = $"{message.Kind.Title()} {AppleTime.Date(message.SentAt).ToLocalTime():yyyy-MM-dd HH.mm}";
            var file = await storage.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                SuggestedFileName = media.Ending == "" ? name : $"{name}.{media.Ending}", DefaultExtension = media.Ending,
            });
            if (file == null) return;
            try
            {
                var data = await Task.Run(() => media.Read(roots));
                await using var stream = await file.OpenWriteAsync();
                stream.SetLength(0);
                await stream.WriteAsync(data);
            }
            catch (Exception) { problem.Text = "The file could not be saved. It may no longer be in the backup"; }
        }), problem);
    }

    // Layers over the page

    void ShowLayer(Control content)
    {
        CloseLayer();
        layers.Children[0].IsEnabled = false;
        layers.Children.Add(new Border { Child = content }.With(Border.BackgroundProperty, "Background"));
        Dispatcher.UIThread.Post(() => content.Focus());
    }

    void CloseLayer()
    {
        if (layers.Children.Count > 1) layers.Children.RemoveAt(1);
        layers.Children[0].IsEnabled = true;
        text.Focus();
    }

    void ShowMembers(ArchivedChat chat)
    {
        var members = store.Members(chat.Id);
        var rows = Ui.Column(8);
        foreach (var member in members)
        {
            var isNamed = member.PhoneNumber != member.Name;
            rows.Children.Add(Ui.Columns("*,Auto", Ui.Line(isNamed ? member.Name : "No name", isNamed ? "Text" : "Secondary"),
                new SelectableTextBlock { Text = member.PhoneNumber ?? "Number hidden", FontFamily = Ui.Mono, FontSize = 12 }
                    .With(TextBlock.ForegroundProperty, "Secondary")));
        }
        var title = Ui.Line(chat.Name, medium: true);
        title.FontSize = 20;
        var page = Ui.Column(16, title,
            Ui.Text(members.Count == 0 ? "No members here yet. Import this chat again to add them"
                : $"{(members.Count == 1 ? "1 member" : $"{Ui.Count(members.Count)} members")}. People who have left can be included", "Secondary"),
            rows, Ui.Row(8, Ui.Button("Done", CloseLayer, true)));
        (page.Margin, page.Width, page.HorizontalAlignment) = (new Thickness(24), 480, HorizontalAlignment.Left);
        ShowLayer(new ScrollViewer { Content = page });
    }

    internal void ShowPhones()
    {
        var rows = Ui.Column(12);
        foreach (var item in store.Phones())
        {
            var row = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
            void Ask()
            {
                var count = store.Chats(item.Id).Sum(c => c.MessageCount);
                row.Content = Ui.Column(8,
                    Ui.Text($"Delete the history of {item.Title()}?", medium: true),
                    Ui.Text($"{Ui.Count(count)} messages are deleted from this PC. The phone is not changed", "Secondary"),
                    Ui.Row(8, Ui.Button("Delete history", Delete), Ui.Button("Cancel", Rest, true)));
            }
            async Task Delete()
            {
                row.Content = Ui.Text("Deleting", "Secondary");
                try { await Task.Run(() => store.DeletePhone(item.Id)); }
                catch (ImportException)
                {
                    row.Content = Ui.Text("The history could not be deleted. Close the app and try again", "Problem");
                    return;
                }
                CloseLayer();
                if (store.Phones().Count == 0) { import(); return; }
                FillPhones();
                await Update();
            }
            void Rest()
            {
                var stamp = Ui.Stamp(Ui.Full(AppleTime.Date(item.LastImport)));
                stamp.Margin = new Thickness(12, 0);
                row.Content = Ui.Columns("*,Auto,Auto", Ui.Line(item.Title()), stamp, Ui.Button("Delete history", Ask));
            }
            Rest();
            rows.Children.Add(row);
        }
        var page = Ui.Column(16, Ui.Text("Phones", size: 20, medium: true), rows,
            Ui.Row(8, Ui.Button("Import again", import), Ui.Button("Done", CloseLayer, true)));
        (page.Margin, page.Width, page.HorizontalAlignment) = (new Thickness(24), 680, HorizontalAlignment.Left);
        ShowLayer(new ScrollViewer { Content = page });
    }
}
