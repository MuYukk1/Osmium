using Osmium.Core.Models;
using Osmium.Core.Network;

namespace Osmium.Core.Services;

public sealed partial class QuickLaunchHostService
{
    private bool SteamAllowed(string userId) =>
        _disposed == 0 && !_settings.IsServiceHostMode && _settings.Settings.HostAllowQuickLaunch &&
        !_account.IsLocked && IsRequesterAuthorizedSameAccount(userId);

    public Task<SteamLibraryPage> GetSteamPageAsync(string targetDeviceId, SteamQuery query, CancellationToken ct)
    {
        string target = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        if (!_account.IsLoggedIn || _account.IsLocked || string.IsNullOrEmpty(target))
            return Task.FromResult(SteamLibraryPage.Failure("STEAM_DISABLED"));
        return target == DeviceIdentity.NormalizeDeviceId(_settings.Identity.DeviceId)
            ? Task.Run(() => ReadHostLibraryAsync(_account.CurrentUserId, query, ct), ct)
            : _account.GetSteamPageAsync(target, query, ct);
    }

    private async Task<SteamLibraryPage> ReadHostLibraryAsync(string user, SteamQuery query, CancellationToken ct)
    {
        if (!SteamAllowed(user)) return SteamLibraryPage.Failure("STEAM_DISABLED");
        try
        {
            var result = await SteamLibrary.QueryAsync(query, ct).ConfigureAwait(false);
            return SteamAllowed(user) ? result : SteamLibraryPage.Failure("STEAM_DISABLED");
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception) { return SteamLibraryPage.Failure("STEAM_UNAVAILABLE"); }
    }

    public async Task<string?> StartLocalSteamAsync(QuickLaunchAppDto app, string mode, string action, CancellationToken ct)
    {
        if (SteamShortcut.GetId(app.ExePath) is not { } id ||
            DeviceIdentity.NormalizeDeviceId(app.DeviceId) != DeviceIdentity.NormalizeDeviceId(_settings.Identity.DeviceId))
            return "STEAM_GAME_MISSING";
        string user = _account.CurrentUserId;
        long generation = _account.LoginGeneration;
        bool Allowed() => SteamAllowed(user) && generation == _account.LoginGeneration;
        var result = await Task.Run(() => SteamClient.StartAsync(id, mode, action, Allowed, ct), ct).ConfigureAwait(false);
        if (result.Error != null) return result.Error;
        if (result.Run != null) _ = result.Run.WatchLocalAsync(result.GameRunning);
        AppLaunchedOnHost?.Invoke(new QuickLaunchHostStartedEventArgs
        {
            AppName = app.Name, ExePath = app.ExePath, RequesterDeviceId = app.DeviceId, IsLocalLaunch = true
        });
        return null;
    }

    private async Task StartSteamOnHostAsync(string id, QuickLaunchStartRequestEventArgs request, ActiveProcessGuard guard)
    {
        var token = guard.Lifetime.Token;
        long generation = _account.LoginGeneration;
        bool Allowed() => generation == _account.LoginGeneration && SteamAllowed(request.RequesterUserId) &&
            _signaling.IsAccountAuthenticated && LaunchBlock(request) == null;
        if (!Allowed() || !SteamShortcut.IsChoice(request.SteamMode) || request.SteamAction is not ("play" or "workshop" or "chooser"))
        {
            await FailLaunchAsync(request, OsmiumErrorCode.Forbidden, "STEAM_DISABLED");
            return;
        }
        if (!await _signaling.SendQuickLaunchStartResponseAsync(request.RequesterDeviceId, new QuickLaunchStartResponse
            {
                RequestId = request.RequestId, Status = "launching", Ok = true, Code = OsmiumErrorCode.Ok
            })) return;

        var result = await SteamClient.StartAsync(id, request.SteamMode!, request.SteamAction, Allowed, token);
        await using var game = result.Run;
        token.ThrowIfCancellationRequested();
        if (result.Error != null || !Allowed())
        {
            await FailLaunchAsync(request, OsmiumErrorCode.InternalError, result.Error ?? "STEAM_DISABLED");
            return;
        }
        AppLaunchedOnHost?.Invoke(new QuickLaunchHostStartedEventArgs
        {
            AppName = request.AppName, ExePath = request.ExePath,
            RequesterDeviceId = request.RequesterDeviceId, IsLocalLaunch = false
        });
        lock (_hostGuardLock)
        {
            token.ThrowIfCancellationRequested();
            guard.Ready = true;
            guard.AttachDeadline = Environment.TickCount64 + 60000;
        }
        if (!await _signaling.SendQuickLaunchStartResponseAsync(request.RequesterDeviceId, new QuickLaunchStartResponse
            {
                RequestId = request.RequestId, Status = "ready", Ok = true, Pid = result.Pid, Code = OsmiumErrorCode.Ok
            })) return;
        bool running = result.GameRunning;
        int stopped = 0;
        while (true)
        {
            await Task.Delay(1000, token);
            string? session;
            lock (_hostGuardLock)
            {
                token.ThrowIfCancellationRequested();
                session = guard.SessionId;
                if (session == null && Environment.TickCount64 >= guard.AttachDeadline) return;
            }
            if (request.SteamAction == "workshop") continue;
            if (game != null && game.Running(out _))
            {
                running = true;
                stopped = 0;
            }
            else if (running && session != null && ++stopped >= 4)
            {
                _coordinator.StopQuickLaunchSession(session);
                return;
            }
        }
    }
}
