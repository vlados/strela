using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using Microsoft.Win32;

namespace Strela;

public partial class MainWindow : Window
{
    private readonly Settings settings;
    private readonly ObservableCollection<Torrent> torrents = [];
    private readonly ObservableCollection<PendingAdd> pending = [];
    private readonly CancellationTokenSource lifetime = new();
    private readonly List<string> queued = [];
    private readonly HashSet<string> pendingSources = new(StringComparer.OrdinalIgnoreCase);
    private readonly SemaphoreSlim pollGate = new(1);
    private Details? details;
    private int? detailsTorrentId;
    private bool ready, closing, stopped;
    private int polls;
    private string filter = "all";
    private string search = "";

    public MainWindow(Settings settings)
    {
        this.settings = settings;
        InitializeComponent();
        TorrentList.ItemsSource = torrents;
        CollectionViewSource.GetDefaultView(torrents).Filter = Matches;
        PendingList.ItemsSource = pending;
        TorrentList.PreviewMouseRightButtonDown += (_, e) =>
        {
            var item = ItemsControl.ContainerFromElement(TorrentList, e.OriginalSource as DependencyObject) as ListBoxItem;
            if (item != null && !item.IsSelected) { TorrentList.SelectedItem = item.DataContext; item.Focus(); }
        };
        PreviewKeyDown += (_, e) =>
        {
            if (Keyboard.Modifiers != ModifierKeys.Control) return;
            if (e.Key == Key.O) { Open_Click(this, new()); e.Handled = true; }
            if (e.Key == Key.N) { Add_Click(this, new()); e.Handled = true; }
            if (e.Key == Key.F) { SearchBox.Focus(); e.Handled = true; }
        };
    }

    public async Task Start()
    {
        try
        {
            await Engine.Start(settings);
            ready = true;
            ActionsPanel.IsEnabled = true;
        }
        catch (Exception ex)
        {
            StatusText.Text = "Ядрото не стартира";
            Notice(ex.Message);
            return;
        }
        await Guard(() => Refresh());
        foreach (var source in queued.ToArray()) AddSource(source, settings.DownloadDir, false);
        queued.Clear();
        _ = Poll();
    }

    private async Task Poll()
    {
        while (!lifetime.IsCancellationRequested)
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(IsVisible && WindowState != WindowState.Minimized ? 1 : 4), lifetime.Token);
                await Refresh();
            }
            catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { return; }
            catch (Exception ex) { if (!closing) Notice(ex.Message); }
        }
    }

    internal async Task Refresh(bool waitForGate = false)
    {
        if (waitForGate) await pollGate.WaitAsync();
        else if (!await pollGate.WaitAsync(0)) return;
        try
        {
            var snapshot = await Engine.Call<Snapshot>(new { cmd = "snapshot" });
            if (closing) return;
            var alive = snapshot.Torrents.Select(t => t.Id).ToHashSet();
            foreach (var gone in torrents.Where(t => !alive.Contains(t.Id)).ToList()) torrents.Remove(gone);
            foreach (var next in snapshot.Torrents.OrderBy(t => t.Id))
            {
                var existing = torrents.FirstOrDefault(t => t.Id == next.Id);
                if (existing == null) torrents.Add(next); else existing.Update(next);
            }
            CollectionViewSource.GetDefaultView(torrents).Refresh();
            EmptyText.Visibility = TorrentList.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            StatusText.Text = $"{torrents.Count} торента";
            DownText.Text = "↓ " + Fmt.Speed(snapshot.Session.DownBps);
            UpText.Text = "↑ " + Fmt.Speed(snapshot.Session.UpBps);
            NetworkText.Text = $"{snapshot.Session.PeersLive} пиъра" +
                (snapshot.Session.DhtNodes is int nodes ? $" · DHT {nodes}" : "");
            polls++;
            await RefreshDetails();
        }
        finally { pollGate.Release(); }
    }

    private async Task RefreshDetails()
    {
        var selected = TorrentList.SelectedItem as Torrent;
        var selection = TorrentList.SelectedItems.Cast<Torrent>().ToList();
        PauseButton.IsEnabled = RemoveButton.IsEnabled = selection.Count > 0;
        PauseButton.Content = selection.Count > 0 && selection.All(t => t.State == "paused") ? "Продължи" : "Пауза";
        DetailTitle.Text = selected?.DisplayName ?? "Детайли";
        DetailStatus.Text = selected == null ? "" : selected.Status + " · " + selected.PercentText;
        if (selected == null)
        {
            details = null; detailsTorrentId = null; FilesList.ItemsSource = null; PeersList.ItemsSource = null;
            GeneralText.Text = "Избери торент, за да видиш детайлите.";
            return;
        }
        var id = selected.Id;
        if (detailsTorrentId != id)
        {
            details = null; detailsTorrentId = null;
            FilesList.ItemsSource = null; PeersList.ItemsSource = null;
        }
        GeneralText.Text = $"ИЗТЕГЛЕНИ\n{Fmt.Bytes(selected.ProgressBytes)} от {Fmt.Bytes(selected.TotalBytes)}\n\n" +
            $"КАЧЕНИ\n{Fmt.Bytes(selected.UploadedBytes)}\n\n" +
            $"СКОРОСТ\n↓ {Fmt.Speed(selected.DownBps)}   ↑ {Fmt.Speed(selected.UpBps)}\n\n" +
            $"ПИЪРИ\n{selected.PeersLive} свързани · {selected.PeersSeen} открити\n\n" +
            $"ПАПКА\n{selected.OutputFolder}\n\nХЕШ\n{selected.InfoHash}" +
            (selected.Error == null ? "" : $"\n\nГРЕШКА\n{selected.Error}");
        try
        {
            var nextDetails = await Engine.Call<Details>(new { cmd = "details", id });
            var peers = await Engine.Call<List<Peer>>(new { cmd = "peers", id });
            if (TorrentList.SelectedItem is not Torrent current || current.Id != id || closing) return;
            details = nextDetails;
            detailsTorrentId = id;
            if (details.Files is { } files)
                for (int i = 0; i < files.Count; i++)
                {
                    files[i].Index = i;
                    files[i].Progress = i < details.FileProgress.Count ? details.FileProgress[i] : 0;
                }
            FilesList.ItemsSource = details.Files;
            PeersList.ItemsSource = peers;
        }
        catch (InvalidOperationException) { }
    }

    private bool Matches(object item)
    {
        if (item is not Torrent t) return false;
        if (!t.DisplayName.Contains(search, StringComparison.CurrentCultureIgnoreCase)) return false;
        return filter switch
        {
            "downloading" => t.State == "initializing" || t.State == "live" && !t.Finished,
            "seeding" => t.State == "live" && t.Finished,
            "finished" => t.Finished, "paused" => t.State == "paused", "error" => t.State == "error", _ => true
        };
    }

    private void Filter_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (Filters?.SelectedItem is ListBoxItem item) filter = item.Tag?.ToString() ?? "all";
        if (TorrentList?.ItemsSource != null) CollectionViewSource.GetDefaultView(torrents).Refresh();
    }
    private void Search_Changed(object sender, TextChangedEventArgs e)
    {
        search = SearchBox?.Text.Trim() ?? "";
        if (TorrentList?.ItemsSource != null) CollectionViewSource.GetDefaultView(torrents).Refresh();
    }
    private async void Torrent_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (ready && !closing) await Guard(RefreshDetails);
    }

    public void Receive(string[] args)
    {
        var sources = args.Where(s => s.StartsWith("magnet:?", StringComparison.OrdinalIgnoreCase) ||
            s.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase) && File.Exists(s)).Distinct().ToList();
        if (!ready) { queued.AddRange(sources); return; }
        foreach (var source in sources) AddSource(source, settings.DownloadDir, false);
    }

    internal void AddSource(string source, string folder, bool paused)
    {
        source = source.Trim();
        if (source.Length == 0 || !pendingSources.Add(source)) return;
        var item = new PendingAdd { Title = source.StartsWith("magnet:", StringComparison.OrdinalIgnoreCase)
            ? "Magnet връзка" : Path.GetFileName(source) };
        pending.Add(item);
        _ = Add();
        async Task Add()
        {
            try
            {
                var initial = (Environment.GetEnvironmentVariable("STRELA_INITIAL_PEERS") ?? "")
                    .Split(',', StringSplitOptions.RemoveEmptyEntries);
                await Engine.Call(new { cmd = "add", source, output_folder = folder, paused,
                    request_id = item.Id, initial_peers = initial }, waitForMetadata: true);
                await Refresh();
            }
            catch (Exception ex) { if (ex.Message != "cancelled" && !closing) Notice(ex.Message); }
            finally { pending.Remove(item); pendingSources.Remove(source); }
        }
    }

    private void Add_Click(object sender, RoutedEventArgs e)
    {
        if (!ready) return;
        var dialog = new AddDialog(settings.DownloadDir) { Owner = this };
        if (dialog.ShowDialog() == true) AddSource(dialog.Source, dialog.Folder, dialog.Paused);
    }
    private void Open_Click(object sender, RoutedEventArgs e)
    {
        if (!ready) return;
        var dialog = new OpenFileDialog { Filter = "Торент файлове (*.torrent)|*.torrent", Multiselect = true };
        if (dialog.ShowDialog(this) == true) Receive(dialog.FileNames);
    }
    private async void Pause_Click(object sender, RoutedEventArgs e) => await Guard(async () =>
    {
        var selected = TorrentList.SelectedItems.Cast<Torrent>().ToList();
        var command = selected.All(t => t.State == "paused") ? "resume" : "pause";
        foreach (var t in selected) await Engine.Call(new { cmd = command, id = t.Id });
        await Refresh();
    });
    private async void Remove_Click(object sender, RoutedEventArgs e)
    {
        var selected = TorrentList.SelectedItems.Cast<Torrent>().ToList();
        if (selected.Count == 0) return;
        var dialog = new RemoveDialog(selected.Count) { Owner = this };
        if (dialog.ShowDialog() != true) return;
        await Guard(async () =>
        {
            foreach (var t in selected) await Engine.Call(new { cmd = "remove", id = t.Id, delete_files = dialog.DeleteFiles });
            await Refresh();
        });
    }
    private async void CancelAdd_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string id }) await Guard(() => Engine.Call(new { cmd = "cancel_add", request_id = id }));
    }
    private async void File_Click(object sender, RoutedEventArgs e)
    {
        if (sender is CheckBox check) await SetFileIncluded(check);
    }
    internal async Task SetFileIncluded(CheckBox check)
    {
        if (check.Tag is not TorrentFile file || details?.Files is not { } files ||
            TorrentList.SelectedItem is not Torrent t || detailsTorrentId != t.Id || !files.Contains(file)) return;
        file.Included = check.IsChecked == true;
        var included = files.Where(f => f.Included).Select(f => f.Index).ToArray();
        if (included.Length == 0) { file.Included = true; check.IsChecked = true; return; }
        await Guard(async () => { await Engine.Call(new { cmd = "set_files", id = t.Id, files = included }); await RefreshDetails(); });
    }
    private void Reveal_Click(object sender, RoutedEventArgs e)
    {
        if (TorrentList.SelectedItem is Torrent t) Shell(t.OutputFolder);
    }
    private void CopyMagnet_Click(object sender, RoutedEventArgs e)
    {
        if (TorrentList.SelectedItems.Count > 0) Clipboard.SetText(string.Join(Environment.NewLine, TorrentList.SelectedItems.Cast<Torrent>().Select(t => t.Magnet)));
    }
    private void Torrent_DoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (ItemsControl.ContainerFromElement(TorrentList, e.OriginalSource as DependencyObject) is ListBoxItem)
            Reveal_Click(sender, e);
    }
    private void Torrent_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Delete) { Remove_Click(sender, e); e.Handled = true; }
    }
    private void More_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { ContextMenu: { } menu } button) { menu.PlacementTarget = button; menu.IsOpen = true; }
    }
    private async void CreateFile_Click(object sender, RoutedEventArgs e)
    {
        var source = new OpenFileDialog { Title = "Избери файл за споделяне" };
        if (source.ShowDialog(this) == true) await Create(source.FileName);
    }
    private async void CreateFolder_Click(object sender, RoutedEventArgs e)
    {
        var source = new OpenFolderDialog { Title = "Избери папка за споделяне" };
        if (source.ShowDialog(this) == true) await Create(source.FolderName);
    }
    private async Task Create(string source)
    {
        var target = new SaveFileDialog { Filter = "Торент (*.torrent)|*.torrent", FileName = Path.GetFileName(source) + ".torrent" };
        if (target.ShowDialog(this) != true) return;
        await Guard(async () => { await Engine.Call(new { cmd = "create", path = source, save_to = target.FileName }); await Refresh(); });
    }
    private async void Settings_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new SettingsDialog(settings) { Owner = this };
        if (dialog.ShowDialog() == true && ready)
            await Guard(() => Engine.Call(new { cmd = "set_limits", download_bps = settings.DownLimitKb * 1000, upload_bps = settings.UpLimitKb * 1000 }));
    }
    private void Window_DragOver(object sender, DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) || e.Data.GetDataPresent(DataFormats.UnicodeText) ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }
    private void Window_Drop(object sender, DragEventArgs e)
    {
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files) Receive(files);
        else if (e.Data.GetData(DataFormats.UnicodeText) is string text && text.StartsWith("magnet:?", StringComparison.OrdinalIgnoreCase)) Receive([text]);
        e.Handled = true;
    }
    private async Task Guard(Func<Task> action)
    {
        if (!ready || closing) return;
        try { await action(); }
        catch (Exception ex) { Notice(ex.Message); }
    }
    private void Notice(string message)
    {
        NoticeText.Text = message.Contains("no way to discover torrent metainfo")
            ? "Не открих пиъри за този торент. Провери връзката с интернет и опитай отново." : message;
        NoticeBar.Visibility = Visibility.Visible;
    }
    private void DismissNotice_Click(object sender, RoutedEventArgs e) => NoticeBar.Visibility = Visibility.Collapsed;
    private static void Shell(string path)
    {
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
        catch (Exception ex) { MessageBox.Show(ex.Message, "Strela"); }
    }
    private async void Window_Closing(object? sender, CancelEventArgs e)
    {
        if (stopped) return;
        e.Cancel = true;
        if (closing) return;
        closing = true; IsEnabled = false; lifetime.Cancel();
        foreach (var item in pending.ToArray())
        {
            try { await Engine.Call(new { cmd = "cancel_add", request_id = item.Id }); }
            catch (Exception) { }
        }
        try
        {
            await pollGate.WaitAsync();
            await Engine.Stop();
        }
        catch (Exception) { }
        stopped = true;
        Close();
        Application.Current.Shutdown();
    }

    internal void FinishTest()
    {
        lifetime.Cancel();
        stopped = true;
        Close();
    }

    internal int TorrentCount => torrents.Count;
    internal void SelectForTest(int id)
    {
        TorrentList.SelectedItem = torrents.First(t => t.Id == id);
        InspectorTabs.SelectedIndex = 2;
    }
}
