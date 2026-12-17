using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Strela;

internal static class SmokeTest
{
    public static async Task<int> Run()
    {
        var root = Settings.DataDir;
        Directory.CreateDirectory(root);
        MainWindow? window = null;
        try
        {
            if (!Settings.Offline) throw new Exception("Smoke test requires STRELA_OFFLINE=1.");
            var settings = Settings.Load();
            settings.ListenPort = 0;
            window = new MainWindow(settings);
            window.Show();
            await window.Start();
            var original = Path.Combine(root, "seed", "Проба с интервали.bin");
            Directory.CreateDirectory(Path.GetDirectoryName(original)!);
            var data = new byte[5 * 1024 * 1024];
            new Random(42).NextBytes(data);
            await File.WriteAllBytesAsync(original, data);
            var torrent = Path.Combine(root, "test.torrent");
            var created = await Engine.Call(new { cmd = "create", path = original, save_to = torrent });
            var id = created.GetProperty("id").GetInt32();
            await Task.Delay(750);
            await window.Refresh();
            if (window.TorrentCount != 1) throw new Exception("Created torrent missing from list.");
            window.SelectForTest(id);
            await Engine.Call(new { cmd = "pause", id });
            var paused = await Engine.Call<Snapshot>(new { cmd = "snapshot" });
            if (paused.Torrents[0].State != "paused") throw new Exception("Pause did not persist.");
            await Engine.Call(new { cmd = "resume", id });
            await Engine.Call(new { cmd = "set_limits", download_bps = 500000, upload_bps = 500000 });
            var detail = await Engine.Call<Details>(new { cmd = "details", id });
            if (detail.Files?.Count != 1 || detail.Files[0].Length != data.Length) throw new Exception("File details mismatch.");
            await Engine.Call(new { cmd = "set_files", id, files = new[] { 0 } });
            await window.Refresh();
            window.UpdateLayout();
            var bitmap = new RenderTargetBitmap((int)window.ActualWidth, (int)window.ActualHeight, 96, 96, PixelFormats.Pbgra32);
            bitmap.Render(window);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            using (var output = File.Create(Path.Combine(root, "windows-ui.png"))) encoder.Save(output);
            if (new FileInfo(Path.Combine(root, "windows-ui.png")).Length < 1000) throw new Exception("Window render was empty.");
            settings.Save();
            if (Settings.Load().ListenPort != 0) throw new Exception("Settings did not round-trip.");
            await Engine.Call(new { cmd = "remove", id, delete_files = false });
            if (!(await Engine.Call<Snapshot>(new { cmd = "snapshot" })).Torrents.All(t => t.Id != id)) throw new Exception("Remove failed.");
            if (!File.Exists(original)) throw new Exception("Remove without delete removed source file.");
            await File.WriteAllTextAsync(Path.Combine(root, "result.json"), JsonSerializer.Serialize(new
            {
                ok = true, checks = new[] { "native-dll", "engine-start", "create-unicode-path", "list", "pause", "resume", "limits", "details", "file-selection", "remove-keeps-file", "settings", "wpf-render" }
            }));
            await Engine.Stop();
            return 0;
        }
        catch (Exception ex)
        {
            await File.WriteAllTextAsync(Path.Combine(root, "result.json"), JsonSerializer.Serialize(new { ok = false, error = ex.ToString() }));
            try { await Engine.Stop(); } catch { }
            return 1;
        }
        finally { if (window != null) window.Hide(); }
    }
}
