using System.Globalization;
using System.Text.Json.Serialization;

namespace Osmium.Core.Services;

public sealed record SteamQuery(string Action, string AppId = "", int Page = 1, string Query = "", bool Refresh = false, string Language = "zh");

public sealed record SteamGame(
    string Id, string Name, string Build, long Size, string? Version = null,
    string? Description = null, string? Publisher = null, bool? Workshop = null,
    string? Icon = null, string? Hero = null)
{
    [JsonIgnore] public string Shortcut => "steam:" + Id;
}

public sealed record SteamLibraryPage(
    SteamGame[] Games, int Page, int Total, bool Partial = false, string? Reason = null)
{
    public const int PageSize = 40;
    public static SteamLibraryPage Failure(string reason) => new([], 1, 0, Reason: reason);
}

public sealed record SteamPreference(string Id, string Name, string Mode);

public sealed record SteamPreferences(string Global, SteamPreference[] Entries)
{
    public static SteamPreferences Default { get; } = new("ask", []);

    public string GetChoice(string id) =>
        Entries.FirstOrDefault(entry => entry.Id == id)?.Mode ?? "inherit";

    public string Resolve(string id) => GetChoice(id) is "inherit" ? Global : GetChoice(id);
}

public static class SteamShortcut
{
    public static bool IsId(string? id) => id is { Length: > 0 and <= 10 } && id[0] != '0' &&
        id != "228980" && id.All(char.IsAsciiDigit) &&
        uint.TryParse(id, NumberStyles.None, CultureInfo.InvariantCulture, out _);

    public static string? GetId(string? path) => path?.StartsWith("steam:", StringComparison.Ordinal) == true &&
        IsId(path[6..]) ? path[6..] : null;

    public static bool IsChoice(string? choice) => choice is "online" or "offline";
}

internal sealed record SteamInstallation(SteamGame Game, string Directory, string Client, string Manifest);
internal sealed record SteamSnapshot(SteamInstallation[] Items, bool Partial, string? Reason);
