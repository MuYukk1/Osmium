using System.Diagnostics;
using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Osmium.App.Services;
using Osmium.App.Views;
using Osmium.Core.Models;
using Osmium.Core.Services;
using Osmium.Core.Network;

namespace Osmium.App;

public partial class App
{
    private void InitializeUpdateAppearance()
    {
        try
        {
            var settings = new SettingsService(forManagement: true).Settings;
            LocalizationService.Initialize(settings.Language);
            if (settings.UiTheme == AppThemePreference.Light) RequestedTheme = ApplicationTheme.Light;
            else if (settings.UiTheme == AppThemePreference.Dark) RequestedTheme = ApplicationTheme.Dark;
        }
        catch (Exception error)
        {
            Debug.WriteLine(error);
            LocalizationService.Initialize(string.Empty);
        }
    }

    private async void LaunchStartupUpdate(WindowsUpdatePlan offer)
    {
        WindowsUpdateWindow? window = null;
        try
        {
            window = new WindowsUpdateWindow(offer.Version, ElementTheme.Default, true,
                CancellationToken.None, (progress, token) => StartupWindowsUpdate.HandoffAsync(offer, Program.LaunchedAtStartup,
                    _ => ServiceAutoStartHelper.IsServiceHostStreaming() ? RemoteUpdateStatus.Busy : null, progress, token));
            var decision = await window.ShowAsync(StartupWindowsUpdate.RetryRequired);
            if (decision == UpdateDecision.Skip)
            {
                var start = new ProcessStartInfo(Environment.ProcessPath!)
                {
                    UseShellExecute = false,
                    WorkingDirectory = AppContext.BaseDirectory,
                    ArgumentList = { "--skip-update", "--wait-pid", Environment.ProcessId.ToString(CultureInfo.InvariantCulture) }
                };
                using var process = Process.Start(start) ?? throw new IOException();
            }
        }
        catch (Exception error)
        {
            Program.ReportFatalError("StartupUpdate", error, showDialog: true, startup: true);
        }
        finally
        {
            AppInstance.GetCurrent().UnregisterKey();
            window?.Close();
            Exit();
        }
    }
}
