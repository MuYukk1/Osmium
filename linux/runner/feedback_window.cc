#include "feedback_window.h"

#include <webkit2/webkit2.h>

#include <algorithm>
#include <cstring>
#include <string>

namespace {
constexpr char kWindow[] = "osmium-feedback-window";
constexpr char kEntry[] = "https://feedback.osmium.org.cn/client";

bool Allowed(const char* url) {
  if (!url) return false;
  if (std::strcmp(url, "about:blank") == 0) return true;
  g_autoptr(GUri) uri = g_uri_parse(url, G_URI_FLAGS_NONE, nullptr);
  if (!uri || g_strcmp0(g_uri_get_scheme(uri), "https") != 0 || g_uri_get_userinfo(uri) ||
      (g_uri_get_port(uri) != -1 && g_uri_get_port(uri) != 443)) return false;
  const auto* host = g_uri_get_host(uri);
  if (!host) return false;
  for (const auto* domain : {"feedback.osmium.org.cn", "web.osmium.org.cn", "api.osmium.org.cn",
                             "github.com", "login.microsoftonline.com", "login.live.com", "accounts.google.com",
                             "appleid.apple.com", "account.apple.com", "graph.qq.com", "open.weixin.qq.com",
                             "xui.ptlogin2.qq.com", "geetest.com", "geevisit.com", "gsensebot.com"}) {
    if (g_ascii_strcasecmp(host, domain) == 0) return true;
  }
  return g_str_has_suffix(host, ".geetest.com") || g_str_has_suffix(host, ".geevisit.com") ||
         g_str_has_suffix(host, ".gsensebot.com");
}

bool IsAttachment(WebKitWebView* view, const char* uri) {
  const char* page = view ? webkit_web_view_get_uri(view) : nullptr;
  return page && uri && g_str_has_prefix(uri, "blob:https://feedback.osmium.org.cn/") &&
         g_regex_match_simple("^https://feedback\\.osmium\\.org\\.cn/d/[1-9][0-9]{0,11}([?#]|$)", page,
                              GRegexCompileFlags{}, GRegexMatchFlags{});
}

gboolean SaveAttachment(WebKitDownload* download, const char* suggested, gpointer) {
  auto* view = webkit_download_get_web_view(download);
  const char* uri = webkit_uri_request_get_uri(webkit_download_get_request(download));
  auto* response = webkit_download_get_response(download);
  if (!IsAttachment(view, uri) || !response || webkit_uri_response_get_content_length(response) > 30000000 ||
      !suggested || !*suggested || std::strpbrk(suggested, "/\\") || suggested[0] == '.') {
    webkit_download_cancel(download);
    return TRUE;
  }
  auto* parent = gtk_widget_get_toplevel(GTK_WIDGET(view));
  auto* dialog = gtk_file_chooser_native_new(nullptr, GTK_WINDOW(parent), GTK_FILE_CHOOSER_ACTION_SAVE, nullptr, nullptr);
  gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(dialog), suggested);
  gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(dialog), TRUE);
  g_object_ref(download);
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT &&
      IsAttachment(webkit_download_get_web_view(download), uri)) {
    g_autofree gchar* location = gtk_file_chooser_get_uri(GTK_FILE_CHOOSER(dialog));
    if (location && g_str_has_prefix(location, "file:///")) {
      webkit_download_set_allow_overwrite(download, TRUE);
      webkit_download_set_destination(download, location);
    } else {
      webkit_download_cancel(download);
    }
  } else {
    webkit_download_cancel(download);
  }
  g_object_unref(dialog);
  g_object_unref(download);
  return TRUE;
}

void AttachmentStarted(WebKitWebContext*, WebKitDownload* download, gpointer) {
  const char* uri = webkit_uri_request_get_uri(webkit_download_get_request(download));
  if (!IsAttachment(webkit_download_get_web_view(download), uri)) {
    webkit_download_cancel(download);
    return;
  }
  g_signal_connect(download, "decide-destination", G_CALLBACK(SaveAttachment), nullptr);
}

gboolean Decide(WebKitWebView* view, WebKitPolicyDecision* decision, WebKitPolicyDecisionType type, gpointer) {
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) return FALSE;
  auto* action = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision));
  const char* url = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
  if (Allowed(url)) return FALSE;
  if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION && IsAttachment(view, url)) {
    webkit_policy_decision_download(decision);
    return TRUE;
  }
  webkit_policy_decision_ignore(decision);
  return TRUE;
}

GtkWidget* Popup(WebKitWebView* source, WebKitNavigationAction* action, gpointer parent) {
  const char* address = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
  if (!Allowed(address)) return nullptr;
  auto* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_transient_for(GTK_WINDOW(window), GTK_WINDOW(parent));
  gtk_window_set_destroy_with_parent(GTK_WINDOW(window), TRUE);
  gtk_window_set_title(GTK_WINDOW(window), gtk_window_get_title(GTK_WINDOW(parent)));
  gtk_window_set_default_size(GTK_WINDOW(window), 560, 700);
  auto* child = webkit_web_view_new_with_related_view(source);
  g_signal_connect(child, "decide-policy", G_CALLBACK(Decide), nullptr);
  g_signal_connect_swapped(child, "ready-to-show", G_CALLBACK(gtk_widget_show_all), window);
  g_signal_connect_swapped(child, "close", G_CALLBACK(gtk_widget_destroy), window);
  gtk_container_add(GTK_CONTAINER(window), child);
  return child;
}

void Ready(WebKitWebView* view, WebKitLoadEvent phase, gpointer) {
  if (phase != WEBKIT_LOAD_FINISHED || g_strcmp0(webkit_web_view_get_uri(view), kEntry) != 0) return;
  g_autofree gchar* source = static_cast<gchar*>(g_object_steal_data(G_OBJECT(view), "osmium-entry-script"));
  if (source) webkit_web_view_evaluate_javascript(view, source, -1, nullptr, nullptr, nullptr, nullptr, nullptr);
}

void Closed(GtkWidget* window, gpointer data) {
  auto* parent = gtk_window_get_transient_for(GTK_WINDOW(window));
  if (parent) g_object_set_data(G_OBJECT(parent), kWindow, nullptr);
  auto* call = FL_METHOD_CALL(data);
  g_autoptr(FlValue) result = fl_value_new_bool(true);
  fl_method_call_respond_success(call, result, nullptr);
  g_object_unref(call);
}
}

void CloseFeedbackWindow(GtkWindow* parent) {
  auto* current = static_cast<GtkWidget*>(g_object_get_data(G_OBJECT(parent), kWindow));
  if (current) gtk_widget_destroy(current);
}

bool OpenFeedbackWindow(GtkWindow* parent, FlMethodCall* call, const char* title, const char* ticket,
                        const char* target, FlValue* payload) {
  const bool suggest = g_strcmp0(target, "suggest") == 0;
  if (!suggest && g_strcmp0(target, "mine") != 0 && g_strcmp0(target, "report") != 0) return false;
  if (!title || !ticket || !payload || fl_value_get_type(payload) != FL_VALUE_TYPE_UINT8_LIST ||
      fl_value_get_length(payload) > 10000000 || ((!*ticket || suggest) && fl_value_get_length(payload))) return false;
  if (*ticket && (std::strlen(ticket) != 90 || !g_regex_match_simple("^fb_[a-zA-Z0-9_-]{43}\\.[a-zA-Z0-9_-]{43}$", ticket,
      GRegexCompileFlags{}, GRegexMatchFlags{}))) return false;
  CloseFeedbackWindow(parent);
  auto* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_transient_for(GTK_WINDOW(window), parent);
  gtk_window_set_destroy_with_parent(GTK_WINDOW(window), TRUE);
  gtk_window_set_title(GTK_WINDOW(window), title);
  gtk_window_set_default_size(GTK_WINDOW(window), 1120, 780);
  g_object_set_data(G_OBJECT(parent), kWindow, window);
  g_signal_connect(window, "destroy", G_CALLBACK(Closed), g_object_ref(call));
  g_autoptr(WebKitWebContext) context = webkit_web_context_new_ephemeral();
  g_signal_connect(context, "download-started", G_CALLBACK(AttachmentStarted), nullptr);
  auto* view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(context));
  webkit_settings_set_javascript_can_open_windows_automatically(webkit_web_view_get_settings(view), TRUE);
  g_signal_connect(view, "decide-policy", G_CALLBACK(Decide), nullptr);
  g_signal_connect(view, "create", G_CALLBACK(Popup), window);
  g_signal_connect(view, "load-changed", G_CALLBACK(Ready), nullptr);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  std::string script = "if (window === top && location.href === 'https://feedback.osmium.org.cn/client') {";
  const auto* data = fl_value_get_uint8_list(payload);
  const size_t size = fl_value_get_length(payload);
  constexpr size_t step = 96 * 1024;
  for (size_t start = 0; start < size; start += step) {
    g_autofree gchar* text = g_base64_encode(data + start, std::min(step, size - start));
    script += "window.osmiumFeedbackChunk('";
    script += text;
    script += "');";
  }
  if (*ticket) {
    script += "void window.osmiumFeedbackLogin('";
    script += ticket;
    script += "',";
  } else {
    script += "window.osmiumFeedbackManual(";
  }
  script += "'";
  script += target;
  script += "');}";
  g_object_set_data_full(G_OBJECT(view), "osmium-entry-script", g_strdup(script.c_str()), g_free);
  gtk_widget_show_all(window);
  webkit_web_view_load_uri(view, kEntry);
  return true;
}
