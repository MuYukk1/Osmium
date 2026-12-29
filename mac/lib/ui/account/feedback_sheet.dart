import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_network/feedback.dart';

import '../../core/strings.dart';
import '../../state/app_controller.dart';
import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import 'feedback_webview_page.dart';

Future<void> showFeedbackSheet(BuildContext context) => showMacosSheet<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => Consumer(
    builder: (context, ref, _) {
      final owner = ref.watch(
        appControllerProvider.select(
          (app) => app.accountService.feedbackUserId,
        ),
      );
      return _FeedbackSheet(key: ValueKey(owner), owner: owner);
    },
  ),
);

class _FeedbackSheet extends ConsumerStatefulWidget {
  const _FeedbackSheet({super.key, required this.owner});
  final String? owner;

  @override
  ConsumerState<_FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends ConsumerState<_FeedbackSheet> {
  final _selected = <FeedbackRecord>{};
  late final _logs = widget.owner == null
      ? Future.value(<FeedbackRecord>[])
      : ref.read(accountServiceProvider).feedbackRecords(widget.owner!);
  bool _busy = false;
  bool _failed = false;
  bool _tooLarge = false;
  bool _lastMine = false;

  Future<void> _open({
    bool mine = false,
    bool manual = false,
    FeedbackRecord? latest,
  }) async {
    final account = ref.read(accountServiceProvider);
    if (_busy || widget.owner != account.feedbackUserId) return;
    setState(() {
      _busy = true;
      _lastMine = mine;
      _failed = false;
      _tooLarge = false;
    });
    final portal = FeedbackPortal(
      account,
      (entry, changed) => openFeedbackWebView(context, entry, changed),
    );
    final bool ok;
    try {
      ok = await portal.launch(
        target: mine ? FeedbackTarget.mine : FeedbackTarget.report,
        manual: manual,
        logs: manual
            ? []
            : latest == null
            ? _selected.toList()
            : [latest],
      );
    } on FeedbackSizeExceeded {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _tooLarge = true;
      });
      return;
    }
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _failed = true;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final muted = TextStyle(color: OsmiumMacTheme.secondaryText(context));
    return OsmiumSheet(
      title: l.feedbackTitle,
      width: 570,
      actions: [
        OsmiumButton(
          controlSize: ControlSize.large,
          secondary: true,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: OsmiumText(l.actionCancel),
        ),
        OsmiumButton(
          controlSize: ControlSize.large,
          secondary: true,
          onPressed: _busy ? null : () => _open(mine: true),
          child: OsmiumText(
            _selected.isEmpty ? l.feedbackMine : l.feedbackUpdate,
          ),
        ),
        OsmiumButton(
          controlSize: ControlSize.large,
          onPressed: _busy ? null : () => _open(),
          child: OsmiumText(
            _selected.isEmpty ? l.feedbackNew : l.feedbackUpload,
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (widget.owner == null)
            OsmiumText(l.feedbackManual)
          else ...[
            OsmiumText(l.feedbackHint, style: muted),
            FutureBuilder<List<FeedbackRecord>>(
              future: _logs,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CupertinoActivityIndicator());
                }
                final logs = snapshot.data ?? const <FeedbackRecord>[];
                if (logs.isEmpty) {
                  return OsmiumText(
                    snapshot.hasError ? l.feedbackReadFailed : l.feedbackEmpty,
                  );
                }
                final latest = logs
                    .where((record) => !record.legacy)
                    .firstOrNull;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    if (latest != null)
                      OsmiumButton(
                        secondary: true,
                        onPressed: _busy ? null : () => _open(latest: latest),
                        child: OsmiumText(l.feedbackLatest),
                      ),
                    Row(
                      children: [
                        Expanded(child: OsmiumText(l.feedbackLocal)),
                        OsmiumText('${_selected.length}/6', style: muted),
                      ],
                    ),
                    for (final item in logs) _row(item),
                  ],
                );
              },
            ),
          ],
          if (_busy) const Center(child: CupertinoActivityIndicator()),
          if (_tooLarge) OsmiumText(l.feedbackSizeExceeded),
          if (_failed) ...[
            OsmiumText(l.feedbackOpenFailed),
            OsmiumButton(
              secondary: true,
              onPressed: () => _open(mine: _lastMine, manual: true),
              child: OsmiumText(l.feedbackWeb),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(FeedbackRecord item) {
    final l = context.l10n;
    final checked = _selected.contains(item);
    final enabled = !_busy && (_selected.length < 6 || checked);
    final label = [
      item.displayTime,
      item.host ? l.feedbackHost : l.feedbackController,
      if (item.legacy) l.feedbackLegacy,
    ].join(' - ');
    void toggle() {
      if (!enabled) return;
      setState(() {
        _tooLarge = false;
        if (!_selected.remove(item) && _selected.length < 6) {
          _selected.add(item);
        }
      });
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? toggle : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          spacing: 10,
          children: [
            MacosCheckbox(
              value: checked,
              onChanged: enabled ? (_) => toggle() : null,
              semanticLabel: label,
            ),
            Expanded(
              child: OsmiumText(
                label,
                style: enabled
                    ? null
                    : TextStyle(color: OsmiumMacTheme.secondaryText(context)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
