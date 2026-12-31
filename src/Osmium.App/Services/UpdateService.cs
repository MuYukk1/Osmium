using System.Net.Http.Json;
using System.Text.Json;
using Osmium.Core.Models;

namespace Osmium.App.Services;

internal sealed record InstallerSignature(string KeyId, string PublicKey, string Payload, string Signature);

internal sealed record GitHubInstallerOffer(
    string Version,
    string AssetName,
    string Url,
    long Size,
    string? ChecksumsUrl);

internal sealed record UpdateRelease(string Version, string? Notes, Dictionary<string, string>? Downloads,
    bool ChunkUpdates = false, InstallerSignature? InstallerOffer = null,
    GitHubInstallerOffer? GitHubInstaller = null)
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

    public static async Task<UpdateRelease?> CheckGitHubReleaseAsync(
        string currentOsmiumXVersion, string architecture, CancellationToken token)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, AppVersionInfo.ForkReleasesApiUrl);
        request.Headers.UserAgent.ParseAdd($"OsmiumX/{currentOsmiumXVersion}");
        request.Headers.Accept.ParseAdd("application/vnd.github+json");

        using var response = await Client.SendAsync(request, token).ConfigureAwait(false);
        if (response.StatusCode == System.Net.HttpStatusCode.NotFound)
        {
            // No GitHub release published yet; treat as up to date instead of failing.
            return null;
        }

        response.EnsureSuccessStatusCode();
        using var doc = await JsonDocument.ParseAsync(
            await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false),
            cancellationToken: token).ConfigureAwait(false);

        var root = doc.RootElement;
        string? tagName = root.TryGetProperty("tag_name", out var tagEl) ? tagEl.GetString() : null;
        var latest = AppVersionInfo.ParseFourPart(tagName);
        var current = AppVersionInfo.ParseFourPart(currentOsmiumXVersion);
        if (latest == null || current == null || latest <= current)
        {
            return null;
        }

        string versionLabel = tagName!.Trim().TrimStart('v', 'V');
        string? notes = root.TryGetProperty("body", out var bodyEl) ? bodyEl.GetString() : null;
        string? htmlUrl = root.TryGetProperty("html_url", out var htmlEl) ? htmlEl.GetString() : null;
        string archToken = $"win-{architecture}";

        var downloads = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        string? exeName = null;
        string? exeUrl = null;
        long exeSize = 0;
        string? checksumsUrl = null;
        if (root.TryGetProperty("assets", out var assetsEl) && assetsEl.ValueKind == JsonValueKind.Array)
        {
            foreach (var asset in assetsEl.EnumerateArray())
            {
                string? name = asset.TryGetProperty("name", out var nameEl) ? nameEl.GetString() : null;
                string? url = asset.TryGetProperty("browser_download_url", out var urlEl) ? urlEl.GetString() : null;
                if (string.IsNullOrWhiteSpace(name) || string.IsNullOrWhiteSpace(url)) continue;

                if (string.Equals(name, "SHA256SUMS.txt", StringComparison.OrdinalIgnoreCase))
                {
                    checksumsUrl = url;
                    continue;
                }

                if (name.Contains(archToken, StringComparison.OrdinalIgnoreCase))
                {
                    if (name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && !downloads.ContainsKey("installer"))
                    {
                        downloads["installer"] = url;
                        exeName = name;
                        exeUrl = url;
                        if (asset.TryGetProperty("size", out var sizeEl) &&
                            sizeEl.TryGetInt64(out long parsedSize) && parsedSize > 0)
                        {
                            exeSize = parsedSize;
                        }
                    }
                    else if (name.EndsWith(".zip", StringComparison.OrdinalIgnoreCase) && !downloads.ContainsKey("portable"))
                    {
                        downloads["portable"] = url;
                    }
                }
            }
        }

        if (downloads.Count == 0 && !string.IsNullOrWhiteSpace(htmlUrl))
        {
            downloads["installer"] = htmlUrl;
        }

        bool isPortable = File.Exists(Path.Combine(AppContext.BaseDirectory, "portable.dat"));
        GitHubInstallerOffer? ghInstaller =
            !isPortable && !string.IsNullOrWhiteSpace(exeName) && !string.IsNullOrWhiteSpace(exeUrl)
                ? new GitHubInstallerOffer(versionLabel, exeName, exeUrl, exeSize, checksumsUrl)
                : null;

        return new UpdateRelease(versionLabel, notes, downloads, GitHubInstaller: ghInstaller);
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
