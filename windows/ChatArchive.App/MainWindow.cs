using Avalonia.Controls;
using Avalonia.Media;
using ChatArchive.Core;

namespace ChatArchive.App;

public sealed class MainWindow : Window
{
    readonly ArchiveStore store;
    readonly ImportService service;
    readonly string[] roots;

    public MainWindow(ArchiveStore store, ImportService service, string[] roots)
    {
        (this.store, this.service, this.roots) = (store, service, roots);
        Title = "Chat Archive";
        (Width, Height, MinWidth, MinHeight) = (1080, 720, 900, 600);
        FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        if (store.Phones().Count == 0) ShowImport();
        else ShowSearch();
    }

    internal void ShowImport() => Content = new ImportPage(service, roots, store.Phones().Count > 0 ? ShowSearch : null, ShowSearch);
    internal void ShowSearch() => Content = new SearchPage(store, roots, ShowImport);
}
