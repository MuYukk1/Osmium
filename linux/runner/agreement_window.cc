#include "agreement_window.h"

#include <webkit2/webkit2.h>

namespace {
gboolean DecideAgreement(WebKitWebView* view, WebKitPolicyDecision* decision,
                         WebKitPolicyDecisionType type, gpointer) {
  const auto* address = static_cast<const char*>(g_object_get_data(G_OBJECT(view), "osmium-agreement"));
  if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
    auto* action = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision));
    const auto* uri = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
    if (g_strcmp0(uri, address) == 0) return FALSE;
  } else if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
    auto* response = webkit_response_policy_decision_get_response(WEBKIT_RESPONSE_POLICY_DECISION(decision));
    if (g_strcmp0(webkit_uri_response_get_uri(response), address) == 0 &&
        webkit_response_policy_decision_is_mime_type_supported(WEBKIT_RESPONSE_POLICY_DECISION(decision))) {
      return FALSE;
    }
  }
  webkit_policy_decision_ignore(decision);
  return TRUE;
}

void CancelDownload(WebKitWebContext*, WebKitDownload* download, gpointer) {
  webkit_download_cancel(download);
}
}

bool OpenAgreementWindow(GtkWindow* parent, const char* title, const char* address) {
  if (!parent || !title || !address) return false;
  g_autoptr(GUri) uri = g_uri_parse(address, G_URI_FLAGS_NONE, nullptr);
  if (!uri || !g_uri_get_host(uri) || g_uri_get_userinfo(uri) || g_uri_get_fragment(uri) ||
      (g_strcmp0(g_uri_get_scheme(uri), "https") != 0 && g_strcmp0(g_uri_get_scheme(uri), "http") != 0) ||
      !g_regex_match_simple("/api/legal/(terms|privacy|cross-border|recipients)$", g_uri_get_path(uri),
                            GRegexCompileFlags{}, GRegexMatchFlags{})) return false;
  auto* window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  gtk_window_set_transient_for(window, parent);
  gtk_window_set_destroy_with_parent(window, TRUE);
  gtk_window_set_modal(window, TRUE);
  gtk_window_set_title(window, title);
  gtk_window_set_default_size(window, 860, 720);
  g_autoptr(WebKitWebContext) context = webkit_web_context_new_ephemeral();
  g_signal_connect(context, "download-started", G_CALLBACK(CancelDownload), nullptr);
  auto* view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(context));
  auto* settings = webkit_web_view_get_settings(view);
  webkit_settings_set_enable_javascript(settings, FALSE);
  webkit_settings_set_enable_page_cache(settings, FALSE);
  g_object_set_data_full(G_OBJECT(view), "osmium-agreement", g_strdup(address), g_free);
  g_signal_connect(view, "decide-policy", G_CALLBACK(DecideAgreement), nullptr);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show_all(GTK_WIDGET(window));
  webkit_web_view_load_uri(view, address);
  return true;
}
