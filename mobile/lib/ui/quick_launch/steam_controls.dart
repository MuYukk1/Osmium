import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:osmium_network/steam_library.dart';

import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/l10n/generated/app_localizations.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';

export 'package:osmium_network/steam_library.dart';

part 'steam_pages.dart';

SteamClient steamControls(BuildContext context, AppController app) {
  final l = AppLocalizations.of(context);
  return SteamClient(app.accountService, {
    'Library': l.steamLibrary,
    'LibraryHint': l.steamLibraryHint,
    'Search': l.steamSearch,
    'Refresh': l.steamRefresh,
    'Installed': l.steamInstalled,
    'Added': l.steamAdded,
    'Select': l.steamSelect,
    'Add': l.steamAdd,
    'Empty': l.steamEmpty,
    'Partial': l.steamPartial,
    'Missing': l.steamMissing,
    'GameMissing': l.steamGameMissing,
    'OfflineHost': l.steamOfflineHost,
    'NotSupported': l.steamNotSupported,
    'Unavailable': l.steamUnavailable,
    'Disabled': l.steamDisabled,
    'Busy': l.steamBusy,
    'Restart': l.steamRestart,
    'InvalidClient': l.steamInvalidClient,
    'Title': l.steamTitle,
    'Global': l.steamGlobal,
    'Specific': l.steamSpecific,
    'Inherit': l.steamInherit,
    'Ask': l.steamAsk,
    'Online': l.steamOnline,
    'Offline': l.steamOffline,
    'Remember': l.steamRemember,
    'Note': l.steamNote,
    'PolicyHint': l.steamPolicyHint,
    'Settings': l.steamSettings,
    'Overrides': l.steamOverrides,
    'SaveFailed': l.steamSaveFailed,
    'Choose': l.steamChoose,
    'Confirm': l.steamConfirm,
    'Cancel': l.steamCancel,
    'Back': l.steamBack,
    'Next': l.steamNext,
    'Previous': l.steamPrevious,
    'Manage': l.steamManage,
    'Launch': l.steamLaunch,
    'Publisher': l.steamPublisher,
    'Version': l.steamVersion,
    'Build': l.steamBuild,
    'Size': l.steamSize,
    'Id': l.steamId,
    'About': l.steamAbout,
    'Community': l.steamCommunity,
    'Workshop': l.steamWorkshop,
    'OpenWorkshop': l.steamOpenWorkshop,
    'NoWorkshop': l.steamNoWorkshop,
    'NoDescription': l.steamNoDescription,
    'Unknown': l.steamUnknown,
    'AuthHint': l.steamAuthHint,
    'Target': l.steamTarget,
    'NoHost': l.steamNoHost,
    'Loading': l.steamLoading,
    'OpenError': l.steamOpenError,
    'Details': l.steamDetails,
    'AlreadyAdded': l.steamAlreadyAdded,
    'Saved': l.steamSaved,
    'Account': l.steamAccount,
    'Guest': l.steamGuest,
    'Switch': l.steamSwitch,
  });
}

Set<String> addedSteamIds(AppController app, String deviceId) => app
    .quickLaunchApps
    .where((item) => item.deviceId == deviceId)
    .map((item) => steamId(item.exePath))
    .whereType<String>()
    .toSet();

Future<QuickLaunchAppDto?> chooseSteamAction(
  BuildContext context,
  AppController app,
  QuickLaunchAppDto item,
) async {
  final id = steamId(item.exePath);
  if (id == null) return item;
  final client = steamControls(context, app);
  final host = app.findAccountDevice(item.deviceId);
  final request = await openSteamDetail(
    context,
    client,
    (id: item.deviceId, name: host?.displayName ?? item.deviceName),
    id,
    item.name,
    (url) async => await app.platformBridge?.openExternalUrl(url) ?? false,
  );
  if (request == null || !client.active) return null;
  return item.withSteamChoice(request.mode, request.action);
}

bool steamHost(AccountDeviceDto d) =>
    d.isOnline &&
    d.allowQuickLaunch &&
    d.osVersion.toLowerCase().contains('windows');

Future<void> addSteamGame(
  BuildContext context,
  AppController app, {
  AccountDeviceDto? host,
}) async {
  final client = steamControls(context, app);
  final targets = (host == null ? app.accountDevices : [host])
      .where(steamHost)
      .map((d) => (id: d.deviceId, name: d.displayName))
      .toList();
  final target = await selectSteamTarget(context, client, targets);
  if (target == null || !context.mounted || !client.active) return;
  final game = await openSteamLibrary(
    context,
    client,
    target,
    addedSteamIds(app, target.id),
  );
  if (game == null || !context.mounted || !client.active) return;
  try {
    await client.add(target, game, game.name);
    if (!client.active) return;
    await app.refreshQuickLaunchApps();
    if (context.mounted && client.active) {
      showMiuixToast(context, client.text('Saved'));
    }
  } catch (e) {
    if (context.mounted && client.active) {
      showMiuixToast(context, client.error(e));
    }
  }
}
