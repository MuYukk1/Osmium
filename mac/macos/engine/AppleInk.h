#import <AppKit/AppKit.h>
#include "OsmiumInk.h"
#include <atomic>

@interface OsmiumInkView : NSView {
@public
    osmium::ink::Frame snapshot;
}
@end

@implementation OsmiumInkView
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirty {
    auto ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextClearRect(ctx, dirty);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    osmium::ink::Paint(snapshot, self.bounds.size.width, self.bounds.size.height,
        [ctx](const auto& points, uint32_t rgb, int alpha, float width) {
            CGContextSetRGBStrokeColor(ctx, (rgb >> 16) / 255., ((rgb >> 8) & 255) / 255., (rgb & 255) / 255., alpha / 255.);
            CGContextSetLineWidth(ctx, width);
            CGContextBeginPath(ctx);
            CGContextMoveToPoint(ctx, points.front().x, points.front().y);
            for (size_t i = 1; i < points.size(); ++i) CGContextAddLineToPoint(ctx, points[i].x, points[i].y);
            CGContextStrokePath(ctx);
        });
}
@end

@interface OsmiumInkOverlay : NSObject {
    osmium::ink::Canvas _canvas;
    std::atomic<bool> _scheduled;
    std::atomic<CGDirectDisplayID> _screen;
    NSPanel* _panel;
    OsmiumInkView* _view;
    NSTimer* _refresh;
}
- (NSInteger)prepare;
- (void)receive:(const uint8_t*)bytes length:(size_t)n display:(CGDirectDisplayID)display;
- (void)stop;
@end

@implementation OsmiumInkOverlay
- (NSInteger)prepare {
    if (_panel) return _panel.windowNumber;
    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,1,1)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _panel.opaque = NO;
    _panel.ignoresMouseEvents = YES;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.releasedWhenClosed = NO;
    _panel.level = NSFloatingWindowLevel + 1;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary |
        NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorStationary;
    _view = [[OsmiumInkView alloc] initWithFrame:_panel.contentView.bounds];
    _panel.contentView = _view;
    return _panel.windowNumber;
}
- (void)render {
    if (!_view || !_canvas.Read(_view->snapshot)) return;
    NSScreen* target = nil;
    CGDirectDisplayID idValue = _screen.load();
    for (NSScreen* screen in NSScreen.screens) {
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == idValue) {
            target = screen;
            break;
        }
    }
    if (!_view->snapshot.count || !target) {
        [_panel orderOut:nil];
        [_refresh invalidate];
        _refresh = nil;
        _scheduled.store(false);
        return;
    }
    [_panel setFrame:target.frame display:NO];
    [_view setNeedsDisplay:YES];
    if (!_panel.visible) [_panel orderFrontRegardless];
}
- (void)receive:(const uint8_t*)bytes length:(size_t)n display:(CGDirectDisplayID)display {
    if (!osmium::ink::Valid(bytes, n)) return;
    if (_screen.exchange(display) != display) _canvas.Clear();
    if (!_canvas.Put(bytes,n) || _scheduled.exchange(true)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_panel) return;
        __weak OsmiumInkOverlay* weak = self;
        self->_refresh = [NSTimer timerWithTimeInterval:1./30. repeats:YES block:^(NSTimer* timer) {
            [weak render];
        }];
        [[NSRunLoop mainRunLoop] addTimer:self->_refresh forMode:NSRunLoopCommonModes];
        [self render];
    });
}
- (void)stop {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_refresh invalidate];
        self->_refresh = nil;
        [self->_panel orderOut:nil];
        [self->_panel close];
        self->_panel = nil;
        self->_view = nil;
    });
}
@end
