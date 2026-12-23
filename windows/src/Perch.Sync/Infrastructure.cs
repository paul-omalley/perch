using System.Diagnostics;
using System.Net;
using System.Text.Json;
using System.Windows;
using Perch.Platform;
using Perch.Sync.Core;

namespace Perch.Sync;

/// <summary>Small settings files in Perch's data folder (the Mac keeps the same ones as JSON too). Never holds a password.</summary>
internal static class JsonFile
{
    private static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web) { WriteIndented = true };

    public static T Load<T>(string path) where T : new()
    {
        try
        {
            if (File.Exists(path)) return JsonSerializer.Deserialize<T>(File.ReadAllText(path), Options) ?? new T();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { Log.Warn("Could not read " + Path.GetFileName(path) + "; starting it fresh."); }
        return new T();
    }

    public static bool Save<T>(string path, T value)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var temp = path + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(value, Options));
            File.Move(temp, path, true);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Warn("Could not save " + Path.GetFileName(path) + ": " + e.Message); return false; }
    }
}

/// <summary>The real HTTP, for <see cref="WebDavClient"/>: no cache, no cookies, and redirects reported rather than followed (a redirected PUT can quietly become a GET, and a redirect from https to http would send the password in the clear).</summary>
internal sealed class HttpClientTransport : IHttpTransport, IDisposable
{
    private readonly HttpClient client;

    public HttpClientTransport()
    {
        var handler = new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false, AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate };
        client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(20) };
    }

    public async Task<HttpResult> PerformAsync(HttpRequestSpec spec, CancellationToken cancel)
    {
        using var request = new HttpRequestMessage(new HttpMethod(spec.Method), spec.Uri);
        request.Headers.TryAddWithoutValidation("Cache-Control", "no-cache");
        foreach (var h in spec.Headers) request.Headers.TryAddWithoutValidation(h.Key, h.Value);
        if (spec.Body != null)
        {
            var content = new ByteArrayContent(spec.Body);
            if (spec.ContentType != null) content.Headers.TryAddWithoutValidation("Content-Type", spec.ContentType);
            request.Content = content;
        }
        try
        {
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseContentRead, cancel).ConfigureAwait(false);
            var body = await response.Content.ReadAsByteArrayAsync(cancel).ConfigureAwait(false);
            var headers = new Dictionary<string, string>();
            foreach (var h in response.Headers) headers[h.Key.ToLowerInvariant()] = string.Join(", ", h.Value);
            foreach (var h in response.Content.Headers) headers[h.Key.ToLowerInvariant()] = string.Join(", ", h.Value);
            if (response.Headers.Location != null) headers["location"] = response.Headers.Location.ToString();
            return new HttpResult((int)response.StatusCode, headers, body);
        }
        catch (TaskCanceledException) when (!cancel.IsCancellationRequested)
        {
            throw new HttpRequestException("the server did not answer in time");
        }
    }

    public void Dispose() => client.Dispose();
}

/// <summary>Plain dialogs for the few moments a page has to ask: a yes or no, a folder, a file, a word.</summary>
internal static class Dialogs
{
    public static bool Confirm(string title, string message) =>
        System.Windows.MessageBox.Show(message, title, System.Windows.MessageBoxButton.OKCancel, System.Windows.MessageBoxImage.Question) == System.Windows.MessageBoxResult.OK;

    public static void Tell(string message, string title = "Perch") =>
        System.Windows.MessageBox.Show(message, title, System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);

    public static void Problem(string message, string title = "That did not work") =>
        System.Windows.MessageBox.Show(message, title, System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Warning);

    public static string? PickFolder(string title, string? start)
    {
        try
        {
            var dialog = new Microsoft.Win32.OpenFolderDialog { Title = title };
            if (!string.IsNullOrEmpty(start) && Directory.Exists(start)) dialog.InitialDirectory = start;
            return dialog.ShowDialog() == true ? dialog.FolderName : null;
        }
        catch (Exception e) { Log.Warn("The folder picker failed: " + e.Message); return null; }
    }

    public static string? PickFile(string title, string filter, string? start)
    {
        try
        {
            var dialog = new Microsoft.Win32.OpenFileDialog { Title = title, Filter = filter, CheckFileExists = true };
            if (!string.IsNullOrEmpty(start) && Directory.Exists(start)) dialog.InitialDirectory = start;
            return dialog.ShowDialog() == true ? dialog.FileName : null;
        }
        catch (Exception e) { Log.Warn("The file picker failed: " + e.Message); return null; }
    }

    /// <summary>Show a file (selected) or a folder in Explorer.</summary>
    public static void Reveal(string path)
    {
        try
        {
            var args = File.Exists(path) ? $"/select,\"{path}\"" : $"\"{path}\"";
            Process.Start(new ProcessStartInfo("explorer.exe", args) { UseShellExecute = true })?.Dispose();
        }
        catch (Exception e) { Log.Warn("Could not open Explorer: " + e.Message); }
    }

    /// <summary>Ask for one line of text (or a passphrase). Null if cancelled. A themed Fluent window, owned by whichever Perch window is active.</summary>
    public static string? Ask(string title, string message, bool secret = false, string? initial = null, string accept = "OK")
    {
        string? result = null;
        var window = new Wpf.Ui.Controls.FluentWindow
        {
            Title = title, SizeToContent = SizeToContent.Height, Width = 460, ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, WindowBackdropType = Wpf.Ui.Controls.WindowBackdropType.Mica,
            ExtendsContentIntoTitleBar = true,
        };
        try
        {
            var owner = Application.Current?.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive && w.IsVisible)
                        ?? (Application.Current?.MainWindow is { IsVisible: true } m ? m : null);
            if (owner != null) window.Owner = owner;
            else window.WindowStartupLocation = WindowStartupLocation.CenterScreen;
        }
        catch (InvalidOperationException) { window.WindowStartupLocation = WindowStartupLocation.CenterScreen; }
        System.Windows.Controls.Control input;
        if (secret) input = new System.Windows.Controls.PasswordBox { Password = initial ?? "" };
        else input = new Wpf.Ui.Controls.TextBox { Text = initial ?? "" };
        string Current() => input is System.Windows.Controls.PasswordBox pb ? pb.Password : ((Wpf.Ui.Controls.TextBox)input).Text;
        var ok = new Wpf.Ui.Controls.Button { Content = accept, Appearance = Wpf.Ui.Controls.ControlAppearance.Primary, MinWidth = 80, Margin = new Thickness(0, 0, 8, 0), IsDefault = true };
        ok.Click += (_, _) => { result = Current(); window.DialogResult = true; };
        var cancel = new Wpf.Ui.Controls.Button { Content = "Cancel", MinWidth = 80, IsCancel = true };
        var buttons = new System.Windows.Controls.StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 16, 0, 0) };
        buttons.Children.Add(ok); buttons.Children.Add(cancel);
        var text = new System.Windows.Controls.TextBlock { Text = message, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 10) };
        text.SetResourceReference(System.Windows.Controls.TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
        var stack = new System.Windows.Controls.StackPanel { Margin = new Thickness(20, 8, 20, 20) };
        stack.Children.Add(text); stack.Children.Add(input); stack.Children.Add(buttons);
        var root = new System.Windows.Controls.Grid();
        root.RowDefinitions.Add(new System.Windows.Controls.RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new System.Windows.Controls.RowDefinition { Height = GridLength.Auto });
        var bar = new Wpf.Ui.Controls.TitleBar { Title = title, ShowMaximize = false, ShowMinimize = false };
        System.Windows.Controls.Grid.SetRow(bar, 0); System.Windows.Controls.Grid.SetRow(stack, 1);
        root.Children.Add(bar); root.Children.Add(stack);
        window.Content = root;
        window.Loaded += (_, _) => { try { input.Focus(); } catch (Exception) { } };
        try { window.ShowDialog(); }
        catch (Exception e) { Log.Warn("The prompt failed: " + e.Message); return null; }
        return result;
    }
}

internal static class AppInfo
{
    /// <summary>Written into backups so a person can see which Perch made them.</summary>
    public static string Version
    {
        get
        {
            var v = System.Reflection.Assembly.GetEntryAssembly()?.GetName().Version?.ToString(3) ?? "2.17.0";
            return v + " (Windows)";
        }
    }
}
