using System.IO;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;

namespace Strela;

internal sealed class SingleInstance : IDisposable
{
    private const int MaxFrameChars = 262144;
    private readonly string name;
    private readonly Mutex mutex;
    private readonly CancellationTokenSource stop = new();
    public bool IsFirst { get; }
    public event Action<string[]>? Received;

    public SingleInstance()
    {
        var identity = WindowsIdentity.GetCurrent().User?.Value + "|" + Settings.DataDir;
        name = "Strela-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(identity)))[..24];
        mutex = new Mutex(true, @"Local\" + name, out var created);
        IsFirst = created;
    }

    public async Task Forward(string[] args)
    {
        var resolved = args.Select(arg => !arg.StartsWith("magnet:", StringComparison.OrdinalIgnoreCase) &&
            arg.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase) ? Path.GetFullPath(arg) : arg).ToArray();
        var message = JsonSerializer.Serialize(resolved);
        if (message.Length >= MaxFrameChars) throw new InvalidOperationException("Твърде много файлове наведнъж.");
        using var pipe = new NamedPipeClientStream(".", name, PipeDirection.Out, PipeOptions.Asynchronous);
        await pipe.ConnectAsync(5000);
        await using var writer = new StreamWriter(pipe, new UTF8Encoding(false));
        await writer.WriteLineAsync(message);
    }

    public async Task Listen()
    {
        await using var pipe = new NamedPipeServerStream(name, PipeDirection.In, 1,
            PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        while (!stop.IsCancellationRequested)
        {
            try
            {
                await pipe.WaitForConnectionAsync(stop.Token);
                using var reader = new StreamReader(pipe, Encoding.UTF8, true, 4096, leaveOpen: true);
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop.Token);
                timeout.CancelAfter(TimeSpan.FromSeconds(5));
                // Bound the message even if a local process forgets to send a newline.
                var message = new StringBuilder();
                char[] ch = new char[1];
                while (message.Length < MaxFrameChars && await reader.ReadAsync(ch.AsMemory(), timeout.Token) > 0 && ch[0] != '\n')
                    message.Append(ch[0]);
                if (message.Length < MaxFrameChars)
                    Received?.Invoke(JsonSerializer.Deserialize<string[]>(message.ToString()) ?? []);
            }
            catch (Exception e) when (e is IOException or JsonException or OperationCanceledException) { }
            finally { if (pipe.IsConnected) pipe.Disconnect(); }
        }
    }

    public void Dispose()
    {
        stop.Cancel();
        if (IsFirst) mutex.ReleaseMutex();
        mutex.Dispose();
    }
}
