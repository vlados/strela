using System.Windows;

namespace Strela;

public partial class App : Application
{
    private SingleInstance? instance;
    private Task? listener;

    public App()
    {
        if (Environment.GetCommandLineArgs().Contains("--smoke-test") && Settings.Offline &&
            !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("STRELA_DATA_DIR")) &&
            !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("STRELA_DOWNLOAD_DIR")))
            AppDomain.CurrentDomain.UnhandledException += (_, e) =>
            {
                System.IO.Directory.CreateDirectory(Settings.DataDir);
                System.IO.File.WriteAllText(System.IO.Path.Combine(Settings.DataDir, "result.json"),
                    System.Text.Json.JsonSerializer.Serialize(new { ok = false, error = e.ExceptionObject.ToString() }));
            };
    }

    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        if (e.Args.Contains("--smoke-test"))
        {
            Shutdown(await SmokeTest.Run());
            return;
        }
        instance = new SingleInstance();
        if (!instance.IsFirst)
        {
            try { await instance.Forward(e.Args); }
            catch (Exception ex)
            {
                MessageBox.Show("Не успях да предам файла на работещата Strela.\n" + ex.Message, "Strela");
                Shutdown(1);
                return;
            }
            Shutdown();
            return;
        }
        var window = new MainWindow(Settings.Load());
        MainWindow = window;
        instance.Received += args => Dispatcher.InvokeAsync(() =>
        {
            if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
            window.Show();
            window.Activate();
            window.Receive(args);
        });
        listener = instance.Listen();
        window.Receive(e.Args);
        window.Show();
        await window.Start();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        instance?.Dispose();
        base.OnExit(e);
    }
}
