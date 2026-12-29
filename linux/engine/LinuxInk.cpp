#include "LinuxInk.h"
#include <gtk/gtk.h>
#include <atomic>
#include <dlfcn.h>

namespace osmium::linux_desktop {
namespace {
bool LayerShell(GtkWidget* widget, GdkMonitor* monitor) {
    static auto* module = dlopen("libgtk-layer-shell.so.0", RTLD_NOW | RTLD_LOCAL);
    if (!module) return false;
    const auto supported = reinterpret_cast<int(*)()>(dlsym(module, "gtk_layer_is_supported"));
    const auto init = reinterpret_cast<void(*)(GtkWindow*)>(dlsym(module, "gtk_layer_init_for_window"));
    const auto layer = reinterpret_cast<void(*)(GtkWindow*, int)>(dlsym(module, "gtk_layer_set_layer"));
    const auto edge = reinterpret_cast<void(*)(GtkWindow*, int, int)>(dlsym(module, "gtk_layer_set_anchor"));
    const auto setMonitor = reinterpret_cast<void(*)(GtkWindow*, GdkMonitor*)>(dlsym(module, "gtk_layer_set_monitor"));
    const auto zone = reinterpret_cast<void(*)(GtkWindow*, int)>(dlsym(module, "gtk_layer_set_exclusive_zone"));
    if (!supported || !init || !layer || !edge || !setMonitor || !zone || !supported()) return false;
    auto* win = GTK_WINDOW(widget);
    init(win);
    layer(win, 3);
    if (monitor) setMonitor(win, monitor);
    for (int i = 0; i < 4; ++i) edge(win, i, TRUE);
    zone(win, -1);
    return true;
}
}

struct LinuxInk::View {
    ink::Canvas canvas;
    ink::Frame frame;
    std::atomic<bool> stopped{false};
    std::mutex gate;
    bool running = false;
    GtkWidget* window = nullptr;
    DisplayInfo bounds{}, actual{};

    static gboolean Draw(GtkWidget* widget, cairo_t* ctx, gpointer data) {
        const auto& view = *static_cast<View*>(data);
        cairo_set_operator(ctx, CAIRO_OPERATOR_CLEAR);
        cairo_paint(ctx);
        cairo_set_operator(ctx, CAIRO_OPERATOR_OVER);
        cairo_set_line_cap(ctx, CAIRO_LINE_CAP_ROUND);
        cairo_set_line_join(ctx, CAIRO_LINE_JOIN_ROUND);
        ink::Paint(view.frame, gtk_widget_get_allocated_width(widget), gtk_widget_get_allocated_height(widget),
            [ctx](const auto& path, uint32_t color, int alpha, float width) {
                cairo_set_source_rgba(ctx, (color >> 16) / 255., ((color >> 8) & 255) / 255., (color & 255) / 255., alpha / 255.);
                cairo_set_line_width(ctx, width);
                cairo_move_to(ctx, path[0].x, path[0].y);
                for (size_t i = 1; i < path.size(); ++i) cairo_line_to(ctx, path[i].x, path[i].y);
                cairo_stroke(ctx);
            });
        return TRUE;
    }

    void Destroy() {
        if (window) {
            g_signal_handlers_disconnect_by_data(window, this);
            gtk_widget_destroy(window);
            window = nullptr;
        }
    }

    void Show(const DisplayInfo& screen) {
        if (window && (actual.x != screen.x || actual.y != screen.y ||
            actual.width != screen.width || actual.height != screen.height)) Destroy();
        if (!window) {
            auto* display = gdk_display_get_default();
            if (!display || !screen.Ready()) return;
            auto* defaultScreen = gdk_display_get_default_screen(display);
            auto* visual = gdk_screen_get_rgba_visual(defaultScreen);
            if (!visual || !gdk_screen_is_composited(defaultScreen)) return;
            window = gtk_window_new(GTK_WINDOW_POPUP);
            gtk_widget_set_visual(window, visual);
            gtk_widget_set_app_paintable(window, TRUE);
            gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
            gtk_window_set_accept_focus(GTK_WINDOW(window), FALSE);
            gtk_window_set_focus_on_map(GTK_WINDOW(window), FALSE);
            gtk_window_set_keep_above(GTK_WINDOW(window), TRUE);
            gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window), TRUE);
            gtk_window_set_skip_pager_hint(GTK_WINDOW(window), TRUE);
            auto* monitor = gdk_display_get_monitor_at_point(display, screen.x + 1, screen.y + 1);
            if (!LayerShell(window, monitor)) {
                const int scale = monitor ? std::max(1, gdk_monitor_get_scale_factor(monitor)) : 1;
                gtk_window_move(GTK_WINDOW(window), screen.x / scale, screen.y / scale);
                gtk_window_set_default_size(GTK_WINDOW(window), screen.width / scale, screen.height / scale);
            }
            g_signal_connect(window, "draw", G_CALLBACK(Draw), this);
            gtk_widget_realize(window);
            auto* native = gtk_widget_get_window(window);
            if (!native) { Destroy(); return; }
            gdk_window_set_pass_through(native, TRUE);
            auto* empty = cairo_region_create();
            gtk_widget_input_shape_combine_region(window, empty);
            cairo_region_destroy(empty);
            actual = screen;
            gtk_widget_show(window);
        }
        gtk_widget_queue_draw(window);
    }

    static gboolean Tick(gpointer opaque) {
        auto& self = **static_cast<std::shared_ptr<View>*>(opaque);
        DisplayInfo display;
        bool finish;
        {
            std::lock_guard lock(self.gate);
            if (!self.stopped && !self.canvas.Read(self.frame)) return G_SOURCE_CONTINUE;
            finish = self.stopped || !self.frame.count;
            if (finish) self.running = false;
            display = self.bounds;
        }
        if (finish) {
            self.Destroy();
            return G_SOURCE_REMOVE;
        }
        self.Show(display);
        return G_SOURCE_CONTINUE;
    }
};

LinuxInk::LinuxInk() : surface(std::make_shared<View>()) {}
LinuxInk::~LinuxInk() { surface->stopped = true; }

void LinuxInk::Receive(const uint8_t* bytes, size_t n, const DisplayInfo& screen) {
    if (!ink::Valid(bytes, n)) return;
    std::lock_guard lock(surface->gate);
    if (surface->bounds.name != screen.name) surface->canvas.Clear();
    surface->bounds = screen;
    if (!surface->canvas.Put(bytes,n) || surface->running) return;
    surface->running = true;
    g_timeout_add_full(G_PRIORITY_DEFAULT, 33, View::Tick, new std::shared_ptr<View>(surface),
        [](gpointer data) { delete static_cast<std::shared_ptr<View>*>(data); });
}
}
