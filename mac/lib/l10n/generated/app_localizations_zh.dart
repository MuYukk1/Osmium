// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get sessionSignOut => "结束后注销系统账户";

  @override
  String get sessionSignOutConfirm => "本次和以后每次远控这台电脑结束时，将请求退出被控电脑的系统账户，打开的程序会关闭。请先保存工作。你可以随时关闭此开关。";

  @override
  String get sessionSignOutUnavailable => "当前连接不支持结束后注销";

  @override
  String get sessionSignOutPending => "正在等待被控电脑确认，请稍后再断开。";

  @override
  String get sessionSignOutFailed => "未能注销系统账户，请检查本机的系统权限。";

  @override
  String get allowSessionClipboard => '允许远控共享剪贴板';

  @override
  String get sessionClipboardScope => '控制本机作为主控端和被控端时的剪贴板共享。关闭后停止同步文字、图片和文件粘贴，保留各设备偏好。独立文件传输不受影响。';

  @override
  String get sessionClipboardLocked => '被控期间只能关闭共享。结束远控后可以重新开启。';

  @override
  String get factorPhoneSetupOnMobile => '请在手机端的账号与安全中绑定一台手机。';

  @override
  String get factorPhoneManage => '管理手机确认';

  @override
  String get factorEmailSend => '发送邮箱验证码';

  @override
  String get factorEmailCode => '邮箱验证码';

  @override
  String get factorEmailSent => '请输入发送至以下邮箱的6位验证码';

  @override
  String get factorEmailRetry => '重新发送邮箱验证码';

  @override
  String get factorEmailWrong => '邮箱验证码无效或已过期。';

  @override
  String get factorEmailExisting => '使用已收到的邮箱验证码';

  @override
  String get hardwareKeyLinuxHint => '请连接一把支持FIDO2的安全密钥。按需输入密钥PIN并触摸密钥，内置指纹验证可留空。';

  @override
  String get hardwareKeyLinuxPin => '安全密钥PIN（可选）';

  @override
  String get hardwareKeyLinuxFailed => '无法使用安全密钥。请确认系统已安装libfido2，只连接一把支持用户验证的FIDO2密钥，再重试。';

  @override
  String get factorPhoneSend => '发送到手机确认';

  @override
  String get factorPhoneInstructions => '在已绑定手机上打开Osmium，核对登录设备后输入以下数字并确认。';

  @override
  String get factorPhoneWaiting => '正在等待手机确认';

  @override
  String get hardwareKeyTitle => '硬件密钥';

  @override
  String get hardwareKeyCreate => '添加硬件密钥';

  @override
  String get hardwareKeySignIn => '使用硬件密钥登录';

  @override
  String get hardwareKeyPick => '选择硬件密钥';

  @override
  String get hardwareKeyLabel => '密钥名称';

  @override
  String get hardwareKeyCreateHelp => '验证登录密码后，按照系统提示在此设备上创建密钥。私钥保留在安全硬件中。';

  @override
  String get hardwareKeyNoLocal => '此设备还没有可用密钥。请先用其他方式登录，在账号与安全中添加硬件密钥。';

  @override
  String get hardwareKeyFailed => '硬件密钥验证未完成。请检查设备是否支持并已设置系统锁屏，或使用其他登录方式。';

  @override
  String get hardwareKeyAdded => '硬件密钥已添加，可用于快捷登录。';

  @override
  String get hardwareKeyNameLimit => '请输入不超过40个字符的密钥名称。';

  @override
  String get termAdmin => '申请管理员权限';

  @override
  String get termAdminHost => "在当前终端申请管理员权限";

  @override
  String get termAdminPrompt => "主控端请求在当前终端使用管理员权限。只在信任对方时允许。仍须通过系统授权，输入exit可返回普通终端。";

  @override
  String get termAdminInfo => "授权后将继续使用当前终端。Windows需在被控电脑上确认系统授权，macOS及Linux按终端提示操作。输入exit可返回普通终端。";

  @override
  String get termAdminDenied => '未获得系统授权或对方设备不支持此操作。';

  @override
  String get termAdminRequested => "已发起授权，请按系统提示操作。";

  @override
  String get termLeftKey => '←';

  @override
  String get termRightKey => '→';

  @override
  String get termUpKey => '↑';

  @override
  String get termDownKey => '↓';

  @override
  String get termTitle => '终端';

  @override
  String get termList => '终端列表';

  @override
  String get termLocal => '本机终端';

  @override
  String get termNew => '新建终端';

  @override
  String get termRefresh => '刷新';

  @override
  String get termOpen => '打开';

  @override
  String get termDetach => '保留并返回';

  @override
  String get termTerminate => '终止';

  @override
  String get termEndConfirm => '终止后，终端及其中运行的任务将立即结束，无法恢复。';

  @override
  String get termCancel => '取消';

  @override
  String get termOK => '确定';

  @override
  String get termEmpty => '暂无终端';

  @override
  String get termLoading => '正在获取终端列表';

  @override
  String get termDefault => '默认终端';

  @override
  String get termPowerShell => 'PowerShell';

  @override
  String get termCmd => '命令提示符';

  @override
  String get termShell => '系统Shell';

  @override
  String get termGit => 'Git终端';

  @override
  String get termGitBash => 'Git Bash';

  @override
  String get termAttached => '使用中';

  @override
  String get termIdle => '已保留';

  @override
  String get termUnavailable => '终端暂不可用，请确认已启用加密和输入控制。';

  @override
  String get termDenied => '被控端未允许这次终端操作。';

  @override
  String get termBusy => '终端正在使用或已达到数量上限。';

  @override
  String get termWait => '等待被控端确认';

  @override
  String get termEnded => '当前终端已断开。';

  @override
  String get termTimeout => '等待确认超时，请重试。';

  @override
  String get termOld => '对方版本仅支持单次终端连接。关闭窗口将结束这个终端。';

  @override
  String get termIdleTime => '终端闲置时长';

  @override
  String get termIdleInfo => '断开后自动结束终端的等待时间。可设为1至10080分钟，默认1440分钟。';

  @override
  String get termMinutes => '分钟';

  @override
  String get termHours => '小时';

  @override
  String get termSeconds => '秒';

  @override
  String get termRetained => '断开后自动结束的闲置时长';

  @override
  String get termElapsed => '运行时长';

  @override
  String get termLeft => '剩余';

  @override
  String get termManage => '管理终端';

  @override
  String get termBack => '返回列表';

  @override
  String get termKeys => '快捷操作';

  @override
  String get termCopy => '复制选中内容';

  @override
  String get termPaste => '粘贴';

  @override
  String get termPasteConfirm => '剪贴板包含换行或控制字符，粘贴可能立即执行命令。是否继续？';

  @override
  String get termClear => '清空屏幕';

  @override
  String get termInterrupt => '中断';

  @override
  String get termUp => '上一条命令';

  @override
  String get termDown => '下一条命令';

  @override
  String get termFind => '查找';

  @override
  String get termZoomIn => '放大字体';

  @override
  String get termZoomOut => '缩小字体';

  @override
  String get termResetFont => '恢复字号';

  @override
  String get termKeyboard => '键盘';

  @override
  String get termExpired => '此终端已结束，请刷新列表。';

  @override
  String get termDefaultInfo => '优先使用PowerShell，不可用时使用cmd。';

  @override
  String get termQuick => '常用按键';

  @override
  String get termAuth => "允许在本次加密远控中管理终端。断开后进程保留至闲置超时，只有身份已核实的同账号连接可免重复确认。";

  @override
  String get termLocalInfo => '管理当前电脑保留的终端。主动终止会结束其中运行的任务。';

  @override
  String get termMore => '更多操作';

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
  String get termEnter => '回车';

  @override
  String get termSwitch => '切换终端';

  @override
  String get termTooLong => '粘贴内容超过128KiB，请分段粘贴。';

  @override
  String get termSession => '终端会话';

  @override
  String get termLocalOnly => '仅在本机操作可管理被控终端。';

  @override
  String get inkMode => '标注';

  @override
  String get inkPencil => '铅笔';

  @override
  String get inkWatercolor => '水彩笔';

  @override
  String get inkCrayon => '蜡笔';

  @override
  String get inkArrow => '箭头';

  @override
  String get inkRectangle => '矩形';

  @override
  String get inkOval => '椭圆';

  @override
  String get inkErase => '橡皮擦';

  @override
  String get inkUndo => '撤销';

  @override
  String get inkRedo => '重做';

  @override
  String get inkColor => '颜色';

  @override
  String get inkWidth => '粗细';

  @override
  String get inkClear => '清空标注';

  @override
  String get inkClose => '结束标注';

  @override
  String get inkShared => '被控端可见';

  @override
  String get inkPrivate => '仅自己可见';

  @override
  String get inkThrough => '穿透操作';

  @override
  String get inkDraw => '继续绘制';

  @override
  String get inkMove => '移动工具栏';

  @override
  String get inkTools => '画笔和形状';

  @override
  String get inkLocalOnly => '标注暂时只在本机显示';

  @override
  String get steamAccount => '登录或切换Steam账号';

  @override
  String get steamSwitch => '选择账号并启动';

  @override
  String get steamGuest => '会先在目标电脑打开Steam账户选择器，需要时重启空闲的Steam。临时登录请只使用可信电脑，在Steam中选择添加账号，取消记住我，再用Steam手机应用扫码。结束前请在Steam里退出此账号，断开远控不会注销Steam。';

  @override
  String get steamLibrary => 'Steam游戏库';

  @override
  String get steamLibraryHint => '查看Windows设备上已安装的Steam游戏和软件';

  @override
  String get steamSearch => '搜索名称或Steam应用ID';

  @override
  String get steamRefresh => '重新扫描';

  @override
  String get steamInstalled => '已安装';

  @override
  String get steamAdded => '已添加';

  @override
  String get steamSelect => '选择应用';

  @override
  String get steamAdd => '添加到快捷启动';

  @override
  String get steamEmpty => '没有找到符合条件的已安装应用。';

  @override
  String get steamPartial => '有部分库无法访问，已显示其余应用。';

  @override
  String get steamMissing => '未找到Steam，请先在目标电脑上安装。';

  @override
  String get steamGameMissing => '目标电脑上没有找到该应用，请重新扫描Steam库。';

  @override
  String get steamOfflineHost => '设备离线，暂时无法读取Steam库。';

  @override
  String get steamNotSupported => '请将目标Windows电脑上的Osmium更新至支持Steam库的版本。';

  @override
  String get steamUnavailable => '暂时无法读取Steam数据，请稍后重试。';

  @override
  String get steamDisabled => '请在目标Windows电脑上开启快捷启动，并确认登录了相同账户。';

  @override
  String get steamBusy => 'Steam中已有程序运行或正在更新，请先在目标电脑上处理，再切换模式。';

  @override
  String get steamRestart => '无法安全切换Steam模式，请在目标电脑上正常退出Steam后重试。';

  @override
  String get accountPickerTitle => "切换账号";

  @override
  String get accountPickerAdd => "添加账号";

  @override
  String get accountPickerCurrent => "当前账号";

  @override
  String get accountPickerSwitch => "切换";

  @override
  String get accountPickerRemove => "从本机移除";

  @override
  String get accountPickerForget => "移除后需重新登录此账号，不会注销账号或删除云端数据。";

  @override
  String get accountPickerFailed => "无法验证账号或保存登录信息，请稍后重试。";

  @override
  String get accountPickerBusy => "请先结束远控或正在进行的账号操作。";

  @override
  String get accountPickerExpired => "登录已失效，请重新登录。";

  @override
  String get accountPickerNoEmail => "未绑定邮箱";

  @override
  String get accountPickerEmpty => "本机没有保存其他账号。";

  @override
  String get steamOfflineUnavailable => "未确认Steam已进入离线模式。请先在目标电脑上登录并完成游戏更新。";

  @override
  String get steamInvalidClient => '未能验证Steam客户端的Valve签名，已取消启动。';

  @override
  String get steamTitle => 'Steam启动方式';

  @override
  String get steamGlobal => '全局启动方式';

  @override
  String get steamSpecific => '此应用的启动方式';

  @override
  String get steamInherit => '跟随全局设置';

  @override
  String get steamAsk => '每次询问';

  @override
  String get steamOnline => '在线启动';

  @override
  String get steamOffline => '离线启动';

  @override
  String get steamRemember => '记住此应用的选择';

  @override
  String get steamNote => '切换模式可能需要重启Steam。离线启动需要提前登录并完成更新，部分应用仍需联网验证。';

  @override
  String get steamPolicyHint => '同一账户的所有设备共享。单个应用的设置优先于全局设置。';

  @override
  String get steamSettings => 'Steam启动设置';

  @override
  String get steamOverrides => '单独设置的应用';

  @override
  String get steamSaveFailed => '无法同步Steam启动设置，请稍后重试。';

  @override
  String get steamChoose => '选择启动方式';

  @override
  String get steamConfirm => '确认';

  @override
  String get steamCancel => '取消';

  @override
  String get steamBack => '返回';

  @override
  String get steamNext => '下一页';

  @override
  String get steamPrevious => '上一页';

  @override
  String get steamManage => '管理';

  @override
  String get steamLaunch => '启动';

  @override
  String get steamPublisher => '发行商';

  @override
  String get steamVersion => '文件版本';

  @override
  String get steamBuild => 'Steam构建号';

  @override
  String get steamSize => '安装大小';

  @override
  String get steamId => '应用ID';

  @override
  String get steamAbout => '简介';

  @override
  String get steamCommunity => '社区中心';

  @override
  String get steamWorkshop => '创意工坊';

  @override
  String get steamOpenWorkshop => '在Steam中打开工坊';

  @override
  String get steamNoWorkshop => '此应用不支持Steam创意工坊';

  @override
  String get steamNoDescription => '暂时无法获取商店简介，仍可尝试启动。';

  @override
  String get steamUnknown => '暂无数据';

  @override
  String get steamAuthHint => '如需登录或选择启动项，请在目标电脑的Steam窗口中完成。';

  @override
  String get steamTarget => '目标电脑';

  @override
  String get steamNoHost => '没有在线且已开启快捷启动的Windows电脑。';

  @override
  String get steamLoading => '正在读取Steam库';

  @override
  String get steamOpenError => '无法打开链接，请稍后重试。';

  @override
  String get steamDetails => '查看详情';

  @override
  String get steamAlreadyAdded => '此应用已添加到这台电脑的快捷启动。';

  @override
  String get steamSaved => '已保存';

  @override
  String get crashReporting => '发送错误和崩溃报告';

  @override
  String get crashReportingHint => '登录后向管理员上报账户UID、登录方式、异常原文、调用栈和运行环境。关闭后清除待发送的报告。';

  @override
  String get crashReportingFailed => '无法保存上报设置，请检查本地存储权限。';

  @override
  String get factorPassword => '登录密码';

  @override
  String get factorOtp => '身份验证器的6位验证码';

  @override
  String get factorFailed => '验证未完成，请稍后重试。';

  @override
  String get factorPhoneTitle => '手机确认登录';

  @override
  String get factorPhoneDenied => '此次登录已被拒绝。';

  @override
  String get factorPhoneExpired => '确认请求已过期，请重新发起登录。';

  @override
  String get factorPhoneDisable => '关闭手机确认';

  @override
  String get factorPhoneDisabled => '手机确认已关闭。';

  @override
  String get factorPhoneConfirm => '确认';

  @override
  String get factorPhoneSeconds => '剩余时间';

  @override
  String get factorPhoneUseCode => '使用身份验证器';

  @override
  String get hardwareKeyCancel => '取消';

  @override
  String get cloudProviderLabel => '云计算服务由：';

  @override
  String get cloudProviderLambda => 'Λ Lambda';

  @override
  String get cloudProviderAnd => '和';

  @override
  String get cloudProviderAliyun => 'Aliyun提供';

  @override
  String get feedbackTitle => '问题反馈';

  @override
  String get feedbackSuggest => '功能建议';

  @override
  String get feedbackNew => '填写反馈';

  @override
  String get feedbackMine => '我的反馈';

  @override
  String get feedbackUpdate => '补充原帖';

  @override
  String get feedbackUpload => '上传并继续';

  @override
  String get feedbackLatest => '一键上传最近一次日志';

  @override
  String get feedbackLocal => '本地远控日志（最多6条，合计10MB）';

  @override
  String get feedbackHint => '选中会话的完整日志会一并上传，仅移除公网IP，保留内网IP。仅你和管理员可见，可在反馈页预览后附到新帖或原帖。';

  @override
  String get feedbackSizeExceeded => '所选日志合计超过10MB，请减少选择后重试。';

  @override
  String get feedbackLegacy => '早期日志，账户未核实';

  @override
  String get feedbackHost => '被控端';

  @override
  String get feedbackController => '主控端';

  @override
  String get feedbackEmpty => '本机还没有可用的远控日志，可直接填写反馈。';

  @override
  String get feedbackManual => '请在应用内反馈页使用Osmium账户登录。若要附上本地日志，需先在客户端登录官方服务。';

  @override
  String get feedbackOpenFailed => '无法打开反馈页面，请重试。也可以在应用内手动登录，不附带日志。';

  @override
  String get feedbackWeb => '手动登录';

  @override
  String get feedbackReadFailed => '无法读取本地日志。你仍可以直接填写反馈。';

  @override
  String get superScreen => '超级屏';

  @override
  String get superScreenStart => '开启超级屏';

  @override
  String get superScreenAdjust => '调整超级屏';

  @override
  String get superScreenExit => '退出超级屏';

  @override
  String get superScreenHint => '开启后仅使用虚拟屏，被控电脑的实体屏将黑屏。调整规格时可能短暂亮屏，退出或断开后恢复原布局。仅限同账号。支持30-240 Hz，4K最高144 Hz。';

  @override
  String get superScreenLocal => '本机屏幕';

  @override
  String get superScreenPreset => '选择预设或在下方自定义';

  @override
  String get superScreenInvalid => '请输入320-3840之间的偶数像素，短边最多2160。刷新率为30-240 Hz，总像素速率最高为4K 144 Hz。';

  @override
  String get aBXYFaceSwapActive => '已启用A/B - X/Y键值互换';

  @override
  String get about => '关于';

  @override
  String get absoluteMouseMode => '绝对鼠标模式';

  @override
  String get accessCode => '请输入远控代码';

  @override
  String get accessCodeLabel => '远控代码';

  @override
  String get accessDeniedWhileReadingTheTargetFolder => '无权访问目标计算机上的该目录';

  @override
  String get accessSecurity => '访问与安全';

  @override
  String get accessibility => '辅助功能';

  @override
  String get accessibilityPermissionHint => '请在「系统设置」的「辅助功能」中允许Osmium控制键鼠。';

  @override
  String accessibleFoldersHint(Object folders) {
    return '可访问目录：$folders 及其子目录。';
  }

  @override
  String get accessibleRootHint => '访问范围包括根目录和挂载的外置盘，部分系统虚拟目录除外。';

  @override
  String get account => '账户管理';

  @override
  String accountActionPrompt(Object action) {
    return '$action账户？';
  }

  @override
  String get accountEmail => '账户邮箱';

  @override
  String get accountLinkedElsewhere => '该账号已绑定其他Osmium账号';

  @override
  String get accountLockedHint => '该账户当前处于安全锁定状态，请先解锁';

  @override
  String get accountRequiredForSession => '仅已登录且状态正常的账户可发起远程控制，被控无需登录';

  @override
  String get accountSecurity => '账户与安全';

  @override
  String get accountSecurityLock => '账户安全锁';

  @override
  String get accountServiceUnavailable => '无法连接账户服务';

  @override
  String get actionCancel => '取消';

  @override
  String get actionConfirm => '确定';

  @override
  String get actionContinue => '继续';

  @override
  String get actionDelete => '删除';

  @override
  String get actionFailedTryAgain => '操作失败，请重试';

  @override
  String get actionOk => '好';

  @override
  String get actionRemove => '移除';

  @override
  String get actionRetry => '重试';

  @override
  String get actionSave => '保存';

  @override
  String get active => ' (生效中)';

  @override
  String get activeLabel => '状态正常';

  @override
  String get activityMonitor => '活动监视器';

  @override
  String get add => '添加';

  @override
  String get addAndManage => '添加与管理';

  @override
  String get addApp => '添加程序';

  @override
  String get addDisplay => '添加扩展屏';

  @override
  String get addFolder => '添加目录';

  @override
  String get addMapping => '添加端口映射';

  @override
  String get addPermissionHint => '点击权限列表下方的 + 添加应用；屏幕录制授权后需要重新启动 Osmium 才会生效。';

  @override
  String get addQuickLaunchApp => '添加快速启动程序';

  @override
  String get addRule => '添加规则';

  @override
  String get advancedOptions => '高级选项';

  @override
  String get afterEachSession => '每次会话结束后刷新';

  @override
  String get allComputers => '全部计算机';

  @override
  String get allow => '允许';

  @override
  String get allowCaptureSettingsDuringSession => '被控时允许修改采集设置';

  @override
  String get allowControllerFileTransfers => '允许主控端使用文件传输';

  @override
  String get allowFileTransfersBetweenMyDevices => '允许同账号设备传输文件';

  @override
  String get allowKeyboardAndMouseControl => '授权键鼠控制';

  @override
  String get allowScreenRecording => '授权屏幕录制';

  @override
  String get macPermissionHelp => '已开启仍未生效？';

  @override
  String get macPermissionRepairHint =>
      '在「系统设置」的「隐私与安全性」中，录屏请选择「录屏与系统录音」，键鼠控制请选择「辅助功能」。\n\n若开关已开启，请选中旧的Osmium，点「-」移除，再点「+」添加当前应用并开启。重新授权录屏后，请完全退出并重新打开Osmium。';

  @override
  String get macPermissionInstallHint =>
      '请先将Osmium复制到「应用程序」，退出当前副本，再从「应用程序」打开并授权。';

  @override
  String get revealCurrentApp => '在访达中显示当前应用';

  @override
  String get allowLabel => '允许接入';

  @override
  String get allowMapping => '允许映射';

  @override
  String get allowMyDevicesToAccessThisFolder => '允许同账号设备访问此目录';

  @override
  String get allowOpenAtLoginInSystemSettings => '需在系统设置中允许登录时打开';

  @override
  String get allowPortMapping => '允许端口映射？';

  @override
  String get allowPrivacyScreen => '允许隐私屏';

  @override
  String get allowQuickLaunch => '允许快速启动程序';

  @override
  String get allowRemoteAssist => '允许他人远程协助';

  @override
  String get allowRemoteInputControl => '允许远端键鼠与手柄操作';

  @override
  String get allowRemotePowerControlFromSameAccount => '允许同账户设备远程开关机/重启';

  @override
  String get allowRemoteShellAssistance => '允许远程Shell协助？';

  @override
  String get allowViewingOnly => '允许仅观看';

  @override
  String get alternateSignInHint => '可以继续使用邮箱、扫码或登录密钥。';

  @override
  String get appReadyForRemoteControl => '程序窗口已抵达前台，正在启动远程控制…';

  @override
  String get appUpgradeRequired => '当前客户端版本已停用，请更新到最新版本';

  @override
  String get appearance => '外观主题';

  @override
  String get audio => '声音';

  @override
  String get audioInput => '音频与输入';

  @override
  String get audioOn => '声音开启';

  @override
  String get audioPermissions => '声音与权限';

  @override
  String get authenticatingFileChannel => '正在认证文件通道';

  @override
  String get authorizationExpired => '授权已过期';

  @override
  String get authorizationTimedOutPleaseTryAgain => '登录授权已超时，请重试';

  @override
  String get authorizationWasnTCompletedPleaseTryAgain => '授权未完成，请重试';

  @override
  String get authorizeRemoteAccess => '授权远程连接';

  @override
  String get authorizeRemoteAccess1PermissionNeeded => '授权远程连接（还需 1 项权限）';

  @override
  String get authorizeRemoteAccess2PermissionsNeeded => '授权远程连接（还需 2 项权限）';

  @override
  String get auto => '自动';

  @override
  String get autoAdjustBitrate => '自动匹配推荐码率';

  @override
  String get autoGeneratedOrCustomUsername => '自动生成或手动输入名称';

  @override
  String get autoLabel => '自动选择';

  @override
  String automaticOrByteRange(Object min, Object max) {
    return '0 为自动，或输入 $min–$max 字节';
  }

  @override
  String get automationPermissionHint =>
      '请在系统设置的自动化权限中允许 Osmium 控制 System Events。';

  @override
  String get av1HardwareUnsupported => '此 Mac 不支持 AV1 硬件解码，请在设置中切换编码格式';

  @override
  String get av1Unavailable => 'AV1（不可用）';

  @override
  String get avatar => '用户头像';

  @override
  String get avatarChangeCooldown => '头像刚修改过，请稍后再试';

  @override
  String avatarRetry(Object remaining) {
    return '请在$remaining后再修改头像';
  }

  @override
  String get avatarReviewApproved => '头像已通过审核并更新。';

  @override
  String get avatarReviewRejected => '头像未通过审核，请查看消息中心。';

  @override
  String get avatarReviewRejectedBody =>
      '你提交的头像未通过审核，原头像已保留。请选择符合社区规范的清晰静态图片，在账户设置中重新上传。';

  @override
  String get avatarReviewRejectedTitle => '头像未通过审核';

  @override
  String get avatarReviewUnavailable => '头像审核暂时不可用，请稍后重新上传。';

  @override
  String get avatarSizeOrFormatError => '头像图片无效或超出大小限制';

  @override
  String get avatarZoom => '头像缩放';

  @override
  String get back => '返回';

  @override
  String get beingControlled => '本地被控中';

  @override
  String get blacklistedByHost => '被控端账户已将您拉黑，无法发起远程控制';

  @override
  String blankUsesDefault(Object defaultValue) {
    return '留空使用默认 ($defaultValue)';
  }

  @override
  String get block => '拉黑';

  @override
  String get blockController => '拉黑控制方…';

  @override
  String get blockTheCurrentController => '拉黑当前控制方？';

  @override
  String get blocklist => '黑名单';

  @override
  String get blocklistIsEmpty => '黑名单为空';

  @override
  String get bossKey => '老板键';

  @override
  String get bossKeyCaptureHint => '请按下快捷键组合…';

  @override
  String get bossKeyConflict => '与内置会话快捷键冲突';

  @override
  String get bossKeyInvalid => '请使用修饰键配合 A-Z、0-9 或 F1-F24';

  @override
  String get bossKeyRegisterFailed => '无法注册该快捷键，请更换其他组合';

  @override
  String get bossKeyResetDefault => '恢复默认';

  @override
  String get bossKeyShortcutTitle => '设置老板键';

  @override
  String get bounceDockIconOnConnection => '连接时在程序坞提醒';

  @override
  String get browserVerificationHint => '在浏览器中完成验证后，Osmium 会继续登录。';

  @override
  String get buttonA => 'A键';

  @override
  String get buttonB => 'B键';

  @override
  String get buttonX => 'X键';

  @override
  String get buttonY => 'Y键';

  @override
  String get bypassLocalProxy => '绕过本地代理';

  @override
  String byteCount(Object count) {
    return '$count 字节';
  }

  @override
  String get canTFindOsmiumInTheList => '列表中找不到 Osmium？';

  @override
  String get canTStartTheMicrophone => '无法启动麦克风';

  @override
  String get cancel => '取消监听';

  @override
  String get cancelLabel => '取消连接';

  @override
  String get cannotAccessThisFolderChooseAnotherFolder => '无法访问此目录，请再选择一个目录。';

  @override
  String get cannotConnectToThisDeviceItself => '不能连接本机自身';

  @override
  String get cannotEstablishAnEncryptedFileChannel => '无法建立加密文件通道';

  @override
  String get cannotReadFolder => '无法读取该目录';

  @override
  String get captureEncoding => '采集与编码';

  @override
  String get captureGamepadInBackground => '窗口失焦时保持手柄输入';

  @override
  String get captureLocalCursor => '采集本地鼠标指针';

  @override
  String get capturePolicy => '采集参数';

  @override
  String get captureSecurity => '采集与安全';

  @override
  String get captureSystemKeys => '捕获系统快捷键';

  @override
  String get change => '修改';

  @override
  String get changeAvatar => '更换头像';

  @override
  String get changeEmail => '更换邮箱';

  @override
  String get changeImage => '更换图片';

  @override
  String characterLimit(Object max) {
    return '最多$max个字符';
  }

  @override
  String get checkForUpdates => '检查更新';

  @override
  String get checkRemoteAccessAgain => '重新检查远程连接';

  @override
  String get checkTheSignInDetailsBeforeConfirming => '请先核对登录信息后再确认';

  @override
  String get checking => '正在检查…';

  @override
  String get chooseADeviceToUseAsADisplay => '选择要作为扩展屏的设备';

  @override
  String get chooseAJpgPngOrBmpImageUp =>
      '无法导入图片。请选择不超过 64 MB 的 JPG、PNG 或 BMP。';

  @override
  String get chooseAppOrFolder => '请先选择或输入目标目录及程序路径';

  @override
  String get chooseFolder => '选择目录';

  @override
  String get chooseImage => '选择图片';

  @override
  String get chooseSaveLocation => '选择保存位置';

  @override
  String get clear => '清除记录';

  @override
  String get clearBinding => '清除该键';

  @override
  String get clearRecentConnections => '清除最近连接记录？';

  @override
  String get clientUpdateRequired => '需要更新客户端';

  @override
  String get clipboard => '剪贴板';

  @override
  String get clipboardFileDirection => '剪贴板文件方向';

  @override
  String get clipboardLimitMib => '剪贴板大小上限（MiB）';

  @override
  String clipboardReadyToPaste(Object name) {
    return '文件：$name 已准备好粘贴';
  }

  @override
  String get clipboardSizeLimit => '剪贴板大小上限';

  @override
  String get clipboardSync => '剪贴板同步状态';

  @override
  String get clipboardSyncCanceled => '剪贴板同步已取消';

  @override
  String get clipboardSyncDenied => '被控端未允许同步剪贴板';

  @override
  String get clipboardSyncDisabled => '剪贴板已关闭';

  @override
  String get clipboardSyncEnabled => '剪贴板同步已开启';

  @override
  String get clipboardSyncFailed => '剪贴板同步失败';

  @override
  String get clipboardSyncHint => '文本、图片等非文件内容超出上限后无法粘贴。';

  @override
  String get clipboardSyncPaused => '剪贴板同步已暂停';

  @override
  String get clipboardSyncPending => '本机已开启，对端未确认';

  @override
  String clipboardSyncStatusLabel(Object prefix) {
    return '$prefix显示剪贴板同步状态';
  }

  @override
  String get clipboardSyncedFromHost => '剪贴板已从被控端同步';

  @override
  String get clipboardSyncedToHost => '剪贴板已同步至被控端';

  @override
  String get clipboardTooLargeToPaste => '剪贴板过大，无法粘贴';

  @override
  String get clipboardTransferFailed => '剪贴板未同步';

  @override
  String get closeAndDisconnect => '关闭并断开';

  @override
  String get closeRemoteWindowPrompt => '关闭窗口会断开这条远程连接。';

  @override
  String get closeTheFileTransferWindowAndTryAgain => '无法打开文件传输窗口，请关闭后重试。';

  @override
  String get closeTheRemoteWindow => '关闭远控窗口？';

  @override
  String get cloudRelayConnectionTimedOut => '云端中继连接超时';

  @override
  String get cloudRelayOnly => '仅使用云端中继';

  @override
  String get code => '验证码：';

  @override
  String get codeConfirmation => '验证码 + 本机确认';

  @override
  String get commandKeyMapping => 'Command 键映射';

  @override
  String get compact => '简洁';

  @override
  String get completeYourAccountSecuritySetup => '请完善账号安全信息';

  @override
  String get confirm => '确认添加';

  @override
  String get confirmBeforeClosingARemoteWindow => '关闭远控窗口前确认';

  @override
  String get confirmPassword => '确认密码';

  @override
  String get confirmPasswordLabel => '确认账户密码';

  @override
  String get confirmRecoveryEmail => '确认保密邮箱';

  @override
  String get confirmSignInOnYourPhone => '请在手机端确认登录';

  @override
  String get confirmUpload => '确认并上传';

  @override
  String get confirmationTimedOut => '等待确认超时。';

  @override
  String get connect => '连接';

  @override
  String get connectADeviceToAddAMapping => '连接设备后可添加端口映射规则。';

  @override
  String get connectAsDisplay => '作为扩展屏连接';

  @override
  String get connectDevice => '开始协助';

  @override
  String get connectToADeviceToEnableMappings => '先连接设备，再启用映射。';

  @override
  String get connected => '已连接';

  @override
  String connectedCount(Object count) {
    return '已连接 $count 块';
  }

  @override
  String get connecting => ' · 正在连接…';

  @override
  String get connectingLabel => '正在连接…';

  @override
  String connectingTo(Object device) {
    return '正在连接 · $device';
  }

  @override
  String get connectingToTheCloudRelay => '正在连接云端中继';

  @override
  String connectionException(Object error) {
    return '连接异常: $error';
  }

  @override
  String get connectionFailed => '连接失败';

  @override
  String get connectionLost => '连接已断开';

  @override
  String get connectionPromptsOff => '已关闭接入确认弹窗';

  @override
  String get connectionPromptsOn => '已开启接入确认弹窗';

  @override
  String connectionRejectedReason(Object reason) {
    return '连接被拒绝 - $reason';
  }

  @override
  String get ipv6Direct => 'IPv6直连';

  @override
  String get ipv6DirectHint => '双方都开启后，新连接才可使用IPv6直连。默认使用IPv4 P2P，局域网始终使用IPv4。';

  @override
  String get conservativeNatPunch => '保守打洞模式';

  @override
  String get constantFrameRateHint => '画面静止时也按目标帧率发送。';

  @override
  String get contactingTheHost => '正在联络目标主机';

  @override
  String get continueLabel => '下一步';

  @override
  String get controlling => '控制中';

  @override
  String get controlCenter => '控制中心';

  @override
  String get controlPartnerDevice => '远控伙伴设备';

  @override
  String get controlThisDevice => '远程控制本机';

  @override
  String get controller => '选择控制器';

  @override
  String controllerAndHost(Object controller, Object host) {
    return '$controller正在远控$host';
  }

  @override
  String get controllerBehavior => '手柄控制行为';

  @override
  String get controllerHostOnly => '仅主控端 → 被控端';

  @override
  String get copied => '已复制 ✓';

  @override
  String get copyAndPasteBothWays => '双向复制粘贴';

  @override
  String get copyClose => '复制并关闭';

  @override
  String get copyDeviceId => '复制识别码';

  @override
  String get copySetupKey => '复制设定密钥';

  @override
  String get copyShare => '复制并分享';

  @override
  String get couldNotChangeThisMacosSetting => '无法更改这项 macOS 设置。';

  @override
  String get couldNotCheckForUpdates => '无法检查更新';

  @override
  String get couldNotConnectToCloudRelay => '云端中继连接失败';

  @override
  String get couldNotConnectToTheRemoteDevice => '无法建立远程控制连接。';

  @override
  String get couldNotGenerateQrCode => '无法生成二维码';

  @override
  String get couldNotGetTheTwoStepVerificationKey => '无法获取两步验证密钥';

  @override
  String get couldNotLoadHistory => '无法获取记录';

  @override
  String get couldNotLoadTheNativeEngine => '原生引擎库加载失败';

  @override
  String get couldNotOpenBrowser => '无法打开浏览器';

  @override
  String get couldNotOpenFileTransfer => '无法打开文件传输窗口';

  @override
  String get couldNotOpenSessionWindow => '无法打开远控窗口';

  @override
  String get couldNotOpenSystemSettings => '无法打开系统设置';

  @override
  String get couldNotOpenTheFolderPicker => '无法打开目录选择窗口。';

  @override
  String get couldNotOpenTheLink => '无法打开链接';

  @override
  String get couldNotReadAppVersion => '无法读取软件版本';

  @override
  String get couldNotReadHostPermissionsTryAgain => '暂时无法读取受控权限，请重试。';

  @override
  String get couldNotReadImage => '无法读取图片';

  @override
  String get couldNotReadImageChooseADifferentImage => '无法读取所选图片，请更换其他图片重试';

  @override
  String get couldNotSignOutThisDevice => '退出设备失败';

  @override
  String get couldNotStartLinking => '无法发起绑定';

  @override
  String get couldNotStartTheExtendedDisplayStream => '主机端启动扩展屏幕串流失败';

  @override
  String get couldnTCreateTheLoginKey => '创建登录密钥失败';

  @override
  String get couldnTFindTheAccount => '查找账号失败';

  @override
  String get couldnTGetTheLoginKey => '获取登录密钥失败';

  @override
  String get couldnTLoadLinkedPlatformAccounts => '获取第三方账号绑定信息失败';

  @override
  String get couldnTLoadQuickLaunchApps => '获取快速启动列表失败';

  @override
  String get couldnTLoadTheAccount => '获取账号信息失败';

  @override
  String get couldnTLoadTheDeviceList => '获取设备列表失败';

  @override
  String get couldnTRemoveTheLoginKey => '移除登录密钥失败';

  @override
  String get couldnTRemoveTheRecoveryEmail => '移除保密邮箱失败';

  @override
  String get couldnTSend => '发送失败';

  @override
  String get couldnTSendTheCode => '发送验证码失败';

  @override
  String get couldnTSetThePassword => '设置密码失败';

  @override
  String get couldnTStartLinkingPleaseTryAgain => '发起绑定失败，请重试';

  @override
  String get couldnTStartTheSignInPleaseTryAgain => '发起登录失败，请重试';

  @override
  String get couldnTUnlinkPleaseTryAgain => '解除绑定失败，请重试';

  @override
  String get couldnTUpdateTheEmail => '更新邮箱失败';

  @override
  String get couldnTUpdateTheProfile => '更新资料失败';

  @override
  String get couldnTUpdateTheRecoveryEmail => '更新保密邮箱失败';

  @override
  String get create => '新建';

  @override
  String get createAccount => '注册新账户';

  @override
  String get cropAvatar => '裁切头像';

  @override
  String get cropAvatarReset => '重置';

  @override
  String get cropAvatarRotate => '旋转';

  @override
  String get currentEmail => '当前邮箱';

  @override
  String get custom => '自定义';

  @override
  String get customFrameRate => '自定义帧率';

  @override
  String get customResolution => '自定义分辨率';

  @override
  String customResolutionLabel(Object width, Object height) {
    return '自定义 - $width×$height';
  }

  @override
  String get dPadDown => '方向键 ↓';

  @override
  String get dPadLeft => '方向键 ←';

  @override
  String get dPadRight => '方向键 →';

  @override
  String get dPadUp => '方向键 ↑';

  @override
  String get dailySessionLimit => '当日远控次数已达安全验证阈值，请先完成人机验证';

  @override
  String get dark => '深色';

  @override
  String defaultServerName(Object server) {
    return '默认官方服 ($server)';
  }

  @override
  String get deleteAccount => '注销账户';

  @override
  String deleteItemPrompt(Object name) {
    return '删除「$name」？';
  }

  @override
  String get deny => '拒绝';

  @override
  String get destinationExistsOrFolderChanged => '目标文件已存在或目录已改变';

  @override
  String get destinationFolderChanged => '目标目录已改变';

  @override
  String get detailsMode => '详细';

  @override
  String get detectedNetworkAdapter => '已识别物理网卡';

  @override
  String get device => '设备';

  @override
  String get deviceAnnotationsSaveFailed => '保存失败，请稍后重试';

  @override
  String get deviceConfirmationTimedOut => '等待目标设备确认超时';

  @override
  String get deviceDisplayName => '本机显示名称';

  @override
  String deviceFingerprint(Object fingerprint) {
    return '设备指纹  $fingerprint';
  }

  @override
  String get deviceId => '本设备ID';

  @override
  String get deviceIdConflictPleaseTryAgain => '设备 ID 发生冲突，请重试';

  @override
  String get deviceNameUpdated => '设备名称已更新';

  @override
  String get deviceNote => '设备备注';

  @override
  String get deviceOperationFailed => '操作未能完成，请检查网络与目标计算机状态后重试';

  @override
  String get deviceRemoved => '设备已移除';

  @override
  String get deviceSignedOut => '设备已退出账户';

  @override
  String get deviceStatusChangedRefreshAndTryAgain => '设备状态已变化，请刷新后重试。';

  @override
  String get deviceTagBlue => '蓝色';

  @override
  String get deviceTagColor => '标签颜色';

  @override
  String get deviceTagGreen => '绿色';

  @override
  String get deviceTagNone => '默认颜色';

  @override
  String get deviceTagOrange => '橙色';

  @override
  String get deviceTagPurple => '紫色';

  @override
  String get deviceTagRed => '红色';

  @override
  String get deviceUnavailable => '设备当前不可用';

  @override
  String get devices => '设备管理';

  @override
  String directAndRelayFailed(Object directError, Object relayError) {
    return '连接失败（$directError，$relayError）';
  }

  @override
  String directConnectionRetry(Object attempt, Object total) {
    return '直连通道重试中（第$attempt/$total次）...';
  }

  @override
  String get directP2PConnectionFailed => '直连/P2P 尝试失败';

  @override
  String get directVideoUdpPacketSize => '直连视频 UDP 包大小';

  @override
  String get directoryListingExpired => '远程目录已改变或列表已过期，请刷新';

  @override
  String get disablePrivacyScreen => '关闭隐私屏';

  @override
  String get disabled => '未开启';

  @override
  String get disconnect => '断开';

  @override
  String get disconnectAndBlockHint => '这会断开当前远控，并阻止对方账号控制你账号下的设备。';

  @override
  String get disconnectDisplay => '断开扩展屏';

  @override
  String get disconnectLabel => '断开远程连接';

  @override
  String get disconnectRemoteControl => '断开远控';

  @override
  String get displayAlreadyConnected => '该设备已作为扩展屏连接';

  @override
  String displayAlreadyConnectedLabel(Object device) {
    return '「$device」已作为扩展屏连接';
  }

  @override
  String get displayDeviceBusy => '目标设备当前正忙，无法作为扩展屏';

  @override
  String get displayInvitationDeclined => '对方已拒绝作为扩展屏连接';

  @override
  String displayInviteAccepted(Object device) {
    return '「$device」已接受，正在建立扩展屏…';
  }

  @override
  String displayInviteFailed(Object error) {
    return '邀请失败：$error';
  }

  @override
  String displayInviteSent(Object device) {
    return '已向「$device」发送扩展屏邀请，请在目标设备确认…';
  }

  @override
  String get displayMenu => '显示器';

  @override
  String get displayName => '显示名称';

  @override
  String get displayNameChangeCooldown => '名称刚修改过，请稍后再试';

  @override
  String displayNameRetry(Object remaining) {
    return '请在$remaining后再修改名称';
  }

  @override
  String get displaySettings => '系统显示设置';

  @override
  String get download => '下载';

  @override
  String get downloadComplete => '下载完成';

  @override
  String get downloadIncompleteOrFileAlreadyExists => '下载未完成或目标文件已存在';

  @override
  String get dragToRepositionScrollOrSlideToZoom => '拖动调整位置，滚轮或滑块缩放';

  @override
  String get drives => '磁盘列表';

  @override
  String get duplicateFilename => '文件名重复';

  @override
  String durationHours(Object hours) {
    return '$hours小时';
  }

  @override
  String durationHoursMinutes(Object hours, Object minutes) {
    return '$hours小时$minutes分钟';
  }

  @override
  String durationMinutes(Object minutes) {
    return '$minutes分钟';
  }

  @override
  String durationMinutesSeconds(Object minutes, Object seconds) {
    return '$minutes分$seconds秒';
  }

  @override
  String durationSeconds(Object seconds) {
    return '$seconds秒';
  }

  @override
  String get edit => '编辑';

  @override
  String get editDeviceAnnotations => '备注和颜色标签';

  @override
  String get editMapping => '编辑端口映射';

  @override
  String get editMappingText => '编辑映射文本';

  @override
  String get editText => '编辑文本';

  @override
  String get email => '邮箱';

  @override
  String get emailAddress => '电子邮箱';

  @override
  String get emailAddressDoesNotMatch => '邮箱地址不匹配';

  @override
  String emailChangeCooldown(Object remaining) {
    return '邮箱每24小时最多更换一次，请在$remaining后重试';
  }

  @override
  String get emailChangeLimit => '邮箱每24小时最多更换一次，请稍后再试';

  @override
  String get emailNotLinked => '未绑定邮箱';

  @override
  String get emailVerificationCode => '邮箱验证码';

  @override
  String get emailCodeSpamHint => '若未收到验证码邮件，请检查垃圾箱。';

  @override
  String get enable2Fa => '开启2FA';

  @override
  String get enableClipboardFilePastingByDefault => '默认开启剪贴板文件粘贴';

  @override
  String get enableFixedSecurityCode => '启用固定安全代码';

  @override
  String enableGamepadMapping(Object mapping) {
    return '启用映射$mapping';
  }

  @override
  String get enableInput => '启用输入';

  @override
  String get enableMicrophoneMayPlayOnHost => '开启麦克风（可能在被控端播放）';

  @override
  String get enablePrivacyScreen => '开启隐私屏';

  @override
  String get enableSharedClipboardByDefault => '默认开启共享剪贴板';

  @override
  String get enableTargetFileTransfer =>
      '请在目标设备上开启独立文件传输。若已开启，请确认目标设备和服务器支持在关闭远程控制时传输文件。';

  @override
  String get enableWindowsFileTransfer =>
      '目标设备未开启独立文件传输，请在目标 Windows 的「设置 → 独立文件传输」中开启。';

  @override
  String get encoderMode => '编码器模式';

  @override
  String get encodingScaleHint => '仅限制串流编码尺寸上限，超出时等比缩小，不会改变显示器物理分辨率';

  @override
  String get encodingSizeHint => '串流编码尺寸上限，超出时等比缩小，不会修改远端显示器分辨率';

  @override
  String get encryptedTransport => '加密传输';

  @override
  String get encryptionScopeHint => '此设置影响未要求强制加密的主服务。其他会话仍会加密。';

  @override
  String get engineIsnTReady => '引擎未就绪';

  @override
  String get enter065535 => '请输入 0–65535';

  @override
  String get enter6DigitCode => '请输入6位数字验证码';

  @override
  String get enterAFolderOrApplicationPathExeApp => '输入文件夹或应用路径（.exe、.app）';

  @override
  String get enterANameAValidHostAndPorts => '填写名称、有效的目标地址和 1～65535 范围内的端口。';

  @override
  String get enterAValidEmailAddress => '请输入有效的邮箱';

  @override
  String get enterAnAbsoluteLocalFolderPath => '请输入本机绝对目录路径';

  @override
  String get enterAnotherDeviceS9DigitId => '请输入其他设备的 9 位设备ID';

  @override
  String get enterAtLeast8Characters => '请输入至少8位密码';

  @override
  String get enterDeviceId => '请输入设备ID';

  @override
  String get enterEmailAddress => '请输入邮箱地址';

  @override
  String enterFpsRange(Object min, Object max) {
    return '请输入$min–$max FPS';
  }

  @override
  String get enterLoginKeyStartingWithOsmk => '输入osmk_开头的登录密钥';

  @override
  String get enterPassword => '请输入密码';

  @override
  String enterRangeFromOne(Object max) {
    return '请输入 1–$max';
  }

  @override
  String get enterRecoveryEmail => '请输入保密邮箱';

  @override
  String get enterText => '输入文本';

  @override
  String get enterTextLabel => '输入文本…';

  @override
  String get enterThe6DigitEmailCode => '请输入6位邮箱验证码';

  @override
  String get enterTheCodeFromYourAuthenticator => '输入验证器中显示的验证码';

  @override
  String get enterYourLoginKey => '请输入登录密钥';

  @override
  String get escReleasesTheMouse => 'Esc 释放鼠标';

  @override
  String get establishingADirectConnection => '正在建立网络直连';

  @override
  String get exitFullscreen => '退出全屏';

  @override
  String get exitPrivacyModeShortcut => '本机按 ⌃⌥⇧P 可退出隐私屏并断开连接。';

  @override
  String get extendThisScreen => '作为本机扩展屏';

  @override
  String get extendedDisplay => '扩展显示器';

  @override
  String get extendedDisplayChange => '更改';

  @override
  String get extendedDisplaySameAccount => '无线扩展显示器仅支持同一账号下的设备使用';

  @override
  String get externalQr => ' · 外部扫码';

  @override
  String get failedToInitializeTheTransport => '网络传输初始化失败';

  @override
  String get failedToInitializeTheVideoCanvas => '视频渲染画布初始化失败';

  @override
  String get failedToStartTheDecoder => '解码会话启动失败';

  @override
  String get fileAccess => '文件访问';

  @override
  String get fileAccessRevoked => '文件传输授权已撤销';

  @override
  String get fileAlreadyExistsChooseAnotherLocalFolder => '本机已有同名文件，请先选择其它目录。';

  @override
  String get fileChangedBeforeTransfer => '文件在传输前发生变化';

  @override
  String get fileChannelConnected => '文件通道已连接';

  @override
  String get fileChannelDisconnected => '文件通道已断开';

  @override
  String get fileDirectConnectionFailed => '无法建立 P2P 直连。文件传输仅支持 P2P。';

  @override
  String get fileOperationTimedOut => '等待文件操作超时';

  @override
  String get fileProviderSettingsHint => '在「登录项与扩展」中启用 Osmium 文件提供程序以使用访达原生进度。';

  @override
  String get fileReadyToPaste => '文件已准备好粘贴';

  @override
  String get fileSaveConflict => '无法保存文件，目标已存在或磁盘不可用';

  @override
  String get fileTooLarge => '文件过大';

  @override
  String get fileTransfer => '文件传输';

  @override
  String get fileTransferComplete => '文件传输完成';

  @override
  String get fileTransferDisconnected => '文件传输连接已断开';

  @override
  String get fileTransferFailed => '文件传输失败';

  @override
  String fileTransferTitle(Object device) {
    return '文件传输 · $device';
  }

  @override
  String get fixedCodeLengthHint => '固定安全代码至少需要4位字符';

  @override
  String get fixedFrameRate => '固定帧率传输';

  @override
  String get fixedSecurityCode => '使用固定安全代码';

  @override
  String get fixedSecurityCodeLabel => '固定安全代码';

  @override
  String get folderPath => '目录路径';

  @override
  String get folderUnavailable => '目录不可用';

  @override
  String get frameRateLimit => '帧率上限';

  @override
  String get fullControl => '键鼠可控';

  @override
  String get fullscreen => '全屏';

  @override
  String get fullscreenLabel => '全屏视图';

  @override
  String gamepadBindingAssigned(Object button, Object target) {
    return '已将 [$button] 绑定到$target';
  }

  @override
  String gamepadBindingCleared(Object button) {
    return '已清除 [$button] 的绑定';
  }

  @override
  String gamepadListening(Object button) {
    return '正在监听 [$button] — 请按下物理手柄按键或拨动摇杆...';
  }

  @override
  String get gamepadMapper => '手柄映射';

  @override
  String get gamepadTestHint => '点击手柄图中的任意按键或摇杆即可开始自定义映射';

  @override
  String get general => '常规';

  @override
  String get generate => '随机生成';

  @override
  String get generatedMapping => '映射配置预览';

  @override
  String get grantAccess => '去授权';

  @override
  String get grantFileAccess => '授权文件访问';

  @override
  String get grantMicrophoneAccess => '请授予麦克风权限';

  @override
  String get granted => '已授权';

  @override
  String get guide => 'Guide主页键';

  @override
  String get hardwareEncoderUnavailable => '被控端硬件编码不可用，请改用自动编码或检查显卡驱动';

  @override
  String get hardwareEncoding => '硬件编码';

  @override
  String get hdrStreaming => 'HDR 串流';

  @override
  String get hdrStreamingHint => '被控端开启 HDR 时启用 10-bit PQ 串流并自动色调映射';

  @override
  String get hideCode => '隐藏验证码';

  @override
  String get hidePerformanceStats => '隐藏性能统计';

  @override
  String get holdStartForGamepadMouse => '长按 Start 键启用手柄鼠标';

  @override
  String hostCodecUnsupported(Object codec) {
    return '被控端不支持当前 $codec 编码模式';
  }

  @override
  String get hostControllerOnly => '仅被控端 → 主控端';

  @override
  String get hostDirectVideoUdpPacketSize => '被控端直连视频 UDP 包大小';

  @override
  String hostEncoderInitFailed(Object codec) {
    return '被控端 $codec 视频编码器初始化失败';
  }

  @override
  String get hostEncoderStopped => '被控端视频编码已停止响应，已结束本次连接，请重新连接';

  @override
  String hostEncoderUnavailable(Object codec) {
    return '被控端不支持或无法启动 $codec 硬件编码，请切换编码格式或改用自动编码';
  }

  @override
  String get hostEncryptionMismatch => '加密传输设置不一致，需被控端与主控端同时开启或关闭';

  @override
  String get hostEndedTheSession => '被控端已主动断开连接';

  @override
  String get hostEngineUnavailable => '受控引擎不可用。';

  @override
  String get hostPermissionsExpired => '受控权限已失效，请点击「授权远程连接」。';

  @override
  String get hostScreenCaptureInitializationFailed => '被控端屏幕采集初始化失败';

  @override
  String get hostTimedOut => '主机响应超时';

  @override
  String get hostTransferPermissionHint => '目标设备未开启独立文件传输，请在目标设备的设置中检查授权。';

  @override
  String get hostVideoEncoderInitializationFailed => '被控端视频编码器初始化失败';

  @override
  String get hostVirtualAudioDriverIsUnavailable => '被控端虚拟音频驱动未就绪，无法启用';

  @override
  String get hostingRequiresMacos123OrLater => '受控需要 macOS 12.3 或更新版本。';

  @override
  String get imagesMustBe20MbOrSmaller => '图片不得超过 20 MB';

  @override
  String get inProgress => '进行中';

  @override
  String get inReview => '审核中';

  @override
  String get inUse => '被控中';

  @override
  String get incoming => '被控';

  @override
  String get incomingConnectionAlerts => '被控连接提醒';

  @override
  String incomingConnectionPrompt(
    Object device,
    Object deviceId,
    Object action,
    Object ip,
  ) {
    return '设备 \"$device\" - $deviceId请求$action。\n来源IP: $ip\n\n是否允许建立连接？';
  }

  @override
  String get incomingRemoteControlRequest => '收到远程控制请求';

  @override
  String get incompatibleRemoteVersions => '两台设备的Osmium版本不兼容，请更新两端的Osmium后重试。';

  @override
  String get incorrect2FaCodePleaseTryAgain => '动态验证码不正确，请重试';

  @override
  String get incorrectAccessCode => '远控代码不正确，对方拒绝接入';

  @override
  String get incorrectCode => '验证码不正确';

  @override
  String get incorrectEmailOrPassword => '邮箱或密码错误';

  @override
  String get inputControlNotAllowed => '目标设备尚未授权键鼠控制';

  @override
  String get interfaceLanguage => '界面语言';

  @override
  String get invalidAccessCode => '访问码无效';

  @override
  String get invalidAuthorizationSession => '无效的授权会话';

  @override
  String get invalidDeviceId => '目标设备识别码无效';

  @override
  String get invalidOrRevokedLoginKey => '登录密钥无效或已移除';

  @override
  String get invalidQrSession => '无效的扫码会话';

  @override
  String get invalidResumeRequest => '无效的续传请求';

  @override
  String get invalidServerAddress => '请输入有效的服务器地址，或留空使用默认官方服。';

  @override
  String get invalidSessionOrAccessDenied => '登录状态无效或无权操作该设备';

  @override
  String get invalidSignInQrCode => '登录二维码不存在或已失效';

  @override
  String invertedAxis(Object axis) {
    return '$axis（反向）';
  }

  @override
  String get inviting => '邀请中…';

  @override
  String itemCount(Object count) {
    return '$count 个项目';
  }

  @override
  String get keyGenerationFailed => '密钥生成失败';

  @override
  String get keyNegotiationFailed => '密钥协商失败';

  @override
  String get keyboardAndMouse => '键鼠控制';

  @override
  String get keyboardMousePermissionHint => '请在系统弹窗中同时允许键盘和鼠标控制。';

  @override
  String get lanAddress => '电脑的局域网IPv4地址';

  @override
  String get lanAllow => '配对码一致，允许配对';

  @override
  String get lanAllowControl => '允许局域网设备控制本机';

  @override
  String get lanAuthorized => '已授权的主控设备';

  @override
  String get lanBusy => '设备忙，请稍后重试。';

  @override
  String get lanPairingRateLimited => '配对请求过于频繁，请稍后重试。';

  @override
  String get lanInvalidPairingCode => '配对二维码已失效，请重新扫描电脑上显示的二维码。';

  @override
  String get lanConnected => '局域网已连接';

  @override
  String get lanConnecting => '正在建立局域网直连';

  @override
  String get lanControlHint => '开启后，附近设备可请求配对。核对配对码并允许后才能连接。';

  @override
  String get lanDenied => '配对或连接已取消。';

  @override
  String get lanDirectHint => '未发现，可尝试直连';

  @override
  String get lanDisconnected => '局域网连接已断开';

  @override
  String get lanEnableHostFirst => '请先开启本机远程控制并完成系统授权。';

  @override
  String get lanForgetHint => '下次连接需要重新配对。';

  @override
  String get lanFull => '配对列表已满，请移除不再使用的设备。';

  @override
  String get lanHostOnly => '仅允许控制本机';

  @override
  String get lanShowPairingQr => '手机扫码配对';

  @override
  String get lanHidePairingQr => '收起二维码';

  @override
  String get lanPairingQrHint =>
      '用同一局域网内的手机打开Osmium扫一扫。扫码即授权配对，请仅向可信设备展示。二维码每分钟刷新，使用一次或收起后失效。';

  @override
  String get lanPairingQrNoNetwork => '未找到可用的局域网IPv4地址，请连接局域网。';

  @override
  String get lanIdentityMismatch => '设备证书不匹配，请核实对方设备身份。';

  @override
  String get lanIncoming => '收到局域网配对请求';

  @override
  String get lanIncomingHint => '配对后，此设备可通过局域网访问本机。仅当主控端显示相同的配对码时才允许。';

  @override
  String get lanInvalidAddress => '请使用同一局域网内的IPv4地址，端口范围为1024至65535。';

  @override
  String get lanMedia => '无法建立加密的局域网串流。';

  @override
  String get lanNearbyAndPaired => '附近和已配对的电脑';

  @override
  String get lanNoPeers => '未发现电脑，请在对方电脑上开启局域网控制，或手动输入局域网地址。';

  @override
  String get lanNotPaired => '未配对';

  @override
  String get lanPair => '配对';

  @override
  String get lanPairClosed => '请在旧版被控电脑上允许新设备配对，或更新客户端。';

  @override
  String get lanPort => '端口';

  @override
  String get lanProbe => '探测';

  @override
  String get lanReject => '取消配对';

  @override
  String get lanRevoke => '撤销授权';

  @override
  String get lanRevoked => '设备未授权，请移除旧配对后重新配对。';

  @override
  String get lanSaved => '已配对';

  @override
  String get lanScanning => '正在探测';

  @override
  String get lanSearch => '重新探测';

  @override
  String get lanSearchFailed => '搜索失败。请检查本地网络权限和网络连接。';

  @override
  String get lanStorage => '无法读取或保存配对信息，请检查系统密钥存储。';

  @override
  String get lanSuccess => '配对成功';

  @override
  String get lanTimeout => '局域网请求超时。';

  @override
  String get lanUnavailable => '连接失败，请检查本地网络权限和对方的局域网设置。';

  @override
  String get lanVerify => '等待电脑确认配对';

  @override
  String get lanVerifyHint => '请在被控电脑上核对配对码并允许。配对码不一致时请取消。';

  @override
  String get lanVerifying => '正在验证局域网设备';

  @override
  String get lanWaiting => '正在等待已配对设备回到局域网…';

  @override
  String get languageName => '简体中文';

  @override
  String get languageSystem => '跟随系统';

  @override
  String largeFolderLimit(Object count) {
    return '目录较大，最多显示 $count 项';
  }

  @override
  String get lastActiveTime => '最近活跃时间';

  @override
  String get lastLoginIp => '最近登录IP';

  @override
  String get launchAtStartup => '开机自动启动';

  @override
  String get launchAtStartupDescription => '登录系统后自动启动 Osmium。';

  @override
  String get launchExitedEarly => '程序启动后已提前退出，未检测到前台窗口';

  @override
  String get launchLocally => '直接在本机启动';

  @override
  String get launchRemoteControl => '启动并远程控制';

  @override
  String get launchTargetNotFound => '目标目录中未找到有效的可执行二进制文件';

  @override
  String get launchVerifying => '正在校验目标设备在线状态、权限与程序目录…';

  @override
  String get launchWaitingForWindow => '校验通过，正在启动程序并等待窗口抵达前台…';

  @override
  String get launchWindowTimeout => '等待程序窗口抵达前台超时，请检查目标计算机状态';

  @override
  String launchingApp(Object app) {
    return '正在启动$app';
  }

  @override
  String get layoutExchangeMore => '下一页';

  @override
  String get layoutExchangePrevious => '上一页';

  @override
  String get layoutIconRejectedBody =>
      '你提交的按键方案图标未通过审核，本次更改未发布。请在发布记录中更换符合社区规范的图标后重新提交。';

  @override
  String get layoutIconRejectedTitle => '按键方案图标未通过审核';

  @override
  String get layoutShareMessageTitle => '收到新的键位方案';

  @override
  String get layoutShareSender => '分享者';

  @override
  String get leftBumperLb => 'LB左肩键';

  @override
  String get leftStickClickL3 => 'L3左摇杆按下';

  @override
  String get leftStickXAxis => '左摇杆X轴';

  @override
  String get leftStickYAxis => '左摇杆Y轴';

  @override
  String get leftTriggerLt => 'LT左扳机';

  @override
  String get light => '浅色';

  @override
  String get limitFrameRateAndBitrate => '限制帧率和码率';

  @override
  String get link => '绑定';

  @override
  String get linkEmail => '绑定邮箱';

  @override
  String get linkEmailAndPasswordHint => '请先绑定邮箱并设置登录密码后再进行此操作';

  @override
  String get linked => '已绑定';

  @override
  String get linkedAccountsLoadFailed => '暂未能获取第三方平台绑定状态，请稍后重试';

  @override
  String get linkingIncomplete => '绑定未完成';

  @override
  String linuxDecoderResolutionLimit(Object width, Object height) {
    return '原分辨率超过 Linux 解码上限，已按 $width×$height 请求串流';
  }

  @override
  String get linuxDisplayRequirements =>
      '当前桌面缺少远程控制支持。请使用 X11 或支持远程控制门户的 Wayland 桌面。';

  @override
  String loadMoreCount(Object count) {
    return '加载更多（已显示 $count 项）';
  }

  @override
  String get loadingApps => '正在加载程序列表…';

  @override
  String get loadingLinkedAccounts => '正在获取第三方平台绑定状态…';

  @override
  String get local => '本机';

  @override
  String localDeviceLabel(Object device) {
    return '$device（本机）';
  }

  @override
  String get localListenerClosed => '本地监听已关闭。';

  @override
  String get localListenerFailed => '本地监听失败。';

  @override
  String get localNetworkDevices => '局域网设备';

  @override
  String get localPort => '本地端口';

  @override
  String get localPortListenFailed => '无法监听本地端口，请检查端口是否已被占用。';

  @override
  String get lock => '锁定';

  @override
  String get lockAccount => '锁定账户';

  @override
  String get lockAppWindowWhileControlled => '被控期间锁定应用窗口';

  @override
  String get lockLabel => '锁屏';

  @override
  String get lockMouse => '锁定鼠标';

  @override
  String get lockOnDisconnectHint => '被控串流结束后锁定本机屏幕，需要 Osmium 的辅助功能权限。';

  @override
  String get lockScreenAfterAnIncomingStreamEnds => '串流结束后自动锁屏';

  @override
  String get locked => '已锁定';

  @override
  String get loggedInDevices => '已登录设备';

  @override
  String get loginHistoryPastYear => '近1年登录记录';

  @override
  String get loginKey => '登录密钥';

  @override
  String get loginPassword => '登录密码';

  @override
  String get loginPasswordAlreadySet => '当前账号已设置登录密码';

  @override
  String get manageBlacklist => '管理黑名单';

  @override
  String get manageKeys => '管理密钥';

  @override
  String get manualOnly => '仅手动刷新';

  @override
  String get mappingPairHint => '请用逗号分隔「输出:输入」，输出不能重复。';

  @override
  String get maximumCaptureFrameRate => '最大采集帧率';

  @override
  String get maximumCaptureResolution => '最大采集分辨率';

  @override
  String get maximumLimitOf10LoginKeysReached => '登录密钥数量已达上限（最多10个）';

  @override
  String get maximumQuickLaunchAppLimitReached100Apps =>
      '已达到快速启动程序数量上限（最多100个）';

  @override
  String get maximumVideoBitrate => '最大视频码率';

  @override
  String get menuStart => 'Menu菜单键';

  @override
  String get messageCenter => '消息中心';

  @override
  String get messageCenterDelete => '删除消息';

  @override
  String get messageCenterDeleteBody => '这条消息将从你的云端消息中心和所有已登录设备中移除，无法恢复。';

  @override
  String get messageCenterDeleteFailed => '未能删除消息，请刷新后重试。';

  @override
  String get messageCenterDeleteSignIn => '请先登录再删除消息。';

  @override
  String get messageCenterDeleteTitle => '永久删除这条消息？';

  @override
  String get messageCenterEmpty => '暂无消息';

  @override
  String get messageCenterLoadFailed => '消息加载失败，请重试。';

  @override
  String get messageCenterMarkAllRead => '一键已读';

  @override
  String get messageCenterMore => '加载更多';

  @override
  String get messageNoEmail => '未绑定邮箱';

  @override
  String get microphone => '麦克风';

  @override
  String get microphonePassthrough => '麦克风直通';

  @override
  String get min4Characters => '至少4位字符';

  @override
  String get missingLoginCredentials => '登录凭证缺失';

  @override
  String get missingSignInCredentialsPleaseTryAgain => '登录凭证缺失，请重试';

  @override
  String get more => '更多';

  @override
  String get mouseInput => '鼠标与操控';

  @override
  String get multiControllerSupport => '支持多手柄接入';

  @override
  String get muteHostFailed => '被控端静音切换失败，请重试';

  @override
  String get muteHostSpeakers => '静音被控端扬声器';

  @override
  String get muteHostSpeakersOnConnection => '连接时静音被控端扬声器';

  @override
  String get muteWhenUnfocused => '失焦静音';

  @override
  String get muted => '声音关闭';

  @override
  String get mutedLabel => '静音';

  @override
  String get myDevice => '本机设备';

  @override
  String get myDevices => '我的设备';

  @override
  String get name => '名称';

  @override
  String get navigationBack => '上一步';

  @override
  String get network => '网络';

  @override
  String get networkOsd => '网络监测浮层';

  @override
  String get networkOsdLarge => '大';

  @override
  String get networkOsdMedium => '中';

  @override
  String get networkOsdSize => '网络浮层尺寸';

  @override
  String get networkOsdSmall => '小';

  @override
  String osdSignalProtocol(String protocol) {
    return '信令$protocol';
  }

  @override
  String osdRelayProtocol(String protocol) {
    return '中继$protocol';
  }

  @override
  String get networkOsdTitle => '网络';

  @override
  String osdLossPercent(Object percent) {
    return '丢包 $percent%';
  }

  @override
  String get osdPositionLocked => '锁定浮层位置';

  @override
  String get osdPositionReset => '重置浮层位置';

  @override
  String get performanceOverlay => '性能浮层';

  @override
  String get networkAdapterWakeEnvironment => '网卡与唤醒环境';

  @override
  String networkException(Object error) {
    return '网络连接失败: $error';
  }

  @override
  String get networkInterrupted => '网络连接已中断';

  @override
  String get networkReconnecting => '网络已中断，正在重新连接…';

  @override
  String get newLoginKey => '新建登录密钥';

  @override
  String get newPassword => '新密码';

  @override
  String get newPasswordLabel => '设置新密码';

  @override
  String newVersionAvailable(Object version) {
    return '发现新版本 $version';
  }

  @override
  String get noAccountFoundForThisEmailAddress => '未找到该邮箱对应的账户';

  @override
  String get noAppsAddedYet => '尚未添加任何程序';

  @override
  String get noControllerDetected => '未检测到手柄';

  @override
  String get noDisplaysAvailable => '暂无可用扩展屏设备';

  @override
  String get noDownloadLinkAvailable => '当前没有可用的下载链接。';

  @override
  String get noFoldersAvailable => '当前没有可用目录。';

  @override
  String get noLoginKeys => '暂无登录密钥';

  @override
  String get noLoginRecordsInThePastYear => '最近1年内暂无登录记录';

  @override
  String get noRecentConnections => '暂无历史连接记录';

  @override
  String get noRecoveryEmailSet => '未设置保密邮箱';

  @override
  String get noRemoteControlRecordsInThePastYear => '最近1年内暂无远控记录';

  @override
  String get noVideoReceived => '未收到串流画面，请检查网络或切换视频编码后重试';

  @override
  String get notConnectedToSignalingYetTryAgainShortly => '尚未连接到信令服务器，请稍候重试';

  @override
  String get notGranted => '未授权';

  @override
  String get notLinked => '未绑定';

  @override
  String get notSet => '未设置';

  @override
  String get notSignedIn => '尚未登录账户';

  @override
  String get notSignedInLabel => '未登录';

  @override
  String noteCharacterLimit(Object max) {
    return '备注最多$max个字符';
  }

  @override
  String get off => '关闭';

  @override
  String get offLabel => '已关闭';

  @override
  String get offline => '离线';

  @override
  String get onStartupAndAfterSessions => '每次启动及会话结束后刷新';

  @override
  String get onTheMacHostChooseAFolderUnder =>
      '目标设备未授权独立文件传输，请在目标 Mac 的「采集与安全 → 文件访问」中选择目录，并启用独立文件传输。';

  @override
  String get online => '在线';

  @override
  String get onlyRegularFilesCanBeUploaded => '只能上传普通文件';

  @override
  String get open => '打开';

  @override
  String get openLabel => '进入';

  @override
  String get openRemoteAssist => '打开远程协助';

  @override
  String get openSystemSettings => '打开系统设置';

  @override
  String get openVerificationPage => '打开验证页面';

  @override
  String get operatingSystem => '操作系统';

  @override
  String get operationFailed => '操作失败';

  @override
  String get option0ForAuto => '0：自动';

  @override
  String get option2FaSessionExpiredPleaseSignInAgain => '两步验证已超时，请重新登录';

  @override
  String get option6DigitCode => '动态验证码';

  @override
  String get option6DigitVerificationCode => '6位数字验证码';

  @override
  String get orContinueWith => '其他登录方式';

  @override
  String get outgoing => '主控';

  @override
  String get p2PDirect => 'P2P直连';

  @override
  String get parentFolder => '上一级目录';

  @override
  String get partialFileExpired => '临时文件已过期';

  @override
  String get partnerDeviceId => '伙伴的设备ID';

  @override
  String get password => '账户密码';

  @override
  String get passwordLabel => '验证密码';

  @override
  String get passwordMatchesAccount => '密码不能与用户名或邮箱相同';

  @override
  String get passwordMustBeBetween8And128Characters => '密码长度需在8至128位之间';

  @override
  String passwordResetCooldown(Object remaining) {
    return '密码每24小时最多重置一次，请在$remaining后重试';
  }

  @override
  String get passwordResetFailed => '重置密码失败';

  @override
  String get passwordResetLimit => '密码每24小时最多重置一次，请稍后再试';

  @override
  String get passwordResetSuccess => '密码重置成功，请使用新密码登录';

  @override
  String get passwordsDoNotMatch => '两次密码输入不一致';

  @override
  String get passwordsDoNotMatchLabel => '两次输入的密码不一致';

  @override
  String get pasteFilesInFinder => '访达文件粘贴';

  @override
  String get peerResponseTimeout => '等待被控端确认超时';

  @override
  String get permanentlyDeleteAccount => '永久注销账户？';

  @override
  String get physicalKeyboardShortcutsEnabled => '已开启';

  @override
  String get pickExecutable => '该目录包含多个可执行程序，请选择要启动的程序';

  @override
  String get playHostAudio => '播放被控端声音';

  @override
  String get playMicrophoneAudioOnHost => '在被控端播放麦克风';

  @override
  String get pleaseEnterAValidEmailAddress => '请输入有效的电子邮箱地址';

  @override
  String get pleaseEnterAValidUsername => '请输入有效的用户名称';

  @override
  String get pleaseEnterThe6DigitAuthenticatorCode => '请输入6位数字动态验证码';

  @override
  String get pleaseLinkAnEmailAddressFirst => '请先绑定邮箱';

  @override
  String portAccessPrompt(Object device, Object target) {
    return '设备「$device」请求通过本机访问 $target。';
  }

  @override
  String get portEnabled => '已启用';

  @override
  String get portMapping => '端口映射';

  @override
  String get portMappingRequirements => '需要已加密、可控制的远程会话才能启用映射。';

  @override
  String get portMappingUnavailable => '被控端暂时无法启用此映射。';

  @override
  String get portMappingUnsupported => '对端不支持端口映射，或当前传输通道不可用。';

  @override
  String get portPending => '等待确认';

  @override
  String get portRuleAlreadyExists => '此设备已有使用该本地端口的规则。';

  @override
  String get powerCommandRateLimit => '电源操作过于频繁，请稍候几秒后再试';

  @override
  String get powerRestart => '远程重启';

  @override
  String get powerTargetOffline => '目标电脑当前离线，无法执行关机或重启';

  @override
  String get preferredDisplay => '首选显示器';

  @override
  String get preparingFileTransfer => '正在准备文件传输…';

  @override
  String get preparingRemoteConnection => '正在准备远程连接…';

  @override
  String get preventSleepWhileStreaming => '串流时防止睡眠';

  @override
  String nativeDisplayResolution(
    Object width,
    Object height,
    Object refreshRate,
  ) {
    return '原生 $width×$height @ ${refreshRate}Hz';
  }

  @override
  String get primary => ' (主)';

  @override
  String get primaryDisplay => '主显示器';

  @override
  String get privacyScreen => '隐私屏';

  @override
  String get privacyScreenWallpaper => '隐私屏壁纸';

  @override
  String get probingForADirectConnection => '正在探测网络直连';

  @override
  String get profileSecurity => '个人资料与安全';

  @override
  String get profileUpdated => '个人资料已更新';

  @override
  String get qr => ' · 扫码';

  @override
  String get qrCodeExpired => '二维码已失效';

  @override
  String get qrCodeExpiredLabel => '二维码已过期，请在电脑端刷新后重扫';

  @override
  String get qrCodeSignIn => '扫码登录';

  @override
  String get qrCodeSignatureCheckFailed => '二维码签名校验失败';

  @override
  String get qrSignInFailedRefreshTheCode => '扫码登录失败，请刷新二维码';

  @override
  String get qrSignInHint => '请确保同一账号下的手机或平板已打开 Osmium 并处于在线状态。';

  @override
  String get qrSignInLocked => '账号已锁定，无法授权扫码登录';

  @override
  String get quality => '画质';

  @override
  String get quickLaunch => '快速启动';

  @override
  String get quickLaunchFailed => '启动失败，请检查网络与目标计算机状态后重试';

  @override
  String get quickLaunchIsDisabledOnTheTargetComputer => '目标计算机未开启快速启动功能';

  @override
  String get quickLaunchNoDevices =>
      '当前没有在线且已开启快速启动功能的同账户计算机。你可以先开启上方允许快速启动程序开关，或在其他电脑的设置中开启。';

  @override
  String get quickLaunchSignIn => '请先登录同一账户后再使用快速启动';

  @override
  String get reEnterPassword => '请再次输入密码';

  @override
  String get received => '已接收';

  @override
  String receivedFilesCount(Object count) {
    return '已接收$count个文件';
  }

  @override
  String get receiverFailedToSaveFile => '接收端未能保存文件';

  @override
  String get recentConnections => '最近连接';

  @override
  String recommendedBitrate(Object mbps) {
    return '推荐$mbps Mbps';
  }

  @override
  String reconnectCooldown(Object seconds) {
    return '操作过于频繁，请等待$seconds秒后再试';
  }

  @override
  String get reconnectDevice => '重新连接设备';

  @override
  String get recoveryEmail => '保密邮箱';

  @override
  String get recoveryEmailChangeLimit => '保密邮箱每24小时仅可修改一次';

  @override
  String get recoveryEmailCode => '恢复邮箱验证码';

  @override
  String get recoveryEmailMustDifferFromPrimaryEmail => '保密邮箱不能与主邮箱相同';

  @override
  String recoveryEmailRetry(Object remaining) {
    return '请在$remaining后再修改保密邮箱';
  }

  @override
  String get reduceProbeTrafficHint => '路由器易断流或卡顿时开启，降低 P2P 探测并发';

  @override
  String get refresh => '刷新';

  @override
  String get refreshCode => '刷新验证码';

  @override
  String get refreshDevicesAfterFailure => '操作失败，请刷新设备列表后重试。';

  @override
  String get refreshFolder => '刷新目录';

  @override
  String get refreshLabel => '刷新二维码';

  @override
  String get refreshRemoteFolderHint => '远程目录已改变或列表无效，请刷新';

  @override
  String get refreshingSignInState => '正在刷新登录状态';

  @override
  String get registerSignIn => '完成注册并登录';

  @override
  String get relay => '中继';

  @override
  String relayQueuePosition(Object position, Object total) {
    return '中继满载，排队第 $position 位，共 $total 人';
  }

  @override
  String get releaseMouse => '释放鼠标';

  @override
  String get rememberRemoteAccessPermission => '记住远程控制授权';

  @override
  String get remoteAccessUnavailableCheckAgain => '远程控制暂不可用，请重新检查。';

  @override
  String get remoteAssist => '远程协助';

  @override
  String get remoteClipboardUnchanged => '未发送到远端剪贴板';

  @override
  String remoteCommandSent(Object command) {
    return '已发送$command指令';
  }

  @override
  String get remoteControl => '远程控制';

  @override
  String get remoteControlBlacklist => '远控黑名单';

  @override
  String get remoteControlDisabled => '目标计算机未允许远程控制';

  @override
  String get remoteDevice => '远程设备';

  @override
  String get remoteDirectoryMissing => '目标计算机上不存在该目录，请检查路径是否正确';

  @override
  String get remoteFileLimitReached => '远程文件列表已达显示上限';

  @override
  String get remoteHistoryPastYear => '近1年远控记录';

  @override
  String remotePermissionsRequired(Object count, Object permissions) {
    return '授权远程连接（还需 $count 项权限 · $permissions）';
  }

  @override
  String get remotePower => '远程开关机';

  @override
  String get remotePowerActionFailed => '远程电源操作失败';

  @override
  String get remotePowerCanTBeAppliedToThisDevice => '无法对当前设备执行远程电源操作';

  @override
  String get remotePowerDisabled => '目标电脑未开启远程开关机功能';

  @override
  String remotePowerFailure(Object reason) {
    return '远程电源操作失败($reason)';
  }

  @override
  String get remotePowerLocked => '账号已锁定，无法执行远程电源操作';

  @override
  String get remotePowerSameAccount => '仅支持对同账户电脑设备执行远程电源操作';

  @override
  String get remotePowerSignIn => '请先登录同一账户后再执行远程电源操作';

  @override
  String get remotePowerUnsupported => '目标设备暂不支持远程开关机，或尚未获取到网卡MAC地址';

  @override
  String get remoteUpdate => '远程更新';

  @override
  String get remoteUpdateBusy => '目标设备正在使用中，请等设备空闲后重试。';

  @override
  String get remoteUpdateCurrent => '目标设备已是最新可用版本。';

  @override
  String get remoteUpdateFailed => '未能启动远程更新，请稍后重试。';

  @override
  String remoteUpdatePrompt(Object device) {
    return '让$device检查并安装最新可用版本？更新期间，该设备会暂时离线。';
  }

  @override
  String get remoteUpdateStarted => '目标设备已启动更新。';

  @override
  String get remoteUpdateUnavailable => '目标设备已离线或暂不支持远程更新。';

  @override
  String get remoteUpdateUnconfirmed => '未收到目标设备的确认，请稍后查看设备状态。';

  @override
  String get remoteUser => '远控用户';

  @override
  String get remoteWakeNotes => '远程开机使用说明';

  @override
  String get removalFailed => '移除失败';

  @override
  String get remove2Fa => '移除2FA';

  @override
  String get removeDevice => '移除设备';

  @override
  String get removeFromBlocklist => '从黑名单中移除？';

  @override
  String removeItemPrompt(Object name) {
    return '移除「$name」？';
  }

  @override
  String get removeQuickLaunchApp => '删除快速启动项';

  @override
  String removeQuickLaunchPrompt(Object app) {
    return '确定要移除$app吗？该操作不会删除目标计算机上的程序文件。';
  }

  @override
  String get removeRecoveryEmail => '移除恢复邮箱？';

  @override
  String get rename => '重命名';

  @override
  String get renameDevice => '重命名设备';

  @override
  String get renameFailed => '重命名失败';

  @override
  String requestFailure(Object reason) {
    return '请求失败($reason)';
  }

  @override
  String get requestingCloudRelay => '正在申请云端中继';

  @override
  String get resend => '重新发送';

  @override
  String get resetPassword => '找回与重置密码';

  @override
  String get resetPasswordLabel => '确认重置密码';

  @override
  String get resetToBlack => '恢复黑屏';

  @override
  String get resetToStandardControllerLayout => '已恢复标准手柄默认布局';

  @override
  String get resolution => '分辨率';

  @override
  String get resolutionLimitHint => '超过 Linux 解码上限，请将总像素数降至 16,777,216 以内';

  @override
  String get restart => '重启';

  @override
  String restartCommandSent(Object device, Object seconds) {
    return '已向「$device」发送远程重启指令，目标电脑将在约$seconds秒后重启。';
  }

  @override
  String get restore => '恢复';

  @override
  String get restoreAccessibilityHint => '自动锁屏暂不可用，请恢复 Osmium 的辅助功能权限。';

  @override
  String get restoreDefaults => '恢复默认布局';

  @override
  String get restoreHostSpeakers => '恢复被控端扬声器';

  @override
  String get restoreTheDefaultLayout => '恢复默认布局？';

  @override
  String resumeConnectionTo(Object target) {
    return '恢复上次中断的连接 - $target';
  }

  @override
  String get resumeEnterCode => '请重新输入远控代码';

  @override
  String get resumeTransferFailed => '无法继续上次的传输';

  @override
  String get reuseHostPermissions => '再次开启远程控制时尝试复用系统授权';

  @override
  String get reverseControlPrompt => '无法连接到本机当前的主控设备，请先断开该会话。';

  @override
  String get reverseScrollDirection => '反转鼠标滚轮';

  @override
  String get revoke => '撤销';

  @override
  String get revokeLoginKey => '撤销登录密钥？';

  @override
  String get rightBumperRb => 'RB右肩键';

  @override
  String get rightStickClickR3 => 'R3右摇杆按下';

  @override
  String get rightStickXAxis => '右摇杆X轴';

  @override
  String get rightStickYAxis => '右摇杆Y轴';

  @override
  String get rightTriggerRt => 'RT右扳机';

  @override
  String get sameAccount => '同账号';

  @override
  String get sameAccountControlOnly => '仅限登录同一账户的设备可操作目标计算机';

  @override
  String get saveLoginKey => '保存登录密钥';

  @override
  String get scanWithOsmiumMobileApp => '请使用手机端Osmium扫码';

  @override
  String get scannedCompleteVerificationOnPhone => '已扫码，请在手机端完成安全验证';

  @override
  String get screenCaptureTimedOut => '屏幕采集超时。';

  @override
  String get screenLockFailed => '未能自动锁屏，请检查 Osmium 的辅助功能权限。';

  @override
  String get screenLocked => '当前已锁屏';

  @override
  String get screenRecording => '屏幕录制';

  @override
  String get screenRecordingPermissionHint => '请先在系统设置中授予 Osmium 屏幕录制权限';

  @override
  String get screenRecordingSettingsHint => '请在「系统设置」的「录屏与系统录音」中允许Osmium录屏。';

  @override
  String get screenSharing => '屏幕共享';

  @override
  String get screenSharingCancelled => '已取消共享授权。点击「授权远程连接」可以重新申请。';

  @override
  String get screenSharingFailed => '无法共享屏幕，请检查显示器连接、屏幕录制和辅助功能权限。';

  @override
  String get screenSharingStopped => '屏幕共享已中止，请检查授权或重新开启「允许远程控制」。';

  @override
  String screenSharingWith(Object controller) {
    return '正在共享屏幕 · $controller';
  }

  @override
  String get secureAccountHint => '为了保障设备安全，请先在「我的」中绑定邮箱并设置登录密码，完成后即可使用远程开关机功能';

  @override
  String get securityCheckCancelled => '已取消安全人机验证';

  @override
  String get securityVerification => '安全验证';

  @override
  String get selectPc => '选择计算机';

  @override
  String get sendClipboard => '发送剪贴板';

  @override
  String get sendCodeAndContinue => '发送验证码并继续';

  @override
  String get sendFile => '发送文件';

  @override
  String get sendInvite => '发送邀请';

  @override
  String get sent => '已发送';

  @override
  String get sentToRemoteClipboard => '已发送到远端剪贴板';

  @override
  String get serverUnreachableTitle => '无法连接服务器';

  @override
  String get serviceTemporarilyUnavailable => '服务暂不可用，请稍后重试';

  @override
  String get sessionAccount => '登录与账号';

  @override
  String get sessionActionsPaused => '本机正在受控，远程操作已暂停';

  @override
  String sessionConnected(Object device) {
    return '已连接 · $device';
  }

  @override
  String get sessionEncryptionMismatch => '加密设置不一致：主机和控制器必须同时启用或关闭加密传输';

  @override
  String get sessionEnded => '会话已结束';

  @override
  String get sessionExpiredPleaseSignInAgain => '登录状态已失效，请重新登录';

  @override
  String get sessionExpiredPleaseTryAgain => '验证已过期，请重试';

  @override
  String get sessionLoadFailed => '远控窗口未能取得连接资料，请关闭后重新连接。';

  @override
  String get sessionNoLongerActive => '远控已结束或控制方已变化，请查看当前会话。';

  @override
  String get sessionResponseTimeout => '未收到操作结果，请确认当前会话状态。';

  @override
  String get sessionStartUnavailable => '本机当前无法发起远程控制';

  @override
  String get sessionWindowAlreadyOpen => '该设备的远控窗口已打开';

  @override
  String get setEmail => '设置邮箱';

  @override
  String get setPassword => '设置密码';

  @override
  String get setRecoveryEmail => '设置恢复邮箱';

  @override
  String get setUpTwoStepVerification => '设置两步验证';

  @override
  String get settings => '设置';

  @override
  String shareDeviceCredentials(Object deviceId, Object accessCode) {
    return 'Osmium设备ID: $deviceId | 远控代码: $accessCode';
  }

  @override
  String get sharedFoldersHint =>
      '同账号设备可按系统权限浏览、上传和下载文件。手动开启后，即使关闭远程控制也可传输文件。关闭此开关会断开现有独立文件连接并阻止新连接。';

  @override
  String sharedLayoutDescription(Object layout) {
    return '对方向你分享了键位方案“$layout”。';
  }

  @override
  String get sharingThisPc => '本机被控中';

  @override
  String get showCode => '显示验证码';

  @override
  String get showMenuBarIcon => '在菜单栏显示图标';

  @override
  String get showNotificationOnConnection => '连接时显示系统通知';

  @override
  String get showPerformanceHudByDefault => '默认显示性能监控悬浮窗';

  @override
  String get showPerformanceStats => '显示性能统计';

  @override
  String get showSameAccountDevicesInSidebar => '在侧边栏显示同账户设备';

  @override
  String showSidebarItem(Object item) {
    return '$item 侧边栏显示';
  }

  @override
  String get showThisDeviceInSidebar => '在侧边栏显示本机设备';

  @override
  String get shutDown => '关机';

  @override
  String get shutDownLabel => '远程关机';

  @override
  String shutdownCommandSent(Object device, Object seconds) {
    return '已向「$device」发送远程关机指令，目标电脑将在约$seconds秒后关机。';
  }

  @override
  String get sidebar => '侧边栏显示';

  @override
  String get signIn => '前往登录';

  @override
  String get signInCancelled => '已取消本次扫码登录';

  @override
  String get signInFailed => '登录失败';

  @override
  String get signInLabel => '登录现有账户';

  @override
  String get signInMethodAlreadyLinked => '当前账号已绑定该平台';

  @override
  String get signInMethodUnavailable => '暂不支持该登录方式，请稍后再试或使用邮箱登录';

  @override
  String get signInNow => '立即登录';

  @override
  String get signInRequired => '请先登录账户';

  @override
  String get signInToInitiateRemoteControl => '请先登录后发起远程控制';

  @override
  String get signInToTheSameAccountToEnable => '请先登录同一账号，再开启文件传输';

  @override
  String get signInToTheSameAccountToUse => '需要登录同一账号后才能使用无线扩展显示器';

  @override
  String get signInToUseWirelessDisplays => '请先登录账户后再使用无线扩展显示器';

  @override
  String get signInToYourOsmiumAccountFirst => '请先登录Osmium账号';

  @override
  String get signInWasNotCompletedPleaseTryAgain => '登录授权未完成，请重试';

  @override
  String get signInWithLoginKey => '使用登录密钥登录';

  @override
  String get signInWithTheSameAccountOnMobile =>
      '请在30天内用同一账户打开手机端的我的-键位工坊-收件箱，或Windows端的键位模板-管理模板-收件箱。检查按键后点击确认接收。';

  @override
  String get signOut => '退出登录';

  @override
  String get signOutLabel => '退出设备';

  @override
  String get signOutOfThisAccount => '退出当前账户？';

  @override
  String signOutPrompt(Object account) {
    return '退出「$account」？';
  }

  @override
  String get signalingDisconnectedPleaseTryAgain => '信令连接已断开，请重试';

  @override
  String get signalingIsnTAvailableTryAgainShortly => '信令连接不可用，请稍后重试';

  @override
  String get signalingServer => '信令服务器';

  @override
  String get signalingServerDisconnected => '信令服务未连接';

  @override
  String get signalingUnavailable => '信令服务未连接，请检查网络后重试';

  @override
  String get signalingUnavailableTryAgain => '信令连接不可用，请重试';

  @override
  String get signedInAccountDevices => '同账户已登录设备';

  @override
  String get signingIn => '正在登录…';

  @override
  String get softwareEncoding => '软件编码';

  @override
  String get softwareUpdate => '软件更新';

  @override
  String get sourceFileChanged => '源文件已改变';

  @override
  String get sourceFileChangedRefreshAndTryAgain => '源文件已经改变，请刷新后重试';

  @override
  String get standaloneFileTransfer => '独立文件传输';

  @override
  String get standaloneTransfersRequireTheSameAccount => '独立文件传输只支持同账号设备';

  @override
  String get standardMode => '标准';

  @override
  String startFolder(Object path) {
    return '起始目录：$path';
  }

  @override
  String get startRemoteAssist => '开始远程协助';

  @override
  String get startRemoteControl => '开始远控';

  @override
  String get startViewing => '开始观看';

  @override
  String get startingHardwareLowLatencyDecoding => '正在启动硬件低延迟解码';

  @override
  String get startingVideoDecoder => '正在启动视频解码';

  @override
  String stepProgress(Object current, Object total) {
    return '步骤$current / $total';
  }

  @override
  String get streamAuthenticationFailed => '流媒体鉴权失败';

  @override
  String streamStats(Object lossPercent, Object decodeMillis) {
    return '丢包 $lossPercent%  ·  解码 $decodeMillis ms';
  }

  @override
  String get streamSystemAudio => '传输系统声音';

  @override
  String get streamWindowMode => '串流窗口模式';

  @override
  String get stunPort => 'STUN 端口';

  @override
  String get swapABAndXYFaceButtons => '交换手柄A/B与X/Y按键';

  @override
  String get smartMouseMode => '智能鼠标';

  @override
  String get swapMouseButtons => '交换鼠标左右键';

  @override
  String switchingDisplay(Object display) {
    return '正在切换显示器$display';
  }

  @override
  String get syncThisClipboard => '允许同步本机剪贴板';

  @override
  String get syncingClipboard => '正在同步剪贴板';

  @override
  String get systemScreenPickerHint => '请在系统弹窗中选择要共享的屏幕。';

  @override
  String get systemService => '无人值守系统服务';

  @override
  String get systemServiceActionFailed => '更新系统服务失败';

  @override
  String get systemServiceActive => '已安装';

  @override
  String get systemServiceCredentialHint => '请登录账号或启用固定安全码，以便开机登录前连接';

  @override
  String get systemServiceDescription =>
      '开机或注销后，Osmium 会在后台运行，可远程连接到 macOS 登录界面。启用 FileVault 时，需先解锁磁盘。';

  @override
  String get systemServiceInactive => '未安装';

  @override
  String get systemServiceInstall => '安装';

  @override
  String get systemServiceInstalledToast => '已安装系统服务';

  @override
  String get systemServiceMoveToApplications => '请先将 Osmium 移至「应用程序」文件夹';

  @override
  String get systemServiceNeedsRepair => '需修复';

  @override
  String get systemServiceNeedsRepairHint => '服务路径与当前应用不一致，需要修复';

  @override
  String get systemServiceReinstall => '重新安装';

  @override
  String get systemServiceRepair => '修复';

  @override
  String get systemServiceUninstall => '卸载';

  @override
  String get systemServiceUninstallMessage => '卸载后将无法在 macOS 开机登录前远程连接本机';

  @override
  String get systemServiceUninstallTitle => '卸载系统服务？';

  @override
  String get systemServiceUninstalledToast => '已卸载系统服务';

  @override
  String get systemSettings => '系统设置';

  @override
  String get targetAddress => '目标地址';

  @override
  String get targetAlreadyControlled => '目标设备正在被其他设备远程控制';

  @override
  String get targetComputerDoesNotBelongToYourAccount => '目标设备不属于当前登录账户，无法操作';

  @override
  String get targetComputerIsCurrentlyOffline => '目标计算机当前离线，无法校验并启动程序';

  @override
  String get targetConnectionTimeout => '连接超时，请确认目标设备在线';

  @override
  String get targetDeviceHasDisabledRemoteControl => '目标设备已关闭允许远程控制';

  @override
  String get targetOffline => '目标设备已离线';

  @override
  String get targetPort => '目标端口';

  @override
  String get targetSessionBusy => '目标计算机当前正在进行其他远程会话，请稍后再试';

  @override
  String get taskManager => '任务管理器';

  @override
  String get temporaryCode => '临时验证码直连';

  @override
  String get temporaryCodeRefreshPolicy => '临时代码刷新策略';

  @override
  String terminalAccessPrompt(Object device) {
    return '设备$device请求打开本机终端。允许后，对方可使用本机用户的权限执行命令。';
  }

  @override
  String get theAccountIsLockedUnlockItFirst => '账号已锁定，请先解锁';

  @override
  String get theCodeExpiredRequestANewOne => '验证码已过期，请重新获取';

  @override
  String get theDeviceDidNotAcceptTheFileChannel => '目标设备未接受文件通道';

  @override
  String get theDeviceIsBusyWithAnotherFile => '目标设备正在处理其它文件';

  @override
  String get theHostDeclinedTheConnection => '目标主机拒绝连接';

  @override
  String get theHostRefusedTheTransfer => '主机拒绝接收';

  @override
  String get theMailServerTimedOutTryAgainLater => '等待邮件服务器响应超时，请稍后重试';

  @override
  String get theOtherSideDeclinedThisConnection => '对方已拒绝本次连接';

  @override
  String get theQrCodeChangedPleaseScanAgain => '该二维码状态已变更，请重新扫码';

  @override
  String get theRemoteDeviceDeclinedThisMapping => '被控端拒绝了此映射。';

  @override
  String get theTargetDeviceDidNotAuthorizeThisAction => '目标设备未授权此操作';

  @override
  String get theTargetDeviceIsCurrentlyOffline => '目标设备当前不在线';

  @override
  String get themeColorReset => '恢复默认';

  @override
  String get thirdPartySignInAccounts => '第三方平台绑定';

  @override
  String get thirdPartySignInIsTemporarilyUnavailable => '暂时无法获取第三方登录方式';

  @override
  String get thisActionCannotBeUndone => '此操作无法撤销。';

  @override
  String get thisAppIsLocatedOnTheCurrentComputer =>
      '该程序位于当前计算机上，无法对本机发起远程控制。你可以在手机或其他登录同一账户的电脑上点击此图标以远程启动，或选择直接在本机打开。';

  @override
  String get thisDevice => '本设备';

  @override
  String get thisDeviceCannotHandleTheFilePath => '目标设备无法处理这个文件路径';

  @override
  String thisDeviceDetails(Object name, Object deviceId) {
    return '$name - $deviceId - 本机';
  }

  @override
  String get thisDeviceDoesNotSupportWirelessDisplays => '目标设备不支持无线扩展显示器功能';

  @override
  String get thisDeviceHasNoMappings => '这个设备还没有端口映射。';

  @override
  String thisDeviceLabel(Object device) {
    return '$device (本机)';
  }

  @override
  String get thisEmailAddressIsAlreadyRegistered => '该电子邮箱已被注册';

  @override
  String get thisEmailIsAlreadyInUse => '该邮箱已被使用';

  @override
  String get thisPcRemotePower => '本机远程开关机';

  @override
  String get thisServerDoesnTAcceptSignUpsYet => '此服务器暂未开放注册';

  @override
  String get thisServerHasnTConfiguredEmailDeliveryYet => '服务器暂未配置验证码邮件服务';

  @override
  String get thisSignInRequestWasCancelled => '该登录请求已取消';

  @override
  String timeoutCountdown(Object seconds) {
    return '距超时还有 $seconds 秒';
  }

  @override
  String get todaysRegistrationLimitHasBeenReached => '今日注册用户已达上限';

  @override
  String get toggleConfirmationPrompt => '切换接入确认弹窗';

  @override
  String get tooManyAttemptsTryAgainLater => '操作过于频繁，请稍后再试';

  @override
  String get tooManyIncorrectAttemptsTryAgainLater => '邮箱错误次数过多，请稍后再试';

  @override
  String get tooManyIncorrectCodesRequestANewOne => '验证码错误次数过多，请重新获取';

  @override
  String get tooManyItemsInFolder => '文件夹包含的项目过多';

  @override
  String get tooManyRequestsPleaseTryAgainShortly => '请求过于频繁，请稍后再试';

  @override
  String get tools => '工具';

  @override
  String get transferFailed => '传输失败';

  @override
  String get transferTimedOut => '传输超时';

  @override
  String get transferringClipboardFiles => '正在传输剪贴板文件';

  @override
  String get turnOffEndToEndEncryption => '关闭端到端加密？';

  @override
  String get turnOffMicrophone => '关闭麦克风';

  @override
  String get turnOffTwoStepVerification => '关闭两步验证？';

  @override
  String get twoFactorAuthentication2Fa => '两步验证（2FA）';

  @override
  String get unableToOpenTheDownloadLink => '无法打开下载链接';

  @override
  String get unexpectedVerificationDomain => '验证地址域名异常，已拒绝请求';

  @override
  String get unknown => '未知';

  @override
  String get unknownLocation => '未知位置';

  @override
  String get unlink => '解绑';

  @override
  String unlinkAccountPrompt(Object provider) {
    return '解除 $provider 绑定？';
  }

  @override
  String get unlock => '解锁';

  @override
  String get unlockAccount => '解锁账户';

  @override
  String get unlockUltraBitrate => '解锁超高码率上限';

  @override
  String get unmute => '取消静音';

  @override
  String get unsafeDestinationVolume => '目标磁盘不支持安全保存文件，请选择其它磁盘';

  @override
  String get unsafeFileDestination => '本机磁盘不支持安全保存文件，请选择其它磁盘';

  @override
  String get unsupportedEncoderConfig => '被控端不支持当前编码配置';

  @override
  String get unsupportedSignInMethod => '不支持该登录方式';

  @override
  String get up => '上一级';

  @override
  String get upToDate => '已是最新版本';

  @override
  String get update => '更新';

  @override
  String get upload => '上传';

  @override
  String get uploadComplete => '上传完成';

  @override
  String get uploadIncomplete => '上传未完成';

  @override
  String get useAsExtendedDisplay => '作为扩展显示器';

  @override
  String get useEvenDimensionsSuchAs19201080 => '请输入有效的偶数分辨率，如 1920×1080';

  @override
  String get username => '用户名称';

  @override
  String get verification => '邮箱验证';

  @override
  String verificationCodeSentTo(Object email) {
    return '验证码已发送至$email';
  }

  @override
  String get mailRejected => '邮件被收件服务器拒收，请核对邮箱地址或更换验证方式。';

  @override
  String get errorCodeReference => '错误码对照表';

  @override
  String get errorCodeReferenceOpen => '查看对照表';

  @override
  String get errorCodeReferenceUnavailable => '无法读取本地错误码对照表。';

  @override
  String get verificationEmailFailed => '验证码邮件发送失败，请稍后重试';

  @override
  String get verificationExpired => '验证已失效';

  @override
  String get verificationExpiredPleaseTryAgain => '验证已失效，请重试';

  @override
  String get verificationFailed => '验证失败';

  @override
  String get verificationLabel => '验证方式：';

  @override
  String get verificationRateLimit => '验证码发送过于频繁，请稍后再试';

  @override
  String get verifySignIn => '验证并登录';

  @override
  String get verifyingTheSecurityKey => '正在验证安全密钥';

  @override
  String get version => '软件版本';

  @override
  String get video => '画面';

  @override
  String get videoBitrate => '视频码率';

  @override
  String get videoChangesHint => '允许调整画质、帧率和编码设置，下次连接生效。访问权限和安全设置仍需在断开后修改。';

  @override
  String get videoCodec => '视频编码格式';

  @override
  String get viewBack => 'View视图键';

  @override
  String get viewOnly => '仅查看';

  @override
  String get viewOnlyLabel => '仅观看';

  @override
  String get viewOnlyMode => '观看模式';

  @override
  String get viewOnlyReconnectForInput => '仅观看（请求输入需重连）';

  @override
  String get viewRequest => '收到观看请求';

  @override
  String get viewThisScreen => '观看本机屏幕';

  @override
  String get virtualAudioAttachFailed => '被控端虚拟音频设备挂载失败，请重试';

  @override
  String get virtualDisplayCreationFailed => '主机端创建虚拟扩展显示器失败，请重试';

  @override
  String virtualDisplayDetails(
    Object width,
    Object height,
    Object refreshRate,
    Object index,
    Object suffix,
  ) {
    return '$width × $height · $refreshRate Hz · 虚拟屏 #$index$suffix';
  }

  @override
  String get virtualDisplayRequirements => '主机端尚未安装虚拟扩展显示器驱动或未授予屏幕录制权限';

  @override
  String get virtualDisplaysRequireMacos123OrLater =>
      '当前 macOS 版本不支持虚拟扩展显示器（需要 macOS 12.3 及以上）';

  @override
  String get visualControllerMapperLiveTester => '图形化按键映射与实时测试';

  @override
  String waitSeconds(Object seconds) {
    return '等待$seconds秒';
  }

  @override
  String get waitingForBrowserAuthorization => '等待浏览器授权';

  @override
  String get waitingForRelayPeer => '正在等待中继对端';

  @override
  String get waitingForSystemPermission => '正在等待系统授权…';

  @override
  String get waitingForTheOtherDeviceToPaste => '等待对方粘贴文件';

  @override
  String wakeAlreadyOnline(Object device) {
    return '「$device」当前已处于在线状态，无需唤醒。';
  }

  @override
  String get wakeOnLanRequirements => '网络唤醒需要有线网络，并在 macOS 系统设置中开启「唤醒以供网络访问」。';

  @override
  String get wakeUpWol => '远程开机';

  @override
  String wakeViaLan(Object device) {
    return '已通过本机局域网向「$device」发送远程开机信号。若不在同一Wi-Fi/局域网，需目标局域网内有同账号在线电脑协助唤醒。';
  }

  @override
  String wakeViaPeers(Object device, Object count) {
    return '已向「$device」发送远程开机信号（通过本机局域网及$count台在线设备协助唤醒），请等待15-60秒。';
  }

  @override
  String get waylandPortalHint => '无法开启 Wayland 屏幕共享。请检查当前桌面的远程控制门户，再重试。';

  @override
  String get dismissForSession => '本次不再提示';

  @override
  String get showNetworkQualityWarnings => '显示网络质量警告';

  @override
  String get weakNetworkNotice => '网络不稳定，画面和操作可能延迟';

  @override
  String get wechat => ' · 微信';

  @override
  String get wechatLabel => '微信';

  @override
  String get window => '窗口';

  @override
  String windowsFrameRateLimit(Object requested, Object limit) {
    return '串流帧率设为$requested帧/秒，超过被控Windows端的$limit帧/秒上限。';
  }

  @override
  String get wirelessDisplayEligibility => '仅支持将同账号下的手机、平板或 macOS 设备作为无线扩展显示器';

  @override
  String get wirelessDisplayInvitation => '收到无线扩展屏邀请';

  @override
  String wirelessDisplayInvite(Object device, Object deviceId) {
    return '同账号设备「$device」($deviceId) 邀请将此 Mac 作为无线扩展显示器。\n\n接受后将全屏或窗口显示该设备的扩展桌面，是否允许？';
  }

  @override
  String wirelessDisplayLimit(Object limit) {
    return '已达到最多 $limit 块无线扩展屏的上限';
  }

  @override
  String get wirelessDisplayLimitHint => '将同账号的手机或平板作为本机的无线扩展屏（最多 8 块）';

  @override
  String get wirelessExtendedDisplayConnected => '无线扩展显示器已连接';

  @override
  String get wirelessExtendedDisplays => '无线扩展显示器';

  @override
  String get working => '处理中…';

  @override
  String get youAcceptedThisLayout => '你已接收这份方案。';

  @override
  String get youCanTStartARemoteSessionOnThisDevice => '无法对当前设备发起远程控制';

  @override
  String get yourSignInCredentialsExpired => '登录凭证已失效';

  @override
  String get hostDisplaySettings => '被控端Windows显示设置';

  @override
  String get hostDisplayScale => '系统缩放比例';

  @override
  String get hostDisplayRefreshRate => '显示器刷新率';

  @override
  String get hostDisplayOrientation => '被控端显示方向';

  @override
  String get hostDisplayHdr => '系统HDR';

  @override
  String get hostDisplayUpdated => '已更新被控端显示设置';

  @override
  String get hostDisplayFailed => '无法更改被控端显示设置';

  @override
  String get rotateDefault => '默认方向';

  @override
  String get rotateClockwise => '顺时针90°';

  @override
  String get rotateHalfTurn => '旋转180°';

  @override
  String get rotateCounterclockwise => '逆时针90°';

  @override
  String get sessionVirtualDisplay => '虚拟屏幕';

  @override
  String get createVirtualDisplay => '创建虚拟屏幕';

  @override
  String get configureVirtualDisplay => '调整虚拟屏幕';

  @override
  String get removeVirtualDisplay => '关闭虚拟屏幕';

  @override
  String get virtualDisplayWidth => '宽度（像素）';

  @override
  String get virtualDisplayHeight => '高度（像素）';

  @override
  String get virtualDisplayRefresh => '刷新率（Hz）';

  @override
  String get virtualDisplayLimits => '最高 3840×2160、240 Hz。实际串流受被控端性能和连接条件限制。';

  @override
  String get virtualDisplayAdjustHint =>
      '调整时会重新连接虚拟屏幕，Windows 可能将已打开的应用移到其他屏幕。';

  @override
  String get virtualDisplayInvalidMode =>
      '宽和高都必须是至少 320 像素的偶数，长边最多 3840 像素，短边最多 2160 像素。刷新率须为 30 至 240 Hz 的整数。';

  @override
  String get virtualDisplayDriverRequired =>
      '请在被控 Windows 设备的设置中安装虚拟扩展显示器驱动后重试';

  @override
  String get virtualDisplayApplying => '正在设置虚拟屏幕…';

  @override
  String get virtualDisplayRemoving => '正在关闭虚拟屏幕…';

  @override
  String virtualDisplayReady(Object width, Object height, Object refreshRate) {
    return '虚拟屏幕已就绪，$width×$height，$refreshRate Hz';
  }

  @override
  String get virtualDisplayRemoved => '虚拟屏幕已关闭';

  @override
  String get virtualDisplayFailed => '被控设备未能应用虚拟屏幕更改';

  @override
  String get virtualDisplayStreamFailed => '虚拟屏幕串流启动失败，已切回其他显示器';

  @override
  String get virtualDisplayRestricted =>
      '只有两台设备登录同一账号且被控 Windows 设备已解锁时，才能操作虚拟屏幕';

  @override
  String get virtualDisplayTimedOut => '被控设备尚未确认虚拟屏幕更改，请先查看显示器列表再重试';

  @override
  String get mainBackground => '主窗口背景图';

  @override
  String get chooseBackground => '选择图片';

  @override
  String get changeBackground => '更换图片';

  @override
  String get backgroundFile => '选择本地图片';

  @override
  String get backgroundUrl => '使用图片链接';

  @override
  String get backgroundUrlHint => '输入以 https:// 或 http:// 开头的图片直链';

  @override
  String get backgroundRemove => '移除';

  @override
  String get backgroundError => '无法载入背景图，请检查图片或链接，文件大小不能超过 64 MB';

  @override
  String get backgroundDeleteError => '无法删除背景图副本，请检查文件权限后重试';

  @override
  String get backgroundAccent => '从背景图自动取色';

  @override
  String get backgroundAccentNeutral => '未提取到明显的颜色，继续使用原主题色';

  @override
  String get accentColor => '主题色';

  @override
  String get accentReset => '恢复默认';

  @override
  String get accentPresets => '预设颜色';

  @override
  String get accentHex => '十六进制色值';

  @override
  String get shellAssistance => 'Shell协助';

  @override
  String shellWindowTitle(Object device) {
    return '远程Shell · $device';
  }

  @override
  String get shellWaitingForApproval => '正在等待被控端确认远程Shell请求…';

  @override
  String shellConnected(Object device) {
    return '远程 · $device';
  }

  @override
  String get shellDisconnected => '远程Shell已断开';

  @override
  String get shellConnectionFailed => '打开远程Shell失败';

  @override
  String get shellTerminalLabel => '远程终端';

  @override
  String get shellErrorSessionEnded => '远程会话已结束';

  @override
  String get shellErrorUnavailable => '对端不支持Shell协助，或传输通道不可用';

  @override
  String get shellErrorDenied => '被控端拒绝了Shell协助';

  @override
  String get shellErrorBusy => '被控端暂时无法接受Shell协助';

  @override
  String get shellErrorApprovalTimeout => '等待被控端确认超时';

  @override
  String get shellCredentials => 'Shell 登录凭据';

  @override
  String get shellManageCredentials => '管理';

  @override
  String get shellDeleteSelectedCredential => '删除所选存档';

  @override
  String get shellSelectedCredentialDeleted => '已删除所选存档';

  @override
  String get shellCredentialDeleteFailed => '删除失败';

  @override
  String get shellCloudCredential => '云端';

  @override
  String get shellLocalCredential => '本机';

  @override
  String get shellCloudLoadFailed => '无法加载云端存档';

  @override
  String get shellNoCredentials => '暂无存档';

  @override
  String get actionClose => '关闭';

  @override
  String get layoutsTitle => '键位模板';

  @override
  String get layoutsManage => '管理模板';

  @override
  String get layoutsMy => '我的模板';

  @override
  String get layoutsInbox => '收件箱';

  @override
  String get layoutsMarket => '模板商城';

  @override
  String get layoutsMine => '发布记录';

  @override
  String get layoutsGame => '搜索游戏';

  @override
  String get layoutsAllGames => '全部游戏';

  @override
  String get layoutsSearch => '搜索名称或ID';

  @override
  String get layoutsSearchButton => '搜索';

  @override
  String get layoutsName => '模板名称';

  @override
  String get layoutsSelectButton => '选择按键';

  @override
  String layoutsButtonChoice(Object index, Object label) {
    return '$index - $label';
  }

  @override
  String get layoutsButtonName => '按键名称';

  @override
  String get layoutsButtonNameInvalid => '按键名称应为1至32个字符。';

  @override
  String get layoutsButtonTextRejected => '按键文本未通过审核，请修改后重试。';

  @override
  String get layoutsBack => '返回列表';

  @override
  String get layoutsDelete => '删除模板';

  @override
  String get layoutsDeletePrompt => '从账户中删除此模板？';

  @override
  String get layoutsPublished => '已发布';

  @override
  String get layoutsRejected => '未通过审核';

  @override
  String get layoutsIconPending => '图标审核中，审核通过后自动发布。';

  @override
  String get layoutsIconUnavailable => '图标审核暂时不可用，请稍后重新提交。';

  @override
  String get layoutsIconUpdateRejected => '新图标未通过审核，已保留原方案。';

  @override
  String get layoutsDeleteListing => '删除发布';

  @override
  String get layoutsDeleteListingPrompt => '删除已提交的公共方案？';

  @override
  String get layoutsListingDeleted => '公共方案已删除。';

  @override
  String get layoutsAccept => '确认接收';

  @override
  String get layoutsAcceptPrompt => '接收此键位模板并加入我的模板？';

  @override
  String get layoutsAdd => '加入我的模板';

  @override
  String get layoutsImported => '已加入我的模板。';

  @override
  String get layoutsEmpty => '没有匹配的模板';

  @override
  String get layoutsConflict => '模板已变更，请刷新后重试。';

  @override
  String layoutsIdentifier(Object id) {
    return '模板ID-$id';
  }

  @override
  String layoutsEngagement(Object game, Object uses, Object shares) {
    return '$game - $uses人使用 - $shares人接收分享';
  }

  @override
  String zeroOrRange(Object min, Object max) {
    return '请输入 0 或 $min–$max。';
  }

  @override
  String get lockPinMenu => '锁屏 PIN…';

  @override
  String get lockPinTitle => 'Windows 锁屏 PIN';

  @override
  String get lockPinPausedHint => '上次自动解锁未完成，已暂停自动填写。重新保存 PIN 后恢复。';

  @override
  String get lockPinSavedHint => '已为此设备加密保存 Windows 锁屏 PIN，将在检测到锁屏时自动填写。';

  @override
  String get lockPinEmptyHint => '仅加密保存在本机钥匙串中，用于同账号连接到已锁屏的 Windows 设备时自动解锁。';

  @override
  String get lockPinPlaceholder => '输入 4-127 位数字 PIN';

  @override
  String get lockPinInvalid => '请输入 4-127 位纯数字 PIN';

  @override
  String get lockPinRemoved => '已删除此设备的锁屏 PIN';

  @override
  String get lockPinSaved => '已保存此设备的锁屏 PIN';

  @override
  String get lockPinKeychainError => '无法访问本机钥匙串保存锁屏 PIN';

  @override
  String get lockPinOpenInputFailed => '未能唤起 Windows 锁屏 PIN 输入框，请手动解锁';

  @override
  String get lockPinAutofillFailed => '自动填写锁屏 PIN 失败，请手动输入';

  @override
  String get lockPinAutofillPausedNotice => '上次自动解锁未完成，已暂停锁屏 PIN 自动填写，重新保存后恢复';

  @override
  String get lockPinStateUpdateFailed => '无法更新本机锁屏 PIN 状态';

  @override
  String get yuv444FallbackSuffix => ' (已回退 4:2:0)';

  @override
  String get yuv444FallbackToast => '当前解码器不支持 YUV 4:4:4，已自动回退至 YUV 4:2:0';

  @override
  String get yuv444Hint => '保留完整色度细节，文字与代码更锐利；需更高码率，解码器不支持时自动回退至 4:2:0';

  @override
  String get outputVolume => '输出音量';

  @override
  String nativeResolutionOption(Object width, Object height) {
    return '$width × $height（原生）';
  }

  @override
  String nativeFpsOption(Object fps) {
    return '$fps FPS（原生）';
  }

  @override
  String confirmTargetAction(Object action, Object target) {
    return '$action「$target」？';
  }

  @override
  String get listSeparator => '、';
}
