using System.Net.Http.Json;
using System.Text.Json;
using Osmium.Core.Models;

namespace Osmium.App.Services;

internal sealed record InstallerSignature(string KeyId, string PublicKey, string Payload, string Signature);

internal sealed record UpdateRelease(string Version, string? Notes, Dictionary<string, string>? Downloads,
    bool ChunkUpdates = false, InstallerSignature? InstallerOffer = null)
{
    public Uri? GetDownloadUri(string kind)
    {
        return Downloads != null &&
               Downloads.TryGetValue(kind, out var link) &&
               Uri.TryCreate(link, UriKind.Absolute, out var uri) &&
               uri.Scheme == Uri.UriSchemeHttps &&
               uri.Host.Length > 0 && uri.UserInfo.Length == 0
            ? uri
            : null;
    }
}

internal static class UpdateService
{
    private sealed record UpdateResponse(bool Ok, UpdateRelease? Data);

    private static readonly HttpClient Client = new(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        Proxy = Osmium.Core.Network.LocalProxyPolicy.Instance
    })
    {
        Timeout = TimeSpan.FromSeconds(8),
        MaxResponseContentBufferSize = 128 * 1024
    };

    public static async Task<UpdateRelease?> CheckAsync(Uri endpoint, string currentVersion, CancellationToken token)
    {
        var release = await ReadAsync(endpoint, currentVersion, token).ConfigureAwait(false);
        return release != null && AppVersionInfo.ParseFourPart(release.Version) > AppVersionInfo.ParseFourPart(currentVersion)
            ? release : null;
    }

    internal static async Task<UpdateRelease?> ReadAsync(Uri endpoint, string currentVersion, CancellationToken token)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, endpoint);
        if (!string.IsNullOrWhiteSpace(currentVersion))
        {
            request.Headers.TryAddWithoutValidation("X-Client-Version", currentVersion.Trim());
        }

        using var response = await Client.SendAsync(request, token).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        var manifest = await response.Content.ReadFromJsonAsync<UpdateResponse>(cancellationToken: token)
            .ConfigureAwait(false);
        if (manifest is not { Ok: true })
        {
            throw new JsonException("The update service did not return a successful result.");
        }

        if (manifest.Data is not { } release) return null;
        var latest = AppVersionInfo.ParseFourPart(release.Version);
        var current = AppVersionInfo.ParseFourPart(currentVersion);
        if (latest == null || current == null)
        {
            throw new JsonException("The update version could not be read.");
        }

        return release;
    }
}
