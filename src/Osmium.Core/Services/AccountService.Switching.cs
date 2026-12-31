using System.Text;
using Osmium.Core.Models;

namespace Osmium.Core.Services;

public sealed partial class AccountService
{
    private List<SavedAccountLogin> _savedAccounts = [];

    private static string EmailHint(string? email)
    {
        int index = email?.LastIndexOf('@') ?? -1;
        if (index < 1 || email == null || index == email.Length - 1) return string.Empty;
        return email[..(index > 3 ? 2 : 1)] + "***" + email[index..];
    }

    private static bool Expired(SavedAccountLogin row) =>
        string.IsNullOrWhiteSpace(row.Stoken) ||
        row.Expires > 0 && row.Expires <= DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 30;

    public IReadOnlyList<SavedAccountInfo> ListAccounts()
    {
        if (_settings.IsServiceHostMode) return [];
        lock (_sessionLock)
        {
            var origin = GetServiceBaseUri().AbsoluteUri;
            var rows = new List<SavedAccountInfo>();
            if (IsLoggedIn)
                rows.Add(new(_userId, _username, EmailHint(_email), _avatarData, true, false));
            foreach (var row in _savedAccounts)
            {
                if (row.Origin != origin || row.UserId == _userId) continue;
                rows.Add(new(row.UserId, row.Name, row.EmailHint, row.Avatar, false, Expired(row)));
            }
            return rows;
        }
    }

    public bool ForgetSavedAccount(string userId)
    {
        if (_settings.IsServiceHostMode || string.IsNullOrWhiteSpace(userId)) return false;
        lock (_sessionLock)
        {
            if (userId == _userId) return false;
            var origin = GetServiceBaseUri().AbsoluteUri;
            var remaining = _savedAccounts.Where(a => a.Origin != origin || a.UserId != userId).ToList();
            if (remaining.Count == _savedAccounts.Count) return false;
            PersistAccounts(AccountSnapshot(), remaining);
            _savedAccounts = remaining;
            return true;
        }
    }

    private List<SavedAccountLogin> OtherAccounts(string origin, string? selected)
    {
        var result = _savedAccounts.Where(row => row.Origin != origin ||
            row.UserId != selected && row.UserId != _userId).ToList();
        if (IsLoggedIn && !_isLocked && !string.IsNullOrWhiteSpace(_userId) && _userId != selected)
        {
            result.Insert(0, new SavedAccountLogin
            {
                Origin = origin,
                UserId = _userId,
                DeviceId = string.IsNullOrEmpty(_boundDeviceId) ? _settings.Identity.DeviceId : _boundDeviceId,
                Name = _username,
                EmailHint = EmailHint(_email),
                Avatar = _avatarData,
                Stoken = _stoken,
                Expires = _stokenExpiresAtUnix
            });
        }
        return result;
    }

    public bool SuspendAccount()
    {
        if (_settings.IsServiceHostMode) return false;
        try
        {
            lock (_sessionLock)
            {
                var origin = GetServiceBaseUri().AbsoluteUri;
                var remaining = OtherAccounts(origin, null);
                PersistAccounts(new AccountPersistedSession { ServiceUrl = origin }, remaining);
                _savedAccounts = remaining;
                _loginGeneration++;
                ResetLoginState(clearEmail: true, save: false);
            }
        }
        catch (Exception ex)
        {
            _log.Warn($"Cannot save account: {ex.GetType().Name}");
            return false;
        }
        SessionChanged?.Invoke();
        SameAccountDevicesChanged?.Invoke([]);
        return true;
    }

    public async Task<AccountChangeResult> SwitchAccountAsync(string userId, Func<bool> allowed)
    {
        if (_settings.IsServiceHostMode || !allowed() || string.IsNullOrWhiteSpace(userId))
            return AccountChangeResult.Busy;
        var origin = GetServiceBaseUri();
        var deviceId = _settings.Identity.DeviceId;
        long generation = LoginGeneration;
        if (!await _authLock.WaitAsync(TimeSpan.FromSeconds(5))) return AccountChangeResult.Busy;
        try
        {
            SavedAccountLogin? row;
            lock (_sessionLock)
            {
                if (generation != _loginGeneration || origin != GetServiceBaseUri()) return AccountChangeResult.Busy;
                row = _savedAccounts.FirstOrDefault(e => e.Origin == origin.AbsoluteUri && e.UserId == userId);
                if (row == null || Expired(row) || row.DeviceId != deviceId) return AccountChangeResult.Expired;
            }

            var endpoint = new Uri(origin, "/api/auth/ltoken");
            var raw = await SendWithTransientRetryAsync(() =>
            {
                var req = new HttpRequestMessage(HttpMethod.Post, endpoint);
                req.Headers.Add("X-SToken", row.Stoken);
                req.Content = new StringContent("{}", Encoding.UTF8, "application/json");
                return req;
            }, retryOnTransientFailure: true);
            if (raw.IsNetworkError) return AccountChangeResult.Unavailable;
            if (!allowed() || origin != GetServiceBaseUri() || deviceId != _settings.Identity.DeviceId)
                return AccountChangeResult.Busy;
            var parsed = ParseEnvelope<AccountLtokenIssueData>(raw.StatusCode, raw.Body, raw.RetryAfter);
            lock (_sessionLock)
            {
                if (generation != _loginGeneration || !_savedAccounts.Contains(row)) return AccountChangeResult.Busy;
                if (raw.StatusCode is 401 or 403 && parsed.Code == OsmiumErrorCode.Forbidden)
                {
                    ForgetSavedAccount(row.UserId);
                    return AccountChangeResult.Expired;
                }
                var data = parsed.Data;
                if (raw.StatusCode != 200 || !parsed.Ok || data == null || data.UserId != row.UserId ||
                    data.DeviceId != deviceId || data.TokenScope != "client" || data.Locked ||
                    data.AccountStatus != "active" || string.IsNullOrWhiteSpace(data.Ltoken) || data.ExpiresIn <= 30)
                    return AccountChangeResult.Unavailable;
                if (Expired(row)) return AccountChangeResult.Expired;
                var remaining = OtherAccounts(origin.AbsoluteUri, userId);
                PersistAccounts(new AccountPersistedSession
                {
                    ServiceUrl = row.Origin,
                    DeviceId = row.DeviceId,
                    UserId = data.UserId,
                    Email = data.Email,
                    RecoveryEmail = data.RecoveryEmail,
                    HasRecoveryEmail = data.HasRecoveryEmail,
                    Username = data.Username,
                    AvatarData = data.AvatarData,
                    Stoken = row.Stoken,
                    StokenExpiresAtUnix = row.Expires,
                    HasEmail = data.HasEmail,
                    HasPassword = data.HasPassword,
                    TwoFaEnabled = data.TwoFaEnabled
                }, remaining);
                _savedAccounts = remaining;
                _loginGeneration++;
                _sameAccountDevices = [];
                ApplyLoginState(new AccountLoginSessionData
                {
                    UserId = data.UserId,
                    Email = data.Email,
                    RecoveryEmail = data.RecoveryEmail,
                    HasRecoveryEmail = data.HasRecoveryEmail,
                    Username = data.Username,
                    AvatarData = data.AvatarData,
                    AvatarReview = data.AvatarReview,
                    Stoken = row.Stoken,
                    Ltoken = data.Ltoken,
                    LtokenExpiresIn = data.ExpiresIn,
                    AccountStatus = data.AccountStatus,
                    HasEmail = data.HasEmail,
                    HasPassword = data.HasPassword,
                    TwoFaEnabled = data.TwoFaEnabled
                }, deviceId, save: false);
                _stokenExpiresAtUnix = row.Expires;
            }
        }
        finally
        {
            _authLock.Release();
        }
        LoginSessionApplied?.Invoke();
        SessionChanged?.Invoke();
        SameAccountDevicesChanged?.Invoke([]);
        _ = RefreshDevicesAsync();
        return AccountChangeResult.Done;
    }
}
