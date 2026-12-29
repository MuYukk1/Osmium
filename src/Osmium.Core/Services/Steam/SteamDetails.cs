using System.Diagnostics;
using System.Net;
using System.Text.Json;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Osmium.Core.Services;

internal static class SteamDetails
{
    private static readonly HttpClient Http = new(new SocketsHttpHandler
    {
        UseCookies = false,
        AllowAutoRedirect = false,
        AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate,
        ConnectTimeout = TimeSpan.FromSeconds(3),
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        MaxConnectionsPerServer = 3
    }) { Timeout = TimeSpan.FromSeconds(5), MaxResponseContentBufferSize = 2097152 };

    private static readonly Dictionary<(string, string, string), (long Expires, Task<SteamGame> Work)> Cache = [];
    private static readonly SemaphoreSlim Slots = new(3);

    internal static Task<SteamGame> LoadAsync(SteamInstallation install, string language, CancellationToken ct)
    {
        var key = (install.Game.Id, install.Game.Build, language);
        lock (Cache)
        {
            var now = Environment.TickCount64;
            if (Cache.TryGetValue(key, out var saved) && saved.Expires > now && !saved.Work.IsFaulted)
                return saved.Work.WaitAsync(ct);
            if (Cache.Count >= 64) Cache.Remove(Cache.MinBy(pair => pair.Value.Expires).Key);
            var work = Task.Run(() => LoadCoreAsync(install, language));
            Cache[key] = (now + 300000, work);
            return work.WaitAsync(ct);
        }
    }

    private static async Task<SteamGame> LoadCoreAsync(SteamInstallation install, string language)
    {
        var game = install.Game;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var ct = timeout.Token;
        if (!await Slots.WaitAsync(1500, ct).ConfigureAwait(false)) return game;
        try
        {
            var metadata = StoreInfoAsync(game.Id, language, ct);
            var root = Path.GetDirectoryName(install.Client)!;
            var cache = Path.Combine(root, "appcache", "librarycache");
            string? version = FileVersion(install.Directory);
            var art = await LocalArtworkAsync(cache, game.Id, language, ct).ConfigureAwait(false);
            var info = await metadata.ConfigureAwait(false);
            string? hero = art.Hero;
            if (hero == null && info.Header is { } link)
            {
                try
                {
                    var image = await Http.GetByteArrayAsync(link, ct).ConfigureAwait(false);
                    hero = await ThumbnailAsync(image, false, ct).ConfigureAwait(false);
                }
                catch (Exception) {}
            }
            return game with { Icon = art.Icon, Hero = hero, Description = info.Description, Publisher = info.Publisher,
                Version = version, Workshop = info.Workshop };
        }
        finally { Slots.Release(); }
    }

    private sealed record StoreInfo(string? Description = null, string? Publisher = null, bool? Workshop = null, Uri? Header = null);

    private static async Task<StoreInfo> StoreInfoAsync(string id, string language, CancellationToken ct)
    {
        if (!SteamShortcut.IsId(id)) return new();
        try
        {
            string lang = language == "en" ? "english" : "schinese";
            var bytes = await Http.GetByteArrayAsync("https://store.steampowered.com/api/appdetails?appids=" + id + "&l=" + lang, ct)
                .ConfigureAwait(false);
            using var doc = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 24 });
            if (!doc.RootElement.TryGetProperty(id, out var app) || !app.GetProperty("success").GetBoolean()) return new();
            var data = app.GetProperty("data");
            if (!data.TryGetProperty("steam_appid", out var number) || number.ToString() != id) return new();
            string? description = data.TryGetProperty("short_description", out var text)
                ? SteamLibrary.Clean(WebUtility.HtmlDecode(text.GetString()), 800) : null;
            string? publisher = data.TryGetProperty("publishers", out var pubs) && pubs.ValueKind == JsonValueKind.Array
                ? SteamLibrary.Clean(string.Join(", ", pubs.EnumerateArray().Take(5).Select(x => x.GetString())), 180) : null;
            bool? workshop = data.TryGetProperty("categories", out var cats) && cats.ValueKind == JsonValueKind.Array
                ? cats.EnumerateArray().Any(c => c.TryGetProperty("id", out var category) && category.ToString() == "30") : null;
            Uri? header = null;
            if (data.TryGetProperty("header_image", out var image) &&
                Uri.TryCreate(image.GetString(), UriKind.Absolute, out var link) && link.Scheme == Uri.UriSchemeHttps &&
                link.IsDefaultPort && link.UserInfo.Length == 0 && link.Host.EndsWith(".steamstatic.com", StringComparison.OrdinalIgnoreCase) &&
                link.AbsolutePath.Contains("/apps/" + id + "/", StringComparison.Ordinal) && link.AbsolutePath.EndsWith(".jpg", StringComparison.OrdinalIgnoreCase))
                header = link;
            return new(description, publisher, workshop, header);
        }
        catch (Exception) { return new(); }
    }

    private static string? FileVersion(string directory)
    {
        try
        {
            var candidates = Directory.EnumerateFiles(directory, "*.exe", SearchOption.TopDirectoryOnly)
                .Take(64).Where(p => (File.GetAttributes(p) & FileAttributes.ReparsePoint) == 0)
                .Where(p => !new[] { "unins", "setup", "install", "crash", "redist" }.Any(name =>
                    Path.GetFileName(p).StartsWith(name, StringComparison.OrdinalIgnoreCase)))
                .OrderByDescending(p => string.Equals(Path.GetFileNameWithoutExtension(p), Path.GetFileName(directory), StringComparison.OrdinalIgnoreCase))
                .ThenByDescending(p => new FileInfo(p).Length);
            foreach (var file in candidates.Take(3))
            {
                var version = FileVersionInfo.GetVersionInfo(file).FileVersion;
                if (version is { Length: > 0 and <= 64 } && version.Any(char.IsAsciiDigit))
                    return SteamLibrary.Clean(version, 64);
            }
        }
        catch (Exception) {}
        return null;
    }

    private static async Task<(string? Icon, string? Hero)> LocalArtworkAsync(string cache, string id, string language, CancellationToken ct)
    {
        string? icon = null, hero = null;
        try
        {
            if (!SteamLibrary.IsInstalled(cache)) return (null, null);
            var dir = Path.Combine(cache, id);
            var names = new List<string>();
            if (SteamLibrary.IsInstalled(dir))
            {
                names.AddRange(Directory.EnumerateFiles(dir, "*.jpg").Take(50).Where(p =>
                {
                    var stem = Path.GetFileNameWithoutExtension(p);
                    return stem.Length == 40 && stem.All(char.IsAsciiHexDigit);
                }));
            }
            string locale = language == "en" ? "english" : "schinese";
            foreach (var kind in new[] { "header", "library_hero" })
            {
                foreach (var variant in new[] { kind + "_" + locale, kind, kind + "_english", kind + "_schinese" }.Distinct())
                {
                    names.Add(Path.Combine(dir, variant + ".jpg"));
                    names.Add(Path.Combine(cache, id + "_" + variant + ".jpg"));
                }
            }
            foreach (var path in names)
            {
                if (ct.IsCancellationRequested || (icon != null && hero != null)) break;
                if (Path.GetDirectoryName(path) == dir && !SteamLibrary.IsInstalled(dir)) continue;
                var file = new FileInfo(path);
                if (!file.Exists || file.Length is < 20 or > 4194304 || (file.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                bool square = Path.GetFileNameWithoutExtension(path).Length == 40;
                if ((square && icon != null) || (!square && hero != null)) continue;
                var bytes = await File.ReadAllBytesAsync(path, ct).ConfigureAwait(false);
                if (square) icon = await ThumbnailAsync(bytes, true, ct).ConfigureAwait(false);
                else hero = await ThumbnailAsync(bytes, false, ct).ConfigureAwait(false);
            }
        }
        catch (Exception) {}
        return (icon, hero);
    }

    private static async Task<string?> ThumbnailAsync(byte[] bytes, bool icon, CancellationToken ct)
    {
        if (bytes.Length < 3 || bytes[0] != 255 || bytes[1] != 216 || bytes[2] != 255) return null;
        using var stream = new MemoryStream(bytes);
        using var source = stream.AsRandomAccessStream();
        var decoder = await BitmapDecoder.CreateAsync(BitmapDecoder.JpegDecoderId, source).AsTask(ct).ConfigureAwait(false);
        if (decoder.PixelWidth is < 1 or > 4096 || decoder.PixelHeight is < 1 or > 4096) return null;
        foreach (uint max in icon ? new uint[] { 96, 56 } : new uint[] { 840, 560, 384, 280 })
        {
            double scale = Math.Min(1.0, max / (double)Math.Max(decoder.PixelWidth, decoder.PixelHeight));
            uint width = Math.Max(1u, (uint)(decoder.PixelWidth * scale));
            uint height = Math.Max(1u, (uint)(decoder.PixelHeight * scale));
            var transform = new BitmapTransform { ScaledWidth = width, ScaledHeight = height, InterpolationMode = BitmapInterpolationMode.Fant };
            var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, transform,
                ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage).AsTask(ct).ConfigureAwait(false);
            using var output = new InMemoryRandomAccessStream();
            var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, output).AsTask(ct).ConfigureAwait(false);
            encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, width, height, 96, 96, pixels.DetachPixelData());
            await encoder.FlushAsync().AsTask(ct).ConfigureAwait(false);
            if (output.Size > (icon ? 11800u : 59800u)) continue;
            output.Seek(0);
            using var reader = new DataReader(output);
            await reader.LoadAsync((uint)output.Size).AsTask(ct).ConfigureAwait(false);
            byte[] data = new byte[(int)output.Size];
            reader.ReadBytes(data);
            return "data:image/jpeg;base64," + Convert.ToBase64String(data);
        }
        return null;
    }
}
