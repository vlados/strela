using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace Strela;

internal static class DialogLayout
{
    public static StackPanel Body(Window window, string title, double width = 510)
    {
        window.Title = title; window.Width = width; window.SizeToContent = SizeToContent.Height;
        window.SetResourceReference(Control.BackgroundProperty, "ApplicationBackgroundBrush");
        window.SetResourceReference(Control.ForegroundProperty, "TextFillColorPrimaryBrush");
        window.ResizeMode = ResizeMode.NoResize; window.WindowStartupLocation = WindowStartupLocation.CenterOwner;
        var body = new StackPanel { Margin = new Thickness(22) };
        body.Children.Add(new TextBlock { Text = title, FontSize = 21, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 16) });
        window.MaxHeight = Math.Max(360, SystemParameters.WorkArea.Height - 32);
        window.Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        return body;
    }
    public static TextBox Field(Panel panel, string label, string value)
    {
        panel.Children.Add(new TextBlock { Text = label, Margin = new Thickness(0, 12, 0, 5) });
        var field = new TextBox { Text = value };
        panel.Children.Add(field);
        return field;
    }
    public static Button Button(Panel panel, string text, Action action)
    {
        var button = new Button { Content = text };
        button.Click += (_, _) => action(); panel.Children.Add(button);
        return button;
    }
    public static void Footer(Panel panel, Window window, string confirm, Action action)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 20, 0, 0) };
        panel.Children.Add(row);
        Button(row, "Отказ", () => window.DialogResult = false).IsCancel = true;
        Button(row, confirm, action).IsDefault = true;
    }
}

public sealed class AddDialog : Window
{
    private readonly TextBox source, folder;
    private readonly CheckBox start;
    public string Source => source.Text.Trim();
    public string Folder => folder.Text.Trim();
    public bool Paused => start.IsChecked != true;
    public AddDialog(string downloadDir)
    {
        var body = DialogLayout.Body(this, "Добавяне на торент");
        source = DialogLayout.Field(body, "Magnet връзка, адрес на .torrent файл или info hash", "");
        source.TextWrapping = TextWrapping.Wrap; source.AcceptsReturn = false; source.MinHeight = 70;
        folder = DialogLayout.Field(body, "Запази в", downloadDir);
        DialogLayout.Button(body, "Избери папка…", () =>
        {
            var picker = new OpenFolderDialog { InitialDirectory = folder.Text };
            if (picker.ShowDialog(this) == true) folder.Text = picker.FolderName;
        });
        start = new CheckBox { Content = "Започни веднага", IsChecked = true, Margin = new Thickness(2, 14, 0, 0) };
        body.Children.Add(start);
        DialogLayout.Footer(body, this, "Добави", () =>
        {
            if (Source.Length == 0) { source.Focus(); return; }
            if (!Path.IsPathFullyQualified(Folder)) { MessageBox.Show(this, "Избери папка с пълен път.", "Strela"); return; }
            DialogResult = true;
        });
        Loaded += (_, _) => source.Focus();
    }
}

public sealed class RemoveDialog : Window
{
    private readonly CheckBox delete;
    public bool DeleteFiles => delete.IsChecked == true;
    public RemoveDialog(int count)
    {
        var body = DialogLayout.Body(this, "Премахване на торенти", 430);
        body.Children.Add(new TextBlock { Text = $"Премахване на {count} торента от списъка?", TextWrapping = TextWrapping.Wrap });
        delete = new CheckBox { Content = "Изтрий и изтеглените файлове", Margin = new Thickness(0, 18, 0, 6) };
        body.Children.Add(delete);
        body.Children.Add(new TextBlock { Text = "Изтриването на файловете е необратимо.", Opacity = 0.65, FontSize = 11 });
        DialogLayout.Footer(body, this, "Премахни", () =>
        {
            if (DeleteFiles && MessageBox.Show(this, "Сигурен ли си, че искаш да изтриеш файловете от диска?", "Strela",
                MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            DialogResult = true;
        });
    }
}

public sealed class SettingsDialog : Window
{
    private readonly TextBox folder, down, up, port;
    private readonly CheckBox dht, upnp, lsd, utp;
    public SettingsDialog(Settings settings)
    {
        var body = DialogLayout.Body(this, "Настройки", 540);
        folder = DialogLayout.Field(body, "Папка за изтегляния", settings.DownloadDir);
        DialogLayout.Button(body, "Промени папката…", () =>
        {
            var picker = new OpenFolderDialog { InitialDirectory = folder.Text };
            if (picker.ShowDialog(this) == true) folder.Text = picker.FolderName;
        });
        down = DialogLayout.Field(body, "Изтегляне (kB/s, 0 = без ограничение)", settings.DownLimitKb.ToString());
        up = DialogLayout.Field(body, "Качване (kB/s, 0 = без ограничение)", settings.UpLimitKb.ToString());
        port = DialogLayout.Field(body, "Порт (0 = автоматичен, след рестарт)", settings.ListenPort.ToString());
        CheckBox Check(string text, bool enabled)
        {
            var check = new CheckBox { Content = text, IsChecked = enabled, Margin = new Thickness(0, 8, 0, 0) };
            body.Children.Add(check); return check;
        }
        dht = Check("DHT — откриване на пиъри", settings.EnableDht);
        upnp = Check("UPnP — пренасочване на порта", settings.EnableUpnp);
        lsd = Check("Търсене в локалната мрежа", settings.EnableLsd);
        utp = Check("uTP (експериментално)", settings.EnableUtp);
        body.Children.Add(new TextBlock { Text = "Промените в мрежовите услуги се прилагат след рестарт.", FontSize = 11, Opacity = 0.65, Margin = new Thickness(0, 10, 0, 8) });
        DialogLayout.Button(body, "Избери Strela по подразбиране в Windows…", () =>
        {
            var page = OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000)
                ? "ms-settings:defaultapps?registeredAppUser=Strela" : "ms-settings:defaultapps";
            try { Process.Start(new ProcessStartInfo(page) { UseShellExecute = true }); }
            catch (Exception ex) { MessageBox.Show(this, ex.Message, "Strela"); }
        });
        DialogLayout.Footer(body, this, "Запази", () =>
        {
            if (!uint.TryParse(down.Text, out var d) || !uint.TryParse(up.Text, out var u) || d > 4_000_000 || u > 4_000_000 ||
                !int.TryParse(port.Text, out var p) || p < 0 || p > 65535 || !Path.IsPathFullyQualified(folder.Text.Trim()))
            {
                MessageBox.Show(this, "Въведи валидна папка, порт от 0 до 65535 и скорости от 0 до 4000000 kB/s.", "Strela"); return;
            }
            var previous = (settings.DownloadDir, settings.DownLimitKb, settings.UpLimitKb, settings.ListenPort,
                settings.EnableDht, settings.EnableUpnp, settings.EnableLsd, settings.EnableUtp);
            settings.DownloadDir = folder.Text.Trim(); settings.DownLimitKb = d; settings.UpLimitKb = u;
            settings.ListenPort = p; settings.EnableDht = dht.IsChecked == true;
            settings.EnableUpnp = upnp.IsChecked == true; settings.EnableLsd = lsd.IsChecked == true; settings.EnableUtp = utp.IsChecked == true;
            try { settings.Save(); DialogResult = true; }
            catch (Exception ex)
            {
                (settings.DownloadDir, settings.DownLimitKb, settings.UpLimitKb, settings.ListenPort,
                    settings.EnableDht, settings.EnableUpnp, settings.EnableLsd, settings.EnableUtp) = previous;
                MessageBox.Show(this, ex.Message, "Strela");
            }
        });
    }
}
