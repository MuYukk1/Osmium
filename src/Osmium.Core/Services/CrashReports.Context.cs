namespace Osmium.Core.Services;

public enum CrashUiAction
{
    Creating,
    Opening,
    Opened,
    Activated,
    LoadingIcon,
    LoadingSplash,
    ResourceUnavailable
}

public static partial class CrashReports
{
    private static readonly Queue<(long Tick, string Name)> Trail = new(10);

    internal readonly record struct Step(string name, long ago);

    public static void TrackView(Type view, CrashUiAction action)
    {
        if (!Monitor.TryEnter(Gate)) return;
        try
        {
            if (_owner == null || _optOut || !Enum.IsDefined(action) ||
                view.Namespace is not ("Osmium.App" or "Osmium.App.Views" or "Osmium.App.Controls")) return;
            string name = view.Name + "." + action;
            if (name.Length > 110 || name.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('.' or '_'))) return;
            if (Trail.Count == 10) Trail.Dequeue();
            Trail.Enqueue((Environment.TickCount64, name));
        }
        finally { Monitor.Exit(Gate); }
    }

    private static Step[] SnapshotTrail()
    {
        long now = Environment.TickCount64;
        return Trail.Select(item => new Step(item.Name, Math.Clamp(now - item.Tick, 0, 315360000000L))).ToArray();
    }
}
