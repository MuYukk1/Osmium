using Osmium.App.Services;
using Osmium.Core.Models;
using Osmium.Core.Network;

namespace Osmium.App;

public partial class App
{
    private void QueueRemoteUpdate(RemoteUpdateRequest request)
    {
        var window = MainWindowInstance;
        long generation = Engine.AccountService.LoginGeneration;
        if (window == null || !window.DispatcherQueue.TryEnqueue(() => _ = RunRemoteUpdateAsync(window, request, generation)))
        {
            _ = request.RespondAsync(RemoteUpdateStatus.Unavailable);
        }
    }

    private async Task RunRemoteUpdateAsync(MainWindow window, RemoteUpdateRequest request, long generation)
    {
        var account = Engine.AccountService;
        bool accepted = false;
        RemoteUpdateStatus? GetBlockedStatus(bool handoff = false)
        {
            if (!(accepted ? request.IsSessionCurrent() : request.IsCurrent()) ||
                _updateLifetime.IsCancellationRequested || !account.IsLoggedIn || account.IsLocked ||
                account.LoginGeneration != generation || account.CurrentUserId != request.UserId)
                return RemoteUpdateStatus.Unavailable;
            return request.CheckOnly ? null : GetUpdateBlocker(handoff);
        }

        if (_updateInProgress)
        {
            await request.RespondAsync(RemoteUpdateStatus.Busy);
            return;
        }

        _updateInProgress = true;
        var status = RemoteUpdateStatus.Failed;
        string? latestVersion = null;
        try
        {
            if (GetBlockedStatus() is { } blocked) status = blocked;
            else
            {
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(_updateLifetime.Token);
                deadline.CancelAfter(TimeSpan.FromSeconds(8));
                var result = await StartupWindowsUpdate.GetOfferAsync(account.GetServiceBaseUri(),
                    LocalizationService.ActiveLanguage, deadline.Token, inspectOnly: request.CheckOnly);
                latestVersion = result.Plan?.Version ?? result.Manual?.Version;
                if (GetBlockedStatus() is { } changed) status = changed;
                else if (result.Plan == null)
                    status = result.Manual == null ? RemoteUpdateStatus.Current : RemoteUpdateStatus.Manual;
                else if (request.CheckOnly) status = RemoteUpdateStatus.Available;
                else if (request.ExpectedVersion is { } expected &&
                    AppVersionInfo.ParseFourPart(expected) != AppVersionInfo.ParseFourPart(result.Plan.Version))
                    status = RemoteUpdateStatus.Changed;
                else
                {
                    deadline.Token.ThrowIfCancellationRequested();
                    status = await StartupWindowsUpdate.HandoffAsync(result.Plan, Program.LaunchedAtStartup,
                        GetBlockedStatus, null, result.Plan.Installer == null ? deadline.Token : _updateLifetime.Token,
                        BeginDownloadAsync);
                }
            }
        }
        catch (NotSupportedException)
        {
            status = RemoteUpdateStatus.Unavailable;
        }
        catch (Exception ex)
        {
            Engine.Logging.Warn($"Remote Windows update could not start ({ex.GetType().Name}).");
        }

        try
        {
            if (!accepted) await request.RespondAsync(status, latestVersion);
        }
        finally
        {
            if (status == RemoteUpdateStatus.Started) window.ForceExit();
            else
            {
                if (!request.CheckOnly) Engine.Coordinator.CancelUpdateHandoff();
                _updateInProgress = false;
            }
        }

        async Task<bool> BeginDownloadAsync()
        {
            if (GetBlockedStatus() != null) return false;
            accepted = await request.RespondAsync(RemoteUpdateStatus.Started);
            return accepted && GetBlockedStatus() == null;
        }
    }
}
