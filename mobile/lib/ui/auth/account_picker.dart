import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:osmium_network/account_vault.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

enum _Pick { add, switched }

Future<bool> showAccountPicker(
  BuildContext context,
  AppController app, {
  Future<void> Function()? openLogin,
}) async {
  final previous = app.isLoggedIn ? app.account?.userId : null;
  final server = app.accountService.apiBaseUrl;
  final pick = await showMiuixModalSheet<_Pick>(
    context: context,
    title: context.l10n.accountPickerTitle,
    builder: (_) => _AccountPicker(app: app, canAdd: openLogin != null),
  );
  if (!context.mounted || pick == null) return false;
  if (pick == _Pick.add && openLogin != null) {
    await openLogin();
    if (previous != null &&
        !app.isLoggedIn &&
        app.accountService.apiBaseUrl == server &&
        context.mounted) {
      final result = await app.changeAccount(userId: previous);
      if (context.mounted && result != AccountChange.done) {
        showMiuixToast(context, _error(context, result));
      }
    }
  }
  return app.isLoggedIn;
}

String _error(BuildContext context, AccountChange result) => switch (result) {
  AccountChange.expired => context.l10n.accountPickerExpired,
  AccountChange.busy => context.l10n.accountPickerBusy,
  _ => context.l10n.accountPickerFailed,
};

class _AccountPicker extends StatefulWidget {
  const _AccountPicker({required this.app, required this.canAdd});

  final AppController app;
  final bool canAdd;

  @override
  State<_AccountPicker> createState() => _AccountPickerState();
}

class _AccountPickerState extends State<_AccountPicker> {
  late final _accounts = widget.app.accountService.accounts;
  late Future<List<SavedAccount>> _list = _accounts.list();
  String? _busy;

  Future<void> _change([SavedAccount? target]) async {
    if (_busy != null || target?.current == true) return;
    if (target?.expired == true && !widget.canAdd) {
      Navigator.pop(context);
      return;
    }
    setState(() => _busy = target?.userId ?? '');
    final add = target == null || target.expired;
    final result = await widget.app.changeAccount(
      userId: add ? null : target.userId,
      allowed: () => mounted && ModalRoute.of(context)?.isCurrent == true,
    );
    if (!mounted) return;
    if (result == AccountChange.done) {
      Navigator.pop(context, add ? _Pick.add : _Pick.switched);
      return;
    }
    showMiuixToast(context, _error(context, result));
    setState(() {
      _busy = null;
      _list = _accounts.list();
    });
  }

  Future<void> _forget(SavedAccount row) async {
    if (_busy != null) return;
    final l = context.l10n;
    if (!await showMiuixConfirmDialog(
          context: context,
          title: l.accountPickerRemove,
          message: '${row.displayName}\n${l.accountPickerForget}',
          confirmLabel: l.accountPickerRemove,
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = row.userId);
    try {
      if (row.current) {
        if (!widget.app.canChangeAccount ||
            widget.app.accountService.session?.userId != row.userId) {
          showMiuixToast(context, l.accountPickerBusy);
          return;
        }
        await widget.app.logout();
      } else {
        await _accounts.forget(row.userId);
      }
    } catch (_) {
      if (mounted) showMiuixToast(context, l.accountPickerFailed);
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _list = _accounts.list();
        });
      }
    }
  }

  Widget _row(SavedAccount row) {
    final l = context.l10n;
    final avatar = decodeAvatarDataUri(row.avatar);
    final fallback = Icon(
      Icons.account_circle_rounded,
      size: 40,
      color: OsmiumColors.textSecondary(
        MiuixTheme.of(context).brightness == Brightness.dark,
      ),
    );
    final email = row.emailHint.isEmpty
        ? l.accountPickerNoEmail
        : row.emailHint;
    return MobileListTile(
      title: row.displayName,
      subtitle: row.expired ? '$email - ${l.accountPickerExpired}' : email,
      leading: avatar == null
          ? fallback
          : ClipOval(
              child: Image.memory(
                avatar,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                cacheWidth: 128,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
      showChevron: false,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (row.current)
            Text(
              l.accountPickerCurrent,
              style: TextStyle(
                color: OsmiumColors.brand(
                  MiuixTheme.of(context).brightness == Brightness.dark,
                ),
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 13,
              ),
            ),
          if (_busy == row.userId)
            const MiuixCircularProgressIndicator(size: 20)
          else
            MiuixIconButton(
              minWidth: 42,
              minHeight: 42,
              onPressed: _busy == null ? () => _forget(row) : null,
              child: Icon(
                Icons.remove_circle_outline_rounded,
                size: 21,
                semanticLabel: l.accountPickerRemove,
                color: OsmiumColors.textSecondary(
                  MiuixTheme.of(context).brightness == Brightness.dark,
                ),
              ),
            ),
        ],
      ),
      onTap: row.current || _busy != null ? null : () => _change(row),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PopScope<_Pick>(
      canPop: _busy == null,
      child: FutureBuilder<List<SavedAccount>>(
        future: _list,
        builder: (context, snapshot) {
          final rows = snapshot.data ?? const [];
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
            children: [
              if (snapshot.connectionState == ConnectionState.waiting &&
                  rows.isEmpty)
                const Center(child: MiuixCircularProgressIndicator())
              else if (snapshot.hasError || rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    snapshot.hasError
                        ? l.accountPickerFailed
                        : l.accountPickerEmpty,
                    textAlign: TextAlign.center,
                  ),
                )
              else
                MobileCard(
                  child: Column(
                    children: [
                      for (final row in rows) ...[
                        if (row != rows.first) const MobileDivider(indent: 68),
                        _row(row),
                      ],
                    ],
                  ),
                ),
              if (widget.canAdd && !snapshot.hasError) ...[
                const SizedBox(height: 12),
                MobileCard(
                  child: MobileListTile(
                    icon: Icons.person_add_alt_1_rounded,
                    title: l.accountPickerAdd,
                    trailing: _busy == ''
                        ? const MiuixCircularProgressIndicator(size: 20)
                        : null,
                    onTap: _busy == null ? () => _change() : null,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
