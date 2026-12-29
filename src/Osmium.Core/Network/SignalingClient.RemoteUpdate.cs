using System.Text.Json;

namespace Osmium.Core.Network;

public enum RemoteUpdateStatus
{
    Unavailable,
    Busy,
    Current,
    Started,
    Available,
    Manual,
    Changed,
    Failed
}

public sealed record RemoteUpdateRequest(string UserId, bool CheckOnly, string? ExpectedVersion,
    Func<bool> IsCurrent, Func<bool> IsSessionCurrent, Func<RemoteUpdateStatus, string?, Task<bool>> Reply)
{
    public Task<bool> RespondAsync(RemoteUpdateStatus status, string? latestVersion = null) => Reply(status, latestVersion);
}

public sealed partial class SignalingClient
{
    public Action<RemoteUpdateRequest>? RemoteUpdateRequested { private get; set; }

    private bool CanReceiveRemoteUpdate => RemoteUpdateRequested != null &&
        _serverUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase);

    private void ReceiveRemoteUpdate(HttpsSignalChannel socket, JsonElement message, bool checkOnly)
    {
        var handler = RemoteUpdateRequested;
        if (handler == null || !CanReceiveRemoteUpdate || !IsAccountAuthenticated ||
            !message.TryGetProperty("requestId", out var id) || id.ValueKind != JsonValueKind.String ||
            !Guid.TryParseExact(id.GetString(), "D", out _) ||
            !message.TryGetProperty("expiresAt", out var expires) || expires.ValueKind != JsonValueKind.Number ||
            !expires.TryGetInt64(out long expiresAt) ||
            !message.TryGetProperty("userId", out var user) || user.ValueKind != JsonValueKind.String ||
            user.GetString() is not { Length: > 0 } userId ||
            !message.TryGetProperty("targetDeviceId", out var device) || device.ValueKind != JsonValueKind.String ||
            device.GetString() != _deviceId) return;

        string? expectedVersion = null;
        if (message.TryGetProperty("expectedVersion", out var expected))
        {
            if (checkOnly || expected.ValueKind != JsonValueKind.String ||
                expected.GetString() is not { Length: > 0 and <= 39 } value ||
                value.Any(c => c != '.' && !char.IsAsciiDigit(c)) || !Version.TryParse(value, out _)) return;
            expectedVersion = value;
        }

        string requestId = id.GetString()!;
        string token = _ltoken;
        string deviceId = _deviceId;
        bool IsSessionCurrent() => token.Length != 0 && ReferenceEquals(socket, _ws) && socket.Open &&
            IsAccountAuthenticated && _ltoken == token && _deviceId == deviceId;
        bool IsCurrent() => IsSessionCurrent() && DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() < expiresAt;

        Task<bool> ReplyAsync(RemoteUpdateStatus status, string? latestVersion)
        {
            if (!IsCurrent()) return Task.FromResult(false);
            return SendJsonAsync(socket, new
            {
                type = checkOnly ? "remote_update_check_res" : "remote_update_res",
                requestId,
                status = status.ToString().ToLowerInvariant(),
                latestVersion
            });
        }

        if (IsCurrent())
            handler(new RemoteUpdateRequest(userId, checkOnly, expectedVersion, IsCurrent, IsSessionCurrent, ReplyAsync));
    }
}
