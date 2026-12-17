using System.Diagnostics;
using System.Security.Cryptography;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Strela;

internal static class SmokeTest
{
    public static async Task<int> Run()
    {
        var root = Environment.GetEnvironmentVariable("STRELA_DATA_DIR");
        var downloadRoot = Environment.GetEnvironmentVariable("STRELA_DOWNLOAD_DIR");
        if (!Settings.Offline || string.IsNullOrWhiteSpace(root) || !Path.IsPathFullyQualified(root) ||
            string.IsNullOrWhiteSpace(downloadRoot) || !Path.IsPathFullyQualified(downloadRoot))
        {
            Console.Error.WriteLine("Smoke test requires offline mode and absolute test data/download directories.");
            return 1;
        }
        Directory.CreateDirectory(root);
        MainWindow? window = null;
        Process? seeder = null;
        try
        {
            Application.Current.ThemeMode = ThemeMode.Light;
            var settings = Settings.Load();
            var downloadedFile = Path.Combine(settings.DownloadDir, "Проба с интервали.bin");
            if (File.Exists(downloadedFile)) throw new Exception("Use a fresh test download directory.");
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
            var expectedHash = created.GetProperty("info_hash").GetString();
            await Task.Delay(750);
            await window.Refresh(waitForGate: true);
            if (window.TorrentCount != 1) throw new Exception("Created torrent missing from list.");
            window.SelectForTest(id);
            for (var attempt = 0; attempt < 100; attempt++)
            {
                var checkedState = await Engine.Call<Snapshot>(new { cmd = "snapshot" });
                if (checkedState.Torrents[0].State == "live") break;
                await Task.Delay(100);
            }
            await Engine.Call(new { cmd = "pause", id });
            var paused = await Engine.Call<Snapshot>(new { cmd = "snapshot" });
            if (paused.Torrents[0].State != "paused") throw new Exception("Pause did not persist.");
            await Engine.Call(new { cmd = "resume", id });
            await Engine.Call(new { cmd = "set_limits", download_bps = 500000, upload_bps = 500000 });
            var detail = await Engine.Call<Details>(new { cmd = "details", id });
            if (detail.Files?.Count != 1 || detail.Files[0].Length != data.Length) throw new Exception("File details mismatch.");
            await Engine.Call(new { cmd = "set_files", id, files = new[] { 0 } });
            await window.Refresh(waitForGate: true);
            window.UpdateLayout();
            var bitmap = new RenderTargetBitmap((int)window.ActualWidth, (int)window.ActualHeight, 96, 96, PixelFormats.Pbgra32);
            bitmap.Render(window);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            using (var output = File.Create(Path.Combine(root, "windows-ui.png"))) encoder.Save(output);
            if (new FileInfo(Path.Combine(root, "windows-ui.png")).Length < 1000) throw new Exception("Window render was empty.");
            settings.Save();
            if (Settings.Load().ListenPort != 0) throw new Exception("Settings did not round-trip.");
            var otherSource = Path.Combine(root, "other-seed");
            Directory.CreateDirectory(otherSource);
            await File.WriteAllBytesAsync(Path.Combine(otherSource, "one.bin"), data[..16384]);
            await File.WriteAllBytesAsync(Path.Combine(otherSource, "two.bin"), data[..32768]);
            var other = await Engine.Call(new { cmd = "create", path = otherSource,
                save_to = Path.Combine(root, "other.torrent") });
            var otherId = other.GetProperty("id").GetInt32();
            await window.Refresh(waitForGate: true);
            var oldFiles = (ListBox)window.FindName("FilesList");
            var staleCheck = new CheckBox { Tag = (TorrentFile)oldFiles.Items[0], IsChecked = true };
            // Selection starts an asynchronous details load. A click from the old
            // file view must never change which files the newly selected torrent downloads.
            window.SelectForTest(otherId);
            await window.SetFileIncluded(staleCheck);
            var unchanged = await Engine.Call<Details>(new { cmd = "details", id = otherId });
            if (unchanged.Files?.Count != 2 || unchanged.Files.Any(f => !f.Included))
                throw new Exception("A stale file checkbox changed the newly selected torrent.");
            await Engine.Call(new { cmd = "remove", id = otherId, delete_files = false });
            await Engine.Call(new { cmd = "remove", id, delete_files = false });
            if (!(await Engine.Call<Snapshot>(new { cmd = "snapshot" })).Torrents.All(t => t.Id != id)) throw new Exception("Remove failed.");
            if (!File.Exists(original)) throw new Exception("Remove without delete removed source file.");
            // Exercise the same entry point as a torrent opened from Explorer, with a
            // second process seeding on localhost and all discovery services off.
            var cli = Environment.GetEnvironmentVariable("STRELA_TEST_CLI")
                ?? throw new Exception("STRELA_TEST_CLI is required for the transfer check.");
            var seedConfig = JsonSerializer.Serialize(new
            {
                download_dir = Path.Combine(root, "seed-dl"), data_dir = Path.Combine(root, "seed-state"),
                listen_port = 0, enable_dht = false, enable_upnp = false, enable_lsd = false, enable_trackers = false
            });
            var info = new ProcessStartInfo(cli)
            {
                RedirectStandardInput = true, RedirectStandardOutput = true,
                StandardInputEncoding = new System.Text.UTF8Encoding(false), StandardOutputEncoding = System.Text.Encoding.UTF8,
                UseShellExecute = false, CreateNoWindow = true
            };
            info.ArgumentList.Add(seedConfig);
            seeder = Process.Start(info) ?? throw new Exception("Seeder did not start.");
            await seeder.StandardInput.WriteLineAsync(JsonSerializer.Serialize(new { cmd = "create", path = original, save_to = torrent }));
            await seeder.StandardInput.FlushAsync();
            var reply = await seeder.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(15));
            using var seedReply = JsonDocument.Parse(reply!);
            if (!seedReply.RootElement.GetProperty("ok").GetBoolean()) throw new Exception("Seeder create failed: " + reply);
            await seeder.StandardInput.WriteLineAsync("{\"cmd\":\"snapshot\"}");
            await seeder.StandardInput.FlushAsync();
            var snapshotLine = await seeder.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(10));
            using var seedSnapshot = JsonDocument.Parse(snapshotLine!);
            var seedPort = seedSnapshot.RootElement.GetProperty("data").GetProperty("session").GetProperty("listen_port").GetInt32();
            Environment.SetEnvironmentVariable("STRELA_INITIAL_PEERS", "127.0.0.1:" + seedPort);
            window.Receive([torrent]);
            var deadline = DateTime.UtcNow.AddSeconds(35);
            Torrent? downloaded = null;
            int? transferId = null;
            while (DateTime.UtcNow < deadline)
            {
                var state = await Engine.Call<Snapshot>(new { cmd = "snapshot" });
                var transfer = state.Torrents.SingleOrDefault(t => t.InfoHash == expectedHash);
                transferId ??= transfer?.Id;
                if (transfer?.Id == transferId && transfer?.Finished == true) downloaded = transfer;
                if (downloaded != null) break;
                await Task.Delay(150);
            }
            if (downloaded == null) throw new Exception("Loopback download did not finish.");
            await using (var downloadedStream = new FileStream(downloadedFile, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete))
            {
                var actualHash = await SHA256.HashDataAsync(downloadedStream);
                if (!actualHash.SequenceEqual(SHA256.HashData(data)))
                    throw new Exception("Downloaded data does not match the source.");
            }
            await window.Refresh(waitForGate: true);
            window.SelectForTest(downloaded.Id);
            await Task.Delay(300);
            window.UpdateLayout();
            var transferBitmap = new RenderTargetBitmap((int)window.ActualWidth, (int)window.ActualHeight, 96, 96, PixelFormats.Pbgra32);
            transferBitmap.Render(window);
            var transferPng = new PngBitmapEncoder(); transferPng.Frames.Add(BitmapFrame.Create(transferBitmap));
            using (var output = File.Create(Path.Combine(root, "windows-ui.png"))) transferPng.Save(output);
            Application.Current.ThemeMode = ThemeMode.Dark;
            await Task.Delay(250);
            window.UpdateLayout();
            var darkBitmap = new RenderTargetBitmap((int)window.ActualWidth, (int)window.ActualHeight, 96, 96, PixelFormats.Pbgra32);
            darkBitmap.Render(window);
            var darkPng = new PngBitmapEncoder(); darkPng.Frames.Add(BitmapFrame.Create(darkBitmap));
            using (var output = File.Create(Path.Combine(root, "windows-ui-dark.png"))) darkPng.Save(output);

            // The installed handler must forward arguments to the already-running instance.
            using (var single = new SingleInstance())
            {
                if (!single.IsFirst) throw new Exception("Unexpected other test instance.");
                _ = single.Listen();
                const string magnet = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Проба";
                for (var attempt = 0; attempt < 8; attempt++)
                {
                    var received = new TaskCompletionSource<string[]>(TaskCreationOptions.RunContinuationsAsynchronously);
                    void Receive(string[] args) => received.TrySetResult(args);
                    single.Received += Receive;
                    try
                    {
                        var secondaryInfo = new ProcessStartInfo(Environment.ProcessPath!)
                            { UseShellExecute = false, WorkingDirectory = root };
                        var arguments = new List<string> { magnet, Path.GetFileName(torrent) };
                        if (attempt == 0)
                            arguments.AddRange(Enumerable.Range(0, 48).Select(i => new string('ф', 120) + i + ".torrent"));
                        foreach (var argument in arguments) secondaryInfo.ArgumentList.Add(argument);
                        var expected = arguments.Select(arg => arg == magnet ? arg : Path.GetFullPath(Path.Combine(root, arg))).ToArray();
                        using var secondary = Process.Start(secondaryInfo)!;
                        var forwarded = await received.Task.WaitAsync(TimeSpan.FromSeconds(15));
                        await secondary.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(10));
                        if (!forwarded.SequenceEqual(expected, StringComparer.Ordinal)) throw new Exception("Activation arguments were changed or lost.");
                        if (secondary.ExitCode != 0) throw new Exception("Secondary instance failed.");
                    }
                    finally { single.Received -= Receive; }
                }
            }
            await File.WriteAllTextAsync(Path.Combine(root, "result.json"), JsonSerializer.Serialize(new
            {
                ok = true, checks = new[] { "native-dll", "engine-start", "create-unicode-path", "list", "pause", "resume", "limits", "details", "file-selection", "file-selection-switch-safety", "remove-keeps-file", "settings", "wpf-light-dark-render", "loopback-transfer-sha256", "single-instance-magnet-forwarding", "single-instance-relative-paths", "single-instance-unicode-batch" }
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
        finally
        {
            if (seeder != null)
            {
                try { seeder.StandardInput.Close(); await seeder.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(5)); }
                catch { if (!seeder.HasExited) seeder.Kill(true); }
                seeder.Dispose();
            }
            if (window != null) window.FinishTest();
        }
    }
}
