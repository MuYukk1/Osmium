using System.Net.Http.Json;
using System.Text.Json;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;

namespace Osmium.App.Services;

internal sealed record InboxMessage(long Id, string Title, string Preview, long PublishedAt, bool Accepted);
internal sealed record MessageSender(string? Username, string? Email, string? Avatar);
internal sealed record MessageRun(string Text, bool Bold, bool Italic, bool Code, string? Link, string? Image);
internal sealed record MessageBlock(string Kind, int Level, int Indent, string? Marker, List<MessageRun> Runs);
internal sealed record MessageDocument(long Id, List<MessageBlock> Blocks, MessageSender? Sender, string? LayoutName, bool Accepted, string? Kind);

internal sealed partial class MessageCenterService(
    AccountService account, OsmiumSettings settings, Action saveSettings, Action<InboxMessage> notify) : IDisposable
{
    private const string Path = "/api/message-center";
    private sealed record DeleteReceipt(long Id, bool Deleted);
    private sealed record Envelope<T>(bool Ok, T? Data);
    private const string AccountPath = "/api/account/message-center";
    private sealed record Item(long Id, string? Title, string? Preview, long PublishedAt, string? LayoutName, bool Accepted, string? Kind)
    {
        public InboxMessage ToMessage()
        {
            if (Id is 0 or long.MinValue) throw new InvalidDataException();
            if (Id < 0 && Kind == "layout_icon_rejected")
                return new(Id, LocalizationService.GetString("Layouts_IconRejectedTitle"),
                    LocalizationService.GetString("Layouts_IconRejectedBody"), PublishedAt, false);
            if (Id < 0 && Kind == "avatar_rejected")
                return new(Id, LocalizationService.GetString("Acc_AvatarReviewRejectedTitle"),
                    LocalizationService.GetString("Acc_AvatarReviewRejectedBody"), PublishedAt, false);
            return Id < 0 && Kind is not ("login_ip" or "feedback_mention" or "mail_rejected")
                ? new(Id, LocalizationService.GetString("MessageCenter_ShareTitle"),
                    LayoutName ?? throw new InvalidDataException(), PublishedAt, Accepted)
                : new(Id, Title ?? throw new InvalidDataException(), Preview ?? "", PublishedAt, false);
        }
    }

    private sealed record Page(List<Item> Items, long LatestId, long? NextBefore, long LatestShareId, string? NextCursor,
        MessageReadProgress? ReadState)
    {
        public string? Cursor => NextCursor ?? NextBefore?.ToString();
    }

    private static readonly HttpClient Client = new(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        Proxy = LocalProxyPolicy.Instance
    })
    {
        Timeout = TimeSpan.FromSeconds(10),
        MaxResponseContentBufferSize = 160 * 1024
    };

    private sealed record Scope(Uri Origin, string? UserId, long Generation);
    private readonly Action _saveSettings = saveSettings;
    private readonly Action<InboxMessage> _notify = notify;
    private readonly HashSet<long> _deleted = [];
    private readonly CancellationTokenSource _lifetime = new();
    private Task? _refreshTask;
    private Scope? _scope;
    private MessageCenterReadState _read = new();
    private MessageCenterReadState _shares = new();
    private long _latest;
    private long _latestShare;
    private bool _queued;
    private bool _acknowledge;
    private bool _disposed;
    private string? _before;

    public IReadOnlyList<InboxMessage> Messages { get; private set; } = [];
    public bool HasNew => HasUnreadAfter(_read.SeenThrough, _shares.SeenThrough);
    public bool SignedIn => _scope is { UserId: not null } scope && IsCurrent(scope);
    public long ScopeVersion { get; private set; }
    public bool HasMore => _before != null;
    public bool CanMarkAllRead => !_disposed && HasUnreadAfter(0, 0);
    public bool HasLoaded { get; private set; }
    public bool Failed { get; private set; }
    public event Action? Changed;
    public event Action<long>? DismissNotification;
    public event Action? ScopeChanged;

    private Scope CurrentScope() => new(
        new Uri(account.GetServiceBaseUri().GetLeftPart(UriPartial.Authority)),
        account.IsLoggedIn && !account.IsLocked && !string.IsNullOrEmpty(account.CurrentUserId)
            ? account.CurrentUserId : null,
        account.LoginGeneration);

    private bool IsCurrent(Scope scope) => !_disposed && _scope == scope && scope == CurrentScope();

    private MessageCenterReadState ReadState(string key)
    {
        if (!settings.MessageCenterReadStates.TryGetValue(key, out var state))
            settings.MessageCenterReadStates[key] = state = new();
        return state;
    }

    private void SwitchTo(Scope scope)
    {
        _scope = scope;
        ScopeVersion++;
        _deleted.Clear();
        _latest = _latestShare = 0;
        _before = null;
        Messages = [];
        HasLoaded = Failed = false;
        _read = ReadState(scope.UserId is null ? scope.Origin.AbsoluteUri : $"{scope.Origin.AbsoluteUri}#public/{scope.UserId}");
        _shares = scope.UserId is null ? new() : ReadState($"{scope.Origin.AbsoluteUri}#shares/{scope.UserId}");
        ResetReadSync();
        ScopeChanged?.Invoke();
        Changed?.Invoke();
    }

    public void AccountChanged()
    {
        if (_disposed || _scope == CurrentScope()) return;
        _acknowledge = false;
        _ = RefreshAsync(queueIfBusy: true);
    }

    private MessageCenterReadState StateFor(long id) => id < 0 ? _shares : _read;

    public Task EnterAsync()
    {
        if (_disposed) return Task.CompletedTask;
        _acknowledge = true;
        MarkInboxSeen();
        return RefreshAsync();
    }

    public void MarkInboxSeen()
    {
        if (!_disposed && Acknowledge()) Changed?.Invoke();
    }

    public Task RefreshAsync(bool queueIfBusy = false)
    {
        if (_disposed) return Task.CompletedTask;
        var scope = CurrentScope();
        if (_scope != scope)
        {
            SwitchTo(scope);
            queueIfBusy = true;
        }
        if (_refreshTask is { } pending)
        {
            _queued |= queueIfBusy;
            return pending;
        }

        _queued = true;
        return _refreshTask = DrainAsync();
    }

    private async Task DrainAsync()
    {
        await Task.Yield();
        try
        {
            while (_queued && !_disposed && _scope is { } scope)
            {
                _queued = false;
                try
                {
                    var page = await GetPageAsync(scope, null);
                    if (!IsCurrent(scope)) continue;
                    var items = VisibleItems(page).ToList();
                    MergeProgress(page.ReadState);
                    Messages = items;
                    _latest = page.LatestId;
                    _latestShare = page.LatestShareId;
                    _before = page.Cursor;
                    if (_acknowledge)
                    {
                        Acknowledge();
                        _acknowledge = false;
                    }
                    NotifyNewMessages();
                    SyncReads();
                    Failed = false;
                }
                catch (Exception error) when (error is HttpRequestException or JsonException or
                    OperationCanceledException or InvalidDataException or UriFormatException)
                {
                    if (!IsCurrent(scope)) continue;
                    Failed = true;
                }
                HasLoaded = true;
                Changed?.Invoke();
            }
        }
        finally
        {
            _refreshTask = null;
        }
    }

    private bool Acknowledge()
    {
        if (!HasNew) return false;
        _read.SeenThrough = Math.Max(_read.SeenThrough, _latest);
        _shares.SeenThrough = Math.Max(_shares.SeenThrough, _latestShare);
        _saveSettings();
        return true;
    }

    public async Task LoadMoreAsync()
    {
        if (_disposed || _scope is not { } scope || _before is not { } before) return;
        var page = await GetPageAsync(scope, before);
        if (!IsCurrent(scope) || before != _before) return;
        MergeProgress(page.ReadState);
        Messages = [.. Messages, .. VisibleItems(page)];
        _before = page.Cursor;
        Changed?.Invoke();
    }

    private IEnumerable<InboxMessage> VisibleItems(Page page) =>
        page.Items.Where(item => !_deleted.Contains(item.Id)).Select(item => item.ToMessage());

    public bool Removed(long id)
    {
        if (_deleted.Contains(id)) return true;
        if (!HasLoaded || Failed || Messages.Any(item => item.Id == id)) return false;
        return !HasMore || Messages.Any(item => Math.Sign(item.Id) == Math.Sign(id) && Math.Abs(item.Id) < Math.Abs(id));
    }

    public async Task DeleteAsync(InboxMessage message, long version)
    {
        if (_scope is not { UserId: not null } scope || version != ScopeVersion ||
            !IsCurrent(scope) || !Messages.Contains(message)) throw new InvalidDataException();
        var receipt = await SendAsync<DeleteReceipt>(scope, AccountPath + "/delete", true, _lifetime.Token, new { id = message.Id });
        if (!IsCurrent(scope)) return;
        if (!receipt.Deleted || receipt.Id != message.Id) throw new InvalidDataException();
        if (Forget(message.Id)) await RefreshAsync(queueIfBusy: true);
    }

    public void InboxChanged(string? recipient, long? deletedId, MessageReadProgress? progress)
    {
        if (recipient != null && (!SignedIn || _scope?.UserId != recipient)) return;
        if (recipient != null && _hasSnapshot && MergeProgress(progress))
        {
            Changed?.Invoke();
            return;
        }
        if (deletedId.HasValue && (recipient == null || !Forget(deletedId.Value))) return;
        _ = RefreshAsync(queueIfBusy: true);
    }

    private bool Forget(long id)
    {
        if (id is 0 or long.MinValue || !_deleted.Add(id)) return false;
        Messages = Messages.Where(item => item.Id != id).ToList();
        _cloudIds.Remove(id);
        if (StateFor(id).ReadIds.Remove(Math.Abs(id))) _saveSettings();
        DismissNotification?.Invoke(id);
        Changed?.Invoke();
        return true;
    }

    public async Task<MessageDocument> OpenAsync(InboxMessage message, CancellationToken token)
    {
        var scope = _scope ?? throw new InvalidDataException();
        if (!Messages.Contains(message)) throw new InvalidDataException();
        var path = message.Id < 0 ? $"{AccountPath}/{-message.Id}" :
            scope.UserId != null ? $"{AccountPath}/public/{message.Id}" : $"{Path}/{message.Id}";
        var document = await SendAsync<MessageDocument>(scope, path, scope.UserId != null, token);
        if (!IsCurrent(scope) || Removed(message.Id) || message.Id != document.Id ||
            (message.Id < 0) != (document.Sender != null || document.Kind is
                "avatar_rejected" or "layout_icon_rejected" or "login_ip" or "feedback_mention" or "mail_rejected"))
            throw new InvalidDataException();
        token.ThrowIfCancellationRequested();
        MarkRead(message);
        return document;
    }

    private Task<Page> GetPageAsync(Scope scope, string? before)
    {
        bool personal = scope.UserId != null;
        string path = personal ? AccountPath : Path;
        if (before != null) path += (personal ? "?cursor=" : "?before=") + Uri.EscapeDataString(before);
        return SendAsync<Page>(scope, path, personal, _lifetime.Token);
    }

    private async Task<T> SendAsync<T>(Scope scope, string path, bool personal, CancellationToken token, object? body = null) where T : class
    {
        if (!IsCurrent(scope)) throw new InvalidDataException();
        if (personal && (scope.UserId == null || !await account.EnsureAuthenticatedAsync()))
            throw new InvalidDataException();
        if (personal && body == null)
        {
            var lang = LocalizationService.ActiveLanguage.StartsWith("zh", StringComparison.OrdinalIgnoreCase) ? "zh" : "en";
            path += (path.Contains('?') ? "&" : "?") + "loginAlerts=" + lang + "&feedbackMentions=1&mailDelivery=1";
        }
        for (int attempt = 0; ; attempt++)
        {
            token.ThrowIfCancellationRequested();
            using var request = new HttpRequestMessage(body == null ? HttpMethod.Get : HttpMethod.Post, new Uri(scope.Origin, path));
            if (body != null)
                request.Content = new StringContent(JsonSerializer.Serialize(body), System.Text.Encoding.UTF8, "application/json");
            request.Headers.TryAddWithoutValidation("X-Client-Version", AppVersionInfo.Current);
            if (personal) request.Headers.Add("X-LToken", account.CurrentLtoken);
            if (!IsCurrent(scope)) throw new InvalidDataException();
            using var response = await Client.SendAsync(request, token);
            if (personal && attempt == 0 && (int)response.StatusCode is 401 or 403 && IsCurrent(scope) &&
                (await account.RotateLtokenAsync()).Ok) continue;
            response.EnsureSuccessStatusCode();
            var payload = await response.Content.ReadFromJsonAsync<Envelope<T>>(cancellationToken: token);
            return payload is { Ok: true, Data: { } data } ? data : throw new InvalidDataException();
        }
    }

    public void Dispose()
    {
        _disposed = true;
        _lifetime.Cancel();
        _lifetime.Dispose();
    }
}
