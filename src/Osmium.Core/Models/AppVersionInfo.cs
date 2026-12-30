using System.Reflection;

namespace Osmium.Core.Models;

public static class AppVersionInfo
{
    public const string MinimumSupported = "1.4.1.0";
    public const string ForkRepository = "MuYukk1/OsmiumX";
    public const string ForkRepositoryUrl = "https://github.com/MuYukk1/OsmiumX";
    public const string ForkReleasesApiUrl = "https://api.github.com/repos/MuYukk1/OsmiumX/releases/latest";
    public const string ForkLatestReleaseUrl = "https://github.com/MuYukk1/OsmiumX/releases/latest";
    private static readonly Version MinimumSupportedVersion = Version.Parse(MinimumSupported);

    public static string Current
    {
        get;
    } = ResolveVersion();

    public static string OsmiumXVersion
    {
        get;
    } = (ResolveAssemblyMetadata("OsmiumXVersion") ?? "0.1.0").TrimStart('v', 'V');

    public static string DisplayVersion => $"OsmiumX v{OsmiumXVersion} (Osmium v{Current})";

    public static string GitBranch
    {
        get;
    } = ResolveAssemblyMetadata("GitBranch") ?? "unknown";

    public static string GitCommitHash
    {
        get;
    } = ResolveAssemblyMetadata("GitCommitHash") ?? "unknown";

    public static string BuildIdentifier
    {
        get
        {
            bool hasBranch = !string.IsNullOrWhiteSpace(GitBranch) &&
                             !string.Equals(GitBranch, "unknown", StringComparison.OrdinalIgnoreCase);
            bool hasHash = !string.IsNullOrWhiteSpace(GitCommitHash) &&
                           !string.Equals(GitCommitHash, "unknown", StringComparison.OrdinalIgnoreCase);
            if (hasBranch && hasHash) return $"{GitBranch}@{GitCommitHash}";
            if (hasBranch) return GitBranch;
            if (hasHash) return GitCommitHash;
            return "unknown";
        }
    }

    public static Version? ParseFourPart(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        string trimmed = raw.Trim().TrimStart('v', 'V');
        string core = trimmed.Split('+', '-')[0].Trim();
        if (!Version.TryParse(core, out var parsed)) return null;
        return new Version(
            parsed.Major,
            Math.Max(0, parsed.Minor),
            Math.Max(0, parsed.Build),
            Math.Max(0, parsed.Revision));
    }

    public static bool IsVersionSupported(string? raw)
    {
        var normalized = ParseFourPart(raw);
        return normalized != null && normalized >= MinimumSupportedVersion;
    }

    private static string ResolveVersion()
    {
        var asm = Assembly.GetEntryAssembly() ?? typeof(AppVersionInfo).Assembly;
        string? infoVer = asm.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
        var parsedInfo = ParseFourPart(infoVer);
        if (parsedInfo != null)
        {
            return $"{parsedInfo.Major}.{parsedInfo.Minor}.{parsedInfo.Build}.{parsedInfo.Revision}";
        }

        Version? v = asm.GetName().Version;
        if (v != null)
        {
            return $"{v.Major}.{Math.Max(0, v.Minor)}.{Math.Max(0, v.Build)}.{Math.Max(0, v.Revision)}";
        }

        return MinimumSupported;
    }

    private static string? ResolveAssemblyMetadata(string key)
    {
        Assembly?[] candidates = [Assembly.GetEntryAssembly(), typeof(AppVersionInfo).Assembly];
        foreach (var asm in candidates)
        {
            if (asm == null) continue;
            foreach (var attr in asm.GetCustomAttributes<AssemblyMetadataAttribute>())
            {
                if (string.Equals(attr.Key, key, StringComparison.Ordinal) &&
                    !string.IsNullOrWhiteSpace(attr.Value))
                {
                    return attr.Value.Trim();
                }
            }
        }

        return null;
    }
}
