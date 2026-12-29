using System.Text;

namespace Osmium.Core.Services;

internal sealed class SteamKeyValues
{
    private readonly Dictionary<string, string> _values = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, SteamKeyValues> _children = new(StringComparer.OrdinalIgnoreCase);

    internal string? this[string key] => _values.GetValueOrDefault(key);
    internal SteamKeyValues? Child(string key) => _children.GetValueOrDefault(key);

    public IEnumerable<string> Libraries()
    {
        foreach (var (key, value) in _values)
            if (key.All(char.IsAsciiDigit)) yield return value;
        foreach (var (key, folder) in _children)
            if (key.All(char.IsAsciiDigit) && folder["path"] is { Length: > 0 } path) yield return path;
    }

    public static SteamKeyValues Read(string path)
    {
        using var source = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        if (source.Length is <= 0 or > 2097152) throw new InvalidDataException();
        var bytes = new byte[(int)source.Length];
        source.ReadExactly(bytes);
        return new Parser(new UTF8Encoding(false, true).GetString(bytes).TrimStart('\uFEFF')).Block(0);
    }

    private sealed class Parser(string text)
    {
        private int _position;
        private int _tokens;

        private void Skip()
        {
            while (_position < text.Length)
            {
                if (char.IsWhiteSpace(text[_position])) { _position++; continue; }
                if (text[_position] != '/' || _position + 1 >= text.Length || text[_position + 1] != '/') break;
                int newline = text.IndexOf('\n', _position + 2);
                _position = newline < 0 ? text.Length : newline + 1;
            }
        }

        private string Word()
        {
            if (++_tokens > 150000 || _position >= text.Length) throw new InvalidDataException();
            if (text[_position] != '"')
            {
                int start = _position;
                while (_position < text.Length && !char.IsWhiteSpace(text[_position]) &&
                       text[_position] is not ('{' or '}' or '"')) _position++;
                if (_position == start || _position - start > 4096) throw new InvalidDataException();
                return text[start.._position];
            }
            _position++;
            var value = new StringBuilder();
            while (_position < text.Length && value.Length <= 4096)
            {
                char c = text[_position++];
                if (c == '"') return value.ToString();
                if (c == '\\' && _position < text.Length && text[_position] is '\\' or '"') c = text[_position++];
                value.Append(c);
            }
            throw new InvalidDataException();
        }

        public SteamKeyValues Block(int depth)
        {
            if (depth > 20) throw new InvalidDataException();
            var node = new SteamKeyValues();
            while (true)
            {
                Skip();
                if (_position >= text.Length)
                {
                    if (depth != 0) throw new InvalidDataException();
                    return node;
                }
                if (text[_position] == '}')
                {
                    if (depth == 0) throw new InvalidDataException();
                    _position++;
                    return node;
                }
                string key = Word();
                Skip();
                if (_position < text.Length && text[_position] == '{')
                {
                    _position++;
                    node._children[key] = Block(depth + 1);
                }
                else node._values[key] = Word();
            }
        }
    }
}
