using System.Globalization;
using Osmium.App.Services;
using Osmium.Core.Interop;

namespace Osmium.App.Views;

public sealed partial class GamepadMapperPage
{
    private static readonly Dictionary<string, string> FactoryMappings = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, string> _appliedMappings = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<string> _extraMappingFields = [];

    private static bool AxisToken(string token, out int index, out int half, out bool reversed)
    {
        index = -1;
        half = token.StartsWith('+') ? 1 : token.StartsWith('-') ? -1 : 0;
        reversed = token.EndsWith('~');
        int prefix = half == 0 ? 0 : 1;
        int length = token.Length - prefix - (reversed ? 1 : 0);
        return length >= 2 && token[prefix] == 'a' &&
            int.TryParse(token.AsSpan(prefix + 1, length - 1), NumberStyles.None, CultureInfo.InvariantCulture, out index);
    }

    private static bool Overlaps(string a, string b) =>
        AxisToken(a, out int x, out int xSide, out _) && AxisToken(b, out int y, out int ySide, out _) &&
        x == y && (xSide == 0 || ySide == 0 || xSide == ySide);

    private static bool ValidInput(string token, OsmiumGamepadInfo pad)
    {
        if (AxisToken(token, out int axis, out _, out _)) return axis >= 0 && axis < pad.AxisCount;
        if (token.StartsWith('b') && int.TryParse(token.AsSpan(1), NumberStyles.None, CultureInfo.InvariantCulture, out int button))
            return button >= 0 && button < pad.ButtonCount;
        return token.Length == 4 && token[0] == 'h' && char.IsAsciiDigit(token[1]) && token[1] - '0' < pad.HatCount &&
            token[2] == '.' && token[3] is '1' or '2' or '4' or '8';
    }

    private bool ParseBindings(string text, OsmiumGamepadInfo pad, bool validate,
        out Dictionary<string, string> bindings, out List<string> extra, out string error)
    {
        bindings = new(StringComparer.Ordinal);
        extra = [];
        error = "Gamepad_ApplyFail";
        if (text.Length > 4096 || text.Any(char.IsControl)) return false;
        var fields = text.Split(',', StringSplitOptions.TrimEntries);
        if (fields.Length < 3 || fields[1].Length == 0) return false;
        if (!string.Equals(fields[0], pad.Guid, StringComparison.OrdinalIgnoreCase))
        {
            error = "Gamepad_MappingDeviceMismatch";
            return false;
        }
        foreach (var field in fields.Skip(2))
        {
            if (field.Length == 0) continue;
            int sep = field.IndexOf(':');
            if (sep <= 0) return false;
            var key = field[..sep].Trim().ToLowerInvariant();
            var token = field[(sep + 1)..].Trim();
            if (key == "platform")
            {
                if (!token.Equals("Windows", StringComparison.OrdinalIgnoreCase)) return false;
                continue;
            }
            if (!_partButtons.ContainsKey(key))
            {
                if (validate && key is not ("type" or "crc" or "hint" or "sdk>=" or "sdk<=" or "face" or "name") &&
                    !((key.StartsWith("misc", StringComparison.Ordinal) || key.Contains("paddle", StringComparison.Ordinal) ||
                      key == "touchpad" || ((key.StartsWith('+') || key.StartsWith('-')) && IsAxisTarget(key[1..]))) &&
                      ValidInput(token, pad))) return false;
                extra.Add(field);
                continue;
            }
            if (token.Length == 0) continue;
            if (validate && !ValidInput(token, pad)) return false;
            if (!bindings.TryAdd(key, token)) return false;
            if (IsAxisTarget(key) && bindings.Any(x => x.Key != key && IsAxisTarget(x.Key) && Overlaps(token, x.Value)))
            {
                error = "Gamepad_AxisConflict";
                return false;
            }
        }
        return true;
    }

    private void DisplayBindings(Dictionary<string, string> bindings, List<string> extra)
    {
        _bindings.Clear();
        foreach (var pair in bindings) _bindings[pair.Key] = pair.Value;
        _extraMappingFields.Clear();
        _extraMappingFields.AddRange(extra);
        _lastVisualStates.Clear();
        UpdateAllBindingLabels();
        RebuildMappingString();
        if (GetSelectedGamepad() is { } pad && App.Engine.PollGamepad(pad, out var raw, out var mapped))
            UpdateDiagramVisuals(raw, raw.Connected != 0, mapped);
        else UpdateDiagramVisuals(default, false);
    }

    private string FormatMapping(OsmiumGamepadInfo pad, Dictionary<string, string> bindings, IEnumerable<string> extra)
    {
        var name = string.IsNullOrWhiteSpace(pad.Name) ? "Controller" : pad.Name.Replace(',', ' ');
        var tokens = bindings.Select(kv => $"{kv.Key}:{kv.Value}").Concat(extra).Append("platform:Windows");
        return $"{pad.Guid},{name},{string.Join(",", tokens)},";
    }

    private string FallbackMapping(OsmiumGamepadInfo pad)
    {
        bool xinput = pad.Name?.Contains("XInput", StringComparison.OrdinalIgnoreCase) == true ||
            (pad.Guid is { Length: 32 } guid && guid.AsSpan(28, 2).SequenceEqual("78"));
        var map = DefaultXboxLayout.ToDictionary(x => x.Key, x => x.DefaultToken);
        if (xinput)
        {
            map["lefttrigger"] = "a2";
            map["rightx"] = "a3";
            map["righty"] = "a4";
            map["guide"] = "b10";
            map["leftstick"] = "b8";
            map["rightstick"] = "b9";
        }
        foreach (var key in map.Keys.ToArray()) if (!ValidInput(map[key], pad)) map.Remove(key);
        return FormatMapping(pad, map, []);
    }

    private void LoadSelectedMapping()
    {
        CancelListening(updateStatus: true);
        SetStatusMessage(string.Empty);
        Array.Clear(_baselineAxes);
        if (GetSelectedGamepad() is not { } pad)
        {
            DisplayBindings(new(), []);
            return;
        }
        var text = App.Engine.GetGamepadMapping(pad.InstanceId) ?? _appliedMappings.GetValueOrDefault(pad.Guid);
        if (text == null || !ParseBindings(text, pad, false, out var bindings, out var extra, out _))
        {
            text = FallbackMapping(pad);
            if (!ParseBindings(text, pad, false, out bindings, out extra, out _)) return;
        }
        FactoryMappings.TryAdd(pad.Guid, text);
        DisplayBindings(bindings, extra);
    }

    private bool ApplyMapping(string text)
    {
        if (GetSelectedGamepad() is not { } pad) return false;
        if (!ParseBindings(text, pad, true, out var bindings, out var extra, out string error))
        {
            SetStatusMessage(LocalizationService.GetString(error));
            return false;
        }
        var canonical = FormatMapping(pad, bindings, extra);
        if (!App.Engine.PollGamepad(pad, out _, out _) || !App.Engine.AddGamepadMapping(canonical))
        {
            SetStatusMessage(LocalizationService.GetString("Gamepad_ApplyFail"));
            return false;
        }
        var effective = App.Engine.GetGamepadMapping(pad.InstanceId);
        if (effective != null)
        {
            if (!ParseBindings(effective, pad, false, out var actual, out var metadata, out _) ||
                actual.Count != bindings.Count || bindings.Any(pair => actual.GetValueOrDefault(pair.Key) != pair.Value))
            {
                LoadSelectedMapping();
                SetStatusMessage(LocalizationService.GetString("Gamepad_ApplyFail"));
                return false;
            }
            extra = metadata;
        }
        _appliedMappings[pad.Guid] = canonical;
        DisplayBindings(bindings, extra);
        return true;
    }

    private bool AssignBinding(string key, string? value)
    {
        if (GetSelectedGamepad() is not { } pad) return false;
        var next = new Dictionary<string, string>(_bindings, StringComparer.Ordinal);
        next.Remove(key, out var previous);
        if (value != null)
        {
            if (IsAxisTarget(key))
            {
                var conflicts = next.Where(x => IsAxisTarget(x.Key) && Overlaps(x.Value, value)).ToArray();
                if (conflicts.Length == 1 && previous != null && !Overlaps(previous, value))
                    next[conflicts[0].Key] = previous;
            }
            next[key] = value;
        }
        return ApplyMapping(FormatMapping(pad, next, _extraMappingFields));
    }
}
