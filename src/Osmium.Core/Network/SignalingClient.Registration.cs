using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using Osmium.Core.Helpers;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

// This random instance marker is independent of the registered device ID,
// its secret and the login token. Never share it with a second live client.
internal sealed class SignalingInstallation : IDisposable
{
    private readonly FileStream? _lease;
    internal string Id { get; }
    internal bool Persistent => _lease != null;

    private SignalingInstallation(Guid id, FileStream? lease)
        => (Id, _lease) = (id.ToString("N"), lease);

    internal static SignalingInstallation Open(string profile, string installation)
    {
        FileStream? lease = null;
        try
        {
            using var identity = WindowsIdentity.GetCurrent();
            var sid = identity.User?.Value ?? throw new InvalidOperationException();
            static string Canonical(string path) => Path.TrimEndingDirectorySeparator(Path.GetFullPath(path))
                .ToUpperInvariant();
            string scope = $"Osmium.Signal.v1\n{sid}\n{Environment.MachineName}\n{Canonical(profile)}\n{Canonical(installation)}";
            byte[] entropy = SHA256.HashData(Encoding.UTF8.GetBytes(scope));
            string path = Path.Combine(profile, $"signal-{Convert.ToHexString(entropy.AsSpan(0, 12))}.bin");
            lease = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            Guid id = Guid.Empty;
            if (lease.Length is > 0 and <= 4096)
            {
                byte[] cipher = new byte[lease.Length];
                lease.ReadExactly(cipher);
                if (DpapiStorageHelper.UnprotectBytes(cipher, entropy) is { Length: 16 } bytes)
                    id = new Guid(bytes);
            }
            if (id == Guid.Empty)
            {
                id = Guid.NewGuid();
                var cipher = DpapiStorageHelper.ProtectBytes(id.ToByteArray(), entropy,
                    "Osmium signaling instance", localMachineScope: false) ?? throw new CryptographicException();
                lease.Position = 0;
                lease.Write(cipher);
                lease.SetLength(cipher.Length);
                lease.Flush(true);
            }
            return new SignalingInstallation(id, lease);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or CryptographicException
                                   or InvalidOperationException or System.Security.SecurityException
                                   or System.ComponentModel.Win32Exception or ArgumentException)
        {
            lease?.Dispose();
            return new SignalingInstallation(Guid.NewGuid(), null);
        }
    }

    public void Dispose() => _lease?.Dispose();
}

public sealed partial class SignalingClient
{
    // Owned by one transport, including any device-ID refresh on that transport.
    // Changes to the pending operation are serialized by _heartbeatLock.
    private sealed class Registration(HttpsSignalChannel socket)
    {
        internal readonly HttpsSignalChannel Socket = socket;
        internal TaskCompletionSource<bool>? Pending;
        internal long Started;
        internal string FirstReply = "none";
        internal long FirstReplyMs = -1;
        internal int RetryMs;
        internal string? Failure;

        internal TaskCompletionSource<bool> Begin()
        {
            Started = Environment.TickCount64;
            FirstReply = "none";
            FirstReplyMs = -1;
            return Pending = new(TaskCreationOptions.RunContinuationsAsynchronously);
        }

        internal string Diagnostic => $"protocol={Socket.Protocol} elapsedMs={Environment.TickCount64 - Started} " +
                                      $"firstReply={FirstReply} firstReplyMs={FirstReplyMs}";
    }

    private void ObserveRegistration(HttpsSignalChannel socket, string type)
    {
        lock (_heartbeatLock)
        {
            if (_registration is not { Pending: not null, FirstReplyMs: -1 } reg || reg.Socket != socket) return;
            reg.FirstReply = type switch
            {
                "registered" or "error" or "pong" or "replaced" or "auth_updated" or "connect_cooldown" => type,
                _ => "other"
            };
            reg.FirstReplyMs = Environment.TickCount64 - reg.Started;
        }
    }

    internal static int RegistrationRetryMs(int code, int failures, int retryAfterMs)
    {
        int step = 1 << Math.Clamp(failures - 1, 0, 5);
        int backoff = code switch
        {
            OsmiumErrorCode.RateLimited => Math.Min(60_000, 5000 * step),
            OsmiumErrorCode.DeviceIdConflict => Math.Min(15_000, 1000 * step),
            OsmiumErrorCode.VersionUnsupported or OsmiumErrorCode.InvalidDeviceId or OsmiumErrorCode.Forbidden => 30_000,
            _ => Math.Min(8000, 500 * step)
        };
        return Math.Max(backoff, Math.Clamp(retryAfterMs, 0, 300_000));
    }

    private static int ReadRegistrationDelay(JsonElement root)
    {
        static int Read(JsonElement root, string key) =>
            root.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.Number &&
            value.TryGetInt32(out int n) ? Math.Clamp(n, 0, 300_000) : 0;
        return Math.Max(Math.Max(Read(root, "retryAfterMs"), Read(root, "remainingMs")),
            Math.Max(Read(root, "cooldownMs"), Math.Min(Read(root, "retryAfterSec"), 300) * 1000));
    }

    private bool FinishRegistration(HttpsSignalChannel ws, string result, int code = 0, int retryAfterMs = 0,
        TaskCompletionSource<bool>? expected = null)
    {
        string diagnostic;
        bool success = result == "registered";
        lock (_heartbeatLock)
        {
            if (ws != _ws || _registration is not { Pending: { } pending } reg || reg.Socket != ws ||
                (expected != null && pending != expected)) return false;
            reg.Pending = null;
            _registerInFlight = false;
            _isTransportRegistered = success;
            diagnostic = $"Signaling registration {result} ({reg.Diagnostic} persistent={_installation.Persistent}";
            if (!success)
            {
                _authenticatedLogin = null;
                reg.Failure = $"Signaling registration {result} (code={code})";
                reg.RetryMs = RegistrationRetryMs(code, Volatile.Read(ref _consecutiveFailures) + 1, retryAfterMs);
                diagnostic += $" code={code} retryMs={reg.RetryMs}";
            }
            pending.TrySetResult(success);
        }
        if (success) _log.Info(diagnostic + ")");
        else
        {
            _log.Warn(diagnostic + ")");
            ws.Abort();
        }
        return true;
    }

    private async Task WatchRegistrationAsync(HttpsSignalChannel socket, TaskCompletionSource<bool> pending)
    {
        try
        {
            await pending.Task.WaitAsync(TimeSpan.FromSeconds(4));
        }
        catch (TimeoutException)
        {
            FinishRegistration(socket, "timeout", expected: pending);
        }
    }
}
