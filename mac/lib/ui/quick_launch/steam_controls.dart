import 'package:flutter/widgets.dart';
import 'package:osmium_network/steam_widgets.dart';

import '../../core/models/account_models.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/app_controller.dart';

export 'package:osmium_network/steam_widgets.dart';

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
    app.platformBridge.openExternalUrl,
  );
  if (request == null || !client.active) return null;
  return item.withSteamChoice(request.mode, request.action);
}
