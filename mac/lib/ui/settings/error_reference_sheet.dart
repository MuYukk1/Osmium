import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_network/error_reference.dart';

import '../../core/strings.dart';
import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';

class ErrorReferenceSheet extends StatefulWidget {
  const ErrorReferenceSheet(this.reference, {super.key});
  final ErrorReference reference;

  @override
  State<ErrorReferenceSheet> createState() => _ErrorReferenceSheetState();
}

class _ErrorReferenceSheetState extends State<ErrorReferenceSheet> {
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
    if (mounted) OsmiumToast.show(context, context.l10n.copied);
  }

  @override
  Widget build(BuildContext context) {
    final ref = widget.reference;
    final theme = MacosTheme.of(context);
    final items = ref.search(_input.text, _group);
    final secondary = OsmiumMacTheme.secondaryText(context);
    final textStyle = theme.typography.body;
    return OsmiumSheet(
      title: context.l10n.errorCodeReference,
      width: 680,
      actions: [
        OsmiumButton(
          onPressed: () => Navigator.of(context).pop(),
          child: OsmiumText(context.l10n.actionClose),
        ),
      ],
      child: SizedBox(
        height: (MediaQuery.sizeOf(context).height - 212)
            .clamp(188.0, 458.0)
            .toDouble(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: MacosTextField(
                    controller: _input,
                    placeholder: ref.label('Search'),
                    onChanged: (_) => _filter(_group),
                  ),
                ),
                const SizedBox(width: 12),
                OsmiumDropdown<String>(
                  value: _group,
                  options: ref.groups,
                  onChanged: _filter,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(width: 138, child: OsmiumText(ref.label('Code'))),
                Expanded(child: OsmiumText(ref.label('Meaning'))),
                OsmiumText(
                  '${items.length}',
                  style: textStyle.copyWith(color: secondary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: items.isEmpty
                  ? Center(child: OsmiumText(ref.label('Empty')))
                  : ListView.separated(
                      controller: _scroll,
                      itemCount: items.length,
                      separatorBuilder: (_, _) => Container(
                        height: 1,
                        color: OsmiumMacTheme.cardStroke(context),
                      ),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 138,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    OsmiumText(
                                      item.code,
                                      style: textStyle.copyWith(
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: OsmiumMacTheme.tabular,
                                      ),
                                    ),
                                    OsmiumText(
                                      ref.label(item.group),
                                      style: textStyle.copyWith(
                                        color: secondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(child: OsmiumText(item.description)),
                              const SizedBox(width: 10),
                              OsmiumButton(
                                secondary: true,
                                controlSize: ControlSize.small,
                                onPressed: () => _copy(item.code),
                                child: OsmiumText(ref.label('Copy')),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
