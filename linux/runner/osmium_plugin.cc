#include "osmium_plugin.h"
#include "agreement_window.h"
#include "feedback_window.h"
#include "session_clipboard.h"

#include "LinuxDesktop.h"
#include "LinuxFrameSink.h"

#include <cstring>
#include <string>
#include <vector>
#include <fcntl.h>
#include <linux/fs.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

namespace {
using osmium::mobile::CopyLinuxPixelFrame;
using osmium::mobile::LinuxPixelFrame;
using osmium::mobile::RegisterLinuxFrameSink;
using osmium::mobile::UnregisterLinuxFrameSink;

struct OsmiumTexture {
  FlPixelBufferTexture parent_instance;
  int64_t surface;
  std::shared_ptr<const LinuxPixelFrame>* current;
};

struct OsmiumTextureClass { FlPixelBufferTextureClass parent_class; };

G_DEFINE_TYPE(OsmiumTexture, osmium_texture, fl_pixel_buffer_texture_get_type())

gboolean CopyPixels(FlPixelBufferTexture* texture, const uint8_t** buffer,
                    uint32_t* width, uint32_t* height, GError**) {
  auto* self = reinterpret_cast<OsmiumTexture*>(texture);
  *self->current = CopyLinuxPixelFrame(self->surface);
  const auto& frame = *self->current;
  if (!frame) {
    static const uint8_t black[4] = {0, 0, 0, 255};
    *buffer = black;
    *width = *height = 1;
    return TRUE;
  }
  *buffer = frame->rgba.data();
  *width = frame->width;
  *height = frame->height;
  return TRUE;
}

void osmium_texture_init(OsmiumTexture* self) {
  self->current = new std::shared_ptr<const LinuxPixelFrame>();
}

void osmium_texture_class_init(OsmiumTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = CopyPixels;
  G_OBJECT_CLASS(klass)->finalize = [](GObject* object) {
    delete reinterpret_cast<OsmiumTexture*>(object)->current;
    G_OBJECT_CLASS(osmium_texture_parent_class)->finalize(object);
  };
}

struct DesktopBridge {
  GtkWindow* window;
  GtkApplication* application;
  FlTextureRegistrar* registrar;
  FlMethodChannel* methods = nullptr;
  FlEventChannel* input = nullptr;
  FlEventChannel* deepLinks = nullptr;
  FlEventChannel* permissionEvents = nullptr;
  OsmiumTexture* texture = nullptr;
  guint inhibition = 0;

  void DestroySurface() {
    if (!texture) return;
    UnregisterLinuxFrameSink(texture->surface);
    fl_texture_registrar_unregister_texture(registrar, FL_TEXTURE(texture));
    g_clear_object(&texture);
  }

  void PreventSleep(bool enabled) {
    if (enabled && !inhibition) {
      inhibition = gtk_application_inhibit(application, window,
          static_cast<GtkApplicationInhibitFlags>(GTK_APPLICATION_INHIBIT_IDLE |
                                                   GTK_APPLICATION_INHIBIT_SUSPEND),
          "Osmium remote session");
    } else if (!enabled && inhibition) {
      gtk_application_uninhibit(application, inhibition);
      inhibition = 0;
    }
  }
};

void NotifyTexture(void* data) {
  const auto& bridge = *static_cast<DesktopBridge*>(data);
  fl_texture_registrar_mark_texture_frame_available(bridge.registrar, FL_TEXTURE(bridge.texture));
}

void Respond(FlMethodCall* call, FlValue* value = nullptr) {
  fl_method_call_respond_success(call, value, nullptr);
}

void RespondBool(FlMethodCall* call, bool result) {
  g_autoptr(FlValue) value = fl_value_new_bool(result);
  Respond(call, value);
}

FlValue* Argument(FlMethodCall* call, const char* key) {
  auto* args = fl_method_call_get_args(call);
  return args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP ? fl_value_lookup_string(args, key) : nullptr;
}

bool BoolArg(FlMethodCall* call, const char* key) {
  auto* value = Argument(call, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(value);
}

const char* StringArg(FlMethodCall* call, const char* key) {
  auto* value = Argument(call, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_STRING ? fl_value_get_string(value) : nullptr;
}

void RequestSessionSignOut(FlMethodCall* call) {
  g_bus_get(G_BUS_TYPE_SESSION, nullptr, +[](GObject*, GAsyncResult* result, gpointer data) {
    auto* pending = FL_METHOD_CALL(data);
    g_autoptr(GDBusConnection) bus = g_bus_get_finish(result, nullptr);
    const char* desktop = g_getenv("XDG_CURRENT_DESKTOP");
    if (!bus || !desktop) {
      RespondBool(pending, false);
      g_object_unref(pending);
      return;
    }
    g_autofree gchar* name = g_ascii_strdown(desktop, -1);
    const char* service = "org.gnome.SessionManager";
    const char* path = "/org/gnome/SessionManager";
    const char* interface = service;
    const char* method = "Logout";
    GVariant* args = nullptr;
    if (std::strstr(name, "kde") || std::strstr(name, "plasma")) {
      service = interface = "org.kde.Shutdown";
      path = "/Shutdown";
      method = "logout";
    } else if (std::strstr(name, "xfce")) {
      service = "org.xfce.SessionManager";
      interface = "org.xfce.Session.Manager";
      path = "/org/xfce/SessionManager";
      args = g_variant_new("(bb)", FALSE, FALSE);
    } else if (std::strstr(name, "mate")) {
      service = interface = "org.mate.SessionManager";
      path = "/org/mate/SessionManager";
      args = g_variant_new("(u)", 1u);
    } else if (std::strstr(name, "gnome") || std::strstr(name, "cinnamon")) {
      args = g_variant_new("(u)", 1u);
    } else {
      RespondBool(pending, false);
      g_object_unref(pending);
      return;
    }
    g_dbus_connection_call(bus, service, path, interface, method, args, nullptr,
        G_DBUS_CALL_FLAGS_NONE, 5000, nullptr, +[](GObject* source, GAsyncResult* reply, gpointer ptr) {
          auto* request = FL_METHOD_CALL(ptr);
          g_autoptr(GVariant) response = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), reply, nullptr);
          RespondBool(request, response != nullptr);
          g_object_unref(request);
        }, pending);
  }, g_object_ref(call));
}

void RevealInFileManager(const DesktopBridge& bridge, const char* path) {
  if (!path || !g_path_is_absolute(path)) return;
  g_autofree gchar* folder = g_path_get_dirname(path);
  if (!g_file_test(folder, G_FILE_TEST_IS_DIR)) return;
  g_autofree gchar* parent_uri = g_filename_to_uri(folder, nullptr, nullptr);
  if (!parent_uri) return;
  auto* bus = bridge.application ? g_application_get_dbus_connection(G_APPLICATION(bridge.application)) : nullptr;
  g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
  if (!bus || !uri) {
    gtk_show_uri_on_window(bridge.window, parent_uri, GDK_CURRENT_TIME, nullptr);
    return;
  }
  const gchar* items[] = {uri, nullptr};
  g_dbus_connection_call(bus, "org.freedesktop.FileManager1", "/org/freedesktop/FileManager1",
      "org.freedesktop.FileManager1", "ShowItems", g_variant_new("(^ass)", items, ""),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 5000, nullptr,
      [](GObject* source, GAsyncResult* result, gpointer data) {
        g_autofree gchar* fallback = static_cast<gchar*>(data);
        g_autoptr(GError) error = nullptr;
        g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
        if (!reply && !g_error_matches(error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT) &&
            !g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_NO_REPLY)) {
          g_app_info_launch_default_for_uri_async(fallback, nullptr, nullptr, nullptr, nullptr);
        }
      }, g_steal_pointer(&parent_uri));
}

void ChooseClipboardFileDestination(GtkWindow* window, FlMethodCall* call) {
  auto* dialog = gtk_file_chooser_native_new("选择粘贴位置", window,
      GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER, "粘贴到此处", "取消");
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  g_signal_connect_data(dialog, "response", G_CALLBACK(+[](GtkNativeDialog* dialog, int response, gpointer data) {
    g_autoptr(FlValue) value = nullptr;
    if (response == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
      if (path) {
        g_autofree gchar* utf8 = g_filename_to_utf8(path, -1, nullptr, nullptr, nullptr);
        if (utf8) value = fl_value_new_string(utf8);
      }
    }
    Respond(FL_METHOD_CALL(data), value);
    g_object_unref(dialog);
  }), g_object_ref(call), +[](gpointer data, GClosure*) { g_object_unref(data); }, GConnectFlags{});
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(dialog));
}

bool SafeClipboardName(const std::string& name) {
  return !name.empty() && name != "." && name != ".." &&
      name.find_first_of("/\\") == std::string::npos;
}

bool MoveClipboardFile(int source, int target, const std::string& name) {
  return syscall(SYS_renameat2, source, name.c_str(), target, name.c_str(), RENAME_NOREPLACE) == 0;
}

bool PublishStagedClipboardFiles(FlMethodCall* call) {
  const char* path = StringArg(call, "targetDirectory");
  const char* staging = StringArg(call, "stagingName");
  auto* list = Argument(call, "roots");
  if (!path || !g_path_is_absolute(path) || !staging || !g_str_has_prefix(staging, ".osmium-receive-") ||
      !SafeClipboardName(staging) || !list || fl_value_get_type(list) != FL_VALUE_TYPE_LIST) {
    return false;
  }
  const size_t count = fl_value_get_length(list);
  if (!count || count > 10000) return false;
  std::vector<std::string> roots;
  for (size_t i = 0; i < count; ++i) {
    auto* value = fl_value_get_list_value(list, i);
    if (!value || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) return false;
    const char* name = fl_value_get_string(value);
    if (!name || !SafeClipboardName(name)) return false;
    roots.emplace_back(name);
  }

  const int destination = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (destination < 0) return false;
  const int payload = openat(destination, staging, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (payload < 0) {
    close(destination);
    return false;
  }
  std::vector<struct stat> moved;
  bool ready = true;
  for (const auto& name : roots) {
    struct stat info;
    if (fstatat(destination, name.c_str(), &info, AT_SYMLINK_NOFOLLOW) == 0 ||
        fstatat(payload, name.c_str(), &info, AT_SYMLINK_NOFOLLOW) != 0 ||
        (!S_ISREG(info.st_mode) && !S_ISDIR(info.st_mode))) {
      ready = false;
      break;
    }
    moved.push_back(info);
  }
  size_t published = 0;
  if (ready) {
    while (published < count && MoveClipboardFile(payload, destination, roots[published])) {
      ++published;
    }
  }
  const bool success = published == count;
  if (!success) {
    while (published > 0) {
      const auto& name = roots[--published];
      struct stat current;
      if (fstatat(destination, name.c_str(), &current, AT_SYMLINK_NOFOLLOW) == 0 &&
          current.st_dev == moved[published].st_dev && current.st_ino == moved[published].st_ino) {
        MoveClipboardFile(destination, payload, name);
      }
    }
  }
  close(payload);
  close(destination);
  return success;
}

void CreateSurface(DesktopBridge& bridge, FlMethodCall* call) {
  bridge.DestroySurface();
  bridge.texture = reinterpret_cast<OsmiumTexture*>(g_object_new(osmium_texture_get_type(), nullptr));
  if (!fl_texture_registrar_register_texture(bridge.registrar, FL_TEXTURE(bridge.texture))) {
    g_clear_object(&bridge.texture);
    fl_method_call_respond_error(call, "texture", "Unable to register video texture", nullptr, nullptr);
    return;
  }
  bridge.texture->surface = RegisterLinuxFrameSink(NotifyTexture, &bridge);
  g_autoptr(FlValue) response = fl_value_new_map();
  fl_value_set_string_take(response, "textureId",
      fl_value_new_int(fl_texture_get_id(FL_TEXTURE(bridge.texture))));
  fl_value_set_string_take(response, "surfaceHandleId", fl_value_new_int(bridge.texture->surface));
  Respond(call, response);
}

FlMethodErrorResponse* ListenForPermissionChanges(FlEventChannel* channel, FlValue*, gpointer) {
  osmium::linux_desktop::SetWaylandPermissionChangedCallback([channel] {
    g_autoptr(FlValue) event = fl_value_new_bool(true);
    fl_event_channel_send(channel, event, nullptr, nullptr);
  });
  return nullptr;
}

FlMethodErrorResponse* StopListeningForPermissionChanges(FlEventChannel*, FlValue*, gpointer) {
  osmium::linux_desktop::SetWaylandPermissionChangedCallback({});
  return nullptr;
}

struct FileWindow {
  GtkWindow* window;
  FlMethodChannel* channel;
  FlMethodCall* opened;
  bool ready = false;
  bool closing = false;
};

void OpenFileWindow(GtkApplication* application, const char* port,
                    const char* title, FlMethodCall* call) {
  auto* window = GTK_WINDOW(gtk_application_window_new(application));
  gtk_window_set_title(window, title);
  gtk_window_set_default_size(window, 1100, 700);
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  // Keep the file window compatible with software EGL and independent of
  // the main view's capture, clipboard and portal state.
  fl_dart_project_set_enable_impeller(project, FALSE);
  gchar argument[] = "--osmium-file-window";
  gchar* arguments[] = {argument, g_strdup(port), nullptr};
  fl_dart_project_set_dart_entrypoint_arguments(project, arguments);
  g_free(arguments[1]);

  auto* view = fl_view_new(project);
  gtk_widget_set_size_request(GTK_WIDGET(view), 640, 420);
  auto* messenger = fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* child = new FileWindow{
      window,
      fl_method_channel_new(messenger, "com.osmium.mac/file_window",
                            FL_METHOD_CODEC(codec)),
      FL_METHOD_CALL(g_object_ref(call))};
  fl_method_channel_set_method_call_handler(
      child->channel,
      +[](FlMethodChannel*, FlMethodCall* request, gpointer data) {
        auto& window = *static_cast<FileWindow*>(data);
        const std::string method = fl_method_call_get_name(request);
        if (method == "ready") {
          window.ready = true;
          Respond(request);
        } else if (method == "close") {
          Respond(request);
          g_idle_add_full(
              G_PRIORITY_DEFAULT,
              +[](gpointer data) -> gboolean {
                gtk_widget_destroy(GTK_WIDGET(data));
                return G_SOURCE_REMOVE;
              },
              g_object_ref(window.window), g_object_unref);
        } else {
          fl_method_call_respond_not_implemented(request, nullptr);
        }
      },
      child, nullptr);
  g_signal_connect(window, "delete-event", G_CALLBACK(+[](
      GtkWidget*, GdkEvent*, gpointer data) -> gboolean {
    auto& window = *static_cast<FileWindow*>(data);
    if (!window.ready) return FALSE;
    if (!window.closing) {
      window.closing = true;
      fl_method_channel_invoke_method(window.channel, "closeRequested", nullptr,
                                      nullptr, nullptr, nullptr);
    }
    return TRUE;
  }), child);
  g_signal_connect(window, "destroy", G_CALLBACK(+[](GtkWidget*, gpointer data) {
    auto* child = static_cast<FileWindow*>(data);
    fl_method_channel_set_method_call_handler(child->channel, nullptr, nullptr, nullptr);
    RespondBool(child->opened, true);
    g_object_unref(child->opened);
    g_object_unref(child->channel);
    delete child;
  }), child);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show_all(GTK_WIDGET(window));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

void Methods(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto& bridge = *static_cast<DesktopBridge*>(data);
  if (HandleSessionClipboard(bridge.window, call)) return;
  const std::string method = fl_method_call_get_name(call);
  if (method == "openFileTransferWindow") {
    const auto* port = StringArg(call, "port");
    const auto* title = StringArg(call, "title");
    if (!bridge.application || !port || !*port || !title) {
      RespondBool(call, false);
    } else {
      OpenFileWindow(bridge.application, port, title, call);
    }
  } else if (method == "createSurface") {
    CreateSurface(bridge, call);
  } else if (method == "destroySurface") {
    bridge.DestroySurface();
    Respond(call);
  } else if (method == "rebindSurface") {
    g_autoptr(FlValue) value = fl_value_new_int(bridge.texture ? bridge.texture->surface : 0);
    Respond(call, value);
  } else if (method == "hostPermissions") {
    using namespace osmium::linux_desktop;
    const bool wayland = IsWaylandSession();
    const bool input = !Argument(call, "input") || BoolArg(call, "input");
    if (wayland && BoolArg(call, "request")) {
      g_object_ref(call);
      RequestWaylandPermissions(input, BoolArg(call, "remember"), [call](const char* result) {
        g_autoptr(FlValue) value = fl_value_new_string(result);
        Respond(call, value);
        g_object_unref(call);
      });
      return;
    }
    const auto permissions = wayland ? WaylandPermissions() : X11Permissions();
    const bool ready = (permissions & 1) && (!input || (permissions & 2));
    g_autoptr(FlValue) value = fl_value_new_string(ready ? "ready" : "unsupported");
    Respond(call, value);
  } else if (method == "releaseHostPermissions") {
    osmium::linux_desktop::ReleaseWaylandPermissions();
    Respond(call);
  } else if (method == "hostPermissionStatus") {
    using namespace osmium::linux_desktop;
    const bool wayland = IsWaylandSession();
    const auto permissions = wayland ? WaylandPermissions() : X11Permissions();
    g_autoptr(FlValue) value = fl_value_new_map();
    fl_value_set_string_take(value, "wayland", fl_value_new_bool(wayland));
    fl_value_set_string_take(value, "screen", fl_value_new_bool(permissions & 1));
    fl_value_set_string_take(value, "input", fl_value_new_bool(permissions & 2));
    Respond(call, value);
  } else if (method == "hostDisplays") {
    using namespace osmium::linux_desktop;
    g_autoptr(FlValue) value = fl_value_new_list();
    const bool wayland = IsWaylandSession();
    const auto displays = wayland ? WaylandDisplays() : X11Displays();
    for (const auto& display : displays) {
      auto label = display.name;
      if (display.width > 0 && display.height > 0)
        label += " · " + std::to_string(display.width) + " × " + std::to_string(display.height);
      if (wayland) {
        fl_value_append_take(value, fl_value_new_string(label.c_str()));
      } else {
        auto* item = fl_value_new_map();
        fl_value_set_string_take(item, "label", fl_value_new_string(label.c_str()));
        fl_value_set_string_take(item, "x11Monitor", fl_value_new_string(display.name.c_str()));
        fl_value_append_take(value, item);
      }
    }
    Respond(call, value);
  } else if (method == "getComputerName") {
    g_autoptr(FlValue) value = fl_value_new_string(g_get_host_name());
    Respond(call, value);
  } else if (method == "postMessageNotification" || method == "dismissMessageNotification") {
    auto* value = Argument(call, "id");
    const auto* title = StringArg(call, "title");
    const auto* preview = StringArg(call, "preview");
    auto* application = gtk_window_get_application(bridge.window);
    if (application && value && fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
      const auto tag = "osmium.message." + std::to_string(fl_value_get_int(value));
      if (method == "dismissMessageNotification") {
        g_application_withdraw_notification(G_APPLICATION(application), tag.c_str());
      } else if (title && preview) {
        g_autoptr(GNotification) notification = g_notification_new(title);
        g_notification_set_body(notification, preview);
        g_application_send_notification(G_APPLICATION(application), tag.c_str(), notification);
      }
    }
    Respond(call);
  } else if (method == "openAgreementWebView") {
    RespondBool(call, OpenAgreementWindow(bridge.window, StringArg(call, "title"), StringArg(call, "url")));
  } else if (method == "openFeedbackWebView") {
    if (!OpenFeedbackWindow(bridge.window, call, StringArg(call, "title"), StringArg(call, "ticket"),
                            StringArg(call, "target"), Argument(call, "payload"))) RespondBool(call, false);
  } else if (method == "closeFeedbackWebView") {
    CloseFeedbackWindow(bridge.window);
    Respond(call);
  } else if (method == "openExternalUrl") {
    const auto* url = StringArg(call, "url");
    g_autofree gchar* scheme = url ? g_uri_parse_scheme(url) : nullptr;
    const bool allowed = g_strcmp0(scheme, "https") == 0 || g_strcmp0(scheme, "http") == 0;
    RespondBool(call, allowed && gtk_show_uri_on_window(bridge.window, url, GDK_CURRENT_TIME, nullptr));
  } else if (method == "revealInFinder") {
    RevealInFileManager(bridge, StringArg(call, "path"));
    Respond(call);
  } else if (method == "chooseClipboardFileDestination") {
    ChooseClipboardFileDestination(bridge.window, call);
  } else if (method == "publishStagedClipboardFiles") {
    RespondBool(call, PublishStagedClipboardFiles(call));
  } else if (method == "setFullScreen") {
    if (BoolArg(call, "enabled")) gtk_window_fullscreen(bridge.window);
    else gtk_window_unfullscreen(bridge.window);
    Respond(call);
  } else if (method == "isFullScreen") {
    auto* window = gtk_widget_get_window(GTK_WIDGET(bridge.window));
    RespondBool(call, window && (gdk_window_get_state(window) & GDK_WINDOW_STATE_FULLSCREEN));
  } else if (method == "setPreventSleep") {
    bridge.PreventSleep(BoolArg(call, "enabled"));
    Respond(call);
  } else if (method == "showMainWindow") {
    gtk_window_present(bridge.window);
    Respond(call);
  } else if (method == "requestSystemSignOut") {
    RequestSessionSignOut(call);
  } else if (method == "hostSessionStarted" || method == "hostSessionEnded") {
    gtk_window_set_urgency_hint(bridge.window, method == "hostSessionStarted" && BoolArg(call, "notify"));
    Respond(call);
  } else if (method == "supportsHostAudio" || method == "requestMicrophonePermission") {
    RespondBool(call, true);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}
} // namespace

void RegisterOsmiumPlugin(FlView* view, GtkWindow* window) {
  auto* engine = fl_view_get_engine(view);
  auto* messenger = fl_engine_get_binary_messenger(engine);
  auto* bridge = new DesktopBridge{
      window, gtk_window_get_application(window),
      FL_TEXTURE_REGISTRAR(g_object_ref(fl_engine_get_texture_registrar(engine)))};
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  bridge->methods = fl_method_channel_new(messenger, "com.osmium.mac/native", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(bridge->methods, Methods, bridge, nullptr);
  bridge->input = fl_event_channel_new(messenger, "com.osmium.mac/input_events", FL_METHOD_CODEC(codec));
  bridge->deepLinks = fl_event_channel_new(messenger, "com.osmium.mac/deep_links", FL_METHOD_CODEC(codec));
  bridge->permissionEvents = fl_event_channel_new(
      messenger, "com.osmium.mac/host_permission_changes", FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(bridge->permissionEvents,
      ListenForPermissionChanges, StopListeningForPermissionChanges, nullptr, nullptr);
  g_signal_connect(view, "destroy", G_CALLBACK(+[](GtkWidget*, gpointer data) {
    auto* bridge = static_cast<DesktopBridge*>(data);
    osmium::linux_desktop::SetWaylandPermissionChangedCallback({});
    fl_event_channel_set_stream_handlers(bridge->permissionEvents, nullptr, nullptr, nullptr, nullptr);
    osmium::linux_desktop::ReleaseWaylandPermissions();
    bridge->PreventSleep(false);
    bridge->DestroySurface();
    fl_method_channel_set_method_call_handler(bridge->methods, nullptr, nullptr, nullptr);
    g_object_unref(bridge->methods);
    g_object_unref(bridge->input);
    g_object_unref(bridge->deepLinks);
    g_object_unref(bridge->permissionEvents);
    g_object_unref(bridge->registrar);
    delete bridge;
  }), bridge);
}
