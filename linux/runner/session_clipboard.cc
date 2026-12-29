#include "session_clipboard.h"

#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <algorithm>
#include <array>
#include <cstring>
#include <memory>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace {
constexpr char kOrigin[] = "application/x-osmium-clipboard-remote";
constexpr char kContentKey[] = "osmium-clipboard-content";
constexpr char kUris[] = "text/uri-list";
constexpr char kGnomeFiles[] = "x-special/gnome-copied-files";
constexpr size_t kMaxContent = 64 * 1024 * 1024;
constexpr size_t kDefaultReadLimit = 5 * 1024 * 1024;
constexpr size_t kMaxUris = 4 * 1024 * 1024;
constexpr size_t kMaxFormats = 64;
constexpr size_t kStampSize = 32;
constexpr size_t kSourceOffset = 8;
constexpr size_t kSourceSize = 16;
constexpr struct {
  const char* format;
  const char* target;
  bool readAlias = true;
} kNativeAliases[] = {
  {"text/plain;charset=utf-8", "UTF8_STRING"},
  {"text/plain;charset=utf-8", "text/plain", false},
  {"text/rtf", "application/rtf"},
  {"image/bmp", "image/x-bmp"},
  {"image/bmp", "image/x-MS-bmp"},
};

bool MimeTokenChar(char value) {
  return g_ascii_isalnum(value) || value == 0x60 || (value && strchr("!#$%&'*+-.^_|~", value));
}

std::string LowerAscii(std::string_view value) {
  std::string lower(value);
  std::transform(lower.begin(), lower.end(), lower.begin(), [](char ch) { return g_ascii_tolower(ch); });
  return lower;
}

bool IsClipboardTransportType(std::string_view type) {
  constexpr std::string_view reserved[] = {
      "text/uri-list", "text/x-moz-url", "text/x-moz-url-data", "text/x-moz-url-desc",
      "application/vnd.portal.filetransfer", "application/vnd.portal.files",
      "application/x-gnome-icon-list", "application/x-gnome-copied-files",
      "application/x-kde-cutselection", "application/x-kde-urilist", "application/x-kde4-urilist",
      "application/x-kde-suggestedfilename", "application/x-kde-passwordmanagerhint",
      "application/x-moz-file", "application/x-qt-windows-mime",
      "application/x-gtk-text-buffer-contents",
  };
  return type.starts_with("x-special/") || type.starts_with("application/x-osmium-") ||
         std::find(std::begin(reserved), std::end(reserved), type) != std::end(reserved);
}

// GTK transports MIME targets as selection bytes. Canonicalize the media type
// only; a custom application's parameter spelling may be part of its format.
std::string CanonicalMime(std::string_view mime) {
  if (mime.empty() || mime.size() > 255 || !g_utf8_validate(mime.data(), mime.size(), nullptr)) return {};
  const size_t separator = mime.find(';');
  auto type = mime.substr(0, separator);
  while (!type.empty() && (type.back() == ' ' || type.back() == '\t')) type.remove_suffix(1);
  const size_t slash = type.find('/');
  if (slash == 0 || slash == std::string_view::npos || slash == type.size() - 1 ||
      type.substr(0, slash) == "*" || type.substr(slash + 1) == "*" ||
      !std::all_of(type.begin(), type.begin() + slash, MimeTokenChar) ||
      !std::all_of(type.begin() + slash + 1, type.end(), MimeTokenChar)) return {};
  auto name = LowerAscii(type);
  if (IsClipboardTransportType(name)) return {};
  for (const auto& alias : kNativeAliases) {
    if (alias.readAlias && g_ascii_strcasecmp(name.c_str(), alias.target) == 0) {
      name = alias.format;
      break;
    }
  }
  if (separator == std::string_view::npos) return name;

  const auto parameters = mime.substr(separator + 1);
  if (std::any_of(parameters.begin(), parameters.end(), [](unsigned char ch) {
        return (ch < 32 && ch != '\t') || ch == 127;
      })) return {};
  const auto first = parameters.find_first_not_of(" \t");
  const auto last = parameters.find_last_not_of(" \t");
  if (first == std::string_view::npos) return {};
  if (name == "text/plain" && LowerAscii(parameters.substr(first, last - first + 1)) == "charset=utf-8") {
    return "text/plain;charset=utf-8";
  }
  return name.append(mime.substr(separator));
}
std::string FormatForTarget(std::string_view target) {
  if (target == "UTF8_STRING") return "text/plain;charset=utf-8";
  if (target == "COMPOUND_TEXT") return "gtk:COMPOUND_TEXT";
  if (target == "STRING") return "gtk:STRING";
  return CanonicalMime(target);
}

FlValue* Argument(FlMethodCall* call, const char* key) {
  auto* args = fl_method_call_get_args(call);
  return args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
             ? fl_value_lookup_string(args, key)
             : nullptr;
}

bool BoolArg(FlMethodCall* call, const char* key) {
  auto* value = Argument(call, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}

const char* ReadString(FlValue* value, size_t limit) {
  if (!value || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) return nullptr;
  const char* text = fl_value_get_string(value);
  return text && strlen(text) <= limit ? text : nullptr;
}

const uint8_t* ReadBytes(FlValue* value, size_t length) {
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_UINT8_LIST &&
                 fl_value_get_length(value) == length
             ? fl_value_get_uint8_list(value)
             : nullptr;
}

bool ValidSource(const uint8_t* source) {
  return source && std::any_of(source, source + kSourceSize, [](uint8_t byte) { return byte != 0; });
}

bool ValidStamp(const uint8_t* stamp, size_t length) {
  return stamp && length == kStampSize && !(stamp[kSourceOffset - 1] & 0x80) &&
         ValidSource(stamp + kSourceOffset);
}

void RespondStatus(FlMethodCall* call, int status) {
  g_autoptr(FlValue) value = fl_value_new_int(status);
  fl_method_call_respond_success(call, value, nullptr);
}

bool IsWayland(GtkWindow* window) {
#ifdef GDK_WINDOWING_WAYLAND
  return GDK_IS_WAYLAND_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window)));
#else
  (void)window;
  return false;
#endif
}

bool CanReadRevision(GtkWindow* window) {
  // The Wayland compositor only reports clipboard changes to the focused app.
  return !IsWayland(window) || gtk_window_is_active(window);
}

const char* NativeTargetForFormat(GtkWindow* window, const char* name) {
  const std::string_view format(name);
  if (format.starts_with("gtk:")) {
    if (!IsWayland(window) && (format == "gtk:COMPOUND_TEXT" || format == "gtk:STRING")) return name + 4;
    return nullptr;
  }
  return CanonicalMime(format).empty() ? nullptr : name;
}

// GtkClipboard reports ownership changes even when the new selection has the
// same bytes. The X11 owner check also catches a pending notification from
// another window before a write can replace its selection.
struct ClipboardState {
  explicit ClipboardState(GtkClipboard* board) : board(board), owner(Owner()) {
    g_signal_connect(board, "owner-change", G_CALLBACK(+[](
        GtkClipboard*, GdkEventOwnerChange*, gpointer data) {
      auto* state = static_cast<ClipboardState*>(data);
      state->owner = state->Owner();
      ++state->revision;
    }), this);
  }

  unsigned long Owner() const {
#ifdef GDK_WINDOWING_X11
    auto* display = gtk_clipboard_get_display(board);
    if (GDK_IS_X11_DISPLAY(display)) {
      return XGetSelectionOwner(gdk_x11_display_get_xdisplay(display),
          gdk_x11_atom_to_xatom_for_display(display, GDK_SELECTION_CLIPBOARD));
    }
#endif
    return 0;
  }

  int64_t Revision() {
    const auto current = Owner();
    if (current != owner) {
      owner = current;
      ++revision;
    }
    return revision;
  }

  GtkClipboard* board;
  unsigned long owner;
  int64_t revision = 1;
};

ClipboardState* StateFor(GtkClipboard* board) {
  constexpr char key[] = "osmium-session-clipboard";
  auto* state = static_cast<ClipboardState*>(g_object_get_data(G_OBJECT(board), key));
  if (!state) {
    state = new ClipboardState(board);
    g_object_set_data_full(G_OBJECT(board), key, state, [](gpointer data) {
      delete static_cast<ClipboardState*>(data);
    });
  }
  return state;
}

GdkAtom Target(const char* name) {
  return gdk_atom_intern_static_string(name);
}

bool HasTarget(GdkAtom* targets, int count, const char* name) {
  return count > 0 && std::find(targets, targets + count, Target(name)) != targets + count;
}

struct ReadRequest {
  ReadRequest(ClipboardState* state, GtkWindow* window, FlMethodCall* call)
      : state(state), window(GTK_WINDOW(g_object_ref(window))),
        board(GTK_CLIPBOARD(g_object_ref(state->board))),
        call(FL_METHOD_CALL(g_object_ref(call))), snapshot(fl_value_new_map()),
        representations(fl_value_new_map()) {}

  ~ReadRequest() {
    fl_value_unref(snapshot);
    fl_value_unref(representations);
    g_object_unref(call);
    g_object_unref(board);
    g_object_unref(window);
  }

  void Start() {
    if (!CanReadRevision(window)) {
      Finish();
      return;
    }
    revision = state->Revision();
    fl_value_set_string_take(snapshot, "revision", fl_value_new_int(revision));
    formats = BoolArg(call, "includeTextAndImage");
    files = BoolArg(call, "includeFiles");
    auto* maxBytes = Argument(call, "maxBytes");
    if (maxBytes && fl_value_get_type(maxBytes) == FL_VALUE_TYPE_INT) {
      maxContent = std::clamp<int64_t>(fl_value_get_int(maxBytes), 0, kMaxContent);
    }
    auto* last = Argument(call, "previousRevision");
    const bool changed = last && fl_value_get_type(last) == FL_VALUE_TYPE_INT &&
                         fl_value_get_int(last) != revision;
    if ((!formats && !files) || (!changed && !BoolArg(call, "manual"))) {
      Finish();
      return;
    }
    gtk_clipboard_request_targets(board, +[](GtkClipboard*, GdkAtom* targets,
                                             int count, gpointer data) {
      static_cast<ReadRequest*>(data)->ReadTargets(targets, count);
    }, this);
  }

  void ReadTargets(GdkAtom* targets, int count) {
    if (!CanReadRevision(window) || state->Revision() != revision) {
      Finish();
      return;
    }
    if (!targets) {
      Finish(state->owner != 0);
      return;
    }
    checkOrigin = HasTarget(targets, count, kOrigin);
    if (formats) {
      for (int index = 0; index < count; ++index) {
        g_autofree gchar* target = gdk_atom_name(targets[index]);
        if (!target) continue;
        auto name = FormatForTarget(target);
        if (name.empty() || (IsWayland(window) && name.starts_with("gtk:"))) continue;
        const bool exact = name == target;
        const auto existing = std::find_if(available.begin(), available.end(), [&name](const auto& item) {
          return item.name == name;
        });
        if (existing == available.end()) {
          available.push_back({std::move(name), {targets[index]}});
        } else if (exact) {
          existing->targets.insert(existing->targets.begin(), targets[index]);
        } else {
          existing->targets.push_back(targets[index]);
        }
      }
    }
    gnomeFiles = HasTarget(targets, count, kGnomeFiles);
    if (gnomeFiles || HasTarget(targets, count, kUris)) {
      if (gnomeFiles && !files) {
        Finish();
        return;
      }
      fileTarget = Target(gnomeFiles ? kGnomeFiles : kUris);
    }
    ContinueRead();
  }

  void ReadPaths(GtkSelectionData* selection) {
    const int length = gtk_selection_data_get_length(selection);
    if (length <= 0 || static_cast<size_t>(length) > kMaxUris) {
      Finish(files);
      return;
    }
    const auto* bytes = reinterpret_cast<const char*>(gtk_selection_data_get_data(selection));
    std::string list(bytes, length);
    if (gnomeFiles) {
      const auto eol = list.find('\n');
      const auto action = list.substr(0, eol);
      if (eol == std::string::npos ||
          (action != "copy" && action != "cut" && action != "copy\r" && action != "cut\r")) {
        Finish(true);
        return;
      }
      list.erase(0, eol + 1);
    }
    g_auto(GStrv) uris = g_uri_list_extract_uris(list.c_str());
    g_autoptr(FlValue) paths = fl_value_new_list();
    for (auto** uri = uris; uri && *uri; ++uri) {
      g_autofree char* host = nullptr;
      g_autofree char* path = g_filename_from_uri(*uri, &host, nullptr);
      if (!path || (host && g_ascii_strcasecmp(host, "localhost") != 0) ||
          !g_utf8_validate(path, -1, nullptr)) continue;
      fl_value_append_take(paths, fl_value_new_string(path));
    }
    if (fl_value_get_length(paths) > 0) {
      if (files) fl_value_set_string_take(snapshot, "paths", g_steal_pointer(&paths));
      Finish();
      return;
    }
    if (gnomeFiles) {
      Finish(true);
      return;
    }
    // Browsers may expose a web URL and a separate plain-text representation.
    ContinueRead();
  }

  void ReadNext() {
    if (!CanReadRevision(window) || state->Revision() != revision) {
      Finish();
      return;
    }
    if (checkOrigin) {
      checkOrigin = false;
      gtk_clipboard_request_contents(board, Target(kOrigin), +[](
          GtkClipboard*, GtkSelectionData* selection, gpointer data) {
        auto* request = static_cast<ReadRequest*>(data);
        const auto length = gtk_selection_data_get_length(selection);
        const auto* bytes = gtk_selection_data_get_data(selection);
        if (bytes && gtk_selection_data_get_format(selection) == 8 &&
            ValidStamp(bytes, length)) {
          request->Finish();
        } else {
          request->ContinueRead();
        }
      }, this);
      return;
    }
    if (fileTarget != GDK_NONE) {
      gtk_clipboard_request_contents(board, std::exchange(fileTarget, GDK_NONE), +[](
          GtkClipboard*, GtkSelectionData* selection, gpointer data) {
        static_cast<ReadRequest*>(data)->ReadPaths(selection);
      }, this);
      return;
    }
    if (available.size() > kMaxFormats) {
      Finish();
      return;
    }
    if (nextFormat == available.size()) {
      if (fl_value_get_length(representations)) {
        fl_value_set_string(snapshot, "formats", representations);
      }
      Finish(failedRead && !fl_value_get_length(representations));
      return;
    }
    gtk_clipboard_request_contents(board, available[nextFormat].targets[nextAlias], +[](
        GtkClipboard*, GtkSelectionData* selection, gpointer data) {
      auto* request = static_cast<ReadRequest*>(data);
      request->ReadRepresentation(selection);
    }, this);
  }

  void ContinueRead() {
    // GTK clears the X11 selection property after the callback returns.
    // Let it finish before the next request can start an incremental read.
    g_idle_add(+[](gpointer data) -> gboolean {
      static_cast<ReadRequest*>(data)->ReadNext();
      return G_SOURCE_REMOVE;
    }, this);
  }

  void ReadRepresentation(GtkSelectionData* selection) {
    const auto length = gtk_selection_data_get_length(selection);
    const auto* bytes = gtk_selection_data_get_data(selection);
    const bool failed = length < 0 || (length > 0 && !bytes);
    if (failed || gtk_selection_data_get_format(selection) != 8) {
      if (++nextAlias == available[nextFormat].targets.size()) {
        failedRead |= failed;
        ++nextFormat;
        nextAlias = 0;
      }
      ContinueRead();
      return;
    }
    totalBytes += length;
    if (totalBytes > maxContent) {
      fl_value_set_string_take(snapshot, "tooLarge", fl_value_new_bool(true));
      Finish();
      return;
    }
    const auto* buffer = bytes ? bytes : reinterpret_cast<const guchar*>("");
    fl_value_set_string_take(representations, available[nextFormat].name.c_str(),
                             fl_value_new_uint8_list(buffer, length));
    ++nextFormat;
    nextAlias = 0;
    ContinueRead();
  }

  void Finish(bool retry = false) {
    std::unique_ptr<ReadRequest> done(this);
    if (revision == 0 || !CanReadRevision(window)) {
      g_autoptr(FlValue) unavailable = fl_value_new_map();
      fl_value_set_string_take(unavailable, "unavailable", fl_value_new_bool(true));
      fl_method_call_respond_success(call, unavailable, nullptr);
      return;
    }
    if (state->Revision() != revision) {
      g_autoptr(FlValue) stale = fl_value_new_map();
      fl_value_set_string_take(stale, "revision", fl_value_new_int(revision));
      fl_value_set_string_take(stale, "retry", fl_value_new_bool(true));
      fl_method_call_respond_success(call, stale, nullptr);
      return;
    }
    if (retry) fl_value_set_string_take(snapshot, "retry", fl_value_new_bool(true));
    fl_method_call_respond_success(call, snapshot, nullptr);
  }

  ClipboardState* state;
  GtkWindow* window;
  GtkClipboard* board;
  FlMethodCall* call;
  FlValue* snapshot;
  FlValue* representations;
  int64_t revision = 0;
  struct Representation {
    std::string name;
    std::vector<GdkAtom> targets;
  };
  std::vector<Representation> available;
  size_t nextFormat = 0;
  size_t nextAlias = 0;
  size_t totalBytes = 0;
  size_t maxContent = kDefaultReadLimit;
  GdkAtom fileTarget = GDK_NONE;
  bool formats = false;
  bool files = false;
  bool failedRead = false;
  bool checkOrigin = false;
  bool gnomeFiles = false;
};

struct ClipboardContent {
  ~ClipboardContent() {
    if (publishedValues) fl_value_unref(publishedValues);
    g_clear_object(&nativeOwner);
  }

  struct Entry {
    GdkAtom target;
    const guchar* bytes;
    size_t length;
  };

  void Add(const char* target, const guchar* bytes, size_t length) {
    entries.push_back({gdk_atom_intern(target, FALSE), bytes, length});
  }

  void AddAlias(const char* alias, const Entry& entry) {
    const auto target = Target(alias);
    if (std::none_of(entries.begin(), entries.end(), [target](const auto& candidate) {
          return candidate.target == target;
        })) {
      entries.push_back({target, entry.bytes, entry.length});
    }
  }

  std::vector<Entry> entries;
  FlValue* publishedValues = nullptr;
  GdkWindow* nativeOwner = nullptr;
  std::array<uint8_t, kStampSize> stamp;
};

void ServeClipboard(GtkClipboard*, GtkSelectionData* selection, guint index, gpointer data) {
  const auto& content = *static_cast<ClipboardContent*>(g_object_get_data(G_OBJECT(data), kContentKey));
  const auto& entry = content.entries[index];
  gtk_selection_data_set(selection, entry.target, 8, entry.bytes, entry.length);
}

struct WriteRequest {
  WriteRequest(ClipboardState* state, GtkWindow* window, FlMethodCall* call, int64_t expected)
      : state(state), window(GTK_WINDOW(g_object_ref(window))),
        board(GTK_CLIPBOARD(g_object_ref(state->board))),
        call(FL_METHOD_CALL(g_object_ref(call))), expected(expected) {}

  ~WriteRequest() {
    g_object_unref(call);
    g_object_unref(board);
    g_object_unref(window);
  }

  int Write() {
    if (!CanReadRevision(window)) return 0;
    if (state->Revision() != expected) return 2;
    auto* value = Argument(call, "value");
    if (!value || fl_value_get_type(value) != FL_VALUE_TYPE_MAP) return 0;
    auto* formats = fl_value_lookup_string(value, "formats");
    const auto* stamp = ReadBytes(Argument(call, "stamp"), kStampSize);
    if (!formats || !ValidStamp(stamp, kStampSize) || !SetFormats(formats)) return 0;
    memcpy(content->stamp.data(), stamp, kStampSize);
    return Publish();
  }

  bool SetFormats(FlValue* formats) {
    if (fl_value_get_type(formats) != FL_VALUE_TYPE_MAP || fl_value_get_length(formats) > kMaxFormats) return false;
    size_t total = 0;
    for (size_t index = 0; index < fl_value_get_length(formats); ++index) {
      const char* name = ReadString(fl_value_get_map_key(formats, index), 255);
      if (!name) return false;
      const char* target = NativeTargetForFormat(window, name);
      if (!target) continue;
      auto* value = fl_value_get_map_value(formats, index);
      if (fl_value_get_type(value) != FL_VALUE_TYPE_UINT8_LIST) return false;
      const auto length = fl_value_get_length(value);
      if (length > kMaxContent - total) return false;
      total += length;
      const auto* bytes = fl_value_get_uint8_list(value);
      content->Add(target, bytes ? bytes : reinterpret_cast<const guchar*>(""), length);
    }
    for (const auto& alias : kNativeAliases) {
      const auto target = Target(alias.format);
      const auto& entries = content->entries;
      const auto entry = std::find_if(entries.begin(), entries.end(),
          [target](const auto& item) { return item.target == target; });
      if (entry != entries.end()) {
        const auto original = *entry;
        content->AddAlias(alias.target, original);
      }
    }
    if (content->entries.empty()) return false;
    content->publishedValues = fl_value_ref(formats);
    return true;
  }

  int Publish() {
    g_autoptr(GtkTargetList) targets = gtk_target_list_new(nullptr, 0);
    content->Add(kOrigin, content->stamp.data(), content->stamp.size());
    for (size_t index = 0; index < content->entries.size(); ++index) {
      gtk_target_list_add(targets, content->entries[index].target, 0, index);
    }
    if (!CanReadRevision(window)) return 0;
    if (state->Revision() != expected) return 2;
    gint count = 0;
    auto* table = gtk_target_table_new_from_list(targets, &count);
    g_autoptr(GObject) owner = G_OBJECT(g_object_new(G_TYPE_OBJECT, nullptr));
    auto* published = content.release();
    g_object_set_data_full(owner, kContentKey, published,
        +[](gpointer data) { delete static_cast<ClipboardContent*>(data); });
    const bool written = gtk_clipboard_set_with_owner(board, table, count, ServeClipboard,
        +[](GtkClipboard*, gpointer data) { g_object_unref(data); }, owner);
    gtk_target_table_free(table, count);
    if (written) {
      // The clipboard clear callback releases our reference to the owner.
      g_steal_pointer(&owner);
      auto* display = gtk_clipboard_get_display(board);
      auto* ownerWindow = gdk_selection_owner_get_for_display(display, GDK_SELECTION_CLIPBOARD);
      if (ownerWindow && gdk_window_get_window_type(ownerWindow) != GDK_WINDOW_FOREIGN) {
        published->nativeOwner = GDK_WINDOW(g_object_ref(ownerWindow));
      }
      state->owner = state->Owner();
      ++state->revision;
    }
    return written ? 1 : 0;
  }

  ClipboardState* state;
  GtkWindow* window;
  GtkClipboard* board;
  FlMethodCall* call;
  int64_t expected;
  std::unique_ptr<ClipboardContent> content = std::make_unique<ClipboardContent>();
};

bool ClearSessionClipboard(GtkWindow* window, ClipboardState* state, const uint8_t* source) {
  if (!ValidSource(source) || !CanReadRevision(window)) return false;
  auto* board = state->board;
  auto* owner = gtk_clipboard_get_owner(board);
  if (!owner) return false;
  g_autoptr(GObject) heldOwner = G_OBJECT(g_object_ref(owner));
  const auto* content = static_cast<const ClipboardContent*>(g_object_get_data(owner, kContentKey));
  if (!content || !content->nativeOwner ||
      memcmp(content->stamp.data() + kSourceOffset, source, kSourceSize) != 0) return false;

  auto* display = gtk_clipboard_get_display(board);
  // Flush compositor cancellation events before checking the Wayland owner.
  if (IsWayland(window)) gdk_display_sync(display);
#ifdef GDK_WINDOWING_X11
  // Keep another process from taking the selection between the X11 check and clear.
  const bool x11 = GDK_IS_X11_DISPLAY(display);
  if (x11) gdk_x11_display_grab(display);
#endif
  bool cleared = false;
  if (CanReadRevision(window) && gtk_clipboard_get_owner(board) == heldOwner &&
      gdk_selection_owner_get_for_display(display, GDK_SELECTION_CLIPBOARD) == content->nativeOwner) {
    gtk_clipboard_clear(board);
    cleared = gdk_selection_owner_get_for_display(display, GDK_SELECTION_CLIPBOARD) == nullptr;
    if (cleared) {
      state->owner = 0;
      ++state->revision;
    }
  }
#ifdef GDK_WINDOWING_X11
  if (x11) gdk_x11_display_ungrab(display);
#endif
  return cleared;
}

}  // namespace

bool HandleSessionClipboard(GtkWindow* window, FlMethodCall* call) {
  const char* method = fl_method_call_get_name(call);
  const bool read = strcmp(method, "readSessionClipboard") == 0;
  const bool clear = strcmp(method, "clearSessionClipboard") == 0;
  if (!read && !clear && strcmp(method, "writeSessionClipboard") != 0) return false;
  auto* board = gtk_widget_get_clipboard(GTK_WIDGET(window), GDK_SELECTION_CLIPBOARD);
  auto* state = StateFor(board);
  if (clear) {
    const auto* source = ReadBytes(Argument(call, "sourceUuid"), kSourceSize);
    g_autoptr(FlValue) value = fl_value_new_bool(ClearSessionClipboard(window, state, source));
    fl_method_call_respond_success(call, value, nullptr);
    return true;
  }
  constexpr char focusSignal[] = "osmium-clipboard-focus-signal";
  if (IsWayland(window) && !g_object_get_data(G_OBJECT(window), focusSignal)) {
    g_signal_connect_object(window, "notify::is-active", G_CALLBACK(+[](
        GtkWindow*, GParamSpec*, GtkClipboard* board) {
      ++StateFor(board)->revision;
    }), G_OBJECT(board), GConnectFlags{});
    g_object_set_data(G_OBJECT(window), focusSignal, GINT_TO_POINTER(1));
  }
  // Let pending GDK owner-change events run before comparing revisions.
  if (read) {
    g_idle_add(+[](gpointer data) -> gboolean {
      static_cast<ReadRequest*>(data)->Start();
      return G_SOURCE_REMOVE;
    }, new ReadRequest(state, window, call));
  } else {
    auto* revision = Argument(call, "expectedRevision");
    if (!revision || fl_value_get_type(revision) != FL_VALUE_TYPE_INT) {
      RespondStatus(call, 0);
      return true;
    }
    const auto expected = fl_value_get_int(revision);
    g_idle_add(+[](gpointer data) -> gboolean {
      std::unique_ptr<WriteRequest> request(static_cast<WriteRequest*>(data));
      RespondStatus(request->call, request->Write());
      return G_SOURCE_REMOVE;
    }, new WriteRequest(state, window, call, expected));
  }
  return true;
}
