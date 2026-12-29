using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Network;
using System.Numerics;
using Windows.Foundation;
using Windows.UI;
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private InkBoard? _ink;
    private DispatcherTimer? _inkTimer;
    private uint? _inkPointer;
    private bool _inkActive;
    private volatile bool _inkDrawing;
    private Rect _inkRect;
    private int _inkRotation;
    private int _inkScreen;
    private readonly Dictionary<string, Button> _inkButtons = [];
    private readonly Dictionary<InkStroke, Canvas> _inkPaths = [];
    private static string InkText(string key) => LocalizationService.GetString("Ink_" + key);
    private static SolidColorBrush InkBrush(uint color, byte alpha = 255) =>
        new(Color.FromArgb(alpha, (byte)(color >> 16), (byte)(color >> 8), (byte)color));

    private void SendInk(byte[] packet)
    {
        var client = Volatile.Read(ref _clientHandle);
        if (!_isClosed && !_remoteSessionEnded && client != IntPtr.Zero)
            NativeMethods.Osmium_ClientSendAuxData(client, packet, packet.Length);
    }

    private void StartInk_Click(object sender, RoutedEventArgs e)
    {
        if (_isClosed || _remoteSessionEnded || _clientHandle == IntPtr.Zero) return;
        _ink ??= new InkBoard(SendInk);
        if (_inkTimer == null)
        {
            _inkTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(32) };
            _inkTimer.Tick += InkTimer_Tick;
            BuildInkToolbar();
        }
        _inkActive = true;
        _inkScreen = _hostStatus.ActiveDisplayIndex;
        InkDock.Visibility = InkLayer.Visibility = Visibility.Visible;
        _inkTimer.Start();
        SetInkDrawing(true);
        UpdateInkViewport();
    }

    private void SetInkDrawing(bool drawing)
    {
        _inkPointer = null;
        InkLayer.ReleasePointerCaptures();
        _ink?.End();
        if (drawing)
        {
            ReleaseHeldRemoteInput(includeKeys: true);
            ReleaseCursorCapture(manualPause: false);
        }
        _inkDrawing = drawing;
        InkLayer.IsHitTestVisible = drawing;
        if (!_isClosed && !_remoteSessionEnded)
        {
            if (!drawing) VideoInputSurface.Focus(FocusState.Programmatic);
            SyncKeyboardHookAndCursorCapture();
        }
        UpdateInkButtons();
    }

    private void StopInk(bool closing)
    {
        if (_ink == null) return;
        _inkActive = false;
        _inkDrawing = false;
        _inkPointer = null;
        _ink.Clear();
        _inkPaths.Clear();
        InkLayer.Children.Clear();
        InkLayer.ReleasePointerCaptures();
        InkLayer.Visibility = InkDock.Visibility = Visibility.Collapsed;
        if (closing) _inkTimer?.Stop();
        else SetInkDrawing(false);
    }

    private void InkTimer_Tick(object? sender, object e)
    {
        if (_ink == null || _isClosed || _remoteSessionEnded)
        {
            _inkTimer?.Stop();
            return;
        }
        if (_inkActive)
        {
            if (_inkScreen != _hostStatus.ActiveDisplayIndex || _hostStatus.RequiresSecureDesktopInput)
            {
                StopInk(false);
                return;
            }
            UpdateInkViewport();
        }
        _ink.Tick(Environment.TickCount64);
        if (!_inkActive && !_ink.Pending) _inkTimer?.Stop();
    }

    private void UpdateInkViewport()
    {
        var rect = CurrentVideoViewportDip();
        if (rect.Equals(_inkRect) && _inkRotation == _viewQuarterTurns) return;
        _inkRect = rect;
        _inkRotation = _viewQuarterTurns;
        InkLayer.Clip = new RectangleGeometry { Rect = rect };
        RedrawInk();
    }

    private void BuildInkToolbar()
    {
        Button Add(string key, string glyph, Action command)
        {
            var button = new Button
            {
                Content = new FontIcon { FontFamily = new FontFamily("Segoe MDL2 Assets"), Glyph = glyph, FontSize = 17 },
                Foreground = InkBrush(0xffffff),
                Background = InkBrush(0, 0),
                BorderThickness = new Thickness(0),
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(17),
                Width = 34,
                Height = 34,
                IsTabStop = false
            };
            button.Click += (_, _) => command();
            InkCaption(button, key);
            InkActions.Children.Add(button);
            _inkButtons.Add(key, button);
            return button;
        }
        void Choose(InkTool tool)
        {
            _ink!.End();
            _ink.Tool = tool;
            SetInkDrawing(true);
        }
        Add("Through", "\uE7C9", () => SetInkDrawing(!_inkDrawing));
        Add("Pencil", "\uE70F", () => Choose(InkTool.Pencil));
        Add("Watercolor", "\uE790", () => Choose(InkTool.Watercolor));
        Add("Crayon", "\uED63", () => Choose(InkTool.Crayon));
        Add("Arrow", "\uE72A", () => Choose(InkTool.Arrow));
        Add("Rectangle", "\uE739", () => Choose(InkTool.Rectangle));
        Add("Oval", "\uEA3A", () => Choose(InkTool.Oval));
        Add("Erase", "\uE75C", () => Choose(InkTool.Erase));
        var palette = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        var swatches = new Flyout { Content = palette };
        for (byte i = 0; i < InkBoard.Palette.Length; ++i)
        {
            byte index = i;
            var swatch = new Button
            {
                Width = 30,
                Height = 30,
                CornerRadius = new CornerRadius(15),
                BorderThickness = new Thickness(1),
                Background = InkBrush(InkBoard.Palette[index])
            };
            AutomationProperties.SetName(swatch, InkText("Color") + " " + (i + 1));
            swatch.Click += (_, _) =>
            {
                _ink!.Color = index;
                swatches.Hide();
                UpdateInkButtons();
            };
            palette.Children.Add(swatch);
        }
        Add("Color", "\uEA3B", () => { }).Flyout = swatches;
        var sizes = new StackPanel { MinWidth = 156, Spacing = 7 };
        var slider = new Slider { Minimum = 1, Maximum = 16, StepFrequency = 1, Value = _ink!.Width };
        slider.ValueChanged += (_, args) => _ink.Width = (byte)args.NewValue;
        sizes.Children.Add(new TextBlock { Text = InkText("Width") });
        sizes.Children.Add(slider);
        Add("Width", "\uE8A4", () => { }).Flyout = new Flyout { Content = sizes };
        Add("Undo", "\uE7A7", () => { _ink.Undo(); RedrawInk(); });
        Add("Redo", "\uE7A6", () => { _ink.Redo(); RedrawInk(); });
        Add("Clear", "\uE74D", () => { _ink.Clear(); RedrawInk(); });
        Add("Shared", "\uE890", () => { _ink.ChangeVisibility(); UpdateInkButtons(); });
        Add("Move", "\uE8CB", () =>
            InkDock.VerticalAlignment = InkDock.VerticalAlignment == VerticalAlignment.Top
                ? VerticalAlignment.Bottom : VerticalAlignment.Top);
        Add("Close", "\uE711", () => StopInk(false));
    }

    private static void InkCaption(Button button, string key)
    {
        var text = InkText(key);
        ToolTipService.SetToolTip(button, text);
        AutomationProperties.SetName(button, text);
    }

    private void UpdateInkButtons()
    {
        if (_ink == null || _inkButtons.Count == 0) return;
        foreach (InkTool tool in Enum.GetValues<InkTool>())
            _inkButtons[tool.ToString()].Background = InkBrush(0x465673, _inkDrawing && _ink.Tool == tool ? (byte)255 : (byte)0);
        _inkButtons["Undo"].IsEnabled = _inkButtons["Clear"].IsEnabled = _ink.Lines.Count > 0;
        _inkButtons["Redo"].IsEnabled = _ink.CanRedo;
        _inkButtons["Color"].Foreground = InkBrush(InkBoard.Palette[_ink.Color]);
        _inkButtons["Through"].Background = InkBrush(0x207659, _inkDrawing ? (byte)0 : (byte)255);
        InkCaption(_inkButtons["Through"], _inkDrawing ? "Through" : "Draw");
        InkCaption(_inkButtons["Shared"], _ink.Shared ? "Shared" : "Private");
        _inkButtons["Shared"].Foreground = InkBrush(_ink.Shared ? 0x82dcffu : 0xffffffu);
        ((FontIcon)_inkButtons["Shared"].Content).Glyph = _ink.Shared ? "\uE890" : "\uED1A";
    }

    private Vector2 InkPosition(PointerRoutedEventArgs e)
    {
        var point = e.GetCurrentPoint(InkLayer).Position;
        var (x, y) = MapToVideo(point.X, point.Y, _inkRect);
        return new Vector2(x, y);
    }

    private Vector2 InkExtent => new((float)_inkRect.Width, (float)_inkRect.Height);

    private void InkLayer_Pressed(object sender, PointerRoutedEventArgs e)
    {
        if (!_inkDrawing || _ink == null || _inkPointer != null || DisplayTransitionBlocksPointer) return;
        e.Handled = true;
        var sample = e.GetCurrentPoint(InkLayer);
        if (sample.Properties.IsRightButtonPressed) { SetInkDrawing(false); return; }
        if (!InkLayer.CapturePointer(e.Pointer)) return;
        _inkPointer = e.Pointer.PointerId;
        _ink.Begin(InkPosition(e), InkExtent);
        RedrawInk();
    }

    private void InkLayer_Moved(object sender, PointerRoutedEventArgs e)
    {
        if (_inkPointer != e.Pointer.PointerId || _ink == null) return;
        e.Handled = true;
        _ink.Move(InkPosition(e), InkExtent);
        if (_ink.Tool != InkTool.Erase && _ink.Lines.Count != 0) DrawInkStroke(_ink.Lines[^1]);
    }

    private void InkLayer_Released(object sender, PointerRoutedEventArgs e)
    {
        if (_inkPointer != e.Pointer.PointerId) return;
        InkLayer_Moved(sender, e);
        InkLayer_Cancelled(sender, e);
        InkLayer.ReleasePointerCapture(e.Pointer);
    }

    private void InkLayer_Cancelled(object sender, PointerRoutedEventArgs e)
    {
        if (_inkPointer != e.Pointer.PointerId) return;
        _inkPointer = null;
        _ink?.End();
        e.Handled = true;
    }

    private void RedrawInk()
    {
        _inkPaths.Clear();
        InkLayer.Children.Clear();
        if (_ink != null) foreach (var line in _ink.Lines) DrawInkStroke(line);
        UpdateInkButtons();
    }

    private void DrawInkStroke(InkStroke line)
    {
        if (!_inkPaths.TryGetValue(line, out var canvas))
        {
            canvas = new Canvas { IsHitTestVisible = false };
            _inkPaths[line] = canvas;
            InkLayer.Children.Add(canvas);
        }
        canvas.Children.Clear();
        Point Project(Vector2 p)
        {
            var (u, v) = RotateCoordinates(p.X, p.Y, _inkRotation);
            return new Point(_inkRect.X + u * _inkRect.Width, _inkRect.Y + v * _inkRect.Height);
        }
        uint rgb = InkBoard.Palette[line.Color];
        var scale = Math.Max(.4, Math.Min(_inkRect.Width, _inkRect.Height) / 900);
        var width = line.Width * scale;
        var points = line.Points.Select(Project).ToList();
        var a = points[0];
        var b = points[^1];
        if (line.Tool is InkTool.Rectangle or InkTool.Oval)
        {
            Shape shape = line.Tool == InkTool.Oval ? new Ellipse() : new Rectangle();
            shape.Stroke = InkBrush(rgb);
            shape.StrokeThickness = width;
            shape.Width = Math.Max(width, Math.Abs(a.X - b.X) + width);
            shape.Height = Math.Max(width, Math.Abs(a.Y - b.Y) + width);
            Canvas.SetLeft(shape, Math.Min(a.X, b.X) - width / 2);
            Canvas.SetTop(shape, Math.Min(a.Y, b.Y) - width / 2);
            canvas.Children.Add(shape);
            return;
        }
        if (line.Tool == InkTool.Arrow)
        {
            double angle = Math.Atan2(b.Y - a.Y, b.X - a.X);
            double tip = Math.Min(Math.Sqrt(Math.Pow(b.X-a.X, 2) + Math.Pow(b.Y-a.Y, 2)) * .55, width * 3 + 10 * scale);
            foreach (var theta in new[] { angle - .58, angle + .58 })
            {
                points.Add(new Point(b.X - tip * Math.Cos(theta), b.Y - tip * Math.Sin(theta)));
                points.Add(b);
            }
        }
        if (points.Count == 1) points.Add(new Point(a.X + .1, a.Y + .1));
        void Stroke(double thickness, byte alpha)
        {
            var path = new Polyline
            {
                Stroke = InkBrush(rgb, alpha), StrokeThickness = thickness, StrokeLineJoin = PenLineJoin.Round,
                StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round
            };
            foreach (var point in points) path.Points.Add(point);
            canvas.Children.Add(path);
        }
        if (line.Tool == InkTool.Watercolor)
        {
            Stroke(width * 3.6, 96);
            Stroke(width * 2.1, 54);
        }
        else if (line.Tool == InkTool.Crayon)
        {
            Stroke(width * 1.7, 145);
            for (int i = 0; i < points.Count; ++i)
                points[i] = new Point(points[i].X + width * ((17 * i + 3) % 11 - 5) / 8,
                    points[i].Y + width * ((13 * i + 7) % 9 - 4) / 8);
            Stroke(Math.Max(.8, width * .57), 175);
        }
        else Stroke(width, 255);
    }
}
