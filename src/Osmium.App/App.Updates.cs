using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI.Xaml;
using Osmium.App.Services;
using Osmium.App.Views;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;
using Osmium.Update;

namespace Osmium.App;

internal enum ManualUpdateResult
{
    Available,
    UpToDate,
    HandedOff,
    Busy,
    Cancelled,
    Failed
}

public partial class App
{
    private readonly CancellationTokenSource _updateLifetime = new();
    private bool _checkingForUpdate;
    private bool _updateInProgress;
    private UpdateRelease? _pendingUpdate;
    private UpdateAnnouncementWindow? _updateWindow;

    private async Task CheckForUpdateAsync()
    {
        if (_checkingForUpdate || _updateInProgress || _updateLifetime.IsCancellationRequested) return;
        _checkingForUpdate = true;
        try
        {
            string arch = RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "arm64" : "x64";
            _pendingUpdate = await UpdateService.CheckGitHubReleaseAsync(
                AppVersionInfo.OsmiumXVersion, arch, _updateLifetime.Token);
        }
        catch (OperationCanceledException)
        {
            if (!_updateLifetime.IsCancellationRequested) Engine.Logging.Info("Update check timed out.");
        }
        catch (Exception ex) when (ex is HttpRequestException or JsonException)
        {
            Engine.Logging.Info($"Update check failed: {DescribeUpdateFailure(ex)}");
        }
        finally
        {
            _checkingForUpdate = false;
        }

        TryShowUpdateAnnouncement();
    }

    private void OnUpdateSessionStateChanged()
    {
        MainWindowInstance?.DispatcherQueue.TryEnqueue(() =>
        {
            if (_updateLifetime.IsCancellationRequested) return;
            if (IsRemoteControlInProgress)
            {
                CloseUpdateAnnouncement();
                return;
            }

            if (!Program.StartupUpdateChecked) _ = CheckForUpdateAsync();
        });
    }

    private void TryShowUpdateAnnouncement()
    {
        var mainWindow = MainWindowInstance;
        var release = _pendingUpdate;
        if (release == null || _updateInProgress || _updateWindow != null || _updateLifetime.IsCancellationRequested ||
            IsRemoteControlInProgress || RestartRequested || Volatile.Read(ref _executingRestart) != 0 ||
            mainWindow?.AppWindow.IsVisible != true ||
            Engine.SettingsService.Settings.LastAnnouncedUpdateVersion == release.Version)
        {
            return;
        }

        ShowUpdateWindow(release);
    }

    internal async Task<ManualUpdateResult> CheckForUpdateManuallyAsync()
    {
        if (_updateLifetime.IsCancellationRequested || MainWindowInstance is not { } window) return ManualUpdateResult.Failed;
        if (_updateInProgress) return ManualUpdateResult.Busy;
        _updateInProgress = true;
        bool handedOff = false;
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(_updateLifetime.Token);
            deadline.CancelAfter(TimeSpan.FromSeconds(8));
            string arch = RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "arm64" : "x64";
            var release = await UpdateService.CheckGitHubReleaseAsync(
                AppVersionInfo.OsmiumXVersion, arch, deadline.Token);
            _pendingUpdate = release;
            if (release == null) return ManualUpdateResult.UpToDate;
            return ShowUpdateWindow(release) ? ManualUpdateResult.Available : ManualUpdateResult.Failed;
        }
        catch (OperationCanceledException)
        {
            if (!_updateLifetime.IsCancellationRequested) Engine.Logging.Info("Manual update check timed out.");
            return ManualUpdateResult.Failed;
        }
        catch (Exception ex) when (ex is HttpRequestException or JsonException or IOException or InvalidDataException
            or FormatException or System.Security.Cryptography.CryptographicException or NotSupportedException)
        {
            Engine.Logging.Info($"Manual update check failed: {DescribeUpdateFailure(ex)}");
            return ManualUpdateResult.Failed;
        }
        finally
        {
            if (!handedOff) _updateInProgress = false;
        }
    }

    private async Task<ManualUpdateResult> TryManualUpdateAsync(MainWindow window, WindowsUpdatePlan offer)
    {
        if (GetUpdateBlocker(false) != null) return ManualUpdateResult.Busy;
        CloseUpdateAnnouncement();
        var progress = new WindowsUpdateWindow(offer.Version,
            (window.Content as FrameworkElement)?.ActualTheme ?? ElementTheme.Default, false, _updateLifetime.Token, ApplyAsync);
        try
        {
            var decision = await progress.ShowAsync(false);
            return decision == UpdateDecision.HandedOff ? ManualUpdateResult.HandedOff : ManualUpdateResult.Cancelled;
        }
        finally { progress.Close(); }

        async Task<RemoteUpdateStatus> ApplyAsync(IProgress<UpdateProgress> reporter, CancellationToken token)
        {
            var status = RemoteUpdateStatus.Failed;
            try
            {
                status = await StartupWindowsUpdate.HandoffAsync(offer, false, GetUpdateBlocker, reporter, token);
                return status;
            }
            finally
            {
                if (status != RemoteUpdateStatus.Started) Engine.Coordinator.CancelUpdateHandoff();
            }
        }
    }

    private async Task StartGitHubInstallerUpdateAsync(GitHubInstallerOffer offer)
    {
        if (_updateLifetime.IsCancellationRequested || MainWindowInstance is not { } window || _updateInProgress) return;
        _updateInProgress = true;
        bool handedOff = false;
        try
        {
            var decision = await TryGitHubUpdateAsync(window, offer, autoStart: true);
            handedOff = decision == ManualUpdateResult.HandedOff;
            if (handedOff) window.ForceExit();
        }
        catch (Exception ex)
        {
            Engine.Logging.Warn($"GitHub installer update failed: {DescribeUpdateFailure(ex)}");
        }
        finally
        {
            if (!handedOff) _updateInProgress = false;
        }
    }

    private async Task<ManualUpdateResult> TryGitHubUpdateAsync(
        MainWindow window, GitHubInstallerOffer offer, bool autoStart)
    {
        if (GetUpdateBlocker(false) != null) return ManualUpdateResult.Busy;
        CloseUpdateAnnouncement();
        var progress = new WindowsUpdateWindow(offer.Version,
            (window.Content as FrameworkElement)?.ActualTheme ?? ElementTheme.Default, false, _updateLifetime.Token, ApplyAsync);
        try
        {
            var decision = await progress.ShowAsync(false, autoStart);
            return decision == UpdateDecision.HandedOff ? ManualUpdateResult.HandedOff : ManualUpdateResult.Cancelled;
        }
        finally { progress.Close(); }

        async Task<RemoteUpdateStatus> ApplyAsync(IProgress<UpdateProgress> reporter, CancellationToken token)
        {
            var status = RemoteUpdateStatus.Failed;
            try
            {
                status = await StartupWindowsUpdate.LaunchGitHubInstallerAsync(offer, GetUpdateBlocker, reporter, token);
                return status;
            }
            finally
            {
                if (status != RemoteUpdateStatus.Started) Engine.Coordinator.CancelUpdateHandoff();
            }
        }
    }

    private RemoteUpdateStatus? GetUpdateBlocker(bool handoff)
    {
        if (_updateLifetime.IsCancellationRequested) return RemoteUpdateStatus.Unavailable;
        if (IsRemoteControlInProgress || Engine.Coordinator.HasActiveHostPipeline ||
            ServiceAutoStartHelper.IsServiceHostStreaming() || RestartRequested || Volatile.Read(ref _executingRestart) != 0 ||
            !Engine.Coordinator.TryPrepareForRemoteUpdate(handoff))
        {
            return RemoteUpdateStatus.Busy;
        }
        return null;
    }

    private static string DescribeUpdateFailure(Exception error) => error switch
    {
        HttpRequestException { StatusCode: { } status } => $"HTTP {(int)status}",
        HttpRequestException http => http.HttpRequestError.ToString(),
        _ => error.Message
    };

    private Uri GetUpdateEndpoint()
    {
        string language = Uri.EscapeDataString(LocalizationService.ActiveLanguage);
        string architecture = RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "arm64" : "x64";
        return new Uri(Engine.AccountService.GetServiceBaseUri(),
            $"/api/update?platform=windows&arch={architecture}&lang={language}");
    }

    private bool ShowUpdateWindow(UpdateRelease release)
    {
        if (_updateWindow != null)
        {
            try
            {
                _updateWindow.Activate();
                return true;
            }
            catch
            {
                return false;
            }
        }

        try
        {
            Action startInstaller = release.GitHubInstaller is { } ghOffer
                ? () => _ = StartGitHubInstallerUpdateAsync(ghOffer)
                : () => _ = CheckForUpdateManuallyAsync();
            var window = new UpdateAnnouncementWindow(release,
                (MainWindowInstance?.Content as FrameworkElement)?.ActualTheme, startInstaller);
            _updateWindow = window;
            window.Closed += (_, _) =>
            {
                if (ReferenceEquals(_updateWindow, window)) _updateWindow = null;
            };
            if (IsRemoteControlInProgress)
            {
                CloseUpdateAnnouncement();
                return false;
            }

            window.Activate();
            Engine.SettingsService.Settings.LastAnnouncedUpdateVersion = release.Version;
            Engine.SettingsService.SaveSettings();
            return true;
        }
        catch (Exception ex)
        {
            CloseUpdateAnnouncement();
            Engine.Logging.Warn($"Update announcement failed: {ex.GetType().Name}");
            return false;
        }
    }

    private void CloseUpdateAnnouncement()
    {
        var window = _updateWindow;
        if (window == null) return;
        _updateWindow = null;
        try
        {
            window.Close();
        }
        catch (Exception ex)
        {
            Engine.Logging.Warn($"Closing the update announcement failed: {ex.GetType().Name}");
        }
    }

    private void StopUpdateAnnouncements()
    {
        _updateLifetime.Cancel();
        CloseUpdateAnnouncement();
        _updateLifetime.Dispose();
    }
}
