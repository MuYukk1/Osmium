using System.Net;
using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Security.Cryptography;

namespace Osmium.Core.Services;

public sealed partial class AccountService : IDisposable
{
    public string FormatFriendlyError(int code, int statusCode = 0, TimeSpan? retryAfter = null)
    {
        string Tr(string key, string fallback)
        {
            if (Localizer != null)
            {
                string s = Localizer(key, []);
                if (!string.IsNullOrEmpty(s) && s != key) return s;
            }

            return fallback;
        }

        string TrFmt(string key, string fallbackFmt, params object[] args)
        {
            if (Localizer != null)
            {
                string s = Localizer(key, args);
                if (!string.IsNullOrEmpty(s) && s != key) return s;
            }

            return string.Format(System.Globalization.CultureInfo.CurrentUICulture, fallbackFmt, args);
        }

        string FormatWaitDuration(TimeSpan? wait)
        {
            if (!wait.HasValue) return string.Empty;
            long totalSec = (long)Math.Ceiling(wait.Value.TotalSeconds);
            if (totalSec <= 0) return string.Empty;
            long hours = totalSec / 3600;
            long mins = (totalSec % 3600) / 60;
            long secs = totalSec % 60;
            if (hours > 0 && mins > 0) return TrFmt("Acc_WaitHoursMinsFmt", "{0}h {1}m", hours, mins);
            if (hours > 0) return TrFmt("Acc_WaitHoursFmt", "{0}h", hours);
            if (mins > 0) return TrFmt("Acc_WaitMinsFmt", "{0}m", mins);
            return TrFmt("Acc_WaitSecsFmt", "{0}s", secs);
        }

        string waitText = FormatWaitDuration(retryAfter);

        string FormatProfileCooldown(string key, string formatKey)
        {
            string codeText = code.ToString(System.Globalization.CultureInfo.InvariantCulture);
            return string.IsNullOrEmpty(waitText)
                ? Tr(key, codeText)
                : TrFmt(formatKey, codeText, waitText);
        }

        return code switch
        {
            OsmiumErrorCode.AgreementsRequired => Tr("Acc_AgreementsChanged", string.Empty),
            OsmiumErrorCode.AccountLocked or OsmiumErrorCode.AccountAlreadyLocked
                => Tr("Acc_ErrLocked", "Account is currently locked"),
            OsmiumErrorCode.AccountNotLocked
                => Tr("Acc_StatusNormal", "Account is not locked"),
            OsmiumErrorCode.InvalidCredentials
                => Tr("Acc_ErrInvalidCredentials", "Incorrect email or password"),
            OsmiumErrorCode.EmailAlreadyRegistered
                => Tr("Acc_ErrEmailRegistered", "Email is already registered"),
            OsmiumErrorCode.RegistrationDailyLimit
                => Tr("Acc_ErrRegistrationDailyLimit", "Today's registration limit has been reached"),
            OsmiumErrorCode.EmailMismatch
                => Tr("Acc_ErrEmailMismatch", "Entered email does not match the bound email"),
            OsmiumErrorCode.InvalidEmail or OsmiumErrorCode.InvalidEmailHeader
                => Tr("Acc_ErrInvalidEmail", "Invalid email address"),
            OsmiumErrorCode.RecoveryEmailNotSet
                => Tr("Acc_ErrRecoveryEmailNotSet", "No recovery email is set for this account"),
            OsmiumErrorCode.RecoveryEmailAlreadyUsed
                => Tr("Acc_ErrRecoveryEmailUsed", "This email is already used by another account"),
            OsmiumErrorCode.RecoveryEmailSameAsPrimary
                => Tr("Acc_ErrRecoveryEmailSameAsPrimary", "Recovery email cannot be the same as the primary email"),
            OsmiumErrorCode.RecoverySessionExpired
                => Tr("Acc_ErrRecoverySessionExpired", "Recovery session has expired; please start over"),
            OsmiumErrorCode.EmailConfirmTooManyAttempts
                => Tr("Acc_ErrEmailConfirmAttempts",
                    "Too many incorrect email verification attempts; please try again later"),
            OsmiumErrorCode.InvalidPassword
                => Tr("Acc_ErrPasswordLength", "Password must be 8-128 characters"),
            OsmiumErrorCode.PasswordMatchesAccount
                => Tr("Acc_ErrPasswordMatchesAccount", "Password cannot match your username or email address"),
            OsmiumErrorCode.AccountNotFound
                => Tr("Acc_ErrAccountNotFound", "Account not found"),
            OsmiumErrorCode.OtpExpired
                => Tr("Acc_ErrOtpExpired", "Verification code has expired"),
            OsmiumErrorCode.OtpInvalid or OsmiumErrorCode.InvalidOtpFormat
                => Tr("Acc_ErrOtpInvalid", "Incorrect verification code"),
            OsmiumErrorCode.OtpTooManyAttempts
                => Tr("Acc_ErrOtpAttempts", "Too many verification code attempts"),
            OsmiumErrorCode.OtpCooldown
                => Tr("Acc_ErrOtpCooldown", "Verification code requested too frequently"),
            OsmiumErrorCode.QrExpired
                => Tr("Acc_ErrQrExpired", "QR code has expired; please refresh"),
            OsmiumErrorCode.QrNotFound or OsmiumErrorCode.QrInvalidSignature or OsmiumErrorCode.QrStateInvalid
                => Tr("Acc_ErrQrInvalid", "QR login session is invalid; please refresh"),
            OsmiumErrorCode.QrConfirmCooldown
                => Tr("Acc_ErrQrCooldown", "Please wait a moment before confirming"),
            OsmiumErrorCode.QrCancelled
                => Tr("Acc_ErrQrCancelled", "QR login was cancelled"),
            OsmiumErrorCode.ChallengeExpired
                or OsmiumErrorCode.ChallengeNotFound
                or OsmiumErrorCode.CsrfInvalid
                or OsmiumErrorCode.CaptchaFailed
                or OsmiumErrorCode.CaptchaUpstreamError
                or OsmiumErrorCode.TicketExpired
                => Tr("Acc_ErrCaptchaFailed", "Security verification failed or expired"),
            OsmiumErrorCode.GeetestNotConfigured
                => Tr("Acc_ErrGeetestNotConfigured",
                    "Security verification is temporarily unavailable; please try again later"),
            OsmiumErrorCode.SmtpNotConfigured
                => Tr("Acc_ErrSmtpNotConfigured",
                    "Email verification service is temporarily unavailable; please try again later"),
            OsmiumErrorCode.SmtpSendFailed or OsmiumErrorCode.SmtpTimeout
                => Tr("Acc_ErrSmtpSendFailed", "Failed to send verification email; please try again later"),
            OsmiumErrorCode.SmtpRecipientRejected
                => Tr("Acc_ErrSmtpRejected", string.Empty),
            OsmiumErrorCode.DeviceLimitExceeded
                => Tr("Acc_ErrDeviceLimit",
                    "Maximum of 1000 logged-in devices reached; please remove an unused device first"),
            OsmiumErrorCode.InvalidAvatar or OsmiumErrorCode.PayloadTooLarge
                => Tr("Acc_ErrInvalidAvatar", "Invalid avatar image or file size too large"),
            OsmiumErrorCode.InvalidUsername
                => Tr("Acc_ErrInvalidUsername", "Please enter a valid username"),
            OsmiumErrorCode.AccountAuthRequired
                => Tr("Acc_ErrAuthRequired", "Please sign in first"),
            OsmiumErrorCode.Forbidden
                => Tr("Acc_ErrAuthRequired", "Please sign in first"),
            OsmiumErrorCode.AccountProfileIncomplete
                => Tr("Acc_ErrProfileIncomplete", "Please link an email address and set a login password first"),
            OsmiumErrorCode.AccountEmailRequired
                => Tr("Acc_ErrEmailRequired", "Please link an email address first"),
            OsmiumErrorCode.PasswordAlreadySet
                => Tr("Acc_ErrPasswordAlreadySet", "A login password is already set for this account"),
            OsmiumErrorCode.OAuthAlreadyBound
                => Tr("Acc_ErrOAuthAlreadyBound", "This account is already linked to another Osmium account"),
            OsmiumErrorCode.OAuthProviderAlreadyBound
                => Tr("Acc_ErrOAuthProviderAlreadyBound", "This sign-in method is already linked to your account"),
            OsmiumErrorCode.OAuthProviderInvalid
                => Tr("Acc_ErrOAuthInvalidProvider", "Unsupported sign-in method"),
            OsmiumErrorCode.OAuthExpired
                => Tr("Acc_ErrOAuthExpired", "Authorization timed out; please try again"),
            OsmiumErrorCode.OAuthFailed
                => Tr("Acc_ErrOAuthFailed", "Sign-in was not completed; please try again"),
            OsmiumErrorCode.OAuthNotConfigured
                => Tr("Acc_ErrOAuthNotConfigured",
                    "This sign-in method is currently unavailable; please try again later or sign in with email"),
            OsmiumErrorCode.TwoFaInvalid
                => Tr("Acc_ErrTwoFaInvalid", "Incorrect 2FA verification code"),
            OsmiumErrorCode.TwoFaExpired
                => Tr("Acc_ErrTwoFaExpired", "2FA session has expired; please sign in again"),
            OsmiumErrorCode.TwoFaAlreadyEnabled
                => Tr("Acc_ErrTwoFaAlreadyEnabled", "Two-factor authentication is already enabled"),
            OsmiumErrorCode.TwoFaNotEnabled
                => Tr("Acc_ErrTwoFaNotEnabled", "Two-factor authentication is not enabled"),
            OsmiumErrorCode.LoginKeyInvalid
                => Tr("Acc_ErrLoginKeyInvalid", "Invalid or revoked login key"),
            OsmiumErrorCode.LoginKeyLimitExceeded
                => Tr("Acc_ErrLoginKeyLimit", "Maximum number of login keys reached"),
            OsmiumErrorCode.VersionUnsupported
                => Tr("Acc_ErrVersionUnsupported", "This client version is no longer supported; please update Osmium"),
            OsmiumErrorCode.DeviceIdConflict
                => Tr("Acc_ErrDeviceIdConflict", "Device ID conflict detected; please try again"),
            OsmiumErrorCode.RateLimited or OsmiumErrorCode.UserDailyOpsExceeded or OsmiumErrorCode.ConcurrentOperation
                => Tr("Acc_ErrRateLimited", "Too many requests; please try again shortly"),
            OsmiumErrorCode.DeviceOffline
                => Tr("Power_ErrDeviceOffline", "Target computer is currently offline"),
            OsmiumErrorCode.SelfConnect
                => Tr("Power_ErrSelfTarget", "Cannot execute remote power command on the current device"),
            OsmiumErrorCode.PowerDisabled
                => Tr("Power_ErrDisabled", "Remote power control is not enabled in the target computer's settings"),
            OsmiumErrorCode.PowerUnsupported
                => Tr("Power_ErrUnsupported",
                    "Target device does not support this power operation or has no recorded NIC MAC address"),
            OsmiumErrorCode.PowerCooldown
                => Tr("Power_ErrCooldown", "Power command sent too frequently; please wait a few seconds"),
            OsmiumErrorCode.UsernameChangeCooldown
                => FormatProfileCooldown("Acc_ErrUsernameCooldown", "Acc_ErrUsernameCooldownFmt"),
            OsmiumErrorCode.AvatarChangeCooldown
                => FormatProfileCooldown("Acc_ErrAvatarCooldown", "Acc_ErrAvatarCooldownFmt"),
            OsmiumErrorCode.EmailChangeCooldown
                => string.IsNullOrEmpty(waitText)
                    ? Tr("Acc_ErrEmailCooldown",
                        "Email can only be changed once every 24 hours; please try again later")
                    : TrFmt("Acc_ErrEmailCooldownFmt",
                        "Email can only be changed once every 24 hours; please try again in {0}", waitText),
            OsmiumErrorCode.RecoveryEmailChangeCooldown
                => string.IsNullOrEmpty(waitText)
                    ? Tr("Acc_ErrRecoveryEmailCooldown",
                        "Recovery email can only be changed once every 24 hours; please try again later")
                    : TrFmt("Acc_ErrRecoveryEmailCooldownFmt",
                        "Recovery email can only be changed once every 24 hours; please try again in {0}", waitText),
            OsmiumErrorCode.PasswordResetCooldown
                => string.IsNullOrEmpty(waitText)
                    ? Tr("Acc_ErrPasswordResetCooldown",
                        "Password can only be reset once every 24 hours; please try again later")
                    : TrFmt("Acc_ErrPasswordResetCooldownFmt",
                        "Password can only be reset once every 24 hours; please try again in {0}", waitText),
            OsmiumErrorCode.ServiceQuotaExceeded or OsmiumErrorCode.ServerMisconfigured or OsmiumErrorCode.InternalError
                => Tr("Acc_ErrServiceBusy", "Service is temporarily unavailable; please try again later"),
            OsmiumErrorCode.NetworkError
                => Tr("Acc_ErrNetwork", "Network connection failed; please check your connection"),
            _ when statusCode == 423 => Tr("Acc_ErrLocked", "Account is currently locked"),
            _ when statusCode == 429 => Tr("Acc_ErrRateLimited", "Too many requests; please try again shortly"),
            _ => code > 0
                ? $"{Tr("Acc_ErrGeneric", "Request failed; please try again")} - {code}"
                : Tr("Acc_ErrGeneric", "Request failed; please try again")
        };
    }

    private sealed class RawHttpResponse
    {
        public int StatusCode
        {
            get;
            init;
        }

        public string Body
        {
            get;
            init;
        } = string.Empty;

        public TimeSpan? RetryAfter
        {
            get;
            init;
        }

        public bool IsNetworkError
        {
            get;
            init;
        }
    }

    private async Task<AccountApiResult<T>> SendAnonymousJsonAsync<T>(
        HttpMethod method,
        string path,
        object? payload = null,
        bool? retryOnTransient = null)
    {
        string? jsonPayload = payload == null ? null : JsonSerializer.Serialize(payload);
        bool shouldRetry = retryOnTransient ?? (method == HttpMethod.Get);
        bool protectedRequest = method == HttpMethod.Post && RequiresAgreements(path);
        var accepted = protectedRequest ? Volatile.Read(ref _consent) : null;
        if (protectedRequest && accepted?.Origin != GetServiceBaseUri())
            return new AccountApiResult<T> { Ok = false, HttpStatusCode = 428, Code = OsmiumErrorCode.AgreementsRequired };

        var raw = await SendWithTransientRetryAsync(() =>
        {
            var request = CreateJsonRequest(method, path, jsonPayload);
            if (accepted != null)
            {
                if (request.RequestUri != new Uri(accepted.Origin, path) || !ReferenceEquals(accepted, Volatile.Read(ref _consent)))
                {
                    request.Dispose();
                    throw new HttpRequestException();
                }
                request.Headers.Add("X-Osmium-Terms", accepted.Terms);
                request.Headers.Add("X-Osmium-Privacy", accepted.Privacy);
            }
            return request;
        }, shouldRetry);
        if (raw.StatusCode == 428 && accepted != null &&
            ReferenceEquals(Interlocked.CompareExchange(ref _consent, null, accepted), accepted))
            AgreementsChanged?.Invoke();

        return raw.IsNetworkError
            ? NetworkErrorResult<T>()
            : ParseEnvelope<T>(raw.StatusCode, raw.Body, raw.RetryAfter);
    }

    private async Task<AccountApiResult<T>> SendAuthenticatedJsonAsync<T>(
        HttpMethod method,
        string path,
        object? payload = null,
        bool? retryOnTransient = null)
    {
        string? jsonPayload = payload == null ? null : JsonSerializer.Serialize(payload);
        bool shouldRetry = retryOnTransient ?? (method == HttpMethod.Get);
        var destination = ResolveServiceUri(path);

        long generation = LoginGeneration;
        if (!await EnsureAuthenticatedAsync())
        {
            return UnauthorizedResult<T>();
        }

        bool rotatedToken = false;
        bool solvedCaptcha = false;
        for (int attempt = 0; attempt < 3; attempt++)
        {
            string usedLtoken;
            lock (_sessionLock)
            {
                if (generation != _loginGeneration) return UnauthorizedResult<T>();
                usedLtoken = _ltoken;
            }
            var raw = await SendWithTransientRetryAsync(() =>
            {
                var req = new HttpRequestMessage(method, destination);
                if (jsonPayload != null) req.Content = new StringContent(jsonPayload, Encoding.UTF8, "application/json");
                req.Headers.Add("X-LToken", usedLtoken);
                return req;
            }, shouldRetry);

            if (raw.IsNetworkError)
            {
                return NetworkErrorResult<T>();
            }

            if (generation != LoginGeneration) return UnauthorizedResult<T>();
            if (raw.StatusCode == 403 && !rotatedToken && IsLoggedIn)
            {
                rotatedToken = true;
                var rotate = await RotateLtokenInternalAsync(usedLtoken);
                if (rotate.Ok) continue;
            }

            var result = ParseEnvelope<T>(raw.StatusCode, raw.Body, raw.RetryAfter);
            if (method == HttpMethod.Get && !solvedCaptcha && result.RequiresCaptcha &&
                SolveReadCaptchaAsync is { } solve && await solve(result.Challenge!))
            {
                solvedCaptcha = true;
                continue;
            }
            return generation == LoginGeneration ? result : UnauthorizedResult<T>();
        }

        return UnauthorizedResult<T>();
    }

    private HttpRequestMessage CreateJsonRequest(HttpMethod method, string path, string? jsonPayload)
    {
        var req = new HttpRequestMessage(method, ResolveServiceUri(path));
        if (jsonPayload != null)
        {
            req.Content = new StringContent(jsonPayload, Encoding.UTF8, "application/json");
        }

        return req;
    }

    private async Task<RawHttpResponse> SendWithTransientRetryAsync(
        Func<HttpRequestMessage> requestFactory,
        bool retryOnTransientFailure,
        CancellationToken cancellationToken = default)
    {
        int maxRetries = retryOnTransientFailure ? TransientRetryDelays.Length : 0;
        for (int attempt = 0; attempt <= maxRetries; attempt++)
        {
            try
            {
                using var req = requestFactory();
                long mailGeneration = LoginGeneration;
                using var resp = await _httpClient.SendAsync(req, cancellationToken);
                string body = await resp.Content.ReadAsStringAsync(cancellationToken);
                if (resp.IsSuccessStatusCode && !cancellationToken.IsCancellationRequested)
                    ObserveMailResponse(req.RequestUri, body, mailGeneration);

                bool isStructuredJson = !string.IsNullOrWhiteSpace(body) && body.TrimStart().StartsWith('{');
                if (attempt < maxRetries &&
                    !isStructuredJson &&
                    resp.StatusCode is HttpStatusCode.BadGateway or HttpStatusCode.ServiceUnavailable
                        or HttpStatusCode.GatewayTimeout)
                {
                    await Task.Delay(TransientRetryDelays[attempt], cancellationToken);
                    continue;
                }

                return new RawHttpResponse
                {
                    StatusCode = (int)resp.StatusCode,
                    Body = body,
                    RetryAfter = GetRetryAfter(resp.Headers)
                };
            }
            catch (HttpRequestException) when (attempt < maxRetries)
            {
                await Task.Delay(TransientRetryDelays[attempt], cancellationToken);
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                throw;
            }
            catch
            {
                return new RawHttpResponse
                {
                    IsNetworkError = true
                };
            }
        }

        return new RawHttpResponse
        {
            IsNetworkError = true
        };
    }

    private static TimeSpan? GetRetryAfter(HttpResponseHeaders headers)
        => headers.RetryAfter?.Delta ?? (headers.RetryAfter?.Date - DateTimeOffset.UtcNow);

    private static AccountApiResult<T> NetworkErrorResult<T>() => new()
    {
        Ok = false,
        HttpStatusCode = 0,
        Code = OsmiumErrorCode.NetworkError
    };

    private static AccountApiResult<T> UnauthorizedResult<T>() => new()
    {
        Ok = false,
        HttpStatusCode = 403,
        Code = OsmiumErrorCode.Forbidden
    };

    private static AccountApiResult<T> ParseEnvelope<T>(int statusCode, string rawBody, TimeSpan? retryAfter = null)
    {
        if (statusCode == (int)HttpStatusCode.UpgradeRequired)
        {
            return new AccountApiResult<T>
            {
                Ok = false,
                HttpStatusCode = statusCode,
                RetryAfter = retryAfter,
                Code = OsmiumErrorCode.VersionUnsupported
            };
        }

        if (string.IsNullOrWhiteSpace(rawBody) || !rawBody.TrimStart().StartsWith('{'))
        {
            return new AccountApiResult<T>
            {
                Ok = false,
                HttpStatusCode = statusCode,
                RetryAfter = retryAfter,
                Code = statusCode >= 500 ? OsmiumErrorCode.UpstreamError : OsmiumErrorCode.InvalidResponse
            };
        }

        try
        {
            var env = JsonSerializer.Deserialize<AccountApiEnvelope>(rawBody, JsonOptions);
            if (env == null)
            {
                return new AccountApiResult<T>
                {
                    Ok = false,
                    HttpStatusCode = statusCode,
                    RetryAfter = retryAfter,
                    Code = OsmiumErrorCode.InvalidResponse
                };
            }

            T? data = default;
            AccountChallengeInfo? challenge = null;
            TwoFaRequiredData? twoFaChallenge = null;

            if (env.Data.HasValue && env.Data.Value.ValueKind == JsonValueKind.Object)
            {
                if (!retryAfter.HasValue &&
                    env.Data.Value.TryGetProperty("retry_after", out var retryElem) &&
                    retryElem.ValueKind == JsonValueKind.Number &&
                    retryElem.TryGetInt64(out long retrySec) &&
                    retrySec > 0)
                {
                    retryAfter = TimeSpan.FromSeconds(retrySec);
                }

                if (statusCode == 202 && env.Code == OsmiumErrorCode.CaptchaRequired)
                {
                    challenge = env.Data.Value.Deserialize<AccountChallengeInfo>(JsonOptions);
                    if (typeof(T) == typeof(AccountChallengeInfo))
                    {
                        data = (T?)(object?)challenge;
                    }
                }
                else if (env.Code == OsmiumErrorCode.TwoFaRequired)
                {
                    twoFaChallenge = env.Data.Value.Deserialize<TwoFaRequiredData>(JsonOptions);
                    if (typeof(T) == typeof(TwoFaRequiredData))
                    {
                        data = (T?)(object?)twoFaChallenge;
                    }
                }
                else if (env.Ok && env.Code != OsmiumErrorCode.ChallengePending)
                {
                    data = env.Data.Value.Deserialize<T>(JsonOptions);
                }
            }

            return new AccountApiResult<T>
            {
                Ok = env.Ok,
                HttpStatusCode = statusCode,
                RetryAfter = retryAfter,
                Code = env.Code,
                Data = data,
                Challenge = challenge,
                TwoFaChallenge = twoFaChallenge
            };
        }
        catch
        {
            return new AccountApiResult<T>
            {
                Ok = false,
                HttpStatusCode = statusCode,
                RetryAfter = retryAfter,
                Code = OsmiumErrorCode.ParseError
            };
        }
    }

    private bool IsStokenExpiredLocally()
        => _stokenExpiresAtUnix > 0 && DateTimeOffset.UtcNow.ToUnixTimeSeconds() >= _stokenExpiresAtUnix - 30;

    private bool IsLtokenExpiredLocally()
        => _ltokenExpiresAtUnix > 0 && DateTimeOffset.UtcNow.ToUnixTimeSeconds() >= _ltokenExpiresAtUnix - 30;

    private void ClearSessionState(bool clearEmail, long generation)
    {
        lock (_sessionLock)
        {
            if (generation != _loginGeneration) return;
            _loginGeneration++;
            ResetLoginState(clearEmail);
        }

        SessionChanged?.Invoke();
        SameAccountDevicesChanged?.Invoke([]);
    }

    private void ResetLoginState(bool clearEmail, bool save = true)
    {
        _userId = string.Empty;
        if (clearEmail)
        {
            _email = string.Empty;
            _recoveryEmail = string.Empty;
            _username = string.Empty;
            _avatarData = null;
            AvatarReview = null;
        }

        _stoken = string.Empty;
        _stokenExpiresAtUnix = 0;
        _ltoken = string.Empty;
        _ltokenExpiresAtUnix = 0;
        _boundDeviceId = string.Empty;
        _accountStatus = "unknown";
        _isLocked = false;
        _lockedAt = null;
        _hasEmail = true;
        _hasRecoveryEmail = false;
        _hasPassword = true;
        _twoFaEnabled = false;

        _sameAccountDevices = [];
        if (save) SavePersistedSession();
    }

    private void LoadPersistedSession()
    {
        try
        {
            if (!File.Exists(_sessionFilePath)) return;
            byte[] cipher = File.ReadAllBytes(_sessionFilePath);
            if (cipher.Length == 0) return;

            byte[]? plain = _settings.IsServiceHostMode
                ? UnprotectBytes(cipher, ServiceEntropyBytes)
                : UnprotectBytes(cipher, EntropyBytes);
            if (plain == null || plain.Length == 0) return;

            string json;
            try
            {
                json = Encoding.UTF8.GetString(plain);
            }
            finally
            {
                CryptographicOperations.ZeroMemory(plain);
            }

            var session = JsonSerializer.Deserialize<AccountPersistedSession>(json, JsonOptions);
            if (session == null) return;
            if (!_settings.IsServiceHostMode) _savedAccounts = session.SavedAccounts ?? [];
            if (!string.IsNullOrEmpty(session.ServiceUrl) && session.ServiceUrl != GetServiceBaseUri().AbsoluteUri)
                return;
            _boundDeviceId = session.DeviceId ?? string.Empty;
            _userId = session.UserId ?? string.Empty;
            _hasEmail = session.HasEmail ?? true;
            _hasRecoveryEmail = session.HasRecoveryEmail ?? false;
            _hasPassword = session.HasPassword ?? true;
            _twoFaEnabled = session.TwoFaEnabled ?? false;
            _email = _hasEmail ? (session.Email ?? string.Empty) : string.Empty;
            _recoveryEmail = _hasRecoveryEmail ? (session.RecoveryEmail ?? string.Empty) : string.Empty;
            _username = session.Username ?? string.Empty;
            _avatarData = session.AvatarData;
            _stoken = session.Stoken ?? string.Empty;
            _stokenExpiresAtUnix = session.StokenExpiresAtUnix;

            if (IsStokenExpiredLocally())
            {
                _stoken = string.Empty;
                _stokenExpiresAtUnix = 0;
            }
        }
        catch (Exception ex)
        {
            _log.Warn($"Failed to load persisted account session: {ex.Message}");
        }
    }

    private AccountPersistedSession AccountSnapshot() => new()
    {
        ServiceUrl = GetServiceBaseUri().AbsoluteUri,
        DeviceId = _boundDeviceId,
        UserId = _userId,
        Email = _email,
        RecoveryEmail = _recoveryEmail,
        HasRecoveryEmail = _hasRecoveryEmail,
        Username = _username,
        AvatarData = _avatarData,
        Stoken = _stoken,
        StokenExpiresAtUnix = _stokenExpiresAtUnix,
        HasEmail = _hasEmail,
        HasPassword = _hasPassword,
        TwoFaEnabled = _twoFaEnabled
    };

    private static byte[] ProtectSession(AccountPersistedSession session, bool service)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(session);
        try
        {
            return ProtectBytes(bytes, service ? ServiceEntropyBytes : EntropyBytes, localMachineScope: service)
                ?? throw new CryptographicException();
        }
        finally
        {
            CryptographicOperations.ZeroMemory(bytes);
        }
    }

    private void PersistAccounts(AccountPersistedSession active, List<SavedAccountLogin> saved)
    {
        bool service = _settings.IsServiceHostMode;
        bool remember = !service && saved.Count != 0;
        if (!remember && string.IsNullOrWhiteSpace(active.Email) && string.IsNullOrWhiteSpace(active.Stoken))
        {
            if (File.Exists(_sessionFilePath)) File.Delete(_sessionFilePath);
        }
        else
        {
            Directory.CreateDirectory(_settings.DataDirectory);
            active.SavedAccounts = remember ? saved : null;
            byte[] cipher = ProtectSession(active, service);
            active.SavedAccounts = null;
            string pending = _sessionFilePath + "." + Guid.NewGuid().ToString("N");
            try
            {
                using (var stream = new FileStream(pending, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    stream.Write(cipher);
                    stream.Flush(true);
                }
                File.Move(pending, _sessionFilePath, overwrite: true);
            }
            finally
            {
                if (File.Exists(pending)) File.Delete(pending);
            }
        }
        if (service) return;
        try
        {
            if (string.IsNullOrWhiteSpace(active.Stoken))
            {
                ServiceAutoStartHelper.RemoveServiceSessionFile();
            }
            else if (ServiceAutoStartHelper.IsServiceAutoStartEnabled())
            {
                ServiceAutoStartHelper.WriteServiceSessionBytes(ProtectSession(active, service: true));
            }
        }
        catch (Exception ex)
        {
            _log.Warn($"Cannot refresh service account: {ex.GetType().Name}");
            try { ServiceAutoStartHelper.RemoveServiceSessionFile(); }
            catch (Exception cleanup) { _log.Warn($"Cannot clear service account: {cleanup.GetType().Name}"); }
        }
    }

    private void SavePersistedSession()
    {
        try
        {
            lock (_sessionLock)
            {
                PersistAccounts(AccountSnapshot(), _savedAccounts);
            }
        }
        catch (Exception ex)
        {
            _log.Warn($"Failed to save persisted account session: {ex.GetType().Name}");
        }
    }

    public void StageServiceSessionForElevation()
    {
        if (_settings.IsServiceHostMode) return;
        string stagedPath = Path.Combine(_settings.DataDirectory, ServiceAutoStartHelper.ServiceSessionFileName);
        if (string.IsNullOrWhiteSpace(_stoken))
        {
            try
            {
                if (File.Exists(stagedPath)) File.Delete(stagedPath);
            }
            catch
            {
            }

            return;
        }

        var session = AccountSnapshot();

        byte[] plain = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(session));
        try
        {
            byte[]? svcCipher = ProtectBytes(plain, ServiceEntropyBytes, localMachineScope: true);
            if (svcCipher != null)
            {
                Directory.CreateDirectory(_settings.DataDirectory);
                File.WriteAllBytes(stagedPath, svcCipher);
            }
        }
        finally
        {
            CryptographicOperations.ZeroMemory(plain);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public int Size;
        public IntPtr Data;
    }

    private const uint CryptProtectUiForbidden = 0x01;
    private const uint CryptProtectLocalMachine = 0x04;
    private static readonly byte[] EntropyBytes = Encoding.UTF8.GetBytes("Osmium.Account.Session.v1");
    private static readonly byte[] ServiceEntropyBytes = Encoding.UTF8.GetBytes("Osmium.Account.ServiceSession.v1");

    private static unsafe bool CryptProtectData(
        in DataBlob dataIn,
        string? dataDescr,
        in DataBlob optionalEntropy,
        IntPtr reserved,
        IntPtr promptStruct,
        uint flags,
        out DataBlob dataOut)
    {
        dataOut = default;
        fixed (DataBlob* pDataIn = &dataIn)
        fixed (char* pDataDescr = dataDescr)
        fixed (DataBlob* pOptionalEntropy = &optionalEntropy)
        fixed (DataBlob* pDataOut = &dataOut)
        {
            return PInvoke.CryptProtectData(
                (CRYPT_INTEGER_BLOB*)pDataIn, new PCWSTR(pDataDescr), (CRYPT_INTEGER_BLOB*)pOptionalEntropy,
                (void*)reserved, (CRYPTPROTECT_PROMPTSTRUCT*)promptStruct, flags, (CRYPT_INTEGER_BLOB*)pDataOut);
        }
    }

    private static unsafe bool CryptUnprotectData(
        in DataBlob dataIn,
        IntPtr dataDescr,
        in DataBlob optionalEntropy,
        IntPtr reserved,
        IntPtr promptStruct,
        uint flags,
        out DataBlob dataOut)
    {
        dataOut = default;
        fixed (DataBlob* pDataIn = &dataIn)
        fixed (DataBlob* pOptionalEntropy = &optionalEntropy)
        fixed (DataBlob* pDataOut = &dataOut)
        {
            return PInvoke.CryptUnprotectData(
                (CRYPT_INTEGER_BLOB*)pDataIn, (PWSTR*)dataDescr, (CRYPT_INTEGER_BLOB*)pOptionalEntropy,
                (void*)reserved, (CRYPTPROTECT_PROMPTSTRUCT*)promptStruct, flags, (CRYPT_INTEGER_BLOB*)pDataOut);
        }
    }

    private static IntPtr LocalFree(IntPtr hMem) => (IntPtr)PInvoke.LocalFree((HLOCAL)hMem);

    private static unsafe byte[]? ProtectBytes(byte[] plain, byte[] entropy, bool localMachineScope)
    {
        if (plain.Length == 0) return [];
        uint flags = CryptProtectUiForbidden | (localMachineScope ? CryptProtectLocalMachine : 0u);
        fixed (byte* pPlain = plain)
        fixed (byte* pEntropy = entropy)
        {
            var blobIn = new DataBlob { Size = plain.Length, Data = (IntPtr)pPlain };
            var blobEnt = new DataBlob { Size = entropy.Length, Data = (IntPtr)pEntropy };
            if (!CryptProtectData(in blobIn, "OsmiumAccountSession", in blobEnt, IntPtr.Zero, IntPtr.Zero,
                    flags, out var blobOut))
            {
                return null;
            }

            try
            {
                byte[] res = new byte[blobOut.Size];
                Marshal.Copy(blobOut.Data, res, 0, blobOut.Size);
                return res;
            }
            finally
            {
                if (blobOut.Data != IntPtr.Zero) LocalFree(blobOut.Data);
            }
        }
    }

    private static unsafe byte[]? UnprotectBytes(byte[] cipher, byte[] entropy)
    {
        if (cipher.Length == 0) return [];
        fixed (byte* pCipher = cipher)
        fixed (byte* pEntropy = entropy)
        {
            var blobIn = new DataBlob { Size = cipher.Length, Data = (IntPtr)pCipher };
            var blobEnt = new DataBlob { Size = entropy.Length, Data = (IntPtr)pEntropy };
            if (!CryptUnprotectData(in blobIn, IntPtr.Zero, in blobEnt, IntPtr.Zero, IntPtr.Zero,
                    CryptProtectUiForbidden, out var blobOut))
            {
                return null;
            }

            try
            {
                byte[] res = new byte[blobOut.Size];
                Marshal.Copy(blobOut.Data, res, 0, blobOut.Size);
                return res;
            }
            finally
            {
                if (blobOut.Data != IntPtr.Zero) LocalFree(blobOut.Data);
            }
        }
    }

    public void Dispose()
    {
        Interlocked.Increment(ref _mailAttempt);
        _httpClient.Dispose();
        _authLock.Dispose();
    }
}
