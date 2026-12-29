import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart' show MiuixCircularProgressIndicator;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_network/feedback.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/storage/session_debug_log.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/me/feedback_webview_page.dart';

class FeedbackPage extends ConsumerWidget {
  const FeedbackPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appControllerProvider);
    final owner = app.accountService.feedbackUserId;
    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(
        Theme.of(context).brightness == Brightness.dark,
      ),
      body: Column(
        children: [
          MobileTopBar(title: context.l10n.feedbackTitle),
          Expanded(
            child: _FeedbackOptions(key: ValueKey(owner), owner: owner),
          ),
        ],
      ),
    );
  }
}

class _FeedbackOptions extends ConsumerStatefulWidget {
  const _FeedbackOptions({super.key, required this.owner});

  final String? owner;

  @override
  ConsumerState<_FeedbackOptions> createState() => _FeedbackOptionsState();
}

class _FeedbackOptionsState extends ConsumerState<_FeedbackOptions> {
  final _selected = <FeedbackRecord>{};
  late final _records = widget.owner == null
      ? Future.value(<FeedbackRecord>[])
      : SessionDebugLog.feedbackRecords(widget.owner!);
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
    final bool success;
    try {
      success = await portal.launch(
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
    setState(() {
      _busy = false;
      _failed = !success;
      if (success) _selected.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final l = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final primary = OsmiumColors.brand(dark);
    final muted = OsmiumColors.textMuted(dark);
    final enabled = app.settings.sessionDebugLogging;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: FutureBuilder<List<FeedbackRecord>>(
              future: _records,
              builder: (context, snapshot) {
                final records = snapshot.data ?? const <FeedbackRecord>[];
                final quick = records
                    .where((record) => !record.legacy)
                    .firstOrNull;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  children: [
                    MobileCard(
                      child: Column(
                        children: [
                          if (quick != null) ...[
                            MobileListTile(
                              icon: Icons.upload_file_outlined,
                              title: l.feedbackLatest,
                              subtitle: quick.displayTime,
                              enabled: !_busy,
                              onTap: () => _open(latest: quick),
                            ),
                            const MobileDivider(indent: 52),
                          ],
                          MobileListTile(
                            icon: Icons.forum_outlined,
                            title: _selected.isEmpty
                                ? l.feedbackMine
                                : l.feedbackUpdate,
                            enabled: !_busy,
                            onTap: () => _open(mine: true),
                          ),
                        ],
                      ),
                    ),
                    if (widget.owner == null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(l.feedbackManual),
                      )
                    else ...[
                      const SizedBox(height: 14),
                      MobileCard(
                        child: MobileListTile(
                          icon: Icons.bug_report_outlined,
                          title: l.sessionDebugMode,
                          subtitle: enabled
                              ? l.sessionDebugModeHint
                              : l.feedbackStartHint,
                          showChevron: false,
                          trailing: MobileSwitch(
                            value: enabled,
                            onChanged: _busy
                                ? null
                                : (value) => app.updateSettings(
                                    app.settings.copyWith(
                                      sessionDebugLogging: value,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 20, 10, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                l.feedbackLocal,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              '${_selected.length}/6',
                              style: TextStyle(color: primary),
                            ),
                          ],
                        ),
                      ),
                      if (snapshot.connectionState != ConnectionState.done)
                        const Center(
                          child: MiuixCircularProgressIndicator(
                            size: 22,
                            strokeWidth: 2,
                          ),
                        )
                      else if (records.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(
                            snapshot.hasError
                                ? l.feedbackReadFailed
                                : l.feedbackEmpty,
                            style: TextStyle(color: muted),
                          ),
                        )
                      else
                        MobileCard(
                          child: Column(
                            children: [
                              for (final (index, record)
                                  in records.indexed) ...[
                                if (index != 0) const MobileDivider(indent: 52),
                                MobileListTile(
                                  icon: record.host
                                      ? Icons.desktop_windows_outlined
                                      : Icons.phone_android_outlined,
                                  title: record.displayTime,
                                  subtitle: [
                                    record.host
                                        ? l.feedbackHost
                                        : l.feedbackController,
                                    if (record.legacy) l.feedbackLegacy,
                                  ].join(' - '),
                                  enabled:
                                      !_busy &&
                                      (_selected.length < 6 ||
                                          _selected.contains(record)),
                                  showChevron: false,
                                  trailing: Icon(
                                    _selected.contains(record)
                                        ? Icons.check_circle
                                        : Icons.radio_button_unchecked,
                                    color: _selected.contains(record)
                                        ? primary
                                        : muted,
                                  ),
                                  onTap: () => setState(() {
                                    _tooLarge = false;
                                    if (!_selected.remove(record) &&
                                        _selected.length < 6) {
                                      _selected.add(record);
                                    }
                                  }),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ],
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_tooLarge)
                  Text(
                    l.feedbackSizeExceeded,
                    style: TextStyle(color: OsmiumColors.dangerFg(dark)),
                  ),
                if (_failed) ...[
                  Text(
                    l.feedbackOpenFailed,
                    style: TextStyle(color: OsmiumColors.dangerFg(dark)),
                  ),
                  TextButton(
                    onPressed: () => _open(mine: _lastMine, manual: true),
                    child: Text(l.feedbackWeb),
                  ),
                ],
                if (widget.owner != null) ...[
                  Text(
                    l.feedbackHint,
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                ],
                if (_busy)
                  const Center(
                    child: MiuixCircularProgressIndicator(
                      size: 26,
                      strokeWidth: 2,
                    ),
                  )
                else
                  MobileBottomActionButton(
                    label: _selected.isEmpty ? l.feedbackNew : l.feedbackUpload,
                    danger: false,
                    onTap: () => _open(),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
