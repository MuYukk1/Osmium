// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get remoteFloatWindow => "Mini window";

  @override
  String get remoteFloatPermission => "Allow the remote window";

  @override
  String get remoteFloatPermissionHint => "Allow Osmium to display over other apps in system settings. Tap, drag, hold to right-click or scroll with two fingers. Use the top-right button to return to full screen.";

  @override
  String get remoteFloatOpenSettings => "Open settings";

  @override
  String get remoteFloatDenied => "Permission was not granted. The session will stay in full screen.";

  @override
  String get remoteFloatFailed => "Unable to open the mini window. The session will stay in full screen.";

  @override
  String get sessionSignOut => "Sign out after control ends";

  @override
  String get sessionSignOutConfirm => "This will request a system sign-out and close apps when this and future control sessions on this computer end. Save your work first. You can turn this off at any time.";

  @override
  String get sessionSignOutUnavailable => "Sign-out unavailable on this connection";

  @override
  String get sessionSignOutPending => "Wait for the remote computer to confirm before disconnecting.";

  @override
  String get sessionSignOutHint => "Applies only to this computer. Signing out closes open apps.";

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
  String get factorPhoneRequest => 'Are you signing in?';

  @override
  String get factorPhoneEnter => 'Enter the 6 digits shown on your own sign-in screen. Deny the request if you did not start it.';

  @override
  String get factorPhoneDevice => 'Device';

  @override
  String get factorPhoneAddress => 'IP address';

  @override
  String get factorPhoneMethod => 'Sign-in method';

  @override
  String get factorPhoneCode => '6 digits from the sign-in screen';

  @override
  String get factorPhoneApprove => 'Approve sign-in';

  @override
  String get factorPhoneReject => 'Deny';

  @override
  String get factorPhoneApproved => 'Sign-in approved.';

  @override
  String get factorPhoneAwaiting => 'Open Osmium to review a sign-in request.';

  @override
  String get factorPhoneOther => 'Other sign-in method';

  @override
  String get factorPhonePair => 'Pair this phone';

  @override
  String get factorPhoneReplace => 'Use this phone instead';

  @override
  String get factorPhonePaired => 'This phone can approve sign-ins on computers and desktop browsers.';

  @override
  String get factorPhoneNotPaired => 'Pair this phone to approve computer and desktop web sign-ins. Mobile sign-ins still require a separate second factor.';

  @override
  String get factorPhonePairedElsewhere => 'Another phone receives requests. Pairing this phone will disconnect the previous one.';

  @override
  String get factorPhoneNeedsTotp => 'Set up an authenticator first. Phone approval is an additional second factor.';

  @override
  String get factorTotpSetup => 'Set up authenticator';

  @override
  String get factorTotpHelp => 'Add this setup key in your authenticator, then enter the 6 digits it generates. Keep the key private.';

  @override
  String get factorTotpReady => 'Authenticator enabled. Wait for the next code to pair this phone.';

  @override
  String get factorPasswordNeeded => 'Set a sign-in password for this account first.';

  @override
  String get factorPhoneCheck => 'Check pending requests';

  @override
  String get factorPhoneNone => 'No pending sign-in requests.';

  @override
  String get factorPhoneWrong => 'The numbers do not match. Three incorrect attempts deny this request.';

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
  String get terminalCommandEditor => "Edit command";

  @override
  String get terminalSelectText => "Select text";

  @override
  String get terminalSelectEverything => "Select all";

  @override
  String get terminalEditHint => "Enter a command and press Return";

  @override
  String get terminalCutText => "Cut";

  @override
  String get quickAppNew => "Add app";

  @override
  String get quickAppHint => "Choose an app on an online computer in this account. Hold a shortcut to remove it.";

  @override
  String get quickAppPickDevice => "Select a computer";

  @override
  String get quickAppNoDevices => "No computers available. Enable Quick Launch on a computer in this account and keep it online.";

  @override
  String get quickAppBrowser => "Choose an application";

  @override
  String get quickAppPath => "File or folder path";

  @override
  String get quickAppVerify => "Check path";

  @override
  String get quickAppRoot => "All locations";

  @override
  String get quickAppUp => "Parent folder";

  @override
  String get quickAppNoFiles => "No applications here";

  @override
  String get quickAppLabel => "Shortcut name";

  @override
  String get quickAppLabelLimit => "Enter 1 to 80 characters";

  @override
  String get quickAppFailed => "Cannot read this application. Check the path and device permissions.";

  @override
  String get quickAppSaveFailed => "Could not save the shortcut. Check whether it was already added.";

  @override
  String get quickAppRemoveTitle => "Remove shortcut";

  @override
  String get quickAppRemoveNote => "Only the shortcut is removed. The application stays on the computer.";

  @override
  String get quickAppRemoved => "Shortcut removed";

  @override
  String get quickAppDeleteError => "Could not remove the shortcut. Try again later.";

  @override
  String get quickAppSaved => "Shortcut added";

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
  String get feedbackStartHint => 'Turn this on and reproduce the issue. Local logs will appear here when the session ends.';

  @override
  String get touchRipples => 'Tap feedback';

  @override
  String get switchMapping => 'Switch layout';

  @override
  String get inputModeHelp =>
      'Standard works without a driver. If an app ignores input, try the HID driver (HIDMaestro) or USB compatibility (USBIP-WIN2). Both require permission and the corresponding driver on the remote PC.';

  @override
  String get layoutShareEmail => 'Send by email';

  @override
  String get layoutCopyCode => 'Copy layout code';

  @override
  String get layoutCodeInfo =>
      'Upload a private copy outside the marketplace. One other account can claim the code within 7 days.';

  @override
  String get layoutCodeCopied => 'Layout code copied. Valid for 7 days.';

  @override
  String get layoutCodeImport => 'Enter layout code';

  @override
  String get layoutCodeInvalid => 'Code invalid, expired or already claimed';

  @override
  String get superScreen => 'Super Screen';

  @override
  String get superScreenStart => 'Enable Super Screen';

  @override
  String get superScreenAdjust => 'Adjust Super Screen';

  @override
  String get superScreenExit => 'Exit Super Screen';

  @override
  String get superScreenHint =>
      'Only the virtual display stays on. The remote PC screens may briefly light up when changing modes. Exiting or disconnecting restores the layout. Same account only. Choose 30-240 Hz, up to 144 Hz at 4K.';

  @override
  String get superScreenLocal => 'This screen';

  @override
  String get superScreenPreset => 'Choose a preset or customize below';

  @override
  String get superScreenInvalid =>
      'Enter even sizes from 320 to 3840 px, up to 2160 on the short side. Use 30-240 Hz within the 4K 144 Hz pixel rate.';

  @override
  String get superScreenWidth => 'Width';

  @override
  String get superScreenHeight => 'Height';

  @override
  String get superScreenHz => 'Hz';

  @override
  String get superScreenDriver =>
      'Install the virtual display driver in the remote PC settings first.';

  @override
  String get superScreenPending => 'Switching displays…';

  @override
  String get superScreenReady => 'Super Screen is on';

  @override
  String get superScreenRemoved => 'Displays restored';

  @override
  String get superScreenFailed =>
      'Could not switch displays. Check the remote PC display settings.';

  @override
  String get superScreenRestricted =>
      'Sign in to the same account, unlock the PC and exit other virtual display modes.';

  @override
  String get superScreenTimeout =>
      'No confirmation yet. Check the display status.';

  @override
  String get appTitle => 'Osmium';

  @override
  String get tabDevices => 'Devices';

  @override
  String get tabLaunch => 'Launch';

  @override
  String get tabConnect => 'Connect';

  @override
  String get tabMe => 'Me';

  @override
  String get actionCancel => 'Cancel';

  @override
  String get actionConfirm => 'OK';

  @override
  String get actionClose => 'Close';

  @override
  String get actionApply => 'Apply';

  @override
  String get actionRetry => 'Retry';

  @override
  String get actionDelete => 'Delete';

  @override
  String get actionSave => 'Save';

  @override
  String get actionCopy => 'Copy';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get languageSystem => 'Follow system';

  @override
  String get languageChinese => '简体中文';

  @override
  String get languageEnglish => 'English';

  @override
  String get serverUnreachableTitle => 'Can\'t reach the server';

  @override
  String get touchLayoutTitle => 'Touch keys';

  @override
  String get showButtons => 'Show buttons';

  @override
  String get hideButtons => 'Hide buttons';

  @override
  String get gameMode => 'Right-hand look';

  @override
  String get dragLayout => 'Drag to arrange';

  @override
  String get newPreset => 'New preset';

  @override
  String get deletePreset => 'Delete current preset';

  @override
  String get emptyPreset =>
      'This preset has no keys yet. Add one with the button below.';

  @override
  String get addButton => 'Add key';

  @override
  String get presetName => 'Preset name';

  @override
  String get name => 'Name';

  @override
  String get size => 'Size';

  @override
  String get opacity => 'Opacity';

  @override
  String get defaultPreset => 'Default';

  @override
  String get vrchatPreset => 'VRChat';

  @override
  String get copyPreset => 'Duplicate current preset';

  @override
  String get builtInPresetNotice =>
      'Built-in presets can\'t be deleted. Duplicate one to edit it.';

  @override
  String get presetNumberPrefix => 'Preset ';

  @override
  String get copyPresetShort => 'Duplicate';

  @override
  String get deletePresetShort => 'Delete';

  @override
  String get exportConfig => 'Export layout';

  @override
  String get importConfig => 'Import layout';

  @override
  String get sessionDebugMode => 'Debug mode';

  @override
  String get sessionDebugModeHint =>
      'Automatically record remote session diagnostics and save them on this device.';

  @override
  String get sessionDebugLogs => 'Remote session logs';

  @override
  String get sessionDebugLogsHint => 'View, share or delete saved session logs';

  @override
  String get sessionDebugLogsEmpty => 'No remote session logs yet';

  @override
  String get sessionDebugLogsLoadFailed =>
      'Couldn\'t read the remote session logs';

  @override
  String get sessionDebugLogShare => 'Share log';

  @override
  String get sessionDebugLogShareFailed =>
      'Couldn\'t open the system share sheet';

  @override
  String get sessionDebugLogDelete => 'Delete log';

  @override
  String get sessionDebugLogDeleteFailed => 'Couldn\'t delete this log';

  @override
  String get exportDialogTitle => 'Save key layout';

  @override
  String get importDialogTitle => 'Choose a key layout file';

  @override
  String get configFileName => 'osmium-touch-layout.json';

  @override
  String get exportSuccess => 'Layout exported';

  @override
  String get importSuccess => 'Layout imported';

  @override
  String get exportFailed => 'Failed to export the layout';

  @override
  String get importFailed => 'Import failed: invalid file format';

  @override
  String get editButton => 'Edit key';

  @override
  String get changeBinding => 'Change binding';

  @override
  String get horizontalPosition => 'Horizontal position';

  @override
  String get verticalPosition => 'Vertical position';

  @override
  String get deleteButton => 'Delete key';

  @override
  String get placementHint =>
      'Close the panel, drag the key into place, then tap Apply on the side';

  @override
  String get editPictureButtons => 'Edit on-screen keys';

  @override
  String get dragToReposition =>
      'Drag the button on the picture to reposition it';

  @override
  String get volume => 'Volume';

  @override
  String get muted => 'Muted';

  @override
  String get lookSpeed => 'Look speed';

  @override
  String get lookSensitivity => 'Look sensitivity';

  @override
  String get sprintShift => 'Stick + Shift';

  @override
  String get stickAsWheel => 'Stick as wheel';

  @override
  String get tapAsTouch => 'Touch mode';

  @override
  String get tapAsMouse => 'Mouse mode';

  @override
  String get middleKey => 'Middle button';

  @override
  String get wheelKey => 'Wheel';

  @override
  String get pickKey => 'Select key';

  @override
  String get singleKey => 'Single key';

  @override
  String get comboKey => 'Combo';

  @override
  String get touchComboHint => 'Select keys in press order';

  @override
  String get touchKeysAll => 'All keys';

  @override
  String get touchKeysMain => 'Main keys';

  @override
  String get touchKeysModifiers => 'Modifiers';

  @override
  String get touchKeysSymbols => 'Symbols';

  @override
  String get touchKeysNavigation => 'Navigation';

  @override
  String get touchKeysFunction => 'F1-F24';

  @override
  String get touchKeysNumpad => 'Numpad';

  @override
  String get touchKeysMedia => 'Media';

  @override
  String get touchKeysBrowser => 'Browser';

  @override
  String get touchKeysInputMethod => 'IME';

  @override
  String get touchKeysExtra => 'Special keys';

  @override
  String get mouseX1 => 'Side button X1';

  @override
  String get mouseX2 => 'Side button X2';

  @override
  String get mouse => 'Mouse';

  @override
  String get joystick => 'Stick';

  @override
  String get mouseLeft => 'Left button';

  @override
  String get mouseMiddle => 'Middle button';

  @override
  String get mouseRight => 'Right button';

  @override
  String get touchWheelUp => 'Wheel up';

  @override
  String get touchWheelDown => 'Wheel down';

  @override
  String get touchToggleButtons => 'Show or hide buttons';

  @override
  String get shortMouseLeft => 'Left';

  @override
  String get shortMouseMiddle => 'Middle';

  @override
  String get shortMouseRight => 'Right';

  @override
  String get unbound => 'Not bound';

  @override
  String get keys => 'Keys';

  @override
  String get screenRatio => 'Screen ratio';

  @override
  String get displayModeFit => 'Fit';

  @override
  String get displayModeStretch => 'Stretch';

  @override
  String get displayModeOriginal => 'Original';

  @override
  String get unableToOpenTheDownloadLink => 'Unable to open the download link';

  @override
  String get enterThe9DigitDeviceCode => 'Enter the 9-digit device code';

  @override
  String get str9DigitDeviceCode => '9-digit device code';

  @override
  String get accessPassword => 'Access password';

  @override
  String get noPassword => 'No password';

  @override
  String get endToEndEncryptionIsOn => 'End-to-end encryption is on';

  @override
  String get endToEndEncryptionIsOff => 'End-to-end encryption is off';

  @override
  String get connectNow => 'Connect now';

  @override
  String get recentConnections => 'Recent connections';

  @override
  String get viewOnly => 'View only';

  @override
  String get startViewing => 'Start viewing';

  @override
  String get hostInputNotAllowed =>
      'The target device hasn’t allowed keyboard and mouse control.';

  @override
  String get deleteRecord => 'Delete record';

  @override
  String get checkingTheTargetDeviceSStatusPermissionsAndAppF =>
      'Checking the target device\'s status, permissions and app folder…';

  @override
  String get canTLaunch => 'Can\'t launch';

  @override
  String get pullToRefresh => 'Pull to refresh';

  @override
  String get releaseToRefresh => 'Release to refresh';

  @override
  String get refreshing => 'Refreshing…';

  @override
  String get refreshed => 'Refreshed';

  @override
  String get signInToUseQuickLaunch => 'Sign in to use Quick Launch';

  @override
  String get onceYouReSignedInToTheSameAccountLaunchTheGamesA =>
      'Once you\'re signed in to the same account, launch the games and apps you added on your PC with one tap. Remote control opens as soon as the window is ready.';

  @override
  String get signIn => 'Sign in';

  @override
  String get noQuickLaunchAppsYet => 'No Quick Launch apps yet';

  @override
  String get onYourPcOpenQuickLaunchPickAComputerWithTheFeatu =>
      'On your PC, open Quick Launch, pick a computer with the feature enabled and add apps there. They sync here automatically.';

  @override
  String get refreshList => 'Refresh list';

  @override
  String get quickLaunch => 'Quick Launch';

  @override
  String get gotIt => 'Got it';

  @override
  String get importantNotice => 'Important notice';

  @override
  String get announcement => 'Announcement';

  @override
  String get pleaseReadThisAnnouncement => 'Please read this announcement';

  @override
  String get gotIt2 => 'Got it';

  @override
  String get wirelessExtendedDisplay => 'Wireless extended display';

  @override
  String get theVirtualDisplayIsRemovedFromThePcWhenTheSessio =>
      'The virtual display is removed from the PC when the session ends.';

  @override
  String get decline => 'Decline';

  @override
  String get useAsExtendedDisplay => 'Use as extended display';

  @override
  String get aNewVersionIsAvailable => 'A new version is available.';

  @override
  String get downloadIpa => 'Download IPA';

  @override
  String get downloadApk => 'Download APK';

  @override
  String get downloadHap => 'Download HAP';

  @override
  String get exportReceivedFile => 'Export received file';

  @override
  String get noReceivedFiles => 'No received files yet';

  @override
  String get receivedFileSaved => 'File saved';

  @override
  String get receivedFileExportFailed =>
      'Could not save the file. Please try again.';

  @override
  String get copied => 'Copied';

  @override
  String get verificationExpiredPleaseTryAgain =>
      'Verification expired. Please try again.';

  @override
  String get verificationExpired => 'Verification expired';

  @override
  String get securityCheck => 'Security check';

  @override
  String get scanTheQrCodeShownInTheOsmiumDesktopApp =>
      'Scan the QR code shown in the Osmium desktop app';

  @override
  String get cameraAccessIsRequiredToScanQrCodes =>
      'Camera access is required to scan QR codes';

  @override
  String get canTStartTheCamera => 'Can\'t start the camera';

  @override
  String get qrSignUpFailed => 'QR sign-up failed';

  @override
  String get couldnTStartTheSecurityCheck =>
      'Couldn\'t start the security check';

  @override
  String get theServerReturnedAnInvalidConfirmationToken =>
      'The server returned an invalid confirmation token';

  @override
  String get signInConfirmationFailed => 'Sign-in confirmation failed';

  @override
  String get qrSignIn => 'QR sign-in';

  @override
  String get verifyingTheQrCode => 'Verifying the QR code…';

  @override
  String get externalScan => 'External scan';

  @override
  String get signInIp => 'Sign-in IP';

  @override
  String get location => 'Location';

  @override
  String get unknownLocation => 'Unknown location';

  @override
  String get signInTime => 'Sign-in time';

  @override
  String get deviceCode => 'Device code';

  @override
  String get confirmSignIn => 'Confirm sign-in';

  @override
  String get cancelSignIn => 'Cancel sign-in';

  @override
  String get signInConfirmed => 'Sign-in confirmed';

  @override
  String get qrSignInFailed => 'QR sign-in failed';

  @override
  String get back => 'Back';

  @override
  String launchingName(Object name) {
    return 'Launching $name';
  }

  @override
  String closeCountdown(Object seconds) {
    return 'Close (${seconds}s)';
  }

  @override
  String updateAvailableTitle(Object version) {
    return 'Osmium $version is available';
  }

  @override
  String confirmSignInCountdown(Object seconds) {
    return 'Confirm sign-in (${seconds}s)';
  }

  @override
  String extendedDisplayInviteBody(
    Object device,
    Object height,
    Object refreshRate,
    Object width,
  ) {
    return '$device wants to use this device as a Windows wireless extended display.\n\nScreen: $width × $height @ ${refreshRate}Hz\nThe virtual display is removed from the PC when the session ends.';
  }

  @override
  String get extDisplayPresetNative => 'Native';

  @override
  String get extDisplayPresetComfortable => 'Scaled';

  @override
  String get extDisplayPreset1080p => '1080P';

  @override
  String get extDisplayPreset1440p => '2K';

  @override
  String get extDisplayScaleLabel => 'Clarity';

  @override
  String get extDisplayRefreshCapLabel => 'Refresh cap';

  @override
  String get extDisplayRefreshAuto => 'Native';

  @override
  String get extDisplayOrientationLabel => 'Orientation';

  @override
  String get extDisplayOrientationFollow => 'Auto';

  @override
  String get extDisplayPureDisplayMode =>
      'Pure display (prevent accidental touch)';

  @override
  String get extDisplayPureDisplayShort => 'Lock touch';

  @override
  String get extDisplayRotate => 'Rotate';

  @override
  String get extDisplayReconnecting => 'Applying display settings...';

  @override
  String get extDisplayLaunchTitle => 'Wireless extended display';

  @override
  String extDisplayLaunchBody(
    String device,
    int width,
    int height,
    int refreshRate,
  ) {
    return 'Connect this device as a wireless extended display for $device.\n\nOutput: $width × $height @ ${refreshRate}Hz';
  }

  @override
  String get extDisplayConnectNow => 'Connect';

  @override
  String get extDisplaySpecSummary => 'Virtual display';

  @override
  String get restart => 'Restart';

  @override
  String get powerOff => 'Power off';

  @override
  String get preset => 'Preset';

  @override
  String copySuffix(Object name) {
    return '$name copy';
  }

  @override
  String buttonCount(Object count) {
    return '$count keys';
  }

  @override
  String portMappingListening(Object running, Object total) {
    return '$running/$total listening';
  }

  @override
  String portMappingLocal(Object port) {
    return 'Local :$port';
  }

  @override
  String get controls => 'Controls';

  @override
  String get display => 'Display';

  @override
  String get audioTransfer => 'Audio & transfer';

  @override
  String get system => 'System';

  @override
  String get endSession => 'End session';

  @override
  String get portrait => 'Portrait';

  @override
  String get landscape => 'Landscape';

  @override
  String get sound => 'Sound';

  @override
  String get refreshPicture => 'Refresh picture';

  @override
  String get screenTouch => 'Screen touch';

  @override
  String get mousePointer => 'Mouse pointer';

  @override
  String get pointerSpeed => 'Pointer speed';

  @override
  String get pointerSize => 'Pointer size';

  @override
  String get pointerSizeSource => 'Size source';

  @override
  String get pointerSizeHost => 'Remote';

  @override
  String get pointerSizeController => 'Local';

  @override
  String get magnifier => 'Magnifier';

  @override
  String get bottomMouseBar => 'Bottom mouse bar';

  @override
  String get pinchToZoom => 'Pinch to zoom';

  @override
  String get autoShowKeyboard => 'Auto-show keyboard';

  @override
  String get physicalKeyboardShortcuts => 'Physical keyboard shortcuts';

  @override
  String get physicalKeyboardShortcutsHint =>
      'Enable in Accessibility settings to send shortcuts like Win+R while the remote session is in focus.';

  @override
  String get iosPhysicalKeyboardShortcutsHint =>
      'External keyboard input goes to the remote device while the session is in focus. iOS handles its reserved shortcuts.';

  @override
  String get physicalKeyboardShortcutsEnabled => 'On';

  @override
  String get physicalKeyboardAccessibilityUnavailable =>
      'Could not open Accessibility settings';

  @override
  String get altCapsLockAsAltTab => 'Map Alt+CapsLock to Alt+Tab';

  @override
  String get altCapsLockAsAltTabHint =>
      'Send Alt+CapsLock as remote Alt+Tab on a physical keyboard when the system intercepts Alt+Tab.';

  @override
  String get captureExternalMouse => 'Capture external mouse';

  @override
  String get externalMouseSensitivity => 'External mouse sensitivity';

  @override
  String get externalScrollSensitivity => 'External scroll sensitivity';

  @override
  String get ime => 'IME';

  @override
  String get phoneIme => 'Phone keyboard';

  @override
  String get floatingKeyboard => 'Floating keyboard';

  @override
  String get keyboardShortcuts => 'Shortcuts';

  @override
  String get expandFloatingKeyboard => 'Expand floating keyboard';

  @override
  String get collapseFloatingKeyboard => 'Collapse floating keyboard';

  @override
  String get closeKeyboard => 'Close keyboard';

  @override
  String get sendDraftText => 'Send text';

  @override
  String get pcKeyboard => 'PC keyboard';

  @override
  String get display2 => 'Display';

  @override
  String get hostDisplayScale => 'Windows scaling';

  @override
  String get hostDisplayScaleFailed =>
      'Could not change the Windows display scale.';

  @override
  String get hostDisplayScaleUnconfirmed =>
      'Windows has not confirmed the display scale change.';

  @override
  String get streamResolution => 'Stream resolution';

  @override
  String get followHostDisplay => 'Follow host';

  @override
  String get followControllerDisplay => 'Follow controller';

  @override
  String get frameRate => 'Frame rate';

  @override
  String get autoBitrate => 'Auto bitrate';

  @override
  String get harmonyKeyboardHint =>
      'Physical keyboard input goes to the remote device while focused. HarmonyOS handles reserved shortcuts.';

  @override
  String get harmonySdrHint => 'Remote video is displayed in SDR.';

  @override
  String get androidHdrToneMapping =>
      'The host tone-maps HDR to SDR for Android.';

  @override
  String get yuv420DecodeFallback =>
      'YUV 4:4:4 decoding failed. Switching this session to 4:2:0.';

  @override
  String windowsFpsLimitNotice(int requested, int limit) {
    return 'The requested frame rate of $requested FPS exceeds the Windows host limit of $limit FPS.';
  }

  @override
  String get unlock500MbpsCap => 'Unlock 500 Mbps cap';

  @override
  String get bitrate => 'Bitrate';

  @override
  String get off => 'Off';

  @override
  String get compact => 'Compact';

  @override
  String get standard => 'Standard';

  @override
  String get detailed => 'Detailed';

  @override
  String get microphone => 'Microphone';

  @override
  String get micPlaybackHint => 'Your voice may play on the remote device.';

  @override
  String get virtualAudioDevice => 'Virtual audio device';

  @override
  String get inputBackend => 'Input mode';

  @override
  String get inputSystem => 'Standard';

  @override
  String get inputDriver => 'USB compatibility';

  @override
  String get inputHidMaestro => 'HID driver';

  @override
  String get inputHidMaestroDisabled =>
      'Enable HIDMaestro on the Windows host as administrator, then reconnect.';

  @override
  String get inputHidMaestroFallback =>
      'HIDMaestro is unavailable. Using USBIP-WIN2.';

  @override
  String get inputDriverNotAllowed =>
      'Allow the virtual keyboard and mouse driver on the host, then reconnect.';

  @override
  String get inputDriverRestricted =>
      'Driver input is unavailable on this desktop. Using user mode.';

  @override
  String get inputDriverMissing => 'USBIP-WIN2 is not installed on the host.';

  @override
  String get inputDriverPreparing =>
      'Connecting the virtual keyboard and mouse…';

  @override
  String get inputDriverUnavailable =>
      'Driver connection failed. Using user mode. Select a driver to retry.';

  @override
  String get sendClipboard => 'Send clipboard';

  @override
  String get sendFile => 'Send file';

  @override
  String get portMapping => 'Port mapping';

  @override
  String get privacyScreen => 'Privacy screen';

  @override
  String get taskManager => 'Task Manager';

  @override
  String get lock => 'Lock';

  @override
  String get lockPin => 'Automatic PIN unlock';

  @override
  String get lockPinHint =>
      'Store this PC’s numeric Windows Hello PIN encrypted on this device only. On future connections, fill it once if the PC is locked and PIN sign-in is selected.';

  @override
  String get lockPinEnabled =>
      'Enabled. The PIN is encrypted on this device only. Enter a new PIN to replace it or delete it to turn off automatic unlock.';

  @override
  String get lockPinPaused =>
      'The last unlock was not confirmed. Autofill is paused. Check and save the PIN again, or delete it from this device.';

  @override
  String get lockPinDigits => 'Enter a 4–127 digit PIN';

  @override
  String get lockPinSave => 'Save and enable';

  @override
  String get lockPinManual =>
      'Automatic unlock was not confirmed. Sign in manually and check your PIN settings.';

  @override
  String get lockPinNotReady =>
      'No PIN field detected. Check that the PC’s system input service is running and PIN sign-in is selected.';

  @override
  String get lockPinStorageError =>
      'Could not access secure storage on this device. Check your PIN settings.';

  @override
  String get lockPinSaved =>
      'PIN saved securely on this device for future connections.';

  @override
  String get lockPinRemoved => 'PIN removed from this device.';

  @override
  String get restartHost => 'Restart host';

  @override
  String get shutDown => 'Shut down';

  @override
  String get remoteHost => 'Remote host';

  @override
  String get failed => 'Failed';

  @override
  String get completed => 'Completed';

  @override
  String get listensOnlyOn127001AndLetsTheHostConnectToTheTar =>
      'Listens only on 127.0.0.1 and lets the host connect to the target';

  @override
  String get addRule => 'Add rule';

  @override
  String get startAll => 'Start all';

  @override
  String get stopAll => 'Stop all';

  @override
  String get rules => 'Rules';

  @override
  String get noRulesYetAddOneToForwardALocalPortToAnAddressOn =>
      'No rules yet. Add one to forward a local port to an address on the host.';

  @override
  String get localPortMustBeBetween1And65535 =>
      'Local port must be between 1 and 65535';

  @override
  String get targetPortMustBeBetween1And65535 =>
      'Target port must be between 1 and 65535';

  @override
  String get targetAddressIsnTAValidIpOrHostname =>
      'Target address isn\'t a valid IP or hostname';

  @override
  String get newPortMapping => 'New port mapping';

  @override
  String get editPortMapping => 'Edit port mapping';

  @override
  String get localPort => 'Local port';

  @override
  String get eG8080 => 'e.g. 8080';

  @override
  String get targetAddress => 'Target address';

  @override
  String get targetPort => 'Target port';

  @override
  String get eG80 => 'e.g. 80';

  @override
  String get nameOptional => 'Name (optional)';

  @override
  String get eGHomeDashboard => 'e.g. Home dashboard';

  @override
  String get keyboard => 'Keyboard';

  @override
  String get desktop => 'Desktop';

  @override
  String get taskView => 'Task view';

  @override
  String get dragging => 'Dragging';

  @override
  String get drag => 'Drag';

  @override
  String get currentKey => 'Current key';

  @override
  String get edit => 'Edit';

  @override
  String get layout => 'Layout';

  @override
  String get pending => 'Pending';

  @override
  String get hide => 'Hide';

  @override
  String get pendingText => 'Pending text';

  @override
  String get waitingForTheFirstFrame => 'Waiting for the first frame';

  @override
  String get connectionLost => 'Connection lost';

  @override
  String get reconnect => 'Reconnect';

  @override
  String get resumeInterruptedSession => 'Resume interrupted connection';

  @override
  String get reconnectingNetwork => 'Connection lost. Reconnecting…';

  @override
  String get waitForPairedLan =>
      'Waiting for the paired device to return to the local network…';

  @override
  String get showNetworkQualityWarnings => 'Show network quality warnings';

  @override
  String get dismissNetworkWarning => 'Dismiss for this session';

  @override
  String get weakNetworkNotice =>
      'Unstable network. Video and input may be delayed.';

  @override
  String failureTitle(Object title) {
    return '$title failed';
  }

  @override
  String remotePowerRequiredBody(Object device) {
    return '$device hasn\'t enabled remote power yet. Turn it on in Settings → Remote power on that PC, and make sure Wake-on-LAN is enabled in the BIOS.';
  }

  @override
  String wakeNoMacBody(Object device) {
    return 'Couldn\'t read the MAC address of $device. Enable remote power on the target PC while it is online.';
  }

  @override
  String confirmRemoteRestartBody(Object device) {
    return 'Restart $device remotely? The target PC will force-restart in about 3 seconds; unsaved work may be lost.';
  }

  @override
  String confirmRemoteShutdownBody(Object device) {
    return 'Shut down $device remotely? The target PC will force-shut down in about 3 seconds; unsaved work may be lost.';
  }

  @override
  String deviceIdOffline(Object id) {
    return '$id | Offline';
  }

  @override
  String deviceIdControlled(Object id) {
    return '$id | In session';
  }

  @override
  String get onlineFirst => 'Online first';

  @override
  String get wake => 'Wake';

  @override
  String get restart2 => 'Restart';

  @override
  String get shutDown2 => 'Shut down';

  @override
  String get completeYourAccountSecurity => 'Complete your account security';

  @override
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass =>
      'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after that.';

  @override
  String get remotePowerIsOff => 'Remote power is off';

  @override
  String get canTWakeTheDevice => 'Can\'t wake the device';

  @override
  String get computerConnection => 'Computer connection';

  @override
  String get connectWithDeviceCode => 'Connect with device code';

  @override
  String get searchDevices => 'Search devices';

  @override
  String get finishAccountSetup => 'Finish account setup';

  @override
  String get off2 => 'Off';

  @override
  String get noMac => 'No MAC';

  @override
  String get remoteControl => 'Remote control';

  @override
  String get useAsExtendedDisplay2 => 'Use as extended display';

  @override
  String get wakeWakeOnLan => 'Wake (Wake-on-LAN)';

  @override
  String get rename => 'Rename';

  @override
  String get copyDeviceCode => 'Copy device code';

  @override
  String get forceDisconnect => 'Force disconnect';

  @override
  String get removeDevice => 'Remove device';

  @override
  String get renameDevice => 'Rename device';

  @override
  String get deviceName => 'Device name';

  @override
  String get confirmRemoteRestart => 'Confirm remote restart';

  @override
  String get remoteUpdate => 'Update remotely';

  @override
  String confirmRemoteUpdateBody(Object device) {
    return 'Check for and install the latest available version on $device? The device will go offline during the update.';
  }

  @override
  String get remoteUpdateStarted => 'The device has started updating.';

  @override
  String get remoteUpdateCurrent =>
      'The device is already running the latest available version.';

  @override
  String get remoteUpdateBusy =>
      'The device is busy. Try again when it is idle.';

  @override
  String get remoteUpdateUnavailable =>
      'The device is offline or does not support remote updates.';

  @override
  String get remoteUpdateUnconfirmed =>
      'The device did not confirm the request. Check its status again in a moment.';

  @override
  String get remoteUpdateFailed =>
      'The remote update could not be started. Try again later.';

  @override
  String get confirmRemoteShutdown => 'Confirm remote shutdown';

  @override
  String get restartNow => 'Restart now';

  @override
  String get shutDownNow => 'Shut down now';

  @override
  String get remotePower => 'Remote power';

  @override
  String get allDevices => 'All devices';

  @override
  String get onlineDevices => 'Online devices';

  @override
  String get list => 'List';

  @override
  String get grid => 'Grid';

  @override
  String get view => 'View';

  @override
  String get powerOn => 'Power on';

  @override
  String get more => 'More';

  @override
  String get signIn2 => 'Sign in';

  @override
  String get noDevicesYet => 'No devices yet';

  @override
  String get noMatchingDevices => 'No matching devices';

  @override
  String get resetFilters => 'Reset filters';

  @override
  String get str6DigitAuthenticatorCode => '6-digit authenticator code';

  @override
  String get str6DigitEmailCode => '6-digit email code';

  @override
  String get back2 => 'Back';

  @override
  String get next => 'Next';

  @override
  String get thePasswordsDonTMatch => 'The passwords don\'t match';

  @override
  String get twoStepVerification => 'Two-step verification';

  @override
  String get twoStepVerificationTimedOutPleaseSignInAgain =>
      'Two-step verification timed out. Please sign in again.';

  @override
  String get primaryEmail => 'Primary email';

  @override
  String get signInWithALoginKey => 'Sign in with a login key';

  @override
  String get recoveryEmail => 'Recovery email';

  @override
  String get otherSignInOptions => 'Other sign-in options';

  @override
  String get incorrectAuthenticatorCodePleaseTryAgain =>
      'Incorrect authenticator code. Please try again.';

  @override
  String get couldnTStartTheSignInPleaseTryAgain =>
      'Couldn\'t start the sign-in. Please try again.';

  @override
  String get sending => 'Sending…';

  @override
  String get couldnTSend => 'Couldn\'t send';

  @override
  String get sendCode => 'Send code';

  @override
  String get password => 'Password';

  @override
  String get passwordResetSignInWithYourNewPassword =>
      'Password reset. Sign in with your new password.';

  @override
  String get passwordMustBe8To128Characters =>
      'Password must be 8 to 128 characters';

  @override
  String get canTReachTheServerRightNowSoSigningInIsnTPossibl =>
      'Can\'t reach the server right now, so signing in isn\'t possible. Check your network and try again.';

  @override
  String get thisAccountUses2faEnterThe6DigitCodeFromYourAuth =>
      'This account uses 2FA. Enter the 6-digit code from your authenticator app.';

  @override
  String get wechat => 'WeChat';

  @override
  String get recoverAccount => 'Recover account';

  @override
  String get submitting => 'Submitting…';

  @override
  String get newPassword8128Characters => 'New password (8-128 characters)';

  @override
  String get canTSignIn => 'Can\'t sign in?';

  @override
  String get displayName => 'Display name';

  @override
  String get couldnTOpenTheBrowserCheckYourDefaultBrowserSett =>
      'Couldn\'t open the browser. Check your default browser settings.';

  @override
  String get lookupFailed => 'Lookup failed';

  @override
  String get lookingUp => 'Looking up…';

  @override
  String get thisServerDoesnTAcceptSignUpsYet =>
      'This server doesn\'t accept sign-ups yet';

  @override
  String get signUp => 'Sign up';

  @override
  String get signUpFailed => 'Sign-up failed';

  @override
  String get signUpAndSignIn => 'Sign up and sign in';

  @override
  String get signIn3 => 'Sign in';

  @override
  String get signingIn => 'Signing in…';

  @override
  String get signInFailed => 'Sign-in failed';

  @override
  String get loginKey => 'Login key';

  @override
  String get theLoginKeyIsInvalidOrWasRemoved =>
      'The login key is invalid or was removed';

  @override
  String get signInAuthorizationWasnTCompletedPleaseTryAgain =>
      'Sign-in authorization wasn\'t completed. Please try again.';

  @override
  String get confirmFullEmail => 'Confirm full email';

  @override
  String get confirmNewPassword => 'Confirm new password';

  @override
  String get getCode => 'Get code';

  @override
  String get enterThe6DigitAuthenticatorCode =>
      'Enter the 6-digit authenticator code';

  @override
  String get enterThe6DigitEmailCode => 'Enter the 6-digit email code';

  @override
  String get enterYourFullEmail => 'Enter your full email';

  @override
  String get enterAValidEmailAddress => 'Enter a valid email address';

  @override
  String get enterAValidEmail => 'Enter a valid email';

  @override
  String get enterYourLoginKey => 'Enter your login key';

  @override
  String get enterYourEmailAndPassword => 'Enter your email and password';

  @override
  String get enterTheEmailCode => 'Enter the email code';

  @override
  String get enterALoginKeyYouCreatedEarlierToSignInQuickly =>
      'Enter a login key you created earlier to sign in quickly.';

  @override
  String get enterYourAccountOrRecoveryEmail =>
      'Enter your account or recovery email';

  @override
  String get email => 'Email';

  @override
  String get emailAddress => 'Email address';

  @override
  String get resend => 'Resend';

  @override
  String get reopen => 'Reopen';

  @override
  String get resetPassword => 'Reset password';

  @override
  String get passwordResetFailed => 'Password reset failed';

  @override
  String get verifying => 'Verifying…';

  @override
  String get verifyToContinue => 'Verify to continue';

  @override
  String get verificationExpiredPleaseTryAgain2 =>
      'Verification expired. Please try again.';

  @override
  String get verifyAndSignIn => 'Verify and sign in';

  @override
  String get code => 'Code';

  @override
  String get verifyEmail => 'Verify email';

  @override
  String signInWithProvider(Object provider) {
    return 'Sign in with $provider';
  }

  @override
  String completeProviderAuthInBrowser(Object provider) {
    return 'Complete the $provider sign-in in your browser; you\'ll be returned to Osmium automatically.';
  }

  @override
  String receiveEmailAt(Object email) {
    return 'Receiving at: $email';
  }

  @override
  String codeSentTo(Object email) {
    return 'Code sent to $email';
  }

  @override
  String get thisServerHasnTPublishedAnIosBuildYet =>
      'This server hasn\'t published an iOS build yet';

  @override
  String get checkFailedPleaseTryAgain => 'Check failed. Please try again.';

  @override
  String get youReOnTheLatestVersion => 'You\'re on the latest version';

  @override
  String get couldnTStartLinkingPleaseTryAgain =>
      'Couldn\'t start linking. Please try again.';

  @override
  String get accountLinkingWasnTCompletedPleaseTryAgain =>
      'Account linking wasn\'t completed. Please try again.';

  @override
  String get couldnTUnlinkTheAccount => 'Couldn\'t unlink the account';

  @override
  String get couldnTReadTheSelectedImage => 'Couldn\'t read the selected image';

  @override
  String get imageProcessingFailedTryADifferentImage =>
      'Image processing failed. Try a different image.';

  @override
  String get couldnTUpdateTheAvatar => 'Couldn\'t update the avatar';

  @override
  String get avatarUploadFailed => 'Avatar upload failed';

  @override
  String get couldnTRemoveTheAvatar => 'Couldn\'t remove the avatar';

  @override
  String get enterADisplayName => 'Enter a display name';

  @override
  String get couldnTChangeTheDisplayName => 'Couldn\'t change the display name';

  @override
  String get enterYourCurrentPassword => 'Enter your current password';

  @override
  String get enterYourCurrentFullEmail => 'Enter your current full email';

  @override
  String get enterAValidNewEmail => 'Enter a valid new email';

  @override
  String get enterTheCode => 'Enter the code';

  @override
  String get couldnTBindTheEmail => 'Couldn\'t bind the email';

  @override
  String get couldnTChangeTheEmail => 'Couldn\'t change the email';

  @override
  String get couldnTSetThePassword => 'Couldn\'t set the password';

  @override
  String get couldnTGetTheLoginKey => 'Couldn\'t get the login key';

  @override
  String get couldnTRemoveTheLoginKey => 'Couldn\'t remove the login key';

  @override
  String get bindAnEmailBeforeCreatingALoginKey =>
      'Bind an email before creating a login key';

  @override
  String get couldnTSendTheCode => 'Couldn\'t send the code';

  @override
  String get couldnTCreateTheLoginKey => 'Couldn\'t create the login key';

  @override
  String get enterYourCurrentPassword2 => 'Enter your current password';

  @override
  String get enterAValidRecoveryEmailAddress =>
      'Enter a valid recovery email address';

  @override
  String get recoveryEmailRemoved => 'Recovery email removed';

  @override
  String get recoveryEmailUpdated => 'Recovery email updated';

  @override
  String get operationFailed => 'Operation failed';

  @override
  String get enterAValidServerAddressOrLeaveItEmptyForTheOffi =>
      'Enter a valid server address, or leave it empty for the official server';

  @override
  String get thisDevice => 'This device';

  @override
  String get thisDeviceSCode => 'This device\'s code';

  @override
  String get thisDeviceSName => 'This device\'s name';

  @override
  String get control => 'Control';

  @override
  String get defaultControlMode => 'Default control mode';

  @override
  String get screenTouch2 => 'Screen touch';

  @override
  String get precisionMouse => 'Precision mouse';

  @override
  String get precisionMouseAcceleration => 'Mouse acceleration';

  @override
  String get defaultPrecisionMouseAcceleration =>
      'Default precision mouse acceleration';

  @override
  String get precisionMagnifier => 'Precision magnifier';

  @override
  String get precisionMouseBottomBar => 'Precision mouse bottom bar';

  @override
  String get haptics => 'Haptics';

  @override
  String get picturePerformance => 'Picture & performance';

  @override
  String get maxStreamResolution => 'Max stream resolution';

  @override
  String get unlockHighBitrateCap500Mbps =>
      'Unlock high bitrate cap (500 Mbps)';

  @override
  String get str150MbpsByDefaultUpTo500MbpsWhenEnabled =>
      '150 Mbps by default; up to 500 Mbps when enabled';

  @override
  String get codec => 'Codec';

  @override
  String get remoteAudio => 'Remote audio';

  @override
  String get connectionMode => 'Connection mode';

  @override
  String get appliesToConnectionsStartedHerePunchOnlyAndDirec =>
      'Automatic mode selects an internet route by connection quality. LAN and manually selected routes stay fixed.';

  @override
  String get punchOnly => 'Punch only';

  @override
  String get directOnly => 'Direct only';

  @override
  String get relayOnly => 'Relay only';

  @override
  String get sessionUseRelay => 'Use relay';

  @override
  String get sessionUseRelayHint => 'Switch the current session to a relay.';

  @override
  String get sessionAutomaticRelayFallback =>
      'Switch to relay during a session';

  @override
  String get sessionAutomaticRelayFallbackHint =>
      'In automatic mode, sustained high latency, packet loss or a stalled stream can trigger a relay. LAN and manually selected routes stay fixed.';

  @override
  String get sessionLanDirectOnlyHint => 'Unavailable on LAN';

  @override
  String get sessionRelaySwitching => 'Connecting to a relay';

  @override
  String get sessionRelaySwitched => 'Using relay';

  @override
  String get sessionRelaySwitchFailed =>
      'Could not switch to a relay. Continuing on the current connection.';

  @override
  String get sessionDirectSwitching => 'Trying a direct connection';

  @override
  String get sessionDirectSwitched => 'Switched to a direct connection';

  @override
  String get sessionDirectSwitchFailed =>
      'Could not connect directly. Continuing on the relay.';

  @override
  String get bypassLocalProxy => 'Bypass local proxy';

  @override
  String get bypassLocalProxyHint =>
      'Prefer Wi-Fi or Ethernet for LAN connections. If you still cannot connect, allow local network access in your VPN settings.';

  @override
  String get ipv6Direct => 'IPv6 direct connections';

  @override
  String get ipv6DirectHint =>
      'Both devices must enable this for new connections to use IPv6. Direct connections use IPv4 by default. LAN connections always use IPv4.';

  @override
  String get conservativePunching => 'Conservative punching';

  @override
  String get turnOnWhenTheRouterDropsOrStuttersLowersP2pProbe =>
      'Turn on when the router drops or stutters; lowers P2P probe concurrency';

  @override
  String get clipboardSync => 'Clipboard sync';

  @override
  String get serverAddress => 'Server address';

  @override
  String get showControllerOnlyDevices => 'Show controller-only devices';

  @override
  String get showControllerOnlyDevicesHint =>
      'Show phones, tablets, and web clients in the device list. They can only start remote sessions.';

  @override
  String get defaultOfficialServer => 'Default official server';

  @override
  String get securityAppearance => 'Security & appearance';

  @override
  String get endToEndEncryption => 'End-to-end encryption';

  @override
  String get performanceOverlay => 'Performance overlay';

  @override
  String get lockOsdPosition => 'Lock OSD position';

  @override
  String get networkOsd => 'Network status OSD';

  @override
  String osdSignalProtocol(String protocol) {
    return 'Signal $protocol';
  }

  @override
  String osdRelayProtocol(String protocol) {
    return 'Relay $protocol';
  }

  @override
  String get networkOsdTitle => 'Network status';

  @override
  String get networkOsdSize => 'Network OSD size';

  @override
  String get networkOsdSmall => 'Small';

  @override
  String get networkOsdMedium => 'Medium';

  @override
  String get networkOsdLarge => 'Large';

  @override
  String networkOsdBitrate(String value) {
    return 'Bitrate $value Mbps';
  }

  @override
  String networkOsdLoss(String value) {
    return 'Loss $value%';
  }

  @override
  String get viewDetailedStats => 'View detailed stats';

  @override
  String get statNetworkLatency => 'Network latency';

  @override
  String get statFrameLatency => 'Frame latency';

  @override
  String get statFrameRate => 'Frame rate';

  @override
  String get statBandwidth => 'Bandwidth';

  @override
  String get statPacketLoss => 'Packet loss';

  @override
  String get statConnectionTime => 'Connection time';

  @override
  String get statTransportChannel => 'Transport';

  @override
  String get statEncryptedChannel => 'Encrypted channel';

  @override
  String get statSignalProtocol => 'Signaling';

  @override
  String get statRelayProtocol => 'Relay protocol';

  @override
  String get statHostIp => 'Host IP';

  @override
  String get statClientIp => 'Client IP';

  @override
  String get statClientVersion => 'Client version';

  @override
  String get statClientSystem => 'Client OS';

  @override
  String get statResolution => 'Resolution';

  @override
  String get statCodecMode => 'Codec';

  @override
  String get statColorFormat => 'Color format';

  @override
  String get statDecoder => 'Decoder';

  @override
  String get statHardwareDecode => 'Hardware';

  @override
  String get statRouteLanDirect => 'UDP LAN Direct';

  @override
  String get statRouteIpv6Direct => 'UDP IPv6 Direct';

  @override
  String get statRouteP2pDirect => 'UDP P2P Direct';

  @override
  String get statRouteRelay => 'Cloud Relay';

  @override
  String statRouteRelayWithLocation(String location) {
    return 'Cloud Relay ($location)';
  }

  @override
  String get compact2 => 'Compact';

  @override
  String get standard2 => 'Standard';

  @override
  String get detailed2 => 'Detailed';

  @override
  String get appearance => 'Appearance';

  @override
  String get light => 'Light';

  @override
  String get dark => 'Dark';

  @override
  String get about => 'About';

  @override
  String get aboutGithubRepository => 'GitHub source code';

  @override
  String get aboutGithubContributors => 'GitHub contributors';

  @override
  String get aboutViewContributors => 'View all contributors on GitHub';

  @override
  String get aboutVersion => 'App version';

  @override
  String get aboutBuildHash => 'Build Git hash';

  @override
  String get aboutBuildInfoUnavailable => 'Unavailable';

  @override
  String get aboutOpenSourceLicenses => 'Open-source licenses';

  @override
  String get aboutLinkFailed => 'Unable to open the link';

  @override
  String get checkForUpdates => 'Check for updates';

  @override
  String get checking => 'Checking…';

  @override
  String get signOut => 'Sign out';

  @override
  String get restoreTheDefaultServer => 'Restore the default server';

  @override
  String get changeDisplayName => 'Change display name';

  @override
  String get saving => 'Saving…';

  @override
  String get bindEmail => 'Bind email';

  @override
  String get changeEmail => 'Change email';

  @override
  String get currentEmail => 'Current email';

  @override
  String get currentPassword => 'Current password';

  @override
  String get newEmail => 'New email';

  @override
  String get confirm => 'Confirm';

  @override
  String get setSignInPassword => 'Set sign-in password';

  @override
  String get confirmEmail => 'Confirm email';

  @override
  String get emailCode => 'Email code';

  @override
  String get emailCodeSpamHint =>
      'If the email does not arrive, check your spam or junk folder.';

  @override
  String get signInPassword8128Characters =>
      'Sign-in password (8-128 characters)';

  @override
  String get confirmSignInPassword => 'Confirm sign-in password';

  @override
  String get exit => 'Exit';

  @override
  String get youLlReturnToTheAppAutomaticallyOnceAuthorized =>
      'You\'ll return to the app automatically once authorized';

  @override
  String get unlinkAccount => 'Unlink account';

  @override
  String get working => 'Working…';

  @override
  String get unlink => 'Unlink';

  @override
  String get aLoginKeyLetsYouSignInToOsmiumWithoutAPasswordOr =>
      'Use a login key instead of a password. Two-step verification still applies when enabled.';

  @override
  String get noLoginKeysYet => 'No login keys yet';

  @override
  String get newKey => 'New key';

  @override
  String get remove => 'Remove';

  @override
  String get createLoginKey => 'Create login key';

  @override
  String get keyNameOptional => 'Key name (optional)';

  @override
  String get creating => 'Creating…';

  @override
  String get create => 'Create';

  @override
  String get loginKeyCreated => 'Login key created';

  @override
  String get thisKeyIsShownOnlyOnceCopyAndStoreItSomewhereSaf =>
      'This key is shown only once. Copy and store it somewhere safe before closing.';

  @override
  String get copyKey => 'Copy key';

  @override
  String get iVeSavedIt => 'I\'ve saved it';

  @override
  String get manageRecoveryEmail => 'Manage recovery email';

  @override
  String get addRecoveryEmail => 'Add recovery email';

  @override
  String get change => 'Change';

  @override
  String get newRecoveryEmail => 'New recovery email';

  @override
  String get remove2 => 'Remove';

  @override
  String get osmiumUser => 'Osmium user';

  @override
  String get noEmailBound => 'No email bound';

  @override
  String get incomplete => 'Incomplete';

  @override
  String get locked => 'Locked';

  @override
  String get forYourAccountSSecurityBindAnEmailAndSetASignInP =>
      'For your account\'s security, bind an email and set a sign-in password first. Remote power and profile edits unlock right after.';

  @override
  String get forYourAccountSSecuritySetASignInPasswordFirstRe =>
      'For your account\'s security, set a sign-in password first. Remote power and profile edits unlock right after.';

  @override
  String get changeAvatar => 'Change avatar';

  @override
  String get avatarTitle => 'Avatar';

  @override
  String get downloadAvatar => 'Download avatar';

  @override
  String get avatarSaved => 'Avatar saved';

  @override
  String get avatarSaveFailed => 'Could not save the avatar. Please try again.';

  @override
  String get removeAvatarConfirm =>
      'Remove your current avatar and restore the default one?';

  @override
  String get noAvatar => 'No avatar yet';

  @override
  String get avatarProfileRequired =>
      'Link an email address and set a password to change your avatar.';

  @override
  String get passwordRequired => 'Password required';

  @override
  String get completeYourAccount => 'Complete your account';

  @override
  String get removeAvatar => 'Remove avatar';

  @override
  String get notSet => 'Not set';

  @override
  String get bindAnEmailFirst => 'Bind an email first';

  @override
  String get linkedPlatforms => 'Linked platforms';

  @override
  String get tapToRetry => 'Tap to retry';

  @override
  String get loading => 'Loading…';

  @override
  String get googleAccount => 'Google account';

  @override
  String get appleAccount => 'Apple account';

  @override
  String get appleSignIn => 'Sign in with Apple';

  @override
  String get microsoftAccount => 'Microsoft account';

  @override
  String get githubAccount => 'GitHub account';

  @override
  String get qqAccount => 'QQ account';

  @override
  String get wechatAccount => 'WeChat account';

  @override
  String get linked => 'Linked';

  @override
  String get link => 'Link';

  @override
  String newVersionAvailable(Object version) {
    return 'New version $version available';
  }

  @override
  String linkedProviderAccount(Object provider) {
    return 'Linked your $provider account. You can now sign in with $provider.';
  }

  @override
  String unlinkedProviderAccount(Object provider) {
    return 'Unlinked your $provider account';
  }

  @override
  String currentEmailValue(Object email) {
    return 'Current email: $email';
  }

  @override
  String linkProviderAccount(Object provider) {
    return 'Link $provider account';
  }

  @override
  String completeProviderLinkInBrowser(Object provider) {
    return 'Complete the $provider account authorization in the browser you opened';
  }

  @override
  String confirmUnlinkProvider(Object provider) {
    return 'Unlink your $provider account? You won\'t be able to sign in to this account with $provider afterwards.';
  }

  @override
  String lastUsedSuffix(Object time) {
    return ' | Last used $time';
  }

  @override
  String currentRecoveryEmailValue(Object email) {
    return 'Current recovery email: $email';
  }

  @override
  String serverAddressHint(Object url) {
    return 'Leave empty to use the official server ($url). Enter an HTTPS URL or domain.';
  }

  @override
  String get auto => 'Auto';

  @override
  String get audioTransfer2 => 'Audio & transfer';

  @override
  String durationHoursMinutes(Object hours, Object minutes) {
    return '$hours h $minutes min';
  }

  @override
  String durationHours(Object hours) {
    return '$hours h';
  }

  @override
  String durationMinutes(Object minutes) {
    return '$minutes min';
  }

  @override
  String durationSeconds(Object seconds) {
    return '$seconds s';
  }

  @override
  String nameChangeCooldownWait(Object wait) {
    return 'Try changing your display name again in $wait.';
  }

  @override
  String avatarChangeCooldownWait(Object wait) {
    return 'Try changing your avatar again in $wait.';
  }

  @override
  String emailChangeCooldownWait(Object wait) {
    return 'Email can be changed once every 24 hours. Try again in $wait.';
  }

  @override
  String recoveryEmailCooldownWait(Object wait) {
    return 'Recovery email can only be changed once every 24 hours. Try again in $wait.';
  }

  @override
  String passwordResetCooldownWait(Object wait) {
    return 'Password can be reset once every 24 hours. Try again in $wait.';
  }

  @override
  String networkError(Object error) {
    return 'Network error: $error';
  }

  @override
  String requestFailedWithStatus(Object status) {
    return 'Request failed ($status)';
  }

  @override
  String remotePowerFailedWithStatus(Object status) {
    return 'Remote power action failed ($status)';
  }

  @override
  String get dailySignUpLimitReached => 'Daily sign-up limit reached';

  @override
  String get displayNameChangeCooldown =>
      'Your display name was changed recently. Try again later.';

  @override
  String get avatarChangeCooldown =>
      'Your avatar was changed recently. Try again later.';

  @override
  String get emailCanBeChangedOnceEvery24HoursTryAgainLater =>
      'Email can be changed once every 24 hours. Try again later.';

  @override
  String get recoveryEmailCanBeChangedOnlyOnceEvery24Hours =>
      'Recovery email can be changed only once every 24 hours.';

  @override
  String get passwordCanBeResetOnceEvery24HoursTryAgainLater =>
      'Password can be reset once every 24 hours. Try again later.';

  @override
  String get enterAValidEmailAddress2 => 'Enter a valid email address';

  @override
  String get theEmailAddressesDonTMatch => 'The email addresses don\'t match';

  @override
  String get noRecoveryEmailSet => 'No recovery email set';

  @override
  String get thisEmailIsAlreadyInUse => 'This email is already in use';

  @override
  String get theRecoveryEmailCanTBeTheSameAsThePrimaryEmail =>
      'The recovery email can\'t be the same as the primary email';

  @override
  String get tooManyIncorrectEmailAttemptsTryAgainLater =>
      'Too many incorrect email attempts. Try again later.';

  @override
  String get thePasswordCanTMatchYourUsernameOrEmail =>
      'The password can\'t match your username or email';

  @override
  String get enterAValidDisplayName => 'Enter a valid display name';

  @override
  String get theAvatarImageIsInvalidOrTooLarge =>
      'The avatar image is invalid or too large';

  @override
  String get incorrectEmailOrPassword => 'Incorrect email or password';

  @override
  String get thisEmailIsAlreadyRegistered => 'This email is already registered';

  @override
  String get noAccountFoundForThisEmail => 'No account found for this email';

  @override
  String get theAccountIsLockedUnlockItFirst =>
      'The account is locked. Unlock it first.';

  @override
  String get theCodeExpiredRequestANewOne =>
      'The code expired. Request a new one.';

  @override
  String get incorrectCode => 'Incorrect code';

  @override
  String get tooManyIncorrectCodesRequestANewOne =>
      'Too many incorrect codes. Request a new one.';

  @override
  String get codesAreBeingRequestedTooOftenTryAgainLater =>
      'Codes are being requested too often. Try again later.';

  @override
  String get thisServerHasnTConfiguredEmailDeliveryYet =>
      'This server hasn\'t configured email delivery yet';

  @override
  String get mailRejected => 'The recipient’s mail server rejected the email. Check the address or use another verification method.';

  @override
  String get errorCodeReference => 'Error code reference';

  @override
  String get errorCodeReferenceOpen => 'View reference';

  @override
  String get errorCodeReferenceUnavailable => 'Could not load the local error code reference.';

  @override
  String get couldnTSendTheCodeEmailTryAgainLater =>
      'Couldn\'t send the code email. Try again later.';

  @override
  String get theMailServerTimedOutTryAgainLater =>
      'The mail server timed out. Try again later.';

  @override
  String get tooManyRequestsTryAgainLater =>
      'Too many requests. Try again later.';

  @override
  String get theServiceIsTemporarilyUnavailableTryAgainLater =>
      'The service is temporarily unavailable. Try again later.';

  @override
  String get bindAnEmailAndSetASignInPasswordBeforeDoingThis =>
      'Bind an email and set a sign-in password before doing this';

  @override
  String get thisAccountAlreadyHasASignInPassword =>
      'This account already has a sign-in password';

  @override
  String get thisAccountIsAlreadyLinkedToAnotherOsmiumAccount =>
      'This account is already linked to another Osmium account';

  @override
  String get thisAccountIsAlreadyLinkedToThatPlatform =>
      'This account is already linked to that platform';

  @override
  String get thisSignInMethodIsnTSupported =>
      'This sign-in method isn\'t supported';

  @override
  String get signInAuthorizationTimedOutPleaseTryAgain =>
      'Sign-in authorization timed out. Please try again.';

  @override
  String get thisSignInMethodIsnTAvailableYetTryAgainLaterOrS =>
      'This sign-in method isn\'t available yet. Try again later or sign in with email.';

  @override
  String get youVeReachedTheLoginKeyLimit10 =>
      'You\'ve reached the login key limit (10)';

  @override
  String get thisAppVersionIsNoLongerSupportedUpdateToTheLate =>
      'This app version is no longer supported. Update to the latest version.';

  @override
  String get deviceIdConflictPleaseTryAgain =>
      'Device ID conflict. Please try again.';

  @override
  String get yourSessionExpiredPleaseSignInAgain =>
      'Your session expired. Please sign in again.';

  @override
  String get verificationFailed => 'Verification failed';

  @override
  String get canTReachTheAccountServiceCheckYourNetworkAndTry =>
      'Can\'t reach the account service. Check your network and try again.';

  @override
  String get authorizationWasnTCompletedPleaseTryAgain =>
      'Authorization wasn\'t completed. Please try again.';

  @override
  String get notSignedIn => 'Not signed in';

  @override
  String get couldnTLoadLinkedPlatformAccounts =>
      'Couldn\'t load linked platform accounts';

  @override
  String get couldnTUnlinkPleaseTryAgain =>
      'Couldn\'t unlink. Please try again.';

  @override
  String get yourSignInCredentialsExpired => 'Your sign-in credentials expired';

  @override
  String get theQrCodeExpiredRefreshItOnThePcAndScanAgain =>
      'The QR code expired. Refresh it on the PC and scan again.';

  @override
  String get theSignInQrCodeDoesnTExistOrHasExpired =>
      'The sign-in QR code doesn\'t exist or has expired';

  @override
  String get qrCodeSignatureCheckFailed => 'QR code signature check failed';

  @override
  String get theQrCodeChangedPleaseScanAgain =>
      'The QR code changed. Please scan again.';

  @override
  String get checkTheSignInDetailsBeforeConfirming =>
      'Check the sign-in details before confirming';

  @override
  String get thisSignInRequestWasCancelled =>
      'This sign-in request was cancelled';

  @override
  String get theAccountIsLockedSoQrSignInCanTBeAuthorized =>
      'The account is locked, so QR sign-in can\'t be authorized';

  @override
  String get tooManyAttemptsTryAgainLater =>
      'Too many attempts. Try again later.';

  @override
  String get signInToYourOsmiumAccountFirst =>
      'Sign in to your Osmium account first';

  @override
  String get theVerificationAddressHasAnUnexpectedDomainReque =>
      'The verification address has an unexpected domain. Request denied.';

  @override
  String get couldnTLoadTheAccount => 'Couldn\'t load the account';

  @override
  String get couldnTUpdateTheProfile => 'Couldn\'t update the profile';

  @override
  String get couldnTFindTheAccount => 'Couldn\'t find the account';

  @override
  String get couldnTUpdateTheEmail => 'Couldn\'t update the email';

  @override
  String get couldnTUpdateTheRecoveryEmail =>
      'Couldn\'t update the recovery email';

  @override
  String get couldnTRemoveTheRecoveryEmail =>
      'Couldn\'t remove the recovery email';

  @override
  String get couldnTLoadTheDeviceList => 'Couldn\'t load the device list';

  @override
  String get couldnTLoadQuickLaunchApps => 'Couldn\'t load Quick Launch apps';

  @override
  String get remotePowerIsOffOnTheTargetPc =>
      'Remote power is off on the target PC';

  @override
  String get theTargetDeviceDoesnTSupportRemotePowerYetOrItsM =>
      'The target device doesn\'t support remote power yet, or its MAC address is unknown';

  @override
  String get tooManyPowerActionsWaitAFewSecondsAndTryAgain =>
      'Too many power actions. Wait a few seconds and try again.';

  @override
  String get theTargetPcIsOfflineSoItCanTBeShutDownOrRestarte =>
      'The target PC is offline, so it can\'t be shut down or restarted';

  @override
  String get remotePowerCanTBeAppliedToThisDevice =>
      'Remote power can\'t be applied to this device';

  @override
  String get theAccountIsLockedSoRemotePowerIsnTAvailable =>
      'The account is locked, so remote power isn\'t available';

  @override
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass2 =>
      'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after.';

  @override
  String get onlyDevicesSignedInToTheSameAccountCanControlThe =>
      'Only devices signed in to the same account can control the target PC';

  @override
  String get yourSessionIsInvalidOrYouCanTControlThisDevice =>
      'Your session is invalid or you can\'t control this device';

  @override
  String get signInToTheSameAccountBeforeUsingRemotePower =>
      'Sign in to the same account before using remote power';

  @override
  String get missingSignInCredentialsPleaseTryAgain =>
      'Missing sign-in credentials. Please try again.';

  @override
  String get onlySignedInAccountsInGoodStandingCanStartARemot =>
      'Only signed-in accounts in good standing can start a remote session; the host doesn\'t need to sign in';

  @override
  String get youVeReachedTheDailyRemoteSessionSecurityThresho =>
      'You\'ve reached the daily remote-session security threshold. Complete the human verification first.';

  @override
  String get thisAccountIsLockedUnlockItFirst =>
      'This account is locked. Unlock it first.';

  @override
  String get theHostAccountBlockedYouSoYouCanTStartARemoteSes =>
      'The host account blocked you, so you can\'t start a remote session';

  @override
  String get theTargetDeviceIsOffline => 'The target device is offline';

  @override
  String get remoteControlIsDisabledOnTheTargetDevice =>
      'Remote control is disabled on the target device';

  @override
  String get incompatibleRemoteVersions =>
      'The two devices use incompatible Osmium versions. Update Osmium on both devices and try again.';

  @override
  String get youCanTConnectToThisDeviceItself =>
      'You can\'t connect to this device itself';

  @override
  String get encryptionSettingsDonTMatchTheHostAndTheControll =>
      'Encryption settings don\'t match: the host and the controller must both enable or disable it';

  @override
  String get incorrectAccessCodeTheHostDeclinedTheConnection =>
      'Incorrect access code; the host declined the connection';

  @override
  String get anotherDeviceIsAlreadyControllingTheTarget =>
      'Another device is already controlling the target';

  @override
  String get theOtherSideDeclinedThisConnection =>
      'The other side declined this connection';

  @override
  String get thePcDoesnTHaveTheVirtualExtendedDisplayDriverYe =>
      'The PC doesn\'t have the virtual extended display driver yet. Install it and try again.';

  @override
  String get thePcCouldnTCreateTheVirtualExtendedDisplayPleas =>
      'The PC couldn\'t create the virtual extended display. Please try again.';

  @override
  String get wirelessExtendedDisplayOnlyWorksBetweenDevicesOn =>
      'Wireless extended display only works between devices on the same account';

  @override
  String get theTargetDeviceDoesnTSupportWirelessExtendedDisp =>
      'The target device doesn\'t support wireless extended display (Windows PCs only)';

  @override
  String get thePcCouldnTStartExtendedScreenStreaming =>
      'The PC couldn\'t start extended-screen streaming';

  @override
  String get theHostDeclinedTheConnection => 'The host declined the connection';

  @override
  String get failedToLoadTheNativeEngineLibraryOnlyAndroidDev =>
      'Failed to load the native engine library; only Android devices are supported';

  @override
  String get notConnectedToSignalingCheckYourNetworkAndTryAga =>
      'Not connected to signaling. Check your network and try again.';

  @override
  String get contactingTheHost => 'Contacting the host';

  @override
  String get keyGenerationFailed => 'Key generation failed';

  @override
  String get signalingDisconnectedPleaseTryAgain =>
      'Signaling disconnected. Please try again.';

  @override
  String get connectionTimedOutMakeSureTheTargetDeviceIsOnlin =>
      'Connection timed out. Make sure the target device is online.';

  @override
  String get encryptionMismatchTheHostAndControllerMustBothEn =>
      'Encryption mismatch: the host and controller must both enable or disable encryption';

  @override
  String get verifyingTheSecurityKey => 'Verifying the security key';

  @override
  String get invalidAccessCode => 'Invalid access code';

  @override
  String get keyNegotiationFailed => 'Key negotiation failed';

  @override
  String get probingForADirectConnection => 'Probing for a direct connection';

  @override
  String get failedToInitializeTheTransport =>
      'Failed to initialize the transport';

  @override
  String get establishingADirectConnection =>
      'Establishing a direct connection';

  @override
  String get connectingToTheCloudRelay => 'Connecting to the cloud relay';

  @override
  String get cloudRelayConnectionFailed => 'Cloud relay connection failed';

  @override
  String get bothDirectAndRelayConnectionsFailed =>
      'Both direct and relay connections failed';

  @override
  String get startingHardwareLowLatencyDecoding =>
      'Starting hardware low-latency decoding';

  @override
  String get streamAuthenticationFailed => 'Stream authentication failed';

  @override
  String get failedToInitializeTheVideoCanvas =>
      'Failed to initialize the video canvas';

  @override
  String get failedToStartTheDecoder => 'Failed to start the decoder';

  @override
  String get wirelessExtendedDisplayConnected =>
      'Wireless extended display connected';

  @override
  String get connected => 'Connected';

  @override
  String get refreshingSignInState => 'Refreshing sign-in state';

  @override
  String get securityCheckCancelled => 'Security check cancelled';

  @override
  String get theHostCouldnTToggleMutePleaseTryAgain =>
      'The host couldn\'t toggle mute. Please try again.';

  @override
  String get theHostCouldnTAttachTheVirtualAudioDevicePleaseT =>
      'The host couldn\'t attach the virtual audio device. Please try again.';

  @override
  String get theHostSVirtualAudioDriverIsnTReadySoItCanTBeEna =>
      'The host\'s virtual audio driver isn\'t ready, so it can\'t be enabled';

  @override
  String get theHostEndedTheSession => 'The host ended the session';

  @override
  String get theHostCouldnTStartScreenCapture =>
      'The host couldn\'t start screen capture';

  @override
  String get hardwareEncodingIsnTAvailableOnTheHostSwitchToAu =>
      'Hardware encoding isn\'t available on the host. Switch to auto or check the GPU driver.';

  @override
  String get theHostDoesnTSupportThisEncodingConfiguration =>
      'The host doesn\'t support this encoding configuration';

  @override
  String get theHostSVideoEncoderFailedToStart =>
      'The host\'s video encoder failed to start';

  @override
  String get grantMicrophoneAccess => 'Grant microphone access';

  @override
  String get canTStartTheMicrophone => 'Can\'t start the microphone';

  @override
  String get connectAnExternalMouseThatSupportsCapture =>
      'Connect an external mouse that supports capture';

  @override
  String get clipboardIsEmpty => 'Clipboard is empty';

  @override
  String get theRemoteSessionEnded => 'The remote session ended.';

  @override
  String get thatFolderDoesnTExistOnTheTargetPcCheckThePath =>
      'That folder doesn\'t exist on the target PC. Check the path.';

  @override
  String get noRunnableExecutableFoundInTheTargetFolder =>
      'No runnable executable found in the target folder';

  @override
  String get theAppExitedBeforeAWindowAppeared =>
      'The app exited before a window appeared';

  @override
  String get timedOutWaitingForTheAppWindowCheckTheTargetPc =>
      'Timed out waiting for the app window. Check the target PC.';

  @override
  String get theTargetPcIsInAnotherRemoteSessionTryAgainLater =>
      'The target PC is in another remote session. Try again later.';

  @override
  String get noPermissionToAccessThatFolderOnTheTargetPc =>
      'No permission to access that folder on the target PC';

  @override
  String get theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau =>
      'The target PC is offline, so the app can\'t be verified and launched';

  @override
  String get theTargetDeviceIsnTOnTheSignedInAccount =>
      'The target device isn\'t on the signed-in account';

  @override
  String get quickLaunchIsDisabledOnTheTargetPc =>
      'Quick Launch is disabled on the target PC';

  @override
  String get remoteControlIsnTAllowedOnTheTargetPc =>
      'Remote control isn\'t allowed on the target PC';

  @override
  String get youCanTStartARemoteSessionOnThisDevice =>
      'You can\'t start a remote session on this device';

  @override
  String get signInToTheSameAccountBeforeUsingQuickLaunch =>
      'Sign in to the same account before using Quick Launch';

  @override
  String get launchFailedCheckYourNetworkAndTheTargetPcThenTr =>
      'Launch failed. Check your network and the target PC, then try again.';

  @override
  String get notConnectedToSignalingYetTryAgainShortly =>
      'Not connected to signaling yet. Try again shortly.';

  @override
  String get checksPassedLaunchingTheAppAndWaitingForItsWindo =>
      'Checks passed. Launching the app and waiting for its window…';

  @override
  String get signalingIsnTAvailableTryAgainShortly =>
      'Signaling isn\'t available. Try again shortly.';

  @override
  String get theAppWindowIsReadyStartingRemoteControl =>
      'The app window is ready. Starting remote control…';

  @override
  String get remotePowerWorksOnlyOnComputersOnTheSameAccount =>
      'Remote power works only on computers on the same account';

  @override
  String get remotePowerActionFailed => 'Remote power action failed';

  @override
  String tooManyAttemptsWait(Object seconds) {
    return 'Too many attempts. Try again in $seconds seconds.';
  }

  @override
  String directRetry(Object attempt, Object max) {
    return 'Retrying the direct connection ($attempt/$max)…';
  }

  @override
  String relayQueue(Object position, Object total) {
    return 'The relay is busy. You are #$position in a queue of $total.';
  }

  @override
  String connectionError(Object error) {
    return 'Connection error: $error';
  }

  @override
  String savedFilesToOsmiumFolder(Object count) {
    return 'Saved $count files to OsmiumReceived in Files';
  }

  @override
  String receivedFiles(Object count) {
    return 'Received $count files';
  }

  @override
  String codecHardwareUnavailable(Object codec) {
    return 'The host can\'t start $codec hardware encoding. Switch codec or use auto.';
  }

  @override
  String codecModeUnsupported(Object codec) {
    return 'The host doesn\'t support $codec mode';
  }

  @override
  String codecInitFailed(Object codec) {
    return 'The host\'s $codec encoder failed to start';
  }

  @override
  String switchingDisplay(Object index) {
    return 'Switching to display $index';
  }

  @override
  String connectionDeclinedWithCode(Object code) {
    return 'Connection declined - $code';
  }

  @override
  String deviceAlreadyOnline(Object name) {
    return '$name is already online; no wake needed.';
  }

  @override
  String wakeRelayed(Object count, Object name) {
    return 'Sent a wake signal to $name (over the local network and with help from $count online device(s)). Please wait 15-60 seconds.';
  }

  @override
  String wakeLocal(Object name) {
    return 'Sent a wake signal to $name over the local network. If it isn\'t on the same Wi-Fi/LAN, an online PC on that network must help wake it.';
  }

  @override
  String restartSent(Object name, Object seconds) {
    return 'Sent a restart command to $name; the target PC will restart in about $seconds seconds.';
  }

  @override
  String shutdownSent(Object name, Object seconds) {
    return 'Sent a shutdown command to $name; the target PC will shut down in about $seconds seconds.';
  }

  @override
  String get enterAValidAddressAndPort => 'Enter a valid address and port.';

  @override
  String get thisRuleIsAlreadyInUse => 'This rule is already in use.';

  @override
  String get theRemoteSideDoesnTSupportPortMappingOrTheTransp =>
      'The remote side doesn\'t support port mapping, or the transport channel is unavailable.';

  @override
  String get theHostRejectedThisMapping => 'The host rejected this mapping.';

  @override
  String get theHostCanTEnableThisMappingRightNow =>
      'The host can\'t enable this mapping right now.';

  @override
  String get theLocalPortIsInUseOrCanTBeBound =>
      'The local port is in use or can\'t be bound.';

  @override
  String get timedOutWaitingForTheHostToConfirm =>
      'Timed out waiting for the host to confirm.';

  @override
  String get chat => 'Chat';

  @override
  String get radial => 'Radial';

  @override
  String get mic => 'Mic';

  @override
  String get menu => 'Menu';

  @override
  String get thirdPerson => 'Third person';

  @override
  String get crouch => 'Crouch';

  @override
  String get prone => 'Prone';

  @override
  String get jump => 'Jump';

  @override
  String get engineIsnTReady => 'Engine isn\'t ready';

  @override
  String get theHostRefusedTheTransfer => 'The host refused the transfer';

  @override
  String get transferTimedOut => 'Transfer timed out';

  @override
  String fileTooLarge(int maxMb) {
    return 'File is too large (max $maxMb MB)';
  }

  @override
  String get couldnTReadSelectedFile => 'Couldn\'t read the selected file';

  @override
  String get hostDisabledFileTransfer =>
      'File transfer is disabled on the host';

  @override
  String get receiverFailedToSaveFile => 'The host couldn\'t save the file';

  @override
  String get grantStorageAccess => 'Please grant file access permission';

  @override
  String get sessionEnded => 'Session ended';

  @override
  String portMappingSummary(
    int localPort,
    String targetAddress,
    int targetPort,
  ) {
    return 'Local :$localPort → $targetAddress:$targetPort';
  }

  @override
  String touchLayoutLimit(int limit) {
    return 'You can save up to $limit layouts.';
  }

  @override
  String get touchLayoutTooLarge => 'Each layout must fit within 16 KB.';

  @override
  String get touchLayoutButtonLimit =>
      'Each layout can have up to 100 controls.';

  @override
  String get touchLayoutsOffline =>
      'Cloud layouts are unavailable. Saved layouts on this device can still be used.';

  @override
  String get touchLayoutsConflict =>
      'Layouts were refreshed. Apply your changes again.';

  @override
  String get touchLayoutsSaveFailed => 'Couldn’t save the layout. Try again.';

  @override
  String get touchLayoutsSync => 'Refresh cloud layouts';

  @override
  String get touchLayoutsOnDevice => 'Import layouts from this device';

  @override
  String get touchLayoutsMy => 'My layouts';

  @override
  String get touchLayoutsBuiltIn => 'Built-in layouts';

  @override
  String get touchLayoutsSearch => 'Search layouts';

  @override
  String touchLayoutsCount(int count, int limit) {
    return '$count / $limit layouts';
  }

  @override
  String get touchLayoutsNone => 'No matching layouts';

  @override
  String get touchLayoutToggle => 'Tap to toggle';

  @override
  String get touchLayoutAimDrag => 'Aim while holding';

  @override
  String get touchButtonName => 'Button name';

  @override
  String get touchButtonReset => 'Reset';

  @override
  String get touchRenamePreset => 'Rename layout';

  @override
  String get touchButtonTextRejected =>
      'Button text failed review. Edit the text and try again.';

  @override
  String get touchLayoutConfirmDelete => 'Delete this layout?';

  @override
  String get touchLayoutSaved => 'Layout saved.';

  @override
  String get touchLayoutDeleted => 'Layout deleted.';

  @override
  String get touchEditorBlank => 'New blank layout';

  @override
  String get touchEditorCopyAndEdit => 'Make a copy and edit';

  @override
  String get touchEditorDiscard => 'Discard unsaved edits?';

  @override
  String get touchEditorDiscardAction => 'Discard';

  @override
  String touchEditorNameLength(int max) {
    return 'Enter a name with 1 to $max characters.';
  }

  @override
  String get touchToolbarMove => 'Drag toolbar';

  @override
  String get touchToolbarExpand => 'Expand toolbar';

  @override
  String get touchToolbarCollapse => 'Collapse toolbar';

  @override
  String get layoutExchangeTitle => 'Key layouts';

  @override
  String get layoutExchangeDetails => 'Template details';

  @override
  String get layoutExchangePublisher => 'Publisher';

  @override
  String get layoutExchangeComponents => 'Template components';

  @override
  String get layoutExchangeLike => 'Like';

  @override
  String get layoutExchangeUnlike => 'Unlike';

  @override
  String get layoutExchangeFavorite => 'Favorite';

  @override
  String get layoutExchangeUnfavorite => 'Remove favorite';

  @override
  String get layoutExchangeFavoritesOnly => 'Favorites only';

  @override
  String get layoutExchangeUpdate => 'Update template';

  @override
  String get layoutExchangeUpdated => 'Template updated.';

  @override
  String get layoutExchangeUpdateRejected =>
      'The update did not pass moderation. The previous version was kept.';

  @override
  String get layoutExchangeTemplateEmpty =>
      'Add at least one button to the template.';

  @override
  String get layoutExchangeInbox => 'Inbox';

  @override
  String get layoutExchangeMarket => 'Marketplace';

  @override
  String get layoutExchangeMine => 'Submissions';

  @override
  String get layoutExchangeShare => 'Share layout';

  @override
  String get layoutExchangePublish => 'Publish to marketplace';

  @override
  String get layoutExchangeRecipient => 'Recipient’s account email';

  @override
  String get layoutExchangeDescription => 'Description';

  @override
  String get layoutExchangeDescriptionLimit => 'Enter up to 300 characters.';

  @override
  String get layoutExchangeEmailInvalid => 'Enter a valid email address.';

  @override
  String get layoutExchangeIcon => 'Choose an icon';

  @override
  String get layoutExchangeIconInvalid =>
      'Select a JPG or PNG image under 8 MB.';

  @override
  String get layoutExchangeRemoveIcon => 'Remove icon';

  @override
  String get layoutExchangeAccept => 'Accept layout';

  @override
  String get layoutExchangeAcceptPrompt =>
      'Accept this layout and add it to your account?';

  @override
  String get layoutExchangeAdd => 'Add to my layouts';

  @override
  String get layoutExchangeImported => 'Added to your layouts.';

  @override
  String get layoutExchangePublished => 'Published';

  @override
  String get layoutExchangeRejected => 'Rejected in review';

  @override
  String get layoutExchangeDelete => 'Delete listing';

  @override
  String get layoutExchangeDeleteConfirm => 'Delete this public submission?';

  @override
  String get layoutExchangeDeleted => 'Listing deleted.';

  @override
  String get layoutExchangeShareSubmitted =>
      'Request submitted. Recipients can check the workshop inbox without waiting for email.';

  @override
  String get layoutExchangeShareLimit =>
      'Daily sharing limit reached. Try again tomorrow.';

  @override
  String get layoutExchangeMarketLimit =>
      'You have reached the daily limit of five marketplace submissions.';

  @override
  String get layoutExchangeMore => 'Next page';

  @override
  String get layoutExchangePrevious => 'Previous page';

  @override
  String get layoutExchangeGame => 'Official game name';

  @override
  String get layoutExchangeGameRequired =>
      'Enter the official name of the game.';

  @override
  String get layoutExchangeGameFilter => 'Filter by game';

  @override
  String get layoutExchangeAllGames => 'All games';

  @override
  String get layoutExchangeSearch => 'Search by name or ID';

  @override
  String layoutExchangeIdentifier(String id) {
    return 'ID: $id';
  }

  @override
  String layoutExchangeEngagement(int uses, int shares) {
    return '$uses users - $shares accepted shares';
  }

  @override
  String get extendedDisplayResolution => 'Extended display resolution';

  @override
  String get extendedDisplayCustomResolution => 'Custom resolution';

  @override
  String extendedDisplayConfigureInvite(String device) {
    return '$device wants to use this phone as a Windows extended display.';
  }

  @override
  String extendedDisplayNativeResolution(int width, int height) {
    return 'Phone resolution $width×$height';
  }

  @override
  String get extendedDisplayInvalidResolution =>
      'Enter even pixel values. Width 320–8192, height 320–4320.';

  @override
  String get extendedDisplayWidth => 'Width (px)';

  @override
  String get extendedDisplayHeight => 'Height (px)';

  @override
  String get extendedDisplayApplyAndReconnect => 'Apply and reconnect';

  @override
  String get extendedDisplayChange => 'Change';

  @override
  String get layoutWorkshopCloudQuota => 'Cloud quota';

  @override
  String layoutWorkshopCloudUsage(int used, int limit, int remaining) {
    return '$used/$limit used - $remaining remaining';
  }

  @override
  String get layoutWorkshopQuotaSignIn => 'Sign in to see your cloud quota';

  @override
  String get layoutWorkshopQuotaLoading => 'Checking cloud quota…';

  @override
  String get layoutWorkshopQuotaUnavailable => 'Cloud quota unavailable';

  @override
  String get layoutWorkshopBuiltIn => 'Built-in layout';

  @override
  String get layoutWorkshopOnCloud => 'Saved to cloud';

  @override
  String get layoutWorkshopLocalOnly => 'Local only';

  @override
  String get layoutWorkshopCloudStatusUnknown => 'Cloud status unconfirmed';

  @override
  String get layoutWorkshopUploadToCloud => 'Upload to cloud';

  @override
  String get layoutWorkshopRemoveFromCloud => 'Remove from cloud';

  @override
  String get layoutWorkshopRemoveFromCloudHint =>
      'This device will keep a copy you can use locally.';

  @override
  String get layoutWorkshopRemovedFromCloud =>
      'Removed from cloud. A local copy is saved.';

  @override
  String get clipboardInlineLimit => 'Clipboard sync limit';

  @override
  String get clipboardInlineLimitDetails =>
      'Contents larger than this limit show a size error.';

  @override
  String clipboardSettingRange(int maximum) {
    return 'Enter a whole number from 1 to $maximum.';
  }

  @override
  String get clipboardSyncing => 'Syncing clipboard…';

  @override
  String get clipboardSynced => 'Clipboard synced';

  @override
  String get clipboardTooLargeToPaste =>
      'Clipboard content is too large to paste';

  @override
  String get clipboardTransferFailed => 'Clipboard not synced';

  @override
  String get clipboardHostDenied =>
      'Clipboard sync is disabled on the remote device';

  @override
  String get clipboardTransferDisabled => 'Clipboard sync disabled';

  @override
  String get themeColor => 'Theme color';

  @override
  String get themeColorCustom => 'Custom color';

  @override
  String get themeColorReset => 'Reset';

  @override
  String get themeColorHexHint => 'Hex color (e.g. #64748B)';

  @override
  String get themeColorInvalidHex =>
      'Enter a 6-digit hex color such as #64748B.';

  @override
  String get themeColorPreview => 'Preview';

  @override
  String get themeColorTiffanyCream => 'Tiffany Blue and Cream';

  @override
  String get themeColorMint => 'Mint';

  @override
  String get themeColorSkyBlue => 'Sky Blue';

  @override
  String get themeColorIndigo => 'Indigo';

  @override
  String get themeColorViolet => 'Violet';

  @override
  String get themeColorSakura => 'Sakura';

  @override
  String get themeColorCoral => 'Coral';

  @override
  String get themeColorAmber => 'Amber';

  @override
  String get themeColorEmerald => 'Emerald';

  @override
  String get themeColorSlate => 'Slate';

  @override
  String get cropAvatarTitle => 'Crop avatar';

  @override
  String get cropAvatarHint => 'Drag or pinch to adjust the avatar area';

  @override
  String get cropAvatarRotate => 'Rotate';

  @override
  String get cropAvatarReset => 'Reset';

  @override
  String get cropAvatarCancel => 'Cancel';

  @override
  String get cropAvatarConfirm => 'Confirm & upload';

  @override
  String get editDeviceAnnotations => 'Note and color tag';

  @override
  String get deviceNote => 'Device note';

  @override
  String get deviceTagColor => 'Tag color';

  @override
  String get deviceAnnotationsSaveFailed => 'Could not save. Try again later.';

  @override
  String get deviceTagNone => 'Default color';

  @override
  String get deviceTagBlue => 'Blue';

  @override
  String get deviceTagGreen => 'Green';

  @override
  String get deviceTagOrange => 'Orange';

  @override
  String get deviceTagRed => 'Red';

  @override
  String get deviceTagPurple => 'Purple';

  @override
  String deviceNoteLimit(int limit) {
    return 'The note can contain up to $limit characters';
  }

  @override
  String get messageCenter => 'Message center';

  @override
  String get messageCenterUnread => 'Message center, new messages';

  @override
  String get messageCenterEmpty => 'No messages';

  @override
  String get messageCenterLoadFailed => 'Could not load messages. Try again.';

  @override
  String get messageCenterMore => 'Load more';

  @override
  String get avatarReviewPending => 'In review';

  @override
  String get avatarReviewApproved => 'Avatar approved and updated.';

  @override
  String get avatarReviewRejected =>
      'Avatar not approved. See the message center.';

  @override
  String get avatarReviewUnavailable =>
      'Avatar review is unavailable. Upload again later.';

  @override
  String get avatarReviewRejectedTitle => 'Avatar not approved';

  @override
  String get layoutIconPending =>
      'Icon under review. The preset will publish automatically if approved.';

  @override
  String get layoutIconUnavailable =>
      'Icon review is unavailable. Please submit again later.';

  @override
  String get layoutIconUpdateRejected =>
      'New icon not approved. Your previous preset is unchanged.';

  @override
  String get layoutIconRejectedTitle => 'Key mapping icon not approved';

  @override
  String get layoutIconRejectedBody =>
      'Your key mapping icon was not approved. The change is not public. Choose a different icon that meets the community guidelines and resubmit your preset.';

  @override
  String get avatarReviewRejectedBody =>
      'Your previous avatar is unchanged. Choose a clear, still image that meets the community guidelines and upload it in your account settings.';

  @override
  String get layoutShareMessageTitle => 'New key layout shared with you';

  @override
  String layoutShareMessageBody(String name) {
    return 'This user shared the key layout “$name” with you.';
  }

  @override
  String get layoutShareGuide =>
      'Go to Me - Key Layouts - Inbox. Open the layout, review its controls and tap Accept layout within 30 days of sharing.';

  @override
  String get layoutShareAccepted =>
      'You accepted this layout. You can find it in My layouts.';

  @override
  String get layoutShareSender => 'Sender';

  @override
  String get layoutShareMissingEmail => 'No email linked';

  @override
  String get layoutShareDisclosure =>
      'Use the address linked to the recipient account. They can see your username, avatar and email.';

  @override
  String get messageCenterDelete => 'Delete message';

  @override
  String get messageCenterDeleteTitle => 'Permanently delete this message?';

  @override
  String get messageCenterDeleteBody =>
      'This will remove the message from your cloud inbox and all signed-in devices. This cannot be undone.';

  @override
  String get messageCenterDeleteFailed =>
      'Could not delete the message. Refresh and try again.';

  @override
  String get messageCenterDeleteSignIn => 'Sign in to delete messages.';

  @override
  String get messageCenterMarkAllRead => 'Mark all as read';

  @override
  String get appBackground => 'Background image';

  @override
  String get appBackgroundHint =>
      'Osmium saves a local copy. Removing it keeps the original.';

  @override
  String get appBackgroundFile => 'Choose a local image';

  @override
  String get appBackgroundUrl => 'Use an image URL';

  @override
  String get appBackgroundUrlHint =>
      'Enter a direct image URL. HTTPS is recommended.';

  @override
  String get appBackgroundImportError =>
      'Could not load the background. Check the file or link and use an image up to 64 MB.';

  @override
  String get appBackgroundRemoveError =>
      'Could not delete the background copy. Please try again.';

  @override
  String get appBackgroundAccent => 'Match the background color';

  @override
  String get appBackgroundAccentHint =>
      'Update the accent color when the background changes.';

  @override
  String get appBackgroundNeutral =>
      'No distinct color found. Your previous accent is still in use.';

  @override
  String get signInToSyncDevices =>
      'Sign in to sync your devices and connect with one tap.';

  @override
  String get lanDevices => 'LAN devices';

  @override
  String get lanTab => 'LAN';

  @override
  String get lanScanSettings => 'Scan & settings';

  @override
  String get lanLayout => 'Show devices in';

  @override
  String get lanTabLayout => 'LAN tab';

  @override
  String get lanHomeLayout => 'Home shortcut';

  @override
  String get lanEmpty => 'No paired computers';

  @override
  String get offlineDevices => 'Offline';

  @override
  String get lanPairedTab => 'Paired. Connect from the LAN tab.';

  @override
  String get scanQrCode => 'Scan QR code';

  @override
  String get scanFromAlbum => 'Choose from photos';

  @override
  String get noQrCodeInImage => 'No QR code found in this image';

  @override
  String get invalidQrCode => 'Invalid or unsupported QR code';

  @override
  String get lanScanPair => 'Scan to pair';

  @override
  String get lanScanHint => 'Scan the pairing code on a trusted computer';

  @override
  String get lanAlreadyPaired => 'Already paired. Ready to connect.';

  @override
  String get lanPairSuccess => 'Pairing successful';

  @override
  String get lanEntryHint => 'Pair on this network without signing in';

  @override
  String get lanIntro =>
      'Enable LAN control on the computer. This phone can only start connections.';

  @override
  String get lanSearch => 'Refresh';

  @override
  String get lanScanning => 'Looking for computers…';

  @override
  String get lanNearby => 'Nearby computers';

  @override
  String get lanSaved => 'Paired';

  @override
  String get lanOffline => 'Offline or LAN control disabled';

  @override
  String get lanNoPeers =>
      'No computers found. Join the same network or add one manually.';

  @override
  String get lanManual => 'Add manually';

  @override
  String get lanAddress => 'Local IPv4 address';

  @override
  String get lanPort => 'Port';

  @override
  String get lanProbe => 'Find';

  @override
  String get lanPair => 'Pair';

  @override
  String get lanVerify => 'Waiting for confirmation';

  @override
  String get lanVerifyHint =>
      'Approve on the computer only if the codes match.';

  @override
  String get lanReject => 'Cancel pairing';

  @override
  String get lanForget => 'Forget';

  @override
  String get lanForgetHint =>
      'You will need to pair again. To revoke access, also forget this phone on the computer.';

  @override
  String get lanControl => 'Connect';

  @override
  String get lanUnavailable =>
      'No response. Check your network, permissions and LAN settings.';

  @override
  String get lanInvalidAddress =>
      'Enter a local IPv4 address and a port from 1024 to 65535.';

  @override
  String get lanIdentityMismatch =>
      'The device certificate does not match. Verify the computer before pairing again.';

  @override
  String get lanPairClosed =>
      'Allow new pairings on the computer or update its app.';

  @override
  String get lanDenied => 'Pairing declined or canceled.';

  @override
  String get lanRevoked =>
      'Access was revoked. Forget the old pairing and pair again.';

  @override
  String get lanBusy => 'Device busy. Try again later.';

  @override
  String get lanPairingRateLimited =>
      'Too many pairing attempts. Try again later.';

  @override
  String get lanInvalidPairingCode => 'Code expired. Scan again.';

  @override
  String get lanFull => 'Pairing list full. Remove an old device first.';

  @override
  String get lanStorage =>
      'Unable to read or save pairing information on this device.';

  @override
  String get lanMedia =>
      'Could not establish an encrypted media connection on the LAN.';

  @override
  String get lanTimeout => 'The LAN connection timed out. Try again.';

  @override
  String get vpnConnectionWarning =>
      'A VPN is active and may affect the speed and stability of P2P and relay connections. Consider turning it off temporarily during remote sessions.';
}
