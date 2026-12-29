using System.Text.Json;
using System.Text.Json.Serialization;
using Osmium.Core.Models;

namespace Osmium.Core.Services;

public sealed class DeviceKeyChallenge
{
    [JsonPropertyName("challenge_id")] public string ChallengeId { get; init; } = "";
    [JsonPropertyName("challenge")] public string Challenge { get; init; } = "";
    [JsonPropertyName("user_handle")] public string UserHandle { get; init; } = "";
    [JsonPropertyName("user_name")] public string UserName { get; init; } = "";
    [JsonPropertyName("rp_id")] public string RpId { get; init; } = "";
    [JsonPropertyName("origin")] public string Origin { get; init; } = "";
    [JsonPropertyName("exclude")] public string[] Exclude { get; init; } = [];
}

public sealed class DeviceKeyProof
{
    [JsonPropertyName("challenge_id")] public required string ChallengeId { get; init; }
    [JsonPropertyName("credential_id")] public required string CredentialId { get; init; }
    [JsonPropertyName("authenticator_data")] public required string AuthenticatorData { get; init; }
    [JsonPropertyName("client_data")] public required string ClientData { get; init; }

    [JsonPropertyName("user_handle"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? UserHandle { get; init; }

    [JsonPropertyName("signature"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? Signature { get; init; }
}

public sealed class PhoneApproval
{
    [JsonPropertyName("available")] public bool Available { get; init; }
    [JsonPropertyName("request_id")] public string RequestId { get; init; } = "";
    [JsonPropertyName("code")] public string Code { get; init; } = "";
    [JsonPropertyName("expires_in")] public int ExpiresIn { get; init; }
    [JsonPropertyName("state")] public string State { get; init; } = "";
}

public sealed partial class AccountService
{
    public bool CanUseDeviceKeys => GetServiceBaseUri() == new Uri(OsmiumSettings.FixedSignalingServerUrl);

    public Task<AccountApiResult<DeviceKeyChallenge>> PrepareDeviceKeyAsync() =>
        SendAnonymousJsonAsync<DeviceKeyChallenge>(HttpMethod.Post, "/api/auth/login/passkey/options", new
        {
            kind = "webauthn",
            device_id = _settings.Identity.DeviceId,
            device_name = _settings.Identity.DeviceName,
            os_version = Environment.OSVersion.VersionString,
            device_secret = _settings.Identity.DeviceSecret
        }, retryOnTransient: false);

    public Task<AccountApiResult<AccountLoginSessionData>> VerifyDeviceKeyAsync(DeviceKeyProof proof) =>
        SendAnonymousJsonAsync<AccountLoginSessionData>(HttpMethod.Post, "/api/auth/login/passkey/verify", proof,
            retryOnTransient: false);

    public Task<AccountApiResult<DeviceKeyChallenge>> PrepareDeviceKeyRegistrationAsync(string name, string password, string? code) =>
        SendAuthenticatedJsonAsync<DeviceKeyChallenge>(HttpMethod.Post, "/api/account/passkeys/options",
            new { name, password, code, kind = "webauthn" }, retryOnTransient: false);

    public Task<AccountApiResult<object>> RegisterDeviceKeyAsync(DeviceKeyProof proof) =>
        SendAuthenticatedJsonAsync<object>(HttpMethod.Post, "/api/account/passkeys/register", proof,
            retryOnTransient: false);

    private object PhoneRequestBody(string token, string? requestId = null) => new
    {
        two_fa_token = token,
        request_id = requestId,
        device_id = _settings.Identity.DeviceId,
        device_secret = _settings.Identity.DeviceSecret
    };

    public Task<AccountApiResult<PhoneApproval>> GetPhoneOptionAsync(string token) =>
        SendAnonymousJsonAsync<PhoneApproval>(HttpMethod.Post, "/api/auth/login/2fa/phone/options", PhoneRequestBody(token));

    public Task<AccountApiResult<PhoneApproval>> RequestPhoneApprovalAsync(string token) =>
        SendAnonymousJsonAsync<PhoneApproval>(HttpMethod.Post, "/api/auth/login/2fa/phone/request", PhoneRequestBody(token));

    public Task<AccountApiResult<PhoneApproval>> CancelPhoneApprovalAsync(string token, string requestId) =>
        SendAnonymousJsonAsync<PhoneApproval>(HttpMethod.Post, "/api/auth/login/2fa/phone/cancel", PhoneRequestBody(token, requestId));

    public async Task<(string State, AccountLoginSessionData? Session)> PollPhoneApprovalAsync(string token, string requestId)
    {
        var result = await SendAnonymousJsonAsync<JsonElement>(HttpMethod.Post, "/api/auth/login/2fa/phone/status",
            PhoneRequestBody(token, requestId), retryOnTransient: false);
        if (!result.Ok || result.Data.ValueKind != JsonValueKind.Object)
            return (result.HttpStatusCode is 403 or 410 ? "expired" : "unavailable", null);
        if (result.Data.TryGetProperty("state", out var state)) return (state.GetString() ?? "expired", null);
        var session = result.Data.Deserialize<AccountLoginSessionData>(JsonOptions);
        if (session is null || string.IsNullOrEmpty(session.Stoken) || string.IsNullOrEmpty(session.UserId))
            return ("expired", null);
        return ("approved", session);
    }
}
