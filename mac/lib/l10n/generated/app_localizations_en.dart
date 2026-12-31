// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get sessionSignOut => "Sign out after control ends";

  @override
  String get sessionSignOutConfirm => "This will request a system sign-out and close apps when this and future control sessions on this computer end. Save your work first. You can turn this off at any time.";

  @override
  String get sessionSignOutUnavailable => "Sign-out unavailable on this connection";

  @override
  String get sessionSignOutPending => "Wait for the remote computer to confirm before disconnecting.";

  @override
  String get sessionSignOutFailed => "Could not sign out. Check system permissions on this computer.";

  @override
  String get allowSessionClipboard => 'Allow clipboard sharing in remote sessions';

  @override
  String get sessionClipboardScope => 'Shares text, images and files through the clipboard in either role. Turning this off preserves device preferences and does not affect standalone file transfer.';

  @override
  String get sessionClipboardLocked => 'While this device is being controlled, sharing can only be turned off. You can turn it back on after the session.';

  @override
  String get factorPhoneSetupOnMobile => 'Pair a phone in Account and security in the mobile app.';

  @override
  String get factorPhoneManage => 'Manage phone approval';

  @override
  String get factorEmailSend => 'Send an email code';

  @override
  String get factorEmailCode => 'Email code';

  @override
  String get factorEmailSent => 'Enter the 6-digit code sent to';

  @override
  String get factorEmailRetry => 'Resend email code';

  @override
  String get factorEmailWrong => 'The email code is incorrect or has expired.';

  @override
  String get factorEmailExisting => 'Use the code sent by email';

  @override
  String get hardwareKeyLinuxHint => 'Connect one FIDO2 key. Enter its PIN if required, then touch it. Leave blank for on-key biometric verification.';

  @override
  String get hardwareKeyLinuxPin => 'Security key PIN (optional)';

  @override
  String get hardwareKeyLinuxFailed => 'Check that libfido2 is installed and one FIDO2 key supporting user verification is connected.';

  @override
  String get factorPhoneSend => 'Request phone approval';

  @override
  String get factorPhoneInstructions => 'Open Osmium on your paired phone, check the device, enter these digits and approve.';

  @override
  String get factorPhoneWaiting => 'Waiting for approval on your phone';

  @override
  String get hardwareKeyTitle => 'Hardware key';

  @override
  String get hardwareKeyCreate => 'Add a hardware key';

  @override
  String get hardwareKeySignIn => 'Sign in with a hardware key';

  @override
  String get hardwareKeyPick => 'Choose a hardware key';

  @override
  String get hardwareKeyLabel => 'Key name';

  @override
  String get hardwareKeyCreateHelp => 'Verify your password, then follow the system prompt. The private key stays in the secure hardware.';

  @override
  String get hardwareKeyNoLocal => 'No hardware key is saved here. Sign in another way and add one in Account and security.';

  @override
  String get hardwareKeyFailed => 'Hardware verification did not finish. Check hardware support and the system screen lock, or sign in another way.';

  @override
  String get hardwareKeyAdded => 'Hardware key added for quick sign-in.';

  @override
  String get hardwareKeyNameLimit => 'Enter a key name of up to 40 characters.';

  @override
  String get termAdmin => 'Request administrator access';

  @override
  String get termAdminHost => "Request administrator access here";

  @override
  String get termAdminPrompt => "The controller is requesting administrator access in this terminal. Allow only a trusted controller. System authorization is still required. Enter exit to return to the regular shell.";

  @override
  String get termAdminInfo => "Stay in this terminal after approval. Confirm the Windows authorization prompt on the host, or follow the prompt here for macOS and Linux. Enter exit to return to the regular shell.";

  @override
  String get termAdminDenied => 'Authorization was denied or unavailable on this computer.';

  @override
  String get termAdminRequested => "Authorization requested. Follow the system prompt.";

  @override
  String get termLeftKey => '←';

  @override
  String get termRightKey => '→';

  @override
  String get termUpKey => '↑';

  @override
  String get termDownKey => '↓';

  @override
  String get termTitle => 'Terminal';

  @override
  String get termList => 'Terminals';

  @override
  String get termLocal => 'Local terminals';

  @override
  String get termNew => 'New terminal';

  @override
  String get termRefresh => 'Refresh';

  @override
  String get termOpen => 'Open';

  @override
  String get termDetach => 'Detach';

  @override
  String get termTerminate => 'Terminate';

  @override
  String get termEndConfirm => 'This closes the terminal and ends its running tasks. This cannot be undone.';

  @override
  String get termCancel => 'Cancel';

  @override
  String get termOK => 'OK';

  @override
  String get termEmpty => 'No terminals yet';

  @override
  String get termLoading => 'Loading terminals';

  @override
  String get termDefault => 'Default shell';

  @override
  String get termPowerShell => 'PowerShell';

  @override
  String get termCmd => 'Command Prompt';

  @override
  String get termShell => 'System shell';

  @override
  String get termGit => 'Git terminal';

  @override
  String get termGitBash => 'Git Bash';

  @override
  String get termAttached => 'Attached';

  @override
  String get termIdle => 'Detached';

  @override
  String get termUnavailable => 'Terminal unavailable. Check encryption and input permissions.';

  @override
  String get termDenied => 'The remote computer declined terminal access.';

  @override
  String get termBusy => 'The terminal is busy or the session limit was reached.';

  @override
  String get termWait => 'Waiting for approval';

  @override
  String get termEnded => 'Terminal disconnected.';

  @override
  String get termTimeout => 'Approval timed out. Try again.';

  @override
  String get termOld => 'This version supports a single terminal only. Closing the window ends that terminal.';

  @override
  String get termIdleTime => 'Terminal idle timeout';

  @override
  String get termIdleInfo => 'End detached terminals after 1 to 10080 minutes. The default is 1440 minutes.';

  @override
  String get termMinutes => ' min';

  @override
  String get termHours => ' h';

  @override
  String get termSeconds => ' s';

  @override
  String get termRetained => 'Idle timeout after detaching';

  @override
  String get termElapsed => 'Running time';

  @override
  String get termLeft => 'Remaining';

  @override
  String get termManage => 'Manage terminals';

  @override
  String get termBack => 'Back to list';

  @override
  String get termKeys => 'Shortcuts';

  @override
  String get termCopy => 'Copy selection';

  @override
  String get termPaste => 'Paste';

  @override
  String get termPasteConfirm => 'The clipboard contains line breaks or control characters. Pasting could run commands immediately. Continue?';

  @override
  String get termClear => 'Clear screen';

  @override
  String get termInterrupt => 'Interrupt';

  @override
  String get termUp => 'Previous command';

  @override
  String get termDown => 'Next command';

  @override
  String get termFind => 'Find';

  @override
  String get termZoomIn => 'Larger font';

  @override
  String get termZoomOut => 'Smaller font';

  @override
  String get termResetFont => 'Reset font size';

  @override
  String get termKeyboard => 'Keyboard';

  @override
  String get termExpired => 'This terminal has ended. Refresh the list.';

  @override
  String get termDefaultInfo => 'Prefer PowerShell and fall back to cmd.';

  @override
  String get termQuick => 'Quick keys';

  @override
  String get termAuth => "Allow terminal management during this encrypted session. Detached processes remain until the idle timeout. Only verified same-account connections skip repeated approval.";

  @override
  String get termLocalInfo => 'Manage terminals kept on this computer. Terminating a session ends its running tasks.';

  @override
  String get termMore => 'More actions';

  @override
  String get termCtrl => 'Ctrl';

  @override
  String get termAlt => 'Alt';

  @override
  String get termTab => 'Tab';

  @override
  String get termEsc => 'Esc';

  @override
  String get termHome => 'Home';

  @override
  String get termEnd => 'End';

  @override
  String get termEnter => 'Enter';

  @override
  String get termSwitch => 'Switch terminal';

  @override
  String get termTooLong => 'Paste is limited to 128 KiB. Split this text into smaller parts.';

  @override
  String get termSession => 'Session';

  @override
  String get termLocalOnly => 'Host terminals can only be managed locally.';

  @override
  String get inkMode => 'Annotate';

  @override
  String get inkPencil => 'Pencil';

  @override
  String get inkWatercolor => 'Watercolor';

  @override
  String get inkCrayon => 'Crayon';

  @override
  String get inkArrow => 'Arrow';

  @override
  String get inkRectangle => 'Rectangle';

  @override
  String get inkOval => 'Ellipse';

  @override
  String get inkErase => 'Erase stroke';

  @override
  String get inkUndo => 'Undo';

  @override
  String get inkRedo => 'Redo';

  @override
  String get inkColor => 'Color';

  @override
  String get inkWidth => 'Width';

  @override
  String get inkClear => 'Clear annotations';

  @override
  String get inkClose => 'End annotation';

  @override
  String get inkShared => 'Visible on host';

  @override
  String get inkPrivate => 'Only visible to me';

  @override
  String get inkThrough => 'Interact through annotations';

  @override
  String get inkDraw => 'Resume drawing';

  @override
  String get inkMove => 'Move toolbar';

  @override
  String get inkTools => 'Pens and shapes';

  @override
  String get inkLocalOnly => 'Annotations are temporarily local only';

  @override
  String get steamAccount => 'Sign in or switch Steam account';

  @override
  String get steamSwitch => 'Choose account and launch';

  @override
  String get steamGuest => 'This opens the Steam account chooser on the target PC and may restart an idle Steam client. Only use a trusted PC. For a temporary login, add an account, turn off Remember me and scan the QR code with Steam Mobile. Sign out in Steam before leaving. Disconnecting does not sign you out.';

  @override
  String get steamLibrary => 'Steam library';

  @override
  String get steamLibraryHint => 'Browse Steam games and software installed on your Windows PC';

  @override
  String get steamSearch => 'Search by name or Steam AppID';

  @override
  String get steamRefresh => 'Rescan';

  @override
  String get steamInstalled => 'Installed';

  @override
  String get steamAdded => 'Added';

  @override
  String get steamSelect => 'Choose an app';

  @override
  String get steamAdd => 'Add to Quick Launch';

  @override
  String get steamEmpty => 'No installed apps match your search.';

  @override
  String get steamPartial => 'Some libraries are unavailable. Other apps are shown.';

  @override
  String get steamMissing => 'Steam was not found on this PC.';

  @override
  String get steamGameMissing => 'This app was not found on the target PC. Rescan the Steam library.';

  @override
  String get steamOfflineHost => 'The PC is offline. Its Steam library is unavailable.';

  @override
  String get steamNotSupported => 'Update Osmium on the target Windows PC to a version with Steam library support.';

  @override
  String get steamUnavailable => 'Steam information is temporarily unavailable. Try again later.';

  @override
  String get steamDisabled => 'Enable Quick Launch on the Windows PC and sign in with the same account.';

  @override
  String get steamBusy => 'An app or update is active in Steam. Finish it on the target PC before switching modes.';

  @override
  String get steamRestart => 'Steam could not switch modes safely. Exit Steam normally on the target PC and try again.';

  @override
  String get accountPickerTitle => "Switch accounts";

  @override
  String get accountPickerAdd => "Add account";

  @override
  String get accountPickerCurrent => "Current account";

  @override
  String get accountPickerSwitch => "Switch";

  @override
  String get accountPickerRemove => "Remove from device";

  @override
  String get accountPickerForget => "You will need to sign in again on this device. Your account and cloud data will be kept.";

  @override
  String get accountPickerFailed => "Could not verify the account or save the session. Try again later.";

  @override
  String get accountPickerBusy => "Finish the remote session or account operation first.";

  @override
  String get accountPickerExpired => "Session expired. Sign in again.";

  @override
  String get accountPickerNoEmail => "No linked email";

  @override
  String get accountPickerEmpty => "No other accounts saved on this device.";

  @override
  String get steamOfflineUnavailable => "Steam did not confirm offline mode. Sign in on the target PC and finish updating the game first.";

  @override
  String get steamInvalidClient => 'The Steam client could not be verified as signed by Valve. Launch cancelled.';

  @override
  String get steamTitle => 'Steam launch mode';

  @override
  String get steamGlobal => 'Default for all Steam apps';

  @override
  String get steamSpecific => 'Launch mode for this app';

  @override
  String get steamInherit => 'Use global setting';

  @override
  String get steamAsk => 'Always ask';

  @override
  String get steamOnline => 'Launch online';

  @override
  String get steamOffline => 'Launch offline';

  @override
  String get steamRemember => 'Remember for this app';

  @override
  String get steamNote => 'Switching modes may restart Steam. Offline mode requires a previous sign-in and completed updates. Some apps still require online verification.';

  @override
  String get steamPolicyHint => 'Shared across devices on this account. Per-app choices override the global setting.';

  @override
  String get steamSettings => 'Steam launch settings';

  @override
  String get steamOverrides => 'App overrides';

  @override
  String get steamSaveFailed => 'Could not sync Steam preferences. Try again later.';

  @override
  String get steamChoose => 'Choose how to launch';

  @override
  String get steamConfirm => 'Confirm';

  @override
  String get steamCancel => 'Cancel';

  @override
  String get steamBack => 'Back';

  @override
  String get steamNext => 'Next';

  @override
  String get steamPrevious => 'Previous';

  @override
  String get steamManage => 'Manage';

  @override
  String get steamLaunch => 'Launch';

  @override
  String get steamPublisher => 'Publisher';

  @override
  String get steamVersion => 'File version';

  @override
  String get steamBuild => 'Steam build ID';

  @override
  String get steamSize => 'Installed size';

  @override
  String get steamId => 'AppID';

  @override
  String get steamAbout => 'About';

  @override
  String get steamCommunity => 'Community hub';

  @override
  String get steamWorkshop => 'Workshop';

  @override
  String get steamOpenWorkshop => 'Open Workshop in Steam';

  @override
  String get steamNoWorkshop => 'This app does not support Steam Workshop';

  @override
  String get steamNoDescription => 'Store information is unavailable. You can still launch this app.';

  @override
  String get steamUnknown => 'Unavailable';

  @override
  String get steamAuthHint => 'Complete any sign-in or launch options in Steam on the target PC.';

  @override
  String get steamTarget => 'Target PC';

  @override
  String get steamNoHost => 'No online Windows PC has Quick Launch enabled.';

  @override
  String get steamLoading => 'Loading Steam library';

  @override
  String get steamOpenError => 'Could not open the link. Try again later.';

  @override
  String get steamDetails => 'View details';

  @override
  String get steamAlreadyAdded => 'This app is already in Quick Launch for this PC.';

  @override
  String get steamSaved => 'Saved';

  @override
  String get crashReporting => 'Send error and crash reports';

  @override
  String get crashReportingHint => 'While signed in, share your account UID, sign-in method, exception message, stack trace and environment with administrators. Turning this off clears pending reports.';

  @override
  String get crashReportingFailed => 'Could not save the reporting preference. Check local storage permissions.';

  @override
  String get factorPassword => 'Sign-in password';

  @override
  String get factorOtp => '6-digit authenticator code';

  @override
  String get factorFailed => 'Verification could not be completed. Try again later.';

  @override
  String get factorPhoneTitle => 'Phone approval';

  @override
  String get factorPhoneDenied => 'This sign-in was denied.';

  @override
  String get factorPhoneExpired => 'The request expired. Start sign-in again.';

  @override
  String get factorPhoneDisable => 'Disable phone approval';

  @override
  String get factorPhoneDisabled => 'Phone approval disabled.';

  @override
  String get factorPhoneConfirm => 'Confirm';

  @override
  String get factorPhoneSeconds => 'Time left';

  @override
  String get factorPhoneUseCode => 'Use authenticator';

  @override
  String get hardwareKeyCancel => 'Cancel';

  @override
  String get cloudProviderLabel => 'Cloud services by';

  @override
  String get cloudProviderLambda => 'Λ Lambda';

  @override
  String get cloudProviderAnd => 'and';

  @override
  String get cloudProviderAliyun => 'Aliyun';

  @override
  String get feedbackTitle => 'Feedback';

  @override
  String get feedbackSuggest => 'Suggestions';

  @override
  String get feedbackNew => 'New report';

  @override
  String get feedbackMine => 'My reports';

  @override
  String get feedbackUpdate => 'Add to report';

  @override
  String get feedbackUpload => 'Upload and continue';

  @override
  String get feedbackLatest => 'Upload latest session';

  @override
  String get feedbackLocal => 'Local session logs (up to 6, 10 MB total)';

  @override
  String get feedbackHint => 'Selected logs are uploaded in full with public IP addresses removed. Local addresses are preserved. Only you and administrators can view the logs. Preview them before attaching them to a new or existing report.';

  @override
  String get feedbackSizeExceeded => 'Selected logs exceed 10 MB. Choose fewer or smaller logs and try again.';

  @override
  String get feedbackLegacy => 'Older log, account unverified';

  @override
  String get feedbackHost => 'Host';

  @override
  String get feedbackController => 'Controller';

  @override
  String get feedbackEmpty => 'No local session logs yet. You can still submit a report.';

  @override
  String get feedbackManual => 'Sign in to Osmium inside the feedback page in this app. To attach local logs, sign in to the official service in the app first.';

  @override
  String get feedbackOpenFailed => 'Could not open feedback. Try again or sign in manually inside the app without logs.';

  @override
  String get feedbackWeb => 'Sign in manually';

  @override
  String get feedbackReadFailed => 'Couldn\'t read local logs. You can still submit feedback.';

  @override
  String get superScreen => 'Super Screen';

  @override
  String get superScreenStart => 'Enable Super Screen';

  @override
  String get superScreenAdjust => 'Adjust Super Screen';

  @override
  String get superScreenExit => 'Exit Super Screen';

  @override
  String get superScreenHint => 'Only the virtual display stays on. The remote PC screens may briefly light up when changing modes. Exiting or disconnecting restores the layout. Same account only. Choose 30-240 Hz, up to 144 Hz at 4K.';

  @override
  String get superScreenLocal => 'This screen';

  @override
  String get superScreenPreset => 'Choose a preset or customize below';

  @override
  String get superScreenInvalid => 'Enter even sizes from 320 to 3840 px, up to 2160 on the short side. Use 30-240 Hz within the 4K 144 Hz pixel rate.';

  @override
  String get aBXYFaceSwapActive => 'A/B & X/Y face swap active';

  @override
  String get about => 'About';

  @override
  String get absoluteMouseMode => 'Absolute Mouse Mode';

  @override
  String get accessCode => 'Access code';

  @override
  String get accessCodeLabel => 'Access Code';

  @override
  String get accessDeniedWhileReadingTheTargetFolder =>
      'Access denied while reading the target folder.';

  @override
  String get accessSecurity => 'Access & Security';

  @override
  String get accessibility => 'Accessibility';

  @override
  String get accessibilityPermissionHint =>
      'Allow Accessibility for Osmium in System Settings.';

  @override
  String accessibleFoldersHint(Object folders) {
    return 'Accessible folders include $folders and their subfolders.';
  }

  @override
  String get accessibleRootHint =>
      'Includes the root folder and mounted external drives, except some virtual system folders.';

  @override
  String get account => 'Account';

  @override
  String accountActionPrompt(Object action) {
    return '$action account?';
  }

  @override
  String get accountEmail => 'Account Email';

  @override
  String get accountLinkedElsewhere =>
      'This account is already linked to another Osmium account';

  @override
  String get accountLockedHint =>
      'Account is currently locked; please unlock it first';

  @override
  String get accountRequiredForSession =>
      'Only signed-in accounts in good standing can start a remote session; the host doesn\'t need to sign in';

  @override
  String get accountSecurity => 'Account & Security';

  @override
  String get accountSecurityLock => 'Account Security Lock';

  @override
  String get accountServiceUnavailable => 'Account service unavailable';

  @override
  String get actionCancel => 'Cancel';

  @override
  String get actionConfirm => 'OK';

  @override
  String get actionContinue => 'Continue';

  @override
  String get actionDelete => 'Delete';

  @override
  String get actionFailedTryAgain => 'Action failed. Try again.';

  @override
  String get actionOk => 'OK';

  @override
  String get actionRemove => 'Remove';

  @override
  String get actionRetry => 'Retry';

  @override
  String get actionSave => 'Save';

  @override
  String get active => ' (Active)';

  @override
  String get activeLabel => 'Active';

  @override
  String get activityMonitor => 'Activity Monitor';

  @override
  String get add => 'Add';

  @override
  String get addAndManage => 'Add and manage';

  @override
  String get addApp => 'Add App';

  @override
  String get addDisplay => 'Add display';

  @override
  String get addFolder => 'Add folder';

  @override
  String get addMapping => 'Add mapping';

  @override
  String get addPermissionHint =>
      'Use + below the permissions list to add the app. Restart Osmium after granting Screen Recording permission.';

  @override
  String get addQuickLaunchApp => 'Add Quick Launch App';

  @override
  String get addRule => 'Add rule';

  @override
  String get advancedOptions => 'Advanced options';

  @override
  String get afterEachSession => 'After each session';

  @override
  String get allComputers => 'All Computers';

  @override
  String get allow => 'Allow';

  @override
  String get allowCaptureSettingsDuringSession =>
      'Allow capture settings to be changed during remote control';

  @override
  String get allowControllerFileTransfers => 'Allow controller file transfers';

  @override
  String get allowFileTransfersBetweenMyDevices =>
      'Allow file transfers between my devices';

  @override
  String get allowKeyboardAndMouseControl => 'Allow keyboard and mouse control';

  @override
  String get allowScreenRecording => 'Allow screen recording';

  @override
  String get macPermissionHelp => 'Already enabled?';

  @override
  String get macPermissionRepairHint =>
      'In System Settings, open Privacy & Security. Choose Screen & System Audio Recording for screen sharing or Accessibility for keyboard and mouse control.\n\nIf the switch is already on, select the old Osmium entry and click - to remove it. Click + to add the current app and turn it on. Quit and reopen Osmium after granting screen recording access.';

  @override
  String get macPermissionInstallHint =>
      'Copy Osmium to Applications, quit this copy, then open Osmium from Applications and grant access there.';

  @override
  String get revealCurrentApp => 'Show current app in Finder';

  @override
  String get allowLabel => 'Allow';

  @override
  String get allowMapping => 'Allow mapping';

  @override
  String get allowMyDevicesToAccessThisFolder =>
      'Allow my devices to access this folder';

  @override
  String get allowOpenAtLoginInSystemSettings =>
      'Allow Open at Login in System Settings';

  @override
  String get allowPortMapping => 'Allow port mapping?';

  @override
  String get allowPrivacyScreen => 'Allow privacy screen';

  @override
  String get allowQuickLaunch => 'Allow Quick Launch';

  @override
  String get allowRemoteAssist => 'Allow Remote Assist';

  @override
  String get allowRemoteInputControl => 'Allow Remote Input Control';

  @override
  String get allowRemotePowerControlFromSameAccount =>
      'Allow remote power control from same account';

  @override
  String get allowRemoteShellAssistance => 'Allow remote shell assistance?';

  @override
  String get allowViewingOnly => 'Allow viewing only';

  @override
  String get alternateSignInHint =>
      'You can still use email, QR code or a login key.';

  @override
  String get appReadyForRemoteControl =>
      'App window is in the foreground. Starting remote control...';

  @override
  String get appUpgradeRequired =>
      'This app version is no longer supported. Update to the latest version.';

  @override
  String get appearance => 'Appearance';

  @override
  String get audio => 'Audio';

  @override
  String get audioInput => 'Audio & Input';

  @override
  String get audioOn => 'Audio On';

  @override
  String get audioPermissions => 'Audio & Permissions';

  @override
  String get authenticatingFileChannel => 'Authenticating file channel';

  @override
  String get authorizationExpired => 'Authorization expired';

  @override
  String get authorizationTimedOutPleaseTryAgain =>
      'Authorization timed out; please try again';

  @override
  String get authorizationWasnTCompletedPleaseTryAgain =>
      'Authorization wasn\'t completed. Please try again.';

  @override
  String get authorizeRemoteAccess => 'Authorize remote access';

  @override
  String get authorizeRemoteAccess1PermissionNeeded =>
      'Authorize remote access (1 permission needed)';

  @override
  String get authorizeRemoteAccess2PermissionsNeeded =>
      'Authorize remote access (2 permissions needed)';

  @override
  String get auto => 'Auto';

  @override
  String get autoAdjustBitrate => 'Auto-Adjust Bitrate';

  @override
  String get autoGeneratedOrCustomUsername =>
      'Auto-generated or custom username';

  @override
  String get autoLabel => 'Auto';

  @override
  String automaticOrByteRange(Object min, Object max) {
    return 'Use 0 for automatic or enter $min–$max bytes';
  }

  @override
  String get automationPermissionHint =>
      'In System Settings → Automation, allow Osmium to control System Events.';

  @override
  String get av1HardwareUnsupported =>
      'This Mac cannot decode AV1 in hardware. Choose a different codec in Settings.';

  @override
  String get av1Unavailable => 'AV1 (unavailable)';

  @override
  String get avatar => 'Avatar';

  @override
  String get avatarChangeCooldown =>
      'Your avatar was changed recently. Try again later.';

  @override
  String avatarRetry(Object remaining) {
    return 'Try changing your avatar again in $remaining.';
  }

  @override
  String get avatarReviewApproved => 'Avatar approved and updated.';

  @override
  String get avatarReviewRejected =>
      'Avatar not approved. See the message center.';

  @override
  String get avatarReviewRejectedBody =>
      'Your previous avatar is unchanged. Choose a clear, still image that meets the community guidelines and upload it in your account settings.';

  @override
  String get avatarReviewRejectedTitle => 'Avatar not approved';

  @override
  String get avatarReviewUnavailable =>
      'Avatar review is unavailable. Upload again later.';

  @override
  String get avatarSizeOrFormatError =>
      'Avatar image is invalid or exceeds the size limit';

  @override
  String get avatarZoom => 'Avatar zoom';

  @override
  String get back => 'Back';

  @override
  String get beingControlled => 'Being Controlled';

  @override
  String get blacklistedByHost =>
      'The host account has blacklisted your account; connection refused';

  @override
  String blankUsesDefault(Object defaultValue) {
    return 'Leave blank for default ($defaultValue)';
  }

  @override
  String get block => 'Block';

  @override
  String get blockController => 'Block controller…';

  @override
  String get blockTheCurrentController => 'Block the current controller?';

  @override
  String get blocklist => 'Blocklist';

  @override
  String get blocklistIsEmpty => 'Blocklist is empty';

  @override
  String get bossKey => 'Boss key';

  @override
  String get bossKeyCaptureHint => 'Press a shortcut combination…';

  @override
  String get bossKeyConflict => 'Conflicts with a built-in session shortcut.';

  @override
  String get bossKeyInvalid => 'Use a modifier with A-Z, 0-9, or F1-F24.';

  @override
  String get bossKeyRegisterFailed =>
      'Could not register this shortcut. Try another combination.';

  @override
  String get bossKeyResetDefault => 'Reset to default';

  @override
  String get bossKeyShortcutTitle => 'Boss key shortcut';

  @override
  String get bounceDockIconOnConnection => 'Bounce Dock icon on connection';

  @override
  String get browserVerificationHint =>
      'Finish verification in your browser to continue signing in.';

  @override
  String get buttonA => 'Button A';

  @override
  String get buttonB => 'Button B';

  @override
  String get buttonX => 'Button X';

  @override
  String get buttonY => 'Button Y';

  @override
  String get bypassLocalProxy => 'Bypass local proxy';

  @override
  String byteCount(Object count) {
    return '$count bytes';
  }

  @override
  String get canTFindOsmiumInTheList => 'Can’t find Osmium in the list?';

  @override
  String get canTStartTheMicrophone => 'Can\'t start the microphone';

  @override
  String get cancel => 'Cancel';

  @override
  String get cancelLabel => 'Cancel';

  @override
  String get cannotAccessThisFolderChooseAnotherFolder =>
      'Cannot access this folder. Choose another folder.';

  @override
  String get cannotConnectToThisDeviceItself =>
      'Cannot connect to this device itself';

  @override
  String get cannotEstablishAnEncryptedFileChannel =>
      'Cannot establish an encrypted file channel.';

  @override
  String get cannotReadFolder => 'Cannot read folder.';

  @override
  String get captureEncoding => 'Capture & Encoding';

  @override
  String get captureGamepadInBackground => 'Capture Gamepad in Background';

  @override
  String get captureLocalCursor => 'Capture Local Cursor';

  @override
  String get capturePolicy => 'Capture Policy';

  @override
  String get captureSecurity => 'Capture & Security';

  @override
  String get captureSystemKeys => 'Capture System Keys';

  @override
  String get change => 'Change';

  @override
  String get changeAvatar => 'Change Avatar';

  @override
  String get changeEmail => 'Change Email';

  @override
  String get changeImage => 'Change Image';

  @override
  String characterLimit(Object max) {
    return 'Up to $max characters';
  }

  @override
  String get checkForUpdates => 'Check for updates';

  @override
  String get checkRemoteAccessAgain => 'Check remote access again';

  @override
  String get checkTheSignInDetailsBeforeConfirming =>
      'Check the sign-in details before confirming';

  @override
  String get checking => 'Checking…';

  @override
  String get chooseADeviceToUseAsADisplay =>
      'Choose a device to use as a display';

  @override
  String get chooseAJpgPngOrBmpImageUp =>
      'Choose a JPG, PNG or BMP image up to 64 MB.';

  @override
  String get chooseAppOrFolder =>
      'Please select or enter a folder or executable path first.';

  @override
  String get chooseFolder => 'Choose Folder';

  @override
  String get chooseImage => 'Choose Image';

  @override
  String get chooseSaveLocation => 'Choose save location';

  @override
  String get clear => 'Clear';

  @override
  String get clearBinding => 'Clear Binding';

  @override
  String get clearRecentConnections => 'Clear recent connections?';

  @override
  String get clientUpdateRequired => 'Client update required';

  @override
  String get clipboard => 'Clipboard';

  @override
  String get clipboardFileDirection => 'Clipboard file direction';

  @override
  String get clipboardLimitMib => 'Clipboard limit (MiB)';

  @override
  String clipboardReadyToPaste(Object name) {
    return 'Ready to paste $name';
  }

  @override
  String get clipboardSizeLimit => 'Clipboard size limit';

  @override
  String get clipboardSync => 'Clipboard sync';

  @override
  String get clipboardSyncCanceled => 'Clipboard sync canceled';

  @override
  String get clipboardSyncDenied => 'The host has not allowed clipboard sync';

  @override
  String get clipboardSyncDisabled => 'Clipboard sync is off';

  @override
  String get clipboardSyncEnabled => 'Clipboard sync is on';

  @override
  String get clipboardSyncFailed => 'Clipboard sync failed';

  @override
  String get clipboardSyncHint =>
      'Text, images and other clipboard content over the limit cannot be pasted.';

  @override
  String get clipboardSyncPaused => 'Clipboard sync paused';

  @override
  String get clipboardSyncPending =>
      'Enabled locally, waiting for the host to confirm';

  @override
  String clipboardSyncStatusLabel(Object prefix) {
    return '${prefix}Show clipboard sync status';
  }

  @override
  String get clipboardSyncedFromHost => 'Clipboard synced from host';

  @override
  String get clipboardSyncedToHost => 'Clipboard synced to host';

  @override
  String get clipboardTooLargeToPaste => 'Clipboard too large to paste';

  @override
  String get clipboardTransferFailed => 'Clipboard not synced';

  @override
  String get closeAndDisconnect => 'Close and disconnect';

  @override
  String get closeRemoteWindowPrompt =>
      'Closing this window will disconnect this remote session.';

  @override
  String get closeTheFileTransferWindowAndTryAgain =>
      'Close the file transfer window and try again.';

  @override
  String get closeTheRemoteWindow => 'Close the remote window?';

  @override
  String get cloudRelayConnectionTimedOut => 'Cloud relay connection timed out';

  @override
  String get cloudRelayOnly => 'Cloud relay only';

  @override
  String get code => 'Code: ';

  @override
  String get codeConfirmation => 'Code + confirmation';

  @override
  String get commandKeyMapping => 'Command key mapping';

  @override
  String get compact => 'Compact';

  @override
  String get completeYourAccountSecuritySetup =>
      'Complete your account security setup';

  @override
  String get confirm => 'Confirm';

  @override
  String get confirmBeforeClosingARemoteWindow =>
      'Confirm before closing a remote window';

  @override
  String get confirmPassword => 'Confirm Password';

  @override
  String get confirmPasswordLabel => 'Confirm password';

  @override
  String get confirmRecoveryEmail => 'Confirm recovery email';

  @override
  String get confirmSignInOnYourPhone => 'Confirm sign-in on your phone';

  @override
  String get confirmUpload => 'Confirm & Upload';

  @override
  String get confirmationTimedOut => 'Confirmation timed out.';

  @override
  String get connect => 'Connect';

  @override
  String get connectADeviceToAddAMapping =>
      'Connect a device to add a mapping.';

  @override
  String get connectAsDisplay => 'Connect as display';

  @override
  String get connectDevice => 'Connect device';

  @override
  String get connectToADeviceToEnableMappings =>
      'Connect to a device to enable mappings.';

  @override
  String get connected => 'Connected';

  @override
  String connectedCount(Object count) {
    return '$count connected';
  }

  @override
  String get connecting => ' · Connecting…';

  @override
  String get connectingLabel => 'Connecting…';

  @override
  String connectingTo(Object device) {
    return 'Connecting to $device...';
  }

  @override
  String get connectingToTheCloudRelay => 'Connecting to the cloud relay';

  @override
  String connectionException(Object error) {
    return 'Connection error: $error';
  }

  @override
  String get connectionFailed => 'Connection Failed';

  @override
  String get connectionLost => 'Connection lost';

  @override
  String get connectionPromptsOff => 'Connection prompts off';

  @override
  String get connectionPromptsOn => 'Connection prompts on';

  @override
  String connectionRejectedReason(Object reason) {
    return 'Connection rejected - $reason';
  }

  @override
  String get ipv6Direct => 'IPv6 direct connections';

  @override
  String get ipv6DirectHint =>
      'Both devices must enable this for new connections to use IPv6. Direct connections use IPv4 by default. LAN connections always use IPv4.';

  @override
  String get conservativeNatPunch => 'Conservative NAT Punch';

  @override
  String get constantFrameRateHint =>
      'Send frames at the target rate even when the screen is unchanged.';

  @override
  String get contactingTheHost => 'Contacting the host';

  @override
  String get continueLabel => 'Continue';

  @override
  String get controlling => 'Controlling';

  @override
  String get controlCenter => 'Control Center';

  @override
  String get controlPartnerDevice => 'Control Partner Device';

  @override
  String get controlThisDevice => 'control this device';

  @override
  String get controller => 'Controller';

  @override
  String controllerAndHost(Object controller, Object host) {
    return '$controller is controlling $host';
  }

  @override
  String get controllerBehavior => 'Controller Behavior';

  @override
  String get controllerHostOnly => 'Controller → Host only';

  @override
  String get copied => 'Copied ✓';

  @override
  String get copyAndPasteBothWays => 'Copy and paste both ways';

  @override
  String get copyClose => 'Copy & Close';

  @override
  String get copyDeviceId => 'Copy Device ID';

  @override
  String get copySetupKey => 'Copy setup key';

  @override
  String get copyShare => 'Copy & Share';

  @override
  String get couldNotChangeThisMacosSetting =>
      'Could not change this macOS setting.';

  @override
  String get couldNotCheckForUpdates => 'Could not check for updates.';

  @override
  String get couldNotConnectToCloudRelay => 'Could not connect to Cloud Relay';

  @override
  String get couldNotConnectToTheRemoteDevice =>
      'Could not connect to the remote device.';

  @override
  String get couldNotGenerateQrCode => 'Could not generate QR code.';

  @override
  String get couldNotGetTheTwoStepVerificationKey =>
      'Could not get the two-step verification key.';

  @override
  String get couldNotLoadHistory => 'Could not load history.';

  @override
  String get couldNotLoadTheNativeEngine => 'Could not load the native engine.';

  @override
  String get couldNotOpenBrowser => 'Could not open browser.';

  @override
  String get couldNotOpenFileTransfer => 'Could not open file transfer.';

  @override
  String get couldNotOpenSessionWindow => 'Could not open session window.';

  @override
  String get couldNotOpenSystemSettings => 'Could not open System Settings.';

  @override
  String get couldNotOpenTheFolderPicker => 'Could not open the folder picker.';

  @override
  String get couldNotOpenTheLink => 'Could not open the link';

  @override
  String get couldNotReadAppVersion => 'Could not read app version.';

  @override
  String get couldNotReadHostPermissionsTryAgain =>
      'Could not read host permissions. Try again.';

  @override
  String get couldNotReadImage => 'Could not read image.';

  @override
  String get couldNotReadImageChooseADifferentImage =>
      'Could not read image. Choose a different image.';

  @override
  String get couldNotSignOutThisDevice => 'Could not sign out this device';

  @override
  String get couldNotStartLinking => 'Could not start linking.';

  @override
  String get couldNotStartTheExtendedDisplayStream =>
      'Could not start the extended display stream.';

  @override
  String get couldnTCreateTheLoginKey => 'Couldn\'t create the login key';

  @override
  String get couldnTFindTheAccount => 'Couldn\'t find the account';

  @override
  String get couldnTGetTheLoginKey => 'Couldn\'t get the login key';

  @override
  String get couldnTLoadLinkedPlatformAccounts =>
      'Couldn\'t load linked platform accounts';

  @override
  String get couldnTLoadQuickLaunchApps => 'Couldn\'t load Quick Launch apps';

  @override
  String get couldnTLoadTheAccount => 'Couldn\'t load the account';

  @override
  String get couldnTLoadTheDeviceList => 'Couldn\'t load the device list';

  @override
  String get couldnTRemoveTheLoginKey => 'Couldn\'t remove the login key';

  @override
  String get couldnTRemoveTheRecoveryEmail =>
      'Couldn\'t remove the recovery email';

  @override
  String get couldnTSend => 'Couldn\'t send';

  @override
  String get couldnTSendTheCode => 'Couldn\'t send the code';

  @override
  String get couldnTSetThePassword => 'Couldn\'t set the password';

  @override
  String get couldnTStartLinkingPleaseTryAgain =>
      'Couldn\'t start linking. Please try again.';

  @override
  String get couldnTStartTheSignInPleaseTryAgain =>
      'Couldn\'t start the sign-in. Please try again.';

  @override
  String get couldnTUnlinkPleaseTryAgain =>
      'Couldn\'t unlink. Please try again.';

  @override
  String get couldnTUpdateTheEmail => 'Couldn\'t update the email';

  @override
  String get couldnTUpdateTheProfile => 'Couldn\'t update the profile';

  @override
  String get couldnTUpdateTheRecoveryEmail =>
      'Couldn\'t update the recovery email';

  @override
  String get create => 'Create';

  @override
  String get createAccount => 'Create Account';

  @override
  String get cropAvatar => 'Crop Avatar';

  @override
  String get cropAvatarReset => 'Reset';

  @override
  String get cropAvatarRotate => 'Rotate';

  @override
  String get currentEmail => 'Current Email';

  @override
  String get custom => 'Custom';

  @override
  String get customFrameRate => 'Custom Frame Rate';

  @override
  String get customResolution => 'Custom Resolution';

  @override
  String customResolutionLabel(Object width, Object height) {
    return 'Custom - $width×$height';
  }

  @override
  String get dPadDown => 'D-Pad Down';

  @override
  String get dPadLeft => 'D-Pad Left';

  @override
  String get dPadRight => 'D-Pad Right';

  @override
  String get dPadUp => 'D-Pad Up';

  @override
  String get dailySessionLimit =>
      'You\'ve reached the daily remote-session security threshold. Complete the human verification first.';

  @override
  String get dark => 'Dark';

  @override
  String defaultServerName(Object server) {
    return 'Default server ($server)';
  }

  @override
  String get deleteAccount => 'Delete Account';

  @override
  String deleteItemPrompt(Object name) {
    return 'Delete “$name”?';
  }

  @override
  String get deny => 'Deny';

  @override
  String get destinationExistsOrFolderChanged =>
      'Destination exists or folder changed.';

  @override
  String get destinationFolderChanged => 'Destination folder changed.';

  @override
  String get detailsMode => 'Detailed';

  @override
  String get detectedNetworkAdapter => 'Detected Network Adapter';

  @override
  String get device => 'Device';

  @override
  String get deviceAnnotationsSaveFailed => 'Could not save. Try again later.';

  @override
  String get deviceConfirmationTimedOut => 'Device confirmation timed out';

  @override
  String get deviceDisplayName => 'Device Display Name';

  @override
  String deviceFingerprint(Object fingerprint) {
    return 'Fingerprint  $fingerprint';
  }

  @override
  String get deviceId => 'Device ID';

  @override
  String get deviceIdConflictPleaseTryAgain =>
      'Device ID conflict. Please try again.';

  @override
  String get deviceNameUpdated => 'Device name updated';

  @override
  String get deviceNote => 'Device note';

  @override
  String get deviceOperationFailed =>
      'Operation failed. Please check the network and target computer status.';

  @override
  String get deviceRemoved => 'Device removed';

  @override
  String get deviceSignedOut => 'Device signed out';

  @override
  String get deviceStatusChangedRefreshAndTryAgain =>
      'Device status changed. Refresh and try again.';

  @override
  String get deviceTagBlue => 'Blue';

  @override
  String get deviceTagColor => 'Tag color';

  @override
  String get deviceTagGreen => 'Green';

  @override
  String get deviceTagNone => 'Default color';

  @override
  String get deviceTagOrange => 'Orange';

  @override
  String get deviceTagPurple => 'Purple';

  @override
  String get deviceTagRed => 'Red';

  @override
  String get deviceUnavailable => 'Device unavailable';

  @override
  String get devices => 'Devices';

  @override
  String directAndRelayFailed(Object directError, Object relayError) {
    return 'Connection failed ($directError, $relayError)';
  }

  @override
  String directConnectionRetry(Object attempt, Object total) {
    return 'Retrying direct connection ($attempt/$total)…';
  }

  @override
  String get directP2PConnectionFailed => 'Direct/P2P connection failed';

  @override
  String get directVideoUdpPacketSize => 'Direct video UDP packet size';

  @override
  String get directoryListingExpired =>
      'The directory changed or the listing expired. Refresh to continue.';

  @override
  String get disablePrivacyScreen => 'Disable Privacy Screen';

  @override
  String get disabled => 'Disabled';

  @override
  String get disconnect => 'Disconnect';

  @override
  String get disconnectAndBlockHint =>
      'This ends the remote-control session and blocks this account from controlling devices under your account.';

  @override
  String get disconnectDisplay => 'Disconnect display';

  @override
  String get disconnectLabel => 'Disconnect';

  @override
  String get disconnectRemoteControl => 'Disconnect remote control';

  @override
  String get displayAlreadyConnected => 'Display already connected';

  @override
  String displayAlreadyConnectedLabel(Object device) {
    return '“$device” is already connected as a display';
  }

  @override
  String get displayDeviceBusy =>
      'This device is busy and cannot act as a display.';

  @override
  String get displayInvitationDeclined => 'Display invitation declined.';

  @override
  String displayInviteAccepted(Object device) {
    return '“$device” accepted. Connecting display…';
  }

  @override
  String displayInviteFailed(Object error) {
    return 'Invitation failed – $error';
  }

  @override
  String displayInviteSent(Object device) {
    return 'Invitation sent to “$device”. Confirm on the other device…';
  }

  @override
  String get displayMenu => 'Display';

  @override
  String get displayName => 'Display Name';

  @override
  String get displayNameChangeCooldown =>
      'Your display name was changed recently. Try again later.';

  @override
  String displayNameRetry(Object remaining) {
    return 'Try changing your display name again in $remaining.';
  }

  @override
  String get displaySettings => 'Display settings';

  @override
  String get download => 'Download';

  @override
  String get downloadComplete => 'Download complete';

  @override
  String get downloadIncompleteOrFileAlreadyExists =>
      'Download incomplete or file already exists';

  @override
  String get dragToRepositionScrollOrSlideToZoom =>
      'Drag to reposition, scroll or slide to zoom';

  @override
  String get drives => 'Drives';

  @override
  String get duplicateFilename => 'Duplicate filename';

  @override
  String durationHours(Object hours) {
    return '${hours}h';
  }

  @override
  String durationHoursMinutes(Object hours, Object minutes) {
    return '${hours}h ${minutes}m';
  }

  @override
  String durationMinutes(Object minutes) {
    return '${minutes}m';
  }

  @override
  String durationMinutesSeconds(Object minutes, Object seconds) {
    return '${minutes}m ${seconds}s';
  }

  @override
  String durationSeconds(Object seconds) {
    return '${seconds}s';
  }

  @override
  String get edit => 'Edit';

  @override
  String get editDeviceAnnotations => 'Note and color tag';

  @override
  String get editMapping => 'Edit mapping';

  @override
  String get editMappingText => 'Edit mapping text';

  @override
  String get editText => 'Edit text';

  @override
  String get email => 'Email';

  @override
  String get emailAddress => 'Email Address';

  @override
  String get emailAddressDoesNotMatch => 'Email address does not match.';

  @override
  String emailChangeCooldown(Object remaining) {
    return 'Email can only be changed once every 24 hours; please try again in $remaining';
  }

  @override
  String get emailChangeLimit =>
      'Email can only be changed once every 24 hours; please try again later';

  @override
  String get emailNotLinked => 'Not linked';

  @override
  String get emailVerificationCode => 'Email Verification Code';

  @override
  String get emailCodeSpamHint =>
      'If the email does not arrive, check your spam or junk folder.';

  @override
  String get enable2Fa => 'Enable 2FA';

  @override
  String get enableClipboardFilePastingByDefault =>
      'Enable clipboard file pasting by default';

  @override
  String get enableFixedSecurityCode => 'Enable Fixed security code';

  @override
  String enableGamepadMapping(Object mapping) {
    return 'Enable mapping $mapping';
  }

  @override
  String get enableInput => 'Enable input';

  @override
  String get enableMicrophoneMayPlayOnHost =>
      'Enable microphone (may play on host)';

  @override
  String get enablePrivacyScreen => 'Enable Privacy Screen';

  @override
  String get enableSharedClipboardByDefault =>
      'Enable shared clipboard by default';

  @override
  String get enableTargetFileTransfer =>
      'Enable standalone file transfer on the target device. If it is on, check that the device and server support transfers while remote control is off.';

  @override
  String get enableWindowsFileTransfer =>
      'Enable standalone file transfer in Settings on the Windows host.';

  @override
  String get encoderMode => 'Encoder Mode';

  @override
  String get encodingScaleHint =>
      'Caps the stream encoding size (scales down proportionally; does not change display resolution)';

  @override
  String get encodingSizeHint =>
      'Stream encoding size cap; scales down proportionally without changing the remote display mode';

  @override
  String get encryptedTransport => 'Encrypted Transport';

  @override
  String get encryptionScopeHint =>
      'Applies to the main service when encryption is optional. Other sessions remain encrypted.';

  @override
  String get engineIsnTReady => 'Engine isn\'t ready';

  @override
  String get enter065535 => 'Enter 0–65535';

  @override
  String get enter6DigitCode => 'Enter 6-digit code';

  @override
  String get enterAFolderOrApplicationPathExeApp =>
      'Enter a folder or application path (.exe, .app)';

  @override
  String get enterANameAValidHostAndPorts =>
      'Enter a name, a valid host and ports from 1 to 65535.';

  @override
  String get enterAValidEmailAddress => 'Enter a valid email address';

  @override
  String get enterAnAbsoluteLocalFolderPath =>
      'Enter an absolute local folder path';

  @override
  String get enterAnotherDeviceS9DigitId => 'Enter another device’s 9-digit ID';

  @override
  String get enterAtLeast8Characters => 'Enter at least 8 characters';

  @override
  String get enterDeviceId => 'Enter Device ID';

  @override
  String get enterEmailAddress => 'Enter email address';

  @override
  String enterFpsRange(Object min, Object max) {
    return 'Enter $min–$max FPS';
  }

  @override
  String get enterLoginKeyStartingWithOsmk =>
      'Enter login key starting with osmk_';

  @override
  String get enterPassword => 'Enter password';

  @override
  String enterRangeFromOne(Object max) {
    return 'Enter 1–$max';
  }

  @override
  String get enterRecoveryEmail => 'Enter recovery email';

  @override
  String get enterText => 'Enter text';

  @override
  String get enterTextLabel => 'Enter text…';

  @override
  String get enterThe6DigitEmailCode => 'Enter the 6-digit email code';

  @override
  String get enterTheCodeFromYourAuthenticator =>
      'Enter the code from your authenticator';

  @override
  String get enterYourLoginKey => 'Enter your login key';

  @override
  String get escReleasesTheMouse => 'Esc releases the mouse';

  @override
  String get establishingADirectConnection =>
      'Establishing a direct connection';

  @override
  String get exitFullscreen => 'Exit Fullscreen';

  @override
  String get exitPrivacyModeShortcut =>
      'Press ⌃⌥⇧P locally to exit privacy mode and disconnect.';

  @override
  String get extendThisScreen => 'Extend this screen';

  @override
  String get extendedDisplay => 'Extended display';

  @override
  String get extendedDisplayChange => 'Change';

  @override
  String get extendedDisplaySameAccount =>
      'Wireless extended display only works between devices on the same account';

  @override
  String get externalQr => 'External QR';

  @override
  String get failedToInitializeTheTransport =>
      'Failed to initialize the transport';

  @override
  String get failedToInitializeTheVideoCanvas =>
      'Failed to initialize the video canvas';

  @override
  String get failedToStartTheDecoder => 'Failed to start the decoder';

  @override
  String get fileAccess => 'File access';

  @override
  String get fileAccessRevoked => 'File access revoked';

  @override
  String get fileAlreadyExistsChooseAnotherLocalFolder =>
      'File already exists. Choose another local folder.';

  @override
  String get fileChangedBeforeTransfer => 'File changed before transfer';

  @override
  String get fileChannelConnected => 'File channel connected';

  @override
  String get fileChannelDisconnected => 'File channel disconnected';

  @override
  String get fileDirectConnectionFailed =>
      'Could not establish a direct P2P connection. File transfer requires P2P.';

  @override
  String get fileOperationTimedOut => 'File operation timed out';

  @override
  String get fileProviderSettingsHint =>
      'Enable Osmium File Provider in Login Items & Extensions for Finder progress.';

  @override
  String get fileReadyToPaste => 'File ready to paste';

  @override
  String get fileSaveConflict =>
      'Cannot save file. The destination exists or the disk is unavailable.';

  @override
  String get fileTooLarge => 'File too large';

  @override
  String get fileTransfer => 'File transfer';

  @override
  String get fileTransferComplete => 'File transfer complete';

  @override
  String get fileTransferDisconnected => 'File transfer disconnected';

  @override
  String get fileTransferFailed => 'File transfer failed';

  @override
  String fileTransferTitle(Object device) {
    return 'File transfer · $device';
  }

  @override
  String get fixedCodeLengthHint =>
      'Use at least four characters for the fixed security code.';

  @override
  String get fixedFrameRate => 'Fixed Frame Rate';

  @override
  String get fixedSecurityCode => 'Fixed security code';

  @override
  String get fixedSecurityCodeLabel => 'Fixed security code';

  @override
  String get folderPath => 'Folder path';

  @override
  String get folderUnavailable => 'Folder unavailable';

  @override
  String get frameRateLimit => 'Frame Rate Limit';

  @override
  String get fullControl => 'Full Control';

  @override
  String get fullscreen => 'Fullscreen';

  @override
  String get fullscreenLabel => 'Fullscreen';

  @override
  String gamepadBindingAssigned(Object button, Object target) {
    return 'Bound [$button] to $target';
  }

  @override
  String gamepadBindingCleared(Object button) {
    return 'Cleared binding for [$button]';
  }

  @override
  String gamepadListening(Object button) {
    return 'Listening for [$button] — press any controller button or move a stick...';
  }

  @override
  String get gamepadMapper => 'Gamepad Mapper';

  @override
  String get gamepadTestHint =>
      'Click any button, D-pad, trigger, or stick on the diagram to customize its binding';

  @override
  String get general => 'General';

  @override
  String get generate => 'Generate';

  @override
  String get generatedMapping => 'Generated Mapping';

  @override
  String get grantAccess => 'Grant access';

  @override
  String get grantFileAccess => 'Grant file access';

  @override
  String get grantMicrophoneAccess => 'Grant microphone access';

  @override
  String get granted => 'Granted';

  @override
  String get guide => 'Guide';

  @override
  String get hardwareEncoderUnavailable =>
      'Host hardware encoder is unavailable. Switch to Auto encoding or check GPU drivers';

  @override
  String get hardwareEncoding => 'Hardware encoding';

  @override
  String get hdrStreaming => 'HDR streaming';

  @override
  String get hdrStreamingHint =>
      'Stream in 10-bit PQ with automatic tone mapping when the host uses HDR';

  @override
  String get hideCode => 'Hide code';

  @override
  String get hidePerformanceStats => 'Hide performance stats';

  @override
  String get holdStartForGamepadMouse => 'Hold Start for Gamepad Mouse';

  @override
  String hostCodecUnsupported(Object codec) {
    return 'The host doesn\'t support $codec mode';
  }

  @override
  String get hostControllerOnly => 'Host → Controller only';

  @override
  String get hostDirectVideoUdpPacketSize =>
      'Host direct video UDP packet size';

  @override
  String hostEncoderInitFailed(Object codec) {
    return 'The host\'s $codec encoder failed to start';
  }

  @override
  String get hostEncoderStopped =>
      'The host encoder stopped responding. Reconnect to continue.';

  @override
  String hostEncoderUnavailable(Object codec) {
    return 'The host can\'t start $codec hardware encoding. Switch codec or use auto.';
  }

  @override
  String get hostEncryptionMismatch =>
      'Encryption setting mismatch: both host and controller must enable or disable encrypted transport';

  @override
  String get hostEndedTheSession => 'Host ended the session';

  @override
  String get hostEngineUnavailable => 'Host engine unavailable.';

  @override
  String get hostPermissionsExpired =>
      'Host permissions expired. Select “Authorize remote access”.';

  @override
  String get hostScreenCaptureInitializationFailed =>
      'Host screen capture initialization failed';

  @override
  String get hostTimedOut => 'Host timed out';

  @override
  String get hostTransferPermissionHint =>
      'Check file transfer permissions in the host’s settings.';

  @override
  String get hostVideoEncoderInitializationFailed =>
      'Host video encoder initialization failed';

  @override
  String get hostVirtualAudioDriverIsUnavailable =>
      'Host virtual audio driver is unavailable';

  @override
  String get hostingRequiresMacos123OrLater =>
      'Hosting requires macOS 12.3 or later.';

  @override
  String get imagesMustBe20MbOrSmaller => 'Images must be 20 MB or smaller.';

  @override
  String get inProgress => 'In Progress';

  @override
  String get inReview => 'In review';

  @override
  String get inUse => 'In use';

  @override
  String get incoming => 'Incoming';

  @override
  String get incomingConnectionAlerts => 'Incoming connection alerts';

  @override
  String incomingConnectionPrompt(
    Object device,
    Object deviceId,
    Object action,
    Object ip,
  ) {
    return '“$device” ($deviceId) wants to $action.\nSource IP is $ip.\n\nAllow this connection?';
  }

  @override
  String get incomingRemoteControlRequest => 'Incoming Remote Control Request';

  @override
  String get incompatibleRemoteVersions =>
      'The two devices use incompatible Osmium versions. Update Osmium on both devices and try again.';

  @override
  String get incorrect2FaCodePleaseTryAgain =>
      'Incorrect 2FA code. Please try again.';

  @override
  String get incorrectAccessCode => 'Incorrect access code';

  @override
  String get incorrectCode => 'Incorrect code';

  @override
  String get incorrectEmailOrPassword => 'Incorrect email or password';

  @override
  String get inputControlNotAllowed =>
      'The target device has not allowed keyboard and mouse control.';

  @override
  String get interfaceLanguage => 'Language';

  @override
  String get invalidAccessCode => 'Invalid access code';

  @override
  String get invalidAuthorizationSession => 'Invalid authorization session';

  @override
  String get invalidDeviceId => 'Invalid device ID';

  @override
  String get invalidOrRevokedLoginKey => 'Invalid or revoked login key.';

  @override
  String get invalidQrSession => 'Invalid QR session';

  @override
  String get invalidResumeRequest => 'Invalid resume request';

  @override
  String get invalidServerAddress =>
      'Enter a valid server address, or leave it empty for the official server';

  @override
  String get invalidSessionOrAccessDenied =>
      'Your session is invalid or you can\'t control this device';

  @override
  String get invalidSignInQrCode =>
      'The sign-in QR code doesn\'t exist or has expired';

  @override
  String invertedAxis(Object axis) {
    return '$axis (inverted)';
  }

  @override
  String get inviting => 'Inviting…';

  @override
  String itemCount(Object count) {
    return '$count items';
  }

  @override
  String get keyGenerationFailed => 'Key generation failed';

  @override
  String get keyNegotiationFailed => 'Key negotiation failed';

  @override
  String get keyboardAndMouse => 'Keyboard and mouse';

  @override
  String get keyboardMousePermissionHint =>
      'Allow both keyboard and mouse control in the system dialog.';

  @override
  String get lanAddress => 'Computer’s local IPv4 address';

  @override
  String get lanAllow => 'Codes match, allow pairing';

  @override
  String get lanAllowControl =>
      'Allow devices on this network to control this computer';

  @override
  String get lanAuthorized => 'Authorized controllers';

  @override
  String get lanBusy => 'The device is busy. Try again later.';

  @override
  String get lanPairingRateLimited =>
      'Too many pairing requests. Try again shortly.';

  @override
  String get lanInvalidPairingCode =>
      'This pairing QR code is no longer valid. Scan the current code on the computer.';

  @override
  String get lanConnected => 'LAN connected';

  @override
  String get lanConnecting => 'Connecting directly over the LAN…';

  @override
  String get lanControlHint =>
      'Nearby devices can request pairing. Check the code and allow pairing before they can connect.';

  @override
  String get lanDenied => 'The request was declined or pairing was canceled.';

  @override
  String get lanDirectHint => 'Not found. Try a direct connection.';

  @override
  String get lanDisconnected => 'LAN disconnected';

  @override
  String get lanEnableHostFirst =>
      'Enable remote control and grant the required system permissions first.';

  @override
  String get lanForgetHint => 'You’ll need to pair again next time.';

  @override
  String get lanFull =>
      'The pairing list is full. Remove an unused device first.';

  @override
  String get lanHostOnly => 'Can only control this computer';

  @override
  String get lanShowPairingQr => 'Pair a phone by QR code';

  @override
  String get lanHidePairingQr => 'Hide QR code';

  @override
  String get lanPairingQrHint =>
      'Scan with Osmium on a phone on the same network. Scanning grants access, so show this code only to trusted devices. It refreshes every minute and expires when used or hidden.';

  @override
  String get lanPairingQrNoNetwork =>
      'No local IPv4 address available. Connect to a local network.';

  @override
  String get lanIdentityMismatch =>
      'The device certificate does not match. Verify the computer before pairing again.';

  @override
  String get lanIncoming => 'Incoming LAN pairing request';

  @override
  String get lanIncomingHint =>
      'Pairing allows this device to access this computer over the local network. Only allow pairing if both devices show the same code.';

  @override
  String get lanInvalidAddress =>
      'Use another device’s private IPv4 address on this network and a port from 1024 to 65535.';

  @override
  String get lanMedia =>
      'Could not establish an encrypted media connection on the LAN.';

  @override
  String get lanNearbyAndPaired => 'Nearby and paired computers';

  @override
  String get lanNoPeers =>
      'No computers found. Enable LAN control on the other computer or enter its local address below.';

  @override
  String get lanNotPaired => 'Not paired';

  @override
  String get lanPair => 'Pair';

  @override
  String get lanPairClosed =>
      'This host requires manual pairing. Allow new pairings on the computer and retry, or update its client.';

  @override
  String get lanPort => 'Port';

  @override
  String get lanProbe => 'Find';

  @override
  String get lanReject => 'Cancel pairing';

  @override
  String get lanRevoke => 'Revoke access';

  @override
  String get lanRevoked =>
      'Access was revoked. Forget the old pairing and pair again.';

  @override
  String get lanSaved => 'Paired';

  @override
  String get lanScanning => 'Scanning…';

  @override
  String get lanSearch => 'Scan again';

  @override
  String get lanSearchFailed =>
      'Search failed. Check your network connection and Local Network permission.';

  @override
  String get lanStorage =>
      'Unable to read or save pairing information on this device.';

  @override
  String get lanSuccess => 'Paired successfully';

  @override
  String get lanTimeout => 'The LAN connection timed out. Try again.';

  @override
  String get lanUnavailable =>
      'No response. Check the network, local network permission and the computer’s LAN settings.';

  @override
  String get lanVerify => 'Waiting for pairing confirmation';

  @override
  String get lanVerifyHint =>
      'Check the code on the other computer and allow pairing there. Cancel if the codes differ.';

  @override
  String get lanVerifying => 'Verifying LAN device…';

  @override
  String get lanWaiting =>
      'Waiting for the paired device to rejoin the network…';

  @override
  String get languageName => 'English';

  @override
  String get languageSystem => 'System';

  @override
  String largeFolderLimit(Object count) {
    return 'Large folder. Showing up to $count items.';
  }

  @override
  String get lastActiveTime => 'Last Active Time';

  @override
  String get lastLoginIp => 'Last Login IP';

  @override
  String get launchAtStartup => 'Launch at Startup';

  @override
  String get launchAtStartupDescription =>
      'Start Osmium automatically when you sign in.';

  @override
  String get launchExitedEarly =>
      'The program exited before its window reached the foreground.';

  @override
  String get launchLocally => 'Launch Locally';

  @override
  String get launchRemoteControl => 'Launch & Remote Control';

  @override
  String get launchTargetNotFound =>
      'No valid application was found at the target path.';

  @override
  String get launchVerifying =>
      'Verifying device status, permissions, and executable...';

  @override
  String get launchWaitingForWindow =>
      'Verified. Starting app and waiting for foreground window...';

  @override
  String get launchWindowTimeout =>
      'Timed out waiting for the program window to reach the foreground.';

  @override
  String launchingApp(Object app) {
    return 'Launching $app';
  }

  @override
  String get layoutExchangeMore => 'Next page';

  @override
  String get layoutExchangePrevious => 'Previous page';

  @override
  String get layoutIconRejectedBody =>
      'Your key mapping icon was not approved. The change is not public. Choose a different icon that meets the community guidelines and resubmit your preset.';

  @override
  String get layoutIconRejectedTitle => 'Key mapping icon not approved';

  @override
  String get layoutShareMessageTitle => 'New key layout shared with you';

  @override
  String get layoutShareSender => 'Sender';

  @override
  String get leftBumperLb => 'Left Bumper LB';

  @override
  String get leftStickClickL3 => 'Left Stick Click L3';

  @override
  String get leftStickXAxis => 'Left Stick X Axis';

  @override
  String get leftStickYAxis => 'Left Stick Y Axis';

  @override
  String get leftTriggerLt => 'Left Trigger LT';

  @override
  String get light => 'Light';

  @override
  String get limitFrameRateAndBitrate => 'Limit frame rate and bitrate';

  @override
  String get link => 'Link';

  @override
  String get linkEmail => 'Link Email';

  @override
  String get linkEmailAndPasswordHint =>
      'Please link an email address and set a login password first';

  @override
  String get linked => 'Linked';

  @override
  String get linkedAccountsLoadFailed =>
      'Unable to load linked accounts right now; please retry';

  @override
  String get linkingIncomplete => 'Linking incomplete';

  @override
  String linuxDecoderResolutionLimit(Object width, Object height) {
    return 'Resolution exceeds the Linux decoder limit. Requested $width×$height.';
  }

  @override
  String get linuxDisplayRequirements =>
      'Use X11 or a Wayland desktop with a remote desktop portal.';

  @override
  String loadMoreCount(Object count) {
    return 'Load more ($count shown)';
  }

  @override
  String get loadingApps => 'Loading apps...';

  @override
  String get loadingLinkedAccounts => 'Loading linked accounts…';

  @override
  String get local => 'Local';

  @override
  String localDeviceLabel(Object device) {
    return '$device (local)';
  }

  @override
  String get localListenerClosed => 'Local listener closed.';

  @override
  String get localListenerFailed => 'Local listener failed.';

  @override
  String get localNetworkDevices => 'Local network devices';

  @override
  String get localPort => 'Local port';

  @override
  String get localPortListenFailed =>
      'Cannot listen on the local port. Check whether it is in use.';

  @override
  String get lock => 'Lock';

  @override
  String get lockAccount => 'Lock Account';

  @override
  String get lockAppWindowWhileControlled => 'Lock app window while controlled';

  @override
  String get lockLabel => 'Lock';

  @override
  String get lockMouse => 'Lock mouse';

  @override
  String get lockOnDisconnectHint =>
      'Lock this screen when hosting ends. Requires Accessibility permission.';

  @override
  String get lockScreenAfterAnIncomingStreamEnds =>
      'Lock screen after an incoming stream ends';

  @override
  String get locked => 'Locked';

  @override
  String get loggedInDevices => 'Logged-in Devices';

  @override
  String get loginHistoryPastYear => 'Login history (past year)';

  @override
  String get loginKey => 'Login Key';

  @override
  String get loginPassword => 'Login Password';

  @override
  String get loginPasswordAlreadySet =>
      'A login password is already set for this account';

  @override
  String get manageBlacklist => 'Manage Blacklist';

  @override
  String get manageKeys => 'Manage Keys';

  @override
  String get manualOnly => 'Manual Only';

  @override
  String get mappingPairHint =>
      'Separate output:input pairs with commas. Each output must be unique.';

  @override
  String get maximumCaptureFrameRate => 'Maximum capture frame rate';

  @override
  String get maximumCaptureResolution => 'Maximum capture resolution';

  @override
  String get maximumLimitOf10LoginKeysReached =>
      'Maximum limit of 10 login keys reached.';

  @override
  String get maximumQuickLaunchAppLimitReached100Apps =>
      'Maximum Quick Launch app limit reached (100 apps).';

  @override
  String get maximumVideoBitrate => 'Maximum video bitrate';

  @override
  String get menuStart => 'Menu / Start';

  @override
  String get messageCenter => 'Message center';

  @override
  String get messageCenterDelete => 'Delete message';

  @override
  String get messageCenterDeleteBody =>
      'This will remove the message from your cloud inbox and all signed-in devices. This cannot be undone.';

  @override
  String get messageCenterDeleteFailed =>
      'Could not delete the message. Refresh and try again.';

  @override
  String get messageCenterDeleteSignIn => 'Sign in to delete messages.';

  @override
  String get messageCenterDeleteTitle => 'Permanently delete this message?';

  @override
  String get messageCenterEmpty => 'No messages';

  @override
  String get messageCenterLoadFailed => 'Could not load messages. Try again.';

  @override
  String get messageCenterMarkAllRead => 'Mark all as read';

  @override
  String get messageCenterMore => 'Load more';

  @override
  String get messageNoEmail => 'No email linked';

  @override
  String get microphone => 'Microphone';

  @override
  String get microphonePassthrough => 'Microphone passthrough';

  @override
  String get min4Characters => 'Min 4 characters';

  @override
  String get missingLoginCredentials => 'Missing login credentials';

  @override
  String get missingSignInCredentialsPleaseTryAgain =>
      'Missing sign-in credentials. Please try again.';

  @override
  String get more => 'More';

  @override
  String get mouseInput => 'Mouse & Input';

  @override
  String get multiControllerSupport => 'Multi-Controller Support';

  @override
  String get muteHostFailed =>
      'Failed to mute host speakers via virtual audio. Please retry';

  @override
  String get muteHostSpeakers => 'Mute host speakers';

  @override
  String get muteHostSpeakersOnConnection => 'Mute host speakers on connection';

  @override
  String get muteWhenUnfocused => 'Mute when unfocused';

  @override
  String get muted => 'Muted';

  @override
  String get mutedLabel => 'Muted';

  @override
  String get myDevice => 'My Device';

  @override
  String get myDevices => 'My Devices';

  @override
  String get name => 'Name';

  @override
  String get navigationBack => 'Back';

  @override
  String get network => 'Network';

  @override
  String get networkOsd => 'Network Monitor';

  @override
  String get networkOsdLarge => 'Large';

  @override
  String get networkOsdMedium => 'Medium';

  @override
  String get networkOsdSize => 'Network Monitor Size';

  @override
  String get networkOsdSmall => 'Small';

  @override
  String osdSignalProtocol(String protocol) {
    return 'Signal $protocol';
  }

  @override
  String osdRelayProtocol(String protocol) {
    return 'Relay $protocol';
  }

  @override
  String get networkOsdTitle => 'Network';

  @override
  String osdLossPercent(Object percent) {
    return 'Loss $percent%';
  }

  @override
  String get osdPositionLocked => 'Lock Overlay Position';

  @override
  String get osdPositionReset => 'Reset Overlay Position';

  @override
  String get performanceOverlay => 'Performance Overlay';

  @override
  String get networkAdapterWakeEnvironment =>
      'Network Adapter & Wake Environment';

  @override
  String networkException(Object error) {
    return 'Network error: $error';
  }

  @override
  String get networkInterrupted => 'Network connection interrupted';

  @override
  String get networkReconnecting =>
      'Network connection interrupted. Reconnecting…';

  @override
  String get newLoginKey => 'New login key';

  @override
  String get newPassword => 'New password';

  @override
  String get newPasswordLabel => 'New Password';

  @override
  String newVersionAvailable(Object version) {
    return 'New version $version available';
  }

  @override
  String get noAccountFoundForThisEmailAddress =>
      'No account found for this email address';

  @override
  String get noAppsAddedYet => 'No apps added yet';

  @override
  String get noControllerDetected => 'No controller detected';

  @override
  String get noDisplaysAvailable => 'No displays available';

  @override
  String get noDownloadLinkAvailable => 'No download link available.';

  @override
  String get noFoldersAvailable => 'No folders available.';

  @override
  String get noLoginKeys => 'No login keys';

  @override
  String get noLoginRecordsInThePastYear => 'No login records in the past year';

  @override
  String get noRecentConnections => 'No recent connections';

  @override
  String get noRecoveryEmailSet => 'No recovery email set.';

  @override
  String get noRemoteControlRecordsInThePastYear =>
      'No remote control records in the past year';

  @override
  String get noVideoReceived =>
      'No video received. Check your connection or change the codec.';

  @override
  String get notConnectedToSignalingYetTryAgainShortly =>
      'Not connected to signaling yet. Try again shortly.';

  @override
  String get notGranted => 'Not granted';

  @override
  String get notLinked => 'Not linked';

  @override
  String get notSet => 'Not set';

  @override
  String get notSignedIn => 'Not Signed In';

  @override
  String get notSignedInLabel => 'Not signed in';

  @override
  String noteCharacterLimit(Object max) {
    return 'The note can contain up to $max characters';
  }

  @override
  String get off => 'Off';

  @override
  String get offLabel => 'Off';

  @override
  String get offline => 'Offline';

  @override
  String get onStartupAndAfterSessions => 'On startup and after sessions';

  @override
  String get onTheMacHostChooseAFolderUnder =>
      'On the Mac host, choose a folder under Capture & Security → File Access and turn on standalone file transfer.';

  @override
  String get online => 'Online';

  @override
  String get onlyRegularFilesCanBeUploaded =>
      'Only regular files can be uploaded.';

  @override
  String get open => 'Open';

  @override
  String get openLabel => 'Open';

  @override
  String get openRemoteAssist => 'Open Remote Assist';

  @override
  String get openSystemSettings => 'Open System Settings';

  @override
  String get openVerificationPage => 'Open verification page';

  @override
  String get operatingSystem => 'Operating System';

  @override
  String get operationFailed => 'Operation failed';

  @override
  String get option0ForAuto => '0 for auto';

  @override
  String get option2FaSessionExpiredPleaseSignInAgain =>
      '2FA session expired. Please sign in again.';

  @override
  String get option6DigitCode => '6-Digit Code';

  @override
  String get option6DigitVerificationCode => '6-digit verification code';

  @override
  String get orContinueWith => 'Or continue with';

  @override
  String get outgoing => 'Outgoing';

  @override
  String get p2PDirect => 'P2P direct';

  @override
  String get parentFolder => 'Parent folder';

  @override
  String get partialFileExpired => 'The temporary file has expired';

  @override
  String get partnerDeviceId => 'Partner Device ID';

  @override
  String get password => 'Password';

  @override
  String get passwordLabel => 'Password';

  @override
  String get passwordMatchesAccount =>
      'Password cannot match your username or email address';

  @override
  String get passwordMustBeBetween8And128Characters =>
      'Password must be between 8 and 128 characters';

  @override
  String passwordResetCooldown(Object remaining) {
    return 'Password can only be reset once every 24 hours; please try again in $remaining';
  }

  @override
  String get passwordResetFailed => 'Password reset failed';

  @override
  String get passwordResetLimit =>
      'Password can only be reset once every 24 hours; please try again later';

  @override
  String get passwordResetSuccess =>
      'Password reset successfully; please sign in with your new password';

  @override
  String get passwordsDoNotMatch => 'Passwords do not match';

  @override
  String get passwordsDoNotMatchLabel => 'Passwords do not match';

  @override
  String get pasteFilesInFinder => 'Paste files in Finder';

  @override
  String get peerResponseTimeout =>
      'Timed out waiting for the remote device to respond.';

  @override
  String get permanentlyDeleteAccount => 'Permanently delete account?';

  @override
  String get physicalKeyboardShortcutsEnabled => 'On';

  @override
  String get pickExecutable =>
      'Multiple executables found in this folder. Pick one to use:';

  @override
  String get playHostAudio => 'Play host audio';

  @override
  String get playMicrophoneAudioOnHost => 'Play microphone audio on host';

  @override
  String get pleaseEnterAValidEmailAddress =>
      'Please enter a valid email address';

  @override
  String get pleaseEnterAValidUsername => 'Please enter a valid username';

  @override
  String get pleaseEnterThe6DigitAuthenticatorCode =>
      'Please enter the 6-digit authenticator code.';

  @override
  String get pleaseLinkAnEmailAddressFirst =>
      'Please link an email address first';

  @override
  String portAccessPrompt(Object device, Object target) {
    return '$device is requesting access to $target through this computer.';
  }

  @override
  String get portEnabled => 'Enabled';

  @override
  String get portMapping => 'Port Mapping';

  @override
  String get portMappingRequirements =>
      'Mappings require an encrypted remote session with input enabled.';

  @override
  String get portMappingUnavailable =>
      'The remote device cannot enable this mapping right now.';

  @override
  String get portMappingUnsupported =>
      'The peer does not support port mapping or the transport is unavailable.';

  @override
  String get portPending => 'Pending approval';

  @override
  String get portRuleAlreadyExists =>
      'This device already has a rule for that local port.';

  @override
  String get powerCommandRateLimit =>
      'Power command sent too frequently; please wait a few seconds';

  @override
  String get powerRestart => 'Restart';

  @override
  String get powerTargetOffline =>
      'The target PC is offline, so it can\'t be shut down or restarted';

  @override
  String get preferredDisplay => 'Preferred Display';

  @override
  String get preparingFileTransfer => 'Preparing file transfer…';

  @override
  String get preparingRemoteConnection => 'Preparing remote connection…';

  @override
  String get preventSleepWhileStreaming => 'Prevent sleep while streaming';

  @override
  String nativeDisplayResolution(
    Object width,
    Object height,
    Object refreshRate,
  ) {
    return 'Native $width×$height @ ${refreshRate}Hz';
  }

  @override
  String get primary => ' (Primary)';

  @override
  String get primaryDisplay => 'Primary Display';

  @override
  String get privacyScreen => 'Privacy screen';

  @override
  String get privacyScreenWallpaper => 'Privacy Screen Wallpaper';

  @override
  String get probingForADirectConnection => 'Probing for a direct connection';

  @override
  String get profileSecurity => 'Profile & Security';

  @override
  String get profileUpdated => 'Profile updated';

  @override
  String get qr => 'QR';

  @override
  String get qrCodeExpired => 'QR code expired';

  @override
  String get qrCodeExpiredLabel =>
      'The QR code expired. Refresh it on the PC and scan again.';

  @override
  String get qrCodeSignIn => 'QR Code Sign-In';

  @override
  String get qrCodeSignatureCheckFailed => 'QR code signature check failed';

  @override
  String get qrSignInFailedRefreshTheCode =>
      'QR sign-in failed. Refresh the code.';

  @override
  String get qrSignInHint =>
      'Open Osmium on a phone or tablet signed in to this account and make sure it is online.';

  @override
  String get qrSignInLocked =>
      'The account is locked, so QR sign-in can\'t be authorized';

  @override
  String get quality => 'Quality';

  @override
  String get quickLaunch => 'Quick Launch';

  @override
  String get quickLaunchFailed =>
      'Launch failed. Check your network and the target PC, then try again.';

  @override
  String get quickLaunchIsDisabledOnTheTargetComputer =>
      'Quick Launch is disabled on the target computer.';

  @override
  String get quickLaunchNoDevices =>
      'No online same-account computers have Quick Launch enabled yet. Enable \"Allow Quick Launch\" above or in Settings on your target PC first.';

  @override
  String get quickLaunchSignIn =>
      'Sign in to the same account before using Quick Launch';

  @override
  String get reEnterPassword => 'Re-enter password';

  @override
  String get received => 'Received';

  @override
  String receivedFilesCount(Object count) {
    return 'Received $count files';
  }

  @override
  String get receiverFailedToSaveFile => 'The host couldn\'t save the file';

  @override
  String get recentConnections => 'Recent Connections';

  @override
  String recommendedBitrate(Object mbps) {
    return 'Recommended $mbps Mbps';
  }

  @override
  String reconnectCooldown(Object seconds) {
    return 'Please wait ${seconds}s before connecting again';
  }

  @override
  String get reconnectDevice => 'Reconnect Device';

  @override
  String get recoveryEmail => 'Recovery Email';

  @override
  String get recoveryEmailChangeLimit =>
      'Recovery email can only be changed once every 24 hours.';

  @override
  String get recoveryEmailCode => 'Recovery email code';

  @override
  String get recoveryEmailMustDifferFromPrimaryEmail =>
      'Recovery email must differ from primary email.';

  @override
  String recoveryEmailRetry(Object remaining) {
    return 'Try changing recovery email again in $remaining.';
  }

  @override
  String get reduceProbeTrafficHint =>
      'Turn on when the router drops or stutters; lowers P2P probe concurrency';

  @override
  String get refresh => 'Refresh';

  @override
  String get refreshCode => 'Refresh code';

  @override
  String get refreshDevicesAfterFailure =>
      'The action failed. Refresh the device list and try again.';

  @override
  String get refreshFolder => 'Refresh folder';

  @override
  String get refreshLabel => 'Refresh';

  @override
  String get refreshRemoteFolderHint =>
      'Remote folder changed or list invalid. Refresh to continue.';

  @override
  String get refreshingSignInState => 'Refreshing sign-in state';

  @override
  String get registerSignIn => 'Register & Sign In';

  @override
  String get relay => 'Relay';

  @override
  String relayQueuePosition(Object position, Object total) {
    return 'The relay is busy. You are #$position in a queue of $total.';
  }

  @override
  String get releaseMouse => 'Release mouse';

  @override
  String get rememberRemoteAccessPermission =>
      'Remember remote access permission';

  @override
  String get remoteAccessUnavailableCheckAgain =>
      'Remote access unavailable. Check again.';

  @override
  String get remoteAssist => 'Remote Assist';

  @override
  String get remoteClipboardUnchanged => 'Remote clipboard unchanged';

  @override
  String remoteCommandSent(Object command) {
    return 'Sent $command command';
  }

  @override
  String get remoteControl => 'Remote Control';

  @override
  String get remoteControlBlacklist => 'Remote Control Blacklist';

  @override
  String get remoteControlDisabled =>
      'Remote control is disabled on the target computer.';

  @override
  String get remoteDevice => 'Remote Device';

  @override
  String get remoteDirectoryMissing =>
      'The specified directory does not exist on the target computer.';

  @override
  String get remoteFileLimitReached => 'Remote file limit reached';

  @override
  String get remoteHistoryPastYear => 'Remote history (past year)';

  @override
  String remotePermissionsRequired(Object count, Object permissions) {
    return 'Authorize remote access ($count needed · $permissions)';
  }

  @override
  String get remotePower => 'Remote Power';

  @override
  String get remotePowerActionFailed => 'Remote power action failed';

  @override
  String get remotePowerCanTBeAppliedToThisDevice =>
      'Remote power can\'t be applied to this device';

  @override
  String get remotePowerDisabled =>
      'Remote power control is not enabled on the target computer';

  @override
  String remotePowerFailure(Object reason) {
    return 'Remote power action failed ($reason)';
  }

  @override
  String get remotePowerLocked =>
      'The account is locked, so remote power isn\'t available';

  @override
  String get remotePowerSameAccount =>
      'Remote power works only on computers on the same account';

  @override
  String get remotePowerSignIn =>
      'Sign in to the same account before using remote power';

  @override
  String get remotePowerUnsupported =>
      'Target device does not support remote power control or has no recorded NIC MAC address';

  @override
  String get remoteUpdate => 'Update remotely';

  @override
  String get remoteUpdateBusy =>
      'The device is busy. Try again when it is idle.';

  @override
  String get remoteUpdateCurrent =>
      'The device is already running the latest available version.';

  @override
  String get remoteUpdateFailed =>
      'The remote update could not be started. Try again later.';

  @override
  String remoteUpdatePrompt(Object device) {
    return 'Check for and install the latest available version on $device? The device will go offline during the update.';
  }

  @override
  String get remoteUpdateStarted => 'The device has started updating.';

  @override
  String get remoteUpdateUnavailable =>
      'The device is offline or does not support remote updates.';

  @override
  String get remoteUpdateUnconfirmed =>
      'The device did not confirm the request. Check its status again in a moment.';

  @override
  String get remoteUser => 'Remote User';

  @override
  String get remoteWakeNotes => 'Remote Wake Notes';

  @override
  String get removalFailed => 'Removal failed';

  @override
  String get remove2Fa => 'Remove 2FA';

  @override
  String get removeDevice => 'Remove Device';

  @override
  String get removeFromBlocklist => 'Remove from blocklist?';

  @override
  String removeItemPrompt(Object name) {
    return 'Remove “$name”?';
  }

  @override
  String get removeQuickLaunchApp => 'Remove Quick Launch App';

  @override
  String removeQuickLaunchPrompt(Object app) {
    return 'Remove \"$app\" from Quick Launch? This will not delete any files on the target computer.';
  }

  @override
  String get removeRecoveryEmail => 'Remove recovery email?';

  @override
  String get rename => 'Rename';

  @override
  String get renameDevice => 'Rename Device';

  @override
  String get renameFailed => 'Rename failed';

  @override
  String requestFailure(Object reason) {
    return 'Request failed ($reason)';
  }

  @override
  String get requestingCloudRelay => 'Requesting cloud relay';

  @override
  String get resend => 'Resend';

  @override
  String get resetPassword => 'Reset Password';

  @override
  String get resetPasswordLabel => 'Reset Password';

  @override
  String get resetToBlack => 'Reset to Black';

  @override
  String get resetToStandardControllerLayout =>
      'Reset to standard controller layout';

  @override
  String get resolution => 'Resolution';

  @override
  String get resolutionLimitHint =>
      'Reduce the resolution to at most 16,777,216 pixels for Linux decoding.';

  @override
  String get restart => 'Restart';

  @override
  String restartCommandSent(Object device, Object seconds) {
    return 'Sent a restart command to $device; the target PC will restart in about $seconds seconds.';
  }

  @override
  String get restore => 'Restore';

  @override
  String get restoreAccessibilityHint =>
      'Restore Accessibility permission for Osmium to enable automatic locking.';

  @override
  String get restoreDefaults => 'Restore defaults';

  @override
  String get restoreHostSpeakers => 'Restore host speakers';

  @override
  String get restoreTheDefaultLayout => 'Restore the default layout?';

  @override
  String resumeConnectionTo(Object target) {
    return 'Resume interrupted connection to $target';
  }

  @override
  String get resumeEnterCode => 'Enter the access code again';

  @override
  String get resumeTransferFailed => 'Could not resume the previous transfer';

  @override
  String get reuseHostPermissions =>
      'Reuse system permissions when remote control starts again';

  @override
  String get reverseControlPrompt =>
      'This device is currently controlling yours. Disconnect that session first.';

  @override
  String get reverseScrollDirection => 'Reverse Scroll Direction';

  @override
  String get revoke => 'Revoke';

  @override
  String get revokeLoginKey => 'Revoke login key?';

  @override
  String get rightBumperRb => 'Right Bumper RB';

  @override
  String get rightStickClickR3 => 'Right Stick Click R3';

  @override
  String get rightStickXAxis => 'Right Stick X Axis';

  @override
  String get rightStickYAxis => 'Right Stick Y Axis';

  @override
  String get rightTriggerRt => 'Right Trigger RT';

  @override
  String get sameAccount => 'Same Account';

  @override
  String get sameAccountControlOnly =>
      'Only devices signed in to the same account can control the target PC';

  @override
  String get saveLoginKey => 'Save login key';

  @override
  String get scanWithOsmiumMobileApp => 'Scan with Osmium mobile app';

  @override
  String get scannedCompleteVerificationOnPhone =>
      'Scanned — complete verification on phone';

  @override
  String get screenCaptureTimedOut => 'Screen capture timed out.';

  @override
  String get screenLockFailed =>
      'Could not lock screen. Check Accessibility permissions for Osmium.';

  @override
  String get screenLocked => 'Screen Locked';

  @override
  String get screenRecording => 'Screen Recording';

  @override
  String get screenRecordingPermissionHint =>
      'Allow Screen Recording for Osmium in System Settings.';

  @override
  String get screenRecordingSettingsHint =>
      'Allow Screen Recording for Osmium in System Settings.';

  @override
  String get screenSharing => 'Screen sharing';

  @override
  String get screenSharingCancelled =>
      'Sharing permission canceled. Select “Authorize remote access” to request it again.';

  @override
  String get screenSharingFailed =>
      'Cannot share screen. Check the display connection and Screen Recording and Accessibility permissions.';

  @override
  String get screenSharingStopped =>
      'Sharing stopped. Check permissions or enable remote control again.';

  @override
  String screenSharingWith(Object controller) {
    return 'Sharing screen · $controller';
  }

  @override
  String get secureAccountHint =>
      'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after.';

  @override
  String get securityCheckCancelled => 'Security check cancelled';

  @override
  String get securityVerification => 'Security Verification';

  @override
  String get selectPc => 'Select PC';

  @override
  String get sendClipboard => 'Send clipboard';

  @override
  String get sendCodeAndContinue => 'Send Code and Continue';

  @override
  String get sendFile => 'Send file';

  @override
  String get sendInvite => 'Send Invite';

  @override
  String get sent => 'Sent';

  @override
  String get sentToRemoteClipboard => 'Sent to remote clipboard';

  @override
  String get serverUnreachableTitle => 'Can\'t reach the server';

  @override
  String get serviceTemporarilyUnavailable =>
      'The service is temporarily unavailable. Try again later.';

  @override
  String get sessionAccount => 'Session & Account';

  @override
  String get sessionActionsPaused =>
      'Remote actions paused while someone controls this device';

  @override
  String sessionConnected(Object device) {
    return 'Connected · $device';
  }

  @override
  String get sessionEncryptionMismatch =>
      'Encryption mismatch: the host and controller must both enable or disable encryption';

  @override
  String get sessionEnded => 'Session ended';

  @override
  String get sessionExpiredPleaseSignInAgain =>
      'Session expired; please sign in again';

  @override
  String get sessionExpiredPleaseTryAgain =>
      'Session expired. Please try again.';

  @override
  String get sessionLoadFailed =>
      'Could not load session details. Close this window and reconnect.';

  @override
  String get sessionNoLongerActive =>
      'The session has ended or the controller has changed. Check the current session.';

  @override
  String get sessionResponseTimeout =>
      'No response received. Check the current session status.';

  @override
  String get sessionStartUnavailable =>
      'This device cannot start a remote session right now.';

  @override
  String get sessionWindowAlreadyOpen =>
      'A session window is already open for this device.';

  @override
  String get setEmail => 'Set email';

  @override
  String get setPassword => 'Set Password';

  @override
  String get setRecoveryEmail => 'Set recovery email';

  @override
  String get setUpTwoStepVerification => 'Set up two-step verification';

  @override
  String get settings => 'Settings';

  @override
  String shareDeviceCredentials(Object deviceId, Object accessCode) {
    return 'Osmium ID: $deviceId | Access Code: $accessCode';
  }

  @override
  String get sharedFoldersHint =>
      'Your devices can browse and transfer files within system permissions. Enabling this manually allows transfers even when remote control is off. Turning it off closes current file connections and blocks new ones.';

  @override
  String sharedLayoutDescription(Object layout) {
    return 'This user shared the key layout “$layout” with you.';
  }

  @override
  String get sharingThisPc => 'Sharing this PC';

  @override
  String get showCode => 'Show code';

  @override
  String get showMenuBarIcon => 'Show menu bar icon';

  @override
  String get showNotificationOnConnection => 'Show notification on connection';

  @override
  String get showPerformanceHudByDefault => 'Show Performance HUD by Default';

  @override
  String get showPerformanceStats => 'Show performance stats';

  @override
  String get showSameAccountDevicesInSidebar =>
      'Show same-account devices in sidebar';

  @override
  String showSidebarItem(Object item) {
    return 'Show $item in sidebar';
  }

  @override
  String get showThisDeviceInSidebar => 'Show this device in sidebar';

  @override
  String get shutDown => 'Shut down';

  @override
  String get shutDownLabel => 'Shut Down';

  @override
  String shutdownCommandSent(Object device, Object seconds) {
    return 'Sent a shutdown command to $device; the target PC will shut down in about $seconds seconds.';
  }

  @override
  String get sidebar => 'Sidebar';

  @override
  String get signIn => 'Sign In';

  @override
  String get signInCancelled => 'Sign-in cancelled';

  @override
  String get signInFailed => 'Sign-in failed';

  @override
  String get signInLabel => 'Sign In';

  @override
  String get signInMethodAlreadyLinked =>
      'This sign-in method is already linked to your account';

  @override
  String get signInMethodUnavailable =>
      'This sign-in method is currently unavailable; please try again later or sign in with email';

  @override
  String get signInNow => 'Sign In Now';

  @override
  String get signInRequired => 'Sign in required';

  @override
  String get signInToInitiateRemoteControl =>
      'Sign in to initiate remote control';

  @override
  String get signInToTheSameAccountToEnable =>
      'Sign in to the same account to enable transfers.';

  @override
  String get signInToTheSameAccountToUse =>
      'Sign in to the same account to use wireless displays.';

  @override
  String get signInToUseWirelessDisplays => 'Sign in to use wireless displays.';

  @override
  String get signInToYourOsmiumAccountFirst =>
      'Sign in to your Osmium account first';

  @override
  String get signInWasNotCompletedPleaseTryAgain =>
      'Sign-in was not completed; please try again';

  @override
  String get signInWithLoginKey => 'Sign in with Login Key';

  @override
  String get signInWithTheSameAccountOnMobile =>
      'Sign in with the same account on mobile (Me - Key Layouts - Inbox) or Windows (Key layouts - Manage layouts - Inbox). Review and accept the layout within 30 days.';

  @override
  String get signOut => 'Sign Out';

  @override
  String get signOutLabel => 'Sign Out';

  @override
  String get signOutOfThisAccount => 'Sign out of this account?';

  @override
  String signOutPrompt(Object account) {
    return 'Sign out “$account”?';
  }

  @override
  String get signalingDisconnectedPleaseTryAgain =>
      'Signaling disconnected. Please try again.';

  @override
  String get signalingIsnTAvailableTryAgainShortly =>
      'Signaling isn\'t available. Try again shortly.';

  @override
  String get signalingServer => 'Signaling server';

  @override
  String get signalingServerDisconnected => 'Signaling server disconnected';

  @override
  String get signalingUnavailable =>
      'Not connected to signaling. Check your network and try again.';

  @override
  String get signalingUnavailableTryAgain =>
      'Signaling unavailable. Try again.';

  @override
  String get signedInAccountDevices => 'Signed-In Account Devices';

  @override
  String get signingIn => 'Signing in…';

  @override
  String get softwareEncoding => 'Software encoding';

  @override
  String get softwareUpdate => 'Software update';

  @override
  String get sourceFileChanged => 'The source file has changed';

  @override
  String get sourceFileChangedRefreshAndTryAgain =>
      'Source file changed. Refresh and try again.';

  @override
  String get standaloneFileTransfer => 'Standalone file transfer';

  @override
  String get standaloneTransfersRequireTheSameAccount =>
      'Standalone transfers require the same account.';

  @override
  String get standardMode => 'Standard';

  @override
  String startFolder(Object path) {
    return 'Start folder – $path';
  }

  @override
  String get startRemoteAssist => 'Start Remote Assist';

  @override
  String get startRemoteControl => 'Start remote control';

  @override
  String get startViewing => 'Start viewing';

  @override
  String get startingHardwareLowLatencyDecoding =>
      'Starting hardware low-latency decoding';

  @override
  String get startingVideoDecoder => 'Starting video decoder…';

  @override
  String stepProgress(Object current, Object total) {
    return 'Step $current of $total';
  }

  @override
  String get streamAuthenticationFailed => 'Stream authentication failed';

  @override
  String streamStats(Object lossPercent, Object decodeMillis) {
    return 'Loss $lossPercent%  ·  Decode $decodeMillis ms';
  }

  @override
  String get streamSystemAudio => 'Stream System Audio';

  @override
  String get streamWindowMode => 'Stream Window Mode';

  @override
  String get stunPort => 'STUN port';

  @override
  String get swapABAndXYFaceButtons => 'Swap A/B and X/Y Face Buttons';

  @override
  String get smartMouseMode => 'Smart Mouse';

  @override
  String get swapMouseButtons => 'Swap Mouse Buttons';

  @override
  String switchingDisplay(Object display) {
    return 'Switching to display $display';
  }

  @override
  String get syncThisClipboard => 'Sync this clipboard';

  @override
  String get syncingClipboard => 'Syncing clipboard';

  @override
  String get systemScreenPickerHint =>
      'Select a screen to share in the system dialog.';

  @override
  String get systemService => 'Unattended system service';

  @override
  String get systemServiceActionFailed => 'Could not update system service';

  @override
  String get systemServiceActive => 'Installed';

  @override
  String get systemServiceCredentialHint =>
      'Sign in or enable a fixed security code for pre-login access';

  @override
  String get systemServiceDescription =>
      'Connect to this Mac remotely at the login screen after startup or logout. If FileVault is on, unlock the disk first.';

  @override
  String get systemServiceInactive => 'Not installed';

  @override
  String get systemServiceInstall => 'Install';

  @override
  String get systemServiceInstalledToast => 'System service installed';

  @override
  String get systemServiceMoveToApplications =>
      'Move Osmium to /Applications first';

  @override
  String get systemServiceNeedsRepair => 'Needs repair';

  @override
  String get systemServiceNeedsRepairHint =>
      'Service paths do not match this app';

  @override
  String get systemServiceReinstall => 'Reinstall';

  @override
  String get systemServiceRepair => 'Repair';

  @override
  String get systemServiceUninstall => 'Uninstall';

  @override
  String get systemServiceUninstallMessage =>
      'Osmium will no longer start before macOS login.';

  @override
  String get systemServiceUninstallTitle => 'Uninstall system service?';

  @override
  String get systemServiceUninstalledToast => 'System service removed';

  @override
  String get systemSettings => 'System Settings';

  @override
  String get targetAddress => 'Target address';

  @override
  String get targetAlreadyControlled =>
      'Another device is already controlling the target';

  @override
  String get targetComputerDoesNotBelongToYourAccount =>
      'Target computer does not belong to your account.';

  @override
  String get targetComputerIsCurrentlyOffline =>
      'Target computer is currently offline.';

  @override
  String get targetConnectionTimeout =>
      'Connection timed out. Make sure the target device is online.';

  @override
  String get targetDeviceHasDisabledRemoteControl =>
      'Target device has disabled remote control';

  @override
  String get targetOffline => 'The device is offline';

  @override
  String get targetPort => 'Target port';

  @override
  String get targetSessionBusy =>
      'Target computer is currently in another remote session.';

  @override
  String get taskManager => 'Task Manager';

  @override
  String get temporaryCode => 'Temporary code';

  @override
  String get temporaryCodeRefreshPolicy => 'Temporary Code Refresh Policy';

  @override
  String terminalAccessPrompt(Object device) {
    return 'Device $device wants to open a local terminal. If allowed, it can run commands with your user permissions.';
  }

  @override
  String get theAccountIsLockedUnlockItFirst =>
      'The account is locked. Unlock it first.';

  @override
  String get theCodeExpiredRequestANewOne =>
      'The code expired. Request a new one.';

  @override
  String get theDeviceDidNotAcceptTheFileChannel =>
      'The device did not accept the file channel.';

  @override
  String get theDeviceIsBusyWithAnotherFile =>
      'The device is busy with another file.';

  @override
  String get theHostDeclinedTheConnection => 'The host declined the connection';

  @override
  String get theHostRefusedTheTransfer => 'The host refused the transfer';

  @override
  String get theMailServerTimedOutTryAgainLater =>
      'The mail server timed out. Try again later.';

  @override
  String get theOtherSideDeclinedThisConnection =>
      'The other side declined this connection';

  @override
  String get theQrCodeChangedPleaseScanAgain =>
      'The QR code changed. Please scan again.';

  @override
  String get theRemoteDeviceDeclinedThisMapping =>
      'The remote device declined this mapping.';

  @override
  String get theTargetDeviceDidNotAuthorizeThisAction =>
      'The target device did not authorize this action.';

  @override
  String get theTargetDeviceIsCurrentlyOffline =>
      'The target device is currently offline';

  @override
  String get themeColorReset => 'Reset';

  @override
  String get thirdPartySignInAccounts => 'Third-Party Sign-In Accounts';

  @override
  String get thirdPartySignInIsTemporarilyUnavailable =>
      'Third-party sign-in is temporarily unavailable.';

  @override
  String get thisActionCannotBeUndone => 'This action cannot be undone.';

  @override
  String get thisAppIsLocatedOnTheCurrentComputer =>
      'This app is located on the current computer, so remote control cannot connect to itself. Tap this icon from your phone or another PC on the same account to stream it, or launch it locally now.';

  @override
  String get thisDevice => 'This Device';

  @override
  String get thisDeviceCannotHandleTheFilePath =>
      'This device cannot handle the file path.';

  @override
  String thisDeviceDetails(Object name, Object deviceId) {
    return '$name - $deviceId - This device';
  }

  @override
  String get thisDeviceDoesNotSupportWirelessDisplays =>
      'This device does not support wireless displays.';

  @override
  String get thisDeviceHasNoMappings => 'This device has no mappings.';

  @override
  String thisDeviceLabel(Object device) {
    return '$device (This device)';
  }

  @override
  String get thisEmailAddressIsAlreadyRegistered =>
      'This email address is already registered';

  @override
  String get thisEmailIsAlreadyInUse => 'This email is already in use.';

  @override
  String get thisPcRemotePower => 'This PC Remote Power';

  @override
  String get thisServerDoesnTAcceptSignUpsYet =>
      'This server doesn\'t accept sign-ups yet';

  @override
  String get thisServerHasnTConfiguredEmailDeliveryYet =>
      'This server hasn\'t configured email delivery yet';

  @override
  String get thisSignInRequestWasCancelled =>
      'This sign-in request was cancelled';

  @override
  String timeoutCountdown(Object seconds) {
    return 'Times out in ${seconds}s';
  }

  @override
  String get todaysRegistrationLimitHasBeenReached =>
      'Today\'s registration limit has been reached';

  @override
  String get toggleConfirmationPrompt => 'Toggle Confirmation Prompt';

  @override
  String get tooManyAttemptsTryAgainLater =>
      'Too many attempts. Try again later.';

  @override
  String get tooManyIncorrectAttemptsTryAgainLater =>
      'Too many incorrect attempts. Try again later.';

  @override
  String get tooManyIncorrectCodesRequestANewOne =>
      'Too many incorrect codes. Request a new one.';

  @override
  String get tooManyItemsInFolder => 'Too many items in folder';

  @override
  String get tooManyRequestsPleaseTryAgainShortly =>
      'Too many requests; please try again shortly';

  @override
  String get tools => 'Tools';

  @override
  String get transferFailed => 'Transfer failed';

  @override
  String get transferTimedOut => 'Transfer timed out';

  @override
  String get transferringClipboardFiles => 'Transferring clipboard files';

  @override
  String get turnOffEndToEndEncryption => 'Turn off end-to-end encryption?';

  @override
  String get turnOffMicrophone => 'Turn off microphone';

  @override
  String get turnOffTwoStepVerification => 'Turn off two-step verification?';

  @override
  String get twoFactorAuthentication2Fa => 'Two-Factor Authentication (2FA)';

  @override
  String get unableToOpenTheDownloadLink => 'Unable to open the download link';

  @override
  String get unexpectedVerificationDomain =>
      'The verification address has an unexpected domain. Request denied.';

  @override
  String get unknown => 'Unknown';

  @override
  String get unknownLocation => 'Unknown location';

  @override
  String get unlink => 'Unlink';

  @override
  String unlinkAccountPrompt(Object provider) {
    return 'Unlink $provider?';
  }

  @override
  String get unlock => 'Unlock';

  @override
  String get unlockAccount => 'Unlock Account';

  @override
  String get unlockUltraBitrate => 'Unlock Ultra Bitrate';

  @override
  String get unmute => 'Unmute';

  @override
  String get unsafeDestinationVolume =>
      'The destination volume cannot safely save files without overwriting them. Choose another volume.';

  @override
  String get unsafeFileDestination =>
      'Cannot securely save to this disk. Choose another disk.';

  @override
  String get unsupportedEncoderConfig =>
      'Host does not support the requested encoder configuration';

  @override
  String get unsupportedSignInMethod => 'Unsupported sign-in method';

  @override
  String get up => 'Up';

  @override
  String get upToDate => 'Up to date';

  @override
  String get update => 'Update';

  @override
  String get upload => 'Upload';

  @override
  String get uploadComplete => 'Upload complete';

  @override
  String get uploadIncomplete => 'Upload incomplete';

  @override
  String get useAsExtendedDisplay => 'Use as Extended Display';

  @override
  String get useEvenDimensionsSuchAs19201080 =>
      'Use even dimensions, such as 1920×1080.';

  @override
  String get username => 'Username';

  @override
  String get verification => 'Verification';

  @override
  String verificationCodeSentTo(Object email) {
    return 'Code sent to $email';
  }

  @override
  String get mailRejected => 'The recipient’s mail server rejected the email. Check the address or use another verification method.';

  @override
  String get errorCodeReference => 'Error code reference';

  @override
  String get errorCodeReferenceOpen => 'View reference';

  @override
  String get errorCodeReferenceUnavailable => 'Could not load the local error code reference.';

  @override
  String get verificationEmailFailed =>
      'Failed to send verification email; please try again later';

  @override
  String get verificationExpired => 'Verification expired';

  @override
  String get verificationExpiredPleaseTryAgain =>
      'Verification expired. Please try again.';

  @override
  String get verificationFailed => 'Verification failed';

  @override
  String get verificationLabel => 'Verification:';

  @override
  String get verificationRateLimit =>
      'Verification code requested too frequently; please wait before retrying';

  @override
  String get verifySignIn => 'Verify & Sign In';

  @override
  String get verifyingTheSecurityKey => 'Verifying the security key';

  @override
  String get version => 'Version';

  @override
  String get video => 'Video';

  @override
  String get videoBitrate => 'Video Bitrate';

  @override
  String get videoChangesHint =>
      'Changes to image quality, frame rate and encoding take effect on the next connection. Disconnect before changing access permissions or security settings.';

  @override
  String get videoCodec => 'Video Codec';

  @override
  String get viewBack => 'View / Back';

  @override
  String get viewOnly => 'View Only';

  @override
  String get viewOnlyLabel => 'View Only';

  @override
  String get viewOnlyMode => 'View Only';

  @override
  String get viewOnlyReconnectForInput => 'View only (reconnect for input)';

  @override
  String get viewRequest => 'View request';

  @override
  String get viewThisScreen => 'view this screen';

  @override
  String get virtualAudioAttachFailed =>
      'Could not attach the host virtual audio device. Please retry';

  @override
  String get virtualDisplayCreationFailed =>
      'Could not create a virtual display on the host. Try again.';

  @override
  String virtualDisplayDetails(
    Object width,
    Object height,
    Object refreshRate,
    Object index,
    Object suffix,
  ) {
    return '$width × $height · $refreshRate Hz · Virtual display #$index$suffix';
  }

  @override
  String get virtualDisplayRequirements =>
      'The host needs a virtual display driver or Screen Recording permission.';

  @override
  String get virtualDisplaysRequireMacos123OrLater =>
      'Virtual displays require macOS 12.3 or later.';

  @override
  String get visualControllerMapperLiveTester =>
      'Visual Controller Mapper & Live Tester';

  @override
  String waitSeconds(Object seconds) {
    return 'Wait ${seconds}s';
  }

  @override
  String get waitingForBrowserAuthorization =>
      'Waiting for browser authorization';

  @override
  String get waitingForRelayPeer => 'Waiting for relay peer';

  @override
  String get waitingForSystemPermission => 'Waiting for system permission…';

  @override
  String get waitingForTheOtherDeviceToPaste =>
      'Waiting for the other device to paste';

  @override
  String wakeAlreadyOnline(Object device) {
    return '$device is already online; no wake needed.';
  }

  @override
  String get wakeOnLanRequirements =>
      'Wake on LAN requires Ethernet and “Wake for network access” in System Settings.';

  @override
  String get wakeUpWol => 'Wake Up (WoL)';

  @override
  String wakeViaLan(Object device) {
    return 'Sent a wake signal to $device over the local network. If it isn\'t on the same Wi-Fi/LAN, an online PC on that network must help wake it.';
  }

  @override
  String wakeViaPeers(Object device, Object count) {
    return 'Sent a wake signal to $device (over the local network and with help from $count online device(s)). Please wait 15-60 seconds.';
  }

  @override
  String get waylandPortalHint =>
      'Check the Wayland remote desktop portal and try again.';

  @override
  String get dismissForSession => 'Dismiss for this session';

  @override
  String get showNetworkQualityWarnings => 'Show network quality warnings';

  @override
  String get weakNetworkNotice =>
      'Unstable network. Video and input may be delayed.';

  @override
  String get wechat => 'WeChat';

  @override
  String get wechatLabel => 'WeChat';

  @override
  String get window => 'Window';

  @override
  String windowsFrameRateLimit(Object requested, Object limit) {
    return 'The requested frame rate of $requested FPS exceeds the Windows host limit of $limit FPS.';
  }

  @override
  String get wirelessDisplayEligibility =>
      'Only phones, tablets and Macs on this account can be wireless displays.';

  @override
  String get wirelessDisplayInvitation => 'Wireless display invitation';

  @override
  String wirelessDisplayInvite(Object device, Object deviceId) {
    return '“$device” ($deviceId) on your account wants to use this Mac as a wireless display.\n\nAllow its desktop to appear in a window or full screen?';
  }

  @override
  String wirelessDisplayLimit(Object limit) {
    return 'Limit of $limit wireless displays reached';
  }

  @override
  String get wirelessDisplayLimitHint =>
      'Use up to 8 phones or tablets on this account as wireless displays.';

  @override
  String get wirelessExtendedDisplayConnected =>
      'Wireless extended display connected';

  @override
  String get wirelessExtendedDisplays => 'Wireless Extended Displays';

  @override
  String get working => 'Working…';

  @override
  String get youAcceptedThisLayout => 'You accepted this layout.';

  @override
  String get youCanTStartARemoteSessionOnThisDevice =>
      'You can\'t start a remote session on this device';

  @override
  String get yourSignInCredentialsExpired => 'Your sign-in credentials expired';

  @override
  String get hostDisplaySettings => 'Remote Windows display settings';

  @override
  String get hostDisplayScale => 'System display scale';

  @override
  String get hostDisplayRefreshRate => 'Display refresh rate';

  @override
  String get hostDisplayOrientation => 'Host display orientation';

  @override
  String get hostDisplayHdr => 'System HDR';

  @override
  String get hostDisplayUpdated => 'Updated remote display settings';

  @override
  String get hostDisplayFailed =>
      'Could not change the remote display settings';

  @override
  String get rotateDefault => 'Default orientation';

  @override
  String get rotateClockwise => '90° clockwise';

  @override
  String get rotateHalfTurn => '180° rotation';

  @override
  String get rotateCounterclockwise => '90° counterclockwise';

  @override
  String get sessionVirtualDisplay => 'Virtual screen';

  @override
  String get createVirtualDisplay => 'Create virtual screen';

  @override
  String get configureVirtualDisplay => 'Adjust virtual screen';

  @override
  String get removeVirtualDisplay => 'Close virtual screen';

  @override
  String get virtualDisplayWidth => 'Width (px)';

  @override
  String get virtualDisplayHeight => 'Height (px)';

  @override
  String get virtualDisplayRefresh => 'Refresh rate (Hz)';

  @override
  String get virtualDisplayLimits =>
      'Up to 3840 × 2160 at 240 Hz. The stream also follows the host and connection limits.';

  @override
  String get virtualDisplayAdjustHint =>
      'Adjusting the mode reconnects the virtual screen. Windows may move open apps to another display.';

  @override
  String get virtualDisplayInvalidMode =>
      'Use even dimensions of at least 320 px. The longer side can be up to 3840 px and the shorter side up to 2160 px. Enter a whole refresh rate from 30 to 240 Hz.';

  @override
  String get virtualDisplayDriverRequired =>
      'Install the Virtual Extended Display Driver in the remote Windows device\'s settings, then try again.';

  @override
  String get virtualDisplayApplying => 'Setting up the virtual screen…';

  @override
  String get virtualDisplayRemoving => 'Closing the virtual screen…';

  @override
  String virtualDisplayReady(Object width, Object height, Object refreshRate) {
    return 'Virtual screen ready at $width × $height, $refreshRate Hz';
  }

  @override
  String get virtualDisplayRemoved => 'Virtual screen closed';

  @override
  String get virtualDisplayFailed =>
      'The remote device could not apply the virtual screen change.';

  @override
  String get virtualDisplayStreamFailed =>
      'The virtual screen could not be streamed. The session returned to another display.';

  @override
  String get virtualDisplayRestricted =>
      'Virtual screens require an unlocked remote Windows device and both devices signed in to the same account.';

  @override
  String get virtualDisplayTimedOut =>
      'The remote device has not confirmed the virtual screen change. Check the display list before retrying.';

  @override
  String get mainBackground => 'Main window background';

  @override
  String get chooseBackground => 'Choose image';

  @override
  String get changeBackground => 'Change image';

  @override
  String get backgroundFile => 'Choose a local image';

  @override
  String get backgroundUrl => 'Use an image URL';

  @override
  String get backgroundUrlHint =>
      'Enter a direct image URL starting with https:// or http://';

  @override
  String get backgroundRemove => 'Remove';

  @override
  String get backgroundError =>
      'Couldn\'t load the background. Check the file or link and use an image no larger than 64 MB.';

  @override
  String get backgroundDeleteError =>
      'Couldn\'t delete the background copy. Check file permissions and try again.';

  @override
  String get backgroundAccent => 'Match the background color';

  @override
  String get backgroundAccentNeutral =>
      'No distinct color found. Your previous accent is still in use.';

  @override
  String get accentColor => 'Accent color';

  @override
  String get accentReset => 'Reset';

  @override
  String get accentPresets => 'Presets';

  @override
  String get accentHex => 'Hex color';

  @override
  String get shellAssistance => 'Shell assistance';

  @override
  String shellWindowTitle(Object device) {
    return 'Remote shell · $device';
  }

  @override
  String get shellWaitingForApproval =>
      'Waiting for the remote device to allow remote shell access…';

  @override
  String shellConnected(Object device) {
    return 'Remote · $device';
  }

  @override
  String get shellDisconnected => 'Remote shell disconnected';

  @override
  String get shellConnectionFailed => 'Failed to open remote shell';

  @override
  String get shellTerminalLabel => 'Remote terminal';

  @override
  String get shellErrorSessionEnded => 'The remote session has ended';

  @override
  String get shellErrorUnavailable =>
      'The peer does not support shell assistance or the transport is unavailable';

  @override
  String get shellErrorDenied => 'The remote device declined shell assistance';

  @override
  String get shellErrorBusy =>
      'The remote device cannot accept shell assistance right now';

  @override
  String get shellErrorApprovalTimeout =>
      'Timed out waiting for the remote device to respond';

  @override
  String get shellCredentials => 'Shell credentials';

  @override
  String get shellManageCredentials => 'Manage';

  @override
  String get shellDeleteSelectedCredential => 'Delete selected entry';

  @override
  String get shellSelectedCredentialDeleted => 'Selected entry deleted.';

  @override
  String get shellCredentialDeleteFailed => 'Could not delete the entry.';

  @override
  String get shellCloudCredential => 'Cloud';

  @override
  String get shellLocalCredential => 'This device';

  @override
  String get shellCloudLoadFailed => 'Cloud entries could not be loaded.';

  @override
  String get shellNoCredentials => 'No saved entries.';

  @override
  String get actionClose => 'Close';

  @override
  String get layoutsTitle => 'Key layouts';

  @override
  String get layoutsManage => 'Manage layouts';

  @override
  String get layoutsMy => 'My layouts';

  @override
  String get layoutsInbox => 'Inbox';

  @override
  String get layoutsMarket => 'Marketplace';

  @override
  String get layoutsMine => 'Your listings';

  @override
  String get layoutsGame => 'Search games';

  @override
  String get layoutsAllGames => 'All games';

  @override
  String get layoutsSearch => 'Search by name or ID';

  @override
  String get layoutsSearchButton => 'Search';

  @override
  String get layoutsName => 'Layout name';

  @override
  String get layoutsSelectButton => 'Select button';

  @override
  String layoutsButtonChoice(Object index, Object label) {
    return '$index - $label';
  }

  @override
  String get layoutsButtonName => 'Button name';

  @override
  String get layoutsButtonNameInvalid =>
      'Enter a button name with 1 to 32 characters.';

  @override
  String get layoutsButtonTextRejected =>
      'Button text failed review. Edit the text and try again.';

  @override
  String get layoutsBack => 'Back to list';

  @override
  String get layoutsDelete => 'Delete layout';

  @override
  String get layoutsDeletePrompt => 'Delete this layout from your account?';

  @override
  String get layoutsPublished => 'Published';

  @override
  String get layoutsRejected => 'Rejected in review';

  @override
  String get layoutsIconPending =>
      'Icon under review. The preset will publish automatically if approved.';

  @override
  String get layoutsIconUnavailable =>
      'Icon review is unavailable. Please submit again later.';

  @override
  String get layoutsIconUpdateRejected =>
      'New icon not approved. Your previous preset is unchanged.';

  @override
  String get layoutsDeleteListing => 'Delete listing';

  @override
  String get layoutsDeleteListingPrompt => 'Delete this public submission?';

  @override
  String get layoutsListingDeleted => 'Listing deleted.';

  @override
  String get layoutsAccept => 'Accept layout';

  @override
  String get layoutsAcceptPrompt =>
      'Accept this layout and add it to your account?';

  @override
  String get layoutsAdd => 'Add to my layouts';

  @override
  String get layoutsImported => 'Added to your layouts.';

  @override
  String get layoutsEmpty => 'No matching layouts';

  @override
  String get layoutsConflict => 'The layouts changed. Refresh and try again.';

  @override
  String layoutsIdentifier(Object id) {
    return 'Layout ID $id';
  }

  @override
  String layoutsEngagement(Object game, Object uses, Object shares) {
    return '$game - $uses users - $shares accepted shares';
  }

  @override
  String zeroOrRange(Object min, Object max) {
    return 'Enter 0 or $min–$max.';
  }

  @override
  String get lockPinMenu => 'Lock screen PIN…';

  @override
  String get lockPinTitle => 'Windows Lock Screen PIN';

  @override
  String get lockPinPausedHint =>
      'Automatic unlock did not complete last time and is paused. Save your PIN again to resume.';

  @override
  String get lockPinSavedHint =>
      'A Windows lock screen PIN is encrypted and saved for this device and will be filled automatically when the lock screen is detected.';

  @override
  String get lockPinEmptyHint =>
      'Encrypted and stored only in this Mac\'s Keychain to automatically unlock locked Windows devices under the same account.';

  @override
  String get lockPinPlaceholder => 'Enter a 4–127 digit PIN';

  @override
  String get lockPinInvalid => 'Enter a numeric PIN of 4 to 127 digits';

  @override
  String get lockPinRemoved => 'Lock screen PIN removed for this device';

  @override
  String get lockPinSaved => 'Lock screen PIN saved for this device';

  @override
  String get lockPinKeychainError =>
      'Unable to access Keychain to save the lock screen PIN';

  @override
  String get lockPinOpenInputFailed =>
      'Could not bring up the Windows lock screen PIN field; please unlock manually';

  @override
  String get lockPinAutofillFailed =>
      'Automatic lock screen PIN entry failed; please enter it manually';

  @override
  String get lockPinAutofillPausedNotice =>
      'Automatic unlock did not complete last time; PIN autofill is paused until you save it again';

  @override
  String get lockPinStateUpdateFailed =>
      'Unable to update the local lock screen PIN state';

  @override
  String get yuv444FallbackSuffix => ' (Fallback 4:2:0)';

  @override
  String get yuv444FallbackToast =>
      'This decoder does not support YUV 4:4:4; fell back to YUV 4:2:0';

  @override
  String get yuv444Hint =>
      'Preserves full chroma detail for sharper text and code; uses more bitrate and falls back to 4:2:0 if unsupported';

  @override
  String get outputVolume => 'Output volume';

  @override
  String nativeResolutionOption(Object width, Object height) {
    return '$width × $height (Native)';
  }

  @override
  String nativeFpsOption(Object fps) {
    return '$fps FPS (Native)';
  }

  @override
  String confirmTargetAction(Object action, Object target) {
    return '$action “$target”?';
  }

  @override
  String get listSeparator => ', ';
}
