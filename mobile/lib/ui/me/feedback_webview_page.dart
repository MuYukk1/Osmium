import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/engine/harmony_platform.dart';
import 'package:osmium_network/feedback.dart';
import 'package:osmium_network/feedback_webview.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

Future<void> _enableFilePicker(WebViewController view) async {
  final platform = view.platform;
  if (platform is! AndroidWebViewController) return;
  await platform.setOnShowFileSelector((request) async {
    final uri = Uri.tryParse(await view.currentUrl() ?? '');
    if (request.mode == FileSelectorMode.save ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'feedback.osmium.org.cn' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty) {
      return [];
    }
    final images = request.acceptTypes.any((value) =>
        value.startsWith('image/') || value.startsWith('.png'));
    final files = await FilePicker.platform.pickFiles(
      type: images ? FileType.custom : FileType.any,
      allowedExtensions: images ? ['png', 'jpg', 'jpeg', 'webp'] : null,
      allowMultiple: request.mode == FileSelectorMode.openMultiple,
    );
    if (files == null || await view.currentUrl() != uri.toString()) return [];
    return files.paths
        .whereType<String>()
        .take(images ? 4 : 3)
        .map((path) => Uri.file(path).toString())
        .toList();
  });
}

Future<bool> openFeedbackWebView(
  BuildContext context,
  FeedbackEntry entry,
  Stream<void> accountChanged,
) async {
  if (!context.mounted) return false;
  if (isHarmonyOS) {
    final guard = accountChanged.listen(
      (_) => HarmonyPlatform.closeFeedbackWebView(),
    );
    try {
      return await HarmonyPlatform.openFeedbackWebView(entry);
    } finally {
      await guard.cancel();
    }
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (context) {
        final l = context.l10n;
        final dark = Theme.of(context).brightness == Brightness.dark;
        final foreground = OsmiumColors.textPrimary(dark);
        return Material(
          child: FeedbackWebView(
            entry: entry,
            configurePortal: _enableFilePicker,
            saveAttachment: (name, bytes) async {
              await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
            },
            title: Text(
              entry.target == FeedbackTarget.suggest
                  ? l.feedbackSuggest
                  : l.feedbackTitle,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
            failure: l.feedbackOpenFailed,
            closeLabel: l.actionClose,
            background: OsmiumColors.pageBg(dark),
            foreground: foreground,
            accountChanged: accountChanged,
          ),
        );
      },
    ),
  );
  return true;
}
