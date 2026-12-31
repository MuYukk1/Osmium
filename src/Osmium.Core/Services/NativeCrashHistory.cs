using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using Osmium.Core.Helpers;
using Osmium.Core.Models;

namespace Osmium.Core.Services;

internal static partial class NativeCrashHistory
{
    internal sealed record Launch(int Pid, long Started, long Bound, string Release, string? Architecture = null,
        string? Build = null, string? Runtime = null);
    internal sealed record Fault(long At, uint Code, string Module, string Offset, string Release,
        string Message, string? Architecture, string? Build, string? Runtime, long UptimeMs);

    private const string Name = "Osmium.exe";
    private const uint ChannelReverse = 0x201;
    private const uint EventXml = 1;
    private const uint FormatEventMessage = 1;

    [LibraryImport("wevtapi.dll", StringMarshalling = StringMarshalling.Utf16)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial nint EvtQuery(nint session, string channel, string query, uint flags);

    [LibraryImport("wevtapi.dll")]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial int EvtNext(nint query, uint size, out nint record, uint timeout, uint flags, out uint returned);

    [LibraryImport("wevtapi.dll")]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static unsafe partial int EvtRender(nint context, nint record, uint flags, uint capacity, char* buffer,
        out uint used, out uint properties);

    [LibraryImport("wevtapi.dll", StringMarshalling = StringMarshalling.Utf16)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial nint EvtOpenPublisherMetadata(nint session, string provider, nint logPath, uint locale, uint flags);

    [LibraryImport("wevtapi.dll")]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static unsafe partial int EvtFormatMessage(nint metadata, nint record, uint messageId, uint count,
        nint values, uint flags, uint capacity, char* buffer, out uint used);

    [LibraryImport("wevtapi.dll")]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial int EvtClose(nint handle);

    private static byte[] Scope(string owner) => Encoding.ASCII.GetBytes("Osmium.CrashHistory.v1:" + owner);

    internal static Launch? Read(string path, string owner)
    {
        try
        {
            if (!File.Exists(path) || new FileInfo(path).Length is < 1 or > 4096) return null;
            var bytes = DpapiStorageHelper.UnprotectBytes(File.ReadAllBytes(path), Scope(owner));
            return bytes == null ? null : JsonSerializer.Deserialize<Launch>(bytes);
        }
        catch { return null; }
    }

    internal static Launch? Register(string path, string owner)
    {
        if (!string.Equals(Path.GetFileName(Environment.ProcessPath), Name, StringComparison.OrdinalIgnoreCase)) return null;
        var previous = Read(path, owner);
        using var process = Process.GetCurrentProcess();
        var current = new Launch(process.Id, process.StartTime.ToFileTimeUtc(),
            DateTimeOffset.UtcNow.ToUnixTimeSeconds(), AppVersionInfo.Current, CrashEvent.ProcessArchitecture,
            CrashEvent.Build, Environment.Version.ToString());
        var encrypted = DpapiStorageHelper.ProtectBytes(JsonSerializer.SerializeToUtf8Bytes(current), Scope(owner),
            "Osmium", false);
        if (encrypted == null) return null;
        DpapiStorageHelper.WriteBytesAtomic(path, encrypted);
        if (previous == null || previous.Started == current.Started || previous.Bound < current.Bound - 604800 ||
            previous.Bound > current.Bound || previous.Started >= current.Started) return null;
        return previous;
    }

    internal static Fault? Find(Launch previous, CancellationToken token)
    {
        var age = Math.Clamp(DateTimeOffset.UtcNow.ToUnixTimeSeconds() - previous.Bound + 2, 1, 604802) * 1000;
        string filter = "*[System[Provider[@Name='Application Error'] and EventID=1000 and TimeCreated[timediff(@SystemTime)<=" +
            age.ToString(CultureInfo.InvariantCulture) + "]] and EventData[Data='Osmium.exe']]";
        var query = EvtQuery(0, "Application", filter, ChannelReverse);
        if (query == 0) return null;
        try
        {
            for (int i = 0; i < 24 && !token.IsCancellationRequested; i++)
            {
                if (EvtNext(query, 1, out var handle, 400, 0, out var found) == 0 || found != 1) break;
                try
                {
                    if (Match(handle, previous, token) is { } fault) return fault;
                }
                finally { EvtClose(handle); }
            }
        }
        finally { EvtClose(query); }
        return null;
    }

    private static bool Number(string value, out long number)
    {
        var hex = value.StartsWith("0x", StringComparison.OrdinalIgnoreCase);
        return long.TryParse(hex ? value.AsSpan(2) : value.AsSpan(),
            hex ? NumberStyles.HexNumber : NumberStyles.None, CultureInfo.InvariantCulture, out number);
    }

    private static unsafe XElement? RenderEvent(nint handle)
    {
        const int capacity = 32768;
        var buffer = new char[capacity];
        fixed (char* ptr = buffer)
        {
            if (EvtRender(0, handle, EventXml, capacity * 2, ptr, out var used, out _) == 0 ||
                used is <= 2 or > capacity * 2 || used % 2 != 0) return null;
            using var text = new StringReader(new string(ptr, 0, (int)(used / 2) - 1));
            using var reader = XmlReader.Create(text, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
            return XElement.Load(reader);
        }
    }

    private static unsafe string? ReadApplicationError(nint handle)
    {
        var metadata = EvtOpenPublisherMetadata(0, "Application Error", 0, 0, 0);
        if (metadata == 0) return null;
        try
        {
            const int capacity = 16384;
            var buffer = new char[capacity];
            fixed (char* ptr = buffer)
            {
                if (EvtFormatMessage(metadata, handle, 0, 0, 0, FormatEventMessage, capacity, ptr, out var used) == 0 ||
                    used is <= 1 or > capacity) return null;
                return new string(ptr, 0, (int)used).TrimEnd('\0').Trim();
            }
        }
        finally { EvtClose(metadata); }
    }

    private static bool EventTime(XElement root, out DateTimeOffset date)
    {
        var ns = root.Name.Namespace;
        string? stamp = (string?)root.Element(ns + "System")?.Element(ns + "TimeCreated")?.Attribute("SystemTime");
        return DateTimeOffset.TryParse(stamp, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out date);
    }

    private static string? ReadRuntimeError(Launch launch, DateTimeOffset crash, CancellationToken token)
    {
        string filter = FormattableString.Invariant($"*[System[Provider[@Name='.NET Runtime'] and EventID=1026 and Execution[@ProcessID={launch.Pid}]]]");
        var query = EvtQuery(0, "Application", filter, ChannelReverse);
        if (query == 0) return null;
        try
        {
            for (int i = 0; i < 6 && !token.IsCancellationRequested; i++)
            {
                if (EvtNext(query, 1, out var handle, 400, 0, out var found) == 0 || found != 1) break;
                try
                {
                    var root = RenderEvent(handle);
                    if (root == null || !EventTime(root, out var time) || time > crash.AddSeconds(2)) continue;
                    if (time < crash.AddSeconds(-30) || time.ToUnixTimeSeconds() < launch.Bound ||
                        time.UtcDateTime.ToFileTimeUtc() < launch.Started) break;
                    var ns = root.Name.Namespace;
                    var fields = root.Element(ns + "EventData")?.Elements(ns + "Data").Select(field => field.Value);
                    if (fields == null) continue;
                    string text = string.Join("\n", fields).Trim();
                    if (text.Contains(Name, StringComparison.OrdinalIgnoreCase)) return text;
                }
                catch (XmlException) {}
                finally { EvtClose(handle); }
            }
        }
        finally { EvtClose(query); }
        return null;
    }

    private static Fault? Match(nint handle, Launch previous, CancellationToken token)
    {
        var root = RenderEvent(handle);
        if (root == null) return null;
        var ns = root.Name.Namespace;
        var values = root.Element(ns + "EventData")?.Elements(ns + "Data").ToList();
        if (values == null || values.Count < 10) return null;
        string Data(string field, int index) => values.FirstOrDefault(v => (string?)v.Attribute("Name") == field)?.Value
            ?? values[index].Value;
        if (!Name.Equals(Data("AppName", 0), StringComparison.OrdinalIgnoreCase) ||
            !Number(Data("ProcessId", 8), out var pid) || pid != previous.Pid ||
            !Number(Data("ProcessCreationTime", 9), out var birth) || birth != previous.Started) return null;
        string code = Data("ExceptionCode", 6);
        if (code.StartsWith("0x", StringComparison.OrdinalIgnoreCase)) code = code[2..];
        if (!uint.TryParse(code, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var exception)) return null;
        if (!EventTime(root, out var date)) return null;
        long at = date.ToUnixTimeSeconds();
        if (at < previous.Bound || at > DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 60) return null;
        string module = Path.GetFileName(Data("ModuleName", 3));
        if (!module.EndsWith(".dll", StringComparison.OrdinalIgnoreCase) && module != Name) module = "Unknown";
        string offset = Data("FaultingOffset", 7);
        if (offset.StartsWith("0x", StringComparison.OrdinalIgnoreCase)) offset = offset[2..];
        offset = offset.TrimStart('0');
        if (offset.Length > 8 || !offset.All(char.IsAsciiHexDigit)) offset = "";

        string? message = root.Element(ns + "RenderingInfo")?.Element(ns + "Message")?.Value;
        if (string.IsNullOrWhiteSpace(message))
            message = values.FirstOrDefault(v => (string?)v.Attribute("Name") is "ExceptionMessage" or "Message")?.Value;
        if (string.IsNullOrWhiteSpace(message)) message = ReadApplicationError(handle);
        if (string.IsNullOrWhiteSpace(message))
            message = $"Application Error (1000)\nAppName={Name}\nModuleName={module}\nExceptionCode=0x{exception:X8}" +
                $"\nFaultingOffset={Data("FaultingOffset", 7)}\nModuleVersion={Data("ModuleVersion", 4)}";
        if (!token.IsCancellationRequested && ReadRuntimeError(previous, date, token) is { } detail)
            message = detail + "\n\n" + message;
        long uptime = (date.UtcDateTime.ToFileTimeUtc() - previous.Started) / TimeSpan.TicksPerMillisecond;
        return new Fault(at, exception, module, offset, previous.Release, message, previous.Architecture,
            previous.Build, previous.Runtime, Math.Clamp(uptime, 0, 315360000000L));
    }
}
