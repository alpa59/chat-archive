using Avalonia;
using Avalonia.Controls;
using Avalonia.Input.Platform;
using Avalonia.Layout;
using Avalonia.Threading;
using ChatArchive.Core;

namespace ChatArchive.App;

/// Instructions and the backups found, then the chats to choose, then the result.
sealed class ImportPage : UserControl
{
    readonly ImportService service;
    readonly string[] roots;
    readonly Action search;
    readonly ContentControl body = new();
    StackPanel found = new();
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(3) };
    readonly Button? back;
    List<BackupInfo>? shown;
    BackupInfo? opened;

    /// `close` is null on a first import, when there is nothing to go back to.
    public ImportPage(ImportService service, string[] roots, Action? close, Action search)
    {
        (this.service, this.roots, this.search) = (service, roots, search);
        back = close == null ? null : Ui.Button("Back to search", () => { service.Discard(); close(); });
        var header = new DockPanel { Margin = new Thickness(24) };
        if (back != null)
        {
            DockPanel.SetDock(back, Dock.Right);
            header.Children.Add(back);
        }
        header.Children.Add(Ui.Text("Import from an iPhone", size: 20, medium: true));
        DockPanel.SetDock(header, Dock.Top);
        Content = new DockPanel { Children = { header, body } };
        timer.Tick += async (_, _) => await LookForBackups();
        ShowGuide();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        timer.Stop();
        base.OnDetachedFromVisualTree(e);
    }

    static ScrollViewer Scroll(params Control[] children)
    {
        var column = Ui.Column(16, children);
        (column.Margin, column.MaxWidth, column.HorizontalAlignment) = (new Thickness(24, 0, 24, 24), 680, HorizontalAlignment.Left);
        return new ScrollViewer { Content = column };
    }

    static Border Instructions(params string[] lines) => Ui.Panel(Ui.Column(8, lines.Select((line, i) =>
        (Control)Ui.Columns("24,*", Ui.Stamp($"{i + 1}"), Ui.Text(line))).ToArray()));

    // Guide

    void ShowGuide()
    {
        (shown, found) = (null, new StackPanel { Spacing = 8 });
        body.Content = Scroll(
            Ui.Text("1  Prepare WhatsApp", medium: true),
            Instructions(
                "On the iPhone, open WhatsApp > Settings > Chats > Chat backup",
                "Set Auto Backup to Off",
                "Turn off End-to-end encrypted backup"),
            Ui.Text("Keep this order. With Auto Backup on and encryption off, WhatsApp could upload your chats to iCloud without its own protection. This app cannot read WhatsApp's settings, so it cannot check them for you.", "Secondary"),
            Ui.Text("2  Back up the iPhone to this PC", medium: true),
            Instructions(
                "Install Apple Devices from the Microsoft Store if it is not on this PC, and open it",
                "Connect the iPhone with a cable, unlock it and tap Trust",
                "Select the iPhone, then General",
                "Choose \u201CBack up all of the data on your iPhone to this computer\u201D",
                "Click Back Up Now and wait until it is done"),
            Ui.Text("Encrypting the backup can be on or off. If it is on, you need its password in the next step", "Secondary"),
            Ui.Text("3  Open the backup", medium: true),
            found);
        timer.Start();
        _ = LookForBackups();
    }

    async Task LookForBackups()
    {
        List<BackupInfo> backups;
        try { backups = await Task.Run(() => BackupLocator.Backups(roots)); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { backups = []; }
        // Left alone when nothing changed, so that a half-typed password stays.
        if (!timer.IsEnabled || (shown != null && shown.SequenceEqual(backups))) return;
        shown = backups;
        found.Children.Clear();
        if (backups.Count == 0) found.Children.Add(Ui.Text("No backup found yet. It appears here by itself when it is made", "Secondary"));
        foreach (var backup in backups) found.Children.Add(BackupRow(backup));
    }

    Border BackupRow(BackupInfo backup)
    {
        var stamp = Ui.Stamp(backup.FinishedAt is { } date ? Ui.Full(date) : "Not finished yet");
        stamp.Margin = new Thickness(12, 0);
        if (backup.FinishedAt == null) return Ui.Panel(Ui.Columns("*,Auto", Ui.Line(backup.DeviceName), stamp));
        if (!backup.IsEncrypted)
            return Ui.Panel(Ui.Columns("*,Auto,Auto", Ui.Line(backup.DeviceName), stamp,
                Ui.Button("Open backup", () => Open(backup, null), true)));

        var password = new TextBox { PasswordChar = '\u2022', PlaceholderText = "Backup password", Width = 280 }.Named("Backup password");
        var open = Ui.Button("Open backup", () => Open(backup, password.Text), true);
        open.IsEnabled = false;
        open.IsDefault = true;
        password.TextChanged += (_, _) => open.IsEnabled = !string.IsNullOrEmpty(password.Text);
        return Ui.Panel(Ui.Column(12, Ui.Columns("*,Auto", Ui.Line(backup.DeviceName), stamp),
            Ui.Text(Ui.Words(new ImportException(ImportErrorKind.BackupEncrypted)), "Secondary"),
            Ui.Row(8, password, open),
            Ui.Text("The password is used for this import only and is not saved", "Secondary")));
    }

    // Work

    async Task Open(BackupInfo backup, string? password)
    {
        opened = backup;
        Busy(Ui.Text("Reading the backup", "Secondary"), new ProgressBar { IsIndeterminate = true, Width = 400 });
        try { ShowChats(await Task.Run(() => service.Prepare(backup, password))); }
        catch (Exception error) { ShowProblem(error); }
        finally { if (back != null) back.IsEnabled = true; }
    }

    void Busy(params Control[] children)
    {
        timer.Stop();
        if (back != null) back.IsEnabled = false;
        body.Content = Scroll(children);
    }

    void ShowProblem(Exception error)
    {
        var problem = error as ImportException ?? ImportException.Unreadable(1);
        var report = DiagnosticReport.Text(problem, opened?.IosVersion, null);
        body.Content = Scroll(Ui.Text(Ui.Words(problem), "Problem"), Ui.Row(8,
            Ui.Button("Try again", ShowGuide, true),
            Ui.Button("Copy error report", async () =>
            {
                if (TopLevel.GetTopLevel(this)?.Clipboard is { } clipboard) await clipboard.SetTextAsync(report);
            })));
    }

    // Chats

    void ShowChats(PreparedImport prepared)
    {
        var boxes = new List<(CheckBox Box, WhatsAppVariant Variant, SourceChat Chat, string Folded)>();
        var import = Ui.Button("Import", () => Import(prepared,
            boxes.Where(b => b.Box.IsChecked == true).GroupBy(b => b.Variant).ToDictionary(g => g.Key, g => g.Select(b => b.Chat.Jid).ToHashSet())), true);
        void Update()
        {
            var count = boxes.Count(b => b.Box.IsChecked == true);
            import.Content = count switch { 0 => "Import", 1 => "Import 1 chat", _ => $"Import {Ui.Count(count)} chats" };
            import.IsEnabled = count > 0;
        }

        var list = new StackPanel();
        foreach (var source in prepared.Sources)
        {
            if (prepared.Sources.Count > 1) list.Children.Add(Ui.Text(source.Variant.Title(), "Muted", 12));
            foreach (var chat in source.Chats)
            {
                var date = Ui.Stamp(chat.LastMessageAt is { } last ? Ui.Day(AppleTime.Date(last)) : "");
                date.Width = 100;
                date.TextAlignment = Avalonia.Media.TextAlignment.Right;
                var box = new CheckBox
                {
                    IsChecked = source.AlreadyImported.Contains(chat.Jid), HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Content = Ui.Columns("*,Auto,Auto", Ui.Line(chat.Name), Ui.Stamp(Ui.Count(chat.MessageCount), "Secondary"), date),
                }.Named($"{chat.Name}, {Ui.Count(chat.MessageCount)} messages");
                box.IsCheckedChanged += (_, _) => Update();
                boxes.Add((box, source.Variant, chat, TextFolding.Fold(chat.Name)));
                list.Children.Add(box);
            }
        }
        Update();

        var filter = new TextBox { PlaceholderText = "Search chats", Width = 280 }.Named("Search chats");
        filter.TextChanged += (_, _) =>
        {
            var wanted = TextFolding.Fold(filter.Text ?? "");
            foreach (var b in boxes) b.Box.IsVisible = b.Folded.Contains(wanted, StringComparison.Ordinal);
        };
        void Set(bool value, WhatsAppVariant? only = null)
        {
            foreach (var b in boxes.Where(b => b.Box.IsVisible && (only == null || b.Variant == only))) b.Box.IsChecked = value;
        }

        var top = Ui.Column(12);
        foreach (var variant in prepared.WithoutChats)
            top.Children.Add(Ui.Text($"{variant.Title()} is on this phone, but its chats are not in the backup. End-to-end encrypted backup is probably still on", "Secondary"));
        top.Children.Add(Ui.Row(8, filter, Ui.Button("Select all", () => Set(true)), Ui.Button("Select none", () => Set(false))));
        if (prepared.Sources.Count > 1)
            foreach (var variant in prepared.Sources.Select(s => s.Variant))
                top.Children.Add(Ui.Columns("288,Auto", Ui.Text(variant.Title()), Ui.Row(8,
                    Ui.Button("Select all", () => Set(true, variant)).Named($"Select all, {variant.Title()}"),
                    Ui.Button("Select none", () => Set(false, variant)).Named($"Select none, {variant.Title()}"))));
        var bottom = Ui.Row(8, import, Ui.Button("Start over", () => { service.Discard(); ShowGuide(); }));
        DockPanel.SetDock(top, Dock.Top);
        DockPanel.SetDock(bottom, Dock.Bottom);
        top.Margin = new Thickness(0, 0, 0, 12);
        bottom.Margin = new Thickness(0, 12, 0, 0);
        body.Content = new DockPanel
        {
            Margin = new Thickness(24, 0, 24, 24), Width = 760, HorizontalAlignment = HorizontalAlignment.Left,
            Children = { top, bottom, Ui.Panel(new ScrollViewer { Content = list }) },
        };
    }

    async Task Import(PreparedImport prepared, Dictionary<WhatsAppVariant, HashSet<string>> chosen)
    {
        var bar = new ProgressBar { Width = 400 }.Named("Importing");
        var label = Ui.Stamp("");
        Busy(Ui.Text("Importing"), bar, label);
        void Progress(int done, int total) => Dispatcher.UIThread.Post(() =>
        {
            (bar.Maximum, bar.Value) = (Math.Max(total, 1), done);
            label.Text = $"{Ui.Count(done)} of {Ui.Count(total)} messages";
        });
        try { ShowResult(await Task.Run(() => service.Run(prepared, chosen, Progress))); }
        catch (Exception error) { ShowProblem(error); }
        finally { if (back != null) back.IsEnabled = true; }
    }

    // Result

    void ShowResult(ImportResult result)
    {
        var (counts, summary) = result;
        static string Messages(int count) => count == 1 ? "1 message" : $"{Ui.Count(count)} messages";
        var reasons = new[]
        {
            (summary.PollVotes, "poll votes"), (summary.StatusUpdates, "status updates"), (summary.WithoutChat, "messages without a chat"),
        }.Where(r => r.Item1 > 0).Select(r => $"{Ui.Count(r.Item1)} {r.Item2}").ToList();
        var lines = new List<Control>
        {
            Ui.Text($"{Messages(summary.Delivered)} imported", medium: true),
            Ui.Text($"{Ui.Count(counts.Added)} new, {Ui.Count(counts.Updated)} changed, {Ui.Count(counts.Unchanged)} already here", "Secondary"),
            Ui.Text($"{Ui.Count(summary.PollVotes + summary.StatusUpdates + summary.WithoutChat)} left out"
                + (reasons.Count > 0 ? ": " + string.Join(", ", reasons) : ""), "Secondary"),
        };
        if (counts.FilesMissing > 0)
            lines.Add(Ui.Text($"Photos and other files not in the backup: {Ui.Count(counts.FilesMissing)}", "Secondary"));
        lines.Add(Ui.Text("Found: " + string.Join(", ", Enum.GetValues<Extra>()
            .Select(e => $"{e.ToString().ToLowerInvariant()} {Ui.Count(summary.Found.GetValueOrDefault(e))}")
            .Append($"group members {Ui.Count(counts.Members)}")), "Secondary"));
        if (summary.CallsWithoutChat > 0)
            lines.Add(Ui.Text($"Calls with someone who has no chat here: {Ui.Count(summary.CallsWithoutChat)}", "Secondary"));
        if (summary.UnknownTypes.Count > 0)
            lines.Add(Ui.Text($"{Messages(summary.UnknownTypes.Values.Sum())} of a type this app does not know, kept with their text ("
                + string.Join(", ", summary.UnknownTypes.OrderBy(t => t.Key).Select(t => $"type {t.Key}: {Ui.Count(t.Value)}")) + ")", "Secondary"));
        body.Content = Scroll(
            Ui.Column(4, lines.ToArray()),
            Ui.Text("4  Put settings back", medium: true),
            Instructions(
                "In WhatsApp > Settings > Chats > Chat backup, turn on End-to-end encrypted backup",
                "Set Auto Backup back to what it was",
                "In Apple Devices, select the iPhone and set its backup back to iCloud if it was",
                "The backup stays on this PC until you delete it in Apple Devices. After that, photos and other files can no longer be shown"),
            Ui.Text("Keep this order, so WhatsApp never uploads your chats without its own protection", "Secondary"),
            Ui.Button("Search your chats", search, true));
    }
}
