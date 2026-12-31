using System.Diagnostics;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.RegularExpressions;
using Osmium.Core.Models;

namespace Osmium.Core.Services;

internal static partial class CrashEvent
{
    private static readonly Regex PrivateText = new(
        """-----BEGIN [^\r\n]{0,60}PRIVATE KEY-----[\s\S]*|(?:authorization|set-cookie|cookie|x-ltoken|x-stoken|x-feedback-ticket|password|passwd|pwd|[ls]?token|(?:access|refresh|id)[_-]?token|api[_-]?key|client[_-]?secret|secret|otp|验证码|密码)["'\s]*[:=][^\r\n]*|\b(?:bearer|basic)\s+\S+|(?:gh[pousr]|github_pat|sk_live|sk_test)_[\w-]+|[a-zA-Z0-9_+/=-]{32,}|\b(?:https?|wss?|ftp|file)://[^\s<>"']*|[^\s@<>"']+@[^\s@<>"']+|(?:[a-z]:[\\/]|\\\\|/(?:home|Users|data|private|var|tmp|storage|mnt|root|etc|opt|Volumes)/)[^"'\r\n]*|(?:\d{1,3}\.){3}\d{1,3}|(?:[a-f0-9]{0,4}:){2,7}[a-f0-9]{0,4}|[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\u202a-\u202e\u2066-\u2069]""",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.NonBacktracking, TimeSpan.FromMilliseconds(80));
    private static readonly Regex PrivateSymbol = new(
        @"[0-9a-f]{24,}|[0-9]{9,}|(?:[0-9]+\.){3}[0-9]+|(?:gh[pousr]|github_pat|sk_live|sk_test)_",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly JsonSerializerOptions Options = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    internal static string Build => AppVersionInfo.GitCommitHash is { Length: >= 7 } hash && hash.All(char.IsAsciiHexDigit)
        ? hash[..Math.Min(12, hash.Length)].ToLowerInvariant() : "";

    internal static string ProcessArchitecture => RuntimeInformation.ProcessArchitecture switch
    {
        Architecture.X64 => "x64", Architecture.X86 => "x86", Architecture.Arm64 => "arm64",
        Architecture.Arm => "arm", _ => "unknown"
    };

    private static string ExceptionMessage(Exception error, string? platformMessage)
    {
        var text = new StringBuilder();
        void Add(string? message)
        {
            if (string.IsNullOrWhiteSpace(message) || text.Length >= 4096) return;
            if (text.Length != 0) text.Append('\n');
            text.Append(message.AsSpan(0, Math.Min(message.Length, 4096 - text.Length)));
        }

        string message = ReadMessage(error);
        Add(message);
        if (!string.Equals(message, platformMessage?.Trim(), StringComparison.Ordinal)) Add(platformMessage?.Trim());
        int depth = 0;
        for (var inner = error.InnerException; inner != null && depth++ < 4; inner = inner.InnerException)
        {
            string innerMessage = ReadMessage(inner);
            if (innerMessage.Length != 0 && innerMessage != message) Add($"{inner.GetType().Name}: {innerMessage}");
        }
        return CleanMessage(text.ToString());
    }

    private static string ReadMessage(Exception error)
    {
        try { return error.Message?.Trim() ?? ""; }
        catch { return ""; }
    }

    private static string CleanMessage(string input)
    {
        try
        {
            var text = PrivateText.Replace(input[..Math.Min(4096, input.Length)], "[redacted]");
            if (Encoding.UTF8.GetByteCount(text) <= 4096) return text;
            var buffer = new byte[4096];
            Encoding.UTF8.GetEncoder().Convert(text.AsSpan(), buffer.AsSpan(), false, out _, out int written, out _);
            return Encoding.UTF8.GetString(buffer, 0, written);
        }
        catch
        {
            return "[redacted]";
        }
    }

    private static string Symbol(string? name, bool frame = false)
    {
        if (string.IsNullOrEmpty(name)) return "Unknown";
        var chars = name[..Math.Min(name.Length, frame ? 150 : 110)].ToCharArray();
        for (int i = 0; i < chars.Length; i++)
        {
            char c = chars[i];
            if (char.IsAsciiLetter(c) || c is '_' or '$' ||
                (i > 0 && (char.IsAsciiDigit(c) || c is '.' or '+' || (frame && c is '<' or '>' or '-')))) continue;
            chars[i] = '_';
        }
        var value = new string(chars);
        return PrivateSymbol.IsMatch(value) ? "Unknown" : value;
    }

    private static string MethodName(MethodBase method) =>
        Symbol((method.DeclaringType?.FullName ?? "Global") + "." + method.Name, true);

    private sealed class Trace
    {
        internal readonly List<string> Frames = [];
        internal readonly List<string> Files = [];
        internal string Source = "none";
        internal string Target = "";
    }

    private static Trace ReadTrace(Exception error)
    {
        var result = new Trace();
        int depth = 0;
        for (Exception? current = error; current != null && depth++ < 5; current = current.InnerException)
        {
            try
            {
                if (result.Target.Length == 0 && current.TargetSite is { } target) result.Target = MethodName(target);
            }
            catch {}
            try
            {
                StackTrace stack;
                try { stack = new StackTrace(current, true); }
                catch { stack = new StackTrace(current, false); }
                if (stack.FrameCount > 0) result.Source = "unparsed";
                for (int i = 0; i < stack.FrameCount && result.Frames.Count < 24; i++)
                {
                    var frame = stack.GetFrame(i);
                    if (frame?.GetMethod() is not { } method) continue;
                    string name = MethodName(method);
                    int line = frame.GetFileLineNumber();
                    int column = frame.GetFileColumnNumber();
                    if (line is > 0 and <= 9999999)
                    {
                        name += ":" + line;
                        if (column is > 0 and <= 999999) name += ":" + column;
                    }
                    result.Frames.Add(name);
                    result.Files.Add(SourceName(frame.GetFileName()));
                }
            }
            catch {}
            if (result.Frames.Count == 0) ReadPreservedTrace(current, result);
            if (result.Frames.Count == 0) continue;
            result.Source = current == error ? "exception" : "inner";
            break;
        }
        return result;
    }

    private static void ReadPreservedTrace(Exception error, Trace trace)
    {
        try
        {
            string? saved = error.StackTrace;
            if (string.IsNullOrWhiteSpace(saved)) return;
            trace.Source = "unparsed";
            foreach (string row in saved[..Math.Min(saved.Length, 32768)].Split('\n', 200))
            {
                var match = Regex.Match(row, @"^\s*(?:at|在)\s+((?:Osmium|System|Microsoft|WinRT|ABI|Windows)\.[a-zA-Z0-9_.$+<>-]{1,145})\(");
                if (!match.Success) continue;
                trace.Frames.Add(Symbol(match.Groups[1].Value, true));
                trace.Files.Add("");
                if (trace.Frames.Count == 24) break;
            }
        }
        catch {}
    }

    private static string SourceName(string? path)
    {
        string? file = Path.GetFileName(path);
        if (file == null || !Regex.IsMatch(file, @"^[a-zA-Z_][a-zA-Z0-9._-]{0,94}\.cs\z")) return "";
        return PrivateSymbol.IsMatch(file) ? "" : file;
    }

    private static long? ProcessUptime()
    {
        try
        {
            using var process = Process.GetCurrentProcess();
            long elapsed = (DateTime.UtcNow - process.StartTime.ToUniversalTime()).Ticks / TimeSpan.TicksPerMillisecond;
            return Math.Clamp(elapsed, 0, 315360000000L);
        }
        catch { return null; }
    }

    internal static byte[] Encode(NativeCrashHistory.Fault fault)
    {
        var version = Environment.OSVersion.Version;
        string suffix = fault.Offset.Length == 0 ? "" : "+0x" + fault.Offset;
        return JsonSerializer.SerializeToUtf8Bytes(new
        {
            id = Guid.NewGuid().ToString("N"),
            at = fault.At,
            release = fault.Release,
            type = "Windows.NativeFault",
            level = "fatal",
            stage = "native",
            code = $"0x{fault.Code:X8}",
            message = CleanMessage(fault.Message),
            arch = fault.Architecture ?? "unknown",
            frames = new[] { Symbol(fault.Module + suffix, true) },
            diagnostics = new { build = fault.Build ?? "", runtime = fault.Runtime ?? "", uptimeMs = fault.UptimeMs, stackSource = "native" },
            os = $"{version.Major}.{version.Minor}.{Math.Max(0, version.Build)}"
        }, Options);
    }

    internal static byte[] Encode(string origin, Exception error, bool startup, string? platformMessage,
        bool fatal, CrashReports.Step[] trail)
    {
        string stage = origin switch
        {
            "TaskScheduler.UnobservedTaskException" => "task",
            "HeadlessService" => "service",
            _ when startup => "startup",
            "WinUI.UnhandledException" or "WinUI.Resource" => "winui",
            _ => "dotnet"
        };
        if (error is AggregateException { InnerExceptions.Count: 1, InnerException: { } primary }) error = primary;
        var causes = new List<string>();
        for (Exception? inner = error.InnerException; inner != null && causes.Count < 4; inner = inner.InnerException)
            causes.Add(Symbol(inner.GetType().FullName));
        var trace = ReadTrace(error);
        var (resource, missing) = InspectResources(error);
        var version = Environment.OSVersion.Version;
        return JsonSerializer.SerializeToUtf8Bytes(new
        {
            id = Guid.NewGuid().ToString("N"),
            at = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            release = AppVersionInfo.Current,
            type = Symbol(error.GetType().FullName),
            level = fatal ? "fatal" : "error",
            stage,
            code = $"0x{error.HResult:X8}",
            message = ExceptionMessage(error, platformMessage),
            frames = trace.Frames,
            diagnostics = new
            {
                build = Build, runtime = Environment.Version.ToString(), uptimeMs = ProcessUptime(),
                stackSource = trace.Source, target = trace.Target, files = trace.Files, resource, missing, trail
            },
            causes,
            os = $"{version.Major}.{version.Minor}.{Math.Max(0, version.Build)}",
            arch = ProcessArchitecture,
            memory = Math.Clamp(Environment.WorkingSet / (1024 * 1024), 0, 1048576)
        }, Options);
    }
}
