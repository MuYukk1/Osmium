using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Osmium.App.Services;
using Osmium.Core.Network;
using Windows.ApplicationModel.DataTransfer;

namespace Osmium.App.Views;

internal sealed partial class ShellAssistanceWindow
{
    private const string Host = "osmium-shell.invalid";
    private const string TerminalAddress = "https://" + Host + "/index.html";
    private readonly TaskCompletionSource _terminalReady = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private static Channel<(byte[]? Data, uint Columns, uint Rows)> CreateInput() =>
        Channel.CreateBounded<(byte[]?, uint, uint)>(64);
    private Channel<(byte[]? Data, uint Columns, uint Rows)> _input = CreateInput();
    private readonly WebView2 _web = new() { Visibility = Visibility.Collapsed };
    private TaskCompletionSource? _rendered;
    private long _sequence;
    private uint _columns = 80, _rows = 24;

    private async Task PrepareTerminalAsync()
    {
        _web.Visibility = Visibility.Visible;
        await _web.EnsureCoreWebView2Async();
        var view = _web.CoreWebView2;
        if (!_terminalReady.Task.IsCompleted)
        {
            view.SetVirtualHostNameToFolderMapping(Host, Path.Combine(AppContext.BaseDirectory, "Assets", "Shell"),
                CoreWebView2HostResourceAccessKind.DenyCors);
            view.Settings.AreDevToolsEnabled = false;
            view.Settings.AreBrowserAcceleratorKeysEnabled = false;
            view.Settings.AreDefaultContextMenusEnabled = false;
            view.NavigationStarting += (_, args) => args.Cancel = args.Uri != TerminalAddress;
            view.FrameNavigationStarting += (_, args) => args.Cancel = true;
            view.NewWindowRequested += (_, args) => args.Handled = true;
            view.PermissionRequested += (_, args) => args.State = CoreWebView2PermissionState.Deny;
            view.WebMessageReceived += Receive;
            view.Navigate(TerminalAddress);
            await _terminalReady.Task.WaitAsync(TimeSpan.FromSeconds(10), _stop.Token);
            Send(new
            {
                type = "localization",
                title = Title,
                label = LocalizationService.GetString("Shell_TerminalLabel"),
                language = LocalizationService.ActiveLanguage
            });
        }
        _web.Focus(FocusState.Programmatic);
    }

    private async void Receive(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (args.Source != TerminalAddress || _stop.IsCancellationRequested) return;
        try
        {
            string raw = args.WebMessageAsJson;
            if (raw.Length > 400000) return;
            using var json = JsonDocument.Parse(raw);
            var message = json.RootElement;
            string? type = message.GetProperty("type").GetString();
            if (type is not ("ready" or "resize") &&
                (_shell == null || message.GetProperty("binding").GetInt32() != _binding)) return;
            switch (type)
            {
                case "ready": _terminalReady.TrySetResult(); break;
                case "rendered":
                    if (message.GetProperty("sequence").GetInt64() == _sequence) _rendered?.TrySetResult();
                    break;
                case "resize":
                    _columns = Math.Clamp(message.GetProperty("cols").GetUInt32(), 2u, 1000u);
                    _rows = Math.Clamp(message.GetProperty("rows").GetUInt32(), 2u, 600u);
                    Enqueue((null, _columns, _rows));
                    break;
                case "input":
                case "binary":
                    string? text = message.GetProperty("text").GetString();
                    if (text is { Length: > 0 and <= 4096 })
                        Enqueue((message.GetProperty("type").GetString() == "binary" ? Convert.FromBase64String(text) :
                            Encoding.UTF8.GetBytes(text), 0, 0));
                    break;
                case "copy":
                    if (message.GetProperty("text").GetString() is { Length: > 0 and <= 131072 } selection)
                    {
                        var data = new DataPackage();
                        data.SetText(selection);
                        Clipboard.SetContent(data);
                    }
                    break;
                case "paste" when _shell != null:
                    await PasteAsync();
                    break;
            }
        }
        catch { }
    }

    private void BuildKeys()
    {
        _keys.Children.Clear();
        void Key(string label, string data) => _keys.Children.Add(ActionButton(label, () =>
        {
            Enqueue((Encoding.UTF8.GetBytes(data), 0, 0));
            _web.Focus(FocusState.Programmatic);
        }));
        Key(Label("Esc"), "\x1b");
        Key(Label("Tab"), "\t");
        Key(Label("UpKey"), "\x1b[A");
        Key(Label("DownKey"), "\x1b[B");
        Key(Label("LeftKey"), "\x1b[D");
        Key(Label("RightKey"), "\x1b[C");
        Key(Label("Interrupt"), "\u0003");
        _keys.Children.Add(ActionButton(Label("Copy"), () => Send(new { type = "copy" })));
        _keys.Children.Add(ActionButton(Label("Paste"), () => _ = PasteAsync()));
        _keys.Children.Add(ActionButton(Label("Clear"), () => Send(new { type = "clear" })));
        void Font(int change)
        {
            _fontSize = Math.Clamp(_fontSize + change, 10, 32);
            Send(new { type = "font", size = _fontSize });
        }
        _keys.Children.Add(ActionButton(Label("ZoomOut"), () => Font(-1)));
        _keys.Children.Add(ActionButton(Label("ZoomIn"), () => Font(1)));
    }

    private async Task PasteAsync()
    {
        var session = _shell;
        if (session == null) return;
        try
        {
            string clipboard = await Clipboard.GetContent().GetTextAsync();
            if (clipboard.Length == 0 || session != _shell) return;
            if (Encoding.UTF8.GetByteCount(clipboard) > 131072)
            {
                _status.Text = Label("TooLong");
                return;
            }
            if (clipboard.Any(char.IsControl) && !await ConfirmAsync("Paste", "PasteConfirm")) return;
            if (session == _shell && !_stop.IsCancellationRequested)
                Send(new { type = "paste", text = clipboard });
        }
        catch { }
    }

    private void Enqueue((byte[]? Data, uint Columns, uint Rows) input)
    {
        if (_shell != null && !_input.Writer.TryWrite(input)) EndTerminal();
    }

    private void Send(object eventData) => _web.CoreWebView2?.PostWebMessageAsJson(JsonSerializer.Serialize(eventData));

    private async Task ReadOutputAsync(RemoteShellSession shell)
    {
        try
        {
            await foreach (var buffer in shell.Output.ReadAllAsync(_stop.Token).ConfigureAwait(false))
            {
                var rendered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                string encoded = Convert.ToBase64String(buffer);
                if (!DispatcherQueue.TryEnqueue(() =>
                {
                    if (_shell != shell) { rendered.TrySetCanceled(); return; }
                    _rendered = rendered;
                    Send(new { type = "output", text = encoded, sequence = ++_sequence });
                })) break;
                await rendered.Task.WaitAsync(TimeSpan.FromSeconds(15), _stop.Token).ConfigureAwait(false);
            }
        }
        catch { }
        finally { DispatcherQueue.TryEnqueue(() => { if (_shell == shell) EndTerminal(); }); }
    }

    private async Task WriteInputAsync(RemoteShellSession shell,
        ChannelReader<(byte[]? Data, uint Columns, uint Rows)> queue)
    {
        try
        {
            await foreach (var input in queue.ReadAllAsync(_stop.Token).ConfigureAwait(false))
            {
                bool written = input.Data is { } bytes
                    ? await shell.WriteAsync(bytes, _stop.Token).ConfigureAwait(false)
                    : await shell.ResizeAsync(input.Columns, input.Rows, _stop.Token).ConfigureAwait(false);
                if (!written)
                {
                    DispatcherQueue.TryEnqueue(() => { if (_shell == shell) EndTerminal(); });
                    return;
                }
            }
        }
        catch { DispatcherQueue.TryEnqueue(() => { if (_shell == shell) EndTerminal(); }); }
    }

    private void EndTerminal()
    {
        if (_shell == null || _stop.IsCancellationRequested) return;
        if (_mapping is PortMappingClient { IsDisconnected: true } && !_legacy)
            _resumeId = _shell.TerminalId;
        StopSession();
        ShowList();
        _status.Text = LocalizationService.GetString("Shell_Disconnected");
    }
}
