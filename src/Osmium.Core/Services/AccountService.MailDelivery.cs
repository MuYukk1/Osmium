using System.Text;
using System.Text.Json;

namespace Osmium.Core.Services;

public sealed partial class AccountService
{
    private long _mailAttempt;
    public event Action? MailDeliveryRejected;

    private void ObserveMailResponse(Uri? source, string body, long generation)
    {
        if (source == null || MailDeliveryRejected == null || generation != LoginGeneration ||
            !(source.AbsolutePath.EndsWith("/send-code", StringComparison.Ordinal) ||
              source.AbsolutePath is "/api/auth/challenge/status" or "/api/auth/result") ||
            !body.Contains("\"delivery\"", StringComparison.Ordinal)) return;

        var origin = GetServiceBaseUri();
        if (!origin.IsBaseOf(source)) return;
        try
        {
            using var json = JsonDocument.Parse(body);
            var root = json.RootElement;
            if (root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("ok", out var ok) || ok.ValueKind != JsonValueKind.True ||
                !root.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object ||
                !data.TryGetProperty("delivery", out var delivery) || delivery.ValueKind != JsonValueKind.Object ||
                !delivery.TryGetProperty("token", out var token) || token.ValueKind != JsonValueKind.String ||
                token.GetString() is not { Length: 64 } value || !value.All(char.IsAsciiHexDigit) ||
                !delivery.TryGetProperty("expires_in", out var ttl) || ttl.ValueKind != JsonValueKind.Number ||
                !ttl.TryGetInt32(out var seconds) || seconds is < 1 or > 600) return;
            var attempt = Interlocked.Increment(ref _mailAttempt);
            _ = WatchDeliveryAsync(origin, generation, attempt, value, seconds);
        }
        catch (JsonException) {}
    }

    private async Task WatchDeliveryAsync(Uri origin, long generation, long attempt, string token, int seconds)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(seconds));
        var endpoint = new Uri(origin, "api/auth/email/delivery");
        var payload = JsonSerializer.Serialize(new { token });
        bool Current() => !timeout.IsCancellationRequested && attempt == Interlocked.Read(ref _mailAttempt) &&
                          generation == LoginGeneration && origin == GetServiceBaseUri();
        for (int wait = 1; Current(); wait = Math.Min(30, wait * 2))
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(wait), timeout.Token).ConfigureAwait(false);
                if (!Current()) return;
                using var request = new HttpRequestMessage(HttpMethod.Post, endpoint)
                {
                    Content = new StringContent(payload, Encoding.UTF8, "application/json")
                };
                using var response = await _httpClient.SendAsync(request, timeout.Token).ConfigureAwait(false);
                if (!response.IsSuccessStatusCode) continue;
                using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync(timeout.Token).ConfigureAwait(false));
                var root = json.RootElement;
                if (root.ValueKind != JsonValueKind.Object ||
                    !root.TryGetProperty("ok", out var ok) || ok.ValueKind != JsonValueKind.True ||
                    !root.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object ||
                    !data.TryGetProperty("state", out var status) || status.ValueKind != JsonValueKind.String) return;
                var state = status.GetString();
                if (state == "rejected" && Current()) MailDeliveryRejected?.Invoke();
                if (state != "pending") return;
            }
            catch (OperationCanceledException) when (timeout.IsCancellationRequested) { return; }
            catch (OperationCanceledException) {}
            catch (HttpRequestException) {}
            catch (JsonException) {}
            catch (ObjectDisposedException) { return; }
        }
    }
}
