using System.IO.Compression;
using System.Security.Cryptography;

namespace Osmium.Core.Services;

public sealed class FeedbackSizeException : Exception
{
}

public enum FeedbackTarget
{
    Report,
    Mine,
    Suggest
}

public sealed class FeedbackUpload
{
    internal const int MaxBytes = 10_000_000;
    public FeedbackTarget Target { get; }
    public string? Ticket { get; internal set; }
    public ReadOnlyMemory<byte> Content { get; }
    internal object Manifest { get; }

    public FeedbackUpload(FeedbackTarget target) : this(target, [], [], false) { }

    private FeedbackUpload(FeedbackTarget target, byte[] bytes, int[] lengths, bool gzip)
    {
        Target = target;
        Content = bytes;
        Manifest = new { lengths, sha256 = Convert.ToHexStringLower(SHA256.HashData(bytes)), gzip };
    }

    internal static FeedbackUpload Prepare(FeedbackTarget target, IReadOnlyList<FeedbackRecord> records)
    {
        if (records.Count == 0) return new FeedbackUpload(target);
        if (target == FeedbackTarget.Suggest) throw new InvalidOperationException();
        using var plain = new MemoryStream();
        int[] lengths = new int[records.Count];
        for (int i = 0; i < records.Count; i++)
        {
            var bytes = records[i].ReadSource();
            if (plain.Length + bytes.Length > MaxBytes) throw new FeedbackSizeException();
            lengths[i] = bytes.Length;
            plain.Write(bytes);
        }
        using var compressed = new MemoryStream();
        using (var gzip = new GZipStream(compressed, CompressionLevel.Fastest, true))
            plain.WriteTo(gzip);
        bool useGzip = compressed.Length < plain.Length;
        return new FeedbackUpload(target, (useGzip ? compressed : plain).ToArray(), lengths, useGzip);
    }
}
