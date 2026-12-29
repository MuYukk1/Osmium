using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media.Animation;
using Osmium.App.Services;
using Windows.UI;
using Windows.UI.ViewManagement;

namespace Osmium.App;

public sealed partial class MainWindow
{
    private readonly WindowBackgroundStore _backgroundStore = new(App.Engine.SettingsService.DataDirectory);
    private readonly CancellationTokenSource _backgroundLifetime = new();
    private Storyboard? _backgroundTransition;
    private WindowBackground? _background;
    private ResourceDictionary? _accentResources;
    private Color? _appliedAccent;
    private int _backgroundVersion;

    internal event Action? BackgroundChanged;
    internal bool HasBackgroundCopy => _backgroundStore.Exists;
    internal bool BackgroundUnreadable { get; private set; }
    internal Color? BackgroundAccent => _background?.Palette.Accent;

    private async void RestoreBackground(object sender, RoutedEventArgs args)
    {
        RootShellGrid.Loaded -= RestoreBackground;
        RefreshAccent();
        if (_backgroundVersion != 0 || !_backgroundStore.Exists) return;
        var token = _backgroundLifetime.Token;
        try
        {
            var image = await _backgroundStore.LoadAsync(token);
            if (!token.IsCancellationRequested && _backgroundVersion == 0)
                ShowBackground(image);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception ex)
        {
            if (token.IsCancellationRequested || _backgroundVersion != 0) return;
            BackgroundUnreadable = true;
            BackgroundChanged?.Invoke();
            App.Engine.Logging.Warn($"Background restore failed ({ex.GetType().Name})");
        }
    }

    internal async Task ImportBackgroundAsync(string source, bool fromUrl)
    {
        var token = _backgroundLifetime.Token;
        var image = await _backgroundStore.ImportAsync(source, fromUrl, token);
        if (!token.IsCancellationRequested) ShowBackground(image);
    }

    internal void RemoveBackground()
    {
        _backgroundStore.Remove();
        ShowBackground(null);
    }

    internal void RefreshAccent()
    {
        var settings = App.Engine.SettingsService.Settings;
        Color? selected = settings.UseBackgroundAccent ? BackgroundAccent : null;
        if (selected == null && settings.ThemeAccentArgb is uint manual)
            selected = AccentResources.FromArgb(manual);
        if (selected == _appliedAccent) return;

        var dictionaries = Application.Current.Resources.MergedDictionaries;
        if (_accentResources != null) dictionaries.Remove(_accentResources);
        _accentResources = selected is Color seed ? AccentResources.Create(seed) : null;
        if (_accentResources != null) dictionaries.Add(_accentResources);
        _appliedAccent = selected;
        if (!RootShellGrid.IsLoaded) return;
        ElementTheme original = RootShellGrid.RequestedTheme;
        RootShellGrid.RequestedTheme = IsDarkThemeActive ? ElementTheme.Light : ElementTheme.Dark;
        RootShellGrid.RequestedTheme = original;
    }

    private void ShowBackground(WindowBackground? image)
    {
        _backgroundVersion++;
        BackgroundUnreadable = false;
        _background = image;
        RefreshAccent();
        BackgroundChanged?.Invoke();
        if (LaunchSplashHost.Child == null) RenderBackground();
    }

    private void RenderBackground()
    {
        if (PresentationPaused) return;
        _backgroundTransition?.Stop();
        _backgroundTransition = null;
        var previous = ShellBackgroundImage.Source;
        ShellBackgroundImage.Source = _background?.Bitmap;
        ShellBackgroundPrevious.Source = null;
        double opacity = BackgroundOpacity();
        if (!new UISettings().AnimationsEnabled || (previous == null && _background == null))
        {
            ShellBackgroundImage.Opacity = opacity;
            return;
        }

        var transition = new Storyboard();
        void Fade(UIElement target, double from, double to)
        {
            target.Opacity = to;
            var fade = new DoubleAnimation
            {
                From = from,
                To = to,
                Duration = new Duration(TimeSpan.FromMilliseconds(400)),
                EasingFunction = new CircleEase { EasingMode = EasingMode.EaseOut },
                FillBehavior = FillBehavior.Stop
            };
            Storyboard.SetTarget(fade, target);
            Storyboard.SetTargetProperty(fade, "Opacity");
            transition.Children.Add(fade);
        }

        if (previous != null)
        {
            ShellBackgroundPrevious.Source = previous;
            Fade(ShellBackgroundPrevious, ShellBackgroundImage.Opacity, 0);
        }
        if (_background != null) Fade(ShellBackgroundImage, 0, opacity);

        _backgroundTransition = transition;
        transition.Completed += (_, _) =>
        {
            if (_backgroundTransition != transition) return;
            _backgroundTransition = null;
            ShellBackgroundPrevious.Source = null;
        };
        try
        {
            transition.Begin();
        }
        catch (Exception ex)
        {
            _backgroundTransition = null;
            ShellBackgroundPrevious.Source = null;
            App.Engine.Logging.Warn($"Background transition unavailable ({ex.GetType().Name})");
        }
    }

    private double BackgroundOpacity()
    {
        double brightness = _background?.Palette.Brightness ?? 0.5;
        return IsDarkThemeActive ? 0.44 - 0.16 * brightness : 0.31 + 0.16 * brightness;
    }

    private void ReleaseBackground()
    {
        _backgroundLifetime.Cancel();
        _backgroundLifetime.Dispose();
        _backgroundTransition?.Stop();
        _backgroundTransition = null;
        ShellBackgroundImage.Source = null;
        ShellBackgroundPrevious.Source = null;
        _background = null;
        if (_accentResources != null) Application.Current.Resources.MergedDictionaries.Remove(_accentResources);
    }
}
