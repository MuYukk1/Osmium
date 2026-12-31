using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;
using Osmium.Core.Network;

namespace Osmium.Core.Services;

internal sealed class WindowsPseudoConsole(nint console, SafeFileHandle job, FileStream input, FileStream output, TerminalKind kind)
    : IDisposable
{
    internal TerminalKind Kind { get; } = kind;
    private static string PowerShell => Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
    private static string Cmd => Path.Combine(Environment.SystemDirectory, "cmd.exe");

    private static IEnumerable<string> GitRoots()
    {
        foreach (var key in new[]
        {
            @"HKEY_LOCAL_MACHINE\SOFTWARE\GitForWindows",
            @"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\GitForWindows",
            @"HKEY_CURRENT_USER\SOFTWARE\GitForWindows"
        })
        {
            string? location;
            try { location = Registry.GetValue(key, "InstallPath", null) as string; }
            catch (Exception) { continue; }
            if (!string.IsNullOrWhiteSpace(location)) yield return location;
        }
        foreach (var folder in new[] { Environment.SpecialFolder.ProgramFiles, Environment.SpecialFolder.ProgramFilesX86,
                     Environment.SpecialFolder.LocalApplicationData })
        {
            var root = Environment.GetFolderPath(folder);
            if (!Path.IsPathFullyQualified(root)) continue;
            if (folder == Environment.SpecialFolder.LocalApplicationData) root = Path.Combine(root, "Programs");
            yield return Path.Combine(root, "Git");
        }
        foreach (var scope in new[] { EnvironmentVariableTarget.Process, EnvironmentVariableTarget.User, EnvironmentVariableTarget.Machine })
        {
            var paths = Environment.GetEnvironmentVariable("PATH", scope) ?? "";
            foreach (var item in paths.Split(';', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries))
            {
                var bin = Path.TrimEndingDirectorySeparator(Environment.ExpandEnvironmentVariables(item.Trim('"')));
                if (!Path.IsPathFullyQualified(bin) || bin.StartsWith(@"\\", StringComparison.Ordinal)) continue;
                if (Path.GetFileName(bin).Equals("cmd", StringComparison.OrdinalIgnoreCase) ||
                    Path.GetFileName(bin).Equals("bin", StringComparison.OrdinalIgnoreCase))
                {
                    if (Path.GetDirectoryName(bin) is { } parent)
                    {
                        yield return parent;
                        if (Path.GetDirectoryName(parent) is { } root) yield return root;
                    }
                }
            }
        }
    }

    private static string? GitRoot()
    {
        foreach (var folder in GitRoots().Distinct(StringComparer.OrdinalIgnoreCase))
        {
            try
            {
                if (!Path.IsPathFullyQualified(folder) || folder.Length > 500 || folder[1] != ':' ||
                    !char.IsAsciiLetter(folder[0]) || folder.Contains(';')) continue;
                var root = Path.GetFullPath(folder);
                if (new DriveInfo(root[..3]).DriveType != DriveType.Fixed) continue;
                if (File.Exists(Path.Combine(root, "cmd", "git.exe")) &&
                    File.Exists(Path.Combine(root, "usr", "bin", "bash.exe")) &&
                    File.Exists(Path.Combine(root, "usr", "bin", "msys-2.0.dll")) &&
                    File.Exists(Path.Combine(root, "etc", "profile"))) return root;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException) {}
        }
        return null;
    }

    private static string ShellEnvironment(string? root, bool bash, string home)
    {
        var env = new SortedDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (System.Collections.DictionaryEntry item in Environment.GetEnvironmentVariables())
            if (item.Key is string key && item.Value is string value) env[key] = value;
        if (root != null)
        {
            var path = env.GetValueOrDefault("PATH", "");
            var cmd = Path.Combine(root, "cmd");
            if (bash)
            {
                string arch = Directory.Exists(Path.Combine(root, "clangarm64")) ? "CLANGARM64" :
                    Directory.Exists(Path.Combine(root, "mingw64")) ? "MINGW64" : "MINGW32";
                env["MSYSTEM"] = arch;
                env["TERM"] = "xterm-256color";
                env["COLORTERM"] = "truecolor";
                env["CHERE_INVOKING"] = "1";
                if (home.Length > 0) env.TryAdd("HOME", home);
                path = Path.Combine(root, arch.ToLowerInvariant(), "bin") + ";" + Path.Combine(root, "usr", "bin") + ";" + path;
            }
            env["PATH"] = cmd + ";" + path;
        }
        return string.Join('\0', env.Select(item => item.Key + "=" + item.Value)) + "\0\0";
    }

    internal static byte AvailableShells() => (byte)((File.Exists(PowerShell) ? 1 : 0) |
        (File.Exists(Cmd) ? 2 : 0) | (GitRoot() != null ? 8 : 0));

    private const uint PseudoConsoleAttribute = 0x00020016;
    private readonly object _gate = new();
    private nint _console = console;
    internal FileStream Input { get; } = input;
    internal FileStream Output { get; } = output;

    internal static bool CanStart()
    {
        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 17763) || !IsInteractiveDesktop()) return false;
        using var user = WindowsIdentity.GetCurrent();
        using var process = Process.GetCurrentProcess();
        return !user.IsSystem && !user.IsAnonymous && process.SessionId != 0;
    }

    internal static bool IsInteractiveDesktop()
    {
        nint desktop = OpenInputDesktop(0, false, 0x0001);
        if (desktop == 0) return false;
        try
        {
            var name = new StringBuilder(64);
            return GetUserObjectInformationW(desktop, 2, name, name.Capacity * sizeof(char), out _) &&
                string.Equals(name.ToString(), "Default", StringComparison.OrdinalIgnoreCase);
        }
        finally { CloseDesktop(desktop); }
    }

    internal static WindowsPseudoConsole Open(TerminalKind kind = TerminalKind.Default)
    {
        if (!CanStart()) throw new InvalidOperationException();
        if (kind == TerminalKind.Default)
        {
            if (File.Exists(PowerShell))
            {
                try { return Create(TerminalKind.PowerShell); }
                catch (Win32Exception) when (File.Exists(Cmd)) { }
            }
            kind = TerminalKind.Cmd;
        }
        return Create(kind);
    }

    internal static WindowsPseudoConsole OpenAdministrator(TerminalKind preferred)
    {
        if (!CanStart()) throw new InvalidOperationException();
        var helper = Path.Combine(AppContext.BaseDirectory, "tools", "terminal", "gsudo.exe");
        string expected = RuntimeInformation.ProcessArchitecture switch
        {
            Architecture.X64 => "80429DBAF959263030C87FC610C2F1052B08C63575E1DAD56CAC5E502EECB414",
            Architecture.Arm64 => "CE3C046B52A8A9C244BB4A7C9714C51AAD8CF98E9C638C35E9B4A2A8FC874833",
            _ => throw new PlatformNotSupportedException()
        };
        if ((File.GetAttributes(helper) & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException();
        using var file = new FileStream(helper, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (file.Length > 5242880 || Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(file)) != expected)
            throw new InvalidDataException();
        var kind = preferred == TerminalKind.Cmd || !File.Exists(PowerShell) ? TerminalKind.Cmd : TerminalKind.PowerShell;
        return Create(kind, helper);
    }

    private static WindowsPseudoConsole Create(TerminalKind kind, string? elevation = null)
    {
        if (!CreatePipe(out var consoleInput, out var terminalInput, 0, 0)) throw new Win32Exception();
        using (consoleInput)
        {
            SafeFileHandle? terminalOutput = null;
            SafeFileHandle? childJob = null;
            FileStream? inputStream = null;
            FileStream? outputStream = null;
            nint handle = 0;
            try
            {
                if (!CreatePipe(out terminalOutput, out var consoleOutput, 0, 0)) throw new Win32Exception();
                using (consoleOutput)
                {
                    Marshal.ThrowExceptionForHR(CreatePseudoConsole(new Coord(80, 24), consoleInput, consoleOutput, 0, out handle));
                    childJob = CreateShellProcess(handle, kind, elevation);
                }
                consoleInput.Dispose();
                inputStream = new FileStream(terminalInput, FileAccess.Write, 4096, isAsync: false);
                outputStream = new FileStream(terminalOutput, FileAccess.Read, 4096, isAsync: false);
                return new WindowsPseudoConsole(handle, childJob, inputStream, outputStream, kind);
            }
            catch
            {
                childJob?.Dispose();
                outputStream?.Dispose();
                inputStream?.Dispose();
                terminalOutput?.Dispose();
                terminalInput.Dispose();
                if (handle != 0) ClosePseudoConsole(handle);
                throw;
            }
        }
    }

    private static SafeFileHandle CreateShellProcess(nint handle, TerminalKind kind, string? elevation)
    {
        nuint length = 0;
        InitializeProcThreadAttributeList(0, 1, 0, ref length);
        if (length == 0) throw new Win32Exception();
        nint attributes = Marshal.AllocHGlobal(checked((nint)length));
        bool initialized = false;
        try
        {
            initialized = InitializeProcThreadAttributeList(attributes, 1, 0, ref length);
            if (!initialized || !UpdateProcThreadAttribute(attributes, 0, PseudoConsoleAttribute, handle,
                (nuint)IntPtr.Size, 0, 0)) throw new Win32Exception();

            string? git = elevation == null ? GitRoot() : null;
            var (executable, arguments) = kind switch
            {
                TerminalKind.PowerShell => (PowerShell, "-NoLogo -NoProfile"),
                TerminalKind.Cmd => (Cmd, "/D"),
                TerminalKind.Git when git != null => (Path.Combine(git, "usr", "bin", "bash.exe"), "--login -i"),
                _ => throw new InvalidOperationException()
            };
            if (elevation != null)
            {
                var request = new StringBuilder($"\"{elevation}\" --inline --direct \"{executable}\" {arguments}");
                return WindowsProcessJob.Start(elevation, request, Environment.SystemDirectory, attributes, standardUser: true);
            }
            var command = new StringBuilder($"\"{executable}\" {arguments}");
            string directory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return WindowsProcessJob.Start(executable, command, directory.Length == 0 ? null : directory, attributes,
                standardUser: true, environment: ShellEnvironment(git, kind == TerminalKind.Git, directory));
        }
        finally
        {
            if (initialized) DeleteProcThreadAttributeList(attributes);
            Marshal.FreeHGlobal(attributes);
        }
    }

    internal void Resize(ushort columns, ushort rows)
    {
        lock (_gate)
        {
            if (_console != 0) ResizePseudoConsole(_console,
                new Coord((short)Math.Clamp((int)columns, 2, 1000), (short)Math.Clamp((int)rows, 2, 600)));
        }
    }

    public void Dispose()
    {
        nint handle;
        lock (_gate)
        {
            handle = _console;
            _console = 0;
        }
        if (handle == 0) return;
        job.Dispose();
        Output.Dispose();
        Input.Dispose();
        ClosePseudoConsole(handle);
    }

    [StructLayout(LayoutKind.Sequential)]
    private readonly record struct Coord(short X, short Y);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern nint OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern bool GetUserObjectInformationW(nint handle, int index, StringBuilder output, int size, out int required);
    [DllImport("user32.dll")]
    private static extern bool CloseDesktop(nint desktop);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CreatePipe(out SafeFileHandle read, out SafeFileHandle write, nint security, uint size);
    [DllImport("kernel32.dll")]
    private static extern int CreatePseudoConsole(Coord size, SafeFileHandle input, SafeFileHandle output, uint flags, out nint console);
    [DllImport("kernel32.dll")]
    private static extern int ResizePseudoConsole(nint console, Coord size);
    [DllImport("kernel32.dll")]
    private static extern void ClosePseudoConsole(nint console);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool InitializeProcThreadAttributeList(nint list, int count, int flags, ref nuint size);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool UpdateProcThreadAttribute(nint list, uint flags, nuint attribute, nint value, nuint size, nint previous, nint returned);
    [DllImport("kernel32.dll")]
    private static extern void DeleteProcThreadAttributeList(nint list);
}
