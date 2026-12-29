using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Osmium.Update;

public sealed record UpdateEnvelope(string KeyId, string Payload, string Signature);
public sealed record UpdateDownload(string[] Urls, string Sha256, long Size);
public sealed record WindowsRelease(int Format, string Product, string Arch, string Version, long Sequence, string Build,
    long Issued, long Expires, UpdateDownload Index, UpdateDownload Archive, string[] Blocks);
public sealed record UpdateBlock(string Sha256, int Size, string StoredSha256, int StoredSize, string Codec);
public sealed record UpdateFile(string Path, long Size, string Sha256, UpdateBlock[] Blocks);
public sealed record UpdateIndex(int Format, UpdateFile[] Files);

public static class ReleaseIndex
{
    public const int EnvelopeLimit = 32 * 1024;
    public const int IndexLimit = 3 * 1024 * 1024;
    public const int BlockMinimum = 64 * 1024;
    public const int BlockMaximum = 1024 * 1024;
    public const int BlockMask = 0x3ffff;
    public const string InventoryName = "osmium-update-files.json";
    private const string KeyResource = "Osmium.Update.PublicKey";
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web) { PropertyNameCaseInsensitive = false };
    private static readonly string? Key = LoadKey();
    private static readonly Regex PathPart = new("^[a-z0-9_][a-z0-9 ._()+@-]{0,127}$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly Regex Device = new("^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\\.|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly Regex VersionText = new("^(0|[1-9][0-9]{0,8})(\\.(0|[1-9][0-9]{0,8})){3}$", RegexOptions.CultureInvariant);

    public static bool IsConfigured => Key != null;

    private static string? LoadKey()
    {
        using var stream = typeof(ReleaseIndex).Assembly.GetManifestResourceStream(KeyResource);
        if (stream == null) return null;
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }

    public static string Digest(ReadOnlySpan<byte> bytes) => Convert.ToHexStringLower(SHA256.HashData(bytes));

    public static byte[] VerifyInstallerPayload(UpdateEnvelope envelope, string publishedKey)
    {
        const string officialKeyId = "fb0c0328452992d06f19dc718e1349f0b11c188c7d528d8263c6997d7300add0";
        using var key = ECDsa.Create();
        if (Key != null) key.ImportFromPem(Key);
        else
        {
            if (publishedKey is not { Length: > 0 and <= 256 } || envelope.KeyId != officialKeyId)
                throw new InvalidDataException();
            var bytes = FromBase64Url(publishedKey);
            key.ImportSubjectPublicKeyInfo(bytes, out var read);
            if (bytes.Length != read) throw new InvalidDataException();
        }
        return VerifyPayload(envelope, key);
    }

    private static byte[] VerifyPayload(UpdateEnvelope envelope, ECDsa publicKey)
    {
        if (envelope.Payload == null || envelope.Payload.Length > EnvelopeLimit || !IsHash(envelope.KeyId))
            throw new InvalidDataException();
        if (publicKey.KeySize != 256 || envelope.KeyId != Digest(publicKey.ExportSubjectPublicKeyInfo()))
            throw new InvalidDataException();
        var payload = FromBase64Url(envelope.Payload);
        var signature = FromBase64Url(envelope.Signature);
        if (signature.Length != 64 || !publicKey.VerifyData(payload, signature, HashAlgorithmName.SHA256,
                DSASignatureFormat.IeeeP1363FixedFieldConcatenation))
            throw new InvalidDataException();

        return payload;
    }

    public static WindowsRelease Verify(UpdateEnvelope envelope, string architecture, bool checkExpiry = true)
    {
        if (Key == null) throw new InvalidDataException();
        using var publicKey = ECDsa.Create();
        publicKey.ImportFromPem(Key);
        byte[] payload = VerifyPayload(envelope, publicKey);
        var result = JsonSerializer.Deserialize<WindowsRelease>(payload, Json) ?? throw new InvalidDataException();
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        if (result.Format != 1 || result.Product != "Osmium" || result.Arch != architecture || result.Sequence <= 0 ||
            result.Version == null || !VersionText.IsMatch(result.Version) || result.Issued <= 0 || result.Issued > now + 600 ||
            result.Expires <= result.Issued || result.Expires - result.Issued > 90L * 86400 || checkExpiry && result.Expires <= now ||
            !ValidDownload(result.Index, IndexLimit) || !ValidDownload(result.Archive, 400_000_000) ||
            !ValidUrls(result.Blocks) || result.Blocks.Any(value => !value.EndsWith("/", StringComparison.Ordinal)))
            throw new InvalidDataException();
        return result;
    }

    public static UpdateIndex DecodeIndex(ReadOnlySpan<byte> bytes, WindowsRelease release)
    {
        if (bytes.Length != release.Index.Size || Digest(bytes) != release.Index.Sha256)
            throw new InvalidDataException();
        var result = JsonSerializer.Deserialize<UpdateIndex>(bytes, Json) ?? throw new InvalidDataException();
        if (result.Format != 1 || result.Files is not { Length: > 0 and <= 2500 }) throw new InvalidDataException();
        var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        long total = 0;
        foreach (var file in result.Files)
        {
            if (file == null || !IsManagedPath(file.Path) || !paths.Add(file.Path) || !IsHash(file.Sha256) ||
                file.Size < 0 || file.Size > 1024L * 1024 * 1024 || file.Blocks == null)
                throw new InvalidDataException();
            long size = 0;
            foreach (var block in file.Blocks)
            {
                if (block == null || !IsHash(block.Sha256) || !IsHash(block.StoredSha256) ||
                    block.Size is < 1 or > BlockMaximum || block.StoredSize < 1 || block.StoredSize > block.Size ||
                    block.Codec is not ("br" or "raw") || block.Codec == "raw" &&
                    (block.Size != block.StoredSize || block.Sha256 != block.StoredSha256))
                    throw new InvalidDataException();
                size += block.Size;
            }
            total += size;
            if (size != file.Size || total > 1024L * 1024 * 1024) throw new InvalidDataException();
        }
        foreach (var path in paths)
        {
            for (int slash = path.IndexOf('/'); slash >= 0; slash = path.IndexOf('/', slash + 1))
                if (paths.Contains(path[..slash])) throw new InvalidDataException();
        }
        if (!paths.Contains("Osmium.exe") || !paths.Contains("Osmium.dll") || !paths.Contains(InventoryName))
            throw new InvalidDataException();
        return result;
    }

    public static bool IsManagedPath(string? path)
    {
        if (path is not { Length: > 0 and <= 240 }) return false;
        var parts = path.Split('/');
        string root = parts[0].ToLowerInvariant();
        return root is not ("osmiumdata" or "portable.dat" or "updater" or ".osmium-update") &&
            !root.StartsWith("unins", StringComparison.Ordinal) &&
            parts.All(part => PathPart.IsMatch(part) && !Device.IsMatch(part) && !part.EndsWith('.') && !part.EndsWith(' '));
    }

    public static string FilePath(string root, string name)
    {
        if (!IsManagedPath(name)) throw new InvalidDataException();
        string path = Path.GetFullPath(Path.Combine(root, name));
        RequirePlainPath(path);
        return path;
    }

    public static void RequirePlainPath(string path)
    {
        for (string? item = Path.GetFullPath(path); item != null; item = Path.GetDirectoryName(item))
        {
            if (Path.Exists(item) && File.GetAttributes(item).HasFlag(FileAttributes.ReparsePoint))
                throw new IOException();
        }
    }

    public static bool IsHash(string? value) => value is { Length: 64 } &&
        value.All(ch => ch is >= '0' and <= '9' or >= 'a' and <= 'f');

    private static bool ValidDownload(UpdateDownload? file, long limit) => file != null && file.Size > 0 &&
        file.Size <= limit && IsHash(file.Sha256) && ValidUrls(file.Urls);

    private static bool ValidUrls(string[]? urls) => urls is { Length: > 0 and <= 6 } && urls.All(value =>
        value is { Length: > 0 and <= 1000 } && Uri.TryCreate(value, UriKind.Absolute, out var uri) &&
        uri.Scheme == Uri.UriSchemeHttps && uri.UserInfo.Length == 0 && uri.Fragment.Length == 0 && uri.Query.Length == 0);

    private static byte[] FromBase64Url(string? value)
    {
        if (value is not { Length: > 0 } || value.Length % 4 == 1 ||
            value.Any(ch => ch is not (>= '0' and <= '9' or >= 'A' and <= 'Z' or >= 'a' and <= 'z' or '-' or '_')))
            throw new InvalidDataException();
        return Convert.FromBase64String(value.Replace('-', '+').Replace('_', '/').PadRight((value.Length + 3) / 4 * 4, '='));
    }

    public static string StateDirectory(string installDirectory)
    {
        var root = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string identity = Digest(Encoding.UTF8.GetBytes(Path.TrimEndingDirectorySeparator(Path.GetFullPath(installDirectory)).ToUpperInvariant()));
        return Path.Combine(root, "Osmium", "WindowsUpdates", identity);
    }

    public static async Task WriteAtomicAsync(string path, ReadOnlyMemory<byte> data, CancellationToken token)
    {
        RequirePlainPath(path);
        string temporary = path + "." + Guid.NewGuid().ToString("N") + ".part";
        try
        {
            await using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None,
                64 * 1024, FileOptions.Asynchronous | FileOptions.WriteThrough))
            {
                await stream.WriteAsync(data, token);
                stream.Flush(flushToDisk: true);
            }
            File.Move(temporary, path, overwrite: true);
        }
        finally { File.Delete(temporary); }
    }
}
