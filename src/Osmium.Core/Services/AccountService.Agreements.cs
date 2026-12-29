using System.Net.Http;
using Osmium.Core.Models;

namespace Osmium.Core.Services;

public sealed record AgreementDocument(string Id, string Hash);

public sealed record AgreementManifest(string Terms, string Privacy, AgreementDocument[] Documents)
{
    public bool IsValid()
    {
        if (Documents is not { Length: 4 } || Documents.Any(d => d is null || d.Hash is not { Length: 64 }
            || !d.Hash.All(char.IsAsciiHexDigit))) return false;

        return Documents.Any(d => d.Id == "terms" && d.Hash == Terms)
            && Documents.Any(d => d.Id == "privacy" && d.Hash == Privacy)
            && Documents.Any(d => d.Id == "cross-border")
            && Documents.Any(d => d.Id == "recipients");
    }
}

public sealed partial class AccountService
{
    private sealed record Consent(Uri Origin, string Terms, string Privacy);
    private Consent? _consent;
    public event Action? AgreementsChanged;

    public bool HasAgreementConsent => Volatile.Read(ref _consent)?.Origin == GetServiceBaseUri();

    public async Task<AgreementManifest?> GetAgreementsAsync()
    {
        var result = await SendAnonymousJsonAsync<AgreementManifest>(HttpMethod.Get, "/api/legal");
        return result.Ok && result.Data is { } manifest && manifest.IsValid() ? manifest : null;
    }

    public void SetAgreementConsent(Uri origin, AgreementManifest? manifest)
    {
        Volatile.Write(ref _consent, manifest?.IsValid() == true && origin == GetServiceBaseUri()
            ? new Consent(origin, manifest.Terms, manifest.Privacy)
            : null);
    }

    private static bool RequiresAgreements(string path) => path is
        "/api/auth/login" or "/api/auth/login/key" or "/api/auth/login/2fa/verify" or
        "/api/auth/login/2fa/email/send-code" or
        "/api/auth/login/passkey/options" or "/api/auth/login/passkey/verify" or
        "/api/auth/login/2fa/phone/options" or "/api/auth/login/2fa/phone/request" or
        "/api/auth/login/2fa/phone/status" or "/api/auth/login/2fa/phone/cancel" or
        "/api/auth/recovery-login/send-code" or "/api/auth/recovery-login/confirm" or
        "/api/auth/qr/create" or "/api/auth/oauth/start" or
        "/api/auth/register/send-code" or "/api/auth/register/confirm";
}
