using System.Net;
using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Osmium.Core.Models;
using Osmium.Core.Network;

namespace Osmium.Core.Services;

public sealed partial class AccountService : IDisposable
{
    private const string SessionFileName = "osmium_account_session.dat";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true
    };

    private static readonly TimeSpan[] TransientRetryDelays =
    [
        TimeSpan.FromMilliseconds(350),
        TimeSpan.FromMilliseconds(900)
    ];

    private readonly SettingsService _settings;
    private readonly LoggingService _log;
    private readonly HttpClient _httpClient;
    private readonly SemaphoreSlim _authLock = new(1, 1);
    private readonly object _rotateInFlightLock = new();
    private Task<AccountApiResult<AccountLtokenIssueData>>? _rotateInFlight;
    private readonly string _sessionFilePath;
    private readonly Lock _sessionLock = new();
    private long _loginGeneration;

    private string _userId = string.Empty;
    private string _email = string.Empty;
    private string _recoveryEmail = string.Empty;
    private string _username = string.Empty;
    private string? _avatarData;
    private string _stoken = string.Empty;
    private long _stokenExpiresAtUnix;
    private string _ltoken = string.Empty;
    private long _ltokenExpiresAtUnix;
    private string _boundDeviceId = string.Empty;
    private string _accountStatus = "unknown";
    private bool _isLocked;
    private string? _lockedAt;
    private bool _hasEmail = true;
    private bool _hasRecoveryEmail;
    private bool _hasPassword = true;
    private bool _twoFaEnabled;
    private List<AccountDeviceDto> _sameAccountDevices = [];

    public Func<string, object[], string>? Localizer
    {
        get;
        set;
    }

    public event Action? LoginSessionApplied;
    public event Action? SessionChanged;
    public event Action<IReadOnlyList<AccountDeviceDto>>? SameAccountDevicesChanged;
    public event Action<string>? DeviceRemoved;

    public AccountService(SettingsService settings, LoggingService log)
    {
        _settings = settings;
        _log = log;
        _sessionFilePath = Path.Combine(
            settings.DataDirectory,
            settings.IsServiceHostMode ? ServiceAutoStartHelper.ServiceSessionFileName : SessionFileName);

        var handler = new HttpClientHandler
        {
            Proxy = Osmium.Core.Network.LocalProxyPolicy.Instance,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate,
            AllowAutoRedirect = false
        };
        _httpClient = new HttpClient(handler)
        {
            Timeout = TimeSpan.FromSeconds(25)
        };
        _httpClient.DefaultRequestHeaders.UserAgent.ParseAdd($"Osmium-AccountSecurity/{AppVersionInfo.Current}");
        _httpClient.DefaultRequestHeaders.Add("X-Client-Version", AppVersionInfo.Current);

        LoadPersistedSession();
    }

    // Token renewal keeps this login. A fresh sign-in, even as the same user, does not.
    public long LoginGeneration
    {
        get { lock (_sessionLock) return _loginGeneration; }
    }

    internal long? GetLoginGeneration(string userId)
    {
        lock (_sessionLock)
        {
            return IsLoggedIn && !string.IsNullOrWhiteSpace(userId) && userId == _userId
                ? _loginGeneration : null;
        }
    }

    public bool IsLoggedIn => !string.IsNullOrWhiteSpace(_stoken) && !IsStokenExpiredLocally();
    public bool HasLtoken => !string.IsNullOrWhiteSpace(_ltoken) && !IsLtokenExpiredLocally();

    public bool IsLtokenExpiringSoon => !HasLtoken ||
                                        (_ltokenExpiresAtUnix > 0 &&
                                         DateTimeOffset.UtcNow.ToUnixTimeSeconds() >= _ltokenExpiresAtUnix - 180);

    public string BoundDeviceId => _boundDeviceId;
    public string CurrentUserId => _userId;
    public Func<AccountChallengeInfo, Task<bool>>? SolveReadCaptchaAsync { get; set; }
    public string CurrentEmail => _email;
    public string CurrentRecoveryEmail => _recoveryEmail;
    public string CurrentUsername => _username;
    public string? CurrentAvatarData => _avatarData;
    public AvatarReviewInfo? AvatarReview { get; private set; }
    public string CurrentLtoken => HasLtoken ? _ltoken : string.Empty;
    public string AccountStatus => _accountStatus;
    public bool IsLocked => _isLocked;
    public string? LockedAt => _lockedAt;
    public bool HasEmail => _hasEmail;
    public bool HasRecoveryEmail => _hasRecoveryEmail;
    public bool HasPassword => _hasPassword;
    public bool TwoFaEnabled => _twoFaEnabled;
    public bool IsProfileComplete => _hasEmail && _hasPassword;

    public IReadOnlyList<AccountDeviceDto> SameAccountDevices
    {
        get
        {
            lock (_sessionLock)
            {
                return _sameAccountDevices.ToList();
            }
        }
    }

    public static string GenerateRandomUsername()
    {
        const string chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
        Span<byte> buf = stackalloc byte[6];
        RandomNumberGenerator.Fill(buf);
        var sb = new StringBuilder("Osmium-", 13);
        for (int i = 0; i < 6; i++)
        {
            sb.Append(chars[buf[i] % chars.Length]);
        }

        return sb.ToString();
    }

    public Uri GetServiceBaseUri() => ResolveServiceBaseUri(_settings.Settings.SignalingServerUrl);

    public static Uri ResolveServiceBaseUri(string signalingServerUrl)
    {
        string sigUrl = SignalingClient.NormalizeServerUrl(signalingServerUrl);
        if (!Uri.TryCreate(sigUrl, UriKind.Absolute, out var wsUri))
        {
            return new Uri(OsmiumSettings.FixedSignalingServerUrl, UriKind.Absolute);
        }

        const string scheme = "https";
        var builder = new UriBuilder(wsUri)
        {
            Scheme = scheme,
            Path = "/",
            Query = string.Empty,
            Fragment = string.Empty
        };
        if ((scheme == "https" && wsUri.Port == 443) || (scheme == "http" && wsUri.Port == 80))
        {
            builder.Port = -1;
        }

        return builder.Uri;
    }

    public Uri ResolveServiceUri(string relativeOrAbsoluteUrl)
    {
        var baseUri = GetServiceBaseUri();
        if (Uri.TryCreate(relativeOrAbsoluteUrl, UriKind.Absolute, out var absolute))
        {
            if (string.Equals(absolute.Scheme, baseUri.Scheme, StringComparison.OrdinalIgnoreCase) &&
                string.Equals(absolute.Host, baseUri.Host, StringComparison.OrdinalIgnoreCase) &&
                absolute.Port == baseUri.Port)
            {
                return absolute;
            }

            return new Uri(baseUri, absolute.PathAndQuery.TrimStart('/'));
        }

        return new Uri(baseUri, relativeOrAbsoluteUrl.TrimStart('/'));
    }

    public async Task InitializeOnStartupAsync()
    {
        if (!IsLoggedIn) return;
        try
        {
            var res = await RotateLtokenAsync();
            if (res.Ok)
            {
                _ = RefreshDevicesAsync();
            }
        }
        catch (Exception ex)
        {
            _log.Warn($"AccountService startup token rotation failed: {ex.Message}");
        }
    }

    public async Task<bool> EnsureAuthenticatedAsync()
    {
        if (HasLtoken) return true;
        if (!IsLoggedIn) return false;
        var rotate = await RotateLtokenAsync();
        return rotate.Ok && HasLtoken;
    }

    internal void UpdateSameAccountDevices(long generation, IReadOnlyList<AccountDeviceDto> devices)
    {
        string myId = _settings.Identity.DeviceId;
        var filtered = devices
            .Where(d => !string.IsNullOrWhiteSpace(d.DeviceId))
            .OrderByDescending(d => d.DeviceId == myId)
            .ThenByDescending(d => d.IsOnline)
            .ThenByDescending(d => d.LastActiveAt)
            .ToList();

        lock (_sessionLock)
        {
            if (generation != _loginGeneration || !IsLoggedIn) return;
            _sameAccountDevices = filtered;
        }

        SameAccountDevicesChanged?.Invoke(filtered);
    }

    public AccountDeviceDto? FindPeerDevice(string deviceId)
    {
        string norm = DeviceIdentity.NormalizeDeviceId(deviceId);
        lock (_sessionLock)
        {
            return _sameAccountDevices.FirstOrDefault(d => d.DeviceId == norm);
        }
    }

    public string GetEffectiveLocalDeviceName()
    {
        if (IsLoggedIn)
        {
            var self = FindPeerDevice(_settings.Identity.DeviceId);
            if (self != null && !string.IsNullOrWhiteSpace(self.DeviceName))
            {
                return self.DeviceName;
            }
        }

        return !string.IsNullOrWhiteSpace(_settings.Identity.DeviceName)
            ? _settings.Identity.DeviceName
            : Environment.MachineName;
    }

    public string ResolveAccountDeviceName(string? deviceId, string? fallback)
    {
        if (IsLoggedIn && !string.IsNullOrWhiteSpace(deviceId))
        {
            var dev = FindPeerDevice(deviceId);
            if (dev != null && !string.IsNullOrWhiteSpace(dev.DeviceName))
            {
                return dev.DeviceName;
            }
        }

        if (!string.IsNullOrWhiteSpace(fallback)) return fallback;
        return !string.IsNullOrWhiteSpace(deviceId) ? DeviceIdentity.FormatDeviceId(deviceId) : string.Empty;
    }

    public Task<AccountApiResult<AccountLoginSessionData>> StartLoginAsync(string email, string password)
        => SendAnonymousJsonAsync<AccountLoginSessionData>(HttpMethod.Post, "/api/auth/login", new
        {
            email = email.Trim(),
            password,
            device_id = _settings.Identity.DeviceId,
            device_name = _settings.Identity.DeviceName,
            os_version = Environment.OSVersion.VersionString,
            device_secret = _settings.Identity.DeviceSecret
        }, retryOnTransient: true);

    public Task<AccountApiResult<AccountOtpSentData>> StartRegisterSendCodeAsync(string email)
        => SendAnonymousJsonAsync<AccountOtpSentData>(HttpMethod.Post, "/api/auth/register/send-code", new
        {
            email = email.Trim()
        });

    public Task<AccountApiResult<AccountRegistrationConfig>> GetRegistrationConfigAsync()
        => SendAnonymousJsonAsync<AccountRegistrationConfig>(HttpMethod.Get, "/api/auth/registration-config", null);

    public async Task<AccountApiResult<AccountLoginSessionData>> ConfirmRegisterAsync(
        string email,
        string username,
        string password,
        string code)
    {
        string trimmedEmail = email.Trim();
        string trimmedUsername = username.Trim();
        string trimmedPassword = password.Trim();
        if (trimmedPassword.Length > 0 &&
            (string.Equals(trimmedPassword, trimmedEmail, StringComparison.OrdinalIgnoreCase) ||
             string.Equals(trimmedPassword, trimmedUsername, StringComparison.OrdinalIgnoreCase)))
        {
            return new AccountApiResult<AccountLoginSessionData>
            {
                Code = OsmiumErrorCode.PasswordMatchesAccount,
                HttpStatusCode = 400
            };
        }

        var result = await SendAnonymousJsonAsync<AccountLoginSessionData>(HttpMethod.Post,
            "/api/auth/register/confirm", new
            {
                email = trimmedEmail,
                username = trimmedUsername,
                password,
                code = code.Trim(),
                device_id = _settings.Identity.DeviceId,
                device_name = _settings.Identity.DeviceName,
                os_version = Environment.OSVersion.VersionString,
                device_secret = _settings.Identity.DeviceSecret
            });
        if (result.Ok && result.Data != null && !string.IsNullOrWhiteSpace(result.Data.Stoken))
        {
            ApplyLoginSession(trimmedEmail, result.Data);
        }

        return result;
    }

    public Task<AccountApiResult<RecoveryLookupData>> LookupAccountRecoveryAsync(string email)
        => SendAnonymousJsonAsync<RecoveryLookupData>(HttpMethod.Post, "/api/auth/recovery/lookup", new
        {
            email = email.Trim()
        });

    public Task<AccountApiResult<AccountChallengeInfo>> StartResetPasswordSendCodeAsync(
        string recoveryToken,
        string channel,
        string confirmEmail)
        => SendAnonymousJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/auth/reset-password/send-code", new
        {
            recovery_token = recoveryToken.Trim(),
            channel = channel.Trim().ToLowerInvariant(),
            confirm_email = confirmEmail.Trim()
        });

    public Task<AccountApiResult<object>> ConfirmResetPasswordAsync(
        string recoveryToken,
        string channel,
        string confirmEmail,
        string code,
        string newPassword)
        => SendAnonymousJsonAsync<object>(HttpMethod.Post, "/api/auth/reset-password/confirm", new
        {
            recovery_token = recoveryToken.Trim(),
            channel = channel.Trim().ToLowerInvariant(),
            confirm_email = confirmEmail.Trim(),
            code = code.Trim(),
            new_password = newPassword
        });

    public Task<AccountApiResult<AccountChallengeInfo>> StartRecoveryLoginSendCodeAsync(
        string recoveryToken,
        string confirmEmail)
        => SendAnonymousJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/auth/recovery-login/send-code", new
        {
            recovery_token = recoveryToken.Trim(),
            confirm_email = confirmEmail.Trim()
        });

    public async Task<AccountApiResult<AccountLoginSessionData>> ConfirmRecoveryLoginAsync(
        string recoveryToken,
        string confirmEmail,
        string code)
    {
        var result = await SendAnonymousJsonAsync<AccountLoginSessionData>(
            HttpMethod.Post,
            "/api/auth/recovery-login/confirm",
            new
            {
                recovery_token = recoveryToken.Trim(),
                confirm_email = confirmEmail.Trim(),
                code = code.Trim(),
                device_id = _settings.Identity.DeviceId,
                device_name = _settings.Identity.DeviceName,
                os_version = Environment.OSVersion.VersionString,
                device_secret = _settings.Identity.DeviceSecret
            },
            retryOnTransient: false);
        if (result.Ok && result.Data != null && !string.IsNullOrWhiteSpace(result.Data.Stoken))
        {
            ApplyLoginSession(string.Empty, result.Data);
        }

        return result;
    }

    public async Task<AccountApiResult<T>> PollChallengeAsync<T>(
        string pollUrl, string challengeSecret, CancellationToken cancellationToken)
    {
        var uri = new UriBuilder(ResolveServiceUri(pollUrl));
        string query = uri.Query.TrimStart('?');
        uri.Query = string.IsNullOrEmpty(query) ? "wait=1" : $"{query}&wait=1";
        var raw = await SendWithTransientRetryAsync(() =>
        {
            var req = new HttpRequestMessage(HttpMethod.Get, uri.Uri);
            req.Headers.Add("X-Challenge-Secret", challengeSecret);
            return req;
        }, retryOnTransientFailure: false, cancellationToken);

        return raw.IsNetworkError
            ? NetworkErrorResult<T>()
            : ParseEnvelope<T>(raw.StatusCode, raw.Body, raw.RetryAfter);
    }

    public Task<AccountApiResult<QrLoginCreateData>> CreateQrLoginAsync()
        => SendAnonymousJsonAsync<QrLoginCreateData>(HttpMethod.Post, "/api/auth/qr/create", new
        {
            device_id = _settings.Identity.DeviceId,
            device_name = _settings.Identity.DeviceName,
            os_version = Environment.OSVersion.VersionString,
            device_secret = _settings.Identity.DeviceSecret
        }, retryOnTransient: true);

    public async Task<AccountApiResult<QrLoginStatusData>> PollQrLoginStatusAsync(string pollUrl, string pollSecret)
    {
        var raw = await SendWithTransientRetryAsync(() =>
        {
            var req = new HttpRequestMessage(HttpMethod.Get, ResolveServiceUri(pollUrl));
            req.Headers.Add("X-QR-Poll-Secret", pollSecret);
            return req;
        }, retryOnTransientFailure: false);

        return raw.IsNetworkError
            ? NetworkErrorResult<QrLoginStatusData>()
            : ParseEnvelope<QrLoginStatusData>(raw.StatusCode, raw.Body, raw.RetryAfter);
    }

    public async Task<AccountApiResult<object>> CancelQrLoginAsync(string qrId, string pollSecret)
    {
        string jsonPayload = JsonSerializer.Serialize(new { qid = qrId });
        var raw = await SendWithTransientRetryAsync(() =>
        {
            var req = CreateJsonRequest(HttpMethod.Post, "/api/auth/qr/cancel", jsonPayload);
            req.Headers.Add("X-QR-Poll-Secret", pollSecret);
            return req;
        }, retryOnTransientFailure: false);

        return raw.IsNetworkError
            ? NetworkErrorResult<object>()
            : ParseEnvelope<object>(raw.StatusCode, raw.Body, raw.RetryAfter);
    }

    public async Task<AccountApiResult<OAuthProvidersData>> GetOAuthProvidersAsync()
    {
        var result = await SendAnonymousJsonAsync<OAuthProvidersData>(
            HttpMethod.Get,
            "/api/auth/oauth/providers?platform=windows",
            retryOnTransient: true);
        if (!result.Ok || result.Data == null)
        {
            _log.Warn($"OAuth provider discovery failed (HTTP {result.HttpStatusCode}, " +
                      $"code {result.Code}, client {AppVersionInfo.Current}).");
        }
        return result;
    }

    public Task<AccountApiResult<OAuthStartData>> StartOAuthLoginAsync(string provider)
        => SendAnonymousJsonAsync<OAuthStartData>(HttpMethod.Post, "/api/auth/oauth/start", new
        {
            provider = provider.Trim().ToLowerInvariant(),
            platform = "windows",
            device_id = _settings.Identity.DeviceId,
            device_name = _settings.Identity.DeviceName,
            os_version = Environment.OSVersion.VersionString,
            device_secret = _settings.Identity.DeviceSecret
        }, retryOnTransient: true);

    public async Task<AccountApiResult<OAuthStatusData>> PollOAuthStatusAsync(string pollUrl, string pollSecret)
    {
        var raw = await SendWithTransientRetryAsync(() =>
        {
            var req = new HttpRequestMessage(HttpMethod.Get, ResolveServiceUri(pollUrl));
            req.Headers.Add("X-OAuth-Secret", pollSecret);
            return req;
        }, retryOnTransientFailure: false);

        return raw.IsNetworkError
            ? NetworkErrorResult<OAuthStatusData>()
            : ParseEnvelope<OAuthStatusData>(raw.StatusCode, raw.Body, raw.RetryAfter);
    }

    public async Task<AccountApiResult<object>> CancelOAuthLoginAsync(string state, string pollSecret)
    {
        string jsonPayload = JsonSerializer.Serialize(new { state });
        var raw = await SendWithTransientRetryAsync(() =>
        {
            var req = CreateJsonRequest(HttpMethod.Post, "/api/auth/oauth/cancel", jsonPayload);
            req.Headers.Add("X-OAuth-Secret", pollSecret);
            return req;
        }, retryOnTransientFailure: false);

        return raw.IsNetworkError
            ? NetworkErrorResult<object>()
            : ParseEnvelope<object>(raw.StatusCode, raw.Body, raw.RetryAfter);
    }

    public Task<AccountApiResult<OAuthBindingsData>> GetOAuthBindingsAsync()
        => SendAuthenticatedJsonAsync<OAuthBindingsData>(
            HttpMethod.Get,
            "/api/account/oauth/bindings?platform=windows",
            retryOnTransient: true);

    public Task<AccountApiResult<OAuthStartData>> StartOAuthBindAsync(string provider)
        => SendAuthenticatedJsonAsync<OAuthStartData>(HttpMethod.Post, "/api/account/oauth/bind/start", new
        {
            provider = provider.Trim().ToLowerInvariant(),
            platform = "windows"
        }, retryOnTransient: true);

    public Task<AccountApiResult<object>> UnbindOAuthProviderAsync(string provider)
        => SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/account/oauth/unbind", new
        {
            provider = provider.Trim().ToLowerInvariant()
        }, retryOnTransient: false);

    public void ApplyLoginSession(string email, AccountLoginSessionData loginData)
    {
        string normAssigned = !string.IsNullOrWhiteSpace(loginData.DeviceId)
            ? DeviceIdentity.NormalizeDeviceId(loginData.DeviceId)
            : string.Empty;

        lock (_sessionLock)
        {
            _loginGeneration++;
            if (_userId != loginData.UserId) _sameAccountDevices = [];
            var origin = GetServiceBaseUri().AbsoluteUri;
            _savedAccounts.RemoveAll(row => row.Origin == origin && row.UserId == loginData.UserId);
            ApplyLoginState(loginData, normAssigned);
        }

        LoginSessionApplied?.Invoke();

        if (normAssigned.Length is >= 6 and <= 12 &&
            !string.Equals(normAssigned, _settings.Identity.DeviceId, StringComparison.Ordinal))
        {
            _settings.AdoptAssignedDeviceId(normAssigned);
        }

        SessionChanged?.Invoke();
        _ = RefreshDevicesAsync();
    }

    private void ApplyLoginState(AccountLoginSessionData loginData, string normAssigned, bool save = true)
    {
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        _userId = loginData.UserId;
        _hasEmail = loginData.HasEmail;
        _hasRecoveryEmail = loginData.HasRecoveryEmail;
        _hasPassword = loginData.HasPassword;
        _twoFaEnabled = loginData.TwoFaEnabled;
        _email = _hasEmail ? (loginData.Email ?? string.Empty) : string.Empty;
        _recoveryEmail = _hasRecoveryEmail ? (loginData.RecoveryEmail ?? string.Empty) : string.Empty;
        _username = loginData.Username ?? string.Empty;
        _avatarData = loginData.AvatarData;
        AvatarReview = loginData.AvatarReview;
        _stoken = loginData.Stoken;
        _stokenExpiresAtUnix = loginData.StokenExpiresIn > 0 ? now + loginData.StokenExpiresIn : 0;
        _ltoken = loginData.Ltoken;
        _ltokenExpiresAtUnix = loginData.LtokenExpiresIn > 0 ? now + loginData.LtokenExpiresIn : 0;
        _boundDeviceId = normAssigned.Length is >= 6 and <= 12 ? normAssigned : _settings.Identity.DeviceId;
        _accountStatus = string.IsNullOrWhiteSpace(loginData.AccountStatus)
            ? (loginData.Locked ? "locked" : "active")
            : loginData.AccountStatus;
        _isLocked = loginData.Locked || string.Equals(_accountStatus, "locked", StringComparison.OrdinalIgnoreCase);
        _lockedAt = loginData.LockedAt;

        if (save) SavePersistedSession();
    }

    public Task<AccountApiResult<AccountLtokenIssueData>> RotateLtokenAsync()
    {
        lock (_rotateInFlightLock)
        {
            if (_rotateInFlight is { IsCompleted: false } existing)
            {
                return existing;
            }

            var task = RotateLtokenInternalAsync(staleLtoken: null);
            _rotateInFlight = task;
            return task;
        }
    }

    private async Task<AccountApiResult<AccountLtokenIssueData>> RotateLtokenInternalAsync(string? staleLtoken)
    {
        bool sessionUpdated = false;
        bool clearSessionOnForbidden = false;
        long generation = LoginGeneration;
        AccountApiResult<AccountLtokenIssueData> result;

        await _authLock.WaitAsync();
        try
        {
            if (generation != LoginGeneration) return UnauthorizedResult<AccountLtokenIssueData>();
            if (!string.IsNullOrEmpty(staleLtoken) &&
                !string.IsNullOrEmpty(_ltoken) &&
                !string.Equals(_ltoken, staleLtoken, StringComparison.Ordinal) &&
                !IsLtokenExpiredLocally())
            {
                return new AccountApiResult<AccountLtokenIssueData>
                {
                    Ok = true,
                    HttpStatusCode = 200,
                    Code = OsmiumErrorCode.Ok,
                    Data = new AccountLtokenIssueData
                    {
                        UserId = _userId,
                        Email = _email,
                        RecoveryEmail = _recoveryEmail,
                        HasRecoveryEmail = _hasRecoveryEmail,
                        Username = _username,
                        AvatarData = _avatarData,
                        AvatarReview = AvatarReview,
                        Ltoken = _ltoken,
                        AccountStatus = _accountStatus,
                        Locked = _isLocked,
                        LockedAt = _lockedAt,
                        HasEmail = _hasEmail,
                        HasPassword = _hasPassword,
                        TwoFaEnabled = _twoFaEnabled,
                        DeviceId = _boundDeviceId
                    }
                };
            }

            string usedStoken = _stoken;
            if (string.IsNullOrWhiteSpace(usedStoken) || IsStokenExpiredLocally())
            {
                ClearSessionState(clearEmail: false, generation);
                return UnauthorizedResult<AccountLtokenIssueData>();
            }

            var target = ResolveServiceUri("/api/auth/ltoken");
            var raw = await SendWithTransientRetryAsync(() =>
            {
                var req = new HttpRequestMessage(HttpMethod.Post, target);
                req.Headers.Add("X-SToken", usedStoken);
                req.Content = new StringContent("{}", Encoding.UTF8, "application/json");
                return req;
            }, retryOnTransientFailure: true);

            if (raw.IsNetworkError)
            {
                return NetworkErrorResult<AccountLtokenIssueData>();
            }

            var parsed = ParseEnvelope<AccountLtokenIssueData>(raw.StatusCode, raw.Body, raw.RetryAfter);
            if (!string.Equals(_stoken, usedStoken, StringComparison.Ordinal))
            {
                return UnauthorizedResult<AccountLtokenIssueData>();
            }

            if (parsed.Ok && parsed.Data != null && !string.IsNullOrWhiteSpace(parsed.Data.Ltoken))
            {
                string boundId = DeviceIdentity.NormalizeDeviceId(parsed.Data.DeviceId);
                if (boundId.Length is >= 6 and <= 12 && boundId != "000000" &&
                    !string.Equals(boundId, _settings.Identity.DeviceId, StringComparison.Ordinal))
                {
                    _log.Warn("Account session no longer matches this device. Sign in again to restore the session.");
                    ClearSessionState(clearEmail: false, generation);
                    return UnauthorizedResult<AccountLtokenIssueData>();
                }

                using var guard = _sessionLock.EnterScope();
                if (generation != _loginGeneration) return UnauthorizedResult<AccountLtokenIssueData>();
                long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                if (!string.IsNullOrWhiteSpace(parsed.Data.UserId)) _userId = parsed.Data.UserId;
                _hasEmail = parsed.Data.HasEmail;
                _hasRecoveryEmail = parsed.Data.HasRecoveryEmail;
                _hasPassword = parsed.Data.HasPassword;
                _twoFaEnabled = parsed.Data.TwoFaEnabled;
                _email = _hasEmail
                    ? (!string.IsNullOrWhiteSpace(parsed.Data.Email) ? parsed.Data.Email : _email)
                    : string.Empty;
                _recoveryEmail = _hasRecoveryEmail ? (parsed.Data.RecoveryEmail ?? string.Empty) : string.Empty;
                if (!string.IsNullOrWhiteSpace(parsed.Data.Username)) _username = parsed.Data.Username;
                _avatarData = parsed.Data.AvatarData;
                AvatarReview = parsed.Data.AvatarReview;
                _ltoken = parsed.Data.Ltoken;
                _ltokenExpiresAtUnix = parsed.Data.ExpiresIn > 0 ? now + parsed.Data.ExpiresIn : 0;
                _accountStatus = string.IsNullOrWhiteSpace(parsed.Data.AccountStatus)
                    ? (parsed.Data.Locked ? "locked" : "active")
                    : parsed.Data.AccountStatus;
                _isLocked = parsed.Data.Locked ||
                            string.Equals(_accountStatus, "locked", StringComparison.OrdinalIgnoreCase);
                _lockedAt = parsed.Data.LockedAt;

                if (boundId.Length is >= 6 and <= 12)
                {
                    _boundDeviceId = boundId;
                }

                SavePersistedSession();
                sessionUpdated = true;
            }
            else if (raw.StatusCode == 403)
            {
                clearSessionOnForbidden = true;
            }

            result = parsed;
        }
        finally
        {
            _authLock.Release();
        }

        if (clearSessionOnForbidden)
        {
            ClearSessionState(clearEmail: false, generation);
        }
        else if (sessionUpdated)
        {
            SessionChanged?.Invoke();
        }

        return result;
    }

    public async Task<AccountApiResult<object>> LogoutAsync(bool revokeAll = false, bool forgetProfile = false)
    {
        long generation = LoginGeneration;
        AccountApiResult<object> result;
        if (HasLtoken)
        {
            result = await SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/auth/logout", new
            {
                revoke_stoken = revokeAll,
                device_id = _settings.Identity.DeviceId
            });
        }
        else
        {
            result = new AccountApiResult<object> { Ok = true, HttpStatusCode = 200, Code = OsmiumErrorCode.Ok };
        }

        ClearSessionState(clearEmail: forgetProfile, generation);
        return result;
    }

    internal void HandleRemoteRevoked(long generation)
        => ClearSessionState(clearEmail: false, generation);

    public async Task<AccountApiResult<AccountStatusData>> GetAccountStatusAsync()
    {
        var result = await SendAuthenticatedJsonAsync<AccountStatusData>(HttpMethod.Get, "/api/account/status");
        if (result.Ok && result.Data != null)
        {
            if (!string.IsNullOrWhiteSpace(result.Data.UserId)) _userId = result.Data.UserId;
            _hasEmail = result.Data.HasEmail;
            _hasRecoveryEmail = result.Data.HasRecoveryEmail;
            _hasPassword = result.Data.HasPassword;
            _twoFaEnabled = result.Data.TwoFaEnabled;
            _email = _hasEmail
                ? (!string.IsNullOrWhiteSpace(result.Data.Email) ? result.Data.Email : _email)
                : string.Empty;
            _recoveryEmail = _hasRecoveryEmail ? (result.Data.RecoveryEmail ?? string.Empty) : string.Empty;
            if (!string.IsNullOrWhiteSpace(result.Data.Username)) _username = result.Data.Username;
            _avatarData = result.Data.AvatarData;
            AvatarReview = result.Data.AvatarReview;
            _accountStatus = string.IsNullOrWhiteSpace(result.Data.AccountStatus)
                ? (result.Data.Locked ? "locked" : "active")
                : result.Data.AccountStatus;
            _isLocked = result.Data.Locked ||
                        string.Equals(_accountStatus, "locked", StringComparison.OrdinalIgnoreCase);
            _lockedAt = result.Data.LockedAt;
            SavePersistedSession();
            SessionChanged?.Invoke();
        }

        return result;
    }

    public async Task<AccountApiResult<AccountProfileUpdateData>> UpdateProfileAsync(string? username,
        string? avatarData)
    {
        var fields = new Dictionary<string, string>();
        if (username != null) fields["username"] = username;
        if (avatarData != null) fields["avatar_data"] = avatarData;
        var result = await SendAuthenticatedJsonAsync<AccountProfileUpdateData>(
            HttpMethod.Post, "/api/account/profile", fields);
        if (result.Ok && result.Data != null)
        {
            if (!string.IsNullOrWhiteSpace(result.Data.Username)) _username = result.Data.Username;
            _avatarData = result.Data.AvatarData;
            AvatarReview = result.Data.AvatarReview;
            SavePersistedSession();
            SessionChanged?.Invoke();
        }

        return result;
    }

    public Task<AccountApiResult<AccountChallengeInfo>> StartChangeEmailSendCodeAsync(
        string? currentPassword,
        string? currentEmail,
        string newEmail)
    {
        var payload = new Dictionary<string, object>
        {
            ["new_email"] = newEmail.Trim()
        };
        if (!string.IsNullOrEmpty(currentPassword))
        {
            payload["password"] = currentPassword;
        }

        if (!string.IsNullOrWhiteSpace(currentEmail))
        {
            payload["current_email"] = currentEmail.Trim();
        }

        return SendAuthenticatedJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/account/email/send-code",
            payload);
    }

    public async Task<AccountApiResult<AccountEmailUpdateData>> ConfirmChangeEmailAsync(string? currentPassword,
        string newEmail, string code)
    {
        var payload = new Dictionary<string, object>
        {
            ["new_email"] = newEmail.Trim(),
            ["code"] = code.Trim()
        };
        if (!string.IsNullOrEmpty(currentPassword))
        {
            payload["password"] = currentPassword;
        }

        var result = await SendAuthenticatedJsonAsync<AccountEmailUpdateData>(HttpMethod.Post,
            "/api/account/email/confirm", payload);
        if (result.Ok && result.Data != null && !string.IsNullOrWhiteSpace(result.Data.Email))
        {
            _email = result.Data.Email;
            _hasEmail = result.Data.HasEmail;
            _hasPassword = result.Data.HasPassword;
            SavePersistedSession();
            SessionChanged?.Invoke();
        }

        return result;
    }

    public Task<AccountApiResult<AccountChallengeInfo>> StartBindRecoveryEmailSendCodeAsync(
        string password,
        string currentEmail,
        string recoveryEmail)
        => SendAuthenticatedJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/account/recovery-email/send-code",
            new
            {
                password,
                current_email = currentEmail.Trim(),
                recovery_email = recoveryEmail.Trim()
            });

    public async Task<AccountApiResult<AccountRecoveryEmailUpdateData>> ConfirmBindRecoveryEmailAsync(
        string password,
        string recoveryEmail,
        string code)
    {
        var result = await SendAuthenticatedJsonAsync<AccountRecoveryEmailUpdateData>(
            HttpMethod.Post,
            "/api/account/recovery-email/confirm",
            new
            {
                password,
                recovery_email = recoveryEmail.Trim(),
                code = code.Trim()
            });
        if (result.Ok && result.Data != null)
        {
            _hasRecoveryEmail = result.Data.HasRecoveryEmail;
            _recoveryEmail = result.Data.RecoveryEmail ?? string.Empty;
            SavePersistedSession();
            SessionChanged?.Invoke();
        }

        return result;
    }

    public Task<AccountApiResult<AccountChallengeInfo>> StartRemoveRecoveryEmailSendCodeAsync(
        string password,
        string confirmEmail)
        => SendAuthenticatedJsonAsync<AccountChallengeInfo>(
            HttpMethod.Post,
            "/api/account/recovery-email/remove/send-code",
            new
            {
                password,
                confirm_email = confirmEmail.Trim()
            });

    public async Task<AccountApiResult<AccountRecoveryEmailUpdateData>> ConfirmRemoveRecoveryEmailAsync(
        string password,
        string code)
    {
        var result = await SendAuthenticatedJsonAsync<AccountRecoveryEmailUpdateData>(
            HttpMethod.Post,
            "/api/account/recovery-email/remove/confirm",
            new
            {
                password,
                code = code.Trim()
            });
        if (result.Ok && result.Data != null)
        {
            _hasRecoveryEmail = result.Data.HasRecoveryEmail;
            _recoveryEmail = result.Data.RecoveryEmail ?? string.Empty;
            SavePersistedSession();
            SessionChanged?.Invoke();
        }

        return result;
    }

    public Task<AccountApiResult<AccountChallengeInfo>> StartSetPasswordSendCodeAsync(string confirmEmail)
        => SendAuthenticatedJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/account/password/send-code",
            new
            {
                confirm_email = confirmEmail.Trim()
            });

    public async Task<AccountApiResult<AccountPasswordSetData>> ConfirmSetPasswordAsync(string code, string newPassword)
    {
        var result = await SendAuthenticatedJsonAsync<AccountPasswordSetData>(HttpMethod.Post,
            "/api/account/password/confirm", new
            {
                code = code.Trim(),
                new_password = newPassword
            });
        if (result.Ok && result.Data != null)
        {
            _hasEmail = result.Data.HasEmail;
            _hasPassword = result.Data.HasPassword;
            SavePersistedSession();
            SessionChanged?.Invoke();
            _ = RefreshDevicesAsync();
        }

        return result;
    }

    public Task<AccountApiResult<AccountChallengeInfo>> SendLockCodeAsync(string confirmEmail)
        => SendAuthenticatedJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/account/lock/send-code", new
        {
            confirm_email = confirmEmail.Trim()
        });

    public async Task<AccountApiResult<AccountStatusData>> ConfirmLockAsync(string code)
    {
        var result = await SendAuthenticatedJsonAsync<AccountStatusData>(HttpMethod.Post, "/api/account/lock/confirm",
            new
            {
                code = code.Trim()
            });
        if (result.Ok && result.Data != null)
        {
            _accountStatus = "locked";
            _isLocked = true;
            _lockedAt = result.Data.LockedAt;
            SessionChanged?.Invoke();
        }

        return result;
    }

    public Task<AccountApiResult<AccountChallengeInfo>> SendUnlockCodeAsync(string confirmEmail,
        string channel = "primary")
        => SendAuthenticatedJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/account/unlock/send-code", new
        {
            confirm_email = confirmEmail.Trim(),
            channel = channel.Trim().ToLowerInvariant()
        });

    public async Task<AccountApiResult<AccountStatusData>> ConfirmUnlockAsync(string code, string channel = "primary")
    {
        var result = await SendAuthenticatedJsonAsync<AccountStatusData>(HttpMethod.Post, "/api/account/unlock/confirm",
            new
            {
                code = code.Trim(),
                channel = channel.Trim().ToLowerInvariant()
            });
        if (result.Ok && result.Data != null)
        {
            _accountStatus = "active";
            _isLocked = false;
            _lockedAt = null;
            SessionChanged?.Invoke();
        }

        return result;
    }

    public async Task<AccountApiResult<object>> DeleteAccountAsync(string password)
    {
        long generation = LoginGeneration;
        var result = await SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/account/delete", new
        {
            password,
            confirm = true
        });
        if (result.Ok)
        {
            ClearSessionState(clearEmail: true, generation);
        }

        return result;
    }

    public async Task<AccountApiResult<AccountDevicesListData>> RefreshDevicesAsync()
    {
        long generation = LoginGeneration;
        var result = await GetDevicesPageAsync();
        if (result.Ok && result.Data != null)
        {
            UpdateSameAccountDevices(generation, result.Data.Devices);
        }

        return result;
    }

    public Task<AccountApiResult<AccountDevicesListData>> GetDevicesPageAsync(int offset = 0)
        => SendAuthenticatedJsonAsync<AccountDevicesListData>(HttpMethod.Get, $"/api/account/devices?offset={offset}");

    public async Task<AccountApiResult<AccountDevicesListData>> RemoveDeviceAsync(string deviceId)
    {
        long generation = LoginGeneration;
        var result = await SendAuthenticatedJsonAsync<AccountDevicesListData>(HttpMethod.Post,
            "/api/account/devices/remove", new
            {
                device_id = deviceId
            });
        if (result.Ok && result.Data != null)
        {
            string normalizedId = DeviceIdentity.NormalizeDeviceId(deviceId);
            UpdateSameAccountDevices(generation, result.Data.Devices);
            if (generation != LoginGeneration) return UnauthorizedResult<AccountDevicesListData>();
            if (normalizedId == _settings.Identity.DeviceId)
            {
                ClearSessionState(clearEmail: false, generation);
            }

            if (!string.IsNullOrEmpty(normalizedId))
            {
                try
                {
                    DeviceRemoved?.Invoke(normalizedId);
                }
                catch
                {
                }
            }
        }

        return result;
    }

    public async Task<AccountApiResult<AccountDevicesListData>> RenameDeviceAsync(string deviceId, string? customName)
    {
        long generation = LoginGeneration;
        var result = await SendAuthenticatedJsonAsync<AccountDevicesListData>(HttpMethod.Post,
            "/api/account/devices/rename", new
            {
                device_id = DeviceIdentity.NormalizeDeviceId(deviceId),
                custom_name = customName?.Trim() ?? string.Empty
            });
        if (result.Ok && result.Data != null)
        {
            UpdateSameAccountDevices(generation, result.Data.Devices);
        }

        return result;
    }

    public Task<AccountApiResult<AccountDeviceUpdateResultData>> CheckDeviceUpdateAsync(string deviceId)
        => SendAuthenticatedJsonAsync<AccountDeviceUpdateResultData>(HttpMethod.Post,
            "/api/account/devices/update/check", new { device_id = DeviceIdentity.NormalizeDeviceId(deviceId) },
            retryOnTransient: false);

    public Task<AccountApiResult<AccountDeviceUpdateResultData>> RequestDeviceUpdateAsync(string deviceId, string? expectedVersion = null)
    {
        string target = DeviceIdentity.NormalizeDeviceId(deviceId);
        return SendAuthenticatedJsonAsync<AccountDeviceUpdateResultData>(HttpMethod.Post,
            "/api/account/devices/update", expectedVersion == null
                ? new { device_id = target }
                : new { device_id = target, expected_version = expectedVersion }, retryOnTransient: false);
    }

    public Task<AccountApiResult<AccountDevicePowerResultData>> SendDevicePowerCommandAsync(string deviceId,
        string action)
        => SendAuthenticatedJsonAsync<AccountDevicePowerResultData>(HttpMethod.Post,
            "/api/account/devices/power", new
            {
                device_id = DeviceIdentity.NormalizeDeviceId(deviceId),
                action = action.Trim().ToLowerInvariant()
            }, retryOnTransient: false);

    public Task<AccountApiResult<AccountLoginHistoryData>> GetLoginHistoryAsync(string? cursor = null)
        => SendAuthenticatedJsonAsync<AccountLoginHistoryData>(HttpMethod.Get, HistoryPath("/api/account/login-history", cursor));

    public Task<AccountApiResult<AccountRemoteHistoryData>> GetRemoteHistoryAsync(string? cursor = null)
        => SendAuthenticatedJsonAsync<AccountRemoteHistoryData>(HttpMethod.Get, HistoryPath("/api/account/remote-history", cursor));

    private static string HistoryPath(string path, string? cursor)
        => string.IsNullOrEmpty(cursor) ? path : $"{path}?cursor={Uri.EscapeDataString(cursor)}";

    public Task<AccountApiResult<QuickLaunchAppsListData>> GetQuickLaunchAppsAsync()
        => SendAuthenticatedJsonAsync<QuickLaunchAppsListData>(HttpMethod.Get, "/api/account/quick-launch/apps");

    public Task<AccountApiResult<QuickLaunchAddResultData>> AddQuickLaunchAppAsync(
        string deviceId,
        string name,
        string exePath,
        string? iconData)
        => SendAuthenticatedJsonAsync<QuickLaunchAddResultData>(HttpMethod.Post, "/api/account/quick-launch/apps", new
        {
            device_id = DeviceIdentity.NormalizeDeviceId(deviceId),
            name = name.Trim(),
            exe_path = exePath.Trim(),
            icon_data = string.IsNullOrWhiteSpace(iconData) ? null : iconData.Trim()
        }, retryOnTransient: false);

    public Task<AccountApiResult<object>> DeleteQuickLaunchAppAsync(string appId)
        => SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/account/quick-launch/apps/delete", new
        {
            id = appId.Trim()
        }, retryOnTransient: false);

    public Task<AccountApiResult<AccountBlacklistData>> GetBlacklistAsync()
        => SendAuthenticatedJsonAsync<AccountBlacklistData>(HttpMethod.Get, "/api/account/blacklist");

    public Task<AccountApiResult<object>> RemoveBlacklistUserAsync(string blockedUserId)
        => SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/account/blacklist/remove", new
        {
            blocked_user_id = blockedUserId
        });

    public Task<AccountApiResult<AccountOtpSentData>> SendTwoFaEmailAsync(string twoFaToken)
        => SendAnonymousJsonAsync<AccountOtpSentData>(HttpMethod.Post, "/api/auth/login/2fa/email/send-code",
            new { two_fa_token = twoFaToken.Trim() }, retryOnTransient: false);

    public Task<AccountApiResult<AccountLoginSessionData>> VerifyTwoFaLoginAsync(string twoFaToken, string code, bool useEmail = false)
    {
        string token = twoFaToken.Trim();
        return SendAnonymousJsonAsync<AccountLoginSessionData>(HttpMethod.Post, "/api/auth/login/2fa/verify",
            useEmail ? new { two_fa_token = token, code = code.Trim(), factor = "email" }
                     : new { two_fa_token = token, code = code.Trim() }, retryOnTransient: false);
    }

    public async Task<AccountApiResult<AccountLoginSessionData>> LoginWithKeyAsync(string loginKey)
    {
        var result = await SendAnonymousJsonAsync<AccountLoginSessionData>(HttpMethod.Post, "/api/auth/login/key", new
        {
            login_key = loginKey.Trim(),
            device_id = _settings.Identity.DeviceId,
            device_name = _settings.Identity.DeviceName,
            os_version = Environment.OSVersion.VersionString,
            device_secret = _settings.Identity.DeviceSecret
        }, retryOnTransient: false);
        if (result.Ok && result.Data != null && !string.IsNullOrWhiteSpace(result.Data.Stoken))
        {
            ApplyLoginSession(result.Data.Email, result.Data);
        }

        return result;
    }

    public Task<AccountApiResult<TwoFaSetupStartData>> StartTwoFaSetupAsync(string password)
        => SendAuthenticatedJsonAsync<TwoFaSetupStartData>(HttpMethod.Post, "/api/account/2fa/setup/start", new
        {
            password
        }, retryOnTransient: false);

    public async Task<AccountApiResult<TwoFaToggleResultData>> ConfirmTwoFaSetupAsync(string setupToken, string code)
    {
        var result = await SendAuthenticatedJsonAsync<TwoFaToggleResultData>(
            HttpMethod.Post,
            "/api/account/2fa/setup/confirm",
            new
            {
                setup_token = setupToken.Trim(),
                code = code.Trim()
            },
            retryOnTransient: false);
        if (result.Ok)
        {
            _twoFaEnabled = true;
            SavePersistedSession();
            SessionChanged?.Invoke();
        }

        return result;
    }

    public async Task<AccountApiResult<TwoFaToggleResultData>> RemoveTwoFaAsync(string password)
    {
        var result = await SendAuthenticatedJsonAsync<TwoFaToggleResultData>(
            HttpMethod.Post,
            "/api/account/2fa/remove",
            new
            {
                password
            },
            retryOnTransient: false);
        if (result.Ok)
        {
            _twoFaEnabled = false;
            SavePersistedSession();
            SessionChanged?.Invoke();
        }

        return result;
    }

    public Task<AccountApiResult<LoginKeysListData>> GetLoginKeysAsync()
        => SendAuthenticatedJsonAsync<LoginKeysListData>(HttpMethod.Get, "/api/account/login-keys");

    public Task<AccountApiResult<AccountChallengeInfo>> StartCreateLoginKeySendCodeAsync(string confirmEmail)
        => SendAuthenticatedJsonAsync<AccountChallengeInfo>(HttpMethod.Post, "/api/account/login-keys/send-code",
            new
            {
                confirm_email = confirmEmail.Trim()
            });

    public Task<AccountApiResult<LoginKeyCreateData>> CreateLoginKeyAsync(string code, string name)
        => SendAuthenticatedJsonAsync<LoginKeyCreateData>(HttpMethod.Post, "/api/account/login-keys/create", new
        {
            code = code.Trim(),
            name = name.Trim()
        }, retryOnTransient: false);

    public Task<AccountApiResult<object>> RenamePasskeyAsync(string id, string name)
        => SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/account/passkeys/rename", new
        {
            id = id.Trim(),
            name = name.Trim()
        }, retryOnTransient: false);

    public Task<AccountApiResult<object>> DeleteLoginKeyAsync(string id)
        => SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/account/login-keys/delete", new
        {
            id = id.Trim()
        }, retryOnTransient: false);
}
