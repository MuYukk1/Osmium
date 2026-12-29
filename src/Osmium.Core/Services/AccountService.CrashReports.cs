using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Osmium.Core.Services;

public sealed partial class AccountService
{
    private static readonly Lazy<HttpClient> CrashTransport = new(() => new HttpClient(new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        Proxy = Osmium.Core.Network.LocalProxyPolicy.Instance,
        UseCookies = false,
        ConnectTimeout = TimeSpan.FromSeconds(6),
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        MaxConnectionsPerServer = 1
    }) { Timeout = TimeSpan.FromSeconds(14), MaxResponseContentBufferSize = 4096 });

    internal string? CrashOwner => CanUseFeedbackAccount
        ? Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(CurrentUserId.ToLowerInvariant())))
        : null;

    internal async Task<HttpStatusCode> UploadCrashesAsync(string owner, byte[] batch, CancellationToken stop)
    {
        long generation = LoginGeneration;
        if (stop.IsCancellationRequested || owner != CrashOwner) return HttpStatusCode.Unauthorized;
        string digest = Convert.ToHexStringLower(SHA256.HashData(batch));
        var response = await SendAuthenticatedJsonAsync<JsonElement>(HttpMethod.Post, "/api/account/crash-ticket",
            new { platform = "windows", owner, digest }, retryOnTransient: false).ConfigureAwait(false);
        if (!response.Ok || generation != LoginGeneration || owner != CrashOwner ||
            response.Data is not { ValueKind: JsonValueKind.Object } data ||
            !data.TryGetProperty("ticket", out var value) || value.ValueKind != JsonValueKind.String ||
            value.GetString() is not { } ticket || !Regex.IsMatch(ticket, @"\Acr1:[A-Za-z0-9._:-]{160,512}\z"))
            return HttpStatusCode.ServiceUnavailable;
        using var request = new HttpRequestMessage(HttpMethod.Post, "https://feedback.osmium.org.cn/feedback/crashes/ingest");
        request.Headers.Add("X-Feedback-Ticket", ticket);
        request.Content = new ByteArrayContent(batch);
        request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        using var result = await CrashTransport.Value.SendAsync(request, stop).ConfigureAwait(false);
        if (result.StatusCode != HttpStatusCode.OK) return result.StatusCode;
        using var receipt = JsonDocument.Parse(await result.Content.ReadAsByteArrayAsync(stop).ConfigureAwait(false));
        return receipt.RootElement.TryGetProperty("ok", out var ok) && ok.ValueKind == JsonValueKind.True
            ? HttpStatusCode.OK : HttpStatusCode.BadGateway;
    }
}
