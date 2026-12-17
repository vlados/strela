using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Globalization;
using System.Windows.Media;

namespace Strela;

public class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    protected void Changed([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    protected void AllChanged() => Changed("");
}

public sealed class Torrent : Observable
{
    public int Id { get; set; }
    public string InfoHash { get; set; } = "";
    public string? Name { get; set; }
    public string OutputFolder { get; set; } = "";
    public string State { get; set; } = "";
    public string? Error { get; set; }
    public long ProgressBytes { get; set; }
    public long TotalBytes { get; set; }
    public long UploadedBytes { get; set; }
    public bool Finished { get; set; }
    public long DownBps { get; set; }
    public long UpBps { get; set; }
    public long? EtaSecs { get; set; }
    public int PeersLive { get; set; }
    public int PeersSeen { get; set; }
    public string DisplayName => Name ?? InfoHash;
    public double Percent => TotalBytes > 0 ? Math.Clamp(100d * ProgressBytes / TotalBytes, 0, 100) : 0;
    public string PercentText => Percent >= 100 ? "100%" : $"{Math.Floor(Percent * 10) / 10:0.0}%";
    public string Status => State switch
    {
        "paused" => "На пауза", "error" => "Грешка", "initializing" => "Проверка",
        _ => Finished ? "Споделя се" : "Изтегляне"
    };
    public string Remaining => State switch
    {
        "paused" => "на пауза", "error" => "грешка", "initializing" => "проверка",
        _ => Finished ? "споделя се" : EtaSecs.HasValue ? $"още {Fmt.Time(EtaSecs.Value)}" : PeersLive == 0 ? "чака пиъри" : "изчислява се…"
    };
    public string Subtitle => Error ?? (Finished
        ? $"{Fmt.Bytes(TotalBytes)} · ↑ {Fmt.Speed(UpBps)} · {PeersLive} пиъра"
        : $"{Fmt.Bytes(ProgressBytes)} от {Fmt.Bytes(TotalBytes)} · ↓ {Fmt.Speed(DownBps)} · {PeersLive} пиъра");
    public string Magnet => $"magnet:?xt=urn:btih:{InfoHash}";
    public Brush Accent => State == "error" ? Brushes.IndianRed : State == "paused" ? Brushes.SlateGray : Finished
        ? new SolidColorBrush(Color.FromRgb(60, 160, 115)) : new SolidColorBrush(Color.FromRgb(0, 150, 155));
    public void Update(Torrent next)
    {
        Name = next.Name; InfoHash = next.InfoHash; OutputFolder = next.OutputFolder;
        State = next.State; Error = next.Error; ProgressBytes = next.ProgressBytes;
        TotalBytes = next.TotalBytes; UploadedBytes = next.UploadedBytes; Finished = next.Finished;
        DownBps = next.DownBps; UpBps = next.UpBps; EtaSecs = next.EtaSecs;
        PeersLive = next.PeersLive; PeersSeen = next.PeersSeen;
        AllChanged();
    }
}

public sealed class SessionStats
{
    public long DownBps { get; set; }
    public long UpBps { get; set; }
    public int PeersLive { get; set; }
    public int? DhtNodes { get; set; }
}
public sealed class Snapshot
{
    public List<Torrent> Torrents { get; set; } = [];
    public SessionStats Session { get; set; } = new();
}
public sealed class TorrentFile : Observable
{
    public int Index { get; set; }
    public string Name { get; set; } = "";
    public List<string> Components { get; set; } = [];
    public long Length { get; set; }
    public bool Included { get; set; }
    public long Progress { get; set; }
    public string SizeText => Fmt.Bytes(Length);
    public string ProgressText => Length > 0 ? $"{100d * Progress / Length:0.0}%" : "100%";
}
public sealed class Details
{
    public List<TorrentFile>? Files { get; set; }
    public List<long> FileProgress { get; set; } = [];
    public string OutputFolder { get; set; } = "";
    public string InfoHash { get; set; } = "";
}
public sealed class Peer
{
    public string Addr { get; set; } = "";
    public string? Client { get; set; }
    public string? Kind { get; set; }
    public long FetchedBytes { get; set; }
    public long UploadedBytes { get; set; }
    public string Transfer => $"↓ {Fmt.Bytes(FetchedBytes)}  ↑ {Fmt.Bytes(UploadedBytes)}";
}
public sealed class PendingAdd : Observable
{
    public string Id { get; } = Guid.NewGuid().ToString();
    public string Title { get; init; } = "";
}
public static class Fmt
{
    public static string Bytes(long bytes)
    {
        string[] units = ["B", "kB", "MB", "GB", "TB"];
        double value = Math.Max(0, bytes); int unit = 0;
        while (value >= 1000 && unit < units.Length - 1) { value /= 1000; unit++; }
        return $"{value:0.#} {units[unit]}";
    }
    public static string Speed(long bytes) => Bytes(bytes) + "/s";
    public static string Time(long seconds) => seconds < 60 ? $"{seconds} сек" : seconds < 3600
        ? $"{seconds / 60} мин" : seconds < 86400 ? $"{seconds / 3600} ч {(seconds % 3600) / 60} мин" : $"{seconds / 86400} д";
}
