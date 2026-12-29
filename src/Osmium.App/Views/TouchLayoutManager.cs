using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Services;
using Osmium.Core.Models;
using Osmium.Core.Services;
using Windows.System;

namespace Osmium.App.Views;

internal sealed partial class TouchLayoutManager : IDisposable
{
    private enum Mode { Owned, Inbox, Market, Mine }

    private readonly AccountService _account;
    private readonly string _userId;
    private readonly ContentControl _body = new();
    private readonly TextBlock _status = new() { TextWrapping = TextWrapping.WrapWholeWords };
    private readonly ProgressBar _progress = new() { Visibility = Visibility.Collapsed };
    private readonly TextBox _search = new() { MaxLength = 80, MinWidth = 185 };
    private readonly TextBox _gameSearch = new() { MaxLength = 80, MinWidth = 175 };
    private readonly ComboBox _modes = new();
    private readonly Button _gameFilter;
    private readonly StackPanel _gameList = new() { Spacing = 4 };
    private readonly StackPanel _filterBar = new() { Orientation = Orientation.Horizontal, Spacing = 8 };
    private readonly Flyout _gamesFlyout = new();
    private readonly Stack<string?> _previous = new();
    private readonly Stack<string?> _previousGames = new();
    private string? _cursor, _next, _gameCursor, _nextGame, _game, _query;
    private string _gameQuery = "";
    private Mode _mode;
    private bool _busy, _loadingGames, _closed;
    private long _revision;

    public FrameworkElement Content { get; }

    public TouchLayoutManager(AccountService account)
    {
        _account = account;
        _userId = account.CurrentUserId;
        _search.PlaceholderText = Tr("Layouts_Search");
        _gameSearch.PlaceholderText = Tr("Layouts_Game");

        _modes.Items.Add(Tr("Layouts_My"));
        _modes.Items.Add(Tr("Layouts_Inbox"));
        _modes.Items.Add(Tr("Layouts_Market"));
        _modes.Items.Add(Tr("Layouts_Mine"));
        _modes.SelectedIndex = 0;
        _modes.SelectionChanged += async (_, _) =>
        {
            if (_modes.SelectedIndex < 0 || _busy) return;
            _mode = (Mode)_modes.SelectedIndex;
            _filterBar.Visibility = _mode == Mode.Market ? Visibility.Visible : Visibility.Collapsed;
            await LoadAsync();
        };
        _gameFilter = new Button { Content = Tr("Layouts_AllGames"), MaxWidth = 145, Flyout = _gamesFlyout };
        _gamesFlyout.Content = new StackPanel
        {
            Spacing = 8,
            Children =
            {
                _gameSearch,
                ActionButton("Layouts_SearchButton", () => LoadGamesAsync(0)),
                new ScrollViewer { Content = _gameList, MaxHeight = 290 }
            }
        };
        _gamesFlyout.Opened += (_, _) => _ = LoadGamesAsync(0);
        _gameSearch.KeyDown += async (_, e) => { if (e.Key == VirtualKey.Enter) await LoadGamesAsync(0); };
        _search.KeyDown += async (_, e) => { if (e.Key == VirtualKey.Enter) await SearchAsync(); };
        _filterBar.Children.Add(_search);
        _filterBar.Children.Add(ActionButton("Layouts_SearchButton", SearchAsync));
        _filterBar.Children.Add(_gameFilter);
        _filterBar.Visibility = Visibility.Collapsed;

        Content = new StackPanel
        {
            MinWidth = 360,
            Spacing = 8,
            Children =
            {
                new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 8,
                    Children = { _modes, ActionButton("Layouts_Refresh", LoadAsync) }
                },
                _filterBar,
                _progress,
                _status,
                new ScrollViewer { Content = _body, MaxHeight = 410 }
            }
        };
    }

    private static string Tr(string key) => LocalizationService.GetString(key);
    private bool Current => !_closed && _account.CurrentUserId == _userId && _account.IsLoggedIn;
    private string ExchangeView => _mode switch
    {
        Mode.Inbox => "inbox",
        Mode.Mine => "mine",
        _ => "market"
    };

    private static TextBlock Line(string? value) => new()
    {
        Text = value ?? "",
        TextWrapping = TextWrapping.WrapWholeWords,
        IsTextSelectionEnabled = true
    };

    private static Button ActionButton(string key, Func<Task> run)
    {
        var button = new Button { Content = Tr(key) };
        button.Click += async (_, _) => await run();
        return button;
    }

    private async Task RunAsync(Func<Task> action)
    {
        if (_busy || !Current) return;
        _busy = true;
        _progress.IsIndeterminate = true;
        _progress.Visibility = Visibility.Visible;
        _status.Text = "";
        _modes.IsEnabled = false;
        Content.IsHitTestVisible = false;
        try { await action(); }
        finally
        {
            _busy = false;
            if (!_closed)
            {
                Content.IsHitTestVisible = true;
                _modes.IsEnabled = true;
                _progress.IsIndeterminate = false;
                _progress.Visibility = Visibility.Collapsed;
                if (!Current)
                {
                    _body.Content = null;
                    _status.Text = Tr("Acc_ErrAuthRequired");
                }
            }
        }
    }

    private void ShowError<T>(AccountApiResult<T> result) =>
        _status.Text = result.Code switch
        {
            4003 => Tr("Layouts_Conflict"),
            4031 => Tr("Layouts_ButtonTextRejected"),
            _ => _account.FormatFriendlyError(result.Code, result.HttpStatusCode, result.RetryAfter)
        };

    private Task SearchAsync()
    {
        if (_busy || !Current) return Task.CompletedTask;
        _query = _search.Text.Trim();
        return LoadAsync();
    }

    public Task LoadAsync() => LoadAsync(0);

    private Task LoadAsync(int direction) => RunAsync(async () =>
    {
        string? cursor = direction > 0 ? _next : direction < 0 ? _previous.Peek() : null;
        var panel = new StackPanel { Spacing = 6 };
        string? next;
        if (_mode == Mode.Owned)
        {
            var response = await _account.GetTouchLayoutsAsync(cursor);
            if (!Current) return;
            if (!response.Ok || response.Data is not { } data) { ShowError(response); return; }
            _revision = data.Revision;
            foreach (var layout in data.Presets)
                AddRow(panel, layout.Name, null, () => ShowOwnedAsync(layout));
            next = data.Next;
        }
        else
        {
            var view = ExchangeView;
            var market = _mode == Mode.Market;
            var response = await _account.GetLayoutExchangeAsync(view, cursor, market ? _query : null, market ? _game : null);
            if (!Current) return;
            if (!response.Ok || response.Data is not { } data) { ShowError(response); return; }
            foreach (var item in data.Items)
            {
                var summary = _mode switch
                {
                    Mode.Market => LocalizationService.Format("Layouts_Engagement", item.Game ?? "", item.Uses, item.Shares),
                    Mode.Mine => Tr(item.Status switch
                    {
                        "published" => "Layouts_Published",
                        "pending" => "Layouts_IconPending",
                        "icon_rejected" => "Layouts_IconUpdateRejected",
                        "unavailable" => "Layouts_IconUnavailable",
                        _ => "Layouts_Rejected"
                    }),
                    _ => null
                };
                AddRow(panel, item.Name, summary, () => ShowSharedAsync(view, item.Id));
            }
            next = data.Next;
        }
        if (direction == 0) _previous.Clear();
        else if (direction > 0) _previous.Push(_cursor);
        else _previous.Pop();
        _cursor = cursor;
        _next = next;
        if (panel.Children.Count == 0) panel.Children.Add(Line(Tr("Layouts_Empty")));
        AddPager(panel, _previous.Count != 0, _next != null, LoadAsync);
        _body.Content = panel;
    });

    private static void AddRow(Panel panel, string title, string? summary, Func<Task> action)
    {
        var label = new StackPanel { Spacing = 3 };
        label.Children.Add(Line(title));
        if (!string.IsNullOrWhiteSpace(summary)) label.Children.Add(Line(summary));
        var button = new Button
        {
            Content = label,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left
        };
        button.Click += async (_, _) => await action();
        panel.Children.Add(button);
    }

    private static void AddPager(Panel panel, bool previous, bool next, Func<int, Task> load)
    {
        if (!previous && !next) return;
        var first = ActionButton("Acc_PreviousPage", () => load(-1));
        var last = ActionButton("Acc_NextPage", () => load(1));
        first.IsEnabled = previous;
        last.IsEnabled = next;
        panel.Children.Add(new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 8, Children = { first, last }
        });
    }

    private async Task LoadGamesAsync(int direction)
    {
        if (_loadingGames || !Current) return;
        _loadingGames = true;
        try
        {
            string? cursor = direction > 0 ? _nextGame : direction < 0 ? _previousGames.Peek() : null;
            var search = direction == 0 ? _gameSearch.Text.Trim() : _gameQuery;
            var response = await _account.GetTouchLayoutGamesAsync(cursor, search);
            if (!Current) return;
            if (!response.Ok || response.Data is not { } page) { ShowError(response); return; }
            if (direction == 0) _previousGames.Clear();
            else if (direction > 0) _previousGames.Push(_gameCursor);
            else _previousGames.Pop();
            _gameQuery = search;
            _gameCursor = cursor;
            _nextGame = page.Next;
            _gameList.Children.Clear();
            AddRow(_gameList, Tr("Layouts_AllGames"), null, () => SelectGameAsync(null));
            foreach (var game in page.Items)
                AddRow(_gameList, game.Name, null, () => SelectGameAsync(game));
            AddPager(_gameList, _previousGames.Count != 0, _nextGame != null, LoadGamesAsync);
        }
        finally { _loadingGames = false; }
    }

    private Task SelectGameAsync(TouchLayoutGame? game)
    {
        _game = game?.Id;
        _gameFilter.Content = game?.Name ?? Tr("Layouts_AllGames");
        _gamesFlyout.Hide();
        return SearchAsync();
    }

    private Task ShowOwnedAsync(CloudTouchLayout layout)
    {
        if (!Current || _busy) return Task.CompletedTask;
        var panel = Detail(layout, layout.Id);
        if (layout.BuiltIn)
        {
            _body.Content = panel;
            return Task.CompletedTask;
        }
        var name = new TextBox { Text = layout.Name, MaxLength = 48, Header = Tr("Layouts_Name") };
        var (delete, confirm) = DeleteControls("Layouts_Delete", "Layouts_DeletePrompt", () => EditAsync(null, layout.Id));
        panel.Children.Add(name);
        var readButtons = AddButtonNameEditor(panel, layout.Buttons);
        panel.Children.Add(new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            Children =
            {
                ActionButton("Acc_SaveBtn", () => name.Text.Trim() is { Length: > 0 } title &&
                    readButtons() is JsonElement buttons
                    ? EditAsync(layout with { Name = title, Buttons = buttons }, null) : Task.CompletedTask),
                delete
            }
        });
        panel.Children.Add(confirm);
        _body.Content = panel;
        return Task.CompletedTask;
    }

    private static (Button Button, StackPanel Confirmation) DeleteControls(
        string label, string prompt, Func<Task> delete)
    {
        var confirmation = new StackPanel { Spacing = 6, Visibility = Visibility.Collapsed };
        confirmation.Children.Add(Line(Tr(prompt)));
        confirmation.Children.Add(ActionButton(label, delete));
        var button = ActionButton(label, () =>
        {
            confirmation.Visibility = confirmation.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
            return Task.CompletedTask;
        });
        return (button, confirmation);
    }

    private async Task EditAsync(CloudTouchLayout? layout, string? removed)
    {
        var edited = false;
        await RunAsync(async () =>
        {
            var response = await _account.ChangeTouchLayoutAsync(_revision, layout, removed);
            if (!Current) return;
            edited = response.Ok;
            if (!edited) ShowError(response);
        });
        if (edited) await LoadAsync();
    }

    private Task ShowSharedAsync(string view, string id) => RunAsync(async () =>
    {
        var response = await _account.GetSharedTouchLayoutAsync(view, id);
        if (!Current) return;
        if (!response.Ok || response.Data is not { Layout: { } layout } item) { ShowError(response); return; }
        var panel = Detail(layout, item.Id);
        if (!string.IsNullOrEmpty(item.Game)) panel.Children.Insert(2, Line(item.Game));
        if (!string.IsNullOrEmpty(item.Description)) panel.Children.Add(Line(item.Description));
        if (view == "mine")
        {
            var (delete, confirmation) = DeleteControls("Layouts_DeleteListing", "Layouts_DeleteListingPrompt", () => DeletePublishedAsync(id));
            panel.Children.Add(delete);
            panel.Children.Add(confirmation);
        }
        else
        {
            var inbox = view == "inbox";
            if (inbox) panel.Children.Add(Line(Tr("Layouts_AcceptPrompt")));
            panel.Children.Add(ActionButton(inbox ? "Layouts_Accept" : "Layouts_Add", () => ImportAsync(view, id)));
        }
        _body.Content = panel;
    });

    private async Task DeletePublishedAsync(string id)
    {
        var deleted = false;
        await RunAsync(async () =>
        {
            var response = await _account.DeletePublishedTouchLayoutAsync(id);
            if (!Current) return;
            deleted = response.Ok;
            if (!deleted) ShowError(response);
        });
        if (!deleted) return;
        await LoadAsync();
        if (Current) _status.Text = Tr("Layouts_ListingDeleted");
    }

    private async Task ImportAsync(string view, string id)
    {
        var imported = false;
        await RunAsync(async () =>
        {
            var response = await _account.ImportTouchLayoutAsync(view, id);
            if (!Current) return;
            imported = response.Ok;
            if (!imported) ShowError(response);
        });
        if (!imported) return;
        await LoadAsync();
        if (Current) _status.Text = Tr("Layouts_Imported");
    }

    private StackPanel Detail(CloudTouchLayout layout, string id)
    {
        var panel = new StackPanel { Spacing = 8 };
        panel.Children.Add(ActionButton("Layouts_Back", LoadAsync));
        var title = Line(layout.Name);
        title.FontWeight = FontWeights.SemiBold;
        panel.Children.Add(title);
        panel.Children.Add(Line(LocalizationService.Format("Layouts_Identifier", id)));
        panel.Children.Add(Preview(layout));
        return panel;
    }

    private static UIElement Preview(CloudTouchLayout layout)
    {
        const double width = 360, height = width * 9 / 16;
        var canvas = new Canvas { Width = width, Height = height, Background = new SolidColorBrush(Colors.Black) };
        if (layout.Buttons.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in layout.Buttons.EnumerateArray().Take(100))
            {
                if (item.ValueKind != JsonValueKind.Object) continue;
                double diameter = Math.Clamp(Number(item, "size", 0.12), 0.04, 0.4) * height;
                double radius = diameter / 2;
                var label = TextValue(item, "label");
                if (string.IsNullOrEmpty(label)) label = TextValue(item, "keyLabel");
                var circle = new Border
                {
                    Width = diameter, Height = diameter, CornerRadius = new CornerRadius(radius),
                    Background = new SolidColorBrush(Colors.SteelBlue),
                    Opacity = Math.Clamp(Number(item, "opacity", 0.8), 0.2, 1),
                    Child = new TextBlock
                    {
                        Text = label, Foreground = new SolidColorBrush(Colors.White),
                        FontSize = Math.Clamp(diameter / 3, 7, 15), TextTrimming = TextTrimming.CharacterEllipsis,
                        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
                    }
                };
                Canvas.SetLeft(circle, Math.Clamp(Number(item, "x", 0.5) * width - radius, 0, width - diameter));
                Canvas.SetTop(circle, Math.Clamp(Number(item, "y", 0.5) * height - radius, 0, height - diameter));
                canvas.Children.Add(circle);
            }
        }
        return new Viewbox { MaxHeight = height, Child = canvas };
    }

    private static double Number(JsonElement item, string key, double fallback) =>
        item.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.Number &&
        value.TryGetDouble(out double number) && double.IsFinite(number) ? number : fallback;

    private static string TextValue(JsonElement item, string key) =>
        item.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() ?? "" : "";

    public void Dispose() => _closed = true;
}
