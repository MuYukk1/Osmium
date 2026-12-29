using System.Buffers.Binary;
using System.Numerics;

namespace Osmium.Core.Network;

public enum InkTool : byte { Pencil = 1, Watercolor, Crayon, Arrow, Rectangle, Oval, Erase }

public sealed class InkStroke(InkTool tool, byte color, byte width)
{
    public InkTool Tool { get; } = tool;
    public byte Color { get; } = color;
    public byte Width { get; } = width;
    internal List<Vector2> Samples { get; } = [];
    public IReadOnlyList<Vector2> Points => Samples;

    public bool Hit(Vector2 point, Vector2 extent)
    {
        var a = Samples[0] * extent;
        var b = Samples[^1] * extent;
        var p = point * extent;
        if (Tool is InkTool.Oval or InkTool.Rectangle)
        {
            Vector2 delta = Vector2.Abs(p - (a + b) / 2) - Vector2.Abs(b - a) / 2;
            return delta.X <= 10 && delta.Y <= 10;
        }
        foreach (var sample in Samples)
        {
            b = sample * extent;
            var segment = b - a;
            var t = Math.Clamp(Vector2.Dot(p - a, segment) / Math.Max(.001f, segment.LengthSquared()), 0, 1);
            if (Vector2.Distance(p, a + segment * t) <= Width + 12) return true;
            a = b;
        }
        return false;
    }
}

public sealed class InkBoard(Action<byte[]> transmit)
{
    private const int MaxLines = 64, MaxPoints = 192;
    private readonly List<InkStroke> _lines = [];
    private readonly Stack<InkStroke> _redo = [];
    private InkStroke? _drawing;
    private int _rotate, _retry;
    private long _nextRefresh;
    private uint _sequence;
    private bool _pending;
    public static ReadOnlySpan<uint> Palette => [0xff465b, 0xff922b, 0xffda45, 0x23cc85, 0x30c9f3, 0x4385ff, 0xa578ff, 0xffffff];
    public IReadOnlyList<InkStroke> Lines => _lines;
    public InkTool Tool { get; set; } = InkTool.Pencil;
    public byte Color { get; set; }
    public byte Width { get; set; } = 4;
    public bool Shared { get; private set; } = true;
    public bool CanRedo => _redo.Count > 0;
    public bool Pending => _pending || _retry > 0;

    public void ChangeVisibility()
    {
        End();
        Shared = !Shared;
        Flush(all: true);
    }

    public void Begin(Vector2 point, Vector2 size)
    {
        if (!float.IsFinite(point.X) || !float.IsFinite(point.Y) || Color >= Palette.Length ||
            Width is 0 or > 16 || !Enum.IsDefined(Tool)) return;
        point = Vector2.Clamp(point, Vector2.Zero, Vector2.One);
        _drawing = null;
        _redo.Clear();
        if (Tool == InkTool.Erase)
        {
            int i = _lines.FindLastIndex(line => line.Hit(point, size));
            if (i < 0) return;
            _redo.Push(_lines[i]);
            _lines.RemoveAt(i);
            Flush(all: true);
            return;
        }
        var line = _drawing = new InkStroke(Tool, Color, Width);
        line.Samples.Add(point);
        if ((byte)Tool >= (byte)InkTool.Arrow) line.Samples.Add(point);
        bool full = _lines.Count >= MaxLines;
        if (full) _lines.RemoveAt(0);
        _lines.Add(line);
        if (Shared) Flush(full);
    }

    public void Move(Vector2 point, Vector2 size)
    {
        if (_drawing is not { } line || !float.IsFinite(point.X) || !float.IsFinite(point.Y)) return;
        point = Vector2.Clamp(point, Vector2.Zero, Vector2.One);
        var samples = line.Samples;
        if (((samples[^1] - point) * size).LengthSquared() < 1) return;
        if ((byte)line.Tool >= (byte)InkTool.Arrow) samples[1] = point;
        else
        {
            if (samples.Count >= MaxPoints)
            {
                for (var i = 2; i < MaxPoints; i += 2) samples[i / 2] = samples[i];
                samples.RemoveRange(MaxPoints / 2, MaxPoints / 2);
            }
            samples.Add(point);
        }
        _pending = Shared;
    }

    public void End()
    {
        if (_drawing == null) return;
        _drawing = null;
        if (Shared) Flush();
    }

    public void Undo()
    {
        End();
        if (_lines.Count == 0) return;
        _redo.Push(_lines[^1]);
        _lines.RemoveAt(_lines.Count - 1);
        Flush();
    }

    public void Redo()
    {
        End();
        if (!_redo.TryPop(out var line)) return;
        _lines.Add(line);
        Flush();
    }

    public void Clear()
    {
        _drawing = null;
        _lines.Clear();
        _redo.Clear();
        Flush();
    }

    public void Tick(long now)
    {
        if (_pending) Flush();
        if (now < _nextRefresh) return;
        _nextRefresh = now + 320;
        if (!Shared || _lines.Count == 0)
        {
            if (_retry > 0) { _retry--; Send(-1); }
            return;
        }
        int count = Math.Min(4, (_lines.Count + 5) / 6);
        for (var i = 0; i < count; i++)
        {
            _rotate %= _lines.Count;
            Send(_rotate++);
        }
    }

    private void Flush(bool all = false)
    {
        _pending = false;
        if (!Shared || _lines.Count == 0)
        {
            _retry = 2;
            Send(-1);
            return;
        }
        _retry = 0;
        if (all)
        {
            _rotate = 0;
            for (var i = 0; i < _lines.Count; ++i) Send(i);
        }
        else Send(_lines.Count - 1);
    }

    private void Send(int index)
    {
        InkStroke? line = index < 0 ? null : _lines[index];
        var packet = new byte[16 + (line?.Points.Count ?? 0) * 4];
        BinaryPrimitives.WriteUInt32BigEndian(packet, 0xf7494e01);
        if (unchecked(++_sequence) == 0) _sequence = 1;
        BinaryPrimitives.WriteUInt32LittleEndian(packet.AsSpan(4), _sequence);
        if (line != null)
        {
            packet[8] = (byte)_lines.Count;
            packet[9] = (byte)index;
            packet[10] = (byte)line.Tool;
            packet[11] = line.Color;
            packet[12] = line.Width;
            for (var i = 0; i < line.Points.Count; ++i)
            {
                Vector2 p = line.Points[i] * ushort.MaxValue;
                BinaryPrimitives.WriteUInt16LittleEndian(packet.AsSpan(16 + i * 4), (ushort)MathF.Round(p.X));
                BinaryPrimitives.WriteUInt16LittleEndian(packet.AsSpan(18 + i * 4), (ushort)MathF.Round(p.Y));
            }
        }
        transmit(packet);
    }
}
