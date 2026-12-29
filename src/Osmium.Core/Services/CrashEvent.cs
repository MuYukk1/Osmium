using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.RegularExpressions;
using Osmium.Core.Models;

namespace Osmium.Core.Services;

internal static class CrashEvent
{
    private static readonly Regex PrivateText = new(
        """-----BEGIN [^\r\n]{0,60}PRIVATE KEY-----[\s\S]*|(?:authorization|set-cookie|cookie|x-ltoken|x-stoken|x-feedback-ticket|password|passwd|pwd|[ls]?token|(?:access|refresh|id)[_-]?token|api[_-]?key|client[_-]?secret|secret|otp|验证码|密码)["'\s]*[:=][^\r\n]*|\b(?:bearer|basic)\s+\S+|(?:gh[pousr]|github_pat|sk_live|sk_test)_[\w-]+|[a-zA-Z0-9_+/=-]{32,}|\b(?:https?|wss?|ftp|file)://[^\s<>"']*|[^\s@<>"']+@[^\s@<>"']+|(?:[a-z]:[\\/]|\\\\|/(?:home|Users|data|private|var|tmp|storage|mnt|root|etc|opt|Volumes)/)[^"'\r\n]*|(?:\d{1,3}\.){3}\d{1,3}|(?:[a-f0-9]{0,4}:){2,7}[a-f0-9]{0,4}|[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\u202a-\u202e\u2066-\u2069]""",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.NonBacktracking, TimeSpan.FromMilliseconds(80));
    private static readonly Regex PrivateSymbol = new(
        @"[0-9a-f]{24,}|[0-9]{9,}|(?:[0-9]+\.){3}[0-9]+|(?:gh[pousr]|github_pat|sk_live|sk_test)_",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly JsonSerializerOptions Options = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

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

        Add(error.Message);
        if (!string.Equals(error.Message, platformMessage, StringComparison.Ordinal)) Add(platformMessage);
        int depth = 0;
        for (var inner = error.InnerException; inner != null && depth++ < 4; inner = inner.InnerException)
        {
            if (!string.IsNullOrWhiteSpace(inner.Message)) Add($"{inner.GetType().Name}: {inner.Message}");
        }
        return CleanMessage(text.ToString());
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

    private static List<string> Frames(Exception error)
    {
        var frames = new List<string>();
        try
        {
            var stack = new StackTrace(error, true);
            for (int i = 0; i < stack.FrameCount && frames.Count < 24; i++)
            {
                var frame = stack.GetFrame(i);
                if (frame?.GetMethod() is not { } method) continue;
                var name = Symbol((method.DeclaringType?.FullName ?? "Global") + "." + method.Name, true);
                int line = frame.GetFileLineNumber();
                frames.Add(line is > 0 and <= 9999999 ? name + ":" + line : name);
            }
        }
        catch {}
        return frames;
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
            os = $"{version.Major}.{version.Minor}.{Math.Max(0, version.Build)}"
        }, Options);
    }

    internal static byte[] Encode(string origin, Exception error, bool startup, string? platformMessage)
    {
        string stage = origin switch
        {
            "TaskScheduler.UnobservedTaskException" => "task",
            "HeadlessService" => "service",
            _ when startup => "startup",
            "WinUI.UnhandledException" => "winui",
            _ => "dotnet"
        };
        if (error is AggregateException { InnerExceptions.Count: 1, InnerException: { } primary }) error = primary;
        var causes = new List<string>();
        for (Exception? inner = error.InnerException; inner != null && causes.Count < 4; inner = inner.InnerException)
            causes.Add(Symbol(inner.GetType().FullName));
        var version = Environment.OSVersion.Version;
        return JsonSerializer.SerializeToUtf8Bytes(new
        {
            id = Guid.NewGuid().ToString("N"),
            at = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            release = AppVersionInfo.Current,
            type = Symbol(error.GetType().FullName),
            level = stage == "task" ? "error" : "fatal",
            stage,
            code = $"0x{error.HResult:X8}",
            message = ExceptionMessage(error, platformMessage),
            frames = Frames(error),
            causes,
            os = $"{version.Major}.{version.Minor}.{Math.Max(0, version.Build)}",
            arch = ProcessArchitecture,
            memory = Math.Clamp(Environment.WorkingSet / (1024 * 1024), 0, 1048576)
        }, Options);
    }
}
