using System.Text.Json;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed partial class SignalingClient
{
    internal Func<string, SteamQuery, CancellationToken, Task<SteamLibraryPage>>? SteamLibraryRequested { private get; set; }
    private bool CanReadSteamLibrary => SteamLibraryRequested != null && _serverUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase);

    private void ReceiveSteamLibrary(HttpsSignalChannel socket, JsonElement message)
    {
        var handler = SteamLibraryRequested;
        if (handler == null || !CanReadSteamLibrary || !IsAccountAuthenticated ||
            !message.TryGetProperty("requestId", out var id) || id.ValueKind != JsonValueKind.String ||
            !Guid.TryParseExact(id.GetString(), "D", out _) ||
            !message.TryGetProperty("expiresAt", out var expiry) || !expiry.TryGetInt64(out long until) ||
            !message.TryGetProperty("userId", out var user) || user.GetString() is not { Length: > 0 } uid ||
            !message.TryGetProperty("targetDeviceId", out var target) || target.GetString() != _deviceId ||
            message.Deserialize<SteamQuery>(JsonOpts) is not { } query ||
            query.Action is not ("list" or "detail") || query.Page is < 1 or > 500 ||
            query.Query is not { Length: <= 80 } || query.Language is not ("zh" or "en") ||
            (query.Action == "detail" && !SteamShortcut.IsId(query.AppId))) return;
        string requestId = id.GetString()!;
        string token = _ltoken;
        string deviceId = _deviceId;
        long remaining = until - DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        if (remaining <= 0 || remaining > 30000) return;
        bool Current() => socket == _ws && socket.Open && token.Length > 0 && token == _ltoken &&
            deviceId == _deviceId && IsAccountAuthenticated && DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() < until;
        _ = Task.Run(async () =>
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromMilliseconds(Math.Min(remaining, 13500)));
            try
            {
                if (!Current()) return;
                var result = await handler(uid, query, timeout.Token);
                if (!Current() || timeout.IsCancellationRequested) return;
                await SendJsonAsync(socket, new
                {
                    type = "quick_launch_steam_res",
                    requestId,
                    result = JsonSerializer.SerializeToElement(result, JsonSerializerOptions.Web)
                });
            }
            catch (OperationCanceledException) {}
            catch (Exception ex) { _log.Warn("Steam library response failed: " + ex.GetType().Name); }
        });
    }
}
