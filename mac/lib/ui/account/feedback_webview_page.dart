import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:osmium_network/feedback.dart';
import 'package:osmium_network/feedback_webview.dart';

import '../../core/strings.dart';
import '../../services/engine/platform_bridge.dart';
import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';

Future<bool> openFeedbackWebView(
  BuildContext context,
  FeedbackEntry entry,
  Stream<void> accountChanged,
) async {
  if (!context.mounted) return false;
  final title = entry.target == FeedbackTarget.suggest
      ? context.l10n.feedbackSuggest
      : context.l10n.feedbackTitle;
  if (Platform.isLinux) {
    final bridge = PlatformBridge();
    final guard = accountChanged.listen((_) => bridge.closeFeedbackWebView());
    try {
      return await bridge.openFeedbackWebView(entry, title);
    } finally {
      await guard.cancel();
    }
  }
  await Navigator.of(context).push<void>(
    CupertinoPageRoute<void>(
      builder: (context) {
        final l = context.l10n;
        final dark = OsmiumMacTheme.isDark(context);
        return FeedbackWebView(
          entry: entry,
          saveAttachment: (name, bytes) async {
            await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
          },
          title: OsmiumText(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          failure: l.feedbackOpenFailed,
          closeLabel: l.actionClose,
          background: dark
              ? OsmiumMacTheme.windowBackdropDark
              : OsmiumMacTheme.windowBackdropLight,
          foreground: OsmiumMacTheme.secondaryText(context),
          accountChanged: accountChanged,
        );
      },
    ),
  );
  return true;
}
