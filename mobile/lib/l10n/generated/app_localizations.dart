import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  String get remoteFloatWindow;
  String get remoteFloatPermission;
  String get remoteFloatPermissionHint;
  String get remoteFloatOpenSettings;
  String get remoteFloatDenied;
  String get remoteFloatFailed;

  String get sessionSignOut;
  String get sessionSignOutConfirm;
  String get sessionSignOutUnavailable;
  String get sessionSignOutPending;
  String get sessionSignOutHint;

  String get cloudProviderLabel;
  String get cloudProviderLambda;
  String get cloudProviderAnd;
  String get cloudProviderAliyun;
  String get hardwareKeyTitle;
  String get hardwareKeyCreate;
  String get hardwareKeySignIn;
  String get hardwareKeyPick;
  String get hardwareKeyLabel;
  String get hardwareKeyCreateHelp;
  String get hardwareKeyNoLocal;
  String get hardwareKeyFailed;
  String get hardwareKeyAdded;
  String get hardwareKeyNameLimit;
  String get termAdmin;
  String get termAdminHost;
  String get termAdminPrompt;
  String get termAdminInfo;
  String get termAdminDenied;
  String get termAdminRequested;
  String get termLeftKey;
  String get termRightKey;
  String get termUpKey;
  String get termDownKey;
  String get termTitle;
  String get termList;
  String get termLocal;
  String get termNew;
  String get termRefresh;
  String get termOpen;
  String get termDetach;
  String get termTerminate;
  String get termEndConfirm;
  String get termCancel;
  String get termOK;
  String get termEmpty;
  String get termLoading;
  String get termDefault;
  String get termPowerShell;
  String get termCmd;
  String get termShell;
  String get termGit;
  String get termGitBash;
  String get termAttached;
  String get termIdle;
  String get termUnavailable;
  String get termDenied;
  String get termBusy;
  String get termWait;
  String get termEnded;
  String get termTimeout;
  String get termOld;
  String get termIdleTime;
  String get termIdleInfo;
  String get termMinutes;
  String get termHours;
  String get termSeconds;
  String get termRetained;
  String get termElapsed;
  String get termLeft;
  String get termManage;
  String get termBack;
  String get termKeys;
  String get termCopy;
  String get termPaste;
  String get termPasteConfirm;
  String get termClear;
  String get termInterrupt;
  String get termUp;
  String get termDown;
  String get termFind;
  String get termZoomIn;
  String get termZoomOut;
  String get termResetFont;
  String get termKeyboard;
  String get termExpired;
  String get termDefaultInfo;
  String get termQuick;
  String get termAuth;
  String get termLocalInfo;
  String get termMore;
  String get termCtrl;
  String get termAlt;
  String get termTab;
  String get termEsc;
  String get termHome;
  String get termEnd;
  String get termEnter;
  String get termSwitch;
  String get termTooLong;
  String get termSession;
  String get termLocalOnly;
  String get inkMode;
  String get inkPencil;
  String get inkWatercolor;
  String get inkCrayon;
  String get inkArrow;
  String get inkRectangle;
  String get inkOval;
  String get inkErase;
  String get inkUndo;
  String get inkRedo;
  String get inkColor;
  String get inkWidth;
  String get inkClear;
  String get inkClose;
  String get inkShared;
  String get inkPrivate;
  String get inkThrough;
  String get inkDraw;
  String get inkMove;
  String get inkTools;
  String get inkLocalOnly;
  String get steamAccount;
  String get steamSwitch;
  String get steamGuest;
  String get steamLibrary;
  String get steamLibraryHint;
  String get steamSearch;
  String get steamRefresh;
  String get steamInstalled;
  String get steamAdded;
  String get steamSelect;
  String get steamAdd;
  String get steamEmpty;
  String get steamPartial;
  String get steamMissing;
  String get steamGameMissing;
  String get steamOfflineHost;
  String get steamNotSupported;
  String get steamUnavailable;
  String get steamDisabled;
  String get steamBusy;
  String get steamRestart;
  String get accountPickerTitle;
  String get accountPickerAdd;
  String get accountPickerCurrent;
  String get accountPickerSwitch;
  String get accountPickerRemove;
  String get accountPickerForget;
  String get accountPickerFailed;
  String get accountPickerBusy;
  String get accountPickerExpired;
  String get accountPickerNoEmail;
  String get accountPickerEmpty;
  String get terminalCommandEditor;
  String get terminalSelectText;
  String get terminalSelectEverything;
  String get terminalEditHint;
  String get terminalCutText;
  String get quickAppNew;
  String get quickAppHint;
  String get quickAppPickDevice;
  String get quickAppNoDevices;
  String get quickAppBrowser;
  String get quickAppPath;
  String get quickAppVerify;
  String get quickAppRoot;
  String get quickAppUp;
  String get quickAppNoFiles;
  String get quickAppLabel;
  String get quickAppLabelLimit;
  String get quickAppFailed;
  String get quickAppSaveFailed;
  String get quickAppRemoveTitle;
  String get quickAppRemoveNote;
  String get quickAppRemoved;
  String get quickAppDeleteError;
  String get quickAppSaved;
  String get steamOfflineUnavailable;
  String get steamInvalidClient;
  String get steamTitle;
  String get steamGlobal;
  String get steamSpecific;
  String get steamInherit;
  String get steamAsk;
  String get steamOnline;
  String get steamOffline;
  String get steamRemember;
  String get steamNote;
  String get steamPolicyHint;
  String get steamSettings;
  String get steamOverrides;
  String get steamSaveFailed;
  String get steamChoose;
  String get steamConfirm;
  String get steamCancel;
  String get steamBack;
  String get steamNext;
  String get steamPrevious;
  String get steamManage;
  String get steamLaunch;
  String get steamPublisher;
  String get steamVersion;
  String get steamBuild;
  String get steamSize;
  String get steamId;
  String get steamAbout;
  String get steamCommunity;
  String get steamWorkshop;
  String get steamOpenWorkshop;
  String get steamNoWorkshop;
  String get steamNoDescription;
  String get steamUnknown;
  String get steamAuthHint;
  String get steamTarget;
  String get steamNoHost;
  String get steamLoading;
  String get steamOpenError;
  String get steamDetails;
  String get steamAlreadyAdded;
  String get steamSaved;
  String get crashReporting;
  String get crashReportingHint;
  String get crashReportingFailed;
  String get factorPassword;
  String get factorOtp;
  String get factorFailed;
  String get factorPhoneTitle;
  String get factorPhoneDenied;
  String get factorPhoneExpired;
  String get factorPhoneDisable;
  String get factorPhoneDisabled;
  String get factorPhoneConfirm;
  String get factorPhoneSeconds;
  String get factorPhoneUseCode;
  String get hardwareKeyCancel;
  String get factorPhoneRequest;
  String get factorPhoneEnter;
  String get factorPhoneDevice;
  String get factorPhoneAddress;
  String get factorPhoneMethod;
  String get factorPhoneCode;
  String get factorPhoneApprove;
  String get factorPhoneReject;
  String get factorPhoneApproved;
  String get factorPhoneAwaiting;
  String get factorPhoneOther;
  String get factorPhonePair;
  String get factorPhoneReplace;
  String get factorPhonePaired;
  String get factorPhoneNotPaired;
  String get factorPhonePairedElsewhere;
  String get factorPhoneNeedsTotp;
  String get factorTotpSetup;
  String get factorTotpHelp;
  String get factorTotpReady;
  String get factorPasswordNeeded;
  String get factorPhoneCheck;
  String get factorPhoneNone;
  String get factorPhoneWrong;
  String get factorEmailSend;
  String get factorEmailCode;
  String get factorEmailSent;
  String get factorEmailRetry;
  String get factorEmailWrong;
  String get factorEmailExisting;
  String get feedbackTitle;
  String get feedbackSuggest;
  String get feedbackNew;
  String get feedbackMine;
  String get feedbackUpdate;
  String get feedbackUpload;
  String get feedbackLatest;
  String get feedbackLocal;
  String get feedbackHint;
  String get feedbackSizeExceeded;
  String get feedbackLegacy;
  String get feedbackHost;
  String get feedbackController;
  String get feedbackEmpty;
  String get feedbackManual;
  String get feedbackOpenFailed;
  String get feedbackWeb;
  String get feedbackReadFailed;
  String get feedbackStartHint;

  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @touchRipples.
  ///
  /// In en, this message translates to:
  /// **'Tap feedback'**
  String get touchRipples;

  /// No description provided for @switchMapping.
  ///
  /// In en, this message translates to:
  /// **'Switch layout'**
  String get switchMapping;

  /// No description provided for @inputModeHelp.
  ///
  /// In en, this message translates to:
  /// **'Standard works without a driver. If an app ignores input, try the HID driver (HIDMaestro) or USB compatibility (USBIP-WIN2). Both require permission and the corresponding driver on the remote PC.'**
  String get inputModeHelp;

  /// No description provided for @layoutShareEmail.
  ///
  /// In en, this message translates to:
  /// **'Send by email'**
  String get layoutShareEmail;

  /// No description provided for @layoutCopyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy layout code'**
  String get layoutCopyCode;

  /// No description provided for @layoutCodeInfo.
  ///
  /// In en, this message translates to:
  /// **'Upload a private copy outside the marketplace. One other account can claim the code within 7 days.'**
  String get layoutCodeInfo;

  /// No description provided for @layoutCodeCopied.
  ///
  /// In en, this message translates to:
  /// **'Layout code copied. Valid for 7 days.'**
  String get layoutCodeCopied;

  /// No description provided for @layoutCodeImport.
  ///
  /// In en, this message translates to:
  /// **'Enter layout code'**
  String get layoutCodeImport;

  /// No description provided for @layoutCodeInvalid.
  ///
  /// In en, this message translates to:
  /// **'Code invalid, expired or already claimed'**
  String get layoutCodeInvalid;

  /// No description provided for @superScreen.
  ///
  /// In en, this message translates to:
  /// **'Super Screen'**
  String get superScreen;

  /// No description provided for @superScreenStart.
  ///
  /// In en, this message translates to:
  /// **'Enable Super Screen'**
  String get superScreenStart;

  /// No description provided for @superScreenAdjust.
  ///
  /// In en, this message translates to:
  /// **'Adjust Super Screen'**
  String get superScreenAdjust;

  /// No description provided for @superScreenExit.
  ///
  /// In en, this message translates to:
  /// **'Exit Super Screen'**
  String get superScreenExit;

  /// No description provided for @superScreenHint.
  ///
  /// In en, this message translates to:
  /// **'Only the virtual display stays on. The remote PC screens may briefly light up when changing modes. Exiting or disconnecting restores the layout. Same account only. Choose 30-240 Hz, up to 144 Hz at 4K.'**
  String get superScreenHint;

  /// No description provided for @superScreenLocal.
  ///
  /// In en, this message translates to:
  /// **'This screen'**
  String get superScreenLocal;

  /// No description provided for @superScreenPreset.
  ///
  /// In en, this message translates to:
  /// **'Choose a preset or customize below'**
  String get superScreenPreset;

  /// No description provided for @superScreenInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter even sizes from 320 to 3840 px, up to 2160 on the short side. Use 30-240 Hz within the 4K 144 Hz pixel rate.'**
  String get superScreenInvalid;

  /// No description provided for @superScreenWidth.
  ///
  /// In en, this message translates to:
  /// **'Width'**
  String get superScreenWidth;

  /// No description provided for @superScreenHeight.
  ///
  /// In en, this message translates to:
  /// **'Height'**
  String get superScreenHeight;

  /// No description provided for @superScreenHz.
  ///
  /// In en, this message translates to:
  /// **'Hz'**
  String get superScreenHz;

  /// No description provided for @superScreenDriver.
  ///
  /// In en, this message translates to:
  /// **'Install the virtual display driver in the remote PC settings first.'**
  String get superScreenDriver;

  /// No description provided for @superScreenPending.
  ///
  /// In en, this message translates to:
  /// **'Switching displays…'**
  String get superScreenPending;

  /// No description provided for @superScreenReady.
  ///
  /// In en, this message translates to:
  /// **'Super Screen is on'**
  String get superScreenReady;

  /// No description provided for @superScreenRemoved.
  ///
  /// In en, this message translates to:
  /// **'Displays restored'**
  String get superScreenRemoved;

  /// No description provided for @superScreenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not switch displays. Check the remote PC display settings.'**
  String get superScreenFailed;

  /// No description provided for @superScreenRestricted.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account, unlock the PC and exit other virtual display modes.'**
  String get superScreenRestricted;

  /// No description provided for @superScreenTimeout.
  ///
  /// In en, this message translates to:
  /// **'No confirmation yet. Check the display status.'**
  String get superScreenTimeout;

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Osmium'**
  String get appTitle;

  /// No description provided for @tabDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get tabDevices;

  /// No description provided for @tabLaunch.
  ///
  /// In en, this message translates to:
  /// **'Launch'**
  String get tabLaunch;

  /// No description provided for @tabConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get tabConnect;

  /// No description provided for @tabMe.
  ///
  /// In en, this message translates to:
  /// **'Me'**
  String get tabMe;

  /// No description provided for @actionCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get actionCancel;

  /// No description provided for @actionConfirm.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get actionConfirm;

  /// No description provided for @actionClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get actionClose;

  /// No description provided for @actionApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get actionApply;

  /// No description provided for @actionRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get actionRetry;

  /// No description provided for @actionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get actionDelete;

  /// No description provided for @actionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get actionSave;

  /// No description provided for @actionCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get actionCopy;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow system'**
  String get languageSystem;

  /// No description provided for @languageChinese.
  ///
  /// In en, this message translates to:
  /// **'简体中文'**
  String get languageChinese;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @serverUnreachableTitle.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the server'**
  String get serverUnreachableTitle;

  /// No description provided for @touchLayoutTitle.
  ///
  /// In en, this message translates to:
  /// **'Touch keys'**
  String get touchLayoutTitle;

  /// No description provided for @showButtons.
  ///
  /// In en, this message translates to:
  /// **'Show buttons'**
  String get showButtons;

  /// No description provided for @hideButtons.
  ///
  /// In en, this message translates to:
  /// **'Hide buttons'**
  String get hideButtons;

  /// No description provided for @gameMode.
  ///
  /// In en, this message translates to:
  /// **'Right-hand look'**
  String get gameMode;

  /// No description provided for @dragLayout.
  ///
  /// In en, this message translates to:
  /// **'Drag to arrange'**
  String get dragLayout;

  /// No description provided for @newPreset.
  ///
  /// In en, this message translates to:
  /// **'New preset'**
  String get newPreset;

  /// No description provided for @deletePreset.
  ///
  /// In en, this message translates to:
  /// **'Delete current preset'**
  String get deletePreset;

  /// No description provided for @emptyPreset.
  ///
  /// In en, this message translates to:
  /// **'This preset has no keys yet. Add one with the button below.'**
  String get emptyPreset;

  /// No description provided for @addButton.
  ///
  /// In en, this message translates to:
  /// **'Add key'**
  String get addButton;

  /// No description provided for @presetName.
  ///
  /// In en, this message translates to:
  /// **'Preset name'**
  String get presetName;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @size.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get size;

  /// No description provided for @opacity.
  ///
  /// In en, this message translates to:
  /// **'Opacity'**
  String get opacity;

  /// No description provided for @defaultPreset.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get defaultPreset;

  /// No description provided for @vrchatPreset.
  ///
  /// In en, this message translates to:
  /// **'VRChat'**
  String get vrchatPreset;

  /// No description provided for @copyPreset.
  ///
  /// In en, this message translates to:
  /// **'Duplicate current preset'**
  String get copyPreset;

  /// No description provided for @builtInPresetNotice.
  ///
  /// In en, this message translates to:
  /// **'Built-in presets can\'t be deleted. Duplicate one to edit it.'**
  String get builtInPresetNotice;

  /// No description provided for @presetNumberPrefix.
  ///
  /// In en, this message translates to:
  /// **'Preset '**
  String get presetNumberPrefix;

  /// No description provided for @copyPresetShort.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get copyPresetShort;

  /// No description provided for @deletePresetShort.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get deletePresetShort;

  /// No description provided for @exportConfig.
  ///
  /// In en, this message translates to:
  /// **'Export layout'**
  String get exportConfig;

  /// No description provided for @importConfig.
  ///
  /// In en, this message translates to:
  /// **'Import layout'**
  String get importConfig;

  /// No description provided for @sessionDebugMode.
  ///
  /// In en, this message translates to:
  /// **'Debug mode'**
  String get sessionDebugMode;

  /// No description provided for @sessionDebugModeHint.
  ///
  /// In en, this message translates to:
  /// **'Automatically record remote session diagnostics and save them on this device.'**
  String get sessionDebugModeHint;

  /// No description provided for @sessionDebugLogs.
  ///
  /// In en, this message translates to:
  /// **'Remote session logs'**
  String get sessionDebugLogs;

  /// No description provided for @sessionDebugLogsHint.
  ///
  /// In en, this message translates to:
  /// **'View, share or delete saved session logs'**
  String get sessionDebugLogsHint;

  /// No description provided for @sessionDebugLogsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No remote session logs yet'**
  String get sessionDebugLogsEmpty;

  /// No description provided for @sessionDebugLogsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the remote session logs'**
  String get sessionDebugLogsLoadFailed;

  /// No description provided for @sessionDebugLogShare.
  ///
  /// In en, this message translates to:
  /// **'Share log'**
  String get sessionDebugLogShare;

  /// No description provided for @sessionDebugLogShareFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the system share sheet'**
  String get sessionDebugLogShareFailed;

  /// No description provided for @sessionDebugLogDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete log'**
  String get sessionDebugLogDelete;

  /// No description provided for @sessionDebugLogDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t delete this log'**
  String get sessionDebugLogDeleteFailed;

  /// No description provided for @exportDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Save key layout'**
  String get exportDialogTitle;

  /// No description provided for @importDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose a key layout file'**
  String get importDialogTitle;

  /// No description provided for @configFileName.
  ///
  /// In en, this message translates to:
  /// **'osmium-touch-layout.json'**
  String get configFileName;

  /// No description provided for @exportSuccess.
  ///
  /// In en, this message translates to:
  /// **'Layout exported'**
  String get exportSuccess;

  /// No description provided for @importSuccess.
  ///
  /// In en, this message translates to:
  /// **'Layout imported'**
  String get importSuccess;

  /// No description provided for @exportFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to export the layout'**
  String get exportFailed;

  /// No description provided for @importFailed.
  ///
  /// In en, this message translates to:
  /// **'Import failed: invalid file format'**
  String get importFailed;

  /// No description provided for @editButton.
  ///
  /// In en, this message translates to:
  /// **'Edit key'**
  String get editButton;

  /// No description provided for @changeBinding.
  ///
  /// In en, this message translates to:
  /// **'Change binding'**
  String get changeBinding;

  /// No description provided for @horizontalPosition.
  ///
  /// In en, this message translates to:
  /// **'Horizontal position'**
  String get horizontalPosition;

  /// No description provided for @verticalPosition.
  ///
  /// In en, this message translates to:
  /// **'Vertical position'**
  String get verticalPosition;

  /// No description provided for @deleteButton.
  ///
  /// In en, this message translates to:
  /// **'Delete key'**
  String get deleteButton;

  /// No description provided for @placementHint.
  ///
  /// In en, this message translates to:
  /// **'Close the panel, drag the key into place, then tap Apply on the side'**
  String get placementHint;

  /// No description provided for @editPictureButtons.
  ///
  /// In en, this message translates to:
  /// **'Edit on-screen keys'**
  String get editPictureButtons;

  /// No description provided for @dragToReposition.
  ///
  /// In en, this message translates to:
  /// **'Drag the button on the picture to reposition it'**
  String get dragToReposition;

  /// No description provided for @volume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get volume;

  /// No description provided for @muted.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get muted;

  /// No description provided for @lookSpeed.
  ///
  /// In en, this message translates to:
  /// **'Look speed'**
  String get lookSpeed;

  /// No description provided for @lookSensitivity.
  ///
  /// In en, this message translates to:
  /// **'Look sensitivity'**
  String get lookSensitivity;

  /// No description provided for @sprintShift.
  ///
  /// In en, this message translates to:
  /// **'Stick + Shift'**
  String get sprintShift;

  /// No description provided for @stickAsWheel.
  ///
  /// In en, this message translates to:
  /// **'Stick as wheel'**
  String get stickAsWheel;

  /// No description provided for @tapAsTouch.
  ///
  /// In en, this message translates to:
  /// **'Touch mode'**
  String get tapAsTouch;

  /// No description provided for @tapAsMouse.
  ///
  /// In en, this message translates to:
  /// **'Mouse mode'**
  String get tapAsMouse;

  /// No description provided for @middleKey.
  ///
  /// In en, this message translates to:
  /// **'Middle button'**
  String get middleKey;

  /// No description provided for @wheelKey.
  ///
  /// In en, this message translates to:
  /// **'Wheel'**
  String get wheelKey;

  /// No description provided for @pickKey.
  ///
  /// In en, this message translates to:
  /// **'Select key'**
  String get pickKey;

  /// No description provided for @singleKey.
  ///
  /// In en, this message translates to:
  /// **'Single key'**
  String get singleKey;

  /// No description provided for @comboKey.
  ///
  /// In en, this message translates to:
  /// **'Combo'**
  String get comboKey;

  /// No description provided for @touchComboHint.
  ///
  /// In en, this message translates to:
  /// **'Select keys in press order'**
  String get touchComboHint;

  /// No description provided for @touchKeysAll.
  ///
  /// In en, this message translates to:
  /// **'All keys'**
  String get touchKeysAll;

  /// No description provided for @touchKeysMain.
  ///
  /// In en, this message translates to:
  /// **'Main keys'**
  String get touchKeysMain;

  /// No description provided for @touchKeysModifiers.
  ///
  /// In en, this message translates to:
  /// **'Modifiers'**
  String get touchKeysModifiers;

  /// No description provided for @touchKeysSymbols.
  ///
  /// In en, this message translates to:
  /// **'Symbols'**
  String get touchKeysSymbols;

  /// No description provided for @touchKeysNavigation.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get touchKeysNavigation;

  /// No description provided for @touchKeysFunction.
  ///
  /// In en, this message translates to:
  /// **'F1-F24'**
  String get touchKeysFunction;

  /// No description provided for @touchKeysNumpad.
  ///
  /// In en, this message translates to:
  /// **'Numpad'**
  String get touchKeysNumpad;

  /// No description provided for @touchKeysMedia.
  ///
  /// In en, this message translates to:
  /// **'Media'**
  String get touchKeysMedia;

  /// No description provided for @touchKeysBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get touchKeysBrowser;

  /// No description provided for @touchKeysInputMethod.
  ///
  /// In en, this message translates to:
  /// **'IME'**
  String get touchKeysInputMethod;

  /// No description provided for @touchKeysExtra.
  ///
  /// In en, this message translates to:
  /// **'Special keys'**
  String get touchKeysExtra;

  /// No description provided for @mouseX1.
  ///
  /// In en, this message translates to:
  /// **'Side button X1'**
  String get mouseX1;

  /// No description provided for @mouseX2.
  ///
  /// In en, this message translates to:
  /// **'Side button X2'**
  String get mouseX2;

  /// No description provided for @mouse.
  ///
  /// In en, this message translates to:
  /// **'Mouse'**
  String get mouse;

  /// No description provided for @joystick.
  ///
  /// In en, this message translates to:
  /// **'Stick'**
  String get joystick;

  /// No description provided for @mouseLeft.
  ///
  /// In en, this message translates to:
  /// **'Left button'**
  String get mouseLeft;

  /// No description provided for @mouseMiddle.
  ///
  /// In en, this message translates to:
  /// **'Middle button'**
  String get mouseMiddle;

  /// No description provided for @mouseRight.
  ///
  /// In en, this message translates to:
  /// **'Right button'**
  String get mouseRight;

  /// No description provided for @touchWheelUp.
  ///
  /// In en, this message translates to:
  /// **'Wheel up'**
  String get touchWheelUp;

  /// No description provided for @touchWheelDown.
  ///
  /// In en, this message translates to:
  /// **'Wheel down'**
  String get touchWheelDown;

  /// No description provided for @touchToggleButtons.
  ///
  /// In en, this message translates to:
  /// **'Show or hide buttons'**
  String get touchToggleButtons;

  /// No description provided for @shortMouseLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get shortMouseLeft;

  /// No description provided for @shortMouseMiddle.
  ///
  /// In en, this message translates to:
  /// **'Middle'**
  String get shortMouseMiddle;

  /// No description provided for @shortMouseRight.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get shortMouseRight;

  /// No description provided for @unbound.
  ///
  /// In en, this message translates to:
  /// **'Not bound'**
  String get unbound;

  /// No description provided for @keys.
  ///
  /// In en, this message translates to:
  /// **'Keys'**
  String get keys;

  /// No description provided for @screenRatio.
  ///
  /// In en, this message translates to:
  /// **'Screen ratio'**
  String get screenRatio;

  /// No description provided for @displayModeFit.
  ///
  /// In en, this message translates to:
  /// **'Fit'**
  String get displayModeFit;

  /// No description provided for @displayModeStretch.
  ///
  /// In en, this message translates to:
  /// **'Stretch'**
  String get displayModeStretch;

  /// No description provided for @displayModeOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get displayModeOriginal;

  /// No description provided for @unableToOpenTheDownloadLink.
  ///
  /// In en, this message translates to:
  /// **'Unable to open the download link'**
  String get unableToOpenTheDownloadLink;

  /// No description provided for @enterThe9DigitDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 9-digit device code'**
  String get enterThe9DigitDeviceCode;

  /// No description provided for @str9DigitDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'9-digit device code'**
  String get str9DigitDeviceCode;

  /// No description provided for @accessPassword.
  ///
  /// In en, this message translates to:
  /// **'Access password'**
  String get accessPassword;

  /// No description provided for @noPassword.
  ///
  /// In en, this message translates to:
  /// **'No password'**
  String get noPassword;

  /// No description provided for @endToEndEncryptionIsOn.
  ///
  /// In en, this message translates to:
  /// **'End-to-end encryption is on'**
  String get endToEndEncryptionIsOn;

  /// No description provided for @endToEndEncryptionIsOff.
  ///
  /// In en, this message translates to:
  /// **'End-to-end encryption is off'**
  String get endToEndEncryptionIsOff;

  /// No description provided for @connectNow.
  ///
  /// In en, this message translates to:
  /// **'Connect now'**
  String get connectNow;

  /// No description provided for @recentConnections.
  ///
  /// In en, this message translates to:
  /// **'Recent connections'**
  String get recentConnections;

  /// No description provided for @viewOnly.
  ///
  /// In en, this message translates to:
  /// **'View only'**
  String get viewOnly;

  /// No description provided for @startViewing.
  ///
  /// In en, this message translates to:
  /// **'Start viewing'**
  String get startViewing;

  /// No description provided for @hostInputNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'The target device hasn’t allowed keyboard and mouse control.'**
  String get hostInputNotAllowed;

  /// No description provided for @deleteRecord.
  ///
  /// In en, this message translates to:
  /// **'Delete record'**
  String get deleteRecord;

  /// No description provided for @checkingTheTargetDeviceSStatusPermissionsAndAppF.
  ///
  /// In en, this message translates to:
  /// **'Checking the target device\'s status, permissions and app folder…'**
  String get checkingTheTargetDeviceSStatusPermissionsAndAppF;

  /// No description provided for @canTLaunch.
  ///
  /// In en, this message translates to:
  /// **'Can\'t launch'**
  String get canTLaunch;

  /// No description provided for @pullToRefresh.
  ///
  /// In en, this message translates to:
  /// **'Pull to refresh'**
  String get pullToRefresh;

  /// No description provided for @releaseToRefresh.
  ///
  /// In en, this message translates to:
  /// **'Release to refresh'**
  String get releaseToRefresh;

  /// No description provided for @refreshing.
  ///
  /// In en, this message translates to:
  /// **'Refreshing…'**
  String get refreshing;

  /// No description provided for @refreshed.
  ///
  /// In en, this message translates to:
  /// **'Refreshed'**
  String get refreshed;

  /// No description provided for @signInToUseQuickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Sign in to use Quick Launch'**
  String get signInToUseQuickLaunch;

  /// No description provided for @onceYouReSignedInToTheSameAccountLaunchTheGamesA.
  ///
  /// In en, this message translates to:
  /// **'Once you\'re signed in to the same account, launch the games and apps you added on your PC with one tap. Remote control opens as soon as the window is ready.'**
  String get onceYouReSignedInToTheSameAccountLaunchTheGamesA;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signIn;

  /// No description provided for @noQuickLaunchAppsYet.
  ///
  /// In en, this message translates to:
  /// **'No Quick Launch apps yet'**
  String get noQuickLaunchAppsYet;

  /// No description provided for @onYourPcOpenQuickLaunchPickAComputerWithTheFeatu.
  ///
  /// In en, this message translates to:
  /// **'On your PC, open Quick Launch, pick a computer with the feature enabled and add apps there. They sync here automatically.'**
  String get onYourPcOpenQuickLaunchPickAComputerWithTheFeatu;

  /// No description provided for @refreshList.
  ///
  /// In en, this message translates to:
  /// **'Refresh list'**
  String get refreshList;

  /// No description provided for @quickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Quick Launch'**
  String get quickLaunch;

  /// No description provided for @gotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get gotIt;

  /// No description provided for @importantNotice.
  ///
  /// In en, this message translates to:
  /// **'Important notice'**
  String get importantNotice;

  /// No description provided for @announcement.
  ///
  /// In en, this message translates to:
  /// **'Announcement'**
  String get announcement;

  /// No description provided for @pleaseReadThisAnnouncement.
  ///
  /// In en, this message translates to:
  /// **'Please read this announcement'**
  String get pleaseReadThisAnnouncement;

  /// No description provided for @gotIt2.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get gotIt2;

  /// No description provided for @wirelessExtendedDisplay.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display'**
  String get wirelessExtendedDisplay;

  /// No description provided for @theVirtualDisplayIsRemovedFromThePcWhenTheSessio.
  ///
  /// In en, this message translates to:
  /// **'The virtual display is removed from the PC when the session ends.'**
  String get theVirtualDisplayIsRemovedFromThePcWhenTheSessio;

  /// No description provided for @decline.
  ///
  /// In en, this message translates to:
  /// **'Decline'**
  String get decline;

  /// No description provided for @useAsExtendedDisplay.
  ///
  /// In en, this message translates to:
  /// **'Use as extended display'**
  String get useAsExtendedDisplay;

  /// No description provided for @aNewVersionIsAvailable.
  ///
  /// In en, this message translates to:
  /// **'A new version is available.'**
  String get aNewVersionIsAvailable;

  /// No description provided for @downloadIpa.
  ///
  /// In en, this message translates to:
  /// **'Download IPA'**
  String get downloadIpa;

  /// No description provided for @downloadApk.
  ///
  /// In en, this message translates to:
  /// **'Download APK'**
  String get downloadApk;

  /// No description provided for @downloadHap.
  ///
  /// In en, this message translates to:
  /// **'Download HAP'**
  String get downloadHap;

  /// No description provided for @exportReceivedFile.
  ///
  /// In en, this message translates to:
  /// **'Export received file'**
  String get exportReceivedFile;

  /// No description provided for @noReceivedFiles.
  ///
  /// In en, this message translates to:
  /// **'No received files yet'**
  String get noReceivedFiles;

  /// No description provided for @receivedFileSaved.
  ///
  /// In en, this message translates to:
  /// **'File saved'**
  String get receivedFileSaved;

  /// No description provided for @receivedFileExportFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save the file. Please try again.'**
  String get receivedFileExportFailed;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get copied;

  /// No description provided for @verificationExpiredPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Verification expired. Please try again.'**
  String get verificationExpiredPleaseTryAgain;

  /// No description provided for @verificationExpired.
  ///
  /// In en, this message translates to:
  /// **'Verification expired'**
  String get verificationExpired;

  /// No description provided for @securityCheck.
  ///
  /// In en, this message translates to:
  /// **'Security check'**
  String get securityCheck;

  /// No description provided for @scanTheQrCodeShownInTheOsmiumDesktopApp.
  ///
  /// In en, this message translates to:
  /// **'Scan the QR code shown in the Osmium desktop app'**
  String get scanTheQrCodeShownInTheOsmiumDesktopApp;

  /// No description provided for @cameraAccessIsRequiredToScanQrCodes.
  ///
  /// In en, this message translates to:
  /// **'Camera access is required to scan QR codes'**
  String get cameraAccessIsRequiredToScanQrCodes;

  /// No description provided for @canTStartTheCamera.
  ///
  /// In en, this message translates to:
  /// **'Can\'t start the camera'**
  String get canTStartTheCamera;

  /// No description provided for @qrSignUpFailed.
  ///
  /// In en, this message translates to:
  /// **'QR sign-up failed'**
  String get qrSignUpFailed;

  /// No description provided for @couldnTStartTheSecurityCheck.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start the security check'**
  String get couldnTStartTheSecurityCheck;

  /// No description provided for @theServerReturnedAnInvalidConfirmationToken.
  ///
  /// In en, this message translates to:
  /// **'The server returned an invalid confirmation token'**
  String get theServerReturnedAnInvalidConfirmationToken;

  /// No description provided for @signInConfirmationFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in confirmation failed'**
  String get signInConfirmationFailed;

  /// No description provided for @qrSignIn.
  ///
  /// In en, this message translates to:
  /// **'QR sign-in'**
  String get qrSignIn;

  /// No description provided for @verifyingTheQrCode.
  ///
  /// In en, this message translates to:
  /// **'Verifying the QR code…'**
  String get verifyingTheQrCode;

  /// No description provided for @externalScan.
  ///
  /// In en, this message translates to:
  /// **'External scan'**
  String get externalScan;

  /// No description provided for @signInIp.
  ///
  /// In en, this message translates to:
  /// **'Sign-in IP'**
  String get signInIp;

  /// No description provided for @location.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get location;

  /// No description provided for @unknownLocation.
  ///
  /// In en, this message translates to:
  /// **'Unknown location'**
  String get unknownLocation;

  /// No description provided for @signInTime.
  ///
  /// In en, this message translates to:
  /// **'Sign-in time'**
  String get signInTime;

  /// No description provided for @deviceCode.
  ///
  /// In en, this message translates to:
  /// **'Device code'**
  String get deviceCode;

  /// No description provided for @confirmSignIn.
  ///
  /// In en, this message translates to:
  /// **'Confirm sign-in'**
  String get confirmSignIn;

  /// No description provided for @cancelSignIn.
  ///
  /// In en, this message translates to:
  /// **'Cancel sign-in'**
  String get cancelSignIn;

  /// No description provided for @signInConfirmed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in confirmed'**
  String get signInConfirmed;

  /// No description provided for @qrSignInFailed.
  ///
  /// In en, this message translates to:
  /// **'QR sign-in failed'**
  String get qrSignInFailed;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @launchingName.
  ///
  /// In en, this message translates to:
  /// **'Launching {name}'**
  String launchingName(Object name);

  /// No description provided for @closeCountdown.
  ///
  /// In en, this message translates to:
  /// **'Close ({seconds}s)'**
  String closeCountdown(Object seconds);

  /// No description provided for @updateAvailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Osmium {version} is available'**
  String updateAvailableTitle(Object version);

  /// No description provided for @confirmSignInCountdown.
  ///
  /// In en, this message translates to:
  /// **'Confirm sign-in ({seconds}s)'**
  String confirmSignInCountdown(Object seconds);

  /// No description provided for @extendedDisplayInviteBody.
  ///
  /// In en, this message translates to:
  /// **'{device} wants to use this device as a Windows wireless extended display.\n\nScreen: {width} × {height} @ {refreshRate}Hz\nThe virtual display is removed from the PC when the session ends.'**
  String extendedDisplayInviteBody(
    Object device,
    Object height,
    Object refreshRate,
    Object width,
  );

  /// No description provided for @extDisplayPresetNative.
  ///
  /// In en, this message translates to:
  /// **'Native'**
  String get extDisplayPresetNative;

  /// No description provided for @extDisplayPresetComfortable.
  ///
  /// In en, this message translates to:
  /// **'Scaled'**
  String get extDisplayPresetComfortable;

  /// No description provided for @extDisplayPreset1080p.
  ///
  /// In en, this message translates to:
  /// **'1080P'**
  String get extDisplayPreset1080p;

  /// No description provided for @extDisplayPreset1440p.
  ///
  /// In en, this message translates to:
  /// **'2K'**
  String get extDisplayPreset1440p;

  /// No description provided for @extDisplayScaleLabel.
  ///
  /// In en, this message translates to:
  /// **'Clarity'**
  String get extDisplayScaleLabel;

  /// No description provided for @extDisplayRefreshCapLabel.
  ///
  /// In en, this message translates to:
  /// **'Refresh cap'**
  String get extDisplayRefreshCapLabel;

  /// No description provided for @extDisplayRefreshAuto.
  ///
  /// In en, this message translates to:
  /// **'Native'**
  String get extDisplayRefreshAuto;

  /// No description provided for @extDisplayOrientationLabel.
  ///
  /// In en, this message translates to:
  /// **'Orientation'**
  String get extDisplayOrientationLabel;

  /// No description provided for @extDisplayOrientationFollow.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get extDisplayOrientationFollow;

  /// No description provided for @extDisplayPureDisplayMode.
  ///
  /// In en, this message translates to:
  /// **'Pure display (prevent accidental touch)'**
  String get extDisplayPureDisplayMode;

  /// No description provided for @extDisplayPureDisplayShort.
  ///
  /// In en, this message translates to:
  /// **'Lock touch'**
  String get extDisplayPureDisplayShort;

  /// No description provided for @extDisplayRotate.
  ///
  /// In en, this message translates to:
  /// **'Rotate'**
  String get extDisplayRotate;

  /// No description provided for @extDisplayReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Applying display settings...'**
  String get extDisplayReconnecting;

  /// No description provided for @extDisplayLaunchTitle.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display'**
  String get extDisplayLaunchTitle;

  /// No description provided for @extDisplayLaunchBody.
  ///
  /// In en, this message translates to:
  /// **'Connect this device as a wireless extended display for {device}.\n\nOutput: {width} × {height} @ {refreshRate}Hz'**
  String extDisplayLaunchBody(
    String device,
    int width,
    int height,
    int refreshRate,
  );

  /// No description provided for @extDisplayConnectNow.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get extDisplayConnectNow;

  /// No description provided for @extDisplaySpecSummary.
  ///
  /// In en, this message translates to:
  /// **'Virtual display'**
  String get extDisplaySpecSummary;

  /// No description provided for @restart.
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get restart;

  /// No description provided for @powerOff.
  ///
  /// In en, this message translates to:
  /// **'Power off'**
  String get powerOff;

  /// No description provided for @preset.
  ///
  /// In en, this message translates to:
  /// **'Preset'**
  String get preset;

  /// No description provided for @copySuffix.
  ///
  /// In en, this message translates to:
  /// **'{name} copy'**
  String copySuffix(Object name);

  /// No description provided for @buttonCount.
  ///
  /// In en, this message translates to:
  /// **'{count} keys'**
  String buttonCount(Object count);

  /// No description provided for @portMappingListening.
  ///
  /// In en, this message translates to:
  /// **'{running}/{total} listening'**
  String portMappingListening(Object running, Object total);

  /// No description provided for @portMappingLocal.
  ///
  /// In en, this message translates to:
  /// **'Local :{port}'**
  String portMappingLocal(Object port);

  /// No description provided for @controls.
  ///
  /// In en, this message translates to:
  /// **'Controls'**
  String get controls;

  /// No description provided for @display.
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get display;

  /// No description provided for @audioTransfer.
  ///
  /// In en, this message translates to:
  /// **'Audio & transfer'**
  String get audioTransfer;

  /// No description provided for @system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get system;

  /// No description provided for @endSession.
  ///
  /// In en, this message translates to:
  /// **'End session'**
  String get endSession;

  /// No description provided for @portrait.
  ///
  /// In en, this message translates to:
  /// **'Portrait'**
  String get portrait;

  /// No description provided for @landscape.
  ///
  /// In en, this message translates to:
  /// **'Landscape'**
  String get landscape;

  /// No description provided for @sound.
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get sound;

  /// No description provided for @refreshPicture.
  ///
  /// In en, this message translates to:
  /// **'Refresh picture'**
  String get refreshPicture;

  /// No description provided for @screenTouch.
  ///
  /// In en, this message translates to:
  /// **'Screen touch'**
  String get screenTouch;

  /// No description provided for @mousePointer.
  ///
  /// In en, this message translates to:
  /// **'Mouse pointer'**
  String get mousePointer;

  /// No description provided for @pointerSpeed.
  ///
  /// In en, this message translates to:
  /// **'Pointer speed'**
  String get pointerSpeed;

  /// No description provided for @pointerSize.
  ///
  /// In en, this message translates to:
  /// **'Pointer size'**
  String get pointerSize;

  /// No description provided for @pointerSizeSource.
  ///
  /// In en, this message translates to:
  /// **'Size source'**
  String get pointerSizeSource;

  /// No description provided for @pointerSizeHost.
  ///
  /// In en, this message translates to:
  /// **'Remote'**
  String get pointerSizeHost;

  /// No description provided for @pointerSizeController.
  ///
  /// In en, this message translates to:
  /// **'Local'**
  String get pointerSizeController;

  /// No description provided for @magnifier.
  ///
  /// In en, this message translates to:
  /// **'Magnifier'**
  String get magnifier;

  /// No description provided for @bottomMouseBar.
  ///
  /// In en, this message translates to:
  /// **'Bottom mouse bar'**
  String get bottomMouseBar;

  /// No description provided for @pinchToZoom.
  ///
  /// In en, this message translates to:
  /// **'Pinch to zoom'**
  String get pinchToZoom;

  /// No description provided for @autoShowKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Auto-show keyboard'**
  String get autoShowKeyboard;

  /// No description provided for @physicalKeyboardShortcuts.
  ///
  /// In en, this message translates to:
  /// **'Physical keyboard shortcuts'**
  String get physicalKeyboardShortcuts;

  /// No description provided for @physicalKeyboardShortcutsHint.
  ///
  /// In en, this message translates to:
  /// **'Enable in Accessibility settings to send shortcuts like Win+R while the remote session is in focus.'**
  String get physicalKeyboardShortcutsHint;

  /// No description provided for @iosPhysicalKeyboardShortcutsHint.
  ///
  /// In en, this message translates to:
  /// **'External keyboard input goes to the remote device while the session is in focus. iOS handles its reserved shortcuts.'**
  String get iosPhysicalKeyboardShortcutsHint;

  /// No description provided for @physicalKeyboardShortcutsEnabled.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get physicalKeyboardShortcutsEnabled;

  /// No description provided for @physicalKeyboardAccessibilityUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Could not open Accessibility settings'**
  String get physicalKeyboardAccessibilityUnavailable;

  /// No description provided for @altCapsLockAsAltTab.
  ///
  /// In en, this message translates to:
  /// **'Map Alt+CapsLock to Alt+Tab'**
  String get altCapsLockAsAltTab;

  /// No description provided for @altCapsLockAsAltTabHint.
  ///
  /// In en, this message translates to:
  /// **'Send Alt+CapsLock as remote Alt+Tab on a physical keyboard when the system intercepts Alt+Tab.'**
  String get altCapsLockAsAltTabHint;

  /// No description provided for @captureExternalMouse.
  ///
  /// In en, this message translates to:
  /// **'Capture external mouse'**
  String get captureExternalMouse;

  /// No description provided for @externalMouseSensitivity.
  ///
  /// In en, this message translates to:
  /// **'External mouse sensitivity'**
  String get externalMouseSensitivity;

  /// No description provided for @externalScrollSensitivity.
  ///
  /// In en, this message translates to:
  /// **'External scroll sensitivity'**
  String get externalScrollSensitivity;

  /// No description provided for @ime.
  ///
  /// In en, this message translates to:
  /// **'IME'**
  String get ime;

  /// No description provided for @phoneIme.
  ///
  /// In en, this message translates to:
  /// **'Phone keyboard'**
  String get phoneIme;

  /// No description provided for @floatingKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Floating keyboard'**
  String get floatingKeyboard;

  /// No description provided for @keyboardShortcuts.
  ///
  /// In en, this message translates to:
  /// **'Shortcuts'**
  String get keyboardShortcuts;

  /// No description provided for @expandFloatingKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Expand floating keyboard'**
  String get expandFloatingKeyboard;

  /// No description provided for @collapseFloatingKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Collapse floating keyboard'**
  String get collapseFloatingKeyboard;

  /// No description provided for @closeKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Close keyboard'**
  String get closeKeyboard;

  /// No description provided for @sendDraftText.
  ///
  /// In en, this message translates to:
  /// **'Send text'**
  String get sendDraftText;

  /// No description provided for @pcKeyboard.
  ///
  /// In en, this message translates to:
  /// **'PC keyboard'**
  String get pcKeyboard;

  /// No description provided for @display2.
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get display2;

  /// No description provided for @hostDisplayScale.
  ///
  /// In en, this message translates to:
  /// **'Windows scaling'**
  String get hostDisplayScale;

  /// No description provided for @hostDisplayScaleFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not change the Windows display scale.'**
  String get hostDisplayScaleFailed;

  /// No description provided for @hostDisplayScaleUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'Windows has not confirmed the display scale change.'**
  String get hostDisplayScaleUnconfirmed;

  /// No description provided for @streamResolution.
  ///
  /// In en, this message translates to:
  /// **'Stream resolution'**
  String get streamResolution;

  /// No description provided for @followHostDisplay.
  ///
  /// In en, this message translates to:
  /// **'Follow host'**
  String get followHostDisplay;

  /// No description provided for @followControllerDisplay.
  ///
  /// In en, this message translates to:
  /// **'Follow controller'**
  String get followControllerDisplay;

  /// No description provided for @frameRate.
  ///
  /// In en, this message translates to:
  /// **'Frame rate'**
  String get frameRate;

  /// No description provided for @autoBitrate.
  ///
  /// In en, this message translates to:
  /// **'Auto bitrate'**
  String get autoBitrate;

  /// No description provided for @harmonyKeyboardHint.
  ///
  /// In en, this message translates to:
  /// **'Physical keyboard input goes to the remote device while focused. HarmonyOS handles reserved shortcuts.'**
  String get harmonyKeyboardHint;

  /// No description provided for @harmonySdrHint.
  ///
  /// In en, this message translates to:
  /// **'Remote video is displayed in SDR.'**
  String get harmonySdrHint;

  /// No description provided for @androidHdrToneMapping.
  ///
  /// In en, this message translates to:
  /// **'The host tone-maps HDR to SDR for Android.'**
  String get androidHdrToneMapping;

  /// No description provided for @yuv420DecodeFallback.
  ///
  /// In en, this message translates to:
  /// **'YUV 4:4:4 decoding failed. Switching this session to 4:2:0.'**
  String get yuv420DecodeFallback;

  /// No description provided for @windowsFpsLimitNotice.
  ///
  /// In en, this message translates to:
  /// **'The requested frame rate of {requested} FPS exceeds the Windows host limit of {limit} FPS.'**
  String windowsFpsLimitNotice(int requested, int limit);

  /// No description provided for @unlock500MbpsCap.
  ///
  /// In en, this message translates to:
  /// **'Unlock 500 Mbps cap'**
  String get unlock500MbpsCap;

  /// No description provided for @bitrate.
  ///
  /// In en, this message translates to:
  /// **'Bitrate'**
  String get bitrate;

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @compact.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get compact;

  /// No description provided for @standard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get standard;

  /// No description provided for @detailed.
  ///
  /// In en, this message translates to:
  /// **'Detailed'**
  String get detailed;

  /// No description provided for @microphone.
  ///
  /// In en, this message translates to:
  /// **'Microphone'**
  String get microphone;

  /// No description provided for @micPlaybackHint.
  ///
  /// In en, this message translates to:
  /// **'Your voice may play on the remote device.'**
  String get micPlaybackHint;

  /// No description provided for @virtualAudioDevice.
  ///
  /// In en, this message translates to:
  /// **'Virtual audio device'**
  String get virtualAudioDevice;

  /// No description provided for @inputBackend.
  ///
  /// In en, this message translates to:
  /// **'Input mode'**
  String get inputBackend;

  /// No description provided for @inputSystem.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get inputSystem;

  /// No description provided for @inputDriver.
  ///
  /// In en, this message translates to:
  /// **'USB compatibility'**
  String get inputDriver;

  /// No description provided for @inputHidMaestro.
  ///
  /// In en, this message translates to:
  /// **'HID driver'**
  String get inputHidMaestro;

  /// No description provided for @inputHidMaestroDisabled.
  ///
  /// In en, this message translates to:
  /// **'Enable HIDMaestro on the Windows host as administrator, then reconnect.'**
  String get inputHidMaestroDisabled;

  /// No description provided for @inputHidMaestroFallback.
  ///
  /// In en, this message translates to:
  /// **'HIDMaestro is unavailable. Using USBIP-WIN2.'**
  String get inputHidMaestroFallback;

  /// No description provided for @inputDriverNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'Allow the virtual keyboard and mouse driver on the host, then reconnect.'**
  String get inputDriverNotAllowed;

  /// No description provided for @inputDriverRestricted.
  ///
  /// In en, this message translates to:
  /// **'Driver input is unavailable on this desktop. Using user mode.'**
  String get inputDriverRestricted;

  /// No description provided for @inputDriverMissing.
  ///
  /// In en, this message translates to:
  /// **'USBIP-WIN2 is not installed on the host.'**
  String get inputDriverMissing;

  /// No description provided for @inputDriverPreparing.
  ///
  /// In en, this message translates to:
  /// **'Connecting the virtual keyboard and mouse…'**
  String get inputDriverPreparing;

  /// No description provided for @inputDriverUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Driver connection failed. Using user mode. Select a driver to retry.'**
  String get inputDriverUnavailable;

  /// No description provided for @sendClipboard.
  ///
  /// In en, this message translates to:
  /// **'Send clipboard'**
  String get sendClipboard;

  /// No description provided for @sendFile.
  ///
  /// In en, this message translates to:
  /// **'Send file'**
  String get sendFile;

  /// No description provided for @portMapping.
  ///
  /// In en, this message translates to:
  /// **'Port mapping'**
  String get portMapping;

  /// No description provided for @privacyScreen.
  ///
  /// In en, this message translates to:
  /// **'Privacy screen'**
  String get privacyScreen;

  /// No description provided for @taskManager.
  ///
  /// In en, this message translates to:
  /// **'Task Manager'**
  String get taskManager;

  /// No description provided for @lock.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get lock;

  /// No description provided for @lockPin.
  ///
  /// In en, this message translates to:
  /// **'Automatic PIN unlock'**
  String get lockPin;

  /// No description provided for @lockPinHint.
  ///
  /// In en, this message translates to:
  /// **'Store this PC’s numeric Windows Hello PIN encrypted on this device only. On future connections, fill it once if the PC is locked and PIN sign-in is selected.'**
  String get lockPinHint;

  /// No description provided for @lockPinEnabled.
  ///
  /// In en, this message translates to:
  /// **'Enabled. The PIN is encrypted on this device only. Enter a new PIN to replace it or delete it to turn off automatic unlock.'**
  String get lockPinEnabled;

  /// No description provided for @lockPinPaused.
  ///
  /// In en, this message translates to:
  /// **'The last unlock was not confirmed. Autofill is paused. Check and save the PIN again, or delete it from this device.'**
  String get lockPinPaused;

  /// No description provided for @lockPinDigits.
  ///
  /// In en, this message translates to:
  /// **'Enter a 4–127 digit PIN'**
  String get lockPinDigits;

  /// No description provided for @lockPinSave.
  ///
  /// In en, this message translates to:
  /// **'Save and enable'**
  String get lockPinSave;

  /// No description provided for @lockPinManual.
  ///
  /// In en, this message translates to:
  /// **'Automatic unlock was not confirmed. Sign in manually and check your PIN settings.'**
  String get lockPinManual;

  /// No description provided for @lockPinNotReady.
  ///
  /// In en, this message translates to:
  /// **'No PIN field detected. Check that the PC’s system input service is running and PIN sign-in is selected.'**
  String get lockPinNotReady;

  /// No description provided for @lockPinStorageError.
  ///
  /// In en, this message translates to:
  /// **'Could not access secure storage on this device. Check your PIN settings.'**
  String get lockPinStorageError;

  /// No description provided for @lockPinSaved.
  ///
  /// In en, this message translates to:
  /// **'PIN saved securely on this device for future connections.'**
  String get lockPinSaved;

  /// No description provided for @lockPinRemoved.
  ///
  /// In en, this message translates to:
  /// **'PIN removed from this device.'**
  String get lockPinRemoved;

  /// No description provided for @restartHost.
  ///
  /// In en, this message translates to:
  /// **'Restart host'**
  String get restartHost;

  /// No description provided for @shutDown.
  ///
  /// In en, this message translates to:
  /// **'Shut down'**
  String get shutDown;

  /// No description provided for @remoteHost.
  ///
  /// In en, this message translates to:
  /// **'Remote host'**
  String get remoteHost;

  /// No description provided for @failed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get failed;

  /// No description provided for @completed.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// No description provided for @listensOnlyOn127001AndLetsTheHostConnectToTheTar.
  ///
  /// In en, this message translates to:
  /// **'Listens only on 127.0.0.1 and lets the host connect to the target'**
  String get listensOnlyOn127001AndLetsTheHostConnectToTheTar;

  /// No description provided for @addRule.
  ///
  /// In en, this message translates to:
  /// **'Add rule'**
  String get addRule;

  /// No description provided for @startAll.
  ///
  /// In en, this message translates to:
  /// **'Start all'**
  String get startAll;

  /// No description provided for @stopAll.
  ///
  /// In en, this message translates to:
  /// **'Stop all'**
  String get stopAll;

  /// No description provided for @rules.
  ///
  /// In en, this message translates to:
  /// **'Rules'**
  String get rules;

  /// No description provided for @noRulesYetAddOneToForwardALocalPortToAnAddressOn.
  ///
  /// In en, this message translates to:
  /// **'No rules yet. Add one to forward a local port to an address on the host.'**
  String get noRulesYetAddOneToForwardALocalPortToAnAddressOn;

  /// No description provided for @localPortMustBeBetween1And65535.
  ///
  /// In en, this message translates to:
  /// **'Local port must be between 1 and 65535'**
  String get localPortMustBeBetween1And65535;

  /// No description provided for @targetPortMustBeBetween1And65535.
  ///
  /// In en, this message translates to:
  /// **'Target port must be between 1 and 65535'**
  String get targetPortMustBeBetween1And65535;

  /// No description provided for @targetAddressIsnTAValidIpOrHostname.
  ///
  /// In en, this message translates to:
  /// **'Target address isn\'t a valid IP or hostname'**
  String get targetAddressIsnTAValidIpOrHostname;

  /// No description provided for @newPortMapping.
  ///
  /// In en, this message translates to:
  /// **'New port mapping'**
  String get newPortMapping;

  /// No description provided for @editPortMapping.
  ///
  /// In en, this message translates to:
  /// **'Edit port mapping'**
  String get editPortMapping;

  /// No description provided for @localPort.
  ///
  /// In en, this message translates to:
  /// **'Local port'**
  String get localPort;

  /// No description provided for @eG8080.
  ///
  /// In en, this message translates to:
  /// **'e.g. 8080'**
  String get eG8080;

  /// No description provided for @targetAddress.
  ///
  /// In en, this message translates to:
  /// **'Target address'**
  String get targetAddress;

  /// No description provided for @targetPort.
  ///
  /// In en, this message translates to:
  /// **'Target port'**
  String get targetPort;

  /// No description provided for @eG80.
  ///
  /// In en, this message translates to:
  /// **'e.g. 80'**
  String get eG80;

  /// No description provided for @nameOptional.
  ///
  /// In en, this message translates to:
  /// **'Name (optional)'**
  String get nameOptional;

  /// No description provided for @eGHomeDashboard.
  ///
  /// In en, this message translates to:
  /// **'e.g. Home dashboard'**
  String get eGHomeDashboard;

  /// No description provided for @keyboard.
  ///
  /// In en, this message translates to:
  /// **'Keyboard'**
  String get keyboard;

  /// No description provided for @desktop.
  ///
  /// In en, this message translates to:
  /// **'Desktop'**
  String get desktop;

  /// No description provided for @taskView.
  ///
  /// In en, this message translates to:
  /// **'Task view'**
  String get taskView;

  /// No description provided for @dragging.
  ///
  /// In en, this message translates to:
  /// **'Dragging'**
  String get dragging;

  /// No description provided for @drag.
  ///
  /// In en, this message translates to:
  /// **'Drag'**
  String get drag;

  /// No description provided for @currentKey.
  ///
  /// In en, this message translates to:
  /// **'Current key'**
  String get currentKey;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @layout.
  ///
  /// In en, this message translates to:
  /// **'Layout'**
  String get layout;

  /// No description provided for @pending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get pending;

  /// No description provided for @hide.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get hide;

  /// No description provided for @pendingText.
  ///
  /// In en, this message translates to:
  /// **'Pending text'**
  String get pendingText;

  /// No description provided for @waitingForTheFirstFrame.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the first frame'**
  String get waitingForTheFirstFrame;

  /// No description provided for @connectionLost.
  ///
  /// In en, this message translates to:
  /// **'Connection lost'**
  String get connectionLost;

  /// No description provided for @reconnect.
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get reconnect;

  /// No description provided for @resumeInterruptedSession.
  ///
  /// In en, this message translates to:
  /// **'Resume interrupted connection'**
  String get resumeInterruptedSession;

  /// No description provided for @reconnectingNetwork.
  ///
  /// In en, this message translates to:
  /// **'Connection lost. Reconnecting…'**
  String get reconnectingNetwork;

  /// No description provided for @waitForPairedLan.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the paired device to return to the local network…'**
  String get waitForPairedLan;

  String get showNetworkQualityWarnings;

  String get dismissNetworkWarning;

  /// No description provided for @weakNetworkNotice.
  ///
  /// In en, this message translates to:
  /// **'Unstable network. Video and input may be delayed.'**
  String get weakNetworkNotice;

  /// No description provided for @failureTitle.
  ///
  /// In en, this message translates to:
  /// **'{title} failed'**
  String failureTitle(Object title);

  /// No description provided for @remotePowerRequiredBody.
  ///
  /// In en, this message translates to:
  /// **'{device} hasn\'t enabled remote power yet. Turn it on in Settings → Remote power on that PC, and make sure Wake-on-LAN is enabled in the BIOS.'**
  String remotePowerRequiredBody(Object device);

  /// No description provided for @wakeNoMacBody.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the MAC address of {device}. Enable remote power on the target PC while it is online.'**
  String wakeNoMacBody(Object device);

  /// No description provided for @confirmRemoteRestartBody.
  ///
  /// In en, this message translates to:
  /// **'Restart {device} remotely? The target PC will force-restart in about 3 seconds; unsaved work may be lost.'**
  String confirmRemoteRestartBody(Object device);

  /// No description provided for @confirmRemoteShutdownBody.
  ///
  /// In en, this message translates to:
  /// **'Shut down {device} remotely? The target PC will force-shut down in about 3 seconds; unsaved work may be lost.'**
  String confirmRemoteShutdownBody(Object device);

  /// No description provided for @deviceIdOffline.
  ///
  /// In en, this message translates to:
  /// **'{id} | Offline'**
  String deviceIdOffline(Object id);

  /// No description provided for @deviceIdControlled.
  ///
  /// In en, this message translates to:
  /// **'{id} | In session'**
  String deviceIdControlled(Object id);

  /// No description provided for @onlineFirst.
  ///
  /// In en, this message translates to:
  /// **'Online first'**
  String get onlineFirst;

  /// No description provided for @wake.
  ///
  /// In en, this message translates to:
  /// **'Wake'**
  String get wake;

  /// No description provided for @restart2.
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get restart2;

  /// No description provided for @shutDown2.
  ///
  /// In en, this message translates to:
  /// **'Shut down'**
  String get shutDown2;

  /// No description provided for @completeYourAccountSecurity.
  ///
  /// In en, this message translates to:
  /// **'Complete your account security'**
  String get completeYourAccountSecurity;

  /// No description provided for @toProtectYourDevicesBindAnEmailAndSetASignInPass.
  ///
  /// In en, this message translates to:
  /// **'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after that.'**
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass;

  /// No description provided for @remotePowerIsOff.
  ///
  /// In en, this message translates to:
  /// **'Remote power is off'**
  String get remotePowerIsOff;

  /// No description provided for @canTWakeTheDevice.
  ///
  /// In en, this message translates to:
  /// **'Can\'t wake the device'**
  String get canTWakeTheDevice;

  /// No description provided for @computerConnection.
  ///
  /// In en, this message translates to:
  /// **'Computer connection'**
  String get computerConnection;

  /// No description provided for @connectWithDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'Connect with device code'**
  String get connectWithDeviceCode;

  /// No description provided for @searchDevices.
  ///
  /// In en, this message translates to:
  /// **'Search devices'**
  String get searchDevices;

  /// No description provided for @finishAccountSetup.
  ///
  /// In en, this message translates to:
  /// **'Finish account setup'**
  String get finishAccountSetup;

  /// No description provided for @off2.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off2;

  /// No description provided for @noMac.
  ///
  /// In en, this message translates to:
  /// **'No MAC'**
  String get noMac;

  /// No description provided for @remoteControl.
  ///
  /// In en, this message translates to:
  /// **'Remote control'**
  String get remoteControl;

  /// No description provided for @useAsExtendedDisplay2.
  ///
  /// In en, this message translates to:
  /// **'Use as extended display'**
  String get useAsExtendedDisplay2;

  /// No description provided for @wakeWakeOnLan.
  ///
  /// In en, this message translates to:
  /// **'Wake (Wake-on-LAN)'**
  String get wakeWakeOnLan;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @copyDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'Copy device code'**
  String get copyDeviceCode;

  /// No description provided for @forceDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Force disconnect'**
  String get forceDisconnect;

  /// No description provided for @removeDevice.
  ///
  /// In en, this message translates to:
  /// **'Remove device'**
  String get removeDevice;

  /// No description provided for @renameDevice.
  ///
  /// In en, this message translates to:
  /// **'Rename device'**
  String get renameDevice;

  /// No description provided for @deviceName.
  ///
  /// In en, this message translates to:
  /// **'Device name'**
  String get deviceName;

  /// No description provided for @confirmRemoteRestart.
  ///
  /// In en, this message translates to:
  /// **'Confirm remote restart'**
  String get confirmRemoteRestart;

  /// No description provided for @remoteUpdate.
  ///
  /// In en, this message translates to:
  /// **'Update remotely'**
  String get remoteUpdate;

  /// No description provided for @confirmRemoteUpdateBody.
  ///
  /// In en, this message translates to:
  /// **'Check for and install the latest available version on {device}? The device will go offline during the update.'**
  String confirmRemoteUpdateBody(Object device);

  /// No description provided for @remoteUpdateStarted.
  ///
  /// In en, this message translates to:
  /// **'The device has started updating.'**
  String get remoteUpdateStarted;

  /// No description provided for @remoteUpdateCurrent.
  ///
  /// In en, this message translates to:
  /// **'The device is already running the latest available version.'**
  String get remoteUpdateCurrent;

  /// No description provided for @remoteUpdateBusy.
  ///
  /// In en, this message translates to:
  /// **'The device is busy. Try again when it is idle.'**
  String get remoteUpdateBusy;

  /// No description provided for @remoteUpdateUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The device is offline or does not support remote updates.'**
  String get remoteUpdateUnavailable;

  /// No description provided for @remoteUpdateUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'The device did not confirm the request. Check its status again in a moment.'**
  String get remoteUpdateUnconfirmed;

  /// No description provided for @remoteUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'The remote update could not be started. Try again later.'**
  String get remoteUpdateFailed;

  /// No description provided for @confirmRemoteShutdown.
  ///
  /// In en, this message translates to:
  /// **'Confirm remote shutdown'**
  String get confirmRemoteShutdown;

  /// No description provided for @restartNow.
  ///
  /// In en, this message translates to:
  /// **'Restart now'**
  String get restartNow;

  /// No description provided for @shutDownNow.
  ///
  /// In en, this message translates to:
  /// **'Shut down now'**
  String get shutDownNow;

  /// No description provided for @remotePower.
  ///
  /// In en, this message translates to:
  /// **'Remote power'**
  String get remotePower;

  /// No description provided for @allDevices.
  ///
  /// In en, this message translates to:
  /// **'All devices'**
  String get allDevices;

  /// No description provided for @onlineDevices.
  ///
  /// In en, this message translates to:
  /// **'Online devices'**
  String get onlineDevices;

  /// No description provided for @list.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get list;

  /// No description provided for @grid.
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get grid;

  /// No description provided for @view.
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get view;

  /// No description provided for @powerOn.
  ///
  /// In en, this message translates to:
  /// **'Power on'**
  String get powerOn;

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @signIn2.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signIn2;

  /// No description provided for @noDevicesYet.
  ///
  /// In en, this message translates to:
  /// **'No devices yet'**
  String get noDevicesYet;

  /// No description provided for @noMatchingDevices.
  ///
  /// In en, this message translates to:
  /// **'No matching devices'**
  String get noMatchingDevices;

  /// No description provided for @resetFilters.
  ///
  /// In en, this message translates to:
  /// **'Reset filters'**
  String get resetFilters;

  /// No description provided for @str6DigitAuthenticatorCode.
  ///
  /// In en, this message translates to:
  /// **'6-digit authenticator code'**
  String get str6DigitAuthenticatorCode;

  /// No description provided for @str6DigitEmailCode.
  ///
  /// In en, this message translates to:
  /// **'6-digit email code'**
  String get str6DigitEmailCode;

  /// No description provided for @back2.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back2;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @thePasswordsDonTMatch.
  ///
  /// In en, this message translates to:
  /// **'The passwords don\'t match'**
  String get thePasswordsDonTMatch;

  /// No description provided for @twoStepVerification.
  ///
  /// In en, this message translates to:
  /// **'Two-step verification'**
  String get twoStepVerification;

  /// No description provided for @twoStepVerificationTimedOutPleaseSignInAgain.
  ///
  /// In en, this message translates to:
  /// **'Two-step verification timed out. Please sign in again.'**
  String get twoStepVerificationTimedOutPleaseSignInAgain;

  /// No description provided for @primaryEmail.
  ///
  /// In en, this message translates to:
  /// **'Primary email'**
  String get primaryEmail;

  /// No description provided for @signInWithALoginKey.
  ///
  /// In en, this message translates to:
  /// **'Sign in with a login key'**
  String get signInWithALoginKey;

  /// No description provided for @recoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Recovery email'**
  String get recoveryEmail;

  /// No description provided for @otherSignInOptions.
  ///
  /// In en, this message translates to:
  /// **'Other sign-in options'**
  String get otherSignInOptions;

  /// No description provided for @incorrectAuthenticatorCodePleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Incorrect authenticator code. Please try again.'**
  String get incorrectAuthenticatorCodePleaseTryAgain;

  /// No description provided for @couldnTStartTheSignInPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start the sign-in. Please try again.'**
  String get couldnTStartTheSignInPleaseTryAgain;

  /// No description provided for @sending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get sending;

  /// No description provided for @couldnTSend.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send'**
  String get couldnTSend;

  /// No description provided for @sendCode.
  ///
  /// In en, this message translates to:
  /// **'Send code'**
  String get sendCode;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @passwordResetSignInWithYourNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Password reset. Sign in with your new password.'**
  String get passwordResetSignInWithYourNewPassword;

  /// No description provided for @passwordMustBe8To128Characters.
  ///
  /// In en, this message translates to:
  /// **'Password must be 8 to 128 characters'**
  String get passwordMustBe8To128Characters;

  /// No description provided for @canTReachTheServerRightNowSoSigningInIsnTPossibl.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the server right now, so signing in isn\'t possible. Check your network and try again.'**
  String get canTReachTheServerRightNowSoSigningInIsnTPossibl;

  /// No description provided for @thisAccountUses2faEnterThe6DigitCodeFromYourAuth.
  ///
  /// In en, this message translates to:
  /// **'This account uses 2FA. Enter the 6-digit code from your authenticator app.'**
  String get thisAccountUses2faEnterThe6DigitCodeFromYourAuth;

  /// No description provided for @wechat.
  ///
  /// In en, this message translates to:
  /// **'WeChat'**
  String get wechat;

  /// No description provided for @recoverAccount.
  ///
  /// In en, this message translates to:
  /// **'Recover account'**
  String get recoverAccount;

  /// No description provided for @submitting.
  ///
  /// In en, this message translates to:
  /// **'Submitting…'**
  String get submitting;

  /// No description provided for @newPassword8128Characters.
  ///
  /// In en, this message translates to:
  /// **'New password (8-128 characters)'**
  String get newPassword8128Characters;

  /// No description provided for @canTSignIn.
  ///
  /// In en, this message translates to:
  /// **'Can\'t sign in?'**
  String get canTSignIn;

  /// No description provided for @displayName.
  ///
  /// In en, this message translates to:
  /// **'Display name'**
  String get displayName;

  /// No description provided for @couldnTOpenTheBrowserCheckYourDefaultBrowserSett.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the browser. Check your default browser settings.'**
  String get couldnTOpenTheBrowserCheckYourDefaultBrowserSett;

  /// No description provided for @lookupFailed.
  ///
  /// In en, this message translates to:
  /// **'Lookup failed'**
  String get lookupFailed;

  /// No description provided for @lookingUp.
  ///
  /// In en, this message translates to:
  /// **'Looking up…'**
  String get lookingUp;

  /// No description provided for @thisServerDoesnTAcceptSignUpsYet.
  ///
  /// In en, this message translates to:
  /// **'This server doesn\'t accept sign-ups yet'**
  String get thisServerDoesnTAcceptSignUpsYet;

  /// No description provided for @signUp.
  ///
  /// In en, this message translates to:
  /// **'Sign up'**
  String get signUp;

  /// No description provided for @signUpFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-up failed'**
  String get signUpFailed;

  /// No description provided for @signUpAndSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign up and sign in'**
  String get signUpAndSignIn;

  /// No description provided for @signIn3.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signIn3;

  /// No description provided for @signingIn.
  ///
  /// In en, this message translates to:
  /// **'Signing in…'**
  String get signingIn;

  /// No description provided for @signInFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in failed'**
  String get signInFailed;

  /// No description provided for @loginKey.
  ///
  /// In en, this message translates to:
  /// **'Login key'**
  String get loginKey;

  /// No description provided for @theLoginKeyIsInvalidOrWasRemoved.
  ///
  /// In en, this message translates to:
  /// **'The login key is invalid or was removed'**
  String get theLoginKeyIsInvalidOrWasRemoved;

  /// No description provided for @signInAuthorizationWasnTCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Sign-in authorization wasn\'t completed. Please try again.'**
  String get signInAuthorizationWasnTCompletedPleaseTryAgain;

  /// No description provided for @confirmFullEmail.
  ///
  /// In en, this message translates to:
  /// **'Confirm full email'**
  String get confirmFullEmail;

  /// No description provided for @confirmNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm new password'**
  String get confirmNewPassword;

  /// No description provided for @getCode.
  ///
  /// In en, this message translates to:
  /// **'Get code'**
  String get getCode;

  /// No description provided for @enterThe6DigitAuthenticatorCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit authenticator code'**
  String get enterThe6DigitAuthenticatorCode;

  /// No description provided for @enterThe6DigitEmailCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit email code'**
  String get enterThe6DigitEmailCode;

  /// No description provided for @enterYourFullEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter your full email'**
  String get enterYourFullEmail;

  /// No description provided for @enterAValidEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get enterAValidEmailAddress;

  /// No description provided for @enterAValidEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email'**
  String get enterAValidEmail;

  /// No description provided for @enterYourLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Enter your login key'**
  String get enterYourLoginKey;

  /// No description provided for @enterYourEmailAndPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter your email and password'**
  String get enterYourEmailAndPassword;

  /// No description provided for @enterTheEmailCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the email code'**
  String get enterTheEmailCode;

  /// No description provided for @enterALoginKeyYouCreatedEarlierToSignInQuickly.
  ///
  /// In en, this message translates to:
  /// **'Enter a login key you created earlier to sign in quickly.'**
  String get enterALoginKeyYouCreatedEarlierToSignInQuickly;

  /// No description provided for @enterYourAccountOrRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter your account or recovery email'**
  String get enterYourAccountOrRecoveryEmail;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @emailAddress.
  ///
  /// In en, this message translates to:
  /// **'Email address'**
  String get emailAddress;

  /// No description provided for @resend.
  ///
  /// In en, this message translates to:
  /// **'Resend'**
  String get resend;

  /// No description provided for @reopen.
  ///
  /// In en, this message translates to:
  /// **'Reopen'**
  String get reopen;

  /// No description provided for @resetPassword.
  ///
  /// In en, this message translates to:
  /// **'Reset password'**
  String get resetPassword;

  /// No description provided for @passwordResetFailed.
  ///
  /// In en, this message translates to:
  /// **'Password reset failed'**
  String get passwordResetFailed;

  /// No description provided for @verifying.
  ///
  /// In en, this message translates to:
  /// **'Verifying…'**
  String get verifying;

  /// No description provided for @verifyToContinue.
  ///
  /// In en, this message translates to:
  /// **'Verify to continue'**
  String get verifyToContinue;

  /// No description provided for @verificationExpiredPleaseTryAgain2.
  ///
  /// In en, this message translates to:
  /// **'Verification expired. Please try again.'**
  String get verificationExpiredPleaseTryAgain2;

  /// No description provided for @verifyAndSignIn.
  ///
  /// In en, this message translates to:
  /// **'Verify and sign in'**
  String get verifyAndSignIn;

  /// No description provided for @code.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get code;

  /// No description provided for @verifyEmail.
  ///
  /// In en, this message translates to:
  /// **'Verify email'**
  String get verifyEmail;

  /// No description provided for @signInWithProvider.
  ///
  /// In en, this message translates to:
  /// **'Sign in with {provider}'**
  String signInWithProvider(Object provider);

  /// No description provided for @completeProviderAuthInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Complete the {provider} sign-in in your browser; you\'ll be returned to Osmium automatically.'**
  String completeProviderAuthInBrowser(Object provider);

  /// No description provided for @receiveEmailAt.
  ///
  /// In en, this message translates to:
  /// **'Receiving at: {email}'**
  String receiveEmailAt(Object email);

  /// No description provided for @codeSentTo.
  ///
  /// In en, this message translates to:
  /// **'Code sent to {email}'**
  String codeSentTo(Object email);

  /// No description provided for @thisServerHasnTPublishedAnIosBuildYet.
  ///
  /// In en, this message translates to:
  /// **'This server hasn\'t published an iOS build yet'**
  String get thisServerHasnTPublishedAnIosBuildYet;

  /// No description provided for @checkFailedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Check failed. Please try again.'**
  String get checkFailedPleaseTryAgain;

  /// No description provided for @youReOnTheLatestVersion.
  ///
  /// In en, this message translates to:
  /// **'You\'re on the latest version'**
  String get youReOnTheLatestVersion;

  /// No description provided for @couldnTStartLinkingPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start linking. Please try again.'**
  String get couldnTStartLinkingPleaseTryAgain;

  /// No description provided for @accountLinkingWasnTCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Account linking wasn\'t completed. Please try again.'**
  String get accountLinkingWasnTCompletedPleaseTryAgain;

  /// No description provided for @couldnTUnlinkTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t unlink the account'**
  String get couldnTUnlinkTheAccount;

  /// No description provided for @couldnTReadTheSelectedImage.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the selected image'**
  String get couldnTReadTheSelectedImage;

  /// No description provided for @imageProcessingFailedTryADifferentImage.
  ///
  /// In en, this message translates to:
  /// **'Image processing failed. Try a different image.'**
  String get imageProcessingFailedTryADifferentImage;

  /// No description provided for @couldnTUpdateTheAvatar.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the avatar'**
  String get couldnTUpdateTheAvatar;

  /// No description provided for @avatarUploadFailed.
  ///
  /// In en, this message translates to:
  /// **'Avatar upload failed'**
  String get avatarUploadFailed;

  /// No description provided for @couldnTRemoveTheAvatar.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the avatar'**
  String get couldnTRemoveTheAvatar;

  /// No description provided for @enterADisplayName.
  ///
  /// In en, this message translates to:
  /// **'Enter a display name'**
  String get enterADisplayName;

  /// No description provided for @couldnTChangeTheDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the display name'**
  String get couldnTChangeTheDisplayName;

  /// No description provided for @enterYourCurrentPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter your current password'**
  String get enterYourCurrentPassword;

  /// No description provided for @enterYourCurrentFullEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter your current full email'**
  String get enterYourCurrentFullEmail;

  /// No description provided for @enterAValidNewEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid new email'**
  String get enterAValidNewEmail;

  /// No description provided for @enterTheCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the code'**
  String get enterTheCode;

  /// No description provided for @couldnTBindTheEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t bind the email'**
  String get couldnTBindTheEmail;

  /// No description provided for @couldnTChangeTheEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the email'**
  String get couldnTChangeTheEmail;

  /// No description provided for @couldnTSetThePassword.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t set the password'**
  String get couldnTSetThePassword;

  /// No description provided for @couldnTGetTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t get the login key'**
  String get couldnTGetTheLoginKey;

  /// No description provided for @couldnTRemoveTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the login key'**
  String get couldnTRemoveTheLoginKey;

  /// No description provided for @bindAnEmailBeforeCreatingALoginKey.
  ///
  /// In en, this message translates to:
  /// **'Bind an email before creating a login key'**
  String get bindAnEmailBeforeCreatingALoginKey;

  /// No description provided for @couldnTSendTheCode.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send the code'**
  String get couldnTSendTheCode;

  /// No description provided for @couldnTCreateTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t create the login key'**
  String get couldnTCreateTheLoginKey;

  /// No description provided for @enterYourCurrentPassword2.
  ///
  /// In en, this message translates to:
  /// **'Enter your current password'**
  String get enterYourCurrentPassword2;

  /// No description provided for @enterAValidRecoveryEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid recovery email address'**
  String get enterAValidRecoveryEmailAddress;

  /// No description provided for @recoveryEmailRemoved.
  ///
  /// In en, this message translates to:
  /// **'Recovery email removed'**
  String get recoveryEmailRemoved;

  /// No description provided for @recoveryEmailUpdated.
  ///
  /// In en, this message translates to:
  /// **'Recovery email updated'**
  String get recoveryEmailUpdated;

  /// No description provided for @operationFailed.
  ///
  /// In en, this message translates to:
  /// **'Operation failed'**
  String get operationFailed;

  /// No description provided for @enterAValidServerAddressOrLeaveItEmptyForTheOffi.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid server address, or leave it empty for the official server'**
  String get enterAValidServerAddressOrLeaveItEmptyForTheOffi;

  /// No description provided for @thisDevice.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get thisDevice;

  /// No description provided for @thisDeviceSCode.
  ///
  /// In en, this message translates to:
  /// **'This device\'s code'**
  String get thisDeviceSCode;

  /// No description provided for @thisDeviceSName.
  ///
  /// In en, this message translates to:
  /// **'This device\'s name'**
  String get thisDeviceSName;

  /// No description provided for @control.
  ///
  /// In en, this message translates to:
  /// **'Control'**
  String get control;

  /// No description provided for @defaultControlMode.
  ///
  /// In en, this message translates to:
  /// **'Default control mode'**
  String get defaultControlMode;

  /// No description provided for @screenTouch2.
  ///
  /// In en, this message translates to:
  /// **'Screen touch'**
  String get screenTouch2;

  /// No description provided for @precisionMouse.
  ///
  /// In en, this message translates to:
  /// **'Precision mouse'**
  String get precisionMouse;

  /// No description provided for @precisionMouseAcceleration.
  ///
  /// In en, this message translates to:
  /// **'Mouse acceleration'**
  String get precisionMouseAcceleration;

  /// No description provided for @defaultPrecisionMouseAcceleration.
  ///
  /// In en, this message translates to:
  /// **'Default precision mouse acceleration'**
  String get defaultPrecisionMouseAcceleration;

  /// No description provided for @precisionMagnifier.
  ///
  /// In en, this message translates to:
  /// **'Precision magnifier'**
  String get precisionMagnifier;

  /// No description provided for @precisionMouseBottomBar.
  ///
  /// In en, this message translates to:
  /// **'Precision mouse bottom bar'**
  String get precisionMouseBottomBar;

  /// No description provided for @haptics.
  ///
  /// In en, this message translates to:
  /// **'Haptics'**
  String get haptics;

  /// No description provided for @picturePerformance.
  ///
  /// In en, this message translates to:
  /// **'Picture & performance'**
  String get picturePerformance;

  /// No description provided for @maxStreamResolution.
  ///
  /// In en, this message translates to:
  /// **'Max stream resolution'**
  String get maxStreamResolution;

  /// No description provided for @unlockHighBitrateCap500Mbps.
  ///
  /// In en, this message translates to:
  /// **'Unlock high bitrate cap (500 Mbps)'**
  String get unlockHighBitrateCap500Mbps;

  /// No description provided for @str150MbpsByDefaultUpTo500MbpsWhenEnabled.
  ///
  /// In en, this message translates to:
  /// **'150 Mbps by default; up to 500 Mbps when enabled'**
  String get str150MbpsByDefaultUpTo500MbpsWhenEnabled;

  /// No description provided for @codec.
  ///
  /// In en, this message translates to:
  /// **'Codec'**
  String get codec;

  /// No description provided for @remoteAudio.
  ///
  /// In en, this message translates to:
  /// **'Remote audio'**
  String get remoteAudio;

  /// No description provided for @connectionMode.
  ///
  /// In en, this message translates to:
  /// **'Connection mode'**
  String get connectionMode;

  String get appliesToConnectionsStartedHerePunchOnlyAndDirec;

  /// No description provided for @punchOnly.
  ///
  /// In en, this message translates to:
  /// **'Punch only'**
  String get punchOnly;

  /// No description provided for @directOnly.
  ///
  /// In en, this message translates to:
  /// **'Direct only'**
  String get directOnly;

  /// No description provided for @relayOnly.
  ///
  /// In en, this message translates to:
  /// **'Relay only'**
  String get relayOnly;

  /// No description provided for @sessionUseRelay.
  ///
  /// In en, this message translates to:
  /// **'Use relay'**
  String get sessionUseRelay;

  /// No description provided for @sessionUseRelayHint.
  ///
  /// In en, this message translates to:
  /// **'Switch the current session to a relay.'**
  String get sessionUseRelayHint;

  /// No description provided for @sessionAutomaticRelayFallback.
  ///
  /// In en, this message translates to:
  /// **'Switch to relay during a session'**
  String get sessionAutomaticRelayFallback;

  String get sessionAutomaticRelayFallbackHint;

  /// No description provided for @sessionLanDirectOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'Unavailable on LAN'**
  String get sessionLanDirectOnlyHint;

  /// No description provided for @sessionRelaySwitching.
  ///
  /// In en, this message translates to:
  /// **'Connecting to a relay'**
  String get sessionRelaySwitching;

  /// No description provided for @sessionRelaySwitched.
  ///
  /// In en, this message translates to:
  /// **'Using relay'**
  String get sessionRelaySwitched;

  /// No description provided for @sessionRelaySwitchFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not switch to a relay. Continuing on the current connection.'**
  String get sessionRelaySwitchFailed;

  /// No description provided for @sessionDirectSwitching.
  ///
  /// In en, this message translates to:
  /// **'Trying a direct connection'**
  String get sessionDirectSwitching;

  /// No description provided for @sessionDirectSwitched.
  ///
  /// In en, this message translates to:
  /// **'Switched to a direct connection'**
  String get sessionDirectSwitched;

  /// No description provided for @sessionDirectSwitchFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not connect directly. Continuing on the relay.'**
  String get sessionDirectSwitchFailed;

  /// No description provided for @bypassLocalProxy.
  ///
  /// In en, this message translates to:
  /// **'Bypass local proxy'**
  String get bypassLocalProxy;

  /// No description provided for @bypassLocalProxyHint.
  ///
  /// In en, this message translates to:
  /// **'Prefer Wi-Fi or Ethernet for LAN connections. If you still cannot connect, allow local network access in your VPN settings.'**
  String get bypassLocalProxyHint;

  /// No description provided for @ipv6Direct.
  ///
  /// In en, this message translates to:
  /// **'IPv6 direct connections'**
  String get ipv6Direct;

  /// No description provided for @ipv6DirectHint.
  ///
  /// In en, this message translates to:
  /// **'Both devices must enable this for new connections to use IPv6. Direct connections use IPv4 by default. LAN connections always use IPv4.'**
  String get ipv6DirectHint;

  /// No description provided for @conservativePunching.
  ///
  /// In en, this message translates to:
  /// **'Conservative punching'**
  String get conservativePunching;

  /// No description provided for @turnOnWhenTheRouterDropsOrStuttersLowersP2pProbe.
  ///
  /// In en, this message translates to:
  /// **'Turn on when the router drops or stutters; lowers P2P probe concurrency'**
  String get turnOnWhenTheRouterDropsOrStuttersLowersP2pProbe;

  /// No description provided for @clipboardSync.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync'**
  String get clipboardSync;

  /// No description provided for @serverAddress.
  ///
  /// In en, this message translates to:
  /// **'Server address'**
  String get serverAddress;

  /// No description provided for @showControllerOnlyDevices.
  ///
  /// In en, this message translates to:
  /// **'Show controller-only devices'**
  String get showControllerOnlyDevices;

  /// No description provided for @showControllerOnlyDevicesHint.
  ///
  /// In en, this message translates to:
  /// **'Show phones, tablets, and web clients in the device list. They can only start remote sessions.'**
  String get showControllerOnlyDevicesHint;

  /// No description provided for @defaultOfficialServer.
  ///
  /// In en, this message translates to:
  /// **'Default official server'**
  String get defaultOfficialServer;

  /// No description provided for @securityAppearance.
  ///
  /// In en, this message translates to:
  /// **'Security & appearance'**
  String get securityAppearance;

  /// No description provided for @endToEndEncryption.
  ///
  /// In en, this message translates to:
  /// **'End-to-end encryption'**
  String get endToEndEncryption;

  /// No description provided for @performanceOverlay.
  ///
  /// In en, this message translates to:
  /// **'Performance overlay'**
  String get performanceOverlay;

  /// No description provided for @lockOsdPosition.
  ///
  /// In en, this message translates to:
  /// **'Lock OSD position'**
  String get lockOsdPosition;

  /// No description provided for @networkOsd.
  ///
  /// In en, this message translates to:
  /// **'Network status OSD'**
  String get networkOsd;

  /// No description provided for @osdSignalProtocol.
  ///
  /// In en, this message translates to:
  /// **'Signal {protocol}'**
  String osdSignalProtocol(String protocol);

  /// No description provided for @osdRelayProtocol.
  ///
  /// In en, this message translates to:
  /// **'Relay {protocol}'**
  String osdRelayProtocol(String protocol);

  /// No description provided for @networkOsdTitle.
  ///
  /// In en, this message translates to:
  /// **'Network status'**
  String get networkOsdTitle;

  /// No description provided for @networkOsdSize.
  ///
  /// In en, this message translates to:
  /// **'Network OSD size'**
  String get networkOsdSize;

  /// No description provided for @networkOsdSmall.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get networkOsdSmall;

  /// No description provided for @networkOsdMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get networkOsdMedium;

  /// No description provided for @networkOsdLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get networkOsdLarge;

  /// No description provided for @networkOsdBitrate.
  ///
  /// In en, this message translates to:
  /// **'Bitrate {value} Mbps'**
  String networkOsdBitrate(String value);

  /// No description provided for @networkOsdLoss.
  ///
  /// In en, this message translates to:
  /// **'Loss {value}%'**
  String networkOsdLoss(String value);

  /// No description provided for @viewDetailedStats.
  ///
  /// In en, this message translates to:
  /// **'View detailed stats'**
  String get viewDetailedStats;

  /// No description provided for @statNetworkLatency.
  ///
  /// In en, this message translates to:
  /// **'Network latency'**
  String get statNetworkLatency;

  /// No description provided for @statFrameLatency.
  ///
  /// In en, this message translates to:
  /// **'Frame latency'**
  String get statFrameLatency;

  /// No description provided for @statFrameRate.
  ///
  /// In en, this message translates to:
  /// **'Frame rate'**
  String get statFrameRate;

  /// No description provided for @statBandwidth.
  ///
  /// In en, this message translates to:
  /// **'Bandwidth'**
  String get statBandwidth;

  /// No description provided for @statPacketLoss.
  ///
  /// In en, this message translates to:
  /// **'Packet loss'**
  String get statPacketLoss;

  /// No description provided for @statConnectionTime.
  ///
  /// In en, this message translates to:
  /// **'Connection time'**
  String get statConnectionTime;

  /// No description provided for @statTransportChannel.
  ///
  /// In en, this message translates to:
  /// **'Transport'**
  String get statTransportChannel;

  /// No description provided for @statEncryptedChannel.
  ///
  /// In en, this message translates to:
  /// **'Encrypted channel'**
  String get statEncryptedChannel;

  /// No description provided for @statSignalProtocol.
  ///
  /// In en, this message translates to:
  /// **'Signaling'**
  String get statSignalProtocol;

  /// No description provided for @statRelayProtocol.
  ///
  /// In en, this message translates to:
  /// **'Relay protocol'**
  String get statRelayProtocol;

  /// No description provided for @statHostIp.
  ///
  /// In en, this message translates to:
  /// **'Host IP'**
  String get statHostIp;

  /// No description provided for @statClientIp.
  ///
  /// In en, this message translates to:
  /// **'Client IP'**
  String get statClientIp;

  /// No description provided for @statClientVersion.
  ///
  /// In en, this message translates to:
  /// **'Client version'**
  String get statClientVersion;

  /// No description provided for @statClientSystem.
  ///
  /// In en, this message translates to:
  /// **'Client OS'**
  String get statClientSystem;

  /// No description provided for @statResolution.
  ///
  /// In en, this message translates to:
  /// **'Resolution'**
  String get statResolution;

  /// No description provided for @statCodecMode.
  ///
  /// In en, this message translates to:
  /// **'Codec'**
  String get statCodecMode;

  /// No description provided for @statColorFormat.
  ///
  /// In en, this message translates to:
  /// **'Color format'**
  String get statColorFormat;

  /// No description provided for @statDecoder.
  ///
  /// In en, this message translates to:
  /// **'Decoder'**
  String get statDecoder;

  /// No description provided for @statHardwareDecode.
  ///
  /// In en, this message translates to:
  /// **'Hardware'**
  String get statHardwareDecode;

  /// No description provided for @statRouteLanDirect.
  ///
  /// In en, this message translates to:
  /// **'UDP LAN Direct'**
  String get statRouteLanDirect;

  /// No description provided for @statRouteIpv6Direct.
  ///
  /// In en, this message translates to:
  /// **'UDP IPv6 Direct'**
  String get statRouteIpv6Direct;

  /// No description provided for @statRouteP2pDirect.
  ///
  /// In en, this message translates to:
  /// **'UDP P2P Direct'**
  String get statRouteP2pDirect;

  /// No description provided for @statRouteRelay.
  ///
  /// In en, this message translates to:
  /// **'Cloud Relay'**
  String get statRouteRelay;

  /// No description provided for @statRouteRelayWithLocation.
  ///
  /// In en, this message translates to:
  /// **'Cloud Relay ({location})'**
  String statRouteRelayWithLocation(String location);

  /// No description provided for @compact2.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get compact2;

  /// No description provided for @standard2.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get standard2;

  /// No description provided for @detailed2.
  ///
  /// In en, this message translates to:
  /// **'Detailed'**
  String get detailed2;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @aboutGithubRepository.
  ///
  /// In en, this message translates to:
  /// **'GitHub source code'**
  String get aboutGithubRepository;

  /// No description provided for @aboutGithubContributors.
  ///
  /// In en, this message translates to:
  /// **'GitHub contributors'**
  String get aboutGithubContributors;

  /// No description provided for @aboutViewContributors.
  ///
  /// In en, this message translates to:
  /// **'View all contributors on GitHub'**
  String get aboutViewContributors;

  /// No description provided for @aboutVersion.
  ///
  /// In en, this message translates to:
  /// **'App version'**
  String get aboutVersion;

  /// No description provided for @aboutBuildHash.
  ///
  /// In en, this message translates to:
  /// **'Build Git hash'**
  String get aboutBuildHash;

  /// No description provided for @aboutBuildInfoUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get aboutBuildInfoUnavailable;

  /// No description provided for @aboutOpenSourceLicenses.
  ///
  /// In en, this message translates to:
  /// **'Open-source licenses'**
  String get aboutOpenSourceLicenses;

  /// No description provided for @aboutLinkFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to open the link'**
  String get aboutLinkFailed;

  /// No description provided for @checkForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get checkForUpdates;

  /// No description provided for @checking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get checking;

  /// No description provided for @signOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get signOut;

  /// No description provided for @restoreTheDefaultServer.
  ///
  /// In en, this message translates to:
  /// **'Restore the default server'**
  String get restoreTheDefaultServer;

  /// No description provided for @changeDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Change display name'**
  String get changeDisplayName;

  /// No description provided for @saving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saving;

  /// No description provided for @bindEmail.
  ///
  /// In en, this message translates to:
  /// **'Bind email'**
  String get bindEmail;

  /// No description provided for @changeEmail.
  ///
  /// In en, this message translates to:
  /// **'Change email'**
  String get changeEmail;

  /// No description provided for @currentEmail.
  ///
  /// In en, this message translates to:
  /// **'Current email'**
  String get currentEmail;

  /// No description provided for @currentPassword.
  ///
  /// In en, this message translates to:
  /// **'Current password'**
  String get currentPassword;

  /// No description provided for @newEmail.
  ///
  /// In en, this message translates to:
  /// **'New email'**
  String get newEmail;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// No description provided for @setSignInPassword.
  ///
  /// In en, this message translates to:
  /// **'Set sign-in password'**
  String get setSignInPassword;

  /// No description provided for @confirmEmail.
  ///
  /// In en, this message translates to:
  /// **'Confirm email'**
  String get confirmEmail;

  /// No description provided for @emailCode.
  ///
  /// In en, this message translates to:
  /// **'Email code'**
  String get emailCode;

  /// No description provided for @emailCodeSpamHint.
  ///
  /// In en, this message translates to:
  /// **'If the email does not arrive, check your spam or junk folder.'**
  String get emailCodeSpamHint;

  /// No description provided for @signInPassword8128Characters.
  ///
  /// In en, this message translates to:
  /// **'Sign-in password (8-128 characters)'**
  String get signInPassword8128Characters;

  /// No description provided for @confirmSignInPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm sign-in password'**
  String get confirmSignInPassword;

  /// No description provided for @exit.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exit;

  /// No description provided for @youLlReturnToTheAppAutomaticallyOnceAuthorized.
  ///
  /// In en, this message translates to:
  /// **'You\'ll return to the app automatically once authorized'**
  String get youLlReturnToTheAppAutomaticallyOnceAuthorized;

  /// No description provided for @unlinkAccount.
  ///
  /// In en, this message translates to:
  /// **'Unlink account'**
  String get unlinkAccount;

  /// No description provided for @working.
  ///
  /// In en, this message translates to:
  /// **'Working…'**
  String get working;

  /// No description provided for @unlink.
  ///
  /// In en, this message translates to:
  /// **'Unlink'**
  String get unlink;

  /// No description provided for @aLoginKeyLetsYouSignInToOsmiumWithoutAPasswordOr.
  ///
  /// In en, this message translates to:
  String get aLoginKeyLetsYouSignInToOsmiumWithoutAPasswordOr;

  /// No description provided for @noLoginKeysYet.
  ///
  /// In en, this message translates to:
  /// **'No login keys yet'**
  String get noLoginKeysYet;

  /// No description provided for @newKey.
  ///
  /// In en, this message translates to:
  /// **'New key'**
  String get newKey;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @createLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Create login key'**
  String get createLoginKey;

  /// No description provided for @keyNameOptional.
  ///
  /// In en, this message translates to:
  /// **'Key name (optional)'**
  String get keyNameOptional;

  /// No description provided for @creating.
  ///
  /// In en, this message translates to:
  /// **'Creating…'**
  String get creating;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @loginKeyCreated.
  ///
  /// In en, this message translates to:
  /// **'Login key created'**
  String get loginKeyCreated;

  /// No description provided for @thisKeyIsShownOnlyOnceCopyAndStoreItSomewhereSaf.
  ///
  /// In en, this message translates to:
  /// **'This key is shown only once. Copy and store it somewhere safe before closing.'**
  String get thisKeyIsShownOnlyOnceCopyAndStoreItSomewhereSaf;

  /// No description provided for @copyKey.
  ///
  /// In en, this message translates to:
  /// **'Copy key'**
  String get copyKey;

  /// No description provided for @iVeSavedIt.
  ///
  /// In en, this message translates to:
  /// **'I\'ve saved it'**
  String get iVeSavedIt;

  /// No description provided for @manageRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Manage recovery email'**
  String get manageRecoveryEmail;

  /// No description provided for @addRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Add recovery email'**
  String get addRecoveryEmail;

  /// No description provided for @change.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get change;

  /// No description provided for @newRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'New recovery email'**
  String get newRecoveryEmail;

  /// No description provided for @remove2.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove2;

  /// No description provided for @osmiumUser.
  ///
  /// In en, this message translates to:
  /// **'Osmium user'**
  String get osmiumUser;

  /// No description provided for @noEmailBound.
  ///
  /// In en, this message translates to:
  /// **'No email bound'**
  String get noEmailBound;

  /// No description provided for @incomplete.
  ///
  /// In en, this message translates to:
  /// **'Incomplete'**
  String get incomplete;

  /// No description provided for @locked.
  ///
  /// In en, this message translates to:
  /// **'Locked'**
  String get locked;

  /// No description provided for @forYourAccountSSecurityBindAnEmailAndSetASignInP.
  ///
  /// In en, this message translates to:
  /// **'For your account\'s security, bind an email and set a sign-in password first. Remote power and profile edits unlock right after.'**
  String get forYourAccountSSecurityBindAnEmailAndSetASignInP;

  /// No description provided for @forYourAccountSSecuritySetASignInPasswordFirstRe.
  ///
  /// In en, this message translates to:
  /// **'For your account\'s security, set a sign-in password first. Remote power and profile edits unlock right after.'**
  String get forYourAccountSSecuritySetASignInPasswordFirstRe;

  /// No description provided for @changeAvatar.
  ///
  /// In en, this message translates to:
  /// **'Change avatar'**
  String get changeAvatar;

  /// No description provided for @avatarTitle.
  ///
  /// In en, this message translates to:
  /// **'Avatar'**
  String get avatarTitle;

  /// No description provided for @downloadAvatar.
  ///
  /// In en, this message translates to:
  /// **'Download avatar'**
  String get downloadAvatar;

  /// No description provided for @avatarSaved.
  ///
  /// In en, this message translates to:
  /// **'Avatar saved'**
  String get avatarSaved;

  /// No description provided for @avatarSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save the avatar. Please try again.'**
  String get avatarSaveFailed;

  /// No description provided for @removeAvatarConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove your current avatar and restore the default one?'**
  String get removeAvatarConfirm;

  /// No description provided for @noAvatar.
  ///
  /// In en, this message translates to:
  /// **'No avatar yet'**
  String get noAvatar;

  /// No description provided for @avatarProfileRequired.
  ///
  /// In en, this message translates to:
  /// **'Link an email address and set a password to change your avatar.'**
  String get avatarProfileRequired;

  /// No description provided for @passwordRequired.
  ///
  /// In en, this message translates to:
  /// **'Password required'**
  String get passwordRequired;

  /// No description provided for @completeYourAccount.
  ///
  /// In en, this message translates to:
  /// **'Complete your account'**
  String get completeYourAccount;

  /// No description provided for @removeAvatar.
  ///
  /// In en, this message translates to:
  /// **'Remove avatar'**
  String get removeAvatar;

  /// No description provided for @notSet.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get notSet;

  /// No description provided for @bindAnEmailFirst.
  ///
  /// In en, this message translates to:
  /// **'Bind an email first'**
  String get bindAnEmailFirst;

  /// No description provided for @linkedPlatforms.
  ///
  /// In en, this message translates to:
  /// **'Linked platforms'**
  String get linkedPlatforms;

  /// No description provided for @tapToRetry.
  ///
  /// In en, this message translates to:
  /// **'Tap to retry'**
  String get tapToRetry;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get loading;

  /// No description provided for @googleAccount.
  ///
  /// In en, this message translates to:
  /// **'Google account'**
  String get googleAccount;

  String get githubAccount;

  String get microsoftAccount;

  String get appleAccount;

  String get appleSignIn;

  /// No description provided for @qqAccount.
  ///
  /// In en, this message translates to:
  /// **'QQ account'**
  String get qqAccount;

  /// No description provided for @wechatAccount.
  ///
  /// In en, this message translates to:
  /// **'WeChat account'**
  String get wechatAccount;

  /// No description provided for @linked.
  ///
  /// In en, this message translates to:
  /// **'Linked'**
  String get linked;

  /// No description provided for @link.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get link;

  /// No description provided for @newVersionAvailable.
  ///
  /// In en, this message translates to:
  /// **'New version {version} available'**
  String newVersionAvailable(Object version);

  /// No description provided for @linkedProviderAccount.
  ///
  /// In en, this message translates to:
  /// **'Linked your {provider} account. You can now sign in with {provider}.'**
  String linkedProviderAccount(Object provider);

  /// No description provided for @unlinkedProviderAccount.
  ///
  /// In en, this message translates to:
  /// **'Unlinked your {provider} account'**
  String unlinkedProviderAccount(Object provider);

  /// No description provided for @currentEmailValue.
  ///
  /// In en, this message translates to:
  /// **'Current email: {email}'**
  String currentEmailValue(Object email);

  /// No description provided for @linkProviderAccount.
  ///
  /// In en, this message translates to:
  /// **'Link {provider} account'**
  String linkProviderAccount(Object provider);

  /// No description provided for @completeProviderLinkInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Complete the {provider} account authorization in the browser you opened'**
  String completeProviderLinkInBrowser(Object provider);

  /// No description provided for @confirmUnlinkProvider.
  ///
  /// In en, this message translates to:
  /// **'Unlink your {provider} account? You won\'t be able to sign in to this account with {provider} afterwards.'**
  String confirmUnlinkProvider(Object provider);

  /// No description provided for @lastUsedSuffix.
  ///
  /// In en, this message translates to:
  /// **' | Last used {time}'**
  String lastUsedSuffix(Object time);

  /// No description provided for @currentRecoveryEmailValue.
  ///
  /// In en, this message translates to:
  /// **'Current recovery email: {email}'**
  String currentRecoveryEmailValue(Object email);

  /// No description provided for @serverAddressHint.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to use the official server ({url}). Enter an HTTPS URL or domain.'**
  String serverAddressHint(Object url);

  /// No description provided for @auto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get auto;

  /// No description provided for @audioTransfer2.
  ///
  /// In en, this message translates to:
  /// **'Audio & transfer'**
  String get audioTransfer2;

  /// No description provided for @durationHoursMinutes.
  ///
  /// In en, this message translates to:
  /// **'{hours} h {minutes} min'**
  String durationHoursMinutes(Object hours, Object minutes);

  /// No description provided for @durationHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} h'**
  String durationHours(Object hours);

  /// No description provided for @durationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String durationMinutes(Object minutes);

  /// No description provided for @durationSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String durationSeconds(Object seconds);

  /// No description provided for @nameChangeCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Try changing your display name again in {wait}.'**
  String nameChangeCooldownWait(Object wait);

  /// No description provided for @avatarChangeCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Try changing your avatar again in {wait}.'**
  String avatarChangeCooldownWait(Object wait);

  /// No description provided for @emailChangeCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Email can be changed once every 24 hours. Try again in {wait}.'**
  String emailChangeCooldownWait(Object wait);

  /// No description provided for @recoveryEmailCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Recovery email can only be changed once every 24 hours. Try again in {wait}.'**
  String recoveryEmailCooldownWait(Object wait);

  /// No description provided for @passwordResetCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Password can be reset once every 24 hours. Try again in {wait}.'**
  String passwordResetCooldownWait(Object wait);

  /// No description provided for @networkError.
  ///
  /// In en, this message translates to:
  /// **'Network error: {error}'**
  String networkError(Object error);

  /// No description provided for @requestFailedWithStatus.
  ///
  /// In en, this message translates to:
  /// **'Request failed ({status})'**
  String requestFailedWithStatus(Object status);

  /// No description provided for @remotePowerFailedWithStatus.
  ///
  /// In en, this message translates to:
  /// **'Remote power action failed ({status})'**
  String remotePowerFailedWithStatus(Object status);

  /// No description provided for @dailySignUpLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Daily sign-up limit reached'**
  String get dailySignUpLimitReached;

  /// No description provided for @displayNameChangeCooldown.
  ///
  /// In en, this message translates to:
  /// **'Your display name was changed recently. Try again later.'**
  String get displayNameChangeCooldown;

  /// No description provided for @avatarChangeCooldown.
  ///
  /// In en, this message translates to:
  /// **'Your avatar was changed recently. Try again later.'**
  String get avatarChangeCooldown;

  /// No description provided for @emailCanBeChangedOnceEvery24HoursTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Email can be changed once every 24 hours. Try again later.'**
  String get emailCanBeChangedOnceEvery24HoursTryAgainLater;

  /// No description provided for @recoveryEmailCanBeChangedOnlyOnceEvery24Hours.
  ///
  /// In en, this message translates to:
  /// **'Recovery email can be changed only once every 24 hours.'**
  String get recoveryEmailCanBeChangedOnlyOnceEvery24Hours;

  /// No description provided for @passwordCanBeResetOnceEvery24HoursTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Password can be reset once every 24 hours. Try again later.'**
  String get passwordCanBeResetOnceEvery24HoursTryAgainLater;

  /// No description provided for @enterAValidEmailAddress2.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get enterAValidEmailAddress2;

  /// No description provided for @theEmailAddressesDonTMatch.
  ///
  /// In en, this message translates to:
  /// **'The email addresses don\'t match'**
  String get theEmailAddressesDonTMatch;

  /// No description provided for @noRecoveryEmailSet.
  ///
  /// In en, this message translates to:
  /// **'No recovery email set'**
  String get noRecoveryEmailSet;

  /// No description provided for @thisEmailIsAlreadyInUse.
  ///
  /// In en, this message translates to:
  /// **'This email is already in use'**
  String get thisEmailIsAlreadyInUse;

  /// No description provided for @theRecoveryEmailCanTBeTheSameAsThePrimaryEmail.
  ///
  /// In en, this message translates to:
  /// **'The recovery email can\'t be the same as the primary email'**
  String get theRecoveryEmailCanTBeTheSameAsThePrimaryEmail;

  /// No description provided for @tooManyIncorrectEmailAttemptsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many incorrect email attempts. Try again later.'**
  String get tooManyIncorrectEmailAttemptsTryAgainLater;

  /// No description provided for @thePasswordCanTMatchYourUsernameOrEmail.
  ///
  /// In en, this message translates to:
  /// **'The password can\'t match your username or email'**
  String get thePasswordCanTMatchYourUsernameOrEmail;

  /// No description provided for @enterAValidDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid display name'**
  String get enterAValidDisplayName;

  /// No description provided for @theAvatarImageIsInvalidOrTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The avatar image is invalid or too large'**
  String get theAvatarImageIsInvalidOrTooLarge;

  /// No description provided for @incorrectEmailOrPassword.
  ///
  /// In en, this message translates to:
  /// **'Incorrect email or password'**
  String get incorrectEmailOrPassword;

  /// No description provided for @thisEmailIsAlreadyRegistered.
  ///
  /// In en, this message translates to:
  /// **'This email is already registered'**
  String get thisEmailIsAlreadyRegistered;

  /// No description provided for @noAccountFoundForThisEmail.
  ///
  /// In en, this message translates to:
  /// **'No account found for this email'**
  String get noAccountFoundForThisEmail;

  /// No description provided for @theAccountIsLockedUnlockItFirst.
  ///
  /// In en, this message translates to:
  /// **'The account is locked. Unlock it first.'**
  String get theAccountIsLockedUnlockItFirst;

  /// No description provided for @theCodeExpiredRequestANewOne.
  ///
  /// In en, this message translates to:
  /// **'The code expired. Request a new one.'**
  String get theCodeExpiredRequestANewOne;

  /// No description provided for @incorrectCode.
  ///
  /// In en, this message translates to:
  /// **'Incorrect code'**
  String get incorrectCode;

  /// No description provided for @tooManyIncorrectCodesRequestANewOne.
  ///
  /// In en, this message translates to:
  /// **'Too many incorrect codes. Request a new one.'**
  String get tooManyIncorrectCodesRequestANewOne;

  /// No description provided for @codesAreBeingRequestedTooOftenTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Codes are being requested too often. Try again later.'**
  String get codesAreBeingRequestedTooOftenTryAgainLater;

  /// No description provided for @thisServerHasnTConfiguredEmailDeliveryYet.
  ///
  /// In en, this message translates to:
  /// **'This server hasn\'t configured email delivery yet'**
  String get thisServerHasnTConfiguredEmailDeliveryYet;

  /// No description provided for @couldnTSendTheCodeEmailTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send the code email. Try again later.'**
  String get couldnTSendTheCodeEmailTryAgainLater;

  String get mailRejected;

  String get errorCodeReference;

  String get errorCodeReferenceOpen;

  String get errorCodeReferenceUnavailable;

  /// No description provided for @theMailServerTimedOutTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The mail server timed out. Try again later.'**
  String get theMailServerTimedOutTryAgainLater;

  /// No description provided for @tooManyRequestsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many requests. Try again later.'**
  String get tooManyRequestsTryAgainLater;

  /// No description provided for @theServiceIsTemporarilyUnavailableTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The service is temporarily unavailable. Try again later.'**
  String get theServiceIsTemporarilyUnavailableTryAgainLater;

  /// No description provided for @bindAnEmailAndSetASignInPasswordBeforeDoingThis.
  ///
  /// In en, this message translates to:
  /// **'Bind an email and set a sign-in password before doing this'**
  String get bindAnEmailAndSetASignInPasswordBeforeDoingThis;

  /// No description provided for @thisAccountAlreadyHasASignInPassword.
  ///
  /// In en, this message translates to:
  /// **'This account already has a sign-in password'**
  String get thisAccountAlreadyHasASignInPassword;

  /// No description provided for @thisAccountIsAlreadyLinkedToAnotherOsmiumAccount.
  ///
  /// In en, this message translates to:
  /// **'This account is already linked to another Osmium account'**
  String get thisAccountIsAlreadyLinkedToAnotherOsmiumAccount;

  /// No description provided for @thisAccountIsAlreadyLinkedToThatPlatform.
  ///
  /// In en, this message translates to:
  /// **'This account is already linked to that platform'**
  String get thisAccountIsAlreadyLinkedToThatPlatform;

  /// No description provided for @thisSignInMethodIsnTSupported.
  ///
  /// In en, this message translates to:
  /// **'This sign-in method isn\'t supported'**
  String get thisSignInMethodIsnTSupported;

  /// No description provided for @signInAuthorizationTimedOutPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Sign-in authorization timed out. Please try again.'**
  String get signInAuthorizationTimedOutPleaseTryAgain;

  /// No description provided for @thisSignInMethodIsnTAvailableYetTryAgainLaterOrS.
  ///
  /// In en, this message translates to:
  /// **'This sign-in method isn\'t available yet. Try again later or sign in with email.'**
  String get thisSignInMethodIsnTAvailableYetTryAgainLaterOrS;

  /// No description provided for @youVeReachedTheLoginKeyLimit10.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached the login key limit (10)'**
  String get youVeReachedTheLoginKeyLimit10;

  /// No description provided for @thisAppVersionIsNoLongerSupportedUpdateToTheLate.
  ///
  /// In en, this message translates to:
  /// **'This app version is no longer supported. Update to the latest version.'**
  String get thisAppVersionIsNoLongerSupportedUpdateToTheLate;

  /// No description provided for @deviceIdConflictPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Device ID conflict. Please try again.'**
  String get deviceIdConflictPleaseTryAgain;

  /// No description provided for @yourSessionExpiredPleaseSignInAgain.
  ///
  /// In en, this message translates to:
  /// **'Your session expired. Please sign in again.'**
  String get yourSessionExpiredPleaseSignInAgain;

  /// No description provided for @verificationFailed.
  ///
  /// In en, this message translates to:
  /// **'Verification failed'**
  String get verificationFailed;

  /// No description provided for @canTReachTheAccountServiceCheckYourNetworkAndTry.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the account service. Check your network and try again.'**
  String get canTReachTheAccountServiceCheckYourNetworkAndTry;

  /// No description provided for @authorizationWasnTCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Authorization wasn\'t completed. Please try again.'**
  String get authorizationWasnTCompletedPleaseTryAgain;

  /// No description provided for @notSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Not signed in'**
  String get notSignedIn;

  /// No description provided for @couldnTLoadLinkedPlatformAccounts.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load linked platform accounts'**
  String get couldnTLoadLinkedPlatformAccounts;

  /// No description provided for @couldnTUnlinkPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t unlink. Please try again.'**
  String get couldnTUnlinkPleaseTryAgain;

  /// No description provided for @yourSignInCredentialsExpired.
  ///
  /// In en, this message translates to:
  /// **'Your sign-in credentials expired'**
  String get yourSignInCredentialsExpired;

  /// No description provided for @theQrCodeExpiredRefreshItOnThePcAndScanAgain.
  ///
  /// In en, this message translates to:
  /// **'The QR code expired. Refresh it on the PC and scan again.'**
  String get theQrCodeExpiredRefreshItOnThePcAndScanAgain;

  /// No description provided for @theSignInQrCodeDoesnTExistOrHasExpired.
  ///
  /// In en, this message translates to:
  /// **'The sign-in QR code doesn\'t exist or has expired'**
  String get theSignInQrCodeDoesnTExistOrHasExpired;

  /// No description provided for @qrCodeSignatureCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'QR code signature check failed'**
  String get qrCodeSignatureCheckFailed;

  /// No description provided for @theQrCodeChangedPleaseScanAgain.
  ///
  /// In en, this message translates to:
  /// **'The QR code changed. Please scan again.'**
  String get theQrCodeChangedPleaseScanAgain;

  /// No description provided for @checkTheSignInDetailsBeforeConfirming.
  ///
  /// In en, this message translates to:
  /// **'Check the sign-in details before confirming'**
  String get checkTheSignInDetailsBeforeConfirming;

  /// No description provided for @thisSignInRequestWasCancelled.
  ///
  /// In en, this message translates to:
  /// **'This sign-in request was cancelled'**
  String get thisSignInRequestWasCancelled;

  /// No description provided for @theAccountIsLockedSoQrSignInCanTBeAuthorized.
  ///
  /// In en, this message translates to:
  /// **'The account is locked, so QR sign-in can\'t be authorized'**
  String get theAccountIsLockedSoQrSignInCanTBeAuthorized;

  /// No description provided for @tooManyAttemptsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again later.'**
  String get tooManyAttemptsTryAgainLater;

  /// No description provided for @signInToYourOsmiumAccountFirst.
  ///
  /// In en, this message translates to:
  /// **'Sign in to your Osmium account first'**
  String get signInToYourOsmiumAccountFirst;

  /// No description provided for @theVerificationAddressHasAnUnexpectedDomainReque.
  ///
  /// In en, this message translates to:
  /// **'The verification address has an unexpected domain. Request denied.'**
  String get theVerificationAddressHasAnUnexpectedDomainReque;

  /// No description provided for @couldnTLoadTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the account'**
  String get couldnTLoadTheAccount;

  /// No description provided for @couldnTUpdateTheProfile.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the profile'**
  String get couldnTUpdateTheProfile;

  /// No description provided for @couldnTFindTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t find the account'**
  String get couldnTFindTheAccount;

  /// No description provided for @couldnTUpdateTheEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the email'**
  String get couldnTUpdateTheEmail;

  /// No description provided for @couldnTUpdateTheRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the recovery email'**
  String get couldnTUpdateTheRecoveryEmail;

  /// No description provided for @couldnTRemoveTheRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the recovery email'**
  String get couldnTRemoveTheRecoveryEmail;

  /// No description provided for @couldnTLoadTheDeviceList.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the device list'**
  String get couldnTLoadTheDeviceList;

  /// No description provided for @couldnTLoadQuickLaunchApps.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load Quick Launch apps'**
  String get couldnTLoadQuickLaunchApps;

  /// No description provided for @remotePowerIsOffOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Remote power is off on the target PC'**
  String get remotePowerIsOffOnTheTargetPc;

  /// No description provided for @theTargetDeviceDoesnTSupportRemotePowerYetOrItsM.
  ///
  /// In en, this message translates to:
  /// **'The target device doesn\'t support remote power yet, or its MAC address is unknown'**
  String get theTargetDeviceDoesnTSupportRemotePowerYetOrItsM;

  /// No description provided for @tooManyPowerActionsWaitAFewSecondsAndTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Too many power actions. Wait a few seconds and try again.'**
  String get tooManyPowerActionsWaitAFewSecondsAndTryAgain;

  /// No description provided for @theTargetPcIsOfflineSoItCanTBeShutDownOrRestarte.
  ///
  /// In en, this message translates to:
  /// **'The target PC is offline, so it can\'t be shut down or restarted'**
  String get theTargetPcIsOfflineSoItCanTBeShutDownOrRestarte;

  /// No description provided for @remotePowerCanTBeAppliedToThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Remote power can\'t be applied to this device'**
  String get remotePowerCanTBeAppliedToThisDevice;

  /// No description provided for @theAccountIsLockedSoRemotePowerIsnTAvailable.
  ///
  /// In en, this message translates to:
  /// **'The account is locked, so remote power isn\'t available'**
  String get theAccountIsLockedSoRemotePowerIsnTAvailable;

  /// No description provided for @toProtectYourDevicesBindAnEmailAndSetASignInPass2.
  ///
  /// In en, this message translates to:
  /// **'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after.'**
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass2;

  /// No description provided for @onlyDevicesSignedInToTheSameAccountCanControlThe.
  ///
  /// In en, this message translates to:
  /// **'Only devices signed in to the same account can control the target PC'**
  String get onlyDevicesSignedInToTheSameAccountCanControlThe;

  /// No description provided for @yourSessionIsInvalidOrYouCanTControlThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Your session is invalid or you can\'t control this device'**
  String get yourSessionIsInvalidOrYouCanTControlThisDevice;

  /// No description provided for @signInToTheSameAccountBeforeUsingRemotePower.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account before using remote power'**
  String get signInToTheSameAccountBeforeUsingRemotePower;

  /// No description provided for @missingSignInCredentialsPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Missing sign-in credentials. Please try again.'**
  String get missingSignInCredentialsPleaseTryAgain;

  /// No description provided for @onlySignedInAccountsInGoodStandingCanStartARemot.
  ///
  /// In en, this message translates to:
  /// **'Only signed-in accounts in good standing can start a remote session; the host doesn\'t need to sign in'**
  String get onlySignedInAccountsInGoodStandingCanStartARemot;

  /// No description provided for @youVeReachedTheDailyRemoteSessionSecurityThresho.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached the daily remote-session security threshold. Complete the human verification first.'**
  String get youVeReachedTheDailyRemoteSessionSecurityThresho;

  /// No description provided for @thisAccountIsLockedUnlockItFirst.
  ///
  /// In en, this message translates to:
  /// **'This account is locked. Unlock it first.'**
  String get thisAccountIsLockedUnlockItFirst;

  /// No description provided for @theHostAccountBlockedYouSoYouCanTStartARemoteSes.
  ///
  /// In en, this message translates to:
  /// **'The host account blocked you, so you can\'t start a remote session'**
  String get theHostAccountBlockedYouSoYouCanTStartARemoteSes;

  /// No description provided for @theTargetDeviceIsOffline.
  ///
  /// In en, this message translates to:
  /// **'The target device is offline'**
  String get theTargetDeviceIsOffline;

  /// No description provided for @remoteControlIsDisabledOnTheTargetDevice.
  ///
  /// In en, this message translates to:
  /// **'Remote control is disabled on the target device'**
  String get remoteControlIsDisabledOnTheTargetDevice;

  /// No description provided for @incompatibleRemoteVersions.
  ///
  /// In en, this message translates to:
  /// **'The two devices use incompatible Osmium versions. Update Osmium on both devices and try again.'**
  String get incompatibleRemoteVersions;

  /// No description provided for @youCanTConnectToThisDeviceItself.
  ///
  /// In en, this message translates to:
  /// **'You can\'t connect to this device itself'**
  String get youCanTConnectToThisDeviceItself;

  /// No description provided for @encryptionSettingsDonTMatchTheHostAndTheControll.
  ///
  /// In en, this message translates to:
  /// **'Encryption settings don\'t match: the host and the controller must both enable or disable it'**
  String get encryptionSettingsDonTMatchTheHostAndTheControll;

  /// No description provided for @incorrectAccessCodeTheHostDeclinedTheConnection.
  ///
  /// In en, this message translates to:
  /// **'Incorrect access code; the host declined the connection'**
  String get incorrectAccessCodeTheHostDeclinedTheConnection;

  /// No description provided for @anotherDeviceIsAlreadyControllingTheTarget.
  ///
  /// In en, this message translates to:
  /// **'Another device is already controlling the target'**
  String get anotherDeviceIsAlreadyControllingTheTarget;

  /// No description provided for @theOtherSideDeclinedThisConnection.
  ///
  /// In en, this message translates to:
  /// **'The other side declined this connection'**
  String get theOtherSideDeclinedThisConnection;

  /// No description provided for @thePcDoesnTHaveTheVirtualExtendedDisplayDriverYe.
  ///
  /// In en, this message translates to:
  /// **'The PC doesn\'t have the virtual extended display driver yet. Install it and try again.'**
  String get thePcDoesnTHaveTheVirtualExtendedDisplayDriverYe;

  /// No description provided for @thePcCouldnTCreateTheVirtualExtendedDisplayPleas.
  ///
  /// In en, this message translates to:
  /// **'The PC couldn\'t create the virtual extended display. Please try again.'**
  String get thePcCouldnTCreateTheVirtualExtendedDisplayPleas;

  /// No description provided for @wirelessExtendedDisplayOnlyWorksBetweenDevicesOn.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display only works between devices on the same account'**
  String get wirelessExtendedDisplayOnlyWorksBetweenDevicesOn;

  /// No description provided for @theTargetDeviceDoesnTSupportWirelessExtendedDisp.
  ///
  /// In en, this message translates to:
  /// **'The target device doesn\'t support wireless extended display (Windows PCs only)'**
  String get theTargetDeviceDoesnTSupportWirelessExtendedDisp;

  /// No description provided for @thePcCouldnTStartExtendedScreenStreaming.
  ///
  /// In en, this message translates to:
  /// **'The PC couldn\'t start extended-screen streaming'**
  String get thePcCouldnTStartExtendedScreenStreaming;

  /// No description provided for @theHostDeclinedTheConnection.
  ///
  /// In en, this message translates to:
  /// **'The host declined the connection'**
  String get theHostDeclinedTheConnection;

  /// No description provided for @failedToLoadTheNativeEngineLibraryOnlyAndroidDev.
  ///
  /// In en, this message translates to:
  /// **'Failed to load the native engine library; only Android devices are supported'**
  String get failedToLoadTheNativeEngineLibraryOnlyAndroidDev;

  /// No description provided for @notConnectedToSignalingCheckYourNetworkAndTryAga.
  ///
  /// In en, this message translates to:
  /// **'Not connected to signaling. Check your network and try again.'**
  String get notConnectedToSignalingCheckYourNetworkAndTryAga;

  /// No description provided for @contactingTheHost.
  ///
  /// In en, this message translates to:
  /// **'Contacting the host'**
  String get contactingTheHost;

  /// No description provided for @keyGenerationFailed.
  ///
  /// In en, this message translates to:
  /// **'Key generation failed'**
  String get keyGenerationFailed;

  /// No description provided for @signalingDisconnectedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Signaling disconnected. Please try again.'**
  String get signalingDisconnectedPleaseTryAgain;

  /// No description provided for @connectionTimedOutMakeSureTheTargetDeviceIsOnlin.
  ///
  /// In en, this message translates to:
  /// **'Connection timed out. Make sure the target device is online.'**
  String get connectionTimedOutMakeSureTheTargetDeviceIsOnlin;

  /// No description provided for @encryptionMismatchTheHostAndControllerMustBothEn.
  ///
  /// In en, this message translates to:
  /// **'Encryption mismatch: the host and controller must both enable or disable encryption'**
  String get encryptionMismatchTheHostAndControllerMustBothEn;

  /// No description provided for @verifyingTheSecurityKey.
  ///
  /// In en, this message translates to:
  /// **'Verifying the security key'**
  String get verifyingTheSecurityKey;

  /// No description provided for @invalidAccessCode.
  ///
  /// In en, this message translates to:
  /// **'Invalid access code'**
  String get invalidAccessCode;

  /// No description provided for @keyNegotiationFailed.
  ///
  /// In en, this message translates to:
  /// **'Key negotiation failed'**
  String get keyNegotiationFailed;

  /// No description provided for @probingForADirectConnection.
  ///
  /// In en, this message translates to:
  /// **'Probing for a direct connection'**
  String get probingForADirectConnection;

  /// No description provided for @failedToInitializeTheTransport.
  ///
  /// In en, this message translates to:
  /// **'Failed to initialize the transport'**
  String get failedToInitializeTheTransport;

  /// No description provided for @establishingADirectConnection.
  ///
  /// In en, this message translates to:
  /// **'Establishing a direct connection'**
  String get establishingADirectConnection;

  /// No description provided for @connectingToTheCloudRelay.
  ///
  /// In en, this message translates to:
  /// **'Connecting to the cloud relay'**
  String get connectingToTheCloudRelay;

  /// No description provided for @cloudRelayConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Cloud relay connection failed'**
  String get cloudRelayConnectionFailed;

  /// No description provided for @bothDirectAndRelayConnectionsFailed.
  ///
  /// In en, this message translates to:
  /// **'Both direct and relay connections failed'**
  String get bothDirectAndRelayConnectionsFailed;

  /// No description provided for @startingHardwareLowLatencyDecoding.
  ///
  /// In en, this message translates to:
  /// **'Starting hardware low-latency decoding'**
  String get startingHardwareLowLatencyDecoding;

  /// No description provided for @streamAuthenticationFailed.
  ///
  /// In en, this message translates to:
  /// **'Stream authentication failed'**
  String get streamAuthenticationFailed;

  /// No description provided for @failedToInitializeTheVideoCanvas.
  ///
  /// In en, this message translates to:
  /// **'Failed to initialize the video canvas'**
  String get failedToInitializeTheVideoCanvas;

  /// No description provided for @failedToStartTheDecoder.
  ///
  /// In en, this message translates to:
  /// **'Failed to start the decoder'**
  String get failedToStartTheDecoder;

  /// No description provided for @wirelessExtendedDisplayConnected.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display connected'**
  String get wirelessExtendedDisplayConnected;

  /// No description provided for @connected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connected;

  /// No description provided for @refreshingSignInState.
  ///
  /// In en, this message translates to:
  /// **'Refreshing sign-in state'**
  String get refreshingSignInState;

  /// No description provided for @securityCheckCancelled.
  ///
  /// In en, this message translates to:
  /// **'Security check cancelled'**
  String get securityCheckCancelled;

  /// No description provided for @theHostCouldnTToggleMutePleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t toggle mute. Please try again.'**
  String get theHostCouldnTToggleMutePleaseTryAgain;

  /// No description provided for @theHostCouldnTAttachTheVirtualAudioDevicePleaseT.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t attach the virtual audio device. Please try again.'**
  String get theHostCouldnTAttachTheVirtualAudioDevicePleaseT;

  /// No description provided for @theHostSVirtualAudioDriverIsnTReadySoItCanTBeEna.
  ///
  /// In en, this message translates to:
  /// **'The host\'s virtual audio driver isn\'t ready, so it can\'t be enabled'**
  String get theHostSVirtualAudioDriverIsnTReadySoItCanTBeEna;

  /// No description provided for @theHostEndedTheSession.
  ///
  /// In en, this message translates to:
  /// **'The host ended the session'**
  String get theHostEndedTheSession;

  /// No description provided for @theHostCouldnTStartScreenCapture.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t start screen capture'**
  String get theHostCouldnTStartScreenCapture;

  /// No description provided for @hardwareEncodingIsnTAvailableOnTheHostSwitchToAu.
  ///
  /// In en, this message translates to:
  /// **'Hardware encoding isn\'t available on the host. Switch to auto or check the GPU driver.'**
  String get hardwareEncodingIsnTAvailableOnTheHostSwitchToAu;

  /// No description provided for @theHostDoesnTSupportThisEncodingConfiguration.
  ///
  /// In en, this message translates to:
  /// **'The host doesn\'t support this encoding configuration'**
  String get theHostDoesnTSupportThisEncodingConfiguration;

  /// No description provided for @theHostSVideoEncoderFailedToStart.
  ///
  /// In en, this message translates to:
  /// **'The host\'s video encoder failed to start'**
  String get theHostSVideoEncoderFailedToStart;

  /// No description provided for @grantMicrophoneAccess.
  ///
  /// In en, this message translates to:
  /// **'Grant microphone access'**
  String get grantMicrophoneAccess;

  /// No description provided for @canTStartTheMicrophone.
  ///
  /// In en, this message translates to:
  /// **'Can\'t start the microphone'**
  String get canTStartTheMicrophone;

  /// No description provided for @connectAnExternalMouseThatSupportsCapture.
  ///
  /// In en, this message translates to:
  /// **'Connect an external mouse that supports capture'**
  String get connectAnExternalMouseThatSupportsCapture;

  /// No description provided for @clipboardIsEmpty.
  ///
  /// In en, this message translates to:
  /// **'Clipboard is empty'**
  String get clipboardIsEmpty;

  /// No description provided for @theRemoteSessionEnded.
  ///
  /// In en, this message translates to:
  /// **'The remote session ended.'**
  String get theRemoteSessionEnded;

  /// No description provided for @thatFolderDoesnTExistOnTheTargetPcCheckThePath.
  ///
  /// In en, this message translates to:
  /// **'That folder doesn\'t exist on the target PC. Check the path.'**
  String get thatFolderDoesnTExistOnTheTargetPcCheckThePath;

  /// No description provided for @noRunnableExecutableFoundInTheTargetFolder.
  ///
  /// In en, this message translates to:
  /// **'No runnable executable found in the target folder'**
  String get noRunnableExecutableFoundInTheTargetFolder;

  /// No description provided for @theAppExitedBeforeAWindowAppeared.
  ///
  /// In en, this message translates to:
  /// **'The app exited before a window appeared'**
  String get theAppExitedBeforeAWindowAppeared;

  /// No description provided for @timedOutWaitingForTheAppWindowCheckTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Timed out waiting for the app window. Check the target PC.'**
  String get timedOutWaitingForTheAppWindowCheckTheTargetPc;

  /// No description provided for @theTargetPcIsInAnotherRemoteSessionTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The target PC is in another remote session. Try again later.'**
  String get theTargetPcIsInAnotherRemoteSessionTryAgainLater;

  /// No description provided for @noPermissionToAccessThatFolderOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'No permission to access that folder on the target PC'**
  String get noPermissionToAccessThatFolderOnTheTargetPc;

  /// No description provided for @theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau.
  ///
  /// In en, this message translates to:
  /// **'The target PC is offline, so the app can\'t be verified and launched'**
  String get theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau;

  /// No description provided for @theTargetDeviceIsnTOnTheSignedInAccount.
  ///
  /// In en, this message translates to:
  /// **'The target device isn\'t on the signed-in account'**
  String get theTargetDeviceIsnTOnTheSignedInAccount;

  /// No description provided for @quickLaunchIsDisabledOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Quick Launch is disabled on the target PC'**
  String get quickLaunchIsDisabledOnTheTargetPc;

  /// No description provided for @remoteControlIsnTAllowedOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Remote control isn\'t allowed on the target PC'**
  String get remoteControlIsnTAllowedOnTheTargetPc;

  /// No description provided for @youCanTStartARemoteSessionOnThisDevice.
  ///
  /// In en, this message translates to:
  /// **'You can\'t start a remote session on this device'**
  String get youCanTStartARemoteSessionOnThisDevice;

  /// No description provided for @signInToTheSameAccountBeforeUsingQuickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account before using Quick Launch'**
  String get signInToTheSameAccountBeforeUsingQuickLaunch;

  /// No description provided for @launchFailedCheckYourNetworkAndTheTargetPcThenTr.
  ///
  /// In en, this message translates to:
  /// **'Launch failed. Check your network and the target PC, then try again.'**
  String get launchFailedCheckYourNetworkAndTheTargetPcThenTr;

  /// No description provided for @notConnectedToSignalingYetTryAgainShortly.
  ///
  /// In en, this message translates to:
  /// **'Not connected to signaling yet. Try again shortly.'**
  String get notConnectedToSignalingYetTryAgainShortly;

  /// No description provided for @checksPassedLaunchingTheAppAndWaitingForItsWindo.
  ///
  /// In en, this message translates to:
  /// **'Checks passed. Launching the app and waiting for its window…'**
  String get checksPassedLaunchingTheAppAndWaitingForItsWindo;

  /// No description provided for @signalingIsnTAvailableTryAgainShortly.
  ///
  /// In en, this message translates to:
  /// **'Signaling isn\'t available. Try again shortly.'**
  String get signalingIsnTAvailableTryAgainShortly;

  /// No description provided for @theAppWindowIsReadyStartingRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'The app window is ready. Starting remote control…'**
  String get theAppWindowIsReadyStartingRemoteControl;

  /// No description provided for @remotePowerWorksOnlyOnComputersOnTheSameAccount.
  ///
  /// In en, this message translates to:
  /// **'Remote power works only on computers on the same account'**
  String get remotePowerWorksOnlyOnComputersOnTheSameAccount;

  /// No description provided for @remotePowerActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Remote power action failed'**
  String get remotePowerActionFailed;

  /// No description provided for @tooManyAttemptsWait.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again in {seconds} seconds.'**
  String tooManyAttemptsWait(Object seconds);

  /// No description provided for @directRetry.
  ///
  /// In en, this message translates to:
  /// **'Retrying the direct connection ({attempt}/{max})…'**
  String directRetry(Object attempt, Object max);

  /// No description provided for @relayQueue.
  ///
  /// In en, this message translates to:
  /// **'The relay is busy. You are #{position} in a queue of {total}.'**
  String relayQueue(Object position, Object total);

  /// No description provided for @connectionError.
  ///
  /// In en, this message translates to:
  /// **'Connection error: {error}'**
  String connectionError(Object error);

  /// No description provided for @savedFilesToOsmiumFolder.
  ///
  /// In en, this message translates to:
  /// **'Saved {count} files to OsmiumReceived in Files'**
  String savedFilesToOsmiumFolder(Object count);

  /// No description provided for @receivedFiles.
  ///
  /// In en, this message translates to:
  /// **'Received {count} files'**
  String receivedFiles(Object count);

  /// No description provided for @codecHardwareUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The host can\'t start {codec} hardware encoding. Switch codec or use auto.'**
  String codecHardwareUnavailable(Object codec);

  /// No description provided for @codecModeUnsupported.
  ///
  /// In en, this message translates to:
  /// **'The host doesn\'t support {codec} mode'**
  String codecModeUnsupported(Object codec);

  /// No description provided for @codecInitFailed.
  ///
  /// In en, this message translates to:
  /// **'The host\'s {codec} encoder failed to start'**
  String codecInitFailed(Object codec);

  /// No description provided for @switchingDisplay.
  ///
  /// In en, this message translates to:
  /// **'Switching to display {index}'**
  String switchingDisplay(Object index);

  /// No description provided for @connectionDeclinedWithCode.
  ///
  /// In en, this message translates to:
  /// **'Connection declined - {code}'**
  String connectionDeclinedWithCode(Object code);

  /// No description provided for @deviceAlreadyOnline.
  ///
  /// In en, this message translates to:
  /// **'{name} is already online; no wake needed.'**
  String deviceAlreadyOnline(Object name);

  /// No description provided for @wakeRelayed.
  ///
  /// In en, this message translates to:
  /// **'Sent a wake signal to {name} (over the local network and with help from {count} online device(s)). Please wait 15-60 seconds.'**
  String wakeRelayed(Object count, Object name);

  /// No description provided for @wakeLocal.
  ///
  /// In en, this message translates to:
  /// **'Sent a wake signal to {name} over the local network. If it isn\'t on the same Wi-Fi/LAN, an online PC on that network must help wake it.'**
  String wakeLocal(Object name);

  /// No description provided for @restartSent.
  ///
  /// In en, this message translates to:
  /// **'Sent a restart command to {name}; the target PC will restart in about {seconds} seconds.'**
  String restartSent(Object name, Object seconds);

  /// No description provided for @shutdownSent.
  ///
  /// In en, this message translates to:
  /// **'Sent a shutdown command to {name}; the target PC will shut down in about {seconds} seconds.'**
  String shutdownSent(Object name, Object seconds);

  /// No description provided for @enterAValidAddressAndPort.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid address and port.'**
  String get enterAValidAddressAndPort;

  /// No description provided for @thisRuleIsAlreadyInUse.
  ///
  /// In en, this message translates to:
  /// **'This rule is already in use.'**
  String get thisRuleIsAlreadyInUse;

  /// No description provided for @theRemoteSideDoesnTSupportPortMappingOrTheTransp.
  ///
  /// In en, this message translates to:
  /// **'The remote side doesn\'t support port mapping, or the transport channel is unavailable.'**
  String get theRemoteSideDoesnTSupportPortMappingOrTheTransp;

  /// No description provided for @theHostRejectedThisMapping.
  ///
  /// In en, this message translates to:
  /// **'The host rejected this mapping.'**
  String get theHostRejectedThisMapping;

  /// No description provided for @theHostCanTEnableThisMappingRightNow.
  ///
  /// In en, this message translates to:
  /// **'The host can\'t enable this mapping right now.'**
  String get theHostCanTEnableThisMappingRightNow;

  /// No description provided for @theLocalPortIsInUseOrCanTBeBound.
  ///
  /// In en, this message translates to:
  /// **'The local port is in use or can\'t be bound.'**
  String get theLocalPortIsInUseOrCanTBeBound;

  /// No description provided for @timedOutWaitingForTheHostToConfirm.
  ///
  /// In en, this message translates to:
  /// **'Timed out waiting for the host to confirm.'**
  String get timedOutWaitingForTheHostToConfirm;

  /// No description provided for @chat.
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get chat;

  /// No description provided for @radial.
  ///
  /// In en, this message translates to:
  /// **'Radial'**
  String get radial;

  /// No description provided for @mic.
  ///
  /// In en, this message translates to:
  /// **'Mic'**
  String get mic;

  /// No description provided for @menu.
  ///
  /// In en, this message translates to:
  /// **'Menu'**
  String get menu;

  /// No description provided for @thirdPerson.
  ///
  /// In en, this message translates to:
  /// **'Third person'**
  String get thirdPerson;

  /// No description provided for @crouch.
  ///
  /// In en, this message translates to:
  /// **'Crouch'**
  String get crouch;

  /// No description provided for @prone.
  ///
  /// In en, this message translates to:
  /// **'Prone'**
  String get prone;

  /// No description provided for @jump.
  ///
  /// In en, this message translates to:
  /// **'Jump'**
  String get jump;

  /// No description provided for @engineIsnTReady.
  ///
  /// In en, this message translates to:
  /// **'Engine isn\'t ready'**
  String get engineIsnTReady;

  /// No description provided for @theHostRefusedTheTransfer.
  ///
  /// In en, this message translates to:
  /// **'The host refused the transfer'**
  String get theHostRefusedTheTransfer;

  /// No description provided for @transferTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Transfer timed out'**
  String get transferTimedOut;

  /// No description provided for @fileTooLarge.
  ///
  /// In en, this message translates to:
  /// **'File is too large (max {maxMb} MB)'**
  String fileTooLarge(int maxMb);

  /// No description provided for @couldnTReadSelectedFile.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the selected file'**
  String get couldnTReadSelectedFile;

  /// No description provided for @hostDisabledFileTransfer.
  ///
  /// In en, this message translates to:
  /// **'File transfer is disabled on the host'**
  String get hostDisabledFileTransfer;

  /// No description provided for @receiverFailedToSaveFile.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t save the file'**
  String get receiverFailedToSaveFile;

  /// No description provided for @grantStorageAccess.
  ///
  /// In en, this message translates to:
  /// **'Please grant file access permission'**
  String get grantStorageAccess;

  /// No description provided for @sessionEnded.
  ///
  /// In en, this message translates to:
  /// **'Session ended'**
  String get sessionEnded;

  /// No description provided for @portMappingSummary.
  ///
  /// In en, this message translates to:
  /// **'Local :{localPort} → {targetAddress}:{targetPort}'**
  String portMappingSummary(
    int localPort,
    String targetAddress,
    int targetPort,
  );

  /// No description provided for @touchLayoutLimit.
  ///
  /// In en, this message translates to:
  /// **'You can save up to {limit} layouts.'**
  String touchLayoutLimit(int limit);

  /// No description provided for @touchLayoutTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Each layout must fit within 16 KB.'**
  String get touchLayoutTooLarge;

  /// No description provided for @touchLayoutButtonLimit.
  ///
  /// In en, this message translates to:
  /// **'Each layout can have up to 100 controls.'**
  String get touchLayoutButtonLimit;

  /// No description provided for @touchLayoutsOffline.
  ///
  /// In en, this message translates to:
  /// **'Cloud layouts are unavailable. Saved layouts on this device can still be used.'**
  String get touchLayoutsOffline;

  /// No description provided for @touchLayoutsConflict.
  ///
  /// In en, this message translates to:
  /// **'Layouts were refreshed. Apply your changes again.'**
  String get touchLayoutsConflict;

  /// No description provided for @touchLayoutsSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save the layout. Try again.'**
  String get touchLayoutsSaveFailed;

  /// No description provided for @touchLayoutsSync.
  ///
  /// In en, this message translates to:
  /// **'Refresh cloud layouts'**
  String get touchLayoutsSync;

  /// No description provided for @touchLayoutsOnDevice.
  ///
  /// In en, this message translates to:
  /// **'Import layouts from this device'**
  String get touchLayoutsOnDevice;

  /// No description provided for @touchLayoutsMy.
  ///
  /// In en, this message translates to:
  /// **'My layouts'**
  String get touchLayoutsMy;

  /// No description provided for @touchLayoutsBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built-in layouts'**
  String get touchLayoutsBuiltIn;

  /// No description provided for @touchLayoutsSearch.
  ///
  /// In en, this message translates to:
  /// **'Search layouts'**
  String get touchLayoutsSearch;

  /// No description provided for @touchLayoutsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} / {limit} layouts'**
  String touchLayoutsCount(int count, int limit);

  /// No description provided for @touchLayoutsNone.
  ///
  /// In en, this message translates to:
  /// **'No matching layouts'**
  String get touchLayoutsNone;

  /// No description provided for @touchLayoutToggle.
  ///
  /// In en, this message translates to:
  /// **'Tap to toggle'**
  String get touchLayoutToggle;

  /// No description provided for @touchLayoutAimDrag.
  ///
  /// In en, this message translates to:
  /// **'Aim while holding'**
  String get touchLayoutAimDrag;

  /// No description provided for @touchButtonName.
  ///
  /// In en, this message translates to:
  /// **'Button name'**
  String get touchButtonName;

  /// No description provided for @touchButtonReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get touchButtonReset;

  /// No description provided for @touchRenamePreset.
  ///
  /// In en, this message translates to:
  /// **'Rename layout'**
  String get touchRenamePreset;

  /// No description provided for @touchButtonTextRejected.
  ///
  /// In en, this message translates to:
  /// **'Button text failed review. Edit the text and try again.'**
  String get touchButtonTextRejected;

  /// No description provided for @touchLayoutConfirmDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete this layout?'**
  String get touchLayoutConfirmDelete;

  /// No description provided for @touchLayoutSaved.
  ///
  /// In en, this message translates to:
  /// **'Layout saved.'**
  String get touchLayoutSaved;

  /// No description provided for @touchLayoutDeleted.
  ///
  /// In en, this message translates to:
  /// **'Layout deleted.'**
  String get touchLayoutDeleted;

  /// No description provided for @touchEditorBlank.
  ///
  /// In en, this message translates to:
  /// **'New blank layout'**
  String get touchEditorBlank;

  /// No description provided for @touchEditorCopyAndEdit.
  ///
  /// In en, this message translates to:
  /// **'Make a copy and edit'**
  String get touchEditorCopyAndEdit;

  /// No description provided for @touchEditorDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard unsaved edits?'**
  String get touchEditorDiscard;

  /// No description provided for @touchEditorDiscardAction.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get touchEditorDiscardAction;

  /// No description provided for @touchEditorNameLength.
  ///
  /// In en, this message translates to:
  /// **'Enter a name with 1 to {max} characters.'**
  String touchEditorNameLength(int max);

  /// No description provided for @touchToolbarMove.
  ///
  /// In en, this message translates to:
  /// **'Drag toolbar'**
  String get touchToolbarMove;

  /// No description provided for @touchToolbarExpand.
  ///
  /// In en, this message translates to:
  /// **'Expand toolbar'**
  String get touchToolbarExpand;

  /// No description provided for @touchToolbarCollapse.
  ///
  /// In en, this message translates to:
  /// **'Collapse toolbar'**
  String get touchToolbarCollapse;

  /// No description provided for @layoutExchangeTitle.
  ///
  /// In en, this message translates to:
  /// **'Key layouts'**
  String get layoutExchangeTitle;

  /// No description provided for @layoutExchangeDetails.
  ///
  /// In en, this message translates to:
  /// **'Template details'**
  String get layoutExchangeDetails;

  /// No description provided for @layoutExchangePublisher.
  ///
  /// In en, this message translates to:
  /// **'Publisher'**
  String get layoutExchangePublisher;

  /// No description provided for @layoutExchangeComponents.
  ///
  /// In en, this message translates to:
  /// **'Template components'**
  String get layoutExchangeComponents;

  /// No description provided for @layoutExchangeLike.
  ///
  /// In en, this message translates to:
  /// **'Like'**
  String get layoutExchangeLike;

  /// No description provided for @layoutExchangeUnlike.
  ///
  /// In en, this message translates to:
  /// **'Unlike'**
  String get layoutExchangeUnlike;

  /// No description provided for @layoutExchangeFavorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get layoutExchangeFavorite;

  /// No description provided for @layoutExchangeUnfavorite.
  ///
  /// In en, this message translates to:
  /// **'Remove favorite'**
  String get layoutExchangeUnfavorite;

  /// No description provided for @layoutExchangeFavoritesOnly.
  ///
  /// In en, this message translates to:
  /// **'Favorites only'**
  String get layoutExchangeFavoritesOnly;

  /// No description provided for @layoutExchangeUpdate.
  ///
  /// In en, this message translates to:
  /// **'Update template'**
  String get layoutExchangeUpdate;

  /// No description provided for @layoutExchangeUpdated.
  ///
  /// In en, this message translates to:
  /// **'Template updated.'**
  String get layoutExchangeUpdated;

  /// No description provided for @layoutExchangeUpdateRejected.
  ///
  /// In en, this message translates to:
  /// **'The update did not pass moderation. The previous version was kept.'**
  String get layoutExchangeUpdateRejected;

  /// No description provided for @layoutExchangeTemplateEmpty.
  ///
  /// In en, this message translates to:
  /// **'Add at least one button to the template.'**
  String get layoutExchangeTemplateEmpty;

  /// No description provided for @layoutExchangeInbox.
  ///
  /// In en, this message translates to:
  /// **'Inbox'**
  String get layoutExchangeInbox;

  /// No description provided for @layoutExchangeMarket.
  ///
  /// In en, this message translates to:
  /// **'Marketplace'**
  String get layoutExchangeMarket;

  /// No description provided for @layoutExchangeMine.
  ///
  /// In en, this message translates to:
  /// **'Submissions'**
  String get layoutExchangeMine;

  /// No description provided for @layoutExchangeShare.
  ///
  /// In en, this message translates to:
  /// **'Share layout'**
  String get layoutExchangeShare;

  /// No description provided for @layoutExchangePublish.
  ///
  /// In en, this message translates to:
  /// **'Publish to marketplace'**
  String get layoutExchangePublish;

  /// No description provided for @layoutExchangeRecipient.
  ///
  /// In en, this message translates to:
  /// **'Recipient’s account email'**
  String get layoutExchangeRecipient;

  /// No description provided for @layoutExchangeDescription.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get layoutExchangeDescription;

  /// No description provided for @layoutExchangeDescriptionLimit.
  ///
  /// In en, this message translates to:
  /// **'Enter up to 300 characters.'**
  String get layoutExchangeDescriptionLimit;

  /// No description provided for @layoutExchangeEmailInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address.'**
  String get layoutExchangeEmailInvalid;

  /// No description provided for @layoutExchangeIcon.
  ///
  /// In en, this message translates to:
  /// **'Choose an icon'**
  String get layoutExchangeIcon;

  /// No description provided for @layoutExchangeIconInvalid.
  ///
  /// In en, this message translates to:
  /// **'Select a JPG or PNG image under 8 MB.'**
  String get layoutExchangeIconInvalid;

  /// No description provided for @layoutExchangeRemoveIcon.
  ///
  /// In en, this message translates to:
  /// **'Remove icon'**
  String get layoutExchangeRemoveIcon;

  /// No description provided for @layoutExchangeAccept.
  ///
  /// In en, this message translates to:
  /// **'Accept layout'**
  String get layoutExchangeAccept;

  /// No description provided for @layoutExchangeAcceptPrompt.
  ///
  /// In en, this message translates to:
  /// **'Accept this layout and add it to your account?'**
  String get layoutExchangeAcceptPrompt;

  /// No description provided for @layoutExchangeAdd.
  ///
  /// In en, this message translates to:
  /// **'Add to my layouts'**
  String get layoutExchangeAdd;

  /// No description provided for @layoutExchangeImported.
  ///
  /// In en, this message translates to:
  /// **'Added to your layouts.'**
  String get layoutExchangeImported;

  /// No description provided for @layoutExchangePublished.
  ///
  /// In en, this message translates to:
  /// **'Published'**
  String get layoutExchangePublished;

  /// No description provided for @layoutExchangeRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected in review'**
  String get layoutExchangeRejected;

  /// No description provided for @layoutExchangeDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete listing'**
  String get layoutExchangeDelete;

  /// No description provided for @layoutExchangeDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this public submission?'**
  String get layoutExchangeDeleteConfirm;

  /// No description provided for @layoutExchangeDeleted.
  ///
  /// In en, this message translates to:
  /// **'Listing deleted.'**
  String get layoutExchangeDeleted;

  /// No description provided for @layoutExchangeShareSubmitted.
  ///
  /// In en, this message translates to:
  /// **'Request submitted. Recipients can check the workshop inbox without waiting for email.'**
  String get layoutExchangeShareSubmitted;

  /// No description provided for @layoutExchangeShareLimit.
  ///
  /// In en, this message translates to:
  /// **'Daily sharing limit reached. Try again tomorrow.'**
  String get layoutExchangeShareLimit;

  /// No description provided for @layoutExchangeMarketLimit.
  ///
  /// In en, this message translates to:
  /// **'You have reached the daily limit of five marketplace submissions.'**
  String get layoutExchangeMarketLimit;

  /// No description provided for @layoutExchangeMore.
  ///
  /// In en, this message translates to:
  /// **'Next page'**
  String get layoutExchangeMore;

  /// No description provided for @layoutExchangePrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous page'**
  String get layoutExchangePrevious;

  /// No description provided for @layoutExchangeGame.
  ///
  /// In en, this message translates to:
  /// **'Official game name'**
  String get layoutExchangeGame;

  /// No description provided for @layoutExchangeGameRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the official name of the game.'**
  String get layoutExchangeGameRequired;

  /// No description provided for @layoutExchangeGameFilter.
  ///
  /// In en, this message translates to:
  /// **'Filter by game'**
  String get layoutExchangeGameFilter;

  /// No description provided for @layoutExchangeAllGames.
  ///
  /// In en, this message translates to:
  /// **'All games'**
  String get layoutExchangeAllGames;

  /// No description provided for @layoutExchangeSearch.
  ///
  /// In en, this message translates to:
  /// **'Search by name or ID'**
  String get layoutExchangeSearch;

  /// No description provided for @layoutExchangeIdentifier.
  ///
  /// In en, this message translates to:
  /// **'ID: {id}'**
  String layoutExchangeIdentifier(String id);

  /// No description provided for @layoutExchangeEngagement.
  ///
  /// In en, this message translates to:
  /// **'{uses} users - {shares} accepted shares'**
  String layoutExchangeEngagement(int uses, int shares);

  /// No description provided for @extendedDisplayResolution.
  ///
  /// In en, this message translates to:
  /// **'Extended display resolution'**
  String get extendedDisplayResolution;

  /// No description provided for @extendedDisplayCustomResolution.
  ///
  /// In en, this message translates to:
  /// **'Custom resolution'**
  String get extendedDisplayCustomResolution;

  /// No description provided for @extendedDisplayConfigureInvite.
  ///
  /// In en, this message translates to:
  /// **'{device} wants to use this phone as a Windows extended display.'**
  String extendedDisplayConfigureInvite(String device);

  /// No description provided for @extendedDisplayNativeResolution.
  ///
  /// In en, this message translates to:
  /// **'Phone resolution {width}×{height}'**
  String extendedDisplayNativeResolution(int width, int height);

  /// No description provided for @extendedDisplayInvalidResolution.
  ///
  /// In en, this message translates to:
  /// **'Enter even pixel values. Width 320–8192, height 320–4320.'**
  String get extendedDisplayInvalidResolution;

  /// No description provided for @extendedDisplayWidth.
  ///
  /// In en, this message translates to:
  /// **'Width (px)'**
  String get extendedDisplayWidth;

  /// No description provided for @extendedDisplayHeight.
  ///
  /// In en, this message translates to:
  /// **'Height (px)'**
  String get extendedDisplayHeight;

  /// No description provided for @extendedDisplayApplyAndReconnect.
  ///
  /// In en, this message translates to:
  /// **'Apply and reconnect'**
  String get extendedDisplayApplyAndReconnect;

  /// No description provided for @extendedDisplayChange.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get extendedDisplayChange;

  /// No description provided for @layoutWorkshopCloudQuota.
  ///
  /// In en, this message translates to:
  /// **'Cloud quota'**
  String get layoutWorkshopCloudQuota;

  /// No description provided for @layoutWorkshopCloudUsage.
  ///
  /// In en, this message translates to:
  /// **'{used}/{limit} used - {remaining} remaining'**
  String layoutWorkshopCloudUsage(int used, int limit, int remaining);

  /// No description provided for @layoutWorkshopQuotaSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in to see your cloud quota'**
  String get layoutWorkshopQuotaSignIn;

  /// No description provided for @layoutWorkshopQuotaLoading.
  ///
  /// In en, this message translates to:
  /// **'Checking cloud quota…'**
  String get layoutWorkshopQuotaLoading;

  /// No description provided for @layoutWorkshopQuotaUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Cloud quota unavailable'**
  String get layoutWorkshopQuotaUnavailable;

  /// No description provided for @layoutWorkshopBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built-in layout'**
  String get layoutWorkshopBuiltIn;

  /// No description provided for @layoutWorkshopOnCloud.
  ///
  /// In en, this message translates to:
  /// **'Saved to cloud'**
  String get layoutWorkshopOnCloud;

  /// No description provided for @layoutWorkshopLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Local only'**
  String get layoutWorkshopLocalOnly;

  /// No description provided for @layoutWorkshopCloudStatusUnknown.
  ///
  /// In en, this message translates to:
  /// **'Cloud status unconfirmed'**
  String get layoutWorkshopCloudStatusUnknown;

  /// No description provided for @layoutWorkshopUploadToCloud.
  ///
  /// In en, this message translates to:
  /// **'Upload to cloud'**
  String get layoutWorkshopUploadToCloud;

  /// No description provided for @layoutWorkshopRemoveFromCloud.
  ///
  /// In en, this message translates to:
  /// **'Remove from cloud'**
  String get layoutWorkshopRemoveFromCloud;

  /// No description provided for @layoutWorkshopRemoveFromCloudHint.
  ///
  /// In en, this message translates to:
  /// **'This device will keep a copy you can use locally.'**
  String get layoutWorkshopRemoveFromCloudHint;

  /// No description provided for @layoutWorkshopRemovedFromCloud.
  ///
  /// In en, this message translates to:
  /// **'Removed from cloud. A local copy is saved.'**
  String get layoutWorkshopRemovedFromCloud;

  /// No description provided for @clipboardInlineLimit.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync limit'**
  String get clipboardInlineLimit;

  /// No description provided for @clipboardInlineLimitDetails.
  ///
  /// In en, this message translates to:
  /// **'Contents larger than this limit show a size error.'**
  String get clipboardInlineLimitDetails;

  /// No description provided for @clipboardSettingRange.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number from 1 to {maximum}.'**
  String clipboardSettingRange(int maximum);

  /// No description provided for @clipboardSyncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing clipboard…'**
  String get clipboardSyncing;

  /// No description provided for @clipboardSynced.
  ///
  /// In en, this message translates to:
  /// **'Clipboard synced'**
  String get clipboardSynced;

  /// No description provided for @clipboardTooLargeToPaste.
  ///
  /// In en, this message translates to:
  /// **'Clipboard content is too large to paste'**
  String get clipboardTooLargeToPaste;

  /// No description provided for @clipboardTransferFailed.
  ///
  /// In en, this message translates to:
  /// **'Clipboard not synced'**
  String get clipboardTransferFailed;

  /// No description provided for @clipboardHostDenied.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync is disabled on the remote device'**
  String get clipboardHostDenied;

  /// No description provided for @clipboardTransferDisabled.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync disabled'**
  String get clipboardTransferDisabled;

  /// No description provided for @themeColor.
  ///
  /// In en, this message translates to:
  /// **'Theme color'**
  String get themeColor;

  /// No description provided for @themeColorCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom color'**
  String get themeColorCustom;

  /// No description provided for @themeColorReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get themeColorReset;

  /// No description provided for @themeColorHexHint.
  ///
  /// In en, this message translates to:
  /// **'Hex color (e.g. #64748B)'**
  String get themeColorHexHint;

  /// No description provided for @themeColorInvalidHex.
  ///
  /// In en, this message translates to:
  /// **'Enter a 6-digit hex color such as #64748B.'**
  String get themeColorInvalidHex;

  /// No description provided for @themeColorPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get themeColorPreview;

  /// No description provided for @themeColorTiffanyCream.
  ///
  /// In en, this message translates to:
  /// **'Tiffany Blue and Cream'**
  String get themeColorTiffanyCream;

  /// No description provided for @themeColorMint.
  ///
  /// In en, this message translates to:
  /// **'Mint'**
  String get themeColorMint;

  /// No description provided for @themeColorSkyBlue.
  ///
  /// In en, this message translates to:
  /// **'Sky Blue'**
  String get themeColorSkyBlue;

  /// No description provided for @themeColorIndigo.
  ///
  /// In en, this message translates to:
  /// **'Indigo'**
  String get themeColorIndigo;

  /// No description provided for @themeColorViolet.
  ///
  /// In en, this message translates to:
  /// **'Violet'**
  String get themeColorViolet;

  /// No description provided for @themeColorSakura.
  ///
  /// In en, this message translates to:
  /// **'Sakura'**
  String get themeColorSakura;

  /// No description provided for @themeColorCoral.
  ///
  /// In en, this message translates to:
  /// **'Coral'**
  String get themeColorCoral;

  /// No description provided for @themeColorAmber.
  ///
  /// In en, this message translates to:
  /// **'Amber'**
  String get themeColorAmber;

  /// No description provided for @themeColorEmerald.
  ///
  /// In en, this message translates to:
  /// **'Emerald'**
  String get themeColorEmerald;

  /// No description provided for @themeColorSlate.
  ///
  /// In en, this message translates to:
  /// **'Slate'**
  String get themeColorSlate;

  /// No description provided for @cropAvatarTitle.
  ///
  /// In en, this message translates to:
  /// **'Crop avatar'**
  String get cropAvatarTitle;

  /// No description provided for @cropAvatarHint.
  ///
  /// In en, this message translates to:
  /// **'Drag or pinch to adjust the avatar area'**
  String get cropAvatarHint;

  /// No description provided for @cropAvatarRotate.
  ///
  /// In en, this message translates to:
  /// **'Rotate'**
  String get cropAvatarRotate;

  /// No description provided for @cropAvatarReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get cropAvatarReset;

  /// No description provided for @cropAvatarCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cropAvatarCancel;

  /// No description provided for @cropAvatarConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm & upload'**
  String get cropAvatarConfirm;

  /// No description provided for @editDeviceAnnotations.
  ///
  /// In en, this message translates to:
  /// **'Note and color tag'**
  String get editDeviceAnnotations;

  /// No description provided for @deviceNote.
  ///
  /// In en, this message translates to:
  /// **'Device note'**
  String get deviceNote;

  /// No description provided for @deviceTagColor.
  ///
  /// In en, this message translates to:
  /// **'Tag color'**
  String get deviceTagColor;

  /// No description provided for @deviceAnnotationsSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save. Try again later.'**
  String get deviceAnnotationsSaveFailed;

  /// No description provided for @deviceTagNone.
  ///
  /// In en, this message translates to:
  /// **'Default color'**
  String get deviceTagNone;

  /// No description provided for @deviceTagBlue.
  ///
  /// In en, this message translates to:
  /// **'Blue'**
  String get deviceTagBlue;

  /// No description provided for @deviceTagGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get deviceTagGreen;

  /// No description provided for @deviceTagOrange.
  ///
  /// In en, this message translates to:
  /// **'Orange'**
  String get deviceTagOrange;

  /// No description provided for @deviceTagRed.
  ///
  /// In en, this message translates to:
  /// **'Red'**
  String get deviceTagRed;

  /// No description provided for @deviceTagPurple.
  ///
  /// In en, this message translates to:
  /// **'Purple'**
  String get deviceTagPurple;

  /// No description provided for @deviceNoteLimit.
  ///
  /// In en, this message translates to:
  /// **'The note can contain up to {limit} characters'**
  String deviceNoteLimit(int limit);

  /// No description provided for @messageCenter.
  ///
  /// In en, this message translates to:
  /// **'Message center'**
  String get messageCenter;

  /// No description provided for @messageCenterUnread.
  ///
  /// In en, this message translates to:
  /// **'Message center, new messages'**
  String get messageCenterUnread;

  /// No description provided for @messageCenterEmpty.
  ///
  /// In en, this message translates to:
  /// **'No messages'**
  String get messageCenterEmpty;

  /// No description provided for @messageCenterLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load messages. Try again.'**
  String get messageCenterLoadFailed;

  /// No description provided for @messageCenterMore.
  ///
  /// In en, this message translates to:
  /// **'Load more'**
  String get messageCenterMore;

  /// No description provided for @avatarReviewPending.
  ///
  /// In en, this message translates to:
  /// **'In review'**
  String get avatarReviewPending;

  /// No description provided for @avatarReviewApproved.
  ///
  /// In en, this message translates to:
  /// **'Avatar approved and updated.'**
  String get avatarReviewApproved;

  /// No description provided for @avatarReviewRejected.
  ///
  /// In en, this message translates to:
  /// **'Avatar not approved. See the message center.'**
  String get avatarReviewRejected;

  /// No description provided for @avatarReviewUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Avatar review is unavailable. Upload again later.'**
  String get avatarReviewUnavailable;

  /// No description provided for @avatarReviewRejectedTitle.
  ///
  /// In en, this message translates to:
  /// **'Avatar not approved'**
  String get avatarReviewRejectedTitle;

  /// No description provided for @layoutIconPending.
  ///
  /// In en, this message translates to:
  /// **'Icon under review. The preset will publish automatically if approved.'**
  String get layoutIconPending;

  /// No description provided for @layoutIconUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Icon review is unavailable. Please submit again later.'**
  String get layoutIconUnavailable;

  /// No description provided for @layoutIconUpdateRejected.
  ///
  /// In en, this message translates to:
  /// **'New icon not approved. Your previous preset is unchanged.'**
  String get layoutIconUpdateRejected;

  /// No description provided for @layoutIconRejectedTitle.
  ///
  /// In en, this message translates to:
  /// **'Key mapping icon not approved'**
  String get layoutIconRejectedTitle;

  /// No description provided for @layoutIconRejectedBody.
  ///
  /// In en, this message translates to:
  /// **'Your key mapping icon was not approved. The change is not public. Choose a different icon that meets the community guidelines and resubmit your preset.'**
  String get layoutIconRejectedBody;

  /// No description provided for @avatarReviewRejectedBody.
  ///
  /// In en, this message translates to:
  /// **'Your previous avatar is unchanged. Choose a clear, still image that meets the community guidelines and upload it in your account settings.'**
  String get avatarReviewRejectedBody;

  /// No description provided for @layoutShareMessageTitle.
  ///
  /// In en, this message translates to:
  /// **'New key layout shared with you'**
  String get layoutShareMessageTitle;

  /// No description provided for @layoutShareMessageBody.
  ///
  /// In en, this message translates to:
  /// **'This user shared the key layout “{name}” with you.'**
  String layoutShareMessageBody(String name);

  /// No description provided for @layoutShareGuide.
  ///
  /// In en, this message translates to:
  /// **'Go to Me - Key Layouts - Inbox. Open the layout, review its controls and tap Accept layout within 30 days of sharing.'**
  String get layoutShareGuide;

  /// No description provided for @layoutShareAccepted.
  ///
  /// In en, this message translates to:
  /// **'You accepted this layout. You can find it in My layouts.'**
  String get layoutShareAccepted;

  /// No description provided for @layoutShareSender.
  ///
  /// In en, this message translates to:
  /// **'Sender'**
  String get layoutShareSender;

  /// No description provided for @layoutShareMissingEmail.
  ///
  /// In en, this message translates to:
  /// **'No email linked'**
  String get layoutShareMissingEmail;

  /// No description provided for @layoutShareDisclosure.
  ///
  /// In en, this message translates to:
  /// **'Use the address linked to the recipient account. They can see your username, avatar and email.'**
  String get layoutShareDisclosure;

  /// No description provided for @messageCenterDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete message'**
  String get messageCenterDelete;

  /// No description provided for @messageCenterDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Permanently delete this message?'**
  String get messageCenterDeleteTitle;

  /// No description provided for @messageCenterDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'This will remove the message from your cloud inbox and all signed-in devices. This cannot be undone.'**
  String get messageCenterDeleteBody;

  /// No description provided for @messageCenterDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not delete the message. Refresh and try again.'**
  String get messageCenterDeleteFailed;

  /// No description provided for @messageCenterDeleteSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in to delete messages.'**
  String get messageCenterDeleteSignIn;

  /// No description provided for @messageCenterMarkAllRead.
  ///
  /// In en, this message translates to:
  /// **'Mark all as read'**
  String get messageCenterMarkAllRead;

  /// No description provided for @appBackground.
  ///
  /// In en, this message translates to:
  /// **'Background image'**
  String get appBackground;

  /// No description provided for @appBackgroundHint.
  ///
  /// In en, this message translates to:
  /// **'Osmium saves a local copy. Removing it keeps the original.'**
  String get appBackgroundHint;

  /// No description provided for @appBackgroundFile.
  ///
  /// In en, this message translates to:
  /// **'Choose a local image'**
  String get appBackgroundFile;

  /// No description provided for @appBackgroundUrl.
  ///
  /// In en, this message translates to:
  /// **'Use an image URL'**
  String get appBackgroundUrl;

  /// No description provided for @appBackgroundUrlHint.
  ///
  /// In en, this message translates to:
  /// **'Enter a direct image URL. HTTPS is recommended.'**
  String get appBackgroundUrlHint;

  /// No description provided for @appBackgroundImportError.
  ///
  /// In en, this message translates to:
  /// **'Could not load the background. Check the file or link and use an image up to 64 MB.'**
  String get appBackgroundImportError;

  /// No description provided for @appBackgroundRemoveError.
  ///
  /// In en, this message translates to:
  /// **'Could not delete the background copy. Please try again.'**
  String get appBackgroundRemoveError;

  /// No description provided for @appBackgroundAccent.
  ///
  /// In en, this message translates to:
  /// **'Match the background color'**
  String get appBackgroundAccent;

  /// No description provided for @appBackgroundAccentHint.
  ///
  /// In en, this message translates to:
  /// **'Update the accent color when the background changes.'**
  String get appBackgroundAccentHint;

  /// No description provided for @appBackgroundNeutral.
  ///
  /// In en, this message translates to:
  /// **'No distinct color found. Your previous accent is still in use.'**
  String get appBackgroundNeutral;

  /// No description provided for @signInToSyncDevices.
  ///
  /// In en, this message translates to:
  /// **'Sign in to sync your devices and connect with one tap.'**
  String get signInToSyncDevices;

  /// No description provided for @lanDevices.
  ///
  /// In en, this message translates to:
  /// **'LAN devices'**
  String get lanDevices;

  /// No description provided for @lanTab.
  ///
  /// In en, this message translates to:
  /// **'LAN'**
  String get lanTab;

  /// No description provided for @lanScanSettings.
  ///
  /// In en, this message translates to:
  /// **'Scan & settings'**
  String get lanScanSettings;

  /// No description provided for @lanLayout.
  ///
  /// In en, this message translates to:
  /// **'Show devices in'**
  String get lanLayout;

  /// No description provided for @lanTabLayout.
  ///
  /// In en, this message translates to:
  /// **'LAN tab'**
  String get lanTabLayout;

  /// No description provided for @lanHomeLayout.
  ///
  /// In en, this message translates to:
  /// **'Home shortcut'**
  String get lanHomeLayout;

  /// No description provided for @lanEmpty.
  ///
  /// In en, this message translates to:
  /// **'No paired computers'**
  String get lanEmpty;

  /// No description provided for @offlineDevices.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offlineDevices;

  /// No description provided for @lanPairedTab.
  ///
  /// In en, this message translates to:
  /// **'Paired. Connect from the LAN tab.'**
  String get lanPairedTab;

  /// No description provided for @scanQrCode.
  ///
  /// In en, this message translates to:
  /// **'Scan QR code'**
  String get scanQrCode;

  /// No description provided for @scanFromAlbum.
  ///
  /// In en, this message translates to:
  /// **'Choose from photos'**
  String get scanFromAlbum;

  /// No description provided for @noQrCodeInImage.
  ///
  /// In en, this message translates to:
  /// **'No QR code found in this image'**
  String get noQrCodeInImage;

  /// No description provided for @invalidQrCode.
  ///
  /// In en, this message translates to:
  /// **'Invalid or unsupported QR code'**
  String get invalidQrCode;

  /// No description provided for @lanScanPair.
  ///
  /// In en, this message translates to:
  /// **'Scan to pair'**
  String get lanScanPair;

  /// No description provided for @lanScanHint.
  ///
  /// In en, this message translates to:
  /// **'Scan the pairing code on a trusted computer'**
  String get lanScanHint;

  /// No description provided for @lanAlreadyPaired.
  ///
  /// In en, this message translates to:
  /// **'Already paired. Ready to connect.'**
  String get lanAlreadyPaired;

  /// No description provided for @lanPairSuccess.
  ///
  /// In en, this message translates to:
  /// **'Pairing successful'**
  String get lanPairSuccess;

  /// No description provided for @lanEntryHint.
  ///
  /// In en, this message translates to:
  /// **'Pair on this network without signing in'**
  String get lanEntryHint;

  /// No description provided for @lanIntro.
  ///
  /// In en, this message translates to:
  /// **'Enable LAN control on the computer. This phone can only start connections.'**
  String get lanIntro;

  /// No description provided for @lanSearch.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get lanSearch;

  /// No description provided for @lanScanning.
  ///
  /// In en, this message translates to:
  /// **'Looking for computers…'**
  String get lanScanning;

  /// No description provided for @lanNearby.
  ///
  /// In en, this message translates to:
  /// **'Nearby computers'**
  String get lanNearby;

  /// No description provided for @lanSaved.
  ///
  /// In en, this message translates to:
  /// **'Paired'**
  String get lanSaved;

  /// No description provided for @lanOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline or LAN control disabled'**
  String get lanOffline;

  /// No description provided for @lanNoPeers.
  ///
  /// In en, this message translates to:
  /// **'No computers found. Join the same network or add one manually.'**
  String get lanNoPeers;

  /// No description provided for @lanManual.
  ///
  /// In en, this message translates to:
  /// **'Add manually'**
  String get lanManual;

  /// No description provided for @lanAddress.
  ///
  /// In en, this message translates to:
  /// **'Local IPv4 address'**
  String get lanAddress;

  /// No description provided for @lanPort.
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get lanPort;

  /// No description provided for @lanProbe.
  ///
  /// In en, this message translates to:
  /// **'Find'**
  String get lanProbe;

  /// No description provided for @lanPair.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get lanPair;

  /// No description provided for @lanVerify.
  ///
  /// In en, this message translates to:
  /// **'Waiting for confirmation'**
  String get lanVerify;

  /// No description provided for @lanVerifyHint.
  ///
  /// In en, this message translates to:
  /// **'Approve on the computer only if the codes match.'**
  String get lanVerifyHint;

  /// No description provided for @lanReject.
  ///
  /// In en, this message translates to:
  /// **'Cancel pairing'**
  String get lanReject;

  /// No description provided for @lanForget.
  ///
  /// In en, this message translates to:
  /// **'Forget'**
  String get lanForget;

  /// No description provided for @lanForgetHint.
  ///
  /// In en, this message translates to:
  /// **'You will need to pair again. To revoke access, also forget this phone on the computer.'**
  String get lanForgetHint;

  /// No description provided for @lanControl.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get lanControl;

  /// No description provided for @lanUnavailable.
  ///
  /// In en, this message translates to:
  /// **'No response. Check your network, permissions and LAN settings.'**
  String get lanUnavailable;

  /// No description provided for @lanInvalidAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a local IPv4 address and a port from 1024 to 65535.'**
  String get lanInvalidAddress;

  /// No description provided for @lanIdentityMismatch.
  ///
  /// In en, this message translates to:
  /// **'The device certificate does not match. Verify the computer before pairing again.'**
  String get lanIdentityMismatch;

  /// No description provided for @lanPairClosed.
  ///
  /// In en, this message translates to:
  /// **'Allow new pairings on the computer or update its app.'**
  String get lanPairClosed;

  /// No description provided for @lanDenied.
  ///
  /// In en, this message translates to:
  /// **'Pairing declined or canceled.'**
  String get lanDenied;

  /// No description provided for @lanRevoked.
  ///
  /// In en, this message translates to:
  /// **'Access was revoked. Forget the old pairing and pair again.'**
  String get lanRevoked;

  /// No description provided for @lanBusy.
  ///
  /// In en, this message translates to:
  /// **'Device busy. Try again later.'**
  String get lanBusy;

  /// No description provided for @lanPairingRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Too many pairing attempts. Try again later.'**
  String get lanPairingRateLimited;

  /// No description provided for @lanInvalidPairingCode.
  ///
  /// In en, this message translates to:
  /// **'Code expired. Scan again.'**
  String get lanInvalidPairingCode;

  /// No description provided for @lanFull.
  ///
  /// In en, this message translates to:
  /// **'Pairing list full. Remove an old device first.'**
  String get lanFull;

  /// No description provided for @lanStorage.
  ///
  /// In en, this message translates to:
  /// **'Unable to read or save pairing information on this device.'**
  String get lanStorage;

  /// No description provided for @lanMedia.
  ///
  /// In en, this message translates to:
  /// **'Could not establish an encrypted media connection on the LAN.'**
  String get lanMedia;

  /// No description provided for @lanTimeout.
  ///
  /// In en, this message translates to:
  /// **'The LAN connection timed out. Try again.'**
  String get lanTimeout;

  /// No description provided for @vpnConnectionWarning.
  ///
  /// In en, this message translates to:
  /// **'A VPN is active and may affect the speed and stability of P2P and relay connections. Consider turning it off temporarily during remote sessions.'**
  String get vpnConnectionWarning;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
