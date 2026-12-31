import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:osmium_network/error_reference.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

class ErrorReferencePage extends StatefulWidget {
  const ErrorReferencePage(this.reference, {super.key});
  final ErrorReference reference;

  @override
  State<ErrorReferencePage> createState() => _ErrorReferencePageState();
}

class _ErrorReferencePageState extends State<ErrorReferencePage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  String _group = 'All';

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter(String group) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _group = group);
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) showMiuixToast(context, context.l10n.copied);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.reference;
    final results = data.search(_input.text, _group);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final secondary = OsmiumColors.textSecondary(dark);
    final inset = MediaQuery.paddingOf(context).bottom;
    final padding = responsiveHorizontalPadding(
      MediaQuery.sizeOf(context).width,
      maxWidth: 650,
    );
    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(dark),
      body: Column(
        children: [
          MobileTopBar(title: context.l10n.errorCodeReference),
          Padding(
            padding: EdgeInsets.fromLTRB(padding, 8, padding, 10),
            child: Column(
              children: [
                OsmiumTextField(
                  controller: _input,
                  hintText: data.label('Search'),
                  onChanged: (_) => _filter(_group),
                  textInputAction: TextInputAction.search,
                ),
                const SizedBox(height: 8),
                MobileOptionDropdown<String>(
                  options: data.groups.keys.toList(),
                  value: _group,
                  labelFor: data.label,
                  onSelected: _filter,
                  anchorBuilder: (open) => MobileCard(
                    child: MobileListTile(
                      title: data.label(_group),
                      icon: Icons.filter_list_rounded,
                      trailingText: results.length.toString(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      onTap: open,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: results.isEmpty
                ? Center(
                    child: Text(
                      data.label('Empty'),
                      style: TextStyle(color: secondary),
                    ),
                  )
                : ListView.separated(
                    controller: _scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(
                      padding,
                      0,
                      padding,
                      24 + inset,
                    ),
                    itemCount: results.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final row = results[index];
                      return MobileCard(
                        onTap: () => _copy(row.code),
                        padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  row.code,
                                  style: TextStyle(
                                    fontFamily: OsmiumTheme.fontFamily,
                                    color: OsmiumColors.brand(dark),
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    data.label(row.group),
                                    style: TextStyle(
                                      color: secondary,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.copy_rounded,
                                  size: 16,
                                  color: secondary,
                                  semanticLabel: data.label('Copy'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              row.description,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 15,
                                height: 1.45,
                                color: OsmiumColors.textPrimary(dark),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
