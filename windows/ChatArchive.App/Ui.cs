using System.Globalization;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using ChatArchive.Core;

namespace ChatArchive.App;

/// The Mac design's colours, sizes and wording. Text from chats is only ever set as plain text.
static class Ui
{
    public static readonly FontFamily Mono = new("Cascadia Mono, Consolas, Menlo");

    public static ResourceDictionary Colours(string background, string raised, string text, string secondary, string muted, string problem, string onAccent) => new()
    {
        ["Background"] = Brush.Parse(background), ["Raised"] = Brush.Parse(raised), ["Text"] = Brush.Parse(text), ["Secondary"] = Brush.Parse(secondary),
        ["Muted"] = Brush.Parse(muted), ["Problem"] = Brush.Parse(problem),
        ["Hairline"] = new SolidColorBrush(Color.Parse(text), 0.1),
        // The theme's own names: text on the main button, and the chosen line in a list.
        ["AccentButtonForeground"] = Brush.Parse(onAccent), ["AccentButtonForegroundPointerOver"] = Brush.Parse(onAccent),
        ["AccentButtonForegroundPressed"] = Brush.Parse(onAccent),
        ["SystemControlHighlightListAccentLowBrush"] = new SolidColorBrush(Color.Parse(text), 0.1),
        ["SystemControlHighlightListAccentMediumBrush"] = new SolidColorBrush(Color.Parse(text), 0.1),
        ["SystemControlHighlightListAccentHighBrush"] = new SolidColorBrush(Color.Parse(text), 0.1),
    };

    public static T With<T>(this T control, AvaloniaProperty property, string resource) where T : Control
    {
        control[!property] = new DynamicResourceExtension(resource);
        return control;
    }

    public static T Named<T>(this T control, string name) where T : Control
    {
        AutomationProperties.SetName(control, name);
        return control;
    }

    public static TextBlock Text(string text, string colour = "Text", double size = 14, bool medium = false) =>
        new TextBlock
        {
            Text = text, FontSize = size, FontWeight = medium ? FontWeight.Medium : FontWeight.Normal,
            TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center,
        }.With(TextBlock.ForegroundProperty, colour);

    public static TextBlock Stamp(string text, string colour = "Muted")
    {
        var block = Text(text, colour, 12);
        block.FontFamily = Mono;
        block.TextWrapping = TextWrapping.NoWrap;
        return block;
    }

    /// One line, cut at the end when it does not fit.
    public static TextBlock Line(string text, string colour = "Text", bool medium = false)
    {
        var block = Text(text.ReplaceLineEndings(" "), colour, medium: medium);
        block.TextWrapping = TextWrapping.NoWrap;
        block.TextTrimming = TextTrimming.CharacterEllipsis;
        return block;
    }

    public static Button Button(string text, Func<Task> click, bool primary = false)
    {
        var button = new Button { Content = text };
        if (primary) button.Classes.Add("accent");
        button.Click += async (_, _) => await click();
        return button;
    }

    public static Button Button(string text, Action click, bool primary = false) =>
        Button(text, () => { click(); return Task.CompletedTask; }, primary);

    public static StackPanel Column(double spacing, params Control[] children) => Stack(Orientation.Vertical, spacing, children);
    public static StackPanel Row(double spacing, params Control[] children) => Stack(Orientation.Horizontal, spacing, children);

    static StackPanel Stack(Orientation orientation, double spacing, Control[] children)
    {
        var panel = new StackPanel { Orientation = orientation, Spacing = spacing };
        panel.Children.AddRange(children);
        return panel;
    }

    public static Grid Columns(string widths, params Control[] children)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions(widths) };
        for (var i = 0; i < children.Length; i++) Grid.SetColumn(children[i], i);
        grid.Children.AddRange(children);
        return grid;
    }

    public static Border Panel(Control child) => new Border
    {
        Padding = new Thickness(16), CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), Child = child,
    }.With(Border.BackgroundProperty, "Raised").With(Border.BorderBrushProperty, "Hairline");

    public static Border Rule() => new Border { Height = 1 }.With(Border.BackgroundProperty, "Hairline");

    public static string Count(int number) => number.ToString("N0", CultureInfo.InvariantCulture);
    public static string Day(DateTimeOffset date) => date.ToLocalTime().ToString("d MMM yyyy", CultureInfo.InvariantCulture);
    public static string Full(DateTimeOffset date) => date.ToLocalTime().ToString("d MMM yyyy  HH:mm", CultureInfo.InvariantCulture);

    public static string Title(this WhatsAppVariant variant) => variant == WhatsAppVariant.Personal ? "WhatsApp" : "WhatsApp Business";
    /// The same phone can have both WhatsApp and WhatsApp Business.
    public static string Title(this ArchivedPhone phone) =>
        phone.Variant == WhatsAppVariant.Personal ? phone.Name : $"{phone.Name}, {phone.Variant.Title()}";

    public static string Title(this MessageKind kind) => kind switch
    {
        MessageKind.Text => "Empty message", MessageKind.Voice => "Voice message", MessageKind.GroupEvent => "Group event",
        MessageKind.Gif => "GIF", MessageKind.Deleted => "Message deleted", MessageKind.System => "System message",
        MessageKind.Unsupported => "Unsupported message", // Call and the rest are named as they are.
        _ => kind.ToString(),
    };

    public static string Words(ImportException error) => error.Kind switch
    {
        ImportErrorKind.BackupEncrypted => "This backup is encrypted. Type the password set for encrypting local backups in Apple Devices",
        ImportErrorKind.WrongPassword => "The password is not right. Type the one set for encrypting local backups in Apple Devices",
        ImportErrorKind.ChatsMissing => "WhatsApp is on this phone, but its chats are not in the backup. End-to-end encrypted backup is probably still on",
        ImportErrorKind.WhatsAppNotFound => "WhatsApp was not found in this backup",
        ImportErrorKind.UnfamiliarDatabase => "WhatsApp has changed how it stores chats. Nothing was imported",
        ImportErrorKind.NotEnoughSpace => $"Free up {Math.Ceiling(error.NeededBytes / 1e6):N0} MB on this PC and try again",
        ImportErrorKind.BackupUnfinished => "This backup is not finished. Wait until Apple Devices is done and try again",
        _ => "The backup could not be read. Nothing was imported",
    };
}
