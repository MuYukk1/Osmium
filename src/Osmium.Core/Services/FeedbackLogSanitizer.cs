using System.Net;
using System.Net.Sockets;
using System.Text.RegularExpressions;

namespace Osmium.Core.Services;

internal static partial class FeedbackLogSanitizer
{
    public static string RemovePublicIpAddresses(string source) => AddressPattern().Replace(source, match =>
    {
        if (!IPAddress.TryParse(match.Value, out var address) || !IsPublic(address)) return match.Value;
        int start = Math.Max(0, match.Index - 48);
        if (address.AddressFamily == AddressFamily.InterNetwork &&
            VersionPrefix().IsMatch(source.AsSpan(start, match.Index - start))) return match.Value;
        return "[public IP removed]";
    });

    private static bool IsPublic(IPAddress address)
    {
        ReadOnlySpan<byte> bytes = address.GetAddressBytes();
        if (bytes.Length == 16)
        {
            bool mapped = address.IsIPv4MappedToIPv6 || !bytes[..12].ContainsAnyExcept((byte)0);
            bool translated = bytes[..4] is [0, 0x64, 0xff, 0x9b] && !bytes[4..12].ContainsAnyExcept((byte)0);
            if (!mapped && !translated)
            {
                int first = bytes[0] << 8 | bytes[1];
                int second = bytes[2] << 8 | bytes[3];
                return (first & 0xe000) == 0x2000 &&
                    !(first == 0x2001 && (second == 0xdb8 || (second & 0xfff0) == 0x10)) &&
                    !(first == 0x3fff && second < 0x1000);
            }
            bytes = bytes[12..];
        }
        byte a = bytes[0], b = bytes[1], c = bytes[2], d = bytes[3];
        return a is not (0 or 10 or 127) && a < 224 &&
            !(a == 100 && b is >= 64 and <= 127) && !(a == 169 && b == 254) &&
            !(a == 172 && b is >= 16 and <= 31) && !(a == 192 && b == 168) &&
            !(a == 192 && b == 0 && (c == 2 || (c == 0 && d is not (9 or 10)))) &&
            !(a == 192 && b == 88 && c == 99) &&
            !(a == 198 && (b is 18 or 19 || (b == 51 && c == 100))) &&
            !(a == 203 && b == 0 && c == 113);
    }

    [GeneratedRegex(@"(?<![0-9a-z_])(?=[0-9a-f]|::)(?:[0-9a-f]{0,4}:){2,8}(?:(?:[0-9]{1,3}\.){3}[0-9]{1,3}|[0-9a-f]{0,4})(?![0-9a-f:]|\.[0-9])|(?<![0-9])(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?![0-9]|\.[0-9])", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex AddressPattern();

    [GeneratedRegex(@"(?:\b(?:[a-z0-9_]*version|ver|build|osmium|v)|版本号?)[""' \t:=/-]{0,8}\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex VersionPrefix();
}
