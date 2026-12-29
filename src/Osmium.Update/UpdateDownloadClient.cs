using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;

namespace Osmium.Update;

public enum UpdateStage { Downloading, Verifying, Repairing, Installing, Waiting, DownloadInstaller, CheckInstaller, LaunchInstaller }

public readonly record struct UpdateProgress(UpdateStage Stage, long Current, long Total);

public sealed class UpdateDownloadClient(HttpClient client)
{
    private const int Parallelism = 4;
    private static readonly uint[] Gear = Enumerable.Range(0, 256).Select(value =>
        BinaryPrimitives.ReadUInt32LittleEndian(SHA256.HashData(new byte[] { (byte)value }))).ToArray();

    private sealed record ApiResult(bool Ok, UpdateEnvelope? Data);

    public async Task<UpdateEnvelope?> CheckAsync(Uri origin, string architecture, string installedVersion, CancellationToken token)
    {
        var endpoint = new Uri(origin, "/api/update/windows?arch=" + architecture);
        using var request = new HttpRequestMessage(HttpMethod.Get, endpoint);
        request.Headers.TryAddWithoutValidation("X-Client-Version", installedVersion);
        using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false);
        if (response.StatusCode == System.Net.HttpStatusCode.NotFound)
            throw new NotSupportedException();
        response.EnsureSuccessStatusCode();
        byte[] bytes = await ReadBoundedAsync(response.Content, ReleaseIndex.EnvelopeLimit, null, token).ConfigureAwait(false);
        var reply = JsonSerializer.Deserialize<ApiResult>(bytes, ReleaseIndex.Json);
        if (reply is not { Ok: true }) throw new InvalidDataException();
        if (reply.Data != null) _ = ReleaseIndex.Verify(reply.Data, architecture);
        return reply.Data;
    }

    public async Task<UpdateIndex> PrepareAsync(WindowsRelease release, string installed, string workspace,
        IProgress<UpdateProgress> progress, CancellationToken token)
    {
        ReleaseIndex.RequirePlainPath(workspace);
        Directory.CreateDirectory(workspace);
        string indexPath = Path.Combine(workspace, "index.json");
        ReleaseIndex.RequirePlainPath(indexPath);
        byte[] indexBytes = File.Exists(indexPath) && new FileInfo(indexPath).Length == release.Index.Size ?
            await File.ReadAllBytesAsync(indexPath, token).ConfigureAwait(false) : [];
        if (indexBytes.Length != release.Index.Size || ReleaseIndex.Digest(indexBytes) != release.Index.Sha256)
        {
            indexBytes = await BytesAsync(release.Index, token).ConfigureAwait(false);
            await ReleaseIndex.WriteAtomicAsync(indexPath, indexBytes, token).ConfigureAwait(false);
        }

        var index = ReleaseIndex.DecodeIndex(indexBytes, release);
        var storage = new Workspace(workspace);
        var missing = await FindInvalidAsync(storage.Files, index.Files, progress, token).ConfigureAwait(false);
        if (missing.Length == 0) return index;

        using var networkLimit = new SemaphoreSlim(6);
        var downloading = new ConcurrentDictionary<string, Lazy<Task<byte[]>>>(StringComparer.Ordinal);
        long expectedBytes = missing.Sum(file => file.Size);
        long prepared = 0;
        async Task FillAsync(UpdateFile[] files)
        {
            await Parallel.ForEachAsync(files, new ParallelOptions
            {
                MaxDegreeOfParallelism = Parallelism,
                CancellationToken = token
            }, async (file, currentToken) =>
            {
                string output = ReleaseIndex.FilePath(storage.Files, file.Path);
                string existing = ReleaseIndex.FilePath(installed, file.Path);
                Directory.CreateDirectory(Path.GetDirectoryName(output)!);
                if (await MatchesAsync(existing, file.Size, file.Sha256, currentToken).ConfigureAwait(false))
                {
                    await CopyVerifiedAsync(existing, output, file, currentToken).ConfigureAwait(false);
                }
                else
                {
                    var needed = file.Blocks.Select(block => block.Sha256).ToHashSet(StringComparer.Ordinal);
                    if (File.Exists(existing)) await SeedAsync(storage, existing, needed, currentToken).ConfigureAwait(false);
                    await AssembleAsync(file, output, async block =>
                    {
                        var operation = downloading.GetOrAdd(block.Sha256, _ => new Lazy<Task<byte[]>>(() =>
                            ReadBlockAsync(storage, release, block, networkLimit, token)));
                        try { return await operation.Value.ConfigureAwait(false); }
                        finally { downloading.TryRemove(new KeyValuePair<string, Lazy<Task<byte[]>>>(block.Sha256, operation)); }
                    }, currentToken).ConfigureAwait(false);
                }
                progress.Report(new(UpdateStage.Downloading, Interlocked.Add(ref prepared, file.Size), expectedBytes));
            }).ConfigureAwait(false);
        }

        progress.Report(new(UpdateStage.Downloading, 0, expectedBytes));
        try { await FillAsync(missing).ConfigureAwait(false); }
        catch (HttpRequestException)
        {
            token.ThrowIfCancellationRequested();
            missing = await FindInvalidAsync(storage.Files, missing, progress, token).ConfigureAwait(false);
            await ExtractFallbackAsync(release, storage, missing, progress, token).ConfigureAwait(false);
        }

        missing = await FindInvalidAsync(storage.Files, index.Files, progress, token).ConfigureAwait(false);
        if (missing.Length > 0)
        {
            progress.Report(new(UpdateStage.Repairing, 0, missing.Length));
            prepared = 0;
            expectedBytes = missing.Sum(file => file.Size);
            await FillAsync(missing).ConfigureAwait(false);
            if ((await FindInvalidAsync(storage.Files, missing, progress, token).ConfigureAwait(false)).Length > 0)
                throw new InvalidDataException();
        }
        return index;
    }

    public static async Task<UpdateFile[]> FindInvalidAsync(string root, UpdateFile[] files,
        IProgress<UpdateProgress> progress, CancellationToken token)
    {
        var invalid = new ConcurrentBag<UpdateFile>();
        long completed = 0;
        long total = files.Sum(file => file.Size);
        progress.Report(new(UpdateStage.Verifying, 0, total));
        await Parallel.ForEachAsync(files, new ParallelOptions { MaxDegreeOfParallelism = Parallelism, CancellationToken = token },
            async (file, currentToken) =>
            {
                string path = ReleaseIndex.FilePath(root, file.Path);
                if (!await MatchesAsync(path, file.Size, file.Sha256, currentToken).ConfigureAwait(false)) invalid.Add(file);
                progress.Report(new(UpdateStage.Verifying, Interlocked.Add(ref completed, file.Size), total));
            }).ConfigureAwait(false);
        return invalid.ToArray();
    }

    public static async Task<bool> MatchesAsync(string path, long size, string expectedHash, CancellationToken token)
    {
        try
        {
            await using var stream = OpenRead(path);
            if (stream.Length != size) return false;
            var hash = await SHA256.HashDataAsync(stream, token).ConfigureAwait(false);
            return Convert.ToHexStringLower(hash) == expectedHash;
        }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
    }

    public static Task CopyVerifiedAsync(string source, string output, UpdateFile file, CancellationToken token, bool durable = false) =>
        StageWriteAsync(output, file, async destination =>
        {
            await using var input = OpenRead(source);
            if (input.Length != file.Size) throw new InvalidDataException();
            await input.CopyToAsync(destination, token).ConfigureAwait(false);
        }, token, durable);

    private static async Task StageWriteAsync(string path, UpdateFile file, Func<Stream, Task> copy, CancellationToken token,
        bool durable = false)
    {
        ReleaseIndex.RequirePlainPath(path);
        string temporary = path + "." + Guid.NewGuid().ToString("N") + ".part";
        try
        {
            await using (var output = OpenWrite(temporary))
            {
                await copy(output).ConfigureAwait(false);
                if (durable) output.Flush(flushToDisk: true);
            }
            if (!await MatchesAsync(temporary, file.Size, file.Sha256, token).ConfigureAwait(false)) throw new InvalidDataException();
            File.Move(temporary, path, overwrite: true);
        }
        finally { File.Delete(temporary); }
    }

    private static Task AssembleAsync(UpdateFile file, string output, Func<UpdateBlock, Task<byte[]>> block,
        CancellationToken token) => StageWriteAsync(output, file, async stream =>
    {
        foreach (var part in file.Blocks)
        {
            var bytes = await block(part).ConfigureAwait(false);
            await stream.WriteAsync(bytes, token).ConfigureAwait(false);
        }
    }, token);

    private static async Task SeedAsync(Workspace storage, string existing, HashSet<string> needed, CancellationToken token)
    {
        await using var input = OpenRead(existing);
        if (input.Length > 1024L * 1024 * 1024) return;
        var buffer = new byte[128 * 1024];
        var chunk = new byte[ReleaseIndex.BlockMaximum];
        uint roll = 0;
        int length = 0;
        int count;
        while (needed.Count > 0 && (count = await input.ReadAsync(buffer, token).ConfigureAwait(false)) != 0)
        {
            for (int i = 0; i < count; i++)
            {
                byte value = buffer[i];
                chunk[length++] = value;
                roll = unchecked((roll << 1) + Gear[value]);
                if (length != ReleaseIndex.BlockMaximum && (length < ReleaseIndex.BlockMinimum || (roll & ReleaseIndex.BlockMask) != 0)) continue;
                await KeepAsync(length).ConfigureAwait(false);
                length = 0;
                roll = 0;
            }
        }
        if (length > 0 && needed.Count > 0) await KeepAsync(length).ConfigureAwait(false);

        async Task KeepAsync(int size)
        {
            string hash = ReleaseIndex.Digest(chunk.AsSpan(0, size));
            if (needed.Remove(hash)) await ReleaseIndex.WriteAtomicAsync(storage.Block(hash), chunk.AsMemory(0, size), token).ConfigureAwait(false);
        }
    }

    private async Task<byte[]> ReadBlockAsync(Workspace storage, WindowsRelease release, UpdateBlock block,
        SemaphoreSlim limit, CancellationToken token)
    {
        string path = storage.Block(block.Sha256);
        if (await MatchesAsync(path, block.Size, block.Sha256, token).ConfigureAwait(false))
            return await File.ReadAllBytesAsync(path, token).ConfigureAwait(false);

        string[] urls = release.Blocks.Select(prefix => prefix + block.StoredSha256[..2] + "/" + block.StoredSha256).ToArray();
        await limit.WaitAsync(token).ConfigureAwait(false);
        try
        {
            byte[] received = await BytesAsync(new(urls, block.StoredSha256, block.StoredSize), token).ConfigureAwait(false);
            var bytes = block.Codec == "raw" ? received : new byte[block.Size];
            if (block.Codec == "br" && (!BrotliDecoder.TryDecompress(received, bytes, out int size) || size != block.Size) ||
                ReleaseIndex.Digest(bytes) != block.Sha256)
                throw new InvalidDataException();
            await ReleaseIndex.WriteAtomicAsync(path, bytes, token).ConfigureAwait(false);
            return bytes;
        }
        finally { limit.Release(); }
    }

    private async Task<byte[]> BytesAsync(UpdateDownload file, CancellationToken token)
    {
        foreach (string url in file.Urls)
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(25));
            try
            {
                using var response = await client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, deadline.Token).ConfigureAwait(false);
                response.EnsureSuccessStatusCode();
                byte[] bytes = await ReadBoundedAsync(response.Content, checked((int)file.Size), file.Size, deadline.Token).ConfigureAwait(false);
                if (ReleaseIndex.Digest(bytes) == file.Sha256) return bytes;
            }
            catch (Exception error) when (!token.IsCancellationRequested && error is HttpRequestException or IOException or OperationCanceledException or InvalidDataException) { }
        }
        token.ThrowIfCancellationRequested();
        throw new HttpRequestException();
    }

    private async Task ExtractFallbackAsync(WindowsRelease release, Workspace storage, UpdateFile[] files,
        IProgress<UpdateProgress> progress, CancellationToken token)
    {
        if (files.Length == 0) return;
        string path = Path.Combine(storage.Root, "fallback.zip");
        if (!await MatchesAsync(path, release.Archive.Size, release.Archive.Sha256, token).ConfigureAwait(false))
        {
            bool finished = false;
            foreach (string url in release.Archive.Urls)
            {
                try
                {
                    using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                    deadline.CancelAfter(TimeSpan.FromHours(1));
                    using var response = await client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, deadline.Token).ConfigureAwait(false);
                    response.EnsureSuccessStatusCode();
                    await using var received = await response.Content.ReadAsStreamAsync(deadline.Token).ConfigureAwait(false);
                    File.Delete(path);
                    await using (var output = OpenWrite(path))
                    {
                        long loaded = 0;
                        byte[] buffer = new byte[128 * 1024];
                        int count;
                        while ((count = await received.ReadAsync(buffer, deadline.Token).ConfigureAwait(false)) > 0)
                        {
                            loaded += count;
                            if (loaded > release.Archive.Size) throw new InvalidDataException();
                            await output.WriteAsync(buffer.AsMemory(0, count), deadline.Token).ConfigureAwait(false);
                            progress.Report(new(UpdateStage.Downloading, loaded, release.Archive.Size));
                        }
                    }
                    finished = await MatchesAsync(path, release.Archive.Size, release.Archive.Sha256, token).ConfigureAwait(false);
                    if (finished) break;
                }
                catch (Exception error) when (!token.IsCancellationRequested && error is HttpRequestException or IOException or OperationCanceledException or InvalidDataException) { }
            }
            if (!finished) throw new HttpRequestException();
        }
        using var zip = ZipFile.OpenRead(path);
        foreach (var file in files)
        {
            var entry = zip.GetEntry(file.Path);
            if (entry == null || entry.Length != file.Size) throw new InvalidDataException();
            string output = ReleaseIndex.FilePath(storage.Files, file.Path);
            Directory.CreateDirectory(Path.GetDirectoryName(output)!);
            await StageWriteAsync(output, file, async destination =>
            {
                await using var input = entry.Open();
                await input.CopyToAsync(destination, token).ConfigureAwait(false);
            }, token).ConfigureAwait(false);
        }
    }

    private static async Task<byte[]> ReadBoundedAsync(HttpContent content, int limit, long? exact, CancellationToken token)
    {
        if (content.Headers.ContentLength > limit || exact.HasValue && content.Headers.ContentLength is long declared && declared != exact)
            throw new InvalidDataException();
        await using var stream = await content.ReadAsStreamAsync(token).ConfigureAwait(false);
        using var buffer = new MemoryStream();
        var chunk = new byte[Math.Min(limit, 64 * 1024)];
        int count;
        while ((count = await stream.ReadAsync(chunk, token).ConfigureAwait(false)) != 0)
        {
            if (buffer.Length + count > limit) throw new InvalidDataException();
            buffer.Write(chunk, 0, count);
        }
        if (exact.HasValue && buffer.Length != exact) throw new InvalidDataException();
        return buffer.ToArray();
    }

    private static FileStream OpenRead(string path) => new(path, FileMode.Open, FileAccess.Read, FileShare.Read,
        128 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan);

    private static FileStream OpenWrite(string path) => new(path, FileMode.CreateNew, FileAccess.Write, FileShare.None,
        128 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan);

    private sealed class Workspace
    {
        private readonly string _blocks;
        public string Root { get; }
        public string Files { get; }

        public Workspace(string root)
        {
            Root = root;
            Files = Path.Combine(root, "files");
            _blocks = Path.Combine(root, "blocks");
            ReleaseIndex.RequirePlainPath(_blocks);
            ReleaseIndex.RequirePlainPath(Files);
            Directory.CreateDirectory(_blocks);
            Directory.CreateDirectory(Files);
        }

        public string Block(string hash)
        {
            string result = Path.Combine(_blocks, hash);
            ReleaseIndex.RequirePlainPath(result);
            return result;
        }
    }
}
