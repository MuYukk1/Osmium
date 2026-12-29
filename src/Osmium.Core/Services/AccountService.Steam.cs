using Osmium.Core.Models;

namespace Osmium.Core.Services;

public sealed partial class AccountService
{
    private const string SteamApi = "/api/account/quick-launch/steam";

    public Task<AccountApiResult<SteamPreferences>> GetSteamPreferencesAsync() =>
        SendAuthenticatedJsonAsync<SteamPreferences>(HttpMethod.Post, SteamApi, new { action = "settings" }, false);

    public Task<AccountApiResult<SteamPreferences>> SaveSteamPreferenceAsync(string mode, string appId = "", string name = "") =>
        SendAuthenticatedJsonAsync<SteamPreferences>(HttpMethod.Post, SteamApi, new { action = "save", app_id = appId, mode, name }, false);

    internal async Task<SteamLibraryPage> GetSteamPageAsync(string deviceId, SteamQuery query, CancellationToken ct)
    {
        object body = query.Action == "detail"
            ? new { action = "detail", device_id = deviceId, app_id = query.AppId, language = query.Language }
            : new { action = "list", device_id = deviceId, page = query.Page, query = query.Query, refresh = query.Refresh };
        var result = await SendAuthenticatedJsonAsync<SteamLibraryPage>(HttpMethod.Post, SteamApi, body, false).WaitAsync(ct);
        if (result.Ok && result.Data != null) return result.Data;
        return SteamLibraryPage.Failure(result.Code switch
        {
            OsmiumErrorCode.QuickLaunchUnsupported => "STEAM_UNSUPPORTED",
            OsmiumErrorCode.QuickLaunchDisabled => "STEAM_DISABLED",
            OsmiumErrorCode.DeviceOffline => "STEAM_DEVICE_OFFLINE",
            _ => "STEAM_UNAVAILABLE"
        });
    }
}
