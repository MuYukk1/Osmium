using System.Diagnostics;
using System.Globalization;
using Microsoft.Win32;

namespace Osmium.Core.Services;

internal static class SteamLibrary
{
    private static readonly object Gate = new();
    private static readonly EnumerationOptions Options = new()
    {
        AttributesToSkip = FileAttributes.ReparsePoint,
        IgnoreInaccessible = true,
        RecurseSubdirectories = false,
        MatchType = MatchType.Simple
    };
    private static Task<SteamSnapshot>? _scan;
    private static long _requested;

    internal static string? FindRoot()
    {
        foreach (var key in new[]
        {
            (@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath"),
            (@"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath"),
            (@"HKEY_LOCAL_MACHINE\SOFTWARE\Valve\Steam", "InstallPath"),
            ("", "")
        })
        {
            try
            {
                var candidate = key.Item1.Length == 0
                    ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Steam")
                    : Registry.GetValue(key.Item1, key.Item2, null) as string;
                if (LocalPath(candidate) is { } root && File.Exists(Path.Combine(root, "steam.exe")))
                    return root;
            }
            catch (Exception e) when (FileFailure(e)) {}
        }
        return null;
    }

    internal static string? LocalPath(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw) || raw.Length > 480 || !char.IsAsciiLetter(raw[0]) ||
            raw.Length < 3 || raw[1] != ':' || raw[2] is not ('/' or '\\') ||
            raw.AsSpan(2).IndexOf(':') >= 0 || raw.Any(char.IsControl)) return null;
        string path = Path.TrimEndingDirectorySeparator(Path.GetFullPath(raw));
        var drive = new DriveInfo(path[..3]);
        return drive.DriveType is DriveType.Fixed or DriveType.Removable ? path : null;
    }

    private static bool FileFailure(Exception e) => e is IOException or InvalidDataException or UnauthorizedAccessException
        or InvalidOperationException or ArgumentException or NotSupportedException or System.Security.SecurityException;

    private static bool Physical(string path) => (File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0;

    internal static bool IsInstalled(string directory) => Directory.Exists(directory) && Physical(directory);

    private static SteamInstallation? Discover(string client, string file)
    {
        var stem = Path.GetFileNameWithoutExtension(file);
        if (!stem.StartsWith("appmanifest_", StringComparison.OrdinalIgnoreCase)) return null;
        var id = stem["appmanifest_".Length..];
        if (!SteamShortcut.IsId(id) || !Physical(file)) return null;
        var app = SteamKeyValues.Read(file).Child("AppState");
        if (app == null || app["appid"] != id || !uint.TryParse(app["StateFlags"], out var flags) ||
            (flags & 4) == 0 || (flags & 1) != 0) return null;
        var sub = app["installdir"];
        if (sub is not { Length: > 0 and <= 240 } || sub is "." or ".." || sub.EndsWith('.') ||
            sub != sub.Trim() || sub.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return null;
        var common = Path.Combine(Path.GetDirectoryName(file)!, "common");
        var directory = Path.Combine(common, sub);
        if (!IsInstalled(common) || !IsInstalled(directory)) return null;
        string name = Clean(app["name"], 80);
        if (name.Length == 0) name = Clean(sub, 80);
        if (name.Length == 0) return null;
        var build = app["buildid"];
        if (build == null || build.Length > 16 || !build.All(char.IsAsciiDigit)) build = "";
        _ = long.TryParse(app["SizeOnDisk"], NumberStyles.None, CultureInfo.InvariantCulture, out long size);
        return new SteamInstallation(new SteamGame(id, name, build, Math.Clamp(size, 0, 9007199254740991)),
            directory, client, file);
    }

    internal static string Clean(string? text, int limit)
    {
        if (string.IsNullOrWhiteSpace(text)) return "";
        string clean = new string(text.Where(c => !char.IsControl(c) && c is not (>= '\u202a' and <= '\u202e')
            and not (>= '\u2066' and <= '\u2069')).ToArray()).Trim();
        if (clean.Length <= limit) return clean;
        return clean[..(char.IsHighSurrogate(clean[limit - 1]) ? limit - 1 : limit)];
    }

    internal static SteamSnapshot Scan(string? root)
    {
        if (root == null) return new([], false, "STEAM_MISSING");
        var client = Path.Combine(root, "steam.exe");
        var libraries = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { root };
        var games = new Dictionary<string, SteamInstallation>(StringComparer.Ordinal);
        bool partial = false;
        var watch = Stopwatch.StartNew();
        foreach (var location in new[] { "steamapps", "config" })
        {
            string vdf = Path.Combine(root, location, "libraryfolders.vdf");
            if (!File.Exists(vdf)) continue;
            try
            {
                if (!Physical(vdf)) continue;
                var folders = SteamKeyValues.Read(vdf).Child("libraryfolders");
                if (folders == null) continue;
                foreach (string value in folders.Libraries().Take(64))
                {
                    try
                    {
                        if (LocalPath(value) is { } library) libraries.Add(library);
                        else partial = true;
                    }
                    catch (Exception e) when (FileFailure(e)) { partial = true; }
                }
                break;
            }
            catch (Exception e) when (FileFailure(e)) { partial = true; }
        }
        int checkedFiles = 0;
        foreach (var location in libraries)
        {
            try
            {
                string manifests = Path.Combine(location, "steamapps");
                if (!IsInstalled(location) || !IsInstalled(manifests))
                {
                    partial = true;
                    continue;
                }
                foreach (var file in Directory.EnumerateFiles(manifests, "appmanifest_*.acf", Options))
                {
                    if (++checkedFiles > 20000 || watch.ElapsedMilliseconds > 10000)
                    {
                        partial = true;
                        break;
                    }
                    try
                    {
                        if (Discover(client, file) is { } game) games.TryAdd(game.Game.Id, game);
                    }
                    catch (Exception e) when (FileFailure(e)) { partial = true; }
                }
            }
            catch (Exception e) when (FileFailure(e)) { partial = true; }
        }
        return new(games.Values.OrderBy(x => x.Game.Name, StringComparer.CurrentCultureIgnoreCase)
            .ThenBy(x => x.Game.Id, StringComparer.Ordinal).ToArray(), partial, null);
    }

    private static Task<SteamSnapshot> SnapshotAsync(bool refresh)
    {
        lock (Gate)
        {
            long now = Environment.TickCount64;
            if (_scan is not { IsCompleted: false } && (_scan == null || _scan.IsFaulted ||
                now - _requested >= (refresh ? 1500 : 30000)))
            {
                _requested = now;
                _scan = Task.Run(() => Scan(FindRoot()));
            }
            return _scan!;
        }
    }

    internal static async Task<SteamInstallation?> ResolveAsync(string id, CancellationToken ct)
    {
        if (!SteamShortcut.IsId(id)) return null;
        var index = await SnapshotAsync(false).WaitAsync(ct).ConfigureAwait(false);
        var found = index.Items.FirstOrDefault(x => x.Game.Id == id);
        if (found == null)
        {
            index = await SnapshotAsync(true).WaitAsync(ct).ConfigureAwait(false);
            found = index.Items.FirstOrDefault(x => x.Game.Id == id);
        }
        if (found == null) return null;
        try
        {
            return await Task.Run(() => Discover(found.Client, found.Manifest), ct).ConfigureAwait(false);
        }
        catch (Exception e) when (FileFailure(e)) { return null; }
    }

    internal static async Task<SteamLibraryPage> QueryAsync(SteamQuery query, CancellationToken ct)
    {
        var index = await SnapshotAsync(query.Refresh).WaitAsync(ct).ConfigureAwait(false);
        if (index.Reason != null) return SteamLibraryPage.Failure(index.Reason);
        if (query.Action == "detail")
        {
            var entry = await ResolveAsync(query.AppId, ct).ConfigureAwait(false);
            if (entry == null) return SteamLibraryPage.Failure("STEAM_GAME_MISSING");
            var game = await SteamDetails.LoadAsync(entry, query.Language, ct).ConfigureAwait(false);
            return new([game], 1, 1);
        }
        var text = query.Query.Trim();
        var matches = index.Items.Select(x => x.Game).Where(x => text.Length == 0 ||
            x.Name.Contains(text, StringComparison.OrdinalIgnoreCase) || x.Id.Contains(text, StringComparison.Ordinal)).ToArray();
        return new(matches.Skip((query.Page - 1) * SteamLibraryPage.PageSize).Take(SteamLibraryPage.PageSize).ToArray(),
            query.Page, matches.Length, index.Partial);
    }
}
