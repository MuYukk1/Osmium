import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_network/terminal_manager.dart';

import 'package:osmium_mobile/ui/session/terminal_labels.dart';

Future<void> openMobileTerminal(
  BuildContext context,
  RemoteSessionController session,
) async {
  if (!session.enterTerminal()) return;
  final labels = terminalLabels(context);
  try {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => TerminalManager(
          connection: () => session.terminalLink,
          labels: labels,
          phone: TerminalPhoneUi(
            confirm: (ctx, title, message) => showMiuixConfirmDialog(
              context: ctx,
              title: title,
              message: message,
              destructive: title == labels['Terminate'],
            ),
            notify: (ctx, message) => showMiuixToast(ctx, message),
            editor: (ctx, controller, focusNode, send) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: OsmiumTextField(
                      controller: controller,
                      focusNode: focusNode,
                      autofocus: true,
                      hintText: ctx.l10n.terminalEditHint,
                      keyboardType: TextInputType.text,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  MiuixTextButton(
                    ctx.l10n.termEnter,
                    onPressed: send,
                    colors: MiuixButtonDefaults.buttonColorsPrimary(ctx),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  } finally {
    session.leaveTerminal();
  }
}
