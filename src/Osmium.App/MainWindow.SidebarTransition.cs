using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.UI.ViewManagement;

namespace Osmium.App;

public sealed partial class MainWindow
{
    private NavigationViewItemBase? _sidebarPageItem;
    private Storyboard? _sidebarTransition;

    private int GetSidebarItemIndex(NavigationViewItemBase? item)
    {
        if (item is null) return -1;
        int index = NavView.MenuItems.IndexOf(item);
        if (index >= 0) return index;
        int footerIndex = NavView.FooterMenuItems.IndexOf(item);
        if (footerIndex >= 0) return NavView.MenuItems.Count + footerIndex;
        return ReferenceEquals(item, NavOverviewItem) ? 0 : -1;
    }

    private void NavigateSidebarPage(NavigationViewItemBase item, Type pageType, object? parameter)
    {
        int previousIndex = GetSidebarItemIndex(_sidebarPageItem);
        int currentIndex = GetSidebarItemIndex(item);
        StopSidebarTransition();

        if (!ContentFrame.Navigate(pageType, parameter, new SuppressNavigationTransitionInfo())) return;
        ContentFrame.BackStack.Clear();
        _sidebarPageItem = item;
        if (PresentationPaused) return;

        if (previousIndex < 0 || currentIndex < 0 || previousIndex == currentIndex ||
            !ContentFrame.IsLoaded || !new UISettings().AnimationsEnabled) return;

        double distance = Math.Clamp(ContentViewport.ActualHeight * 0.22, 64, 100);
        StartSidebarTransition(currentIndex > previousIndex ? distance : -distance);
    }

    private void StartSidebarTransition(double offset)
    {
        var slide = new DoubleAnimation
        {
            From = offset,
            To = 0,
            Duration = new Duration(TimeSpan.FromMilliseconds(280)),
            EasingFunction = new ExponentialEase { Exponent = 5, EasingMode = EasingMode.EaseOut }
        };
        Storyboard.SetTarget(slide, SidebarContentTranslate);
        Storyboard.SetTargetProperty(slide, nameof(SidebarContentTranslate.Y));

        var fade = new DoubleAnimation
        {
            From = 0,
            To = 1,
            Duration = new Duration(TimeSpan.FromMilliseconds(200)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
        };
        Storyboard.SetTarget(fade, ContentFrame);
        Storyboard.SetTargetProperty(fade, nameof(ContentFrame.Opacity));

        var storyboard = new Storyboard { FillBehavior = FillBehavior.Stop, Children = { slide, fade } };
        storyboard.Completed += (_, _) =>
        {
            if (ReferenceEquals(_sidebarTransition, storyboard)) _sidebarTransition = null;
        };
        _sidebarTransition = storyboard;
        storyboard.Begin();
    }

    private void StopSidebarTransition()
    {
        var transition = _sidebarTransition;
        _sidebarTransition = null;
        transition?.Stop();
    }
}
