using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;

namespace Osmium.App.Helpers;

public sealed class HeroCardShadowController
{
    private readonly List<IDisposable> _owned = [];
    private UIElement? _host;
    private FrameworkElement? _card;
    private UIElement? _wallpaper;
    private ContainerVisual? _root;
    private CompositionRoundedRectangleGeometry? _geometry;
    private CompositionVisualSurface? _surface;
    private ShapeVisual? _shape;
    private CompositionSurfaceBrush? _mask;
    private SpriteVisual? _ambient;
    private SpriteVisual? _contact;
    private DropShadow? _ambientShadow;
    private DropShadow? _contactShadow;
    private Vector2 _size;
    private bool? _dark;

    private T Own<T>(T resource) where T : CompositionObject
    {
        if (resource is IDisposable disposable) _owned.Add(disposable);
        return resource;
    }

    private void Attach(UIElement host, FrameworkElement card, UIElement? wallpaper)
    {
        _host = host;
        _card = card;
        _wallpaper = wallpaper;
        var visual = ElementCompositionPreview.GetElementVisual(card);
        var compositor = visual.Compositor;
        _geometry = Own(compositor.CreateRoundedRectangleGeometry());
        _geometry.CornerRadius = new Vector2(12, 12);
        visual.Clip = Own(compositor.CreateGeometricClip(_geometry));
        if (wallpaper != null)
            ElementCompositionPreview.GetElementVisual(wallpaper).Clip = Own(compositor.CreateInsetClip(0, 0, 0, 0));

        var brush = Own(compositor.CreateColorBrush(Colors.White));
        var shape = Own(compositor.CreateSpriteShape(_geometry));
        shape.FillBrush = brush;
        _shape = Own(compositor.CreateShapeVisual());
        _shape.Shapes.Add(shape);
        _surface = Own(compositor.CreateVisualSurface());
        _surface.SourceVisual = _shape;
        _mask = Own(compositor.CreateSurfaceBrush(_surface));
        _mask.Stretch = CompositionStretch.Fill;
        _ambientShadow = Own(compositor.CreateDropShadow());
        _ambientShadow.Color = Colors.Black;
        _ambientShadow.BlurRadius = 18;
        _ambientShadow.Offset = new Vector3(0, 4, 0);
        _ambientShadow.Mask = _mask;
        _ambient = Own(compositor.CreateSpriteVisual());
        _ambient.Shadow = _ambientShadow;
        _contactShadow = Own(compositor.CreateDropShadow());
        _contactShadow.Color = Colors.Black;
        _contactShadow.BlurRadius = 4;
        _contactShadow.Offset = new Vector3(0, 1, 0);
        _contactShadow.Opacity = 0.045f;
        _contactShadow.Mask = _mask;
        _contact = Own(compositor.CreateSpriteVisual());
        _contact.Shadow = _contactShadow;
        _root = Own(compositor.CreateContainerVisual());
        _root.Children.InsertAtBottom(_ambient);
        _root.Children.InsertAtTop(_contact);
        ElementCompositionPreview.SetElementChildVisual(host, _root);
    }

    public void Update(UIElement host, FrameworkElement card, UIElement? wallpaper, bool dark)
    {
        if (card.ActualWidth <= 0 || card.ActualHeight <= 0) return;
        var size = new Vector2((float)card.ActualWidth, (float)card.ActualHeight);
        try
        {
            if (!ReferenceEquals(_host, host) || !ReferenceEquals(_card, card) || !ReferenceEquals(_wallpaper, wallpaper))
            {
                Release();
                Attach(host, card, wallpaper);
            }

            if (_size != size)
            {
                _geometry!.Size = size;
                _shape!.Size = size;
                _surface!.SourceSize = size;
                _ambient!.Size = size;
                _contact!.Size = size;
                _root!.Size = size;
                _size = size;
            }

            if (_dark == dark) return;
            _ambientShadow!.Opacity = dark ? 0.22f : 0.085f;
            _contact!.IsVisible = !dark;
            _dark = dark;
        }
        catch (Exception)
        {
            Release();
        }
    }

    public void Release()
    {
        if (_host == null && _owned.Count == 0) return;
        try
        {
            if (_host != null) ElementCompositionPreview.SetElementChildVisual(_host, null);
            if (_card != null) ElementCompositionPreview.GetElementVisual(_card).Clip = null;
            if (_wallpaper != null) ElementCompositionPreview.GetElementVisual(_wallpaper).Clip = null;
            _root?.Children.RemoveAll();
            if (_ambient != null) _ambient.Shadow = null;
            if (_contact != null) _contact.Shadow = null;
            if (_ambientShadow != null) _ambientShadow.Mask = null;
            if (_contactShadow != null) _contactShadow.Mask = null;
            if (_mask != null) _mask.Surface = null;
            if (_surface != null) _surface.SourceVisual = null;
            _shape?.Shapes.Clear();
        }
        catch (Exception) { }
        for (int i = _owned.Count - 1; i >= 0; i--)
        {
            try { _owned[i].Dispose(); }
            catch (Exception) { }
        }
        _owned.Clear();
        _host = _card = null;
        _wallpaper = null;
        _root = null;
        _geometry = null;
        _shape = null;
        _surface = null;
        _mask = null;
        _ambient = _contact = null;
        _ambientShadow = _contactShadow = null;
        _size = default;
        _dark = null;
    }
}
