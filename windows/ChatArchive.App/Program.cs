using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using ChatArchive.Core;

namespace ChatArchive.App;

static class Program
{
    [STAThread]
    static void Main(string[] args) =>
        AppBuilder.Configure<App>().UsePlatformDetect().StartWithClassicDesktopLifetime(args);
}

public sealed class App : Application
{
    /// Held for as long as the app runs. A second copy would delete the first one's working files.
    static Mutex? onlyOne;

    public override void Initialize()
    {
        var theme = new FluentTheme();
        theme.Palettes[ThemeVariant.Light] = new ColorPaletteResources { Accent = Color.Parse("#2B4C7E"), RegionColor = Color.Parse("#FFFFFF") };
        theme.Palettes[ThemeVariant.Dark] = new ColorPaletteResources { Accent = Color.Parse("#8FB2E3"), RegionColor = Color.Parse("#1A1B1D") };
        Styles.Add(theme);
        Resources.ThemeDictionaries[ThemeVariant.Light] = Ui.Colours("#FFFFFF", "#F5F5F4", "#1C1D1F", "#5A5C61", "#6B6D72", "#A3332B", "#FFFFFF");
        Resources.ThemeDictionaries[ThemeVariant.Dark] = Ui.Colours("#1A1B1D", "#222326", "#ECECEA", "#A9ABB0", "#8E9096", "#E58A82", "#1A1B1D");
    }

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop) desktop.MainWindow = Start();
        base.OnFrameworkInitializationCompleted();
    }

    static Window Start()
    {
        onlyOne = new Mutex(true, "local.chat-archive", out var isFirst);
        if (!isFirst) return Message("Chat Archive is already open");
        var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Chat Archive");
        try
        {
            var store = new ArchiveStore(Path.Combine(folder, "Archive"));
            var service = new ImportService(store, Path.Combine(folder, "Work"));
            service.Discard();
            return new MainWindow(store, service, BackupLocator.DefaultRoots());
        }
        catch (NewerArchiveException) { return Message("Your chats were saved by a newer version of Chat Archive. Open them with that version"); }
        catch (Exception) { return Message("Your saved chats could not be opened. Restart the PC and try again"); }
    }

    static Window Message(string text) => new()
    {
        Title = "Chat Archive", Width = 420, Height = 160, CanResize = false,
        WindowStartupLocation = WindowStartupLocation.CenterScreen,
        Content = new Border { Padding = new Thickness(24), Child = Ui.Text(text) },
    };
}
