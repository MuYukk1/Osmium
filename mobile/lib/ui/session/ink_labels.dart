import 'package:flutter/widgets.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

Map<String, String> inkLabels(BuildContext context) => {
  'Mode': context.l10n.inkMode,
  'Pencil': context.l10n.inkPencil,
  'Watercolor': context.l10n.inkWatercolor,
  'Crayon': context.l10n.inkCrayon,
  'Arrow': context.l10n.inkArrow,
  'Rectangle': context.l10n.inkRectangle,
  'Oval': context.l10n.inkOval,
  'Erase': context.l10n.inkErase,
  'Undo': context.l10n.inkUndo,
  'Redo': context.l10n.inkRedo,
  'Color': context.l10n.inkColor,
  'Width': context.l10n.inkWidth,
  'Clear': context.l10n.inkClear,
  'Close': context.l10n.inkClose,
  'Shared': context.l10n.inkShared,
  'Private': context.l10n.inkPrivate,
  'Through': context.l10n.inkThrough,
  'Draw': context.l10n.inkDraw,
  'Move': context.l10n.inkMove,
  'Tools': context.l10n.inkTools,
  'LocalOnly': context.l10n.inkLocalOnly,
};
