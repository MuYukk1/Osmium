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
  String get sessionSignOut;
  String get sessionSignOutConfirm;
  String get sessionSignOutUnavailable;
  String get sessionSignOutPending;
  String get sessionSignOutFailed;

  String get cloudProviderLabel;
  String get cloudProviderLambda;
  String get cloudProviderAnd;
  String get cloudProviderAliyun;
  String get allowSessionClipboard;
  String get sessionClipboardScope;
  String get sessionClipboardLocked;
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
  String get hardwareKeyLinuxHint;
  String get hardwareKeyLinuxPin;
  String get hardwareKeyLinuxFailed;
  String get factorPhoneSend;
  String get factorPhoneInstructions;
  String get factorPhoneWaiting;
  String get factorEmailSend;
  String get factorEmailCode;
  String get factorEmailSent;
  String get factorEmailRetry;
  String get factorEmailWrong;
  String get factorEmailExisting;
  String get factorPhoneSetupOnMobile;
  String get factorPhoneManage;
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

  String get superScreen;
  String get superScreenStart;
  String get superScreenAdjust;
  String get superScreenExit;
  String get superScreenHint;
  String get superScreenLocal;
  String get superScreenPreset;
  String get superScreenInvalid;

  /// No description provided for @aBXYFaceSwapActive.
  ///
  /// In en, this message translates to:
  /// **'A/B & X/Y face swap active'**
  String get aBXYFaceSwapActive;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @absoluteMouseMode.
  ///
  /// In en, this message translates to:
  /// **'Absolute Mouse Mode'**
  String get absoluteMouseMode;

  /// No description provided for @accessCode.
  ///
  /// In en, this message translates to:
  /// **'Access code'**
  String get accessCode;

  /// No description provided for @accessCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Access Code'**
  String get accessCodeLabel;

  /// No description provided for @accessDeniedWhileReadingTheTargetFolder.
  ///
  /// In en, this message translates to:
  /// **'Access denied while reading the target folder.'**
  String get accessDeniedWhileReadingTheTargetFolder;

  /// No description provided for @accessSecurity.
  ///
  /// In en, this message translates to:
  /// **'Access & Security'**
  String get accessSecurity;

  /// No description provided for @accessibility.
  ///
  /// In en, this message translates to:
  /// **'Accessibility'**
  String get accessibility;

  /// No description provided for @accessibilityPermissionHint.
  ///
  /// In en, this message translates to:
  /// **'Allow Accessibility for Osmium in System Settings.'**
  String get accessibilityPermissionHint;

  /// No description provided for @accessibleFoldersHint.
  ///
  /// In en, this message translates to:
  /// **'Accessible folders include {folders} and their subfolders.'**
  String accessibleFoldersHint(Object folders);

  /// No description provided for @accessibleRootHint.
  ///
  /// In en, this message translates to:
  /// **'Includes the root folder and mounted external drives, except some virtual system folders.'**
  String get accessibleRootHint;

  /// No description provided for @account.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get account;

  /// No description provided for @accountActionPrompt.
  ///
  /// In en, this message translates to:
  /// **'{action} account?'**
  String accountActionPrompt(Object action);

  /// No description provided for @accountEmail.
  ///
  /// In en, this message translates to:
  /// **'Account Email'**
  String get accountEmail;

  /// No description provided for @accountLinkedElsewhere.
  ///
  /// In en, this message translates to:
  /// **'This account is already linked to another Osmium account'**
  String get accountLinkedElsewhere;

  /// No description provided for @accountLockedHint.
  ///
  /// In en, this message translates to:
  /// **'Account is currently locked; please unlock it first'**
  String get accountLockedHint;

  /// No description provided for @accountRequiredForSession.
  ///
  /// In en, this message translates to:
  /// **'Only signed-in accounts in good standing can start a remote session; the host doesn\'t need to sign in'**
  String get accountRequiredForSession;

  /// No description provided for @accountSecurity.
  ///
  /// In en, this message translates to:
  /// **'Account & Security'**
  String get accountSecurity;

  /// No description provided for @accountSecurityLock.
  ///
  /// In en, this message translates to:
  /// **'Account Security Lock'**
  String get accountSecurityLock;

  /// No description provided for @accountServiceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Account service unavailable'**
  String get accountServiceUnavailable;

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

  /// No description provided for @actionContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get actionContinue;

  /// No description provided for @actionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get actionDelete;

  /// No description provided for @actionFailedTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Action failed. Try again.'**
  String get actionFailedTryAgain;

  /// No description provided for @actionOk.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get actionOk;

  /// No description provided for @actionRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get actionRemove;

  /// No description provided for @actionRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get actionRetry;

  /// No description provided for @actionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get actionSave;

  /// No description provided for @active.
  ///
  /// In en, this message translates to:
  /// **' (Active)'**
  String get active;

  /// No description provided for @activeLabel.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get activeLabel;

  /// No description provided for @activityMonitor.
  ///
  /// In en, this message translates to:
  /// **'Activity Monitor'**
  String get activityMonitor;

  /// No description provided for @add.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get add;

  /// No description provided for @addAndManage.
  ///
  /// In en, this message translates to:
  /// **'Add and manage'**
  String get addAndManage;

  /// No description provided for @addApp.
  ///
  /// In en, this message translates to:
  /// **'Add App'**
  String get addApp;

  /// No description provided for @addDisplay.
  ///
  /// In en, this message translates to:
  /// **'Add display'**
  String get addDisplay;

  /// No description provided for @addFolder.
  ///
  /// In en, this message translates to:
  /// **'Add folder'**
  String get addFolder;

  /// No description provided for @addMapping.
  ///
  /// In en, this message translates to:
  /// **'Add mapping'**
  String get addMapping;

  /// No description provided for @addPermissionHint.
  ///
  /// In en, this message translates to:
  /// **'Use + below the permissions list to add the app. Restart Osmium after granting Screen Recording permission.'**
  String get addPermissionHint;

  /// No description provided for @addQuickLaunchApp.
  ///
  /// In en, this message translates to:
  /// **'Add Quick Launch App'**
  String get addQuickLaunchApp;

  /// No description provided for @addRule.
  ///
  /// In en, this message translates to:
  /// **'Add rule'**
  String get addRule;

  /// No description provided for @advancedOptions.
  ///
  /// In en, this message translates to:
  /// **'Advanced options'**
  String get advancedOptions;

  /// No description provided for @afterEachSession.
  ///
  /// In en, this message translates to:
  /// **'After each session'**
  String get afterEachSession;

  /// No description provided for @allComputers.
  ///
  /// In en, this message translates to:
  /// **'All Computers'**
  String get allComputers;

  /// No description provided for @allow.
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get allow;

  /// No description provided for @allowCaptureSettingsDuringSession.
  ///
  /// In en, this message translates to:
  /// **'Allow capture settings to be changed during remote control'**
  String get allowCaptureSettingsDuringSession;

  /// No description provided for @allowControllerFileTransfers.
  ///
  /// In en, this message translates to:
  /// **'Allow controller file transfers'**
  String get allowControllerFileTransfers;

  /// No description provided for @allowFileTransfersBetweenMyDevices.
  ///
  /// In en, this message translates to:
  /// **'Allow file transfers between my devices'**
  String get allowFileTransfersBetweenMyDevices;

  /// No description provided for @allowKeyboardAndMouseControl.
  ///
  /// In en, this message translates to:
  /// **'Allow keyboard and mouse control'**
  String get allowKeyboardAndMouseControl;

  String get allowScreenRecording;

  String get macPermissionHelp;

  String get macPermissionRepairHint;

  String get macPermissionInstallHint;

  String get revealCurrentApp;

  /// No description provided for @allowLabel.
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get allowLabel;

  /// No description provided for @allowMapping.
  ///
  /// In en, this message translates to:
  /// **'Allow mapping'**
  String get allowMapping;

  /// No description provided for @allowMyDevicesToAccessThisFolder.
  ///
  /// In en, this message translates to:
  /// **'Allow my devices to access this folder'**
  String get allowMyDevicesToAccessThisFolder;

  /// No description provided for @allowOpenAtLoginInSystemSettings.
  ///
  /// In en, this message translates to:
  /// **'Allow Open at Login in System Settings'**
  String get allowOpenAtLoginInSystemSettings;

  /// No description provided for @allowPortMapping.
  ///
  /// In en, this message translates to:
  /// **'Allow port mapping?'**
  String get allowPortMapping;

  /// No description provided for @allowPrivacyScreen.
  ///
  /// In en, this message translates to:
  /// **'Allow privacy screen'**
  String get allowPrivacyScreen;

  /// No description provided for @allowQuickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Allow Quick Launch'**
  String get allowQuickLaunch;

  /// No description provided for @allowRemoteAssist.
  ///
  /// In en, this message translates to:
  /// **'Allow Remote Assist'**
  String get allowRemoteAssist;

  /// No description provided for @allowRemoteInputControl.
  ///
  /// In en, this message translates to:
  /// **'Allow Remote Input Control'**
  String get allowRemoteInputControl;

  /// No description provided for @allowRemotePowerControlFromSameAccount.
  ///
  /// In en, this message translates to:
  /// **'Allow remote power control from same account'**
  String get allowRemotePowerControlFromSameAccount;

  /// No description provided for @allowRemoteShellAssistance.
  ///
  /// In en, this message translates to:
  /// **'Allow remote shell assistance?'**
  String get allowRemoteShellAssistance;

  /// No description provided for @allowViewingOnly.
  ///
  /// In en, this message translates to:
  /// **'Allow viewing only'**
  String get allowViewingOnly;

  /// No description provided for @alternateSignInHint.
  ///
  /// In en, this message translates to:
  /// **'You can still use email, QR code or a login key.'**
  String get alternateSignInHint;

  /// No description provided for @appReadyForRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'App window is in the foreground. Starting remote control...'**
  String get appReadyForRemoteControl;

  /// No description provided for @appUpgradeRequired.
  ///
  /// In en, this message translates to:
  /// **'This app version is no longer supported. Update to the latest version.'**
  String get appUpgradeRequired;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @audio.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get audio;

  /// No description provided for @audioInput.
  ///
  /// In en, this message translates to:
  /// **'Audio & Input'**
  String get audioInput;

  /// No description provided for @audioOn.
  ///
  /// In en, this message translates to:
  /// **'Audio On'**
  String get audioOn;

  /// No description provided for @audioPermissions.
  ///
  /// In en, this message translates to:
  /// **'Audio & Permissions'**
  String get audioPermissions;

  /// No description provided for @authenticatingFileChannel.
  ///
  /// In en, this message translates to:
  /// **'Authenticating file channel'**
  String get authenticatingFileChannel;

  /// No description provided for @authorizationExpired.
  ///
  /// In en, this message translates to:
  /// **'Authorization expired'**
  String get authorizationExpired;

  /// No description provided for @authorizationTimedOutPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Authorization timed out; please try again'**
  String get authorizationTimedOutPleaseTryAgain;

  /// No description provided for @authorizationWasnTCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Authorization wasn\'t completed. Please try again.'**
  String get authorizationWasnTCompletedPleaseTryAgain;

  /// No description provided for @authorizeRemoteAccess.
  ///
  /// In en, this message translates to:
  /// **'Authorize remote access'**
  String get authorizeRemoteAccess;

  /// No description provided for @authorizeRemoteAccess1PermissionNeeded.
  ///
  /// In en, this message translates to:
  /// **'Authorize remote access (1 permission needed)'**
  String get authorizeRemoteAccess1PermissionNeeded;

  /// No description provided for @authorizeRemoteAccess2PermissionsNeeded.
  ///
  /// In en, this message translates to:
  /// **'Authorize remote access (2 permissions needed)'**
  String get authorizeRemoteAccess2PermissionsNeeded;

  /// No description provided for @auto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get auto;

  /// No description provided for @autoAdjustBitrate.
  ///
  /// In en, this message translates to:
  /// **'Auto-Adjust Bitrate'**
  String get autoAdjustBitrate;

  /// No description provided for @autoGeneratedOrCustomUsername.
  ///
  /// In en, this message translates to:
  /// **'Auto-generated or custom username'**
  String get autoGeneratedOrCustomUsername;

  /// No description provided for @autoLabel.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get autoLabel;

  /// No description provided for @automaticOrByteRange.
  ///
  /// In en, this message translates to:
  /// **'Use 0 for automatic or enter {min}–{max} bytes'**
  String automaticOrByteRange(Object min, Object max);

  /// No description provided for @automationPermissionHint.
  ///
  /// In en, this message translates to:
  /// **'In System Settings → Automation, allow Osmium to control System Events.'**
  String get automationPermissionHint;

  /// No description provided for @av1HardwareUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This Mac cannot decode AV1 in hardware. Choose a different codec in Settings.'**
  String get av1HardwareUnsupported;

  /// No description provided for @av1Unavailable.
  ///
  /// In en, this message translates to:
  /// **'AV1 (unavailable)'**
  String get av1Unavailable;

  /// No description provided for @avatar.
  ///
  /// In en, this message translates to:
  /// **'Avatar'**
  String get avatar;

  /// No description provided for @avatarChangeCooldown.
  ///
  /// In en, this message translates to:
  /// **'Your avatar was changed recently. Try again later.'**
  String get avatarChangeCooldown;

  /// No description provided for @avatarRetry.
  ///
  /// In en, this message translates to:
  /// **'Try changing your avatar again in {remaining}.'**
  String avatarRetry(Object remaining);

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

  /// No description provided for @avatarReviewRejectedBody.
  ///
  /// In en, this message translates to:
  /// **'Your previous avatar is unchanged. Choose a clear, still image that meets the community guidelines and upload it in your account settings.'**
  String get avatarReviewRejectedBody;

  /// No description provided for @avatarReviewRejectedTitle.
  ///
  /// In en, this message translates to:
  /// **'Avatar not approved'**
  String get avatarReviewRejectedTitle;

  /// No description provided for @avatarReviewUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Avatar review is unavailable. Upload again later.'**
  String get avatarReviewUnavailable;

  /// No description provided for @avatarSizeOrFormatError.
  ///
  /// In en, this message translates to:
  /// **'Avatar image is invalid or exceeds the size limit'**
  String get avatarSizeOrFormatError;

  /// No description provided for @avatarZoom.
  ///
  /// In en, this message translates to:
  /// **'Avatar zoom'**
  String get avatarZoom;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @beingControlled.
  ///
  /// In en, this message translates to:
  /// **'Being Controlled'**
  String get beingControlled;

  /// No description provided for @blacklistedByHost.
  ///
  /// In en, this message translates to:
  /// **'The host account has blacklisted your account; connection refused'**
  String get blacklistedByHost;

  /// No description provided for @blankUsesDefault.
  ///
  /// In en, this message translates to:
  /// **'Leave blank for default ({defaultValue})'**
  String blankUsesDefault(Object defaultValue);

  /// No description provided for @block.
  ///
  /// In en, this message translates to:
  /// **'Block'**
  String get block;

  /// No description provided for @blockController.
  ///
  /// In en, this message translates to:
  /// **'Block controller…'**
  String get blockController;

  /// No description provided for @blockTheCurrentController.
  ///
  /// In en, this message translates to:
  /// **'Block the current controller?'**
  String get blockTheCurrentController;

  /// No description provided for @blocklist.
  ///
  /// In en, this message translates to:
  /// **'Blocklist'**
  String get blocklist;

  /// No description provided for @blocklistIsEmpty.
  ///
  /// In en, this message translates to:
  /// **'Blocklist is empty'**
  String get blocklistIsEmpty;

  /// No description provided for @bossKey.
  ///
  /// In en, this message translates to:
  /// **'Boss key'**
  String get bossKey;

  /// No description provided for @bossKeyCaptureHint.
  ///
  /// In en, this message translates to:
  /// **'Press a shortcut combination…'**
  String get bossKeyCaptureHint;

  /// No description provided for @bossKeyConflict.
  ///
  /// In en, this message translates to:
  /// **'Conflicts with a built-in session shortcut.'**
  String get bossKeyConflict;

  /// No description provided for @bossKeyInvalid.
  ///
  /// In en, this message translates to:
  /// **'Use a modifier with A-Z, 0-9, or F1-F24.'**
  String get bossKeyInvalid;

  /// No description provided for @bossKeyRegisterFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not register this shortcut. Try another combination.'**
  String get bossKeyRegisterFailed;

  /// No description provided for @bossKeyResetDefault.
  ///
  /// In en, this message translates to:
  /// **'Reset to default'**
  String get bossKeyResetDefault;

  /// No description provided for @bossKeyShortcutTitle.
  ///
  /// In en, this message translates to:
  /// **'Boss key shortcut'**
  String get bossKeyShortcutTitle;

  /// No description provided for @bounceDockIconOnConnection.
  ///
  /// In en, this message translates to:
  /// **'Bounce Dock icon on connection'**
  String get bounceDockIconOnConnection;

  /// No description provided for @browserVerificationHint.
  ///
  /// In en, this message translates to:
  /// **'Finish verification in your browser to continue signing in.'**
  String get browserVerificationHint;

  /// No description provided for @buttonA.
  ///
  /// In en, this message translates to:
  /// **'Button A'**
  String get buttonA;

  /// No description provided for @buttonB.
  ///
  /// In en, this message translates to:
  /// **'Button B'**
  String get buttonB;

  /// No description provided for @buttonX.
  ///
  /// In en, this message translates to:
  /// **'Button X'**
  String get buttonX;

  /// No description provided for @buttonY.
  ///
  /// In en, this message translates to:
  /// **'Button Y'**
  String get buttonY;

  /// No description provided for @bypassLocalProxy.
  ///
  /// In en, this message translates to:
  /// **'Bypass local proxy'**
  String get bypassLocalProxy;

  /// No description provided for @byteCount.
  ///
  /// In en, this message translates to:
  /// **'{count} bytes'**
  String byteCount(Object count);

  /// No description provided for @canTFindOsmiumInTheList.
  ///
  /// In en, this message translates to:
  /// **'Can’t find Osmium in the list?'**
  String get canTFindOsmiumInTheList;

  /// No description provided for @canTStartTheMicrophone.
  ///
  /// In en, this message translates to:
  /// **'Can\'t start the microphone'**
  String get canTStartTheMicrophone;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @cancelLabel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancelLabel;

  /// No description provided for @cannotAccessThisFolderChooseAnotherFolder.
  ///
  /// In en, this message translates to:
  /// **'Cannot access this folder. Choose another folder.'**
  String get cannotAccessThisFolderChooseAnotherFolder;

  /// No description provided for @cannotConnectToThisDeviceItself.
  ///
  /// In en, this message translates to:
  /// **'Cannot connect to this device itself'**
  String get cannotConnectToThisDeviceItself;

  /// No description provided for @cannotEstablishAnEncryptedFileChannel.
  ///
  /// In en, this message translates to:
  /// **'Cannot establish an encrypted file channel.'**
  String get cannotEstablishAnEncryptedFileChannel;

  /// No description provided for @cannotReadFolder.
  ///
  /// In en, this message translates to:
  /// **'Cannot read folder.'**
  String get cannotReadFolder;

  /// No description provided for @captureEncoding.
  ///
  /// In en, this message translates to:
  /// **'Capture & Encoding'**
  String get captureEncoding;

  /// No description provided for @captureGamepadInBackground.
  ///
  /// In en, this message translates to:
  /// **'Capture Gamepad in Background'**
  String get captureGamepadInBackground;

  /// No description provided for @captureLocalCursor.
  ///
  /// In en, this message translates to:
  /// **'Capture Local Cursor'**
  String get captureLocalCursor;

  /// No description provided for @capturePolicy.
  ///
  /// In en, this message translates to:
  /// **'Capture Policy'**
  String get capturePolicy;

  /// No description provided for @captureSecurity.
  ///
  /// In en, this message translates to:
  /// **'Capture & Security'**
  String get captureSecurity;

  /// No description provided for @captureSystemKeys.
  ///
  /// In en, this message translates to:
  /// **'Capture System Keys'**
  String get captureSystemKeys;

  /// No description provided for @change.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get change;

  /// No description provided for @changeAvatar.
  ///
  /// In en, this message translates to:
  /// **'Change Avatar'**
  String get changeAvatar;

  /// No description provided for @changeEmail.
  ///
  /// In en, this message translates to:
  /// **'Change Email'**
  String get changeEmail;

  /// No description provided for @changeImage.
  ///
  /// In en, this message translates to:
  /// **'Change Image'**
  String get changeImage;

  /// No description provided for @characterLimit.
  ///
  /// In en, this message translates to:
  /// **'Up to {max} characters'**
  String characterLimit(Object max);

  /// No description provided for @checkForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get checkForUpdates;

  /// No description provided for @checkRemoteAccessAgain.
  ///
  /// In en, this message translates to:
  /// **'Check remote access again'**
  String get checkRemoteAccessAgain;

  /// No description provided for @checkTheSignInDetailsBeforeConfirming.
  ///
  /// In en, this message translates to:
  /// **'Check the sign-in details before confirming'**
  String get checkTheSignInDetailsBeforeConfirming;

  /// No description provided for @checking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get checking;

  /// No description provided for @chooseADeviceToUseAsADisplay.
  ///
  /// In en, this message translates to:
  /// **'Choose a device to use as a display'**
  String get chooseADeviceToUseAsADisplay;

  /// No description provided for @chooseAJpgPngOrBmpImageUp.
  ///
  /// In en, this message translates to:
  /// **'Choose a JPG, PNG or BMP image up to 64 MB.'**
  String get chooseAJpgPngOrBmpImageUp;

  /// No description provided for @chooseAppOrFolder.
  ///
  /// In en, this message translates to:
  /// **'Please select or enter a folder or executable path first.'**
  String get chooseAppOrFolder;

  /// No description provided for @chooseFolder.
  ///
  /// In en, this message translates to:
  /// **'Choose Folder'**
  String get chooseFolder;

  /// No description provided for @chooseImage.
  ///
  /// In en, this message translates to:
  /// **'Choose Image'**
  String get chooseImage;

  /// No description provided for @chooseSaveLocation.
  ///
  /// In en, this message translates to:
  /// **'Choose save location'**
  String get chooseSaveLocation;

  /// No description provided for @clear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clear;

  /// No description provided for @clearBinding.
  ///
  /// In en, this message translates to:
  /// **'Clear Binding'**
  String get clearBinding;

  /// No description provided for @clearRecentConnections.
  ///
  /// In en, this message translates to:
  /// **'Clear recent connections?'**
  String get clearRecentConnections;

  /// No description provided for @clientUpdateRequired.
  ///
  /// In en, this message translates to:
  /// **'Client update required'**
  String get clientUpdateRequired;

  /// No description provided for @clipboard.
  ///
  /// In en, this message translates to:
  /// **'Clipboard'**
  String get clipboard;

  /// No description provided for @clipboardFileDirection.
  ///
  /// In en, this message translates to:
  /// **'Clipboard file direction'**
  String get clipboardFileDirection;

  /// No description provided for @clipboardLimitMib.
  ///
  /// In en, this message translates to:
  /// **'Clipboard limit (MiB)'**
  String get clipboardLimitMib;

  /// No description provided for @clipboardReadyToPaste.
  ///
  /// In en, this message translates to:
  /// **'Ready to paste {name}'**
  String clipboardReadyToPaste(Object name);

  /// No description provided for @clipboardSizeLimit.
  ///
  /// In en, this message translates to:
  /// **'Clipboard size limit'**
  String get clipboardSizeLimit;

  /// No description provided for @clipboardSync.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync'**
  String get clipboardSync;

  /// No description provided for @clipboardSyncCanceled.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync canceled'**
  String get clipboardSyncCanceled;

  /// No description provided for @clipboardSyncDenied.
  ///
  /// In en, this message translates to:
  /// **'The host has not allowed clipboard sync'**
  String get clipboardSyncDenied;

  /// No description provided for @clipboardSyncDisabled.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync is off'**
  String get clipboardSyncDisabled;

  /// No description provided for @clipboardSyncEnabled.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync is on'**
  String get clipboardSyncEnabled;

  /// No description provided for @clipboardSyncFailed.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync failed'**
  String get clipboardSyncFailed;

  /// No description provided for @clipboardSyncHint.
  ///
  /// In en, this message translates to:
  /// **'Text, images and other clipboard content over the limit cannot be pasted.'**
  String get clipboardSyncHint;

  /// No description provided for @clipboardSyncPaused.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync paused'**
  String get clipboardSyncPaused;

  /// No description provided for @clipboardSyncPending.
  ///
  /// In en, this message translates to:
  /// **'Enabled locally, waiting for the host to confirm'**
  String get clipboardSyncPending;

  /// No description provided for @clipboardSyncStatusLabel.
  ///
  /// In en, this message translates to:
  /// **'{prefix}Show clipboard sync status'**
  String clipboardSyncStatusLabel(Object prefix);

  /// No description provided for @clipboardSyncedFromHost.
  ///
  /// In en, this message translates to:
  /// **'Clipboard synced from host'**
  String get clipboardSyncedFromHost;

  /// No description provided for @clipboardSyncedToHost.
  ///
  /// In en, this message translates to:
  /// **'Clipboard synced to host'**
  String get clipboardSyncedToHost;

  /// No description provided for @clipboardTooLargeToPaste.
  ///
  /// In en, this message translates to:
  /// **'Clipboard too large to paste'**
  String get clipboardTooLargeToPaste;

  /// No description provided for @clipboardTransferFailed.
  ///
  /// In en, this message translates to:
  /// **'Clipboard not synced'**
  String get clipboardTransferFailed;

  /// No description provided for @closeAndDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Close and disconnect'**
  String get closeAndDisconnect;

  /// No description provided for @closeRemoteWindowPrompt.
  ///
  /// In en, this message translates to:
  /// **'Closing this window will disconnect this remote session.'**
  String get closeRemoteWindowPrompt;

  /// No description provided for @closeTheFileTransferWindowAndTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Close the file transfer window and try again.'**
  String get closeTheFileTransferWindowAndTryAgain;

  /// No description provided for @closeTheRemoteWindow.
  ///
  /// In en, this message translates to:
  /// **'Close the remote window?'**
  String get closeTheRemoteWindow;

  /// No description provided for @cloudRelayConnectionTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Cloud relay connection timed out'**
  String get cloudRelayConnectionTimedOut;

  /// No description provided for @cloudRelayOnly.
  ///
  /// In en, this message translates to:
  /// **'Cloud relay only'**
  String get cloudRelayOnly;

  /// No description provided for @code.
  ///
  /// In en, this message translates to:
  /// **'Code: '**
  String get code;

  /// No description provided for @codeConfirmation.
  ///
  /// In en, this message translates to:
  /// **'Code + confirmation'**
  String get codeConfirmation;

  /// No description provided for @commandKeyMapping.
  ///
  /// In en, this message translates to:
  /// **'Command key mapping'**
  String get commandKeyMapping;

  /// No description provided for @compact.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get compact;

  /// No description provided for @completeYourAccountSecuritySetup.
  ///
  /// In en, this message translates to:
  /// **'Complete your account security setup'**
  String get completeYourAccountSecuritySetup;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// No description provided for @confirmBeforeClosingARemoteWindow.
  ///
  /// In en, this message translates to:
  /// **'Confirm before closing a remote window'**
  String get confirmBeforeClosingARemoteWindow;

  /// No description provided for @confirmPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm Password'**
  String get confirmPassword;

  /// No description provided for @confirmPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Confirm password'**
  String get confirmPasswordLabel;

  /// No description provided for @confirmRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Confirm recovery email'**
  String get confirmRecoveryEmail;

  /// No description provided for @confirmSignInOnYourPhone.
  ///
  /// In en, this message translates to:
  /// **'Confirm sign-in on your phone'**
  String get confirmSignInOnYourPhone;

  /// No description provided for @confirmUpload.
  ///
  /// In en, this message translates to:
  /// **'Confirm & Upload'**
  String get confirmUpload;

  /// No description provided for @confirmationTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Confirmation timed out.'**
  String get confirmationTimedOut;

  /// No description provided for @connect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// No description provided for @connectADeviceToAddAMapping.
  ///
  /// In en, this message translates to:
  /// **'Connect a device to add a mapping.'**
  String get connectADeviceToAddAMapping;

  /// No description provided for @connectAsDisplay.
  ///
  /// In en, this message translates to:
  /// **'Connect as display'**
  String get connectAsDisplay;

  /// No description provided for @connectDevice.
  ///
  /// In en, this message translates to:
  /// **'Connect device'**
  String get connectDevice;

  /// No description provided for @connectToADeviceToEnableMappings.
  ///
  /// In en, this message translates to:
  /// **'Connect to a device to enable mappings.'**
  String get connectToADeviceToEnableMappings;

  /// No description provided for @connected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connected;

  /// No description provided for @connectedCount.
  ///
  /// In en, this message translates to:
  /// **'{count} connected'**
  String connectedCount(Object count);

  /// No description provided for @connecting.
  ///
  /// In en, this message translates to:
  /// **' · Connecting…'**
  String get connecting;

  /// No description provided for @connectingLabel.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get connectingLabel;

  /// No description provided for @connectingTo.
  ///
  /// In en, this message translates to:
  /// **'Connecting to {device}...'**
  String connectingTo(Object device);

  /// No description provided for @connectingToTheCloudRelay.
  ///
  /// In en, this message translates to:
  /// **'Connecting to the cloud relay'**
  String get connectingToTheCloudRelay;

  /// No description provided for @connectionException.
  ///
  /// In en, this message translates to:
  /// **'Connection error: {error}'**
  String connectionException(Object error);

  /// No description provided for @connectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Connection Failed'**
  String get connectionFailed;

  /// No description provided for @connectionLost.
  ///
  /// In en, this message translates to:
  /// **'Connection lost'**
  String get connectionLost;

  /// No description provided for @connectionPromptsOff.
  ///
  /// In en, this message translates to:
  /// **'Connection prompts off'**
  String get connectionPromptsOff;

  /// No description provided for @connectionPromptsOn.
  ///
  /// In en, this message translates to:
  /// **'Connection prompts on'**
  String get connectionPromptsOn;

  /// No description provided for @connectionRejectedReason.
  ///
  /// In en, this message translates to:
  /// **'Connection rejected - {reason}'**
  String connectionRejectedReason(Object reason);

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

  /// No description provided for @conservativeNatPunch.
  ///
  /// In en, this message translates to:
  /// **'Conservative NAT Punch'**
  String get conservativeNatPunch;

  /// No description provided for @constantFrameRateHint.
  ///
  /// In en, this message translates to:
  /// **'Send frames at the target rate even when the screen is unchanged.'**
  String get constantFrameRateHint;

  /// No description provided for @contactingTheHost.
  ///
  /// In en, this message translates to:
  /// **'Contacting the host'**
  String get contactingTheHost;

  /// No description provided for @continueLabel.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueLabel;

  /// No description provided for @controlling.
  ///
  /// In en, this message translates to:
  /// **'Controlling'**
  String get controlling;

  /// No description provided for @controlCenter.
  ///
  /// In en, this message translates to:
  /// **'Control Center'**
  String get controlCenter;

  /// No description provided for @controlPartnerDevice.
  ///
  /// In en, this message translates to:
  /// **'Control Partner Device'**
  String get controlPartnerDevice;

  /// No description provided for @controlThisDevice.
  ///
  /// In en, this message translates to:
  /// **'control this device'**
  String get controlThisDevice;

  /// No description provided for @controller.
  ///
  /// In en, this message translates to:
  /// **'Controller'**
  String get controller;

  /// No description provided for @controllerAndHost.
  ///
  /// In en, this message translates to:
  /// **'{controller} is controlling {host}'**
  String controllerAndHost(Object controller, Object host);

  /// No description provided for @controllerBehavior.
  ///
  /// In en, this message translates to:
  /// **'Controller Behavior'**
  String get controllerBehavior;

  /// No description provided for @controllerHostOnly.
  ///
  /// In en, this message translates to:
  /// **'Controller → Host only'**
  String get controllerHostOnly;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied ✓'**
  String get copied;

  /// No description provided for @copyAndPasteBothWays.
  ///
  /// In en, this message translates to:
  /// **'Copy and paste both ways'**
  String get copyAndPasteBothWays;

  /// No description provided for @copyClose.
  ///
  /// In en, this message translates to:
  /// **'Copy & Close'**
  String get copyClose;

  /// No description provided for @copyDeviceId.
  ///
  /// In en, this message translates to:
  /// **'Copy Device ID'**
  String get copyDeviceId;

  /// No description provided for @copySetupKey.
  ///
  /// In en, this message translates to:
  /// **'Copy setup key'**
  String get copySetupKey;

  /// No description provided for @copyShare.
  ///
  /// In en, this message translates to:
  /// **'Copy & Share'**
  String get copyShare;

  /// No description provided for @couldNotChangeThisMacosSetting.
  ///
  /// In en, this message translates to:
  /// **'Could not change this macOS setting.'**
  String get couldNotChangeThisMacosSetting;

  /// No description provided for @couldNotCheckForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Could not check for updates.'**
  String get couldNotCheckForUpdates;

  /// No description provided for @couldNotConnectToCloudRelay.
  ///
  /// In en, this message translates to:
  /// **'Could not connect to Cloud Relay'**
  String get couldNotConnectToCloudRelay;

  /// No description provided for @couldNotConnectToTheRemoteDevice.
  ///
  /// In en, this message translates to:
  /// **'Could not connect to the remote device.'**
  String get couldNotConnectToTheRemoteDevice;

  /// No description provided for @couldNotGenerateQrCode.
  ///
  /// In en, this message translates to:
  /// **'Could not generate QR code.'**
  String get couldNotGenerateQrCode;

  /// No description provided for @couldNotGetTheTwoStepVerificationKey.
  ///
  /// In en, this message translates to:
  /// **'Could not get the two-step verification key.'**
  String get couldNotGetTheTwoStepVerificationKey;

  /// No description provided for @couldNotLoadHistory.
  ///
  /// In en, this message translates to:
  /// **'Could not load history.'**
  String get couldNotLoadHistory;

  /// No description provided for @couldNotLoadTheNativeEngine.
  ///
  /// In en, this message translates to:
  /// **'Could not load the native engine.'**
  String get couldNotLoadTheNativeEngine;

  /// No description provided for @couldNotOpenBrowser.
  ///
  /// In en, this message translates to:
  /// **'Could not open browser.'**
  String get couldNotOpenBrowser;

  /// No description provided for @couldNotOpenFileTransfer.
  ///
  /// In en, this message translates to:
  /// **'Could not open file transfer.'**
  String get couldNotOpenFileTransfer;

  /// No description provided for @couldNotOpenSessionWindow.
  ///
  /// In en, this message translates to:
  /// **'Could not open session window.'**
  String get couldNotOpenSessionWindow;

  /// No description provided for @couldNotOpenSystemSettings.
  ///
  /// In en, this message translates to:
  /// **'Could not open System Settings.'**
  String get couldNotOpenSystemSettings;

  /// No description provided for @couldNotOpenTheFolderPicker.
  ///
  /// In en, this message translates to:
  /// **'Could not open the folder picker.'**
  String get couldNotOpenTheFolderPicker;

  /// No description provided for @couldNotOpenTheLink.
  ///
  /// In en, this message translates to:
  /// **'Could not open the link'**
  String get couldNotOpenTheLink;

  /// No description provided for @couldNotReadAppVersion.
  ///
  /// In en, this message translates to:
  /// **'Could not read app version.'**
  String get couldNotReadAppVersion;

  /// No description provided for @couldNotReadHostPermissionsTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Could not read host permissions. Try again.'**
  String get couldNotReadHostPermissionsTryAgain;

  /// No description provided for @couldNotReadImage.
  ///
  /// In en, this message translates to:
  /// **'Could not read image.'**
  String get couldNotReadImage;

  /// No description provided for @couldNotReadImageChooseADifferentImage.
  ///
  /// In en, this message translates to:
  /// **'Could not read image. Choose a different image.'**
  String get couldNotReadImageChooseADifferentImage;

  /// No description provided for @couldNotSignOutThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Could not sign out this device'**
  String get couldNotSignOutThisDevice;

  /// No description provided for @couldNotStartLinking.
  ///
  /// In en, this message translates to:
  /// **'Could not start linking.'**
  String get couldNotStartLinking;

  /// No description provided for @couldNotStartTheExtendedDisplayStream.
  ///
  /// In en, this message translates to:
  /// **'Could not start the extended display stream.'**
  String get couldNotStartTheExtendedDisplayStream;

  /// No description provided for @couldnTCreateTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t create the login key'**
  String get couldnTCreateTheLoginKey;

  /// No description provided for @couldnTFindTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t find the account'**
  String get couldnTFindTheAccount;

  /// No description provided for @couldnTGetTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t get the login key'**
  String get couldnTGetTheLoginKey;

  /// No description provided for @couldnTLoadLinkedPlatformAccounts.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load linked platform accounts'**
  String get couldnTLoadLinkedPlatformAccounts;

  /// No description provided for @couldnTLoadQuickLaunchApps.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load Quick Launch apps'**
  String get couldnTLoadQuickLaunchApps;

  /// No description provided for @couldnTLoadTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the account'**
  String get couldnTLoadTheAccount;

  /// No description provided for @couldnTLoadTheDeviceList.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the device list'**
  String get couldnTLoadTheDeviceList;

  /// No description provided for @couldnTRemoveTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the login key'**
  String get couldnTRemoveTheLoginKey;

  /// No description provided for @couldnTRemoveTheRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the recovery email'**
  String get couldnTRemoveTheRecoveryEmail;

  /// No description provided for @couldnTSend.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send'**
  String get couldnTSend;

  /// No description provided for @couldnTSendTheCode.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send the code'**
  String get couldnTSendTheCode;

  /// No description provided for @couldnTSetThePassword.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t set the password'**
  String get couldnTSetThePassword;

  /// No description provided for @couldnTStartLinkingPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start linking. Please try again.'**
  String get couldnTStartLinkingPleaseTryAgain;

  /// No description provided for @couldnTStartTheSignInPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start the sign-in. Please try again.'**
  String get couldnTStartTheSignInPleaseTryAgain;

  /// No description provided for @couldnTUnlinkPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t unlink. Please try again.'**
  String get couldnTUnlinkPleaseTryAgain;

  /// No description provided for @couldnTUpdateTheEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the email'**
  String get couldnTUpdateTheEmail;

  /// No description provided for @couldnTUpdateTheProfile.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the profile'**
  String get couldnTUpdateTheProfile;

  /// No description provided for @couldnTUpdateTheRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the recovery email'**
  String get couldnTUpdateTheRecoveryEmail;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @createAccount.
  ///
  /// In en, this message translates to:
  /// **'Create Account'**
  String get createAccount;

  /// No description provided for @cropAvatar.
  ///
  /// In en, this message translates to:
  /// **'Crop Avatar'**
  String get cropAvatar;

  /// No description provided for @cropAvatarReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get cropAvatarReset;

  /// No description provided for @cropAvatarRotate.
  ///
  /// In en, this message translates to:
  /// **'Rotate'**
  String get cropAvatarRotate;

  /// No description provided for @currentEmail.
  ///
  /// In en, this message translates to:
  /// **'Current Email'**
  String get currentEmail;

  /// No description provided for @custom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get custom;

  /// No description provided for @customFrameRate.
  ///
  /// In en, this message translates to:
  /// **'Custom Frame Rate'**
  String get customFrameRate;

  /// No description provided for @customResolution.
  ///
  /// In en, this message translates to:
  /// **'Custom Resolution'**
  String get customResolution;

  /// No description provided for @customResolutionLabel.
  ///
  /// In en, this message translates to:
  /// **'Custom - {width}×{height}'**
  String customResolutionLabel(Object width, Object height);

  /// No description provided for @dPadDown.
  ///
  /// In en, this message translates to:
  /// **'D-Pad Down'**
  String get dPadDown;

  /// No description provided for @dPadLeft.
  ///
  /// In en, this message translates to:
  /// **'D-Pad Left'**
  String get dPadLeft;

  /// No description provided for @dPadRight.
  ///
  /// In en, this message translates to:
  /// **'D-Pad Right'**
  String get dPadRight;

  /// No description provided for @dPadUp.
  ///
  /// In en, this message translates to:
  /// **'D-Pad Up'**
  String get dPadUp;

  /// No description provided for @dailySessionLimit.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached the daily remote-session security threshold. Complete the human verification first.'**
  String get dailySessionLimit;

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @defaultServerName.
  ///
  /// In en, this message translates to:
  /// **'Default server ({server})'**
  String defaultServerName(Object server);

  /// No description provided for @deleteAccount.
  ///
  /// In en, this message translates to:
  /// **'Delete Account'**
  String get deleteAccount;

  /// No description provided for @deleteItemPrompt.
  ///
  /// In en, this message translates to:
  /// **'Delete “{name}”?'**
  String deleteItemPrompt(Object name);

  /// No description provided for @deny.
  ///
  /// In en, this message translates to:
  /// **'Deny'**
  String get deny;

  /// No description provided for @destinationExistsOrFolderChanged.
  ///
  /// In en, this message translates to:
  /// **'Destination exists or folder changed.'**
  String get destinationExistsOrFolderChanged;

  /// No description provided for @destinationFolderChanged.
  ///
  /// In en, this message translates to:
  /// **'Destination folder changed.'**
  String get destinationFolderChanged;

  /// No description provided for @detailsMode.
  ///
  /// In en, this message translates to:
  /// **'Detailed'**
  String get detailsMode;

  /// No description provided for @detectedNetworkAdapter.
  ///
  /// In en, this message translates to:
  /// **'Detected Network Adapter'**
  String get detectedNetworkAdapter;

  /// No description provided for @device.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get device;

  /// No description provided for @deviceAnnotationsSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save. Try again later.'**
  String get deviceAnnotationsSaveFailed;

  /// No description provided for @deviceConfirmationTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Device confirmation timed out'**
  String get deviceConfirmationTimedOut;

  /// No description provided for @deviceDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Device Display Name'**
  String get deviceDisplayName;

  /// No description provided for @deviceFingerprint.
  ///
  /// In en, this message translates to:
  /// **'Fingerprint  {fingerprint}'**
  String deviceFingerprint(Object fingerprint);

  /// No description provided for @deviceId.
  ///
  /// In en, this message translates to:
  /// **'Device ID'**
  String get deviceId;

  /// No description provided for @deviceIdConflictPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Device ID conflict. Please try again.'**
  String get deviceIdConflictPleaseTryAgain;

  /// No description provided for @deviceNameUpdated.
  ///
  /// In en, this message translates to:
  /// **'Device name updated'**
  String get deviceNameUpdated;

  /// No description provided for @deviceNote.
  ///
  /// In en, this message translates to:
  /// **'Device note'**
  String get deviceNote;

  /// No description provided for @deviceOperationFailed.
  ///
  /// In en, this message translates to:
  /// **'Operation failed. Please check the network and target computer status.'**
  String get deviceOperationFailed;

  /// No description provided for @deviceRemoved.
  ///
  /// In en, this message translates to:
  /// **'Device removed'**
  String get deviceRemoved;

  /// No description provided for @deviceSignedOut.
  ///
  /// In en, this message translates to:
  /// **'Device signed out'**
  String get deviceSignedOut;

  /// No description provided for @deviceStatusChangedRefreshAndTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Device status changed. Refresh and try again.'**
  String get deviceStatusChangedRefreshAndTryAgain;

  /// No description provided for @deviceTagBlue.
  ///
  /// In en, this message translates to:
  /// **'Blue'**
  String get deviceTagBlue;

  /// No description provided for @deviceTagColor.
  ///
  /// In en, this message translates to:
  /// **'Tag color'**
  String get deviceTagColor;

  /// No description provided for @deviceTagGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get deviceTagGreen;

  /// No description provided for @deviceTagNone.
  ///
  /// In en, this message translates to:
  /// **'Default color'**
  String get deviceTagNone;

  /// No description provided for @deviceTagOrange.
  ///
  /// In en, this message translates to:
  /// **'Orange'**
  String get deviceTagOrange;

  /// No description provided for @deviceTagPurple.
  ///
  /// In en, this message translates to:
  /// **'Purple'**
  String get deviceTagPurple;

  /// No description provided for @deviceTagRed.
  ///
  /// In en, this message translates to:
  /// **'Red'**
  String get deviceTagRed;

  /// No description provided for @deviceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Device unavailable'**
  String get deviceUnavailable;

  /// No description provided for @devices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get devices;

  /// No description provided for @directAndRelayFailed.
  ///
  /// In en, this message translates to:
  /// **'Connection failed ({directError}, {relayError})'**
  String directAndRelayFailed(Object directError, Object relayError);

  /// No description provided for @directConnectionRetry.
  ///
  /// In en, this message translates to:
  /// **'Retrying direct connection ({attempt}/{total})…'**
  String directConnectionRetry(Object attempt, Object total);

  /// No description provided for @directP2PConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Direct/P2P connection failed'**
  String get directP2PConnectionFailed;

  /// No description provided for @directVideoUdpPacketSize.
  ///
  /// In en, this message translates to:
  /// **'Direct video UDP packet size'**
  String get directVideoUdpPacketSize;

  /// No description provided for @directoryListingExpired.
  ///
  /// In en, this message translates to:
  /// **'The directory changed or the listing expired. Refresh to continue.'**
  String get directoryListingExpired;

  /// No description provided for @disablePrivacyScreen.
  ///
  /// In en, this message translates to:
  /// **'Disable Privacy Screen'**
  String get disablePrivacyScreen;

  /// No description provided for @disabled.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get disabled;

  /// No description provided for @disconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnect;

  /// No description provided for @disconnectAndBlockHint.
  ///
  /// In en, this message translates to:
  /// **'This ends the remote-control session and blocks this account from controlling devices under your account.'**
  String get disconnectAndBlockHint;

  /// No description provided for @disconnectDisplay.
  ///
  /// In en, this message translates to:
  /// **'Disconnect display'**
  String get disconnectDisplay;

  /// No description provided for @disconnectLabel.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnectLabel;

  /// No description provided for @disconnectRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'Disconnect remote control'**
  String get disconnectRemoteControl;

  /// No description provided for @displayAlreadyConnected.
  ///
  /// In en, this message translates to:
  /// **'Display already connected'**
  String get displayAlreadyConnected;

  /// No description provided for @displayAlreadyConnectedLabel.
  ///
  /// In en, this message translates to:
  /// **'“{device}” is already connected as a display'**
  String displayAlreadyConnectedLabel(Object device);

  /// No description provided for @displayDeviceBusy.
  ///
  /// In en, this message translates to:
  /// **'This device is busy and cannot act as a display.'**
  String get displayDeviceBusy;

  /// No description provided for @displayInvitationDeclined.
  ///
  /// In en, this message translates to:
  /// **'Display invitation declined.'**
  String get displayInvitationDeclined;

  /// No description provided for @displayInviteAccepted.
  ///
  /// In en, this message translates to:
  /// **'“{device}” accepted. Connecting display…'**
  String displayInviteAccepted(Object device);

  /// No description provided for @displayInviteFailed.
  ///
  /// In en, this message translates to:
  /// **'Invitation failed – {error}'**
  String displayInviteFailed(Object error);

  /// No description provided for @displayInviteSent.
  ///
  /// In en, this message translates to:
  /// **'Invitation sent to “{device}”. Confirm on the other device…'**
  String displayInviteSent(Object device);

  /// No description provided for @displayMenu.
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get displayMenu;

  /// No description provided for @displayName.
  ///
  /// In en, this message translates to:
  /// **'Display Name'**
  String get displayName;

  /// No description provided for @displayNameChangeCooldown.
  ///
  /// In en, this message translates to:
  /// **'Your display name was changed recently. Try again later.'**
  String get displayNameChangeCooldown;

  /// No description provided for @displayNameRetry.
  ///
  /// In en, this message translates to:
  /// **'Try changing your display name again in {remaining}.'**
  String displayNameRetry(Object remaining);

  /// No description provided for @displaySettings.
  ///
  /// In en, this message translates to:
  /// **'Display settings'**
  String get displaySettings;

  /// No description provided for @download.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download;

  /// No description provided for @downloadComplete.
  ///
  /// In en, this message translates to:
  /// **'Download complete'**
  String get downloadComplete;

  /// No description provided for @downloadIncompleteOrFileAlreadyExists.
  ///
  /// In en, this message translates to:
  /// **'Download incomplete or file already exists'**
  String get downloadIncompleteOrFileAlreadyExists;

  /// No description provided for @dragToRepositionScrollOrSlideToZoom.
  ///
  /// In en, this message translates to:
  /// **'Drag to reposition, scroll or slide to zoom'**
  String get dragToRepositionScrollOrSlideToZoom;

  /// No description provided for @drives.
  ///
  /// In en, this message translates to:
  /// **'Drives'**
  String get drives;

  /// No description provided for @duplicateFilename.
  ///
  /// In en, this message translates to:
  /// **'Duplicate filename'**
  String get duplicateFilename;

  /// No description provided for @durationHours.
  ///
  /// In en, this message translates to:
  /// **'{hours}h'**
  String durationHours(Object hours);

  /// No description provided for @durationHoursMinutes.
  ///
  /// In en, this message translates to:
  /// **'{hours}h {minutes}m'**
  String durationHoursMinutes(Object hours, Object minutes);

  /// No description provided for @durationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes}m'**
  String durationMinutes(Object minutes);

  /// No description provided for @durationMinutesSeconds.
  ///
  /// In en, this message translates to:
  /// **'{minutes}m {seconds}s'**
  String durationMinutesSeconds(Object minutes, Object seconds);

  /// No description provided for @durationSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds}s'**
  String durationSeconds(Object seconds);

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @editDeviceAnnotations.
  ///
  /// In en, this message translates to:
  /// **'Note and color tag'**
  String get editDeviceAnnotations;

  /// No description provided for @editMapping.
  ///
  /// In en, this message translates to:
  /// **'Edit mapping'**
  String get editMapping;

  /// No description provided for @editMappingText.
  ///
  /// In en, this message translates to:
  /// **'Edit mapping text'**
  String get editMappingText;

  /// No description provided for @editText.
  ///
  /// In en, this message translates to:
  /// **'Edit text'**
  String get editText;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @emailAddress.
  ///
  /// In en, this message translates to:
  /// **'Email Address'**
  String get emailAddress;

  /// No description provided for @emailAddressDoesNotMatch.
  ///
  /// In en, this message translates to:
  /// **'Email address does not match.'**
  String get emailAddressDoesNotMatch;

  /// No description provided for @emailChangeCooldown.
  ///
  /// In en, this message translates to:
  /// **'Email can only be changed once every 24 hours; please try again in {remaining}'**
  String emailChangeCooldown(Object remaining);

  /// No description provided for @emailChangeLimit.
  ///
  /// In en, this message translates to:
  /// **'Email can only be changed once every 24 hours; please try again later'**
  String get emailChangeLimit;

  /// No description provided for @emailNotLinked.
  ///
  /// In en, this message translates to:
  /// **'Not linked'**
  String get emailNotLinked;

  /// No description provided for @emailVerificationCode.
  ///
  /// In en, this message translates to:
  /// **'Email Verification Code'**
  String get emailVerificationCode;

  String get emailCodeSpamHint;

  /// No description provided for @enable2Fa.
  ///
  /// In en, this message translates to:
  /// **'Enable 2FA'**
  String get enable2Fa;

  /// No description provided for @enableClipboardFilePastingByDefault.
  ///
  /// In en, this message translates to:
  /// **'Enable clipboard file pasting by default'**
  String get enableClipboardFilePastingByDefault;

  /// No description provided for @enableFixedSecurityCode.
  ///
  /// In en, this message translates to:
  /// **'Enable Fixed security code'**
  String get enableFixedSecurityCode;

  /// No description provided for @enableGamepadMapping.
  ///
  /// In en, this message translates to:
  /// **'Enable mapping {mapping}'**
  String enableGamepadMapping(Object mapping);

  /// No description provided for @enableInput.
  ///
  /// In en, this message translates to:
  /// **'Enable input'**
  String get enableInput;

  /// No description provided for @enableMicrophoneMayPlayOnHost.
  ///
  /// In en, this message translates to:
  /// **'Enable microphone (may play on host)'**
  String get enableMicrophoneMayPlayOnHost;

  /// No description provided for @enablePrivacyScreen.
  ///
  /// In en, this message translates to:
  /// **'Enable Privacy Screen'**
  String get enablePrivacyScreen;

  /// No description provided for @enableSharedClipboardByDefault.
  ///
  /// In en, this message translates to:
  /// **'Enable shared clipboard by default'**
  String get enableSharedClipboardByDefault;

  /// No description provided for @enableTargetFileTransfer.
  ///
  /// In en, this message translates to:
  /// **'Enable standalone file transfer on the target device. If it is on, check that the device and server support transfers while remote control is off.'**
  String get enableTargetFileTransfer;

  /// No description provided for @enableWindowsFileTransfer.
  ///
  /// In en, this message translates to:
  /// **'Enable standalone file transfer in Settings on the Windows host.'**
  String get enableWindowsFileTransfer;

  /// No description provided for @encoderMode.
  ///
  /// In en, this message translates to:
  /// **'Encoder Mode'**
  String get encoderMode;

  /// No description provided for @encodingScaleHint.
  ///
  /// In en, this message translates to:
  /// **'Caps the stream encoding size (scales down proportionally; does not change display resolution)'**
  String get encodingScaleHint;

  /// No description provided for @encodingSizeHint.
  ///
  /// In en, this message translates to:
  /// **'Stream encoding size cap; scales down proportionally without changing the remote display mode'**
  String get encodingSizeHint;

  /// No description provided for @encryptedTransport.
  ///
  /// In en, this message translates to:
  /// **'Encrypted Transport'**
  String get encryptedTransport;

  /// No description provided for @encryptionScopeHint.
  ///
  /// In en, this message translates to:
  /// **'Applies to the main service when encryption is optional. Other sessions remain encrypted.'**
  String get encryptionScopeHint;

  /// No description provided for @engineIsnTReady.
  ///
  /// In en, this message translates to:
  /// **'Engine isn\'t ready'**
  String get engineIsnTReady;

  /// No description provided for @enter065535.
  ///
  /// In en, this message translates to:
  /// **'Enter 0–65535'**
  String get enter065535;

  /// No description provided for @enter6DigitCode.
  ///
  /// In en, this message translates to:
  /// **'Enter 6-digit code'**
  String get enter6DigitCode;

  /// No description provided for @enterAFolderOrApplicationPathExeApp.
  ///
  /// In en, this message translates to:
  /// **'Enter a folder or application path (.exe, .app)'**
  String get enterAFolderOrApplicationPathExeApp;

  /// No description provided for @enterANameAValidHostAndPorts.
  ///
  /// In en, this message translates to:
  /// **'Enter a name, a valid host and ports from 1 to 65535.'**
  String get enterANameAValidHostAndPorts;

  /// No description provided for @enterAValidEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get enterAValidEmailAddress;

  /// No description provided for @enterAnAbsoluteLocalFolderPath.
  ///
  /// In en, this message translates to:
  /// **'Enter an absolute local folder path'**
  String get enterAnAbsoluteLocalFolderPath;

  /// No description provided for @enterAnotherDeviceS9DigitId.
  ///
  /// In en, this message translates to:
  /// **'Enter another device’s 9-digit ID'**
  String get enterAnotherDeviceS9DigitId;

  /// No description provided for @enterAtLeast8Characters.
  ///
  /// In en, this message translates to:
  /// **'Enter at least 8 characters'**
  String get enterAtLeast8Characters;

  /// No description provided for @enterDeviceId.
  ///
  /// In en, this message translates to:
  /// **'Enter Device ID'**
  String get enterDeviceId;

  /// No description provided for @enterEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter email address'**
  String get enterEmailAddress;

  /// No description provided for @enterFpsRange.
  ///
  /// In en, this message translates to:
  /// **'Enter {min}–{max} FPS'**
  String enterFpsRange(Object min, Object max);

  /// No description provided for @enterLoginKeyStartingWithOsmk.
  ///
  /// In en, this message translates to:
  /// **'Enter login key starting with osmk_'**
  String get enterLoginKeyStartingWithOsmk;

  /// No description provided for @enterPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter password'**
  String get enterPassword;

  /// No description provided for @enterRangeFromOne.
  ///
  /// In en, this message translates to:
  /// **'Enter 1–{max}'**
  String enterRangeFromOne(Object max);

  /// No description provided for @enterRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter recovery email'**
  String get enterRecoveryEmail;

  /// No description provided for @enterText.
  ///
  /// In en, this message translates to:
  /// **'Enter text'**
  String get enterText;

  /// No description provided for @enterTextLabel.
  ///
  /// In en, this message translates to:
  /// **'Enter text…'**
  String get enterTextLabel;

  /// No description provided for @enterThe6DigitEmailCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit email code'**
  String get enterThe6DigitEmailCode;

  /// No description provided for @enterTheCodeFromYourAuthenticator.
  ///
  /// In en, this message translates to:
  /// **'Enter the code from your authenticator'**
  String get enterTheCodeFromYourAuthenticator;

  /// No description provided for @enterYourLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Enter your login key'**
  String get enterYourLoginKey;

  /// No description provided for @escReleasesTheMouse.
  ///
  /// In en, this message translates to:
  /// **'Esc releases the mouse'**
  String get escReleasesTheMouse;

  /// No description provided for @establishingADirectConnection.
  ///
  /// In en, this message translates to:
  /// **'Establishing a direct connection'**
  String get establishingADirectConnection;

  /// No description provided for @exitFullscreen.
  ///
  /// In en, this message translates to:
  /// **'Exit Fullscreen'**
  String get exitFullscreen;

  /// No description provided for @exitPrivacyModeShortcut.
  ///
  /// In en, this message translates to:
  /// **'Press ⌃⌥⇧P locally to exit privacy mode and disconnect.'**
  String get exitPrivacyModeShortcut;

  /// No description provided for @extendThisScreen.
  ///
  /// In en, this message translates to:
  /// **'Extend this screen'**
  String get extendThisScreen;

  /// No description provided for @extendedDisplay.
  ///
  /// In en, this message translates to:
  /// **'Extended display'**
  String get extendedDisplay;

  /// No description provided for @extendedDisplayChange.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get extendedDisplayChange;

  /// No description provided for @extendedDisplaySameAccount.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display only works between devices on the same account'**
  String get extendedDisplaySameAccount;

  /// No description provided for @externalQr.
  ///
  /// In en, this message translates to:
  /// **'External QR'**
  String get externalQr;

  /// No description provided for @failedToInitializeTheTransport.
  ///
  /// In en, this message translates to:
  /// **'Failed to initialize the transport'**
  String get failedToInitializeTheTransport;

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

  /// No description provided for @fileAccess.
  ///
  /// In en, this message translates to:
  /// **'File access'**
  String get fileAccess;

  /// No description provided for @fileAccessRevoked.
  ///
  /// In en, this message translates to:
  /// **'File access revoked'**
  String get fileAccessRevoked;

  /// No description provided for @fileAlreadyExistsChooseAnotherLocalFolder.
  ///
  /// In en, this message translates to:
  /// **'File already exists. Choose another local folder.'**
  String get fileAlreadyExistsChooseAnotherLocalFolder;

  /// No description provided for @fileChangedBeforeTransfer.
  ///
  /// In en, this message translates to:
  /// **'File changed before transfer'**
  String get fileChangedBeforeTransfer;

  /// No description provided for @fileChannelConnected.
  ///
  /// In en, this message translates to:
  /// **'File channel connected'**
  String get fileChannelConnected;

  /// No description provided for @fileChannelDisconnected.
  ///
  /// In en, this message translates to:
  /// **'File channel disconnected'**
  String get fileChannelDisconnected;

  /// No description provided for @fileDirectConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not establish a direct P2P connection. File transfer requires P2P.'**
  String get fileDirectConnectionFailed;

  /// No description provided for @fileOperationTimedOut.
  ///
  /// In en, this message translates to:
  /// **'File operation timed out'**
  String get fileOperationTimedOut;

  /// No description provided for @fileProviderSettingsHint.
  ///
  /// In en, this message translates to:
  /// **'Enable Osmium File Provider in Login Items & Extensions for Finder progress.'**
  String get fileProviderSettingsHint;

  /// No description provided for @fileReadyToPaste.
  ///
  /// In en, this message translates to:
  /// **'File ready to paste'**
  String get fileReadyToPaste;

  /// No description provided for @fileSaveConflict.
  ///
  /// In en, this message translates to:
  /// **'Cannot save file. The destination exists or the disk is unavailable.'**
  String get fileSaveConflict;

  /// No description provided for @fileTooLarge.
  ///
  /// In en, this message translates to:
  /// **'File too large'**
  String get fileTooLarge;

  /// No description provided for @fileTransfer.
  ///
  /// In en, this message translates to:
  /// **'File transfer'**
  String get fileTransfer;

  /// No description provided for @fileTransferComplete.
  ///
  /// In en, this message translates to:
  /// **'File transfer complete'**
  String get fileTransferComplete;

  /// No description provided for @fileTransferDisconnected.
  ///
  /// In en, this message translates to:
  /// **'File transfer disconnected'**
  String get fileTransferDisconnected;

  /// No description provided for @fileTransferFailed.
  ///
  /// In en, this message translates to:
  /// **'File transfer failed'**
  String get fileTransferFailed;

  /// No description provided for @fileTransferTitle.
  ///
  /// In en, this message translates to:
  /// **'File transfer · {device}'**
  String fileTransferTitle(Object device);

  /// No description provided for @fixedCodeLengthHint.
  ///
  /// In en, this message translates to:
  /// **'Use at least four characters for the fixed security code.'**
  String get fixedCodeLengthHint;

  /// No description provided for @fixedFrameRate.
  ///
  /// In en, this message translates to:
  /// **'Fixed Frame Rate'**
  String get fixedFrameRate;

  /// No description provided for @fixedSecurityCode.
  ///
  /// In en, this message translates to:
  /// **'Fixed security code'**
  String get fixedSecurityCode;

  /// No description provided for @fixedSecurityCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Fixed security code'**
  String get fixedSecurityCodeLabel;

  /// No description provided for @folderPath.
  ///
  /// In en, this message translates to:
  /// **'Folder path'**
  String get folderPath;

  /// No description provided for @folderUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Folder unavailable'**
  String get folderUnavailable;

  /// No description provided for @frameRateLimit.
  ///
  /// In en, this message translates to:
  /// **'Frame Rate Limit'**
  String get frameRateLimit;

  /// No description provided for @fullControl.
  ///
  /// In en, this message translates to:
  /// **'Full Control'**
  String get fullControl;

  /// No description provided for @fullscreen.
  ///
  /// In en, this message translates to:
  /// **'Fullscreen'**
  String get fullscreen;

  /// No description provided for @fullscreenLabel.
  ///
  /// In en, this message translates to:
  /// **'Fullscreen'**
  String get fullscreenLabel;

  /// No description provided for @gamepadBindingAssigned.
  ///
  /// In en, this message translates to:
  /// **'Bound [{button}] to {target}'**
  String gamepadBindingAssigned(Object button, Object target);

  /// No description provided for @gamepadBindingCleared.
  ///
  /// In en, this message translates to:
  /// **'Cleared binding for [{button}]'**
  String gamepadBindingCleared(Object button);

  /// No description provided for @gamepadListening.
  ///
  /// In en, this message translates to:
  /// **'Listening for [{button}] — press any controller button or move a stick...'**
  String gamepadListening(Object button);

  /// No description provided for @gamepadMapper.
  ///
  /// In en, this message translates to:
  /// **'Gamepad Mapper'**
  String get gamepadMapper;

  /// No description provided for @gamepadTestHint.
  ///
  /// In en, this message translates to:
  /// **'Click any button, D-pad, trigger, or stick on the diagram to customize its binding'**
  String get gamepadTestHint;

  /// No description provided for @general.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get general;

  /// No description provided for @generate.
  ///
  /// In en, this message translates to:
  /// **'Generate'**
  String get generate;

  /// No description provided for @generatedMapping.
  ///
  /// In en, this message translates to:
  /// **'Generated Mapping'**
  String get generatedMapping;

  /// No description provided for @grantAccess.
  ///
  /// In en, this message translates to:
  /// **'Grant access'**
  String get grantAccess;

  /// No description provided for @grantFileAccess.
  ///
  /// In en, this message translates to:
  /// **'Grant file access'**
  String get grantFileAccess;

  /// No description provided for @grantMicrophoneAccess.
  ///
  /// In en, this message translates to:
  /// **'Grant microphone access'**
  String get grantMicrophoneAccess;

  /// No description provided for @granted.
  ///
  /// In en, this message translates to:
  /// **'Granted'**
  String get granted;

  /// No description provided for @guide.
  ///
  /// In en, this message translates to:
  /// **'Guide'**
  String get guide;

  /// No description provided for @hardwareEncoderUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Host hardware encoder is unavailable. Switch to Auto encoding or check GPU drivers'**
  String get hardwareEncoderUnavailable;

  /// No description provided for @hardwareEncoding.
  ///
  /// In en, this message translates to:
  /// **'Hardware encoding'**
  String get hardwareEncoding;

  /// No description provided for @hdrStreaming.
  ///
  /// In en, this message translates to:
  /// **'HDR streaming'**
  String get hdrStreaming;

  /// No description provided for @hdrStreamingHint.
  ///
  /// In en, this message translates to:
  /// **'Stream in 10-bit PQ with automatic tone mapping when the host uses HDR'**
  String get hdrStreamingHint;

  /// No description provided for @hideCode.
  ///
  /// In en, this message translates to:
  /// **'Hide code'**
  String get hideCode;

  /// No description provided for @hidePerformanceStats.
  ///
  /// In en, this message translates to:
  /// **'Hide performance stats'**
  String get hidePerformanceStats;

  /// No description provided for @holdStartForGamepadMouse.
  ///
  /// In en, this message translates to:
  /// **'Hold Start for Gamepad Mouse'**
  String get holdStartForGamepadMouse;

  /// No description provided for @hostCodecUnsupported.
  ///
  /// In en, this message translates to:
  /// **'The host doesn\'t support {codec} mode'**
  String hostCodecUnsupported(Object codec);

  /// No description provided for @hostControllerOnly.
  ///
  /// In en, this message translates to:
  /// **'Host → Controller only'**
  String get hostControllerOnly;

  /// No description provided for @hostDirectVideoUdpPacketSize.
  ///
  /// In en, this message translates to:
  /// **'Host direct video UDP packet size'**
  String get hostDirectVideoUdpPacketSize;

  /// No description provided for @hostEncoderInitFailed.
  ///
  /// In en, this message translates to:
  /// **'The host\'s {codec} encoder failed to start'**
  String hostEncoderInitFailed(Object codec);

  /// No description provided for @hostEncoderStopped.
  ///
  /// In en, this message translates to:
  /// **'The host encoder stopped responding. Reconnect to continue.'**
  String get hostEncoderStopped;

  /// No description provided for @hostEncoderUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The host can\'t start {codec} hardware encoding. Switch codec or use auto.'**
  String hostEncoderUnavailable(Object codec);

  /// No description provided for @hostEncryptionMismatch.
  ///
  /// In en, this message translates to:
  /// **'Encryption setting mismatch: both host and controller must enable or disable encrypted transport'**
  String get hostEncryptionMismatch;

  /// No description provided for @hostEndedTheSession.
  ///
  /// In en, this message translates to:
  /// **'Host ended the session'**
  String get hostEndedTheSession;

  /// No description provided for @hostEngineUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Host engine unavailable.'**
  String get hostEngineUnavailable;

  /// No description provided for @hostPermissionsExpired.
  ///
  /// In en, this message translates to:
  /// **'Host permissions expired. Select “Authorize remote access”.'**
  String get hostPermissionsExpired;

  /// No description provided for @hostScreenCaptureInitializationFailed.
  ///
  /// In en, this message translates to:
  /// **'Host screen capture initialization failed'**
  String get hostScreenCaptureInitializationFailed;

  /// No description provided for @hostTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Host timed out'**
  String get hostTimedOut;

  /// No description provided for @hostTransferPermissionHint.
  ///
  /// In en, this message translates to:
  /// **'Check file transfer permissions in the host’s settings.'**
  String get hostTransferPermissionHint;

  /// No description provided for @hostVideoEncoderInitializationFailed.
  ///
  /// In en, this message translates to:
  /// **'Host video encoder initialization failed'**
  String get hostVideoEncoderInitializationFailed;

  /// No description provided for @hostVirtualAudioDriverIsUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Host virtual audio driver is unavailable'**
  String get hostVirtualAudioDriverIsUnavailable;

  /// No description provided for @hostingRequiresMacos123OrLater.
  ///
  /// In en, this message translates to:
  /// **'Hosting requires macOS 12.3 or later.'**
  String get hostingRequiresMacos123OrLater;

  /// No description provided for @imagesMustBe20MbOrSmaller.
  ///
  /// In en, this message translates to:
  /// **'Images must be 20 MB or smaller.'**
  String get imagesMustBe20MbOrSmaller;

  /// No description provided for @inProgress.
  ///
  /// In en, this message translates to:
  /// **'In Progress'**
  String get inProgress;

  /// No description provided for @inReview.
  ///
  /// In en, this message translates to:
  /// **'In review'**
  String get inReview;

  /// No description provided for @inUse.
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get inUse;

  /// No description provided for @incoming.
  ///
  /// In en, this message translates to:
  /// **'Incoming'**
  String get incoming;

  /// No description provided for @incomingConnectionAlerts.
  ///
  /// In en, this message translates to:
  /// **'Incoming connection alerts'**
  String get incomingConnectionAlerts;

  /// No description provided for @incomingConnectionPrompt.
  ///
  /// In en, this message translates to:
  /// **'“{device}” ({deviceId}) wants to {action}.\nSource IP is {ip}.\n\nAllow this connection?'**
  String incomingConnectionPrompt(
    Object device,
    Object deviceId,
    Object action,
    Object ip,
  );

  /// No description provided for @incomingRemoteControlRequest.
  ///
  /// In en, this message translates to:
  /// **'Incoming Remote Control Request'**
  String get incomingRemoteControlRequest;

  /// No description provided for @incompatibleRemoteVersions.
  ///
  /// In en, this message translates to:
  /// **'The two devices use incompatible Osmium versions. Update Osmium on both devices and try again.'**
  String get incompatibleRemoteVersions;

  /// No description provided for @incorrect2FaCodePleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Incorrect 2FA code. Please try again.'**
  String get incorrect2FaCodePleaseTryAgain;

  /// No description provided for @incorrectAccessCode.
  ///
  /// In en, this message translates to:
  /// **'Incorrect access code'**
  String get incorrectAccessCode;

  /// No description provided for @incorrectCode.
  ///
  /// In en, this message translates to:
  /// **'Incorrect code'**
  String get incorrectCode;

  /// No description provided for @incorrectEmailOrPassword.
  ///
  /// In en, this message translates to:
  /// **'Incorrect email or password'**
  String get incorrectEmailOrPassword;

  /// No description provided for @inputControlNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'The target device has not allowed keyboard and mouse control.'**
  String get inputControlNotAllowed;

  /// No description provided for @interfaceLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get interfaceLanguage;

  /// No description provided for @invalidAccessCode.
  ///
  /// In en, this message translates to:
  /// **'Invalid access code'**
  String get invalidAccessCode;

  /// No description provided for @invalidAuthorizationSession.
  ///
  /// In en, this message translates to:
  /// **'Invalid authorization session'**
  String get invalidAuthorizationSession;

  /// No description provided for @invalidDeviceId.
  ///
  /// In en, this message translates to:
  /// **'Invalid device ID'**
  String get invalidDeviceId;

  /// No description provided for @invalidOrRevokedLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Invalid or revoked login key.'**
  String get invalidOrRevokedLoginKey;

  /// No description provided for @invalidQrSession.
  ///
  /// In en, this message translates to:
  /// **'Invalid QR session'**
  String get invalidQrSession;

  /// No description provided for @invalidResumeRequest.
  ///
  /// In en, this message translates to:
  /// **'Invalid resume request'**
  String get invalidResumeRequest;

  /// No description provided for @invalidServerAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid server address, or leave it empty for the official server'**
  String get invalidServerAddress;

  /// No description provided for @invalidSessionOrAccessDenied.
  ///
  /// In en, this message translates to:
  /// **'Your session is invalid or you can\'t control this device'**
  String get invalidSessionOrAccessDenied;

  /// No description provided for @invalidSignInQrCode.
  ///
  /// In en, this message translates to:
  /// **'The sign-in QR code doesn\'t exist or has expired'**
  String get invalidSignInQrCode;

  /// No description provided for @invertedAxis.
  ///
  /// In en, this message translates to:
  /// **'{axis} (inverted)'**
  String invertedAxis(Object axis);

  /// No description provided for @inviting.
  ///
  /// In en, this message translates to:
  /// **'Inviting…'**
  String get inviting;

  /// No description provided for @itemCount.
  ///
  /// In en, this message translates to:
  /// **'{count} items'**
  String itemCount(Object count);

  /// No description provided for @keyGenerationFailed.
  ///
  /// In en, this message translates to:
  /// **'Key generation failed'**
  String get keyGenerationFailed;

  /// No description provided for @keyNegotiationFailed.
  ///
  /// In en, this message translates to:
  /// **'Key negotiation failed'**
  String get keyNegotiationFailed;

  /// No description provided for @keyboardAndMouse.
  ///
  /// In en, this message translates to:
  /// **'Keyboard and mouse'**
  String get keyboardAndMouse;

  /// No description provided for @keyboardMousePermissionHint.
  ///
  /// In en, this message translates to:
  /// **'Allow both keyboard and mouse control in the system dialog.'**
  String get keyboardMousePermissionHint;

  /// No description provided for @lanAddress.
  ///
  /// In en, this message translates to:
  /// **'Computer’s local IPv4 address'**
  String get lanAddress;

  /// No description provided for @lanAllow.
  ///
  /// In en, this message translates to:
  /// **'Codes match, allow pairing'**
  String get lanAllow;

  /// No description provided for @lanAllowControl.
  ///
  /// In en, this message translates to:
  /// **'Allow devices on this network to control this computer'**
  String get lanAllowControl;

  /// No description provided for @lanAuthorized.
  ///
  /// In en, this message translates to:
  /// **'Authorized controllers'**
  String get lanAuthorized;

  /// No description provided for @lanBusy.
  ///
  /// In en, this message translates to:
  /// **'The device is busy. Try again later.'**
  String get lanBusy;

  /// No description provided for @lanPairingRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Too many pairing requests. Try again shortly.'**
  String get lanPairingRateLimited;

  /// No description provided for @lanInvalidPairingCode.
  ///
  /// In en, this message translates to:
  /// **'This pairing QR code is no longer valid. Scan the current code on the computer.'**
  String get lanInvalidPairingCode;

  /// No description provided for @lanConnected.
  ///
  /// In en, this message translates to:
  /// **'LAN connected'**
  String get lanConnected;

  /// No description provided for @lanConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting directly over the LAN…'**
  String get lanConnecting;

  /// No description provided for @lanControlHint.
  ///
  /// In en, this message translates to:
  /// **'Nearby devices can request pairing. Check the code and allow pairing before they can connect.'**
  String get lanControlHint;

  /// No description provided for @lanDenied.
  ///
  /// In en, this message translates to:
  /// **'The request was declined or pairing was canceled.'**
  String get lanDenied;

  /// No description provided for @lanDirectHint.
  ///
  /// In en, this message translates to:
  /// **'Not found. Try a direct connection.'**
  String get lanDirectHint;

  /// No description provided for @lanDisconnected.
  ///
  /// In en, this message translates to:
  /// **'LAN disconnected'**
  String get lanDisconnected;

  /// No description provided for @lanEnableHostFirst.
  ///
  /// In en, this message translates to:
  /// **'Enable remote control and grant the required system permissions first.'**
  String get lanEnableHostFirst;

  /// No description provided for @lanForgetHint.
  ///
  /// In en, this message translates to:
  /// **'You’ll need to pair again next time.'**
  String get lanForgetHint;

  /// No description provided for @lanFull.
  ///
  /// In en, this message translates to:
  /// **'The pairing list is full. Remove an unused device first.'**
  String get lanFull;

  /// No description provided for @lanHostOnly.
  ///
  /// In en, this message translates to:
  /// **'Can only control this computer'**
  String get lanHostOnly;

  /// No description provided for @lanShowPairingQr.
  ///
  /// In en, this message translates to:
  /// **'Pair a phone by QR code'**
  String get lanShowPairingQr;

  /// No description provided for @lanHidePairingQr.
  ///
  /// In en, this message translates to:
  /// **'Hide QR code'**
  String get lanHidePairingQr;

  /// No description provided for @lanPairingQrHint.
  ///
  /// In en, this message translates to:
  /// **'Scan with Osmium on a phone on the same network. Scanning grants access, so show this code only to trusted devices. It refreshes every minute and expires when used or hidden.'**
  String get lanPairingQrHint;

  /// No description provided for @lanPairingQrNoNetwork.
  ///
  /// In en, this message translates to:
  /// **'No local IPv4 address available. Connect to a local network.'**
  String get lanPairingQrNoNetwork;

  /// No description provided for @lanIdentityMismatch.
  ///
  /// In en, this message translates to:
  /// **'The device certificate does not match. Verify the computer before pairing again.'**
  String get lanIdentityMismatch;

  /// No description provided for @lanIncoming.
  ///
  /// In en, this message translates to:
  /// **'Incoming LAN pairing request'**
  String get lanIncoming;

  /// No description provided for @lanIncomingHint.
  ///
  /// In en, this message translates to:
  /// **'Pairing allows this device to access this computer over the local network. Only allow pairing if both devices show the same code.'**
  String get lanIncomingHint;

  /// No description provided for @lanInvalidAddress.
  ///
  /// In en, this message translates to:
  /// **'Use another device’s private IPv4 address on this network and a port from 1024 to 65535.'**
  String get lanInvalidAddress;

  /// No description provided for @lanMedia.
  ///
  /// In en, this message translates to:
  /// **'Could not establish an encrypted media connection on the LAN.'**
  String get lanMedia;

  /// No description provided for @lanNearbyAndPaired.
  ///
  /// In en, this message translates to:
  /// **'Nearby and paired computers'**
  String get lanNearbyAndPaired;

  /// No description provided for @lanNoPeers.
  ///
  /// In en, this message translates to:
  /// **'No computers found. Enable LAN control on the other computer or enter its local address below.'**
  String get lanNoPeers;

  /// No description provided for @lanNotPaired.
  ///
  /// In en, this message translates to:
  /// **'Not paired'**
  String get lanNotPaired;

  /// No description provided for @lanPair.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get lanPair;

  /// No description provided for @lanPairClosed.
  ///
  /// In en, this message translates to:
  /// **'This host requires manual pairing. Allow new pairings on the computer and retry, or update its client.'**
  String get lanPairClosed;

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

  /// No description provided for @lanReject.
  ///
  /// In en, this message translates to:
  /// **'Cancel pairing'**
  String get lanReject;

  /// No description provided for @lanRevoke.
  ///
  /// In en, this message translates to:
  /// **'Revoke access'**
  String get lanRevoke;

  /// No description provided for @lanRevoked.
  ///
  /// In en, this message translates to:
  /// **'Access was revoked. Forget the old pairing and pair again.'**
  String get lanRevoked;

  /// No description provided for @lanSaved.
  ///
  /// In en, this message translates to:
  /// **'Paired'**
  String get lanSaved;

  /// No description provided for @lanScanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning…'**
  String get lanScanning;

  /// No description provided for @lanSearch.
  ///
  /// In en, this message translates to:
  /// **'Scan again'**
  String get lanSearch;

  /// No description provided for @lanSearchFailed.
  ///
  /// In en, this message translates to:
  /// **'Search failed. Check your network connection and Local Network permission.'**
  String get lanSearchFailed;

  /// No description provided for @lanStorage.
  ///
  /// In en, this message translates to:
  /// **'Unable to read or save pairing information on this device.'**
  String get lanStorage;

  /// No description provided for @lanSuccess.
  ///
  /// In en, this message translates to:
  /// **'Paired successfully'**
  String get lanSuccess;

  /// No description provided for @lanTimeout.
  ///
  /// In en, this message translates to:
  /// **'The LAN connection timed out. Try again.'**
  String get lanTimeout;

  /// No description provided for @lanUnavailable.
  ///
  /// In en, this message translates to:
  /// **'No response. Check the network, local network permission and the computer’s LAN settings.'**
  String get lanUnavailable;

  /// No description provided for @lanVerify.
  ///
  /// In en, this message translates to:
  /// **'Waiting for pairing confirmation'**
  String get lanVerify;

  /// No description provided for @lanVerifyHint.
  ///
  /// In en, this message translates to:
  /// **'Check the code on the other computer and allow pairing there. Cancel if the codes differ.'**
  String get lanVerifyHint;

  /// No description provided for @lanVerifying.
  ///
  /// In en, this message translates to:
  /// **'Verifying LAN device…'**
  String get lanVerifying;

  /// No description provided for @lanWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the paired device to rejoin the network…'**
  String get lanWaiting;

  /// No description provided for @languageName.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageName;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// No description provided for @largeFolderLimit.
  ///
  /// In en, this message translates to:
  /// **'Large folder. Showing up to {count} items.'**
  String largeFolderLimit(Object count);

  /// No description provided for @lastActiveTime.
  ///
  /// In en, this message translates to:
  /// **'Last Active Time'**
  String get lastActiveTime;

  /// No description provided for @lastLoginIp.
  ///
  /// In en, this message translates to:
  /// **'Last Login IP'**
  String get lastLoginIp;

  /// No description provided for @launchAtStartup.
  ///
  /// In en, this message translates to:
  /// **'Launch at Startup'**
  String get launchAtStartup;

  /// No description provided for @launchAtStartupDescription.
  ///
  /// In en, this message translates to:
  /// **'Start Osmium automatically when you sign in.'**
  String get launchAtStartupDescription;

  /// No description provided for @launchExitedEarly.
  ///
  /// In en, this message translates to:
  /// **'The program exited before its window reached the foreground.'**
  String get launchExitedEarly;

  /// No description provided for @launchLocally.
  ///
  /// In en, this message translates to:
  /// **'Launch Locally'**
  String get launchLocally;

  /// No description provided for @launchRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'Launch & Remote Control'**
  String get launchRemoteControl;

  /// No description provided for @launchTargetNotFound.
  ///
  /// In en, this message translates to:
  /// **'No valid application was found at the target path.'**
  String get launchTargetNotFound;

  /// No description provided for @launchVerifying.
  ///
  /// In en, this message translates to:
  /// **'Verifying device status, permissions, and executable...'**
  String get launchVerifying;

  /// No description provided for @launchWaitingForWindow.
  ///
  /// In en, this message translates to:
  /// **'Verified. Starting app and waiting for foreground window...'**
  String get launchWaitingForWindow;

  /// No description provided for @launchWindowTimeout.
  ///
  /// In en, this message translates to:
  /// **'Timed out waiting for the program window to reach the foreground.'**
  String get launchWindowTimeout;

  /// No description provided for @launchingApp.
  ///
  /// In en, this message translates to:
  /// **'Launching {app}'**
  String launchingApp(Object app);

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

  /// No description provided for @layoutIconRejectedBody.
  ///
  /// In en, this message translates to:
  /// **'Your key mapping icon was not approved. The change is not public. Choose a different icon that meets the community guidelines and resubmit your preset.'**
  String get layoutIconRejectedBody;

  /// No description provided for @layoutIconRejectedTitle.
  ///
  /// In en, this message translates to:
  /// **'Key mapping icon not approved'**
  String get layoutIconRejectedTitle;

  /// No description provided for @layoutShareMessageTitle.
  ///
  /// In en, this message translates to:
  /// **'New key layout shared with you'**
  String get layoutShareMessageTitle;

  /// No description provided for @layoutShareSender.
  ///
  /// In en, this message translates to:
  /// **'Sender'**
  String get layoutShareSender;

  /// No description provided for @leftBumperLb.
  ///
  /// In en, this message translates to:
  /// **'Left Bumper LB'**
  String get leftBumperLb;

  /// No description provided for @leftStickClickL3.
  ///
  /// In en, this message translates to:
  /// **'Left Stick Click L3'**
  String get leftStickClickL3;

  /// No description provided for @leftStickXAxis.
  ///
  /// In en, this message translates to:
  /// **'Left Stick X Axis'**
  String get leftStickXAxis;

  /// No description provided for @leftStickYAxis.
  ///
  /// In en, this message translates to:
  /// **'Left Stick Y Axis'**
  String get leftStickYAxis;

  /// No description provided for @leftTriggerLt.
  ///
  /// In en, this message translates to:
  /// **'Left Trigger LT'**
  String get leftTriggerLt;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @limitFrameRateAndBitrate.
  ///
  /// In en, this message translates to:
  /// **'Limit frame rate and bitrate'**
  String get limitFrameRateAndBitrate;

  /// No description provided for @link.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get link;

  /// No description provided for @linkEmail.
  ///
  /// In en, this message translates to:
  /// **'Link Email'**
  String get linkEmail;

  /// No description provided for @linkEmailAndPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Please link an email address and set a login password first'**
  String get linkEmailAndPasswordHint;

  /// No description provided for @linked.
  ///
  /// In en, this message translates to:
  /// **'Linked'**
  String get linked;

  /// No description provided for @linkedAccountsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to load linked accounts right now; please retry'**
  String get linkedAccountsLoadFailed;

  /// No description provided for @linkingIncomplete.
  ///
  /// In en, this message translates to:
  /// **'Linking incomplete'**
  String get linkingIncomplete;

  /// No description provided for @linuxDecoderResolutionLimit.
  ///
  /// In en, this message translates to:
  /// **'Resolution exceeds the Linux decoder limit. Requested {width}×{height}.'**
  String linuxDecoderResolutionLimit(Object width, Object height);

  /// No description provided for @linuxDisplayRequirements.
  ///
  /// In en, this message translates to:
  /// **'Use X11 or a Wayland desktop with a remote desktop portal.'**
  String get linuxDisplayRequirements;

  /// No description provided for @loadMoreCount.
  ///
  /// In en, this message translates to:
  /// **'Load more ({count} shown)'**
  String loadMoreCount(Object count);

  /// No description provided for @loadingApps.
  ///
  /// In en, this message translates to:
  /// **'Loading apps...'**
  String get loadingApps;

  /// No description provided for @loadingLinkedAccounts.
  ///
  /// In en, this message translates to:
  /// **'Loading linked accounts…'**
  String get loadingLinkedAccounts;

  /// No description provided for @local.
  ///
  /// In en, this message translates to:
  /// **'Local'**
  String get local;

  /// No description provided for @localDeviceLabel.
  ///
  /// In en, this message translates to:
  /// **'{device} (local)'**
  String localDeviceLabel(Object device);

  /// No description provided for @localListenerClosed.
  ///
  /// In en, this message translates to:
  /// **'Local listener closed.'**
  String get localListenerClosed;

  /// No description provided for @localListenerFailed.
  ///
  /// In en, this message translates to:
  /// **'Local listener failed.'**
  String get localListenerFailed;

  /// No description provided for @localNetworkDevices.
  ///
  /// In en, this message translates to:
  /// **'Local network devices'**
  String get localNetworkDevices;

  /// No description provided for @localPort.
  ///
  /// In en, this message translates to:
  /// **'Local port'**
  String get localPort;

  /// No description provided for @localPortListenFailed.
  ///
  /// In en, this message translates to:
  /// **'Cannot listen on the local port. Check whether it is in use.'**
  String get localPortListenFailed;

  /// No description provided for @lock.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get lock;

  /// No description provided for @lockAccount.
  ///
  /// In en, this message translates to:
  /// **'Lock Account'**
  String get lockAccount;

  /// No description provided for @lockAppWindowWhileControlled.
  ///
  /// In en, this message translates to:
  /// **'Lock app window while controlled'**
  String get lockAppWindowWhileControlled;

  /// No description provided for @lockLabel.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get lockLabel;

  /// No description provided for @lockMouse.
  ///
  /// In en, this message translates to:
  /// **'Lock mouse'**
  String get lockMouse;

  /// No description provided for @lockOnDisconnectHint.
  ///
  /// In en, this message translates to:
  /// **'Lock this screen when hosting ends. Requires Accessibility permission.'**
  String get lockOnDisconnectHint;

  /// No description provided for @lockScreenAfterAnIncomingStreamEnds.
  ///
  /// In en, this message translates to:
  /// **'Lock screen after an incoming stream ends'**
  String get lockScreenAfterAnIncomingStreamEnds;

  /// No description provided for @locked.
  ///
  /// In en, this message translates to:
  /// **'Locked'**
  String get locked;

  /// No description provided for @loggedInDevices.
  ///
  /// In en, this message translates to:
  /// **'Logged-in Devices'**
  String get loggedInDevices;

  /// No description provided for @loginHistoryPastYear.
  ///
  /// In en, this message translates to:
  /// **'Login history (past year)'**
  String get loginHistoryPastYear;

  /// No description provided for @loginKey.
  ///
  /// In en, this message translates to:
  /// **'Login Key'**
  String get loginKey;

  /// No description provided for @loginPassword.
  ///
  /// In en, this message translates to:
  /// **'Login Password'**
  String get loginPassword;

  /// No description provided for @loginPasswordAlreadySet.
  ///
  /// In en, this message translates to:
  /// **'A login password is already set for this account'**
  String get loginPasswordAlreadySet;

  /// No description provided for @manageBlacklist.
  ///
  /// In en, this message translates to:
  /// **'Manage Blacklist'**
  String get manageBlacklist;

  /// No description provided for @manageKeys.
  ///
  /// In en, this message translates to:
  /// **'Manage Keys'**
  String get manageKeys;

  /// No description provided for @manualOnly.
  ///
  /// In en, this message translates to:
  /// **'Manual Only'**
  String get manualOnly;

  /// No description provided for @mappingPairHint.
  ///
  /// In en, this message translates to:
  /// **'Separate output:input pairs with commas. Each output must be unique.'**
  String get mappingPairHint;

  /// No description provided for @maximumCaptureFrameRate.
  ///
  /// In en, this message translates to:
  /// **'Maximum capture frame rate'**
  String get maximumCaptureFrameRate;

  /// No description provided for @maximumCaptureResolution.
  ///
  /// In en, this message translates to:
  /// **'Maximum capture resolution'**
  String get maximumCaptureResolution;

  /// No description provided for @maximumLimitOf10LoginKeysReached.
  ///
  /// In en, this message translates to:
  /// **'Maximum limit of 10 login keys reached.'**
  String get maximumLimitOf10LoginKeysReached;

  /// No description provided for @maximumQuickLaunchAppLimitReached100Apps.
  ///
  /// In en, this message translates to:
  /// **'Maximum Quick Launch app limit reached (100 apps).'**
  String get maximumQuickLaunchAppLimitReached100Apps;

  /// No description provided for @maximumVideoBitrate.
  ///
  /// In en, this message translates to:
  /// **'Maximum video bitrate'**
  String get maximumVideoBitrate;

  /// No description provided for @menuStart.
  ///
  /// In en, this message translates to:
  /// **'Menu / Start'**
  String get menuStart;

  /// No description provided for @messageCenter.
  ///
  /// In en, this message translates to:
  /// **'Message center'**
  String get messageCenter;

  /// No description provided for @messageCenterDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete message'**
  String get messageCenterDelete;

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

  /// No description provided for @messageCenterDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Permanently delete this message?'**
  String get messageCenterDeleteTitle;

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

  /// No description provided for @messageCenterMarkAllRead.
  ///
  /// In en, this message translates to:
  /// **'Mark all as read'**
  String get messageCenterMarkAllRead;

  /// No description provided for @messageCenterMore.
  ///
  /// In en, this message translates to:
  /// **'Load more'**
  String get messageCenterMore;

  /// No description provided for @messageNoEmail.
  ///
  /// In en, this message translates to:
  /// **'No email linked'**
  String get messageNoEmail;

  /// No description provided for @microphone.
  ///
  /// In en, this message translates to:
  /// **'Microphone'**
  String get microphone;

  /// No description provided for @microphonePassthrough.
  ///
  /// In en, this message translates to:
  /// **'Microphone passthrough'**
  String get microphonePassthrough;

  /// No description provided for @min4Characters.
  ///
  /// In en, this message translates to:
  /// **'Min 4 characters'**
  String get min4Characters;

  /// No description provided for @missingLoginCredentials.
  ///
  /// In en, this message translates to:
  /// **'Missing login credentials'**
  String get missingLoginCredentials;

  /// No description provided for @missingSignInCredentialsPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Missing sign-in credentials. Please try again.'**
  String get missingSignInCredentialsPleaseTryAgain;

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @mouseInput.
  ///
  /// In en, this message translates to:
  /// **'Mouse & Input'**
  String get mouseInput;

  /// No description provided for @multiControllerSupport.
  ///
  /// In en, this message translates to:
  /// **'Multi-Controller Support'**
  String get multiControllerSupport;

  /// No description provided for @muteHostFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to mute host speakers via virtual audio. Please retry'**
  String get muteHostFailed;

  /// No description provided for @muteHostSpeakers.
  ///
  /// In en, this message translates to:
  /// **'Mute host speakers'**
  String get muteHostSpeakers;

  /// No description provided for @muteHostSpeakersOnConnection.
  ///
  /// In en, this message translates to:
  /// **'Mute host speakers on connection'**
  String get muteHostSpeakersOnConnection;

  /// No description provided for @muteWhenUnfocused.
  ///
  /// In en, this message translates to:
  /// **'Mute when unfocused'**
  String get muteWhenUnfocused;

  /// No description provided for @muted.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get muted;

  /// No description provided for @mutedLabel.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get mutedLabel;

  /// No description provided for @myDevice.
  ///
  /// In en, this message translates to:
  /// **'My Device'**
  String get myDevice;

  /// No description provided for @myDevices.
  ///
  /// In en, this message translates to:
  /// **'My Devices'**
  String get myDevices;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @navigationBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get navigationBack;

  /// No description provided for @network.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get network;

  /// No description provided for @networkOsd.
  ///
  /// In en, this message translates to:
  /// **'Network Monitor'**
  String get networkOsd;

  /// No description provided for @networkOsdLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get networkOsdLarge;

  /// No description provided for @networkOsdMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get networkOsdMedium;

  /// No description provided for @networkOsdSize.
  ///
  /// In en, this message translates to:
  /// **'Network Monitor Size'**
  String get networkOsdSize;

  /// No description provided for @networkOsdSmall.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get networkOsdSmall;

  /// No description provided for @networkOsdTitle.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get networkOsdTitle;

  String osdSignalProtocol(String protocol);

  String osdRelayProtocol(String protocol);

  /// No description provided for @osdLossPercent.
  ///
  /// In en, this message translates to:
  /// **'Loss {percent}%'**
  String osdLossPercent(Object percent);

  /// No description provided for @osdPositionLocked.
  ///
  /// In en, this message translates to:
  /// **'Lock Overlay Position'**
  String get osdPositionLocked;

  /// No description provided for @osdPositionReset.
  ///
  /// In en, this message translates to:
  /// **'Reset Overlay Position'**
  String get osdPositionReset;

  /// No description provided for @performanceOverlay.
  ///
  /// In en, this message translates to:
  /// **'Performance Overlay'**
  String get performanceOverlay;

  /// No description provided for @networkAdapterWakeEnvironment.
  ///
  /// In en, this message translates to:
  /// **'Network Adapter & Wake Environment'**
  String get networkAdapterWakeEnvironment;

  /// No description provided for @networkException.
  ///
  /// In en, this message translates to:
  /// **'Network error: {error}'**
  String networkException(Object error);

  /// No description provided for @networkInterrupted.
  ///
  /// In en, this message translates to:
  /// **'Network connection interrupted'**
  String get networkInterrupted;

  /// No description provided for @networkReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Network connection interrupted. Reconnecting…'**
  String get networkReconnecting;

  /// No description provided for @newLoginKey.
  ///
  /// In en, this message translates to:
  /// **'New login key'**
  String get newLoginKey;

  /// No description provided for @newPassword.
  ///
  /// In en, this message translates to:
  /// **'New password'**
  String get newPassword;

  /// No description provided for @newPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'New Password'**
  String get newPasswordLabel;

  /// No description provided for @newVersionAvailable.
  ///
  /// In en, this message translates to:
  /// **'New version {version} available'**
  String newVersionAvailable(Object version);

  /// No description provided for @noAccountFoundForThisEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'No account found for this email address'**
  String get noAccountFoundForThisEmailAddress;

  /// No description provided for @noAppsAddedYet.
  ///
  /// In en, this message translates to:
  /// **'No apps added yet'**
  String get noAppsAddedYet;

  /// No description provided for @noControllerDetected.
  ///
  /// In en, this message translates to:
  /// **'No controller detected'**
  String get noControllerDetected;

  /// No description provided for @noDisplaysAvailable.
  ///
  /// In en, this message translates to:
  /// **'No displays available'**
  String get noDisplaysAvailable;

  /// No description provided for @noDownloadLinkAvailable.
  ///
  /// In en, this message translates to:
  /// **'No download link available.'**
  String get noDownloadLinkAvailable;

  /// No description provided for @noFoldersAvailable.
  ///
  /// In en, this message translates to:
  /// **'No folders available.'**
  String get noFoldersAvailable;

  /// No description provided for @noLoginKeys.
  ///
  /// In en, this message translates to:
  /// **'No login keys'**
  String get noLoginKeys;

  /// No description provided for @noLoginRecordsInThePastYear.
  ///
  /// In en, this message translates to:
  /// **'No login records in the past year'**
  String get noLoginRecordsInThePastYear;

  /// No description provided for @noRecentConnections.
  ///
  /// In en, this message translates to:
  /// **'No recent connections'**
  String get noRecentConnections;

  /// No description provided for @noRecoveryEmailSet.
  ///
  /// In en, this message translates to:
  /// **'No recovery email set.'**
  String get noRecoveryEmailSet;

  /// No description provided for @noRemoteControlRecordsInThePastYear.
  ///
  /// In en, this message translates to:
  /// **'No remote control records in the past year'**
  String get noRemoteControlRecordsInThePastYear;

  /// No description provided for @noVideoReceived.
  ///
  /// In en, this message translates to:
  /// **'No video received. Check your connection or change the codec.'**
  String get noVideoReceived;

  /// No description provided for @notConnectedToSignalingYetTryAgainShortly.
  ///
  /// In en, this message translates to:
  /// **'Not connected to signaling yet. Try again shortly.'**
  String get notConnectedToSignalingYetTryAgainShortly;

  /// No description provided for @notGranted.
  ///
  /// In en, this message translates to:
  /// **'Not granted'**
  String get notGranted;

  /// No description provided for @notLinked.
  ///
  /// In en, this message translates to:
  /// **'Not linked'**
  String get notLinked;

  /// No description provided for @notSet.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get notSet;

  /// No description provided for @notSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Not Signed In'**
  String get notSignedIn;

  /// No description provided for @notSignedInLabel.
  ///
  /// In en, this message translates to:
  /// **'Not signed in'**
  String get notSignedInLabel;

  /// No description provided for @noteCharacterLimit.
  ///
  /// In en, this message translates to:
  /// **'The note can contain up to {max} characters'**
  String noteCharacterLimit(Object max);

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @offLabel.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get offLabel;

  /// No description provided for @offline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offline;

  /// No description provided for @onStartupAndAfterSessions.
  ///
  /// In en, this message translates to:
  /// **'On startup and after sessions'**
  String get onStartupAndAfterSessions;

  /// No description provided for @onTheMacHostChooseAFolderUnder.
  ///
  /// In en, this message translates to:
  /// **'On the Mac host, choose a folder under Capture & Security → File Access and turn on standalone file transfer.'**
  String get onTheMacHostChooseAFolderUnder;

  /// No description provided for @online.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get online;

  /// No description provided for @onlyRegularFilesCanBeUploaded.
  ///
  /// In en, this message translates to:
  /// **'Only regular files can be uploaded.'**
  String get onlyRegularFilesCanBeUploaded;

  /// No description provided for @open.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get open;

  /// No description provided for @openLabel.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get openLabel;

  /// No description provided for @openRemoteAssist.
  ///
  /// In en, this message translates to:
  /// **'Open Remote Assist'**
  String get openRemoteAssist;

  /// No description provided for @openSystemSettings.
  ///
  /// In en, this message translates to:
  /// **'Open System Settings'**
  String get openSystemSettings;

  /// No description provided for @openVerificationPage.
  ///
  /// In en, this message translates to:
  /// **'Open verification page'**
  String get openVerificationPage;

  /// No description provided for @operatingSystem.
  ///
  /// In en, this message translates to:
  /// **'Operating System'**
  String get operatingSystem;

  /// No description provided for @operationFailed.
  ///
  /// In en, this message translates to:
  /// **'Operation failed'**
  String get operationFailed;

  /// No description provided for @option0ForAuto.
  ///
  /// In en, this message translates to:
  /// **'0 for auto'**
  String get option0ForAuto;

  /// No description provided for @option2FaSessionExpiredPleaseSignInAgain.
  ///
  /// In en, this message translates to:
  /// **'2FA session expired. Please sign in again.'**
  String get option2FaSessionExpiredPleaseSignInAgain;

  /// No description provided for @option6DigitCode.
  ///
  /// In en, this message translates to:
  /// **'6-Digit Code'**
  String get option6DigitCode;

  /// No description provided for @option6DigitVerificationCode.
  ///
  /// In en, this message translates to:
  /// **'6-digit verification code'**
  String get option6DigitVerificationCode;

  /// No description provided for @orContinueWith.
  ///
  /// In en, this message translates to:
  /// **'Or continue with'**
  String get orContinueWith;

  /// No description provided for @outgoing.
  ///
  /// In en, this message translates to:
  /// **'Outgoing'**
  String get outgoing;

  /// No description provided for @p2PDirect.
  ///
  /// In en, this message translates to:
  /// **'P2P direct'**
  String get p2PDirect;

  /// No description provided for @parentFolder.
  ///
  /// In en, this message translates to:
  /// **'Parent folder'**
  String get parentFolder;

  /// No description provided for @partialFileExpired.
  ///
  /// In en, this message translates to:
  /// **'The temporary file has expired'**
  String get partialFileExpired;

  /// No description provided for @partnerDeviceId.
  ///
  /// In en, this message translates to:
  /// **'Partner Device ID'**
  String get partnerDeviceId;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @passwordLabel.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get passwordLabel;

  /// No description provided for @passwordMatchesAccount.
  ///
  /// In en, this message translates to:
  /// **'Password cannot match your username or email address'**
  String get passwordMatchesAccount;

  /// No description provided for @passwordMustBeBetween8And128Characters.
  ///
  /// In en, this message translates to:
  /// **'Password must be between 8 and 128 characters'**
  String get passwordMustBeBetween8And128Characters;

  /// No description provided for @passwordResetCooldown.
  ///
  /// In en, this message translates to:
  /// **'Password can only be reset once every 24 hours; please try again in {remaining}'**
  String passwordResetCooldown(Object remaining);

  /// No description provided for @passwordResetFailed.
  ///
  /// In en, this message translates to:
  /// **'Password reset failed'**
  String get passwordResetFailed;

  /// No description provided for @passwordResetLimit.
  ///
  /// In en, this message translates to:
  /// **'Password can only be reset once every 24 hours; please try again later'**
  String get passwordResetLimit;

  /// No description provided for @passwordResetSuccess.
  ///
  /// In en, this message translates to:
  /// **'Password reset successfully; please sign in with your new password'**
  String get passwordResetSuccess;

  /// No description provided for @passwordsDoNotMatch.
  ///
  /// In en, this message translates to:
  /// **'Passwords do not match'**
  String get passwordsDoNotMatch;

  /// No description provided for @passwordsDoNotMatchLabel.
  ///
  /// In en, this message translates to:
  /// **'Passwords do not match'**
  String get passwordsDoNotMatchLabel;

  /// No description provided for @pasteFilesInFinder.
  ///
  /// In en, this message translates to:
  /// **'Paste files in Finder'**
  String get pasteFilesInFinder;

  /// No description provided for @peerResponseTimeout.
  ///
  /// In en, this message translates to:
  /// **'Timed out waiting for the remote device to respond.'**
  String get peerResponseTimeout;

  /// No description provided for @permanentlyDeleteAccount.
  ///
  /// In en, this message translates to:
  /// **'Permanently delete account?'**
  String get permanentlyDeleteAccount;

  /// No description provided for @physicalKeyboardShortcutsEnabled.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get physicalKeyboardShortcutsEnabled;

  /// No description provided for @pickExecutable.
  ///
  /// In en, this message translates to:
  /// **'Multiple executables found in this folder. Pick one to use:'**
  String get pickExecutable;

  /// No description provided for @playHostAudio.
  ///
  /// In en, this message translates to:
  /// **'Play host audio'**
  String get playHostAudio;

  /// No description provided for @playMicrophoneAudioOnHost.
  ///
  /// In en, this message translates to:
  /// **'Play microphone audio on host'**
  String get playMicrophoneAudioOnHost;

  /// No description provided for @pleaseEnterAValidEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'Please enter a valid email address'**
  String get pleaseEnterAValidEmailAddress;

  /// No description provided for @pleaseEnterAValidUsername.
  ///
  /// In en, this message translates to:
  /// **'Please enter a valid username'**
  String get pleaseEnterAValidUsername;

  /// No description provided for @pleaseEnterThe6DigitAuthenticatorCode.
  ///
  /// In en, this message translates to:
  /// **'Please enter the 6-digit authenticator code.'**
  String get pleaseEnterThe6DigitAuthenticatorCode;

  /// No description provided for @pleaseLinkAnEmailAddressFirst.
  ///
  /// In en, this message translates to:
  /// **'Please link an email address first'**
  String get pleaseLinkAnEmailAddressFirst;

  /// No description provided for @portAccessPrompt.
  ///
  /// In en, this message translates to:
  /// **'{device} is requesting access to {target} through this computer.'**
  String portAccessPrompt(Object device, Object target);

  /// No description provided for @portEnabled.
  ///
  /// In en, this message translates to:
  /// **'Enabled'**
  String get portEnabled;

  /// No description provided for @portMapping.
  ///
  /// In en, this message translates to:
  /// **'Port Mapping'**
  String get portMapping;

  /// No description provided for @portMappingRequirements.
  ///
  /// In en, this message translates to:
  /// **'Mappings require an encrypted remote session with input enabled.'**
  String get portMappingRequirements;

  /// No description provided for @portMappingUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The remote device cannot enable this mapping right now.'**
  String get portMappingUnavailable;

  /// No description provided for @portMappingUnsupported.
  ///
  /// In en, this message translates to:
  /// **'The peer does not support port mapping or the transport is unavailable.'**
  String get portMappingUnsupported;

  /// No description provided for @portPending.
  ///
  /// In en, this message translates to:
  /// **'Pending approval'**
  String get portPending;

  /// No description provided for @portRuleAlreadyExists.
  ///
  /// In en, this message translates to:
  /// **'This device already has a rule for that local port.'**
  String get portRuleAlreadyExists;

  /// No description provided for @powerCommandRateLimit.
  ///
  /// In en, this message translates to:
  /// **'Power command sent too frequently; please wait a few seconds'**
  String get powerCommandRateLimit;

  /// No description provided for @powerRestart.
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get powerRestart;

  /// No description provided for @powerTargetOffline.
  ///
  /// In en, this message translates to:
  /// **'The target PC is offline, so it can\'t be shut down or restarted'**
  String get powerTargetOffline;

  /// No description provided for @preferredDisplay.
  ///
  /// In en, this message translates to:
  /// **'Preferred Display'**
  String get preferredDisplay;

  /// No description provided for @preparingFileTransfer.
  ///
  /// In en, this message translates to:
  /// **'Preparing file transfer…'**
  String get preparingFileTransfer;

  /// No description provided for @preparingRemoteConnection.
  ///
  /// In en, this message translates to:
  /// **'Preparing remote connection…'**
  String get preparingRemoteConnection;

  /// No description provided for @preventSleepWhileStreaming.
  ///
  /// In en, this message translates to:
  /// **'Prevent sleep while streaming'**
  String get preventSleepWhileStreaming;

  /// No description provided for @nativeDisplayResolution.
  ///
  /// In en, this message translates to:
  /// **'Native {width}×{height} @ {refreshRate}Hz'**
  String nativeDisplayResolution(
    Object width,
    Object height,
    Object refreshRate,
  );

  /// No description provided for @primary.
  ///
  /// In en, this message translates to:
  /// **' (Primary)'**
  String get primary;

  /// No description provided for @primaryDisplay.
  ///
  /// In en, this message translates to:
  /// **'Primary Display'**
  String get primaryDisplay;

  /// No description provided for @privacyScreen.
  ///
  /// In en, this message translates to:
  /// **'Privacy screen'**
  String get privacyScreen;

  /// No description provided for @privacyScreenWallpaper.
  ///
  /// In en, this message translates to:
  /// **'Privacy Screen Wallpaper'**
  String get privacyScreenWallpaper;

  /// No description provided for @probingForADirectConnection.
  ///
  /// In en, this message translates to:
  /// **'Probing for a direct connection'**
  String get probingForADirectConnection;

  /// No description provided for @profileSecurity.
  ///
  /// In en, this message translates to:
  /// **'Profile & Security'**
  String get profileSecurity;

  /// No description provided for @profileUpdated.
  ///
  /// In en, this message translates to:
  /// **'Profile updated'**
  String get profileUpdated;

  /// No description provided for @qr.
  ///
  /// In en, this message translates to:
  /// **'QR'**
  String get qr;

  /// No description provided for @qrCodeExpired.
  ///
  /// In en, this message translates to:
  /// **'QR code expired'**
  String get qrCodeExpired;

  /// No description provided for @qrCodeExpiredLabel.
  ///
  /// In en, this message translates to:
  /// **'The QR code expired. Refresh it on the PC and scan again.'**
  String get qrCodeExpiredLabel;

  /// No description provided for @qrCodeSignIn.
  ///
  /// In en, this message translates to:
  /// **'QR Code Sign-In'**
  String get qrCodeSignIn;

  /// No description provided for @qrCodeSignatureCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'QR code signature check failed'**
  String get qrCodeSignatureCheckFailed;

  /// No description provided for @qrSignInFailedRefreshTheCode.
  ///
  /// In en, this message translates to:
  /// **'QR sign-in failed. Refresh the code.'**
  String get qrSignInFailedRefreshTheCode;

  /// No description provided for @qrSignInHint.
  ///
  /// In en, this message translates to:
  /// **'Open Osmium on a phone or tablet signed in to this account and make sure it is online.'**
  String get qrSignInHint;

  /// No description provided for @qrSignInLocked.
  ///
  /// In en, this message translates to:
  /// **'The account is locked, so QR sign-in can\'t be authorized'**
  String get qrSignInLocked;

  /// No description provided for @quality.
  ///
  /// In en, this message translates to:
  /// **'Quality'**
  String get quality;

  /// No description provided for @quickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Quick Launch'**
  String get quickLaunch;

  /// No description provided for @quickLaunchFailed.
  ///
  /// In en, this message translates to:
  /// **'Launch failed. Check your network and the target PC, then try again.'**
  String get quickLaunchFailed;

  /// No description provided for @quickLaunchIsDisabledOnTheTargetComputer.
  ///
  /// In en, this message translates to:
  /// **'Quick Launch is disabled on the target computer.'**
  String get quickLaunchIsDisabledOnTheTargetComputer;

  /// No description provided for @quickLaunchNoDevices.
  ///
  /// In en, this message translates to:
  /// **'No online same-account computers have Quick Launch enabled yet. Enable \"Allow Quick Launch\" above or in Settings on your target PC first.'**
  String get quickLaunchNoDevices;

  /// No description provided for @quickLaunchSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account before using Quick Launch'**
  String get quickLaunchSignIn;

  /// No description provided for @reEnterPassword.
  ///
  /// In en, this message translates to:
  /// **'Re-enter password'**
  String get reEnterPassword;

  /// No description provided for @received.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get received;

  /// No description provided for @receivedFilesCount.
  ///
  /// In en, this message translates to:
  /// **'Received {count} files'**
  String receivedFilesCount(Object count);

  /// No description provided for @receiverFailedToSaveFile.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t save the file'**
  String get receiverFailedToSaveFile;

  /// No description provided for @recentConnections.
  ///
  /// In en, this message translates to:
  /// **'Recent Connections'**
  String get recentConnections;

  /// No description provided for @recommendedBitrate.
  ///
  /// In en, this message translates to:
  /// **'Recommended {mbps} Mbps'**
  String recommendedBitrate(Object mbps);

  /// No description provided for @reconnectCooldown.
  ///
  /// In en, this message translates to:
  /// **'Please wait {seconds}s before connecting again'**
  String reconnectCooldown(Object seconds);

  /// No description provided for @reconnectDevice.
  ///
  /// In en, this message translates to:
  /// **'Reconnect Device'**
  String get reconnectDevice;

  /// No description provided for @recoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Recovery Email'**
  String get recoveryEmail;

  /// No description provided for @recoveryEmailChangeLimit.
  ///
  /// In en, this message translates to:
  /// **'Recovery email can only be changed once every 24 hours.'**
  String get recoveryEmailChangeLimit;

  /// No description provided for @recoveryEmailCode.
  ///
  /// In en, this message translates to:
  /// **'Recovery email code'**
  String get recoveryEmailCode;

  /// No description provided for @recoveryEmailMustDifferFromPrimaryEmail.
  ///
  /// In en, this message translates to:
  /// **'Recovery email must differ from primary email.'**
  String get recoveryEmailMustDifferFromPrimaryEmail;

  /// No description provided for @recoveryEmailRetry.
  ///
  /// In en, this message translates to:
  /// **'Try changing recovery email again in {remaining}.'**
  String recoveryEmailRetry(Object remaining);

  /// No description provided for @reduceProbeTrafficHint.
  ///
  /// In en, this message translates to:
  /// **'Turn on when the router drops or stutters; lowers P2P probe concurrency'**
  String get reduceProbeTrafficHint;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @refreshCode.
  ///
  /// In en, this message translates to:
  /// **'Refresh code'**
  String get refreshCode;

  /// No description provided for @refreshDevicesAfterFailure.
  ///
  /// In en, this message translates to:
  /// **'The action failed. Refresh the device list and try again.'**
  String get refreshDevicesAfterFailure;

  /// No description provided for @refreshFolder.
  ///
  /// In en, this message translates to:
  /// **'Refresh folder'**
  String get refreshFolder;

  /// No description provided for @refreshLabel.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refreshLabel;

  /// No description provided for @refreshRemoteFolderHint.
  ///
  /// In en, this message translates to:
  /// **'Remote folder changed or list invalid. Refresh to continue.'**
  String get refreshRemoteFolderHint;

  /// No description provided for @refreshingSignInState.
  ///
  /// In en, this message translates to:
  /// **'Refreshing sign-in state'**
  String get refreshingSignInState;

  /// No description provided for @registerSignIn.
  ///
  /// In en, this message translates to:
  /// **'Register & Sign In'**
  String get registerSignIn;

  /// No description provided for @relay.
  ///
  /// In en, this message translates to:
  /// **'Relay'**
  String get relay;

  /// No description provided for @relayQueuePosition.
  ///
  /// In en, this message translates to:
  /// **'The relay is busy. You are #{position} in a queue of {total}.'**
  String relayQueuePosition(Object position, Object total);

  /// No description provided for @releaseMouse.
  ///
  /// In en, this message translates to:
  /// **'Release mouse'**
  String get releaseMouse;

  /// No description provided for @rememberRemoteAccessPermission.
  ///
  /// In en, this message translates to:
  /// **'Remember remote access permission'**
  String get rememberRemoteAccessPermission;

  /// No description provided for @remoteAccessUnavailableCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Remote access unavailable. Check again.'**
  String get remoteAccessUnavailableCheckAgain;

  /// No description provided for @remoteAssist.
  ///
  /// In en, this message translates to:
  /// **'Remote Assist'**
  String get remoteAssist;

  /// No description provided for @remoteClipboardUnchanged.
  ///
  /// In en, this message translates to:
  /// **'Remote clipboard unchanged'**
  String get remoteClipboardUnchanged;

  /// No description provided for @remoteCommandSent.
  ///
  /// In en, this message translates to:
  /// **'Sent {command} command'**
  String remoteCommandSent(Object command);

  /// No description provided for @remoteControl.
  ///
  /// In en, this message translates to:
  /// **'Remote Control'**
  String get remoteControl;

  /// No description provided for @remoteControlBlacklist.
  ///
  /// In en, this message translates to:
  /// **'Remote Control Blacklist'**
  String get remoteControlBlacklist;

  /// No description provided for @remoteControlDisabled.
  ///
  /// In en, this message translates to:
  /// **'Remote control is disabled on the target computer.'**
  String get remoteControlDisabled;

  /// No description provided for @remoteDevice.
  ///
  /// In en, this message translates to:
  /// **'Remote Device'**
  String get remoteDevice;

  /// No description provided for @remoteDirectoryMissing.
  ///
  /// In en, this message translates to:
  /// **'The specified directory does not exist on the target computer.'**
  String get remoteDirectoryMissing;

  /// No description provided for @remoteFileLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Remote file limit reached'**
  String get remoteFileLimitReached;

  /// No description provided for @remoteHistoryPastYear.
  ///
  /// In en, this message translates to:
  /// **'Remote history (past year)'**
  String get remoteHistoryPastYear;

  /// No description provided for @remotePermissionsRequired.
  ///
  /// In en, this message translates to:
  /// **'Authorize remote access ({count} needed · {permissions})'**
  String remotePermissionsRequired(Object count, Object permissions);

  /// No description provided for @remotePower.
  ///
  /// In en, this message translates to:
  /// **'Remote Power'**
  String get remotePower;

  /// No description provided for @remotePowerActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Remote power action failed'**
  String get remotePowerActionFailed;

  /// No description provided for @remotePowerCanTBeAppliedToThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Remote power can\'t be applied to this device'**
  String get remotePowerCanTBeAppliedToThisDevice;

  /// No description provided for @remotePowerDisabled.
  ///
  /// In en, this message translates to:
  /// **'Remote power control is not enabled on the target computer'**
  String get remotePowerDisabled;

  /// No description provided for @remotePowerFailure.
  ///
  /// In en, this message translates to:
  /// **'Remote power action failed ({reason})'**
  String remotePowerFailure(Object reason);

  /// No description provided for @remotePowerLocked.
  ///
  /// In en, this message translates to:
  /// **'The account is locked, so remote power isn\'t available'**
  String get remotePowerLocked;

  /// No description provided for @remotePowerSameAccount.
  ///
  /// In en, this message translates to:
  /// **'Remote power works only on computers on the same account'**
  String get remotePowerSameAccount;

  /// No description provided for @remotePowerSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account before using remote power'**
  String get remotePowerSignIn;

  /// No description provided for @remotePowerUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Target device does not support remote power control or has no recorded NIC MAC address'**
  String get remotePowerUnsupported;

  /// No description provided for @remoteUpdate.
  ///
  /// In en, this message translates to:
  /// **'Update remotely'**
  String get remoteUpdate;

  /// No description provided for @remoteUpdateBusy.
  ///
  /// In en, this message translates to:
  /// **'The device is busy. Try again when it is idle.'**
  String get remoteUpdateBusy;

  /// No description provided for @remoteUpdateCurrent.
  ///
  /// In en, this message translates to:
  /// **'The device is already running the latest available version.'**
  String get remoteUpdateCurrent;

  /// No description provided for @remoteUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'The remote update could not be started. Try again later.'**
  String get remoteUpdateFailed;

  /// No description provided for @remoteUpdatePrompt.
  ///
  /// In en, this message translates to:
  /// **'Check for and install the latest available version on {device}? The device will go offline during the update.'**
  String remoteUpdatePrompt(Object device);

  /// No description provided for @remoteUpdateStarted.
  ///
  /// In en, this message translates to:
  /// **'The device has started updating.'**
  String get remoteUpdateStarted;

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

  /// No description provided for @remoteUser.
  ///
  /// In en, this message translates to:
  /// **'Remote User'**
  String get remoteUser;

  /// No description provided for @remoteWakeNotes.
  ///
  /// In en, this message translates to:
  /// **'Remote Wake Notes'**
  String get remoteWakeNotes;

  /// No description provided for @removalFailed.
  ///
  /// In en, this message translates to:
  /// **'Removal failed'**
  String get removalFailed;

  /// No description provided for @remove2Fa.
  ///
  /// In en, this message translates to:
  /// **'Remove 2FA'**
  String get remove2Fa;

  /// No description provided for @removeDevice.
  ///
  /// In en, this message translates to:
  /// **'Remove Device'**
  String get removeDevice;

  /// No description provided for @removeFromBlocklist.
  ///
  /// In en, this message translates to:
  /// **'Remove from blocklist?'**
  String get removeFromBlocklist;

  /// No description provided for @removeItemPrompt.
  ///
  /// In en, this message translates to:
  /// **'Remove “{name}”?'**
  String removeItemPrompt(Object name);

  /// No description provided for @removeQuickLaunchApp.
  ///
  /// In en, this message translates to:
  /// **'Remove Quick Launch App'**
  String get removeQuickLaunchApp;

  /// No description provided for @removeQuickLaunchPrompt.
  ///
  /// In en, this message translates to:
  /// **'Remove \"{app}\" from Quick Launch? This will not delete any files on the target computer.'**
  String removeQuickLaunchPrompt(Object app);

  /// No description provided for @removeRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Remove recovery email?'**
  String get removeRecoveryEmail;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @renameDevice.
  ///
  /// In en, this message translates to:
  /// **'Rename Device'**
  String get renameDevice;

  /// No description provided for @renameFailed.
  ///
  /// In en, this message translates to:
  /// **'Rename failed'**
  String get renameFailed;

  /// No description provided for @requestFailure.
  ///
  /// In en, this message translates to:
  /// **'Request failed ({reason})'**
  String requestFailure(Object reason);

  /// No description provided for @requestingCloudRelay.
  ///
  /// In en, this message translates to:
  /// **'Requesting cloud relay'**
  String get requestingCloudRelay;

  /// No description provided for @resend.
  ///
  /// In en, this message translates to:
  /// **'Resend'**
  String get resend;

  /// No description provided for @resetPassword.
  ///
  /// In en, this message translates to:
  /// **'Reset Password'**
  String get resetPassword;

  /// No description provided for @resetPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Reset Password'**
  String get resetPasswordLabel;

  /// No description provided for @resetToBlack.
  ///
  /// In en, this message translates to:
  /// **'Reset to Black'**
  String get resetToBlack;

  /// No description provided for @resetToStandardControllerLayout.
  ///
  /// In en, this message translates to:
  /// **'Reset to standard controller layout'**
  String get resetToStandardControllerLayout;

  /// No description provided for @resolution.
  ///
  /// In en, this message translates to:
  /// **'Resolution'**
  String get resolution;

  /// No description provided for @resolutionLimitHint.
  ///
  /// In en, this message translates to:
  /// **'Reduce the resolution to at most 16,777,216 pixels for Linux decoding.'**
  String get resolutionLimitHint;

  /// No description provided for @restart.
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get restart;

  /// No description provided for @restartCommandSent.
  ///
  /// In en, this message translates to:
  /// **'Sent a restart command to {device}; the target PC will restart in about {seconds} seconds.'**
  String restartCommandSent(Object device, Object seconds);

  /// No description provided for @restore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restore;

  /// No description provided for @restoreAccessibilityHint.
  ///
  /// In en, this message translates to:
  /// **'Restore Accessibility permission for Osmium to enable automatic locking.'**
  String get restoreAccessibilityHint;

  /// No description provided for @restoreDefaults.
  ///
  /// In en, this message translates to:
  /// **'Restore defaults'**
  String get restoreDefaults;

  /// No description provided for @restoreHostSpeakers.
  ///
  /// In en, this message translates to:
  /// **'Restore host speakers'**
  String get restoreHostSpeakers;

  /// No description provided for @restoreTheDefaultLayout.
  ///
  /// In en, this message translates to:
  /// **'Restore the default layout?'**
  String get restoreTheDefaultLayout;

  /// No description provided for @resumeConnectionTo.
  ///
  /// In en, this message translates to:
  /// **'Resume interrupted connection to {target}'**
  String resumeConnectionTo(Object target);

  /// No description provided for @resumeEnterCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the access code again'**
  String get resumeEnterCode;

  /// No description provided for @resumeTransferFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not resume the previous transfer'**
  String get resumeTransferFailed;

  /// No description provided for @reuseHostPermissions.
  ///
  /// In en, this message translates to:
  /// **'Reuse system permissions when remote control starts again'**
  String get reuseHostPermissions;

  /// No description provided for @reverseControlPrompt.
  ///
  /// In en, this message translates to:
  /// **'This device is currently controlling yours. Disconnect that session first.'**
  String get reverseControlPrompt;

  /// No description provided for @reverseScrollDirection.
  ///
  /// In en, this message translates to:
  /// **'Reverse Scroll Direction'**
  String get reverseScrollDirection;

  /// No description provided for @revoke.
  ///
  /// In en, this message translates to:
  /// **'Revoke'**
  String get revoke;

  /// No description provided for @revokeLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Revoke login key?'**
  String get revokeLoginKey;

  /// No description provided for @rightBumperRb.
  ///
  /// In en, this message translates to:
  /// **'Right Bumper RB'**
  String get rightBumperRb;

  /// No description provided for @rightStickClickR3.
  ///
  /// In en, this message translates to:
  /// **'Right Stick Click R3'**
  String get rightStickClickR3;

  /// No description provided for @rightStickXAxis.
  ///
  /// In en, this message translates to:
  /// **'Right Stick X Axis'**
  String get rightStickXAxis;

  /// No description provided for @rightStickYAxis.
  ///
  /// In en, this message translates to:
  /// **'Right Stick Y Axis'**
  String get rightStickYAxis;

  /// No description provided for @rightTriggerRt.
  ///
  /// In en, this message translates to:
  /// **'Right Trigger RT'**
  String get rightTriggerRt;

  /// No description provided for @sameAccount.
  ///
  /// In en, this message translates to:
  /// **'Same Account'**
  String get sameAccount;

  /// No description provided for @sameAccountControlOnly.
  ///
  /// In en, this message translates to:
  /// **'Only devices signed in to the same account can control the target PC'**
  String get sameAccountControlOnly;

  /// No description provided for @saveLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Save login key'**
  String get saveLoginKey;

  /// No description provided for @scanWithOsmiumMobileApp.
  ///
  /// In en, this message translates to:
  /// **'Scan with Osmium mobile app'**
  String get scanWithOsmiumMobileApp;

  /// No description provided for @scannedCompleteVerificationOnPhone.
  ///
  /// In en, this message translates to:
  /// **'Scanned — complete verification on phone'**
  String get scannedCompleteVerificationOnPhone;

  /// No description provided for @screenCaptureTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Screen capture timed out.'**
  String get screenCaptureTimedOut;

  /// No description provided for @screenLockFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not lock screen. Check Accessibility permissions for Osmium.'**
  String get screenLockFailed;

  /// No description provided for @screenLocked.
  ///
  /// In en, this message translates to:
  /// **'Screen Locked'**
  String get screenLocked;

  /// No description provided for @screenRecording.
  ///
  /// In en, this message translates to:
  /// **'Screen Recording'**
  String get screenRecording;

  /// No description provided for @screenRecordingPermissionHint.
  ///
  /// In en, this message translates to:
  /// **'Allow Screen Recording for Osmium in System Settings.'**
  String get screenRecordingPermissionHint;

  /// No description provided for @screenRecordingSettingsHint.
  ///
  /// In en, this message translates to:
  /// **'Allow Screen Recording for Osmium in System Settings.'**
  String get screenRecordingSettingsHint;

  /// No description provided for @screenSharing.
  ///
  /// In en, this message translates to:
  /// **'Screen sharing'**
  String get screenSharing;

  /// No description provided for @screenSharingCancelled.
  ///
  /// In en, this message translates to:
  /// **'Sharing permission canceled. Select “Authorize remote access” to request it again.'**
  String get screenSharingCancelled;

  /// No description provided for @screenSharingFailed.
  ///
  /// In en, this message translates to:
  /// **'Cannot share screen. Check the display connection and Screen Recording and Accessibility permissions.'**
  String get screenSharingFailed;

  /// No description provided for @screenSharingStopped.
  ///
  /// In en, this message translates to:
  /// **'Sharing stopped. Check permissions or enable remote control again.'**
  String get screenSharingStopped;

  /// No description provided for @screenSharingWith.
  ///
  /// In en, this message translates to:
  /// **'Sharing screen · {controller}'**
  String screenSharingWith(Object controller);

  /// No description provided for @secureAccountHint.
  ///
  /// In en, this message translates to:
  /// **'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after.'**
  String get secureAccountHint;

  /// No description provided for @securityCheckCancelled.
  ///
  /// In en, this message translates to:
  /// **'Security check cancelled'**
  String get securityCheckCancelled;

  /// No description provided for @securityVerification.
  ///
  /// In en, this message translates to:
  /// **'Security Verification'**
  String get securityVerification;

  /// No description provided for @selectPc.
  ///
  /// In en, this message translates to:
  /// **'Select PC'**
  String get selectPc;

  /// No description provided for @sendClipboard.
  ///
  /// In en, this message translates to:
  /// **'Send clipboard'**
  String get sendClipboard;

  /// No description provided for @sendCodeAndContinue.
  ///
  /// In en, this message translates to:
  /// **'Send Code and Continue'**
  String get sendCodeAndContinue;

  /// No description provided for @sendFile.
  ///
  /// In en, this message translates to:
  /// **'Send file'**
  String get sendFile;

  /// No description provided for @sendInvite.
  ///
  /// In en, this message translates to:
  /// **'Send Invite'**
  String get sendInvite;

  /// No description provided for @sent.
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get sent;

  /// No description provided for @sentToRemoteClipboard.
  ///
  /// In en, this message translates to:
  /// **'Sent to remote clipboard'**
  String get sentToRemoteClipboard;

  /// No description provided for @serverUnreachableTitle.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the server'**
  String get serverUnreachableTitle;

  /// No description provided for @serviceTemporarilyUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The service is temporarily unavailable. Try again later.'**
  String get serviceTemporarilyUnavailable;

  /// No description provided for @sessionAccount.
  ///
  /// In en, this message translates to:
  /// **'Session & Account'**
  String get sessionAccount;

  /// No description provided for @sessionActionsPaused.
  ///
  /// In en, this message translates to:
  /// **'Remote actions paused while someone controls this device'**
  String get sessionActionsPaused;

  /// No description provided for @sessionConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected · {device}'**
  String sessionConnected(Object device);

  /// No description provided for @sessionEncryptionMismatch.
  ///
  /// In en, this message translates to:
  /// **'Encryption mismatch: the host and controller must both enable or disable encryption'**
  String get sessionEncryptionMismatch;

  /// No description provided for @sessionEnded.
  ///
  /// In en, this message translates to:
  /// **'Session ended'**
  String get sessionEnded;

  /// No description provided for @sessionExpiredPleaseSignInAgain.
  ///
  /// In en, this message translates to:
  /// **'Session expired; please sign in again'**
  String get sessionExpiredPleaseSignInAgain;

  /// No description provided for @sessionExpiredPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Session expired. Please try again.'**
  String get sessionExpiredPleaseTryAgain;

  /// No description provided for @sessionLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load session details. Close this window and reconnect.'**
  String get sessionLoadFailed;

  /// No description provided for @sessionNoLongerActive.
  ///
  /// In en, this message translates to:
  /// **'The session has ended or the controller has changed. Check the current session.'**
  String get sessionNoLongerActive;

  /// No description provided for @sessionResponseTimeout.
  ///
  /// In en, this message translates to:
  /// **'No response received. Check the current session status.'**
  String get sessionResponseTimeout;

  /// No description provided for @sessionStartUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This device cannot start a remote session right now.'**
  String get sessionStartUnavailable;

  /// No description provided for @sessionWindowAlreadyOpen.
  ///
  /// In en, this message translates to:
  /// **'A session window is already open for this device.'**
  String get sessionWindowAlreadyOpen;

  /// No description provided for @setEmail.
  ///
  /// In en, this message translates to:
  /// **'Set email'**
  String get setEmail;

  /// No description provided for @setPassword.
  ///
  /// In en, this message translates to:
  /// **'Set Password'**
  String get setPassword;

  /// No description provided for @setRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Set recovery email'**
  String get setRecoveryEmail;

  /// No description provided for @setUpTwoStepVerification.
  ///
  /// In en, this message translates to:
  /// **'Set up two-step verification'**
  String get setUpTwoStepVerification;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @shareDeviceCredentials.
  ///
  /// In en, this message translates to:
  /// **'Osmium ID: {deviceId} | Access Code: {accessCode}'**
  String shareDeviceCredentials(Object deviceId, Object accessCode);

  /// No description provided for @sharedFoldersHint.
  ///
  /// In en, this message translates to:
  /// **'Your devices can browse and transfer files within system permissions. Enabling this manually allows transfers even when remote control is off. Turning it off closes current file connections and blocks new ones.'**
  String get sharedFoldersHint;

  /// No description provided for @sharedLayoutDescription.
  ///
  /// In en, this message translates to:
  /// **'This user shared the key layout “{layout}” with you.'**
  String sharedLayoutDescription(Object layout);

  /// No description provided for @sharingThisPc.
  ///
  /// In en, this message translates to:
  /// **'Sharing this PC'**
  String get sharingThisPc;

  /// No description provided for @showCode.
  ///
  /// In en, this message translates to:
  /// **'Show code'**
  String get showCode;

  /// No description provided for @showMenuBarIcon.
  ///
  /// In en, this message translates to:
  /// **'Show menu bar icon'**
  String get showMenuBarIcon;

  /// No description provided for @showNotificationOnConnection.
  ///
  /// In en, this message translates to:
  /// **'Show notification on connection'**
  String get showNotificationOnConnection;

  /// No description provided for @showPerformanceHudByDefault.
  ///
  /// In en, this message translates to:
  /// **'Show Performance HUD by Default'**
  String get showPerformanceHudByDefault;

  /// No description provided for @showPerformanceStats.
  ///
  /// In en, this message translates to:
  /// **'Show performance stats'**
  String get showPerformanceStats;

  /// No description provided for @showSameAccountDevicesInSidebar.
  ///
  /// In en, this message translates to:
  /// **'Show same-account devices in sidebar'**
  String get showSameAccountDevicesInSidebar;

  /// No description provided for @showSidebarItem.
  ///
  /// In en, this message translates to:
  /// **'Show {item} in sidebar'**
  String showSidebarItem(Object item);

  /// No description provided for @showThisDeviceInSidebar.
  ///
  /// In en, this message translates to:
  /// **'Show this device in sidebar'**
  String get showThisDeviceInSidebar;

  /// No description provided for @shutDown.
  ///
  /// In en, this message translates to:
  /// **'Shut down'**
  String get shutDown;

  /// No description provided for @shutDownLabel.
  ///
  /// In en, this message translates to:
  /// **'Shut Down'**
  String get shutDownLabel;

  /// No description provided for @shutdownCommandSent.
  ///
  /// In en, this message translates to:
  /// **'Sent a shutdown command to {device}; the target PC will shut down in about {seconds} seconds.'**
  String shutdownCommandSent(Object device, Object seconds);

  /// No description provided for @sidebar.
  ///
  /// In en, this message translates to:
  /// **'Sidebar'**
  String get sidebar;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get signIn;

  /// No description provided for @signInCancelled.
  ///
  /// In en, this message translates to:
  /// **'Sign-in cancelled'**
  String get signInCancelled;

  /// No description provided for @signInFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in failed'**
  String get signInFailed;

  /// No description provided for @signInLabel.
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get signInLabel;

  /// No description provided for @signInMethodAlreadyLinked.
  ///
  /// In en, this message translates to:
  /// **'This sign-in method is already linked to your account'**
  String get signInMethodAlreadyLinked;

  /// No description provided for @signInMethodUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This sign-in method is currently unavailable; please try again later or sign in with email'**
  String get signInMethodUnavailable;

  /// No description provided for @signInNow.
  ///
  /// In en, this message translates to:
  /// **'Sign In Now'**
  String get signInNow;

  /// No description provided for @signInRequired.
  ///
  /// In en, this message translates to:
  /// **'Sign in required'**
  String get signInRequired;

  /// No description provided for @signInToInitiateRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'Sign in to initiate remote control'**
  String get signInToInitiateRemoteControl;

  /// No description provided for @signInToTheSameAccountToEnable.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account to enable transfers.'**
  String get signInToTheSameAccountToEnable;

  /// No description provided for @signInToTheSameAccountToUse.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account to use wireless displays.'**
  String get signInToTheSameAccountToUse;

  /// No description provided for @signInToUseWirelessDisplays.
  ///
  /// In en, this message translates to:
  /// **'Sign in to use wireless displays.'**
  String get signInToUseWirelessDisplays;

  /// No description provided for @signInToYourOsmiumAccountFirst.
  ///
  /// In en, this message translates to:
  /// **'Sign in to your Osmium account first'**
  String get signInToYourOsmiumAccountFirst;

  /// No description provided for @signInWasNotCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Sign-in was not completed; please try again'**
  String get signInWasNotCompletedPleaseTryAgain;

  /// No description provided for @signInWithLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Sign in with Login Key'**
  String get signInWithLoginKey;

  /// No description provided for @signInWithTheSameAccountOnMobile.
  ///
  /// In en, this message translates to:
  /// **'Sign in with the same account on mobile (Me - Key Layouts - Inbox) or Windows (Key layouts - Manage layouts - Inbox). Review and accept the layout within 30 days.'**
  String get signInWithTheSameAccountOnMobile;

  /// No description provided for @signOut.
  ///
  /// In en, this message translates to:
  /// **'Sign Out'**
  String get signOut;

  /// No description provided for @signOutLabel.
  ///
  /// In en, this message translates to:
  /// **'Sign Out'**
  String get signOutLabel;

  /// No description provided for @signOutOfThisAccount.
  ///
  /// In en, this message translates to:
  /// **'Sign out of this account?'**
  String get signOutOfThisAccount;

  /// No description provided for @signOutPrompt.
  ///
  /// In en, this message translates to:
  /// **'Sign out “{account}”?'**
  String signOutPrompt(Object account);

  /// No description provided for @signalingDisconnectedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Signaling disconnected. Please try again.'**
  String get signalingDisconnectedPleaseTryAgain;

  /// No description provided for @signalingIsnTAvailableTryAgainShortly.
  ///
  /// In en, this message translates to:
  /// **'Signaling isn\'t available. Try again shortly.'**
  String get signalingIsnTAvailableTryAgainShortly;

  /// No description provided for @signalingServer.
  ///
  /// In en, this message translates to:
  /// **'Signaling server'**
  String get signalingServer;

  /// No description provided for @signalingServerDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Signaling server disconnected'**
  String get signalingServerDisconnected;

  /// No description provided for @signalingUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Not connected to signaling. Check your network and try again.'**
  String get signalingUnavailable;

  /// No description provided for @signalingUnavailableTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Signaling unavailable. Try again.'**
  String get signalingUnavailableTryAgain;

  /// No description provided for @signedInAccountDevices.
  ///
  /// In en, this message translates to:
  /// **'Signed-In Account Devices'**
  String get signedInAccountDevices;

  /// No description provided for @signingIn.
  ///
  /// In en, this message translates to:
  /// **'Signing in…'**
  String get signingIn;

  /// No description provided for @softwareEncoding.
  ///
  /// In en, this message translates to:
  /// **'Software encoding'**
  String get softwareEncoding;

  /// No description provided for @softwareUpdate.
  ///
  /// In en, this message translates to:
  /// **'Software update'**
  String get softwareUpdate;

  /// No description provided for @sourceFileChanged.
  ///
  /// In en, this message translates to:
  /// **'The source file has changed'**
  String get sourceFileChanged;

  /// No description provided for @sourceFileChangedRefreshAndTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Source file changed. Refresh and try again.'**
  String get sourceFileChangedRefreshAndTryAgain;

  /// No description provided for @standaloneFileTransfer.
  ///
  /// In en, this message translates to:
  /// **'Standalone file transfer'**
  String get standaloneFileTransfer;

  /// No description provided for @standaloneTransfersRequireTheSameAccount.
  ///
  /// In en, this message translates to:
  /// **'Standalone transfers require the same account.'**
  String get standaloneTransfersRequireTheSameAccount;

  /// No description provided for @standardMode.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get standardMode;

  /// No description provided for @startFolder.
  ///
  /// In en, this message translates to:
  /// **'Start folder – {path}'**
  String startFolder(Object path);

  /// No description provided for @startRemoteAssist.
  ///
  /// In en, this message translates to:
  /// **'Start Remote Assist'**
  String get startRemoteAssist;

  /// No description provided for @startRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'Start remote control'**
  String get startRemoteControl;

  /// No description provided for @startViewing.
  ///
  /// In en, this message translates to:
  /// **'Start viewing'**
  String get startViewing;

  /// No description provided for @startingHardwareLowLatencyDecoding.
  ///
  /// In en, this message translates to:
  /// **'Starting hardware low-latency decoding'**
  String get startingHardwareLowLatencyDecoding;

  /// No description provided for @startingVideoDecoder.
  ///
  /// In en, this message translates to:
  /// **'Starting video decoder…'**
  String get startingVideoDecoder;

  /// No description provided for @stepProgress.
  ///
  /// In en, this message translates to:
  /// **'Step {current} of {total}'**
  String stepProgress(Object current, Object total);

  /// No description provided for @streamAuthenticationFailed.
  ///
  /// In en, this message translates to:
  /// **'Stream authentication failed'**
  String get streamAuthenticationFailed;

  /// No description provided for @streamStats.
  ///
  /// In en, this message translates to:
  /// **'Loss {lossPercent}%  ·  Decode {decodeMillis} ms'**
  String streamStats(Object lossPercent, Object decodeMillis);

  /// No description provided for @streamSystemAudio.
  ///
  /// In en, this message translates to:
  /// **'Stream System Audio'**
  String get streamSystemAudio;

  /// No description provided for @streamWindowMode.
  ///
  /// In en, this message translates to:
  /// **'Stream Window Mode'**
  String get streamWindowMode;

  /// No description provided for @stunPort.
  ///
  /// In en, this message translates to:
  /// **'STUN port'**
  String get stunPort;

  /// No description provided for @swapABAndXYFaceButtons.
  ///
  /// In en, this message translates to:
  /// **'Swap A/B and X/Y Face Buttons'**
  String get swapABAndXYFaceButtons;

  /// No description provided for @smartMouseMode.
  ///
  /// In en, this message translates to:
  /// **'Smart Mouse'**
  String get smartMouseMode;

  /// No description provided for @swapMouseButtons.
  ///
  /// In en, this message translates to:
  /// **'Swap Mouse Buttons'**
  String get swapMouseButtons;

  /// No description provided for @switchingDisplay.
  ///
  /// In en, this message translates to:
  /// **'Switching to display {display}'**
  String switchingDisplay(Object display);

  /// No description provided for @syncThisClipboard.
  ///
  /// In en, this message translates to:
  /// **'Sync this clipboard'**
  String get syncThisClipboard;

  /// No description provided for @syncingClipboard.
  ///
  /// In en, this message translates to:
  /// **'Syncing clipboard'**
  String get syncingClipboard;

  /// No description provided for @systemScreenPickerHint.
  ///
  /// In en, this message translates to:
  /// **'Select a screen to share in the system dialog.'**
  String get systemScreenPickerHint;

  /// No description provided for @systemService.
  ///
  /// In en, this message translates to:
  /// **'Unattended system service'**
  String get systemService;

  /// No description provided for @systemServiceActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not update system service'**
  String get systemServiceActionFailed;

  /// No description provided for @systemServiceActive.
  ///
  /// In en, this message translates to:
  /// **'Installed'**
  String get systemServiceActive;

  /// No description provided for @systemServiceCredentialHint.
  ///
  /// In en, this message translates to:
  /// **'Sign in or enable a fixed security code for pre-login access'**
  String get systemServiceCredentialHint;

  /// No description provided for @systemServiceDescription.
  ///
  /// In en, this message translates to:
  /// **'Connect to this Mac remotely at the login screen after startup or logout. If FileVault is on, unlock the disk first.'**
  String get systemServiceDescription;

  /// No description provided for @systemServiceInactive.
  ///
  /// In en, this message translates to:
  /// **'Not installed'**
  String get systemServiceInactive;

  /// No description provided for @systemServiceInstall.
  ///
  /// In en, this message translates to:
  /// **'Install'**
  String get systemServiceInstall;

  /// No description provided for @systemServiceInstalledToast.
  ///
  /// In en, this message translates to:
  /// **'System service installed'**
  String get systemServiceInstalledToast;

  /// No description provided for @systemServiceMoveToApplications.
  ///
  /// In en, this message translates to:
  /// **'Move Osmium to /Applications first'**
  String get systemServiceMoveToApplications;

  /// No description provided for @systemServiceNeedsRepair.
  ///
  /// In en, this message translates to:
  /// **'Needs repair'**
  String get systemServiceNeedsRepair;

  /// No description provided for @systemServiceNeedsRepairHint.
  ///
  /// In en, this message translates to:
  /// **'Service paths do not match this app'**
  String get systemServiceNeedsRepairHint;

  /// No description provided for @systemServiceReinstall.
  ///
  /// In en, this message translates to:
  /// **'Reinstall'**
  String get systemServiceReinstall;

  /// No description provided for @systemServiceRepair.
  ///
  /// In en, this message translates to:
  /// **'Repair'**
  String get systemServiceRepair;

  /// No description provided for @systemServiceUninstall.
  ///
  /// In en, this message translates to:
  /// **'Uninstall'**
  String get systemServiceUninstall;

  /// No description provided for @systemServiceUninstallMessage.
  ///
  /// In en, this message translates to:
  /// **'Osmium will no longer start before macOS login.'**
  String get systemServiceUninstallMessage;

  /// No description provided for @systemServiceUninstallTitle.
  ///
  /// In en, this message translates to:
  /// **'Uninstall system service?'**
  String get systemServiceUninstallTitle;

  /// No description provided for @systemServiceUninstalledToast.
  ///
  /// In en, this message translates to:
  /// **'System service removed'**
  String get systemServiceUninstalledToast;

  /// No description provided for @systemSettings.
  ///
  /// In en, this message translates to:
  /// **'System Settings'**
  String get systemSettings;

  /// No description provided for @targetAddress.
  ///
  /// In en, this message translates to:
  /// **'Target address'**
  String get targetAddress;

  /// No description provided for @targetAlreadyControlled.
  ///
  /// In en, this message translates to:
  /// **'Another device is already controlling the target'**
  String get targetAlreadyControlled;

  /// No description provided for @targetComputerDoesNotBelongToYourAccount.
  ///
  /// In en, this message translates to:
  /// **'Target computer does not belong to your account.'**
  String get targetComputerDoesNotBelongToYourAccount;

  /// No description provided for @targetComputerIsCurrentlyOffline.
  ///
  /// In en, this message translates to:
  /// **'Target computer is currently offline.'**
  String get targetComputerIsCurrentlyOffline;

  /// No description provided for @targetConnectionTimeout.
  ///
  /// In en, this message translates to:
  /// **'Connection timed out. Make sure the target device is online.'**
  String get targetConnectionTimeout;

  /// No description provided for @targetDeviceHasDisabledRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'Target device has disabled remote control'**
  String get targetDeviceHasDisabledRemoteControl;

  /// No description provided for @targetOffline.
  ///
  /// In en, this message translates to:
  /// **'The device is offline'**
  String get targetOffline;

  /// No description provided for @targetPort.
  ///
  /// In en, this message translates to:
  /// **'Target port'**
  String get targetPort;

  /// No description provided for @targetSessionBusy.
  ///
  /// In en, this message translates to:
  /// **'Target computer is currently in another remote session.'**
  String get targetSessionBusy;

  /// No description provided for @taskManager.
  ///
  /// In en, this message translates to:
  /// **'Task Manager'**
  String get taskManager;

  /// No description provided for @temporaryCode.
  ///
  /// In en, this message translates to:
  /// **'Temporary code'**
  String get temporaryCode;

  /// No description provided for @temporaryCodeRefreshPolicy.
  ///
  /// In en, this message translates to:
  /// **'Temporary Code Refresh Policy'**
  String get temporaryCodeRefreshPolicy;

  /// No description provided for @terminalAccessPrompt.
  ///
  /// In en, this message translates to:
  /// **'Device {device} wants to open a local terminal. If allowed, it can run commands with your user permissions.'**
  String terminalAccessPrompt(Object device);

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

  /// No description provided for @theDeviceDidNotAcceptTheFileChannel.
  ///
  /// In en, this message translates to:
  /// **'The device did not accept the file channel.'**
  String get theDeviceDidNotAcceptTheFileChannel;

  /// No description provided for @theDeviceIsBusyWithAnotherFile.
  ///
  /// In en, this message translates to:
  /// **'The device is busy with another file.'**
  String get theDeviceIsBusyWithAnotherFile;

  /// No description provided for @theHostDeclinedTheConnection.
  ///
  /// In en, this message translates to:
  /// **'The host declined the connection'**
  String get theHostDeclinedTheConnection;

  /// No description provided for @theHostRefusedTheTransfer.
  ///
  /// In en, this message translates to:
  /// **'The host refused the transfer'**
  String get theHostRefusedTheTransfer;

  /// No description provided for @theMailServerTimedOutTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The mail server timed out. Try again later.'**
  String get theMailServerTimedOutTryAgainLater;

  /// No description provided for @theOtherSideDeclinedThisConnection.
  ///
  /// In en, this message translates to:
  /// **'The other side declined this connection'**
  String get theOtherSideDeclinedThisConnection;

  /// No description provided for @theQrCodeChangedPleaseScanAgain.
  ///
  /// In en, this message translates to:
  /// **'The QR code changed. Please scan again.'**
  String get theQrCodeChangedPleaseScanAgain;

  /// No description provided for @theRemoteDeviceDeclinedThisMapping.
  ///
  /// In en, this message translates to:
  /// **'The remote device declined this mapping.'**
  String get theRemoteDeviceDeclinedThisMapping;

  /// No description provided for @theTargetDeviceDidNotAuthorizeThisAction.
  ///
  /// In en, this message translates to:
  /// **'The target device did not authorize this action.'**
  String get theTargetDeviceDidNotAuthorizeThisAction;

  /// No description provided for @theTargetDeviceIsCurrentlyOffline.
  ///
  /// In en, this message translates to:
  /// **'The target device is currently offline'**
  String get theTargetDeviceIsCurrentlyOffline;

  /// No description provided for @themeColorReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get themeColorReset;

  /// No description provided for @thirdPartySignInAccounts.
  ///
  /// In en, this message translates to:
  /// **'Third-Party Sign-In Accounts'**
  String get thirdPartySignInAccounts;

  /// No description provided for @thirdPartySignInIsTemporarilyUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Third-party sign-in is temporarily unavailable.'**
  String get thirdPartySignInIsTemporarilyUnavailable;

  /// No description provided for @thisActionCannotBeUndone.
  ///
  /// In en, this message translates to:
  /// **'This action cannot be undone.'**
  String get thisActionCannotBeUndone;

  /// No description provided for @thisAppIsLocatedOnTheCurrentComputer.
  ///
  /// In en, this message translates to:
  /// **'This app is located on the current computer, so remote control cannot connect to itself. Tap this icon from your phone or another PC on the same account to stream it, or launch it locally now.'**
  String get thisAppIsLocatedOnTheCurrentComputer;

  /// No description provided for @thisDevice.
  ///
  /// In en, this message translates to:
  /// **'This Device'**
  String get thisDevice;

  /// No description provided for @thisDeviceCannotHandleTheFilePath.
  ///
  /// In en, this message translates to:
  /// **'This device cannot handle the file path.'**
  String get thisDeviceCannotHandleTheFilePath;

  /// No description provided for @thisDeviceDetails.
  ///
  /// In en, this message translates to:
  /// **'{name} - {deviceId} - This device'**
  String thisDeviceDetails(Object name, Object deviceId);

  /// No description provided for @thisDeviceDoesNotSupportWirelessDisplays.
  ///
  /// In en, this message translates to:
  /// **'This device does not support wireless displays.'**
  String get thisDeviceDoesNotSupportWirelessDisplays;

  /// No description provided for @thisDeviceHasNoMappings.
  ///
  /// In en, this message translates to:
  /// **'This device has no mappings.'**
  String get thisDeviceHasNoMappings;

  /// No description provided for @thisDeviceLabel.
  ///
  /// In en, this message translates to:
  /// **'{device} (This device)'**
  String thisDeviceLabel(Object device);

  /// No description provided for @thisEmailAddressIsAlreadyRegistered.
  ///
  /// In en, this message translates to:
  /// **'This email address is already registered'**
  String get thisEmailAddressIsAlreadyRegistered;

  /// No description provided for @thisEmailIsAlreadyInUse.
  ///
  /// In en, this message translates to:
  /// **'This email is already in use.'**
  String get thisEmailIsAlreadyInUse;

  /// No description provided for @thisPcRemotePower.
  ///
  /// In en, this message translates to:
  /// **'This PC Remote Power'**
  String get thisPcRemotePower;

  /// No description provided for @thisServerDoesnTAcceptSignUpsYet.
  ///
  /// In en, this message translates to:
  /// **'This server doesn\'t accept sign-ups yet'**
  String get thisServerDoesnTAcceptSignUpsYet;

  /// No description provided for @thisServerHasnTConfiguredEmailDeliveryYet.
  ///
  /// In en, this message translates to:
  /// **'This server hasn\'t configured email delivery yet'**
  String get thisServerHasnTConfiguredEmailDeliveryYet;

  /// No description provided for @thisSignInRequestWasCancelled.
  ///
  /// In en, this message translates to:
  /// **'This sign-in request was cancelled'**
  String get thisSignInRequestWasCancelled;

  /// No description provided for @timeoutCountdown.
  ///
  /// In en, this message translates to:
  /// **'Times out in {seconds}s'**
  String timeoutCountdown(Object seconds);

  /// No description provided for @todaysRegistrationLimitHasBeenReached.
  ///
  /// In en, this message translates to:
  /// **'Today\'s registration limit has been reached'**
  String get todaysRegistrationLimitHasBeenReached;

  /// No description provided for @toggleConfirmationPrompt.
  ///
  /// In en, this message translates to:
  /// **'Toggle Confirmation Prompt'**
  String get toggleConfirmationPrompt;

  /// No description provided for @tooManyAttemptsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again later.'**
  String get tooManyAttemptsTryAgainLater;

  /// No description provided for @tooManyIncorrectAttemptsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many incorrect attempts. Try again later.'**
  String get tooManyIncorrectAttemptsTryAgainLater;

  /// No description provided for @tooManyIncorrectCodesRequestANewOne.
  ///
  /// In en, this message translates to:
  /// **'Too many incorrect codes. Request a new one.'**
  String get tooManyIncorrectCodesRequestANewOne;

  /// No description provided for @tooManyItemsInFolder.
  ///
  /// In en, this message translates to:
  /// **'Too many items in folder'**
  String get tooManyItemsInFolder;

  /// No description provided for @tooManyRequestsPleaseTryAgainShortly.
  ///
  /// In en, this message translates to:
  /// **'Too many requests; please try again shortly'**
  String get tooManyRequestsPleaseTryAgainShortly;

  /// No description provided for @tools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get tools;

  /// No description provided for @transferFailed.
  ///
  /// In en, this message translates to:
  /// **'Transfer failed'**
  String get transferFailed;

  /// No description provided for @transferTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Transfer timed out'**
  String get transferTimedOut;

  /// No description provided for @transferringClipboardFiles.
  ///
  /// In en, this message translates to:
  /// **'Transferring clipboard files'**
  String get transferringClipboardFiles;

  /// No description provided for @turnOffEndToEndEncryption.
  ///
  /// In en, this message translates to:
  /// **'Turn off end-to-end encryption?'**
  String get turnOffEndToEndEncryption;

  /// No description provided for @turnOffMicrophone.
  ///
  /// In en, this message translates to:
  /// **'Turn off microphone'**
  String get turnOffMicrophone;

  /// No description provided for @turnOffTwoStepVerification.
  ///
  /// In en, this message translates to:
  /// **'Turn off two-step verification?'**
  String get turnOffTwoStepVerification;

  /// No description provided for @twoFactorAuthentication2Fa.
  ///
  /// In en, this message translates to:
  /// **'Two-Factor Authentication (2FA)'**
  String get twoFactorAuthentication2Fa;

  /// No description provided for @unableToOpenTheDownloadLink.
  ///
  /// In en, this message translates to:
  /// **'Unable to open the download link'**
  String get unableToOpenTheDownloadLink;

  /// No description provided for @unexpectedVerificationDomain.
  ///
  /// In en, this message translates to:
  /// **'The verification address has an unexpected domain. Request denied.'**
  String get unexpectedVerificationDomain;

  /// No description provided for @unknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get unknown;

  /// No description provided for @unknownLocation.
  ///
  /// In en, this message translates to:
  /// **'Unknown location'**
  String get unknownLocation;

  /// No description provided for @unlink.
  ///
  /// In en, this message translates to:
  /// **'Unlink'**
  String get unlink;

  /// No description provided for @unlinkAccountPrompt.
  ///
  /// In en, this message translates to:
  /// **'Unlink {provider}?'**
  String unlinkAccountPrompt(Object provider);

  /// No description provided for @unlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get unlock;

  /// No description provided for @unlockAccount.
  ///
  /// In en, this message translates to:
  /// **'Unlock Account'**
  String get unlockAccount;

  /// No description provided for @unlockUltraBitrate.
  ///
  /// In en, this message translates to:
  /// **'Unlock Ultra Bitrate'**
  String get unlockUltraBitrate;

  /// No description provided for @unmute.
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get unmute;

  /// No description provided for @unsafeDestinationVolume.
  ///
  /// In en, this message translates to:
  /// **'The destination volume cannot safely save files without overwriting them. Choose another volume.'**
  String get unsafeDestinationVolume;

  /// No description provided for @unsafeFileDestination.
  ///
  /// In en, this message translates to:
  /// **'Cannot securely save to this disk. Choose another disk.'**
  String get unsafeFileDestination;

  /// No description provided for @unsupportedEncoderConfig.
  ///
  /// In en, this message translates to:
  /// **'Host does not support the requested encoder configuration'**
  String get unsupportedEncoderConfig;

  /// No description provided for @unsupportedSignInMethod.
  ///
  /// In en, this message translates to:
  /// **'Unsupported sign-in method'**
  String get unsupportedSignInMethod;

  /// No description provided for @up.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get up;

  /// No description provided for @upToDate.
  ///
  /// In en, this message translates to:
  /// **'Up to date'**
  String get upToDate;

  /// No description provided for @update.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get update;

  /// No description provided for @upload.
  ///
  /// In en, this message translates to:
  /// **'Upload'**
  String get upload;

  /// No description provided for @uploadComplete.
  ///
  /// In en, this message translates to:
  /// **'Upload complete'**
  String get uploadComplete;

  /// No description provided for @uploadIncomplete.
  ///
  /// In en, this message translates to:
  /// **'Upload incomplete'**
  String get uploadIncomplete;

  /// No description provided for @useAsExtendedDisplay.
  ///
  /// In en, this message translates to:
  /// **'Use as Extended Display'**
  String get useAsExtendedDisplay;

  /// No description provided for @useEvenDimensionsSuchAs19201080.
  ///
  /// In en, this message translates to:
  /// **'Use even dimensions, such as 1920×1080.'**
  String get useEvenDimensionsSuchAs19201080;

  /// No description provided for @username.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get username;

  /// No description provided for @verification.
  ///
  /// In en, this message translates to:
  /// **'Verification'**
  String get verification;

  /// No description provided for @verificationCodeSentTo.
  ///
  /// In en, this message translates to:
  /// **'Code sent to {email}'**
  String verificationCodeSentTo(Object email);

  /// No description provided for @verificationEmailFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to send verification email; please try again later'**
  String get verificationEmailFailed;

  String get mailRejected;

  String get errorCodeReference;

  String get errorCodeReferenceOpen;

  String get errorCodeReferenceUnavailable;

  /// No description provided for @verificationExpired.
  ///
  /// In en, this message translates to:
  /// **'Verification expired'**
  String get verificationExpired;

  /// No description provided for @verificationExpiredPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Verification expired. Please try again.'**
  String get verificationExpiredPleaseTryAgain;

  /// No description provided for @verificationFailed.
  ///
  /// In en, this message translates to:
  /// **'Verification failed'**
  String get verificationFailed;

  /// No description provided for @verificationLabel.
  ///
  /// In en, this message translates to:
  /// **'Verification:'**
  String get verificationLabel;

  /// No description provided for @verificationRateLimit.
  ///
  /// In en, this message translates to:
  /// **'Verification code requested too frequently; please wait before retrying'**
  String get verificationRateLimit;

  /// No description provided for @verifySignIn.
  ///
  /// In en, this message translates to:
  /// **'Verify & Sign In'**
  String get verifySignIn;

  /// No description provided for @verifyingTheSecurityKey.
  ///
  /// In en, this message translates to:
  /// **'Verifying the security key'**
  String get verifyingTheSecurityKey;

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// No description provided for @video.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get video;

  /// No description provided for @videoBitrate.
  ///
  /// In en, this message translates to:
  /// **'Video Bitrate'**
  String get videoBitrate;

  /// No description provided for @videoChangesHint.
  ///
  /// In en, this message translates to:
  /// **'Changes to image quality, frame rate and encoding take effect on the next connection. Disconnect before changing access permissions or security settings.'**
  String get videoChangesHint;

  /// No description provided for @videoCodec.
  ///
  /// In en, this message translates to:
  /// **'Video Codec'**
  String get videoCodec;

  /// No description provided for @viewBack.
  ///
  /// In en, this message translates to:
  /// **'View / Back'**
  String get viewBack;

  /// No description provided for @viewOnly.
  ///
  /// In en, this message translates to:
  /// **'View Only'**
  String get viewOnly;

  /// No description provided for @viewOnlyLabel.
  ///
  /// In en, this message translates to:
  /// **'View Only'**
  String get viewOnlyLabel;

  /// No description provided for @viewOnlyMode.
  ///
  /// In en, this message translates to:
  /// **'View Only'**
  String get viewOnlyMode;

  /// No description provided for @viewOnlyReconnectForInput.
  ///
  /// In en, this message translates to:
  /// **'View only (reconnect for input)'**
  String get viewOnlyReconnectForInput;

  /// No description provided for @viewRequest.
  ///
  /// In en, this message translates to:
  /// **'View request'**
  String get viewRequest;

  /// No description provided for @viewThisScreen.
  ///
  /// In en, this message translates to:
  /// **'view this screen'**
  String get viewThisScreen;

  /// No description provided for @virtualAudioAttachFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not attach the host virtual audio device. Please retry'**
  String get virtualAudioAttachFailed;

  /// No description provided for @virtualDisplayCreationFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not create a virtual display on the host. Try again.'**
  String get virtualDisplayCreationFailed;

  /// No description provided for @virtualDisplayDetails.
  ///
  /// In en, this message translates to:
  /// **'{width} × {height} · {refreshRate} Hz · Virtual display #{index}{suffix}'**
  String virtualDisplayDetails(
    Object width,
    Object height,
    Object refreshRate,
    Object index,
    Object suffix,
  );

  /// No description provided for @virtualDisplayRequirements.
  ///
  /// In en, this message translates to:
  /// **'The host needs a virtual display driver or Screen Recording permission.'**
  String get virtualDisplayRequirements;

  /// No description provided for @virtualDisplaysRequireMacos123OrLater.
  ///
  /// In en, this message translates to:
  /// **'Virtual displays require macOS 12.3 or later.'**
  String get virtualDisplaysRequireMacos123OrLater;

  /// No description provided for @visualControllerMapperLiveTester.
  ///
  /// In en, this message translates to:
  /// **'Visual Controller Mapper & Live Tester'**
  String get visualControllerMapperLiveTester;

  /// No description provided for @waitSeconds.
  ///
  /// In en, this message translates to:
  /// **'Wait {seconds}s'**
  String waitSeconds(Object seconds);

  /// No description provided for @waitingForBrowserAuthorization.
  ///
  /// In en, this message translates to:
  /// **'Waiting for browser authorization'**
  String get waitingForBrowserAuthorization;

  /// No description provided for @waitingForRelayPeer.
  ///
  /// In en, this message translates to:
  /// **'Waiting for relay peer'**
  String get waitingForRelayPeer;

  /// No description provided for @waitingForSystemPermission.
  ///
  /// In en, this message translates to:
  /// **'Waiting for system permission…'**
  String get waitingForSystemPermission;

  /// No description provided for @waitingForTheOtherDeviceToPaste.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the other device to paste'**
  String get waitingForTheOtherDeviceToPaste;

  /// No description provided for @wakeAlreadyOnline.
  ///
  /// In en, this message translates to:
  /// **'{device} is already online; no wake needed.'**
  String wakeAlreadyOnline(Object device);

  /// No description provided for @wakeOnLanRequirements.
  ///
  /// In en, this message translates to:
  /// **'Wake on LAN requires Ethernet and “Wake for network access” in System Settings.'**
  String get wakeOnLanRequirements;

  /// No description provided for @wakeUpWol.
  ///
  /// In en, this message translates to:
  /// **'Wake Up (WoL)'**
  String get wakeUpWol;

  /// No description provided for @wakeViaLan.
  ///
  /// In en, this message translates to:
  /// **'Sent a wake signal to {device} over the local network. If it isn\'t on the same Wi-Fi/LAN, an online PC on that network must help wake it.'**
  String wakeViaLan(Object device);

  /// No description provided for @wakeViaPeers.
  ///
  /// In en, this message translates to:
  /// **'Sent a wake signal to {device} (over the local network and with help from {count} online device(s)). Please wait 15-60 seconds.'**
  String wakeViaPeers(Object device, Object count);

  /// No description provided for @waylandPortalHint.
  ///
  /// In en, this message translates to:
  /// **'Check the Wayland remote desktop portal and try again.'**
  String get waylandPortalHint;

  String get dismissForSession;

  String get showNetworkQualityWarnings;

  /// No description provided for @weakNetworkNotice.
  ///
  /// In en, this message translates to:
  /// **'Unstable network. Video and input may be delayed.'**
  String get weakNetworkNotice;

  /// No description provided for @wechat.
  ///
  /// In en, this message translates to:
  /// **'WeChat'**
  String get wechat;

  /// No description provided for @wechatLabel.
  ///
  /// In en, this message translates to:
  /// **'WeChat'**
  String get wechatLabel;

  /// No description provided for @window.
  ///
  /// In en, this message translates to:
  /// **'Window'**
  String get window;

  /// No description provided for @windowsFrameRateLimit.
  ///
  /// In en, this message translates to:
  /// **'The requested frame rate of {requested} FPS exceeds the Windows host limit of {limit} FPS.'**
  String windowsFrameRateLimit(Object requested, Object limit);

  /// No description provided for @wirelessDisplayEligibility.
  ///
  /// In en, this message translates to:
  /// **'Only phones, tablets and Macs on this account can be wireless displays.'**
  String get wirelessDisplayEligibility;

  /// No description provided for @wirelessDisplayInvitation.
  ///
  /// In en, this message translates to:
  /// **'Wireless display invitation'**
  String get wirelessDisplayInvitation;

  /// No description provided for @wirelessDisplayInvite.
  ///
  /// In en, this message translates to:
  /// **'“{device}” ({deviceId}) on your account wants to use this Mac as a wireless display.\n\nAllow its desktop to appear in a window or full screen?'**
  String wirelessDisplayInvite(Object device, Object deviceId);

  /// No description provided for @wirelessDisplayLimit.
  ///
  /// In en, this message translates to:
  /// **'Limit of {limit} wireless displays reached'**
  String wirelessDisplayLimit(Object limit);

  /// No description provided for @wirelessDisplayLimitHint.
  ///
  /// In en, this message translates to:
  /// **'Use up to 8 phones or tablets on this account as wireless displays.'**
  String get wirelessDisplayLimitHint;

  /// No description provided for @wirelessExtendedDisplayConnected.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display connected'**
  String get wirelessExtendedDisplayConnected;

  /// No description provided for @wirelessExtendedDisplays.
  ///
  /// In en, this message translates to:
  /// **'Wireless Extended Displays'**
  String get wirelessExtendedDisplays;

  /// No description provided for @working.
  ///
  /// In en, this message translates to:
  /// **'Working…'**
  String get working;

  /// No description provided for @youAcceptedThisLayout.
  ///
  /// In en, this message translates to:
  /// **'You accepted this layout.'**
  String get youAcceptedThisLayout;

  /// No description provided for @youCanTStartARemoteSessionOnThisDevice.
  ///
  /// In en, this message translates to:
  /// **'You can\'t start a remote session on this device'**
  String get youCanTStartARemoteSessionOnThisDevice;

  /// No description provided for @yourSignInCredentialsExpired.
  ///
  /// In en, this message translates to:
  /// **'Your sign-in credentials expired'**
  String get yourSignInCredentialsExpired;

  /// No description provided for @hostDisplaySettings.
  ///
  /// In en, this message translates to:
  /// **'Remote Windows display settings'**
  String get hostDisplaySettings;

  /// No description provided for @hostDisplayScale.
  ///
  /// In en, this message translates to:
  /// **'System display scale'**
  String get hostDisplayScale;

  /// No description provided for @hostDisplayRefreshRate.
  ///
  /// In en, this message translates to:
  /// **'Display refresh rate'**
  String get hostDisplayRefreshRate;

  /// No description provided for @hostDisplayOrientation.
  ///
  /// In en, this message translates to:
  /// **'Host display orientation'**
  String get hostDisplayOrientation;

  /// No description provided for @hostDisplayHdr.
  ///
  /// In en, this message translates to:
  /// **'System HDR'**
  String get hostDisplayHdr;

  /// No description provided for @hostDisplayUpdated.
  ///
  /// In en, this message translates to:
  /// **'Updated remote display settings'**
  String get hostDisplayUpdated;

  /// No description provided for @hostDisplayFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not change the remote display settings'**
  String get hostDisplayFailed;

  /// No description provided for @rotateDefault.
  ///
  /// In en, this message translates to:
  /// **'Default orientation'**
  String get rotateDefault;

  /// No description provided for @rotateClockwise.
  ///
  /// In en, this message translates to:
  /// **'90° clockwise'**
  String get rotateClockwise;

  /// No description provided for @rotateHalfTurn.
  ///
  /// In en, this message translates to:
  /// **'180° rotation'**
  String get rotateHalfTurn;

  /// No description provided for @rotateCounterclockwise.
  ///
  /// In en, this message translates to:
  /// **'90° counterclockwise'**
  String get rotateCounterclockwise;

  /// No description provided for @sessionVirtualDisplay.
  ///
  /// In en, this message translates to:
  /// **'Virtual screen'**
  String get sessionVirtualDisplay;

  /// No description provided for @createVirtualDisplay.
  ///
  /// In en, this message translates to:
  /// **'Create virtual screen'**
  String get createVirtualDisplay;

  /// No description provided for @configureVirtualDisplay.
  ///
  /// In en, this message translates to:
  /// **'Adjust virtual screen'**
  String get configureVirtualDisplay;

  /// No description provided for @removeVirtualDisplay.
  ///
  /// In en, this message translates to:
  /// **'Close virtual screen'**
  String get removeVirtualDisplay;

  /// No description provided for @virtualDisplayWidth.
  ///
  /// In en, this message translates to:
  /// **'Width (px)'**
  String get virtualDisplayWidth;

  /// No description provided for @virtualDisplayHeight.
  ///
  /// In en, this message translates to:
  /// **'Height (px)'**
  String get virtualDisplayHeight;

  /// No description provided for @virtualDisplayRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh rate (Hz)'**
  String get virtualDisplayRefresh;

  /// No description provided for @virtualDisplayLimits.
  ///
  /// In en, this message translates to:
  /// **'Up to 3840 × 2160 at 240 Hz. The stream also follows the host and connection limits.'**
  String get virtualDisplayLimits;

  /// No description provided for @virtualDisplayAdjustHint.
  ///
  /// In en, this message translates to:
  /// **'Adjusting the mode reconnects the virtual screen. Windows may move open apps to another display.'**
  String get virtualDisplayAdjustHint;

  /// No description provided for @virtualDisplayInvalidMode.
  ///
  /// In en, this message translates to:
  /// **'Use even dimensions of at least 320 px. The longer side can be up to 3840 px and the shorter side up to 2160 px. Enter a whole refresh rate from 30 to 240 Hz.'**
  String get virtualDisplayInvalidMode;

  /// No description provided for @virtualDisplayDriverRequired.
  ///
  /// In en, this message translates to:
  /// **'Install the Virtual Extended Display Driver in the remote Windows device\'s settings, then try again.'**
  String get virtualDisplayDriverRequired;

  /// No description provided for @virtualDisplayApplying.
  ///
  /// In en, this message translates to:
  /// **'Setting up the virtual screen…'**
  String get virtualDisplayApplying;

  /// No description provided for @virtualDisplayRemoving.
  ///
  /// In en, this message translates to:
  /// **'Closing the virtual screen…'**
  String get virtualDisplayRemoving;

  /// No description provided for @virtualDisplayReady.
  ///
  /// In en, this message translates to:
  /// **'Virtual screen ready at {width} × {height}, {refreshRate} Hz'**
  String virtualDisplayReady(Object width, Object height, Object refreshRate);

  /// No description provided for @virtualDisplayRemoved.
  ///
  /// In en, this message translates to:
  /// **'Virtual screen closed'**
  String get virtualDisplayRemoved;

  /// No description provided for @virtualDisplayFailed.
  ///
  /// In en, this message translates to:
  /// **'The remote device could not apply the virtual screen change.'**
  String get virtualDisplayFailed;

  /// No description provided for @virtualDisplayStreamFailed.
  ///
  /// In en, this message translates to:
  /// **'The virtual screen could not be streamed. The session returned to another display.'**
  String get virtualDisplayStreamFailed;

  /// No description provided for @virtualDisplayRestricted.
  ///
  /// In en, this message translates to:
  /// **'Virtual screens require an unlocked remote Windows device and both devices signed in to the same account.'**
  String get virtualDisplayRestricted;

  /// No description provided for @virtualDisplayTimedOut.
  ///
  /// In en, this message translates to:
  /// **'The remote device has not confirmed the virtual screen change. Check the display list before retrying.'**
  String get virtualDisplayTimedOut;

  /// No description provided for @mainBackground.
  ///
  /// In en, this message translates to:
  /// **'Main window background'**
  String get mainBackground;

  /// No description provided for @chooseBackground.
  ///
  /// In en, this message translates to:
  /// **'Choose image'**
  String get chooseBackground;

  /// No description provided for @changeBackground.
  ///
  /// In en, this message translates to:
  /// **'Change image'**
  String get changeBackground;

  /// No description provided for @backgroundFile.
  ///
  /// In en, this message translates to:
  /// **'Choose a local image'**
  String get backgroundFile;

  /// No description provided for @backgroundUrl.
  ///
  /// In en, this message translates to:
  /// **'Use an image URL'**
  String get backgroundUrl;

  /// No description provided for @backgroundUrlHint.
  ///
  /// In en, this message translates to:
  /// **'Enter a direct image URL starting with https:// or http://'**
  String get backgroundUrlHint;

  /// No description provided for @backgroundRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get backgroundRemove;

  /// No description provided for @backgroundError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the background. Check the file or link and use an image no larger than 64 MB.'**
  String get backgroundError;

  /// No description provided for @backgroundDeleteError.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t delete the background copy. Check file permissions and try again.'**
  String get backgroundDeleteError;

  /// No description provided for @backgroundAccent.
  ///
  /// In en, this message translates to:
  /// **'Match the background color'**
  String get backgroundAccent;

  /// No description provided for @backgroundAccentNeutral.
  ///
  /// In en, this message translates to:
  /// **'No distinct color found. Your previous accent is still in use.'**
  String get backgroundAccentNeutral;

  /// No description provided for @accentColor.
  ///
  /// In en, this message translates to:
  /// **'Accent color'**
  String get accentColor;

  /// No description provided for @accentReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get accentReset;

  /// No description provided for @accentPresets.
  ///
  /// In en, this message translates to:
  /// **'Presets'**
  String get accentPresets;

  /// No description provided for @accentHex.
  ///
  /// In en, this message translates to:
  /// **'Hex color'**
  String get accentHex;

  /// No description provided for @shellAssistance.
  ///
  /// In en, this message translates to:
  /// **'Shell assistance'**
  String get shellAssistance;

  /// No description provided for @shellWindowTitle.
  ///
  /// In en, this message translates to:
  /// **'Remote shell · {device}'**
  String shellWindowTitle(Object device);

  /// No description provided for @shellWaitingForApproval.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the remote device to allow remote shell access…'**
  String get shellWaitingForApproval;

  /// No description provided for @shellConnected.
  ///
  /// In en, this message translates to:
  /// **'Remote · {device}'**
  String shellConnected(Object device);

  /// No description provided for @shellDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Remote shell disconnected'**
  String get shellDisconnected;

  /// No description provided for @shellConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to open remote shell'**
  String get shellConnectionFailed;

  /// No description provided for @shellTerminalLabel.
  ///
  /// In en, this message translates to:
  /// **'Remote terminal'**
  String get shellTerminalLabel;

  /// No description provided for @shellErrorSessionEnded.
  ///
  /// In en, this message translates to:
  /// **'The remote session has ended'**
  String get shellErrorSessionEnded;

  /// No description provided for @shellErrorUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The peer does not support shell assistance or the transport is unavailable'**
  String get shellErrorUnavailable;

  /// No description provided for @shellErrorDenied.
  ///
  /// In en, this message translates to:
  /// **'The remote device declined shell assistance'**
  String get shellErrorDenied;

  /// No description provided for @shellErrorBusy.
  ///
  /// In en, this message translates to:
  /// **'The remote device cannot accept shell assistance right now'**
  String get shellErrorBusy;

  /// No description provided for @shellErrorApprovalTimeout.
  ///
  /// In en, this message translates to:
  /// **'Timed out waiting for the remote device to respond'**
  String get shellErrorApprovalTimeout;

  /// No description provided for @shellCredentials.
  ///
  /// In en, this message translates to:
  /// **'Shell credentials'**
  String get shellCredentials;

  /// No description provided for @shellManageCredentials.
  ///
  /// In en, this message translates to:
  /// **'Manage'**
  String get shellManageCredentials;

  /// No description provided for @shellDeleteSelectedCredential.
  ///
  /// In en, this message translates to:
  /// **'Delete selected entry'**
  String get shellDeleteSelectedCredential;

  /// No description provided for @shellSelectedCredentialDeleted.
  ///
  /// In en, this message translates to:
  /// **'Selected entry deleted.'**
  String get shellSelectedCredentialDeleted;

  /// No description provided for @shellCredentialDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not delete the entry.'**
  String get shellCredentialDeleteFailed;

  /// No description provided for @shellCloudCredential.
  ///
  /// In en, this message translates to:
  /// **'Cloud'**
  String get shellCloudCredential;

  /// No description provided for @shellLocalCredential.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get shellLocalCredential;

  /// No description provided for @shellCloudLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Cloud entries could not be loaded.'**
  String get shellCloudLoadFailed;

  /// No description provided for @shellNoCredentials.
  ///
  /// In en, this message translates to:
  /// **'No saved entries.'**
  String get shellNoCredentials;

  /// No description provided for @actionClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get actionClose;

  /// No description provided for @layoutsTitle.
  ///
  /// In en, this message translates to:
  /// **'Key layouts'**
  String get layoutsTitle;

  /// No description provided for @layoutsManage.
  ///
  /// In en, this message translates to:
  /// **'Manage layouts'**
  String get layoutsManage;

  /// No description provided for @layoutsMy.
  ///
  /// In en, this message translates to:
  /// **'My layouts'**
  String get layoutsMy;

  /// No description provided for @layoutsInbox.
  ///
  /// In en, this message translates to:
  /// **'Inbox'**
  String get layoutsInbox;

  /// No description provided for @layoutsMarket.
  ///
  /// In en, this message translates to:
  /// **'Marketplace'**
  String get layoutsMarket;

  /// No description provided for @layoutsMine.
  ///
  /// In en, this message translates to:
  /// **'Your listings'**
  String get layoutsMine;

  /// No description provided for @layoutsGame.
  ///
  /// In en, this message translates to:
  /// **'Search games'**
  String get layoutsGame;

  /// No description provided for @layoutsAllGames.
  ///
  /// In en, this message translates to:
  /// **'All games'**
  String get layoutsAllGames;

  /// No description provided for @layoutsSearch.
  ///
  /// In en, this message translates to:
  /// **'Search by name or ID'**
  String get layoutsSearch;

  /// No description provided for @layoutsSearchButton.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get layoutsSearchButton;

  /// No description provided for @layoutsName.
  ///
  /// In en, this message translates to:
  /// **'Layout name'**
  String get layoutsName;

  /// No description provided for @layoutsSelectButton.
  ///
  /// In en, this message translates to:
  /// **'Select button'**
  String get layoutsSelectButton;

  /// No description provided for @layoutsButtonChoice.
  ///
  /// In en, this message translates to:
  /// **'{index} - {label}'**
  String layoutsButtonChoice(Object index, Object label);

  /// No description provided for @layoutsButtonName.
  ///
  /// In en, this message translates to:
  /// **'Button name'**
  String get layoutsButtonName;

  /// No description provided for @layoutsButtonNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a button name with 1 to 32 characters.'**
  String get layoutsButtonNameInvalid;

  /// No description provided for @layoutsButtonTextRejected.
  ///
  /// In en, this message translates to:
  /// **'Button text failed review. Edit the text and try again.'**
  String get layoutsButtonTextRejected;

  /// No description provided for @layoutsBack.
  ///
  /// In en, this message translates to:
  /// **'Back to list'**
  String get layoutsBack;

  /// No description provided for @layoutsDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete layout'**
  String get layoutsDelete;

  /// No description provided for @layoutsDeletePrompt.
  ///
  /// In en, this message translates to:
  /// **'Delete this layout from your account?'**
  String get layoutsDeletePrompt;

  /// No description provided for @layoutsPublished.
  ///
  /// In en, this message translates to:
  /// **'Published'**
  String get layoutsPublished;

  /// No description provided for @layoutsRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected in review'**
  String get layoutsRejected;

  /// No description provided for @layoutsIconPending.
  ///
  /// In en, this message translates to:
  /// **'Icon under review. The preset will publish automatically if approved.'**
  String get layoutsIconPending;

  /// No description provided for @layoutsIconUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Icon review is unavailable. Please submit again later.'**
  String get layoutsIconUnavailable;

  /// No description provided for @layoutsIconUpdateRejected.
  ///
  /// In en, this message translates to:
  /// **'New icon not approved. Your previous preset is unchanged.'**
  String get layoutsIconUpdateRejected;

  /// No description provided for @layoutsDeleteListing.
  ///
  /// In en, this message translates to:
  /// **'Delete listing'**
  String get layoutsDeleteListing;

  /// No description provided for @layoutsDeleteListingPrompt.
  ///
  /// In en, this message translates to:
  /// **'Delete this public submission?'**
  String get layoutsDeleteListingPrompt;

  /// No description provided for @layoutsListingDeleted.
  ///
  /// In en, this message translates to:
  /// **'Listing deleted.'**
  String get layoutsListingDeleted;

  /// No description provided for @layoutsAccept.
  ///
  /// In en, this message translates to:
  /// **'Accept layout'**
  String get layoutsAccept;

  /// No description provided for @layoutsAcceptPrompt.
  ///
  /// In en, this message translates to:
  /// **'Accept this layout and add it to your account?'**
  String get layoutsAcceptPrompt;

  /// No description provided for @layoutsAdd.
  ///
  /// In en, this message translates to:
  /// **'Add to my layouts'**
  String get layoutsAdd;

  /// No description provided for @layoutsImported.
  ///
  /// In en, this message translates to:
  /// **'Added to your layouts.'**
  String get layoutsImported;

  /// No description provided for @layoutsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No matching layouts'**
  String get layoutsEmpty;

  /// No description provided for @layoutsConflict.
  ///
  /// In en, this message translates to:
  /// **'The layouts changed. Refresh and try again.'**
  String get layoutsConflict;

  /// No description provided for @layoutsIdentifier.
  ///
  /// In en, this message translates to:
  /// **'Layout ID {id}'**
  String layoutsIdentifier(Object id);

  /// No description provided for @layoutsEngagement.
  ///
  /// In en, this message translates to:
  /// **'{game} - {uses} users - {shares} accepted shares'**
  String layoutsEngagement(Object game, Object uses, Object shares);

  /// No description provided for @zeroOrRange.
  ///
  /// In en, this message translates to:
  /// **'Enter 0 or {min}–{max}.'**
  String zeroOrRange(Object min, Object max);

  /// No description provided for @lockPinMenu.
  ///
  /// In en, this message translates to:
  /// **'Lock screen PIN…'**
  String get lockPinMenu;

  /// No description provided for @lockPinTitle.
  ///
  /// In en, this message translates to:
  /// **'Windows Lock Screen PIN'**
  String get lockPinTitle;

  /// No description provided for @lockPinPausedHint.
  ///
  /// In en, this message translates to:
  /// **'Automatic unlock did not complete last time and is paused. Save your PIN again to resume.'**
  String get lockPinPausedHint;

  /// No description provided for @lockPinSavedHint.
  ///
  /// In en, this message translates to:
  /// **'A Windows lock screen PIN is encrypted and saved for this device and will be filled automatically when the lock screen is detected.'**
  String get lockPinSavedHint;

  /// No description provided for @lockPinEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Encrypted and stored only in this Mac\'s Keychain to automatically unlock locked Windows devices under the same account.'**
  String get lockPinEmptyHint;

  /// No description provided for @lockPinPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Enter a 4–127 digit PIN'**
  String get lockPinPlaceholder;

  /// No description provided for @lockPinInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a numeric PIN of 4 to 127 digits'**
  String get lockPinInvalid;

  /// No description provided for @lockPinRemoved.
  ///
  /// In en, this message translates to:
  /// **'Lock screen PIN removed for this device'**
  String get lockPinRemoved;

  /// No description provided for @lockPinSaved.
  ///
  /// In en, this message translates to:
  /// **'Lock screen PIN saved for this device'**
  String get lockPinSaved;

  /// No description provided for @lockPinKeychainError.
  ///
  /// In en, this message translates to:
  /// **'Unable to access Keychain to save the lock screen PIN'**
  String get lockPinKeychainError;

  /// No description provided for @lockPinOpenInputFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not bring up the Windows lock screen PIN field; please unlock manually'**
  String get lockPinOpenInputFailed;

  /// No description provided for @lockPinAutofillFailed.
  ///
  /// In en, this message translates to:
  /// **'Automatic lock screen PIN entry failed; please enter it manually'**
  String get lockPinAutofillFailed;

  /// No description provided for @lockPinAutofillPausedNotice.
  ///
  /// In en, this message translates to:
  /// **'Automatic unlock did not complete last time; PIN autofill is paused until you save it again'**
  String get lockPinAutofillPausedNotice;

  /// No description provided for @lockPinStateUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to update the local lock screen PIN state'**
  String get lockPinStateUpdateFailed;

  /// No description provided for @yuv444FallbackSuffix.
  ///
  /// In en, this message translates to:
  /// **' (Fallback 4:2:0)'**
  String get yuv444FallbackSuffix;

  /// No description provided for @yuv444FallbackToast.
  ///
  /// In en, this message translates to:
  /// **'This decoder does not support YUV 4:4:4; fell back to YUV 4:2:0'**
  String get yuv444FallbackToast;

  /// No description provided for @yuv444Hint.
  ///
  /// In en, this message translates to:
  /// **'Preserves full chroma detail for sharper text and code; uses more bitrate and falls back to 4:2:0 if unsupported'**
  String get yuv444Hint;

  /// No description provided for @outputVolume.
  ///
  /// In en, this message translates to:
  /// **'Output volume'**
  String get outputVolume;

  /// No description provided for @nativeResolutionOption.
  ///
  /// In en, this message translates to:
  /// **'{width} × {height} (Native)'**
  String nativeResolutionOption(Object width, Object height);

  /// No description provided for @nativeFpsOption.
  ///
  /// In en, this message translates to:
  /// **'{fps} FPS (Native)'**
  String nativeFpsOption(Object fps);

  /// No description provided for @confirmTargetAction.
  ///
  /// In en, this message translates to:
  /// **'{action} “{target}”?'**
  String confirmTargetAction(Object action, Object target);

  /// No description provided for @listSeparator.
  ///
  /// In en, this message translates to:
  /// **', '**
  String get listSeparator;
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
