using System.IO;
using System.Text.Json;
using Microsoft.Win32;

namespace Strela;

public sealed class Settings
{
    public string DownloadDir { get; set; } = DefaultDownloads();
    public int ListenPort { get; set; } = 51413;
    public bool EnableDht { get; set; } = true;
    public bool EnableUpnp { get; set; } = true;
    public bool EnableLsd { get; set; } = true;
    public bool EnableUtp { get; set; }
    public uint DownLimitKb { get; set; }
    public uint UpLimitKb { get; set; }

    public static string DataDir => Environment.GetEnvironmentVariable("STRELA_DATA_DIR") ??
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Strela");
    public static bool Offline => Environment.GetEnvironmentVariable("STRELA_OFFLINE") == "1";
    public static string SettingsFile => Path.Combine(DataDir, "settings.json");

    public static Settings Load()
    {
        Settings settings;
        try { settings = JsonSerializer.Deserialize<Settings>(File.ReadAllText(SettingsFile)) ?? new(); }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { settings = new(); }
        if (Environment.GetEnvironmentVariable("STRELA_DOWNLOAD_DIR") is { Length: > 0 } dir) settings.DownloadDir = dir;
        return settings;
    }

    public void Save()
    {
        Directory.CreateDirectory(DataDir);
        var temp = SettingsFile + ".tmp";
        File.WriteAllText(temp, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
        File.Move(temp, SettingsFile, true);
    }

    public object EngineConfig() => new
    {
        download_dir = DownloadDir, data_dir = Path.Combine(DataDir, "engine"), listen_port = ListenPort,
        enable_dht = !Offline && EnableDht, enable_upnp = !Offline && EnableUpnp,
        enable_lsd = !Offline && EnableLsd, enable_utp = EnableUtp, enable_trackers = !Offline,
        download_limit_bps = checked(DownLimitKb * 1000), upload_limit_bps = checked(UpLimitKb * 1000)
    };

    private static string DefaultDownloads()
    {
        // Respect a Downloads folder redirected by the user or by OneDrive.
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders");
            if (key?.GetValue("{374DE290-123F-4565-9164-39C4925E467B}") is string path)
                return Environment.ExpandEnvironmentVariables(path);
        }
        catch (System.Security.SecurityException) { }
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
    }
}
