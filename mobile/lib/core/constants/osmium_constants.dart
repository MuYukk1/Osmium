import 'package:flutter/services.dart';
import 'package:osmium_network/client_version.dart';

class OsmiumConstants {
  OsmiumConstants._();

  static const String defaultSignalingUrl = 'https://api.osmium.org.cn';
  static const String defaultApiBaseUrl = 'https://api.osmium.org.cn';
  static const String protocolVersion = clientVersion;
  static const String minimumSupportedVersion = minimumClientVersion;
  static const String userAgent = 'Osmium-Mobile/$protocolVersion';

  static bool isVersionSupported(String? raw) => supportsClientVersion(raw);

  /// Frame-rate choices supported by the Windows host.
  static const int minStreamFps = 10;
  static const int maxStreamWidth = 8192;
  static const int maxStreamHeight = 4320;
  static const int maxStreamFps = 460;
  static const List<int> fpsPresets = [30, 60, 90, 120, 144, 165, 180, 240, 360, maxStreamFps];
}

/// Mirrors Windows `Osmium.Core.Models.OsmiumErrorCode`.
class OsmiumErrorCode {
  OsmiumErrorCode._();

  static const int ok = 0;
  static const int captchaRequired = 100;
  static const int accountCaptchaRequired = captchaRequired;
  static const int challengePending = 101;
  static const int twoFaRequired = 102;
  static const int invalidInput = 1001;
  static const int payloadTooLarge = 1003;
  static const int invalidEmail = 1004;
  static const int invalidPassword = 1005;
  static const int invalidOtpFormat = 1006;
  static const int invalidUsername = 1007;
  static const int invalidAvatar = 1008;
  static const int invalidDeviceId = 1009;
  static const int oauthProviderInvalid = 1014;
  static const int passwordMatchesAccount = 1015;
  static const int forbidden = 2001;
  static const int invalidCredentials = 2002;
  static const int emailAlreadyRegistered = 2003;
  static const int accountNotFound = 2004;
  static const int accountLocked = 2005;
  static const int emailMismatch = 2008;
  static const int accountAuthRequired = 2010;
  static const int blacklistedByHost = 2011;
  static const int accountProfileIncomplete = 2012;
  static const int accountEmailRequired = 2013;
  static const int passwordAlreadySet = 2014;
  static const int oauthAlreadyBound = 2015;
  static const int oauthProviderAlreadyBound = 2016;
  static const int twoFaAlreadyEnabled = 2017;
  static const int twoFaNotEnabled = 2018;
  static const int loginKeyInvalid = 2019;
  static const int recoveryEmailNotSet = 2020;
  static const int recoveryEmailAlreadyUsed = 2021;
  static const int recoveryEmailSameAsPrimary = 2022;
  static const int otpExpired = 3007;
  static const int otpInvalid = 3008;
  static const int otpTooManyAttempts = 3009;
  static const int otpCooldown = 3010;
  static const int qrExpired = 3011;
  static const int qrNotFound = 3012;
  static const int qrInvalidSignature = 3013;
  static const int qrStateInvalid = 3014;
  static const int qrConfirmCooldown = 3015;
  static const int qrCancelled = 3016;
  static const int oauthExpired = 3017;
  static const int oauthFailed = 3018;
  static const int twoFaInvalid = 3019;
  static const int twoFaExpired = 3020;
  static const int recoverySessionExpired = 3021;
  static const int emailConfirmTooManyAttempts = 3022;
  static const int rateLimited = 4001;
  static const int concurrentOperation = 4003;
  static const int serviceQuotaExceeded = 4004;
  static const int connectCooldown = 4005;
  static const int deviceOffline = 4006;
  static const int remoteDisabled = 4007;
  static const int selfConnect = 4008;
  static const int powerDisabled = 4011;
  static const int powerUnsupported = 4012;
  static const int powerCooldown = 4013;
  static const int usernameChangeCooldown = 4014;
  static const int avatarChangeCooldown = 4015;
  static const int emailChangeCooldown = 4016;
  static const int passwordResetCooldown = 4017;
  static const int quickLaunchDisabled = 4018;
  static const int quickLaunchNotFound = 4019;
  static const int quickLaunchLimitExceeded = 4020;
  static const int quickLaunchUnsupported = 4021;
  static const int loginKeyLimitExceeded = 4022;
  static const int versionUnsupported = 4023;
  static const int deviceIdConflict = 4024;
  static const int recoveryEmailChangeCooldown = 4025;
  static const int registrationDailyLimit = 4026;
  static const int touchLayoutLimitExceeded = 4027;
  static const int layoutShareDailyLimit = 4029;
  static const int layoutMarketDailyLimit = 4030;
  static const int layoutButtonTextRejected = 4031;
  static const int smtpNotConfigured = 5004;
  static const int smtpSendFailed = 5005;
  static const int smtpTimeout = 5006;
  static const int oauthNotConfigured = 5007;
  static const int smtpRecipientRejected = 5008;
}

class WinKeySpec {
  const WinKeySpec({
    required this.vk,
    required this.scan,
    this.isExtended = false,
  });

  final int vk;
  final int scan;
  final bool isExtended;
}

/// Standard Windows Virtual-Key + Hardware ScanCode table matching Osmium Host injector.
class WinKeys {
  WinKeys._();

  static const esc = WinKeySpec(vk: 0x1B, scan: 0x01);
  static const tab = WinKeySpec(vk: 0x09, scan: 0x0F);
  static const capsLock = WinKeySpec(vk: 0x14, scan: 0x3A);
  static const shift = WinKeySpec(vk: 0x10, scan: 0x2A);
  static const lShift = WinKeySpec(vk: 0xA0, scan: 0x2A);
  static const rShift = WinKeySpec(vk: 0xA1, scan: 0x36);
  static const ctrl = WinKeySpec(vk: 0x11, scan: 0x1D);
  static const lCtrl = WinKeySpec(vk: 0xA2, scan: 0x1D);
  static const rCtrl = WinKeySpec(vk: 0xA3, scan: 0x1D, isExtended: true);
  static const alt = WinKeySpec(vk: 0x12, scan: 0x38);
  static const lAlt = WinKeySpec(vk: 0xA4, scan: 0x38);
  static const rAlt = WinKeySpec(vk: 0xA5, scan: 0x38, isExtended: true);
  static const lWin = WinKeySpec(vk: 0x5B, scan: 0x5B, isExtended: true);
  static const space = WinKeySpec(vk: 0x20, scan: 0x39);
  static const enter = WinKeySpec(vk: 0x0D, scan: 0x1C);
  static const backspace = WinKeySpec(vk: 0x08, scan: 0x0E);
  static const delete = WinKeySpec(vk: 0x2E, scan: 0x53, isExtended: true);
  static const insert = WinKeySpec(vk: 0x2D, scan: 0x52, isExtended: true);
  static const home = WinKeySpec(vk: 0x24, scan: 0x47, isExtended: true);
  static const end = WinKeySpec(vk: 0x23, scan: 0x4F, isExtended: true);
  static const pageUp = WinKeySpec(vk: 0x21, scan: 0x49, isExtended: true);
  static const pageDown = WinKeySpec(vk: 0x22, scan: 0x51, isExtended: true);
  static const printScreen = WinKeySpec(vk: 0x2C, scan: 0x37, isExtended: true);

  static const arrowUp = WinKeySpec(vk: 0x26, scan: 0x48, isExtended: true);
  static const arrowDown = WinKeySpec(vk: 0x28, scan: 0x50, isExtended: true);
  static const arrowLeft = WinKeySpec(vk: 0x25, scan: 0x4B, isExtended: true);
  static const arrowRight = WinKeySpec(vk: 0x27, scan: 0x4D, isExtended: true);

  static const f1 = WinKeySpec(vk: 0x70, scan: 0x3B);
  static const f2 = WinKeySpec(vk: 0x71, scan: 0x3C);
  static const f3 = WinKeySpec(vk: 0x72, scan: 0x3D);
  static const f4 = WinKeySpec(vk: 0x73, scan: 0x3E);
  static const f5 = WinKeySpec(vk: 0x74, scan: 0x3F);
  static const f6 = WinKeySpec(vk: 0x75, scan: 0x40);
  static const f7 = WinKeySpec(vk: 0x76, scan: 0x41);
  static const f8 = WinKeySpec(vk: 0x77, scan: 0x42);
  static const f9 = WinKeySpec(vk: 0x78, scan: 0x43);
  static const f10 = WinKeySpec(vk: 0x79, scan: 0x44);
  static const f11 = WinKeySpec(vk: 0x7A, scan: 0x57);
  static const f12 = WinKeySpec(vk: 0x7B, scan: 0x58);

  static const Map<String, WinKeySpec> byLabel = {
    '1': WinKeySpec(vk: 0x31, scan: 0x02),
    '2': WinKeySpec(vk: 0x32, scan: 0x03),
    '3': WinKeySpec(vk: 0x33, scan: 0x04),
    '4': WinKeySpec(vk: 0x34, scan: 0x05),
    '5': WinKeySpec(vk: 0x35, scan: 0x06),
    '6': WinKeySpec(vk: 0x36, scan: 0x07),
    '7': WinKeySpec(vk: 0x37, scan: 0x08),
    '8': WinKeySpec(vk: 0x38, scan: 0x09),
    '9': WinKeySpec(vk: 0x39, scan: 0x0A),
    '0': WinKeySpec(vk: 0x30, scan: 0x0B),
    '-': WinKeySpec(vk: 0xBD, scan: 0x0C),
    '=': WinKeySpec(vk: 0xBB, scan: 0x0D),
    '`': WinKeySpec(vk: 0xC0, scan: 0x29),
    'Q': WinKeySpec(vk: 0x51, scan: 0x10),
    'W': WinKeySpec(vk: 0x57, scan: 0x11),
    'E': WinKeySpec(vk: 0x45, scan: 0x12),
    'R': WinKeySpec(vk: 0x52, scan: 0x13),
    'T': WinKeySpec(vk: 0x54, scan: 0x14),
    'Y': WinKeySpec(vk: 0x59, scan: 0x15),
    'U': WinKeySpec(vk: 0x55, scan: 0x16),
    'I': WinKeySpec(vk: 0x49, scan: 0x17),
    'O': WinKeySpec(vk: 0x4F, scan: 0x18),
    'P': WinKeySpec(vk: 0x50, scan: 0x19),
    '[': WinKeySpec(vk: 0xDB, scan: 0x1A),
    ']': WinKeySpec(vk: 0xDD, scan: 0x1B),
    '\\': WinKeySpec(vk: 0xDC, scan: 0x2B),
    'A': WinKeySpec(vk: 0x41, scan: 0x1E),
    'S': WinKeySpec(vk: 0x53, scan: 0x1F),
    'D': WinKeySpec(vk: 0x44, scan: 0x20),
    'F': WinKeySpec(vk: 0x46, scan: 0x21),
    'G': WinKeySpec(vk: 0x47, scan: 0x22),
    'H': WinKeySpec(vk: 0x48, scan: 0x23),
    'J': WinKeySpec(vk: 0x4A, scan: 0x24),
    'K': WinKeySpec(vk: 0x4B, scan: 0x25),
    'L': WinKeySpec(vk: 0x4C, scan: 0x26),
    ';': WinKeySpec(vk: 0xBA, scan: 0x27),
    '\'': WinKeySpec(vk: 0xDE, scan: 0x28),
    'Z': WinKeySpec(vk: 0x5A, scan: 0x2C),
    'X': WinKeySpec(vk: 0x58, scan: 0x2D),
    'C': WinKeySpec(vk: 0x43, scan: 0x2E),
    'V': WinKeySpec(vk: 0x56, scan: 0x2F),
    'B': WinKeySpec(vk: 0x42, scan: 0x30),
    'N': WinKeySpec(vk: 0x4E, scan: 0x31),
    'M': WinKeySpec(vk: 0x4D, scan: 0x32),
    ',': WinKeySpec(vk: 0xBC, scan: 0x33),
    '.': WinKeySpec(vk: 0xBE, scan: 0x34),
    '/': WinKeySpec(vk: 0xBF, scan: 0x35),
  };

  static const rWin = WinKeySpec(vk: 0x5C, scan: 0x5C, isExtended: true);
  static const contextMenu = WinKeySpec(vk: 0x5D, scan: 0x5D, isExtended: true);
  static const numLock = WinKeySpec(vk: 0x90, scan: 0x45, isExtended: true);
  static const scrollLock = WinKeySpec(vk: 0x91, scan: 0x46);
  static const pause = WinKeySpec(vk: 0x13, scan: 0x45);

  /// Maps a Flutter [PhysicalKeyboardKey] (USB HID usage) from a Bluetooth or
  /// USB hardware keyboard to the Windows virtual key + scan code expected by
  /// the host injector.
  static WinKeySpec? fromPhysicalKey(PhysicalKeyboardKey key) =>
      _byPhysicalKey[key];

  static WinKeySpec? fromAndroidKeyboardKey(int scanCode, int keyCode) =>
      _byAndroidScanCode[scanCode] ?? _byAndroidKeyCode[keyCode];

  static final List<int> androidKeyboardScanCodes = List.unmodifiable(
    _byAndroidScanCode.keys,
  );
  static final List<int> androidKeyboardKeyCodes = List.unmodifiable(
    _byAndroidKeyCode.keys,
  );

  static final _byAndroidScanCode = <int, WinKeySpec>{
    for (final entry in kAndroidToPhysicalKey.entries)
      entry.key: ?_byPhysicalKey[entry.value],
  };

  static final _byAndroidKeyCode = <int, WinKeySpec>{
    for (final entry in kAndroidToLogicalKey.entries)
      entry.key: ?_androidLogicalSpec(entry.value),
  };

  static WinKeySpec? _androidLogicalSpec(LogicalKeyboardKey key) {
    final label = key.keyLabel;
    return _androidLogicalKeys[key] ??
        (label.length == 1 ? byLabel[label.toUpperCase()] : null);
  }

  static final _androidLogicalKeys = <LogicalKeyboardKey, WinKeySpec>{
    LogicalKeyboardKey.escape: esc,
    LogicalKeyboardKey.tab: tab,
    LogicalKeyboardKey.capsLock: capsLock,
    LogicalKeyboardKey.shiftLeft: lShift,
    LogicalKeyboardKey.shiftRight: rShift,
    LogicalKeyboardKey.controlLeft: lCtrl,
    LogicalKeyboardKey.controlRight: rCtrl,
    LogicalKeyboardKey.altLeft: lAlt,
    LogicalKeyboardKey.altRight: rAlt,
    LogicalKeyboardKey.metaLeft: lWin,
    LogicalKeyboardKey.metaRight: rWin,
    LogicalKeyboardKey.space: space,
    LogicalKeyboardKey.enter: enter,
    LogicalKeyboardKey.backspace: backspace,
    LogicalKeyboardKey.delete: delete,
    LogicalKeyboardKey.insert: insert,
    LogicalKeyboardKey.home: home,
    LogicalKeyboardKey.end: end,
    LogicalKeyboardKey.pageUp: pageUp,
    LogicalKeyboardKey.pageDown: pageDown,
    LogicalKeyboardKey.arrowUp: arrowUp,
    LogicalKeyboardKey.arrowDown: arrowDown,
    LogicalKeyboardKey.arrowLeft: arrowLeft,
    LogicalKeyboardKey.arrowRight: arrowRight,
    LogicalKeyboardKey.f1: f1,
    LogicalKeyboardKey.f2: f2,
    LogicalKeyboardKey.f3: f3,
    LogicalKeyboardKey.f4: f4,
    LogicalKeyboardKey.f5: f5,
    LogicalKeyboardKey.f6: f6,
    LogicalKeyboardKey.f7: f7,
    LogicalKeyboardKey.f8: f8,
    LogicalKeyboardKey.f9: f9,
    LogicalKeyboardKey.f10: f10,
    LogicalKeyboardKey.f11: f11,
    LogicalKeyboardKey.f12: f12,
  };

  static final Map<PhysicalKeyboardKey, WinKeySpec> _byPhysicalKey = {
    PhysicalKeyboardKey.escape: esc,
    PhysicalKeyboardKey.tab: tab,
    PhysicalKeyboardKey.capsLock: capsLock,
    PhysicalKeyboardKey.shiftLeft: lShift,
    PhysicalKeyboardKey.shiftRight: rShift,
    PhysicalKeyboardKey.controlLeft: lCtrl,
    PhysicalKeyboardKey.controlRight: rCtrl,
    PhysicalKeyboardKey.altLeft: lAlt,
    PhysicalKeyboardKey.altRight: rAlt,
    PhysicalKeyboardKey.metaLeft: lWin,
    PhysicalKeyboardKey.metaRight: rWin,
    PhysicalKeyboardKey.contextMenu: contextMenu,
    PhysicalKeyboardKey.space: space,
    PhysicalKeyboardKey.enter: enter,
    PhysicalKeyboardKey.backspace: backspace,
    PhysicalKeyboardKey.delete: delete,
    PhysicalKeyboardKey.insert: insert,
    PhysicalKeyboardKey.home: home,
    PhysicalKeyboardKey.end: end,
    PhysicalKeyboardKey.pageUp: pageUp,
    PhysicalKeyboardKey.pageDown: pageDown,
    PhysicalKeyboardKey.printScreen: printScreen,
    PhysicalKeyboardKey.scrollLock: scrollLock,
    PhysicalKeyboardKey.pause: pause,
    PhysicalKeyboardKey.numLock: numLock,
    PhysicalKeyboardKey.arrowUp: arrowUp,
    PhysicalKeyboardKey.arrowDown: arrowDown,
    PhysicalKeyboardKey.arrowLeft: arrowLeft,
    PhysicalKeyboardKey.arrowRight: arrowRight,
    PhysicalKeyboardKey.f1: f1,
    PhysicalKeyboardKey.f2: f2,
    PhysicalKeyboardKey.f3: f3,
    PhysicalKeyboardKey.f4: f4,
    PhysicalKeyboardKey.f5: f5,
    PhysicalKeyboardKey.f6: f6,
    PhysicalKeyboardKey.f7: f7,
    PhysicalKeyboardKey.f8: f8,
    PhysicalKeyboardKey.f9: f9,
    PhysicalKeyboardKey.f10: f10,
    PhysicalKeyboardKey.f11: f11,
    PhysicalKeyboardKey.f12: f12,
    PhysicalKeyboardKey.digit1: byLabel['1']!,
    PhysicalKeyboardKey.digit2: byLabel['2']!,
    PhysicalKeyboardKey.digit3: byLabel['3']!,
    PhysicalKeyboardKey.digit4: byLabel['4']!,
    PhysicalKeyboardKey.digit5: byLabel['5']!,
    PhysicalKeyboardKey.digit6: byLabel['6']!,
    PhysicalKeyboardKey.digit7: byLabel['7']!,
    PhysicalKeyboardKey.digit8: byLabel['8']!,
    PhysicalKeyboardKey.digit9: byLabel['9']!,
    PhysicalKeyboardKey.digit0: byLabel['0']!,
    PhysicalKeyboardKey.minus: byLabel['-']!,
    PhysicalKeyboardKey.equal: byLabel['=']!,
    PhysicalKeyboardKey.backquote: byLabel['`']!,
    PhysicalKeyboardKey.keyQ: byLabel['Q']!,
    PhysicalKeyboardKey.keyW: byLabel['W']!,
    PhysicalKeyboardKey.keyE: byLabel['E']!,
    PhysicalKeyboardKey.keyR: byLabel['R']!,
    PhysicalKeyboardKey.keyT: byLabel['T']!,
    PhysicalKeyboardKey.keyY: byLabel['Y']!,
    PhysicalKeyboardKey.keyU: byLabel['U']!,
    PhysicalKeyboardKey.keyI: byLabel['I']!,
    PhysicalKeyboardKey.keyO: byLabel['O']!,
    PhysicalKeyboardKey.keyP: byLabel['P']!,
    PhysicalKeyboardKey.bracketLeft: byLabel['[']!,
    PhysicalKeyboardKey.bracketRight: byLabel[']']!,
    PhysicalKeyboardKey.backslash: byLabel['\\']!,
    PhysicalKeyboardKey.keyA: byLabel['A']!,
    PhysicalKeyboardKey.keyS: byLabel['S']!,
    PhysicalKeyboardKey.keyD: byLabel['D']!,
    PhysicalKeyboardKey.keyF: byLabel['F']!,
    PhysicalKeyboardKey.keyG: byLabel['G']!,
    PhysicalKeyboardKey.keyH: byLabel['H']!,
    PhysicalKeyboardKey.keyJ: byLabel['J']!,
    PhysicalKeyboardKey.keyK: byLabel['K']!,
    PhysicalKeyboardKey.keyL: byLabel['L']!,
    PhysicalKeyboardKey.semicolon: byLabel[';']!,
    PhysicalKeyboardKey.quote: byLabel['\'']!,
    PhysicalKeyboardKey.keyZ: byLabel['Z']!,
    PhysicalKeyboardKey.keyX: byLabel['X']!,
    PhysicalKeyboardKey.keyC: byLabel['C']!,
    PhysicalKeyboardKey.keyV: byLabel['V']!,
    PhysicalKeyboardKey.keyB: byLabel['B']!,
    PhysicalKeyboardKey.keyN: byLabel['N']!,
    PhysicalKeyboardKey.keyM: byLabel['M']!,
    PhysicalKeyboardKey.comma: byLabel[',']!,
    PhysicalKeyboardKey.period: byLabel['.']!,
    PhysicalKeyboardKey.slash: byLabel['/']!,
    PhysicalKeyboardKey.numpad0: const WinKeySpec(vk: 0x60, scan: 0x52),
    PhysicalKeyboardKey.numpad1: const WinKeySpec(vk: 0x61, scan: 0x4F),
    PhysicalKeyboardKey.numpad2: const WinKeySpec(vk: 0x62, scan: 0x50),
    PhysicalKeyboardKey.numpad3: const WinKeySpec(vk: 0x63, scan: 0x51),
    PhysicalKeyboardKey.numpad4: const WinKeySpec(vk: 0x64, scan: 0x4B),
    PhysicalKeyboardKey.numpad5: const WinKeySpec(vk: 0x65, scan: 0x4C),
    PhysicalKeyboardKey.numpad6: const WinKeySpec(vk: 0x66, scan: 0x4D),
    PhysicalKeyboardKey.numpad7: const WinKeySpec(vk: 0x67, scan: 0x47),
    PhysicalKeyboardKey.numpad8: const WinKeySpec(vk: 0x68, scan: 0x48),
    PhysicalKeyboardKey.numpad9: const WinKeySpec(vk: 0x69, scan: 0x49),
    PhysicalKeyboardKey.numpadDecimal: const WinKeySpec(vk: 0x6E, scan: 0x53),
    PhysicalKeyboardKey.numpadDivide:
        const WinKeySpec(vk: 0x6F, scan: 0x35, isExtended: true),
    PhysicalKeyboardKey.numpadMultiply: const WinKeySpec(vk: 0x6A, scan: 0x37),
    PhysicalKeyboardKey.numpadSubtract: const WinKeySpec(vk: 0x6D, scan: 0x4A),
    PhysicalKeyboardKey.numpadAdd: const WinKeySpec(vk: 0x6B, scan: 0x4E),
    PhysicalKeyboardKey.numpadEnter:
        const WinKeySpec(vk: 0x0D, scan: 0x1C, isExtended: true),
  };
}
