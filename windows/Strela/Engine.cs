using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Strela;

internal static class Engine
{
    [DllImport("strela_core", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr strela_start([MarshalAs(UnmanagedType.LPUTF8Str)] string json);
    [DllImport("strela_core", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr strela_call([MarshalAs(UnmanagedType.LPUTF8Str)] string json);
    [DllImport("strela_core", CallingConvention = CallingConvention.Cdecl)]
    private static extern void strela_free(IntPtr value);

    internal static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        PropertyNameCaseInsensitive = true
    };
    private static bool started;

    public static async Task Start(Settings settings)
    {
        await Task.Run(() => Unwrap(strela_start(JsonSerializer.Serialize(settings.EngineConfig(), Json))));
        started = true;
    }

    public static Task<JsonElement> Call(object command, bool waitForMetadata = false)
    {
        JsonElement Run() => Unwrap(strela_call(JsonSerializer.Serialize(command, Json)));
        return waitForMetadata
            ? Task.Factory.StartNew(Run, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default)
            : Task.Run(Run);
    }

    public static async Task<T> Call<T>(object command) =>
        (await Call(command)).Deserialize<T>(Json) ?? throw new InvalidOperationException("Празен отговор от ядрото.");

    public static async Task Stop()
    {
        if (!started) return;
        await Call(new { cmd = "shutdown" });
        started = false;
    }

    private static JsonElement Unwrap(IntPtr pointer)
    {
        if (pointer == IntPtr.Zero) throw new InvalidOperationException("Ядрото не върна отговор.");
        try
        {
            using var document = JsonDocument.Parse(Marshal.PtrToStringUTF8(pointer)!);
            var envelope = document.RootElement;
            if (!envelope.GetProperty("ok").GetBoolean())
                throw new InvalidOperationException(envelope.GetProperty("error").GetString());
            return envelope.GetProperty("data").Clone();
        }
        finally { strela_free(pointer); }
    }
}
