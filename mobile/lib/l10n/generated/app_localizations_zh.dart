// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get remoteFloatWindow => "小窗模式";

  @override
  String get remoteFloatPermission => "允许显示远控小窗";

  @override
  String get remoteFloatPermissionHint => "请在系统设置中允许Osmium显示在其他应用上层。小窗支持点按、拖动、长按右键和双指滚动，点击右上角可返回全屏。";

  @override
  String get remoteFloatOpenSettings => "前往设置";

  @override
  String get remoteFloatDenied => "未获得悬浮窗权限，已保留全屏远控。";

  @override
  String get remoteFloatFailed => "暂时无法打开小窗，已保留全屏远控。";

  @override
  String get sessionSignOut => "结束后注销系统账户";

  @override
  String get sessionSignOutConfirm => "本次和以后每次远控这台电脑结束时，将请求退出被控电脑的系统账户，打开的程序会关闭。请先保存工作。你可以随时关闭此开关。";

  @override
  String get sessionSignOutUnavailable => "当前连接不支持结束后注销";

  @override
  String get sessionSignOutPending => "正在等待被控电脑确认，请稍后再断开。";

  @override
  String get sessionSignOutHint => "仅对这台电脑生效，注销时会关闭打开的程序。";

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
  String get factorPhoneRequest => '确认是你本人登录吗？';

  @override
  String get factorPhoneEnter => '只输入你本人正在登录的电脑或网页上显示的6位数字。若不是本人操作，请拒绝。';

  @override
  String get factorPhoneDevice => '登录设备';

  @override
  String get factorPhoneAddress => '来源IP';

  @override
  String get factorPhoneMethod => '登录方式';

  @override
  String get factorPhoneCode => '登录页面显示的6位数字';

  @override
  String get factorPhoneApprove => '确认登录';

  @override
  String get factorPhoneReject => '拒绝';

  @override
  String get factorPhoneApproved => '已确认本次登录。';

  @override
  String get factorPhoneAwaiting => '有新的登录确认请求，请打开Osmium核对。';

  @override
  String get factorPhoneOther => '其他登录方式';

  @override
  String get factorPhonePair => '绑定本机';

  @override
  String get factorPhoneReplace => '改用本机确认';

  @override
  String get factorPhonePaired => '本机已绑定。登录电脑端或桌面网页版时，可在这里确认登录。';

  @override
  String get factorPhoneNotPaired => '绑定后，可用这台手机确认电脑端和桌面网页版的登录。手机登录仍需其他二步验证。';

  @override
  String get factorPhonePairedElsewhere => '另一台手机正在接收登录请求。改用本机后，原手机会立即解绑。';

  @override
  String get factorPhoneNeedsTotp => '请先设置身份验证器。手机确认只能作为额外的二步验证方式。';

  @override
  String get factorTotpSetup => '设置身份验证器';

  @override
  String get factorTotpHelp => '在身份验证器中添加以下设置密钥，然后输入生成的6位验证码。不要分享此密钥。';

  @override
  String get factorTotpReady => '验证器已启用。请等下一组验证码刷新后再绑定本机。';

  @override
  String get factorPasswordNeeded => '请先为账号设置登录密码。';

  @override
  String get factorPhoneCheck => '查看待确认请求';

  @override
  String get factorPhoneNone => '没有待确认的登录请求。';

  @override
  String get factorPhoneWrong => '数字不匹配，请重新核对。连续输错3次将拒绝本次登录。';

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
  String get terminalCommandEditor => "编辑命令";

  @override
  String get terminalSelectText => "选择文本";

  @override
  String get terminalSelectEverything => "全选";

  @override
  String get terminalEditHint => "输入命令，按回车发送";

  @override
  String get terminalCutText => "剪切";

  @override
  String get quickAppNew => "添加应用";

  @override
  String get quickAppHint => "在同账号的在线电脑上选择程序。长按已添加的图标可以删除快捷方式。";

  @override
  String get quickAppPickDevice => "选择目标电脑";

  @override
  String get quickAppNoDevices => "没有可用的电脑，请在同账号的电脑上开启快捷启动并保持在线。";

  @override
  String get quickAppBrowser => "选择启动程序";

  @override
  String get quickAppPath => "输入文件或文件夹路径";

  @override
  String get quickAppVerify => "验证路径";

  @override
  String get quickAppRoot => "全部位置";

  @override
  String get quickAppUp => "上一级";

  @override
  String get quickAppNoFiles => "这里没有可选的应用";

  @override
  String get quickAppLabel => "快捷方式名称";

  @override
  String get quickAppLabelLimit => "请填写1至80个字符";

  @override
  String get quickAppFailed => "无法读取目标应用，请检查路径和设备权限。";

  @override
  String get quickAppSaveFailed => "保存失败，请检查是否已添加该应用。";

  @override
  String get quickAppRemoveTitle => "删除快捷方式";

  @override
  String get quickAppRemoveNote => "只删除账号中的快捷方式，电脑上的应用将会保留。";

  @override
  String get quickAppRemoved => "已删除快捷方式";

  @override
  String get quickAppDeleteError => "无法删除快捷方式，请稍后重试。";

  @override
  String get quickAppSaved => "已添加快捷方式";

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
  String get feedbackStartHint => '开启后复现一次问题，结束远控后即可在这里选择本地日志。';

  @override
  String get touchRipples => '点击波纹';

  @override
  String get switchMapping => '切换方案';

  @override
  String get inputModeHelp =>
      '日常操作推荐标准模式，无需额外驱动。部分应用不响应时，可尝试HID驱动模式（HIDMaestro）或USB兼容模式（USBIP-WIN2）。驱动模式需电脑端允许并安装对应驱动。';

  @override
  String get layoutShareEmail => '邮件分享';

  @override
  String get layoutCopyCode => '复制方案码';

  @override
  String get layoutCodeInfo => '上传一份私有副本，不在商城公开。方案码7天有效，仅限一个其他账号领取。';

  @override
  String get layoutCodeCopied => '已复制方案码，7天内有效。';

  @override
  String get layoutCodeImport => '输入方案码';

  @override
  String get layoutCodeInvalid => '方案码无效、已过期或已被领取';

  @override
  String get superScreen => '超级屏';

  @override
  String get superScreenStart => '开启超级屏';

  @override
  String get superScreenAdjust => '调整超级屏';

  @override
  String get superScreenExit => '退出超级屏';

  @override
  String get superScreenHint =>
      '开启后仅使用虚拟屏，被控电脑的实体屏将黑屏。调整规格时可能短暂亮屏，退出或断开后恢复原布局。仅限同账号。支持30-240 Hz，4K最高144 Hz。';

  @override
  String get superScreenLocal => '本机屏幕';

  @override
  String get superScreenPreset => '选择预设或在下方自定义';

  @override
  String get superScreenInvalid =>
      '请输入320-3840之间的偶数像素，短边最多2160。刷新率为30-240 Hz，总像素速率最高为4K 144 Hz。';

  @override
  String get superScreenWidth => '宽度';

  @override
  String get superScreenHeight => '高度';

  @override
  String get superScreenHz => '刷新率';

  @override
  String get superScreenDriver => '请先在被控电脑的设置中安装虚拟显示器驱动';

  @override
  String get superScreenPending => '正在切换屏幕…';

  @override
  String get superScreenReady => '超级屏已开启';

  @override
  String get superScreenRemoved => '已恢复原屏幕';

  @override
  String get superScreenFailed => '超级屏切换失败，请检查被控电脑的显示设置';

  @override
  String get superScreenRestricted => '仅限同账号，请先解锁被控电脑并退出其他虚拟屏模式';

  @override
  String get superScreenTimeout => '被控电脑尚未确认，请查看屏幕状态';

  @override
  String get appTitle => 'Osmium';

  @override
  String get tabDevices => '我的设备';

  @override
  String get tabLaunch => '快速启动';

  @override
  String get tabConnect => '远程协助';

  @override
  String get tabMe => '我的';

  @override
  String get actionCancel => '取消';

  @override
  String get actionConfirm => '确定';

  @override
  String get actionClose => '关闭';

  @override
  String get actionApply => '应用';

  @override
  String get actionRetry => '重试';

  @override
  String get actionDelete => '删除';

  @override
  String get actionSave => '保存';

  @override
  String get actionCopy => '复制';

  @override
  String get settingsLanguage => '语言';

  @override
  String get languageSystem => '跟随系统';

  @override
  String get languageChinese => '简体中文';

  @override
  String get languageEnglish => 'English';

  @override
  String get serverUnreachableTitle => '无法连接服务器';

  @override
  String get touchLayoutTitle => '触屏键位';

  @override
  String get showButtons => '显示按键';

  @override
  String get hideButtons => '隐藏按键';

  @override
  String get gameMode => '右手转向';

  @override
  String get dragLayout => '拖动布局';

  @override
  String get newPreset => '新建方案';

  @override
  String get deletePreset => '删除当前方案';

  @override
  String get emptyPreset => '这个方案还没有按键，点下面的按钮添加。';

  @override
  String get addButton => '添加按键';

  @override
  String get presetName => '方案名称';

  @override
  String get name => '名称';

  @override
  String get size => '大小';

  @override
  String get opacity => '透明度';

  @override
  String get defaultPreset => '默认';

  @override
  String get vrchatPreset => 'VRChat';

  @override
  String get copyPreset => '复制当前方案';

  @override
  String get builtInPresetNotice => '内置预设不可删除，可复制一份修改';

  @override
  String get presetNumberPrefix => '方案 ';

  @override
  String get copyPresetShort => '复制方案';

  @override
  String get deletePresetShort => '删除方案';

  @override
  String get exportConfig => '导出配置';

  @override
  String get importConfig => '导入配置';

  @override
  String get sessionDebugMode => '调试模式';

  @override
  String get sessionDebugModeHint => '开启后自动记录远程会话诊断信息并保存到本机。';

  @override
  String get sessionDebugLogs => '远程调试日志';

  @override
  String get sessionDebugLogsHint => '查看、分享或删除已保存的会话日志';

  @override
  String get sessionDebugLogsEmpty => '暂无远程调试日志';

  @override
  String get sessionDebugLogsLoadFailed => '无法读取远程调试日志';

  @override
  String get sessionDebugLogShare => '分享日志';

  @override
  String get sessionDebugLogShareFailed => '无法打开系统分享';

  @override
  String get sessionDebugLogDelete => '删除日志';

  @override
  String get sessionDebugLogDeleteFailed => '无法删除这份日志';

  @override
  String get exportDialogTitle => '保存键位配置';

  @override
  String get importDialogTitle => '选择键位配置文件';

  @override
  String get configFileName => 'osmium-touch-layout.json';

  @override
  String get exportSuccess => '配置已导出';

  @override
  String get importSuccess => '配置已导入';

  @override
  String get exportFailed => '导出配置失败';

  @override
  String get importFailed => '导入失败，文件格式不正确';

  @override
  String get editButton => '编辑按键';

  @override
  String get changeBinding => '更换按键';

  @override
  String get horizontalPosition => '水平位置';

  @override
  String get verticalPosition => '垂直位置';

  @override
  String get deleteButton => '删除按键';

  @override
  String get placementHint => '关闭面板后拖动按键定位，完成后点侧边的「应用」';

  @override
  String get editPictureButtons => '编辑画面按键';

  @override
  String get dragToReposition => '在画面上拖动按钮调整位置';

  @override
  String get volume => '音量';

  @override
  String get muted => '静音';

  @override
  String get lookSpeed => '滑动速度';

  @override
  String get lookSensitivity => '滑动灵敏度';

  @override
  String get sprintShift => '摇杆叠加 Shift';

  @override
  String get stickAsWheel => '摇杆作滚轮';

  @override
  String get tapAsTouch => '触摸模式';

  @override
  String get tapAsMouse => '鼠标模式';

  @override
  String get middleKey => '中键';

  @override
  String get wheelKey => '滚轮';

  @override
  String get pickKey => '选择按键';

  @override
  String get singleKey => '单键';

  @override
  String get comboKey => '组合键';

  @override
  String get touchComboHint => '按发送顺序选择按键';

  @override
  String get touchKeysAll => '全部按键';

  @override
  String get touchKeysMain => '主键盘';

  @override
  String get touchKeysModifiers => '修饰键';

  @override
  String get touchKeysSymbols => '符号键';

  @override
  String get touchKeysNavigation => '导航与编辑';

  @override
  String get touchKeysFunction => '功能键F1-F24';

  @override
  String get touchKeysNumpad => '数字小键盘';

  @override
  String get touchKeysMedia => '多媒体';

  @override
  String get touchKeysBrowser => '浏览器';

  @override
  String get touchKeysInputMethod => '输入法';

  @override
  String get touchKeysExtra => '特殊键';

  @override
  String get mouseX1 => '鼠标侧键X1';

  @override
  String get mouseX2 => '鼠标侧键X2';

  @override
  String get mouse => '鼠标';

  @override
  String get joystick => '摇杆';

  @override
  String get mouseLeft => '鼠标左键';

  @override
  String get mouseMiddle => '鼠标中键';

  @override
  String get mouseRight => '鼠标右键';

  @override
  String get touchWheelUp => '滚轮向上';

  @override
  String get touchWheelDown => '滚轮向下';

  @override
  String get touchToggleButtons => '显示或隐藏按键';

  @override
  String get shortMouseLeft => '左键';

  @override
  String get shortMouseMiddle => '中键';

  @override
  String get shortMouseRight => '右键';

  @override
  String get unbound => '未绑定';

  @override
  String get keys => '键位';

  @override
  String get screenRatio => '屏幕比例';

  @override
  String get displayModeFit => '自适应';

  @override
  String get displayModeStretch => '拉伸';

  @override
  String get displayModeOriginal => '原始';

  @override
  String get unableToOpenTheDownloadLink => '无法打开下载链接';

  @override
  String get enterThe9DigitDeviceCode => '请输入9位设备码';

  @override
  String get str9DigitDeviceCode => '9位设备码';

  @override
  String get accessPassword => '访问密码';

  @override
  String get noPassword => '免密';

  @override
  String get endToEndEncryptionIsOn => '端到端加密已开启';

  @override
  String get endToEndEncryptionIsOff => '端到端加密已关闭';

  @override
  String get connectNow => '开始远控';

  @override
  String get recentConnections => '最近连接';

  @override
  String get viewOnly => '仅观看';

  @override
  String get startViewing => '开始观看';

  @override
  String get hostInputNotAllowed => '目标设备尚未授权键鼠控制。';

  @override
  String get deleteRecord => '删除记录';

  @override
  String get checkingTheTargetDeviceSStatusPermissionsAndAppF =>
      '正在校验目标设备在线状态、权限与程序目录…';

  @override
  String get canTLaunch => '无法启动';

  @override
  String get pullToRefresh => '下拉刷新';

  @override
  String get releaseToRefresh => '松开刷新';

  @override
  String get refreshing => '刷新中…';

  @override
  String get refreshed => '已刷新';

  @override
  String get signInToUseQuickLaunch => '登录账号以使用快速启动';

  @override
  String get onceYouReSignedInToTheSameAccountLaunchTheGamesA =>
      '登录同一账户后，即可一键启动已在电脑端添加的游戏或程序，窗口就绪后自动进入远程控制。';

  @override
  String get signIn => '前往登录';

  @override
  String get noQuickLaunchAppsYet => '暂无快速启动程序';

  @override
  String get onYourPcOpenQuickLaunchPickAComputerWithTheFeatu =>
      '请在电脑端「快速启动」页面中选择已开启该功能的计算机并添加程序，添加后将自动同步到这里。';

  @override
  String get refreshList => '刷新列表';

  @override
  String get quickLaunch => '快速启动';

  @override
  String get gotIt => '知道了';

  @override
  String get importantNotice => '重要公告';

  @override
  String get announcement => '系统公告';

  @override
  String get pleaseReadThisAnnouncement => '请阅读公告';

  @override
  String get gotIt2 => '我知道了';

  @override
  String get wirelessExtendedDisplay => '无线扩展显示器';

  @override
  String get theVirtualDisplayIsRemovedFromThePcWhenTheSessio =>
      '退出连接后，该虚拟显示器将自动从电脑移除。';

  @override
  String get decline => '拒绝';

  @override
  String get useAsExtendedDisplay => '确认作为扩展屏';

  @override
  String get aNewVersionIsAvailable => '有新版本可用。';

  @override
  String get downloadIpa => '下载 IPA';

  @override
  String get downloadApk => '下载 APK';

  @override
  String get downloadHap => '下载HAP';

  @override
  String get exportReceivedFile => '导出接收的文件';

  @override
  String get noReceivedFiles => '暂无接收的文件';

  @override
  String get receivedFileSaved => '文件已保存';

  @override
  String get receivedFileExportFailed => '文件保存失败，请重试';

  @override
  String get copied => '已复制';

  @override
  String get verificationExpiredPleaseTryAgain => '验证已失效，请重试';

  @override
  String get verificationExpired => '验证已失效';

  @override
  String get securityCheck => '安全验证';

  @override
  String get scanTheQrCodeShownInTheOsmiumDesktopApp =>
      '请扫描Osmium电脑端的登录或局域网配对二维码';

  @override
  String get cameraAccessIsRequiredToScanQrCodes => '需要相机权限以扫描二维码';

  @override
  String get canTStartTheCamera => '无法启动相机';

  @override
  String get qrSignUpFailed => '扫码注册失败';

  @override
  String get couldnTStartTheSecurityCheck => '安全验证发起失败';

  @override
  String get theServerReturnedAnInvalidConfirmationToken => '服务端返回的确认凭据无效';

  @override
  String get signInConfirmationFailed => '确认登录失败';

  @override
  String get qrSignIn => '扫码登录';

  @override
  String get verifyingTheQrCode => '正在验证二维码…';

  @override
  String get externalScan => '外部扫码';

  @override
  String get signInIp => '登录IP';

  @override
  String get location => '归属地';

  @override
  String get unknownLocation => '未知位置';

  @override
  String get signInTime => '登录时间';

  @override
  String get deviceCode => '设备码';

  @override
  String get confirmSignIn => '确认登录';

  @override
  String get cancelSignIn => '取消登录';

  @override
  String get signInConfirmed => '已确认登录';

  @override
  String get qrSignInFailed => '扫码登录失败';

  @override
  String get back => '返回';

  @override
  String launchingName(Object name) {
    return '正在启动$name';
  }

  @override
  String closeCountdown(Object seconds) {
    return '关闭（${seconds}s）';
  }

  @override
  String updateAvailableTitle(Object version) {
    return 'Osmium $version 已发布';
  }

  @override
  String confirmSignInCountdown(Object seconds) {
    return '确认登录（${seconds}s）';
  }

  @override
  String extendedDisplayInviteBody(
    Object device,
    Object height,
    Object refreshRate,
    Object width,
  ) {
    return '$device请求将本设备作为 Windows 无线扩展显示器。\n\n屏幕规格：$width × $height @ ${refreshRate}Hz\n退出连接后，该虚拟显示器将自动从电脑移除。';
  }

  @override
  String get extDisplayPresetNative => '原生';

  @override
  String get extDisplayPresetComfortable => '舒适缩放';

  @override
  String get extDisplayPreset1080p => '1080P';

  @override
  String get extDisplayPreset1440p => '2K';

  @override
  String get extDisplayScaleLabel => '清晰度';

  @override
  String get extDisplayRefreshCapLabel => '帧率上限';

  @override
  String get extDisplayRefreshAuto => '原生';

  @override
  String get extDisplayOrientationLabel => '方向';

  @override
  String get extDisplayOrientationFollow => '跟随设备';

  @override
  String get extDisplayPureDisplayMode => '纯显示模式（防误触）';

  @override
  String get extDisplayPureDisplayShort => '防误触';

  @override
  String get extDisplayRotate => '旋转';

  @override
  String get extDisplayReconnecting => '正在切换副屏规格...';

  @override
  String get extDisplayLaunchTitle => '无线扩展显示器';

  @override
  String extDisplayLaunchBody(
    String device,
    int width,
    int height,
    int refreshRate,
  ) {
    return '将本设备作为 $device 的无线扩展显示器。\n\n输出规格：$width × $height @ ${refreshRate}Hz';
  }

  @override
  String get extDisplayConnectNow => '立即连接';

  @override
  String get extDisplaySpecSummary => '虚拟副屏';

  @override
  String get restart => '重启';

  @override
  String get powerOff => '关闭';

  @override
  String get preset => '方案';

  @override
  String copySuffix(Object name) {
    return '$name 副本';
  }

  @override
  String buttonCount(Object count) {
    return '$count 个按键';
  }

  @override
  String portMappingListening(Object running, Object total) {
    return '$running/$total 监听';
  }

  @override
  String portMappingLocal(Object port) {
    return '本机 :$port';
  }

  @override
  String get controls => '操作';

  @override
  String get display => '显示';

  @override
  String get audioTransfer => '声音与传输';

  @override
  String get system => '系统';

  @override
  String get endSession => '退出远控';

  @override
  String get portrait => '竖屏';

  @override
  String get landscape => '横屏';

  @override
  String get sound => '声音';

  @override
  String get refreshPicture => '刷新画面';

  @override
  String get screenTouch => '屏幕触控';

  @override
  String get mousePointer => '鼠标指针';

  @override
  String get pointerSpeed => '指针速度';

  @override
  String get pointerSize => '指针大小';

  @override
  String get pointerSizeSource => '大小来源';

  @override
  String get pointerSizeHost => '被控大小';

  @override
  String get pointerSizeController => '本机大小';

  @override
  String get magnifier => '放大镜';

  @override
  String get bottomMouseBar => '底部鼠标栏';

  @override
  String get pinchToZoom => '双指缩放';

  @override
  String get autoShowKeyboard => '自动唤起输入法';

  @override
  String get physicalKeyboardShortcuts => '实体键盘快捷键';

  @override
  String get physicalKeyboardShortcutsHint => '在系统无障碍中开启，远控画面获得焦点时转发Win+R等快捷键。';

  @override
  String get iosPhysicalKeyboardShortcutsHint =>
      '远控画面获得焦点时转发外接键盘输入。iOS保留的系统快捷键由系统处理。';

  @override
  String get physicalKeyboardShortcutsEnabled => '已开启';

  @override
  String get physicalKeyboardAccessibilityUnavailable => '无法打开系统无障碍设置';

  @override
  String get altCapsLockAsAltTab => 'Alt+CapsLock映射为Alt+Tab';

  @override
  String get altCapsLockAsAltTabHint =>
      '使用实体键盘时将Alt+CapsLock作为远程Alt+Tab发送，绕过系统对Alt+Tab的拦截。';

  @override
  String get captureExternalMouse => '外接鼠标捕获';

  @override
  String get externalMouseSensitivity => '外接鼠标灵敏度';

  @override
  String get externalScrollSensitivity => '外接滚动灵敏度';

  @override
  String get ime => '输入法';

  @override
  String get phoneIme => '手机输入法';

  @override
  String get floatingKeyboard => '悬浮键盘';

  @override
  String get keyboardShortcuts => '快捷键';

  @override
  String get expandFloatingKeyboard => '展开悬浮键盘';

  @override
  String get collapseFloatingKeyboard => '折叠悬浮键盘';

  @override
  String get closeKeyboard => '关闭键盘';

  @override
  String get sendDraftText => '发送文字';

  @override
  String get pcKeyboard => '电脑键盘';

  @override
  String get display2 => '显示器';

  @override
  String get hostDisplayScale => 'Windows显示缩放';

  @override
  String get hostDisplayScaleFailed => '无法更改Windows显示缩放';

  @override
  String get hostDisplayScaleUnconfirmed => 'Windows尚未确认显示缩放变更';

  @override
  String get streamResolution => '串流分辨率';

  @override
  String get followHostDisplay => '跟随被控端';

  @override
  String get followControllerDisplay => '跟随控制端';

  @override
  String get frameRate => '帧率';

  @override
  String get autoBitrate => '自动码率';

  @override
  String get harmonyKeyboardHint => '远控画面获得焦点时转发外接键盘输入。系统保留的快捷键由鸿蒙处理。';

  @override
  String get harmonySdrHint => '以SDR显示远程画面。';

  @override
  String get androidHdrToneMapping => '被控端对HDR画面做色调映射，安卓以SDR显示。';

  @override
  String get yuv420DecodeFallback => 'YUV 4:4:4解码失败，此会话改用4:2:0。';

  @override
  String windowsFpsLimitNotice(int requested, int limit) {
    return '串流帧率设为$requested帧/秒，超过被控Windows端的$limit帧/秒上限。';
  }

  @override
  String get unlock500MbpsCap => '解锁 500M 上限';

  @override
  String get bitrate => '码率';

  @override
  String get off => '关';

  @override
  String get compact => '简';

  @override
  String get standard => '标';

  @override
  String get detailed => '详';

  @override
  String get microphone => '麦克风';

  @override
  String get micPlaybackHint => '开启后，你的声音可能在被控端播放。';

  @override
  String get virtualAudioDevice => '虚拟声卡';

  @override
  String get inputBackend => '键鼠模式';

  @override
  String get inputSystem => '标准模式';

  @override
  String get inputDriver => 'USB兼容模式';

  @override
  String get inputHidMaestro => 'HID驱动模式';

  @override
  String get inputHidMaestroDisabled => '请在Windows被控端以管理员身份启用HIDMaestro后重新连接。';

  @override
  String get inputHidMaestroFallback => 'HIDMaestro不可用，已改用USBIP-WIN2。';

  @override
  String get inputDriverNotAllowed => '请在被控端设置中开启“允许使用虚拟键鼠驱动”，然后重新连接。';

  @override
  String get inputDriverRestricted => '当前桌面无法使用驱动，正在使用用户态输入。';

  @override
  String get inputDriverMissing => '被控端未安装USBIP-WIN2。';

  @override
  String get inputDriverPreparing => '正在连接虚拟键盘和鼠标…';

  @override
  String get inputDriverUnavailable => '驱动连接失败，已切回用户态。可重新选择驱动重试。';

  @override
  String get sendClipboard => '发送剪贴板';

  @override
  String get sendFile => '发送文件';

  @override
  String get portMapping => '端口映射';

  @override
  String get privacyScreen => '隐私屏';

  @override
  String get taskManager => '任务管理器';

  @override
  String get lock => '锁屏';

  @override
  String get lockPin => '锁屏PIN自动解锁';

  @override
  String get lockPinHint =>
      '仅在本机加密保存这台电脑的Windows Hello数字PIN。下次连接时，若电脑已锁屏且选中PIN登录，将自动填写一次。';

  @override
  String get lockPinEnabled => '已启用，PIN仅加密保存在本机。输入新PIN可替换，删除后停止自动解锁。';

  @override
  String get lockPinPaused => '上次未确认解锁成功，自动填写已暂停。请核对并重新保存PIN，或删除本机记录。';

  @override
  String get lockPinDigits => '请输入4至127位数字PIN';

  @override
  String get lockPinSave => '保存并启用';

  @override
  String get lockPinManual => '未能确认自动解锁，请手动登录并检查PIN设置。';

  @override
  String get lockPinNotReady => '未检测到PIN登录框。请确认被控端已启用系统输入服务并选择PIN登录。';

  @override
  String get lockPinStorageError => '无法访问本机加密存储，请检查PIN设置。';

  @override
  String get lockPinSaved => 'PIN已加密保存在本机，下次连接时生效。';

  @override
  String get lockPinRemoved => '已删除本机保存的PIN。';

  @override
  String get restartHost => '重启主机';

  @override
  String get shutDown => '关机';

  @override
  String get remoteHost => '远程主机';

  @override
  String get failed => '失败';

  @override
  String get completed => '已完成';

  @override
  String get listensOnlyOn127001AndLetsTheHostConnectToTheTar =>
      '只监听本机 127.0.0.1，由被控端连接目标地址';

  @override
  String get addRule => '新增规则';

  @override
  String get startAll => '全部启动';

  @override
  String get stopAll => '全部停止';

  @override
  String get rules => '规则';

  @override
  String get noRulesYetAddOneToForwardALocalPortToAnAddressOn =>
      '还没有规则。新增一条后，本机的端口会被转发到被控端的地址。';

  @override
  String get localPortMustBeBetween1And65535 => '本机端口需在 1-65535 之间';

  @override
  String get targetPortMustBeBetween1And65535 => '目标端口需在 1-65535 之间';

  @override
  String get targetAddressIsnTAValidIpOrHostname => '目标地址不是有效的 IP 或域名';

  @override
  String get newPortMapping => '新增端口映射';

  @override
  String get editPortMapping => '编辑端口映射';

  @override
  String get localPort => '本机端口';

  @override
  String get eG8080 => '例如 8080';

  @override
  String get targetAddress => '目标地址';

  @override
  String get targetPort => '目标端口';

  @override
  String get eG80 => '例如 80';

  @override
  String get nameOptional => '名称（可选）';

  @override
  String get eGHomeDashboard => '例如 内网面板';

  @override
  String get keyboard => '键盘';

  @override
  String get desktop => '显示桌面';

  @override
  String get taskView => '展示所有窗口';

  @override
  String get dragging => '拖拽中';

  @override
  String get drag => '拖拽';

  @override
  String get currentKey => '当前按键';

  @override
  String get edit => '编辑';

  @override
  String get layout => '配置';

  @override
  String get pending => '待发';

  @override
  String get hide => '收起';

  @override
  String get pendingText => '待发内容';

  @override
  String get waitingForTheFirstFrame => '等待首帧画面';

  @override
  String get connectionLost => '连接已断开';

  @override
  String get reconnect => '重连';

  @override
  String get resumeInterruptedSession => '恢复上次中断的连接';

  @override
  String get reconnectingNetwork => '网络已中断，正在重新连接…';

  @override
  String get waitForPairedLan => '正在等待已配对设备回到局域网…';

  @override
  String get showNetworkQualityWarnings => '显示网络质量警告';

  @override
  String get dismissNetworkWarning => '本次不再提示';

  @override
  String get weakNetworkNotice => '网络不稳定，画面和操作可能延迟';

  @override
  String failureTitle(Object title) {
    return '$title失败';
  }

  @override
  String remotePowerRequiredBody(Object device) {
    return '目标电脑「$device」尚未开启远程开关机功能。请先在该电脑的设置->远程开关机中开启，并确认主板BIOS已开启Wake-on-LAN。';
  }

  @override
  String wakeNoMacBody(Object device) {
    return '尚未获取到「$device」的网卡MAC地址，请先在目标电脑在线时开启远程开关机功能。';
  }

  @override
  String confirmRemoteRestartBody(Object device) {
    return '确定要远程重启「$device」吗？目标电脑将在约3秒后强制重启，未保存的工作可能会丢失。';
  }

  @override
  String confirmRemoteShutdownBody(Object device) {
    return '确定要远程关闭「$device」吗？目标电脑将在约3秒后强制关机，未保存的工作可能会丢失。';
  }

  @override
  String deviceIdOffline(Object id) {
    return '$id | 离线';
  }

  @override
  String deviceIdControlled(Object id) {
    return '$id | 受控中';
  }

  @override
  String get onlineFirst => '在线优先';

  @override
  String get wake => '远程开机';

  @override
  String get restart2 => '远程重启';

  @override
  String get shutDown2 => '远程关机';

  @override
  String get completeYourAccountSecurity => '请完善账号安全信息';

  @override
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass =>
      '为了保障设备安全，请先在「我的」中绑定邮箱并设置登录密码，完成后即可使用远程开关机功能。';

  @override
  String get remotePowerIsOff => '远程电源未开启';

  @override
  String get canTWakeTheDevice => '无法远程开机';

  @override
  String get computerConnection => '电脑连接';

  @override
  String get connectWithDeviceCode => '通过设备码连接';

  @override
  String get searchDevices => '搜索设备';

  @override
  String get finishAccountSetup => '需完善账号';

  @override
  String get off2 => '未开启';

  @override
  String get noMac => '无MAC';

  @override
  String get remoteControl => '远程控制';

  @override
  String get useAsExtendedDisplay2 => '作为扩展显示器';

  @override
  String get wakeWakeOnLan => '远程开机（网卡唤醒）';

  @override
  String get rename => '重命名';

  @override
  String get copyDeviceCode => '复制设备码';

  @override
  String get forceDisconnect => '强制断开远控';

  @override
  String get removeDevice => '移除设备';

  @override
  String get renameDevice => '重命名设备';

  @override
  String get deviceName => '设备名称';

  @override
  String get confirmRemoteRestart => '确认远程重启';

  @override
  String get remoteUpdate => '远程更新';

  @override
  String confirmRemoteUpdateBody(Object device) {
    return '让$device检查并安装最新可用版本？更新期间，该设备会暂时离线。';
  }

  @override
  String get remoteUpdateStarted => '目标设备已启动更新。';

  @override
  String get remoteUpdateCurrent => '目标设备已是最新可用版本。';

  @override
  String get remoteUpdateBusy => '目标设备正在使用中，请等设备空闲后重试。';

  @override
  String get remoteUpdateUnavailable => '目标设备已离线或暂不支持远程更新。';

  @override
  String get remoteUpdateUnconfirmed => '未收到目标设备的确认，请稍后查看设备状态。';

  @override
  String get remoteUpdateFailed => '未能启动远程更新，请稍后重试。';

  @override
  String get confirmRemoteShutdown => '确认远程关机';

  @override
  String get restartNow => '立即重启';

  @override
  String get shutDownNow => '立即关机';

  @override
  String get remotePower => '远程电源';

  @override
  String get allDevices => '全部设备';

  @override
  String get onlineDevices => '在线设备';

  @override
  String get list => '列表';

  @override
  String get grid => '网格';

  @override
  String get view => '视图';

  @override
  String get powerOn => '开机';

  @override
  String get more => '更多';

  @override
  String get signIn2 => '登录账号';

  @override
  String get noDevicesYet => '暂无设备';

  @override
  String get noMatchingDevices => '无匹配设备';

  @override
  String get resetFilters => '重置筛选';

  @override
  String get str6DigitAuthenticatorCode => '6位动态验证码';

  @override
  String get str6DigitEmailCode => '6位邮箱验证码';

  @override
  String get back2 => '上一步';

  @override
  String get next => '下一步';

  @override
  String get thePasswordsDonTMatch => '两次输入的密码不一致';

  @override
  String get twoStepVerification => '两步验证';

  @override
  String get twoStepVerificationTimedOutPleaseSignInAgain => '两步验证已超时，请重新登录';

  @override
  String get primaryEmail => '主邮箱';

  @override
  String get signInWithALoginKey => '使用登录密钥登录';

  @override
  String get recoveryEmail => '保密邮箱';

  @override
  String get otherSignInOptions => '其他登录方式';

  @override
  String get incorrectAuthenticatorCodePleaseTryAgain => '动态验证码不正确，请重试';

  @override
  String get couldnTStartTheSignInPleaseTryAgain => '发起登录失败，请重试';

  @override
  String get sending => '发送中…';

  @override
  String get couldnTSend => '发送失败';

  @override
  String get sendCode => '发送验证码';

  @override
  String get password => '密码';

  @override
  String get passwordResetSignInWithYourNewPassword => '密码已重置，请使用新密码登录';

  @override
  String get passwordMustBe8To128Characters => '密码长度需在8至128位之间';

  @override
  String get canTReachTheServerRightNowSoSigningInIsnTPossibl =>
      '当前无法连接到服务器，暂不支持登录，请检查网络后重试。';

  @override
  String get thisAccountUses2faEnterThe6DigitCodeFromYourAuth =>
      '当前账号已开启2FA，请输入身份验证器中的6位动态验证码。';

  @override
  String get wechat => '微信';

  @override
  String get recoverAccount => '找回账号';

  @override
  String get submitting => '提交中…';

  @override
  String get newPassword8128Characters => '新密码（8-128位）';

  @override
  String get canTSignIn => '无法登录？';

  @override
  String get displayName => '昵称';

  @override
  String get couldnTOpenTheBrowserCheckYourDefaultBrowserSett =>
      '未能打开浏览器，请检查系统默认浏览器设置';

  @override
  String get lookupFailed => '查找失败';

  @override
  String get lookingUp => '查询中…';

  @override
  String get thisServerDoesnTAcceptSignUpsYet => '此服务器暂未开放注册';

  @override
  String get signUp => '注册';

  @override
  String get signUpFailed => '注册失败';

  @override
  String get signUpAndSignIn => '注册并登录';

  @override
  String get signIn3 => '登录';

  @override
  String get signingIn => '登录中…';

  @override
  String get signInFailed => '登录失败';

  @override
  String get loginKey => '登录密钥';

  @override
  String get theLoginKeyIsInvalidOrWasRemoved => '登录密钥无效或已移除';

  @override
  String get signInAuthorizationWasnTCompletedPleaseTryAgain => '登录授权未完成，请重试';

  @override
  String get confirmFullEmail => '确认完整邮箱';

  @override
  String get confirmNewPassword => '确认新密码';

  @override
  String get getCode => '获取';

  @override
  String get enterThe6DigitAuthenticatorCode => '请输入6位动态验证码';

  @override
  String get enterThe6DigitEmailCode => '请输入6位邮箱验证码';

  @override
  String get enterYourFullEmail => '请输入完整邮箱';

  @override
  String get enterAValidEmailAddress => '请输入有效的邮箱地址';

  @override
  String get enterAValidEmail => '请输入有效邮箱';

  @override
  String get enterYourLoginKey => '请输入登录密钥';

  @override
  String get enterYourEmailAndPassword => '请输入邮箱和密码';

  @override
  String get enterTheEmailCode => '请输入邮箱验证码';

  @override
  String get enterALoginKeyYouCreatedEarlierToSignInQuickly =>
      '输入已创建的登录密钥即可快速登录账号。';

  @override
  String get enterYourAccountOrRecoveryEmail => '输入账号邮箱或保密邮箱';

  @override
  String get email => '邮箱';

  @override
  String get emailAddress => '邮箱地址';

  @override
  String get resend => '重发';

  @override
  String get reopen => '重新打开';

  @override
  String get resetPassword => '重置密码';

  @override
  String get passwordResetFailed => '重置密码失败';

  @override
  String get verifying => '验证中…';

  @override
  String get verifyToContinue => '验证后操作';

  @override
  String get verificationExpiredPleaseTryAgain2 => '验证已过期，请重试';

  @override
  String get verifyAndSignIn => '验证并登录';

  @override
  String get code => '验证码';

  @override
  String get verifyEmail => '验证邮箱';

  @override
  String signInWithProvider(Object provider) {
    return '使用$provider登录';
  }

  @override
  String completeProviderAuthInBrowser(Object provider) {
    return '请在浏览器中完成$provider登录授权，完成后将自动返回Osmium。';
  }

  @override
  String receiveEmailAt(Object email) {
    return '接收邮箱：$email';
  }

  @override
  String codeSentTo(Object email) {
    return '验证码已发送至 $email';
  }

  @override
  String get thisServerHasnTPublishedAnIosBuildYet => '当前服务器暂未发布 iOS 版本';

  @override
  String get checkFailedPleaseTryAgain => '检查失败，请重试';

  @override
  String get youReOnTheLatestVersion => '已是最新版本';

  @override
  String get couldnTStartLinkingPleaseTryAgain => '发起绑定失败，请重试';

  @override
  String get accountLinkingWasnTCompletedPleaseTryAgain => '账号绑定未完成，请重试';

  @override
  String get couldnTUnlinkTheAccount => '解除绑定失败';

  @override
  String get couldnTReadTheSelectedImage => '无法读取所选图片';

  @override
  String get imageProcessingFailedTryADifferentImage => '图片处理失败，请更换其他图片';

  @override
  String get couldnTUpdateTheAvatar => '更新头像失败';

  @override
  String get avatarUploadFailed => '头像上传失败';

  @override
  String get couldnTRemoveTheAvatar => '移除头像失败';

  @override
  String get enterADisplayName => '请输入昵称';

  @override
  String get couldnTChangeTheDisplayName => '修改昵称失败';

  @override
  String get enterYourCurrentPassword => '请输入当前密码';

  @override
  String get enterYourCurrentFullEmail => '请输入当前完整邮箱';

  @override
  String get enterAValidNewEmail => '请输入有效的新邮箱';

  @override
  String get enterTheCode => '请输入验证码';

  @override
  String get couldnTBindTheEmail => '绑定邮箱失败';

  @override
  String get couldnTChangeTheEmail => '更换邮箱失败';

  @override
  String get couldnTSetThePassword => '设置密码失败';

  @override
  String get couldnTGetTheLoginKey => '获取登录密钥失败';

  @override
  String get couldnTRemoveTheLoginKey => '移除登录密钥失败';

  @override
  String get bindAnEmailBeforeCreatingALoginKey => '请先绑定邮箱后再创建登录密钥';

  @override
  String get couldnTSendTheCode => '发送验证码失败';

  @override
  String get couldnTCreateTheLoginKey => '创建登录密钥失败';

  @override
  String get enterYourCurrentPassword2 => '请输入当前登录密码';

  @override
  String get enterAValidRecoveryEmailAddress => '请输入有效的保密邮箱地址';

  @override
  String get recoveryEmailRemoved => '已移除保密邮箱';

  @override
  String get recoveryEmailUpdated => '保密邮箱已更新';

  @override
  String get operationFailed => '操作失败';

  @override
  String get enterAValidServerAddressOrLeaveItEmptyForTheOffi =>
      '请输入有效的服务器地址或留空使用默认官方服';

  @override
  String get thisDevice => '本机';

  @override
  String get thisDeviceSCode => '本机设备码';

  @override
  String get thisDeviceSName => '本机名称';

  @override
  String get control => '操控';

  @override
  String get defaultControlMode => '默认操控方式';

  @override
  String get screenTouch2 => '屏幕点控';

  @override
  String get precisionMouse => '精细鼠标';

  @override
  String get precisionMouseAcceleration => '鼠标加速';

  @override
  String get defaultPrecisionMouseAcceleration => '默认精细鼠标加速';

  @override
  String get precisionMagnifier => '精细放大镜';

  @override
  String get precisionMouseBottomBar => '精细鼠标底部栏';

  @override
  String get haptics => '触觉反馈';

  @override
  String get picturePerformance => '画面与性能';

  @override
  String get maxStreamResolution => '串流分辨率上限';

  @override
  String get unlockHighBitrateCap500Mbps => '解锁高码率上限 (500 Mbps)';

  @override
  String get str150MbpsByDefaultUpTo500MbpsWhenEnabled =>
      '默认最高 150 Mbps，开启后最高支持 500 Mbps';

  @override
  String get codec => '编码格式';

  @override
  String get remoteAudio => '远程音频';

  @override
  String get connectionMode => '连接方式';

  @override
  String get appliesToConnectionsStartedHerePunchOnlyAndDirec =>
      '自动模式会根据公网线路质量选路。局域网和手动指定的线路不自动切换。';

  @override
  String get punchOnly => '仅打洞';

  @override
  String get directOnly => '仅直连';

  @override
  String get relayOnly => '仅中转';

  @override
  String get sessionUseRelay => '使用中转';

  @override
  String get sessionUseRelayHint => '将当前会话切换到中转连接。';

  @override
  String get sessionAutomaticRelayFallback => '会话中自动切换中转';

  @override
  String get sessionAutomaticRelayFallbackHint =>
      '自动模式下，公网直连持续高延迟、丢包或断流时可切换中转。局域网和手动选路不受影响。';

  @override
  String get sessionLanDirectOnlyHint => '局域网不可用';

  @override
  String get sessionRelaySwitching => '正在连接中转';

  @override
  String get sessionRelaySwitched => '已使用中转';

  @override
  String get sessionRelaySwitchFailed => '暂时无法切换中转，继续使用当前连接';

  @override
  String get sessionDirectSwitching => '正在尝试直连';

  @override
  String get sessionDirectSwitched => '已切换到直连';

  @override
  String get sessionDirectSwitchFailed => '暂时无法直连，继续使用中转';

  @override
  String get bypassLocalProxy => '绕过本地代理';

  @override
  String get bypassLocalProxyHint =>
      '局域网直连优先使用Wi-Fi或有线网络。若仍无法连接，请在VPN中允许访问局域网。';

  @override
  String get ipv6Direct => 'IPv6直连';

  @override
  String get ipv6DirectHint => '双方都开启后，新连接才可使用IPv6直连。默认使用IPv4 P2P，局域网始终使用IPv4。';

  @override
  String get conservativePunching => '保守打洞模式';

  @override
  String get turnOnWhenTheRouterDropsOrStuttersLowersP2pProbe =>
      '路由器易断流或卡顿时开启，降低 P2P 探测并发';

  @override
  String get clipboardSync => '剪贴板同步';

  @override
  String get serverAddress => '服务器地址';

  @override
  String get showControllerOnlyDevices => '显示仅主控设备';

  @override
  String get showControllerOnlyDevicesHint => '在可控设备列表中显示只能发起远控的手机、平板和网页端。';

  @override
  String get defaultOfficialServer => '默认官方服';

  @override
  String get securityAppearance => '安全与外观';

  @override
  String get endToEndEncryption => '端到端加密';

  @override
  String get performanceOverlay => '性能浮窗';

  @override
  String get lockOsdPosition => '锁定OSD位置';

  @override
  String get networkOsd => '网络状态OSD';

  @override
  String osdSignalProtocol(String protocol) {
    return '信令$protocol';
  }

  @override
  String osdRelayProtocol(String protocol) {
    return '中继$protocol';
  }

  @override
  String get networkOsdTitle => '网络状态';

  @override
  String get networkOsdSize => '网络状态OSD大小';

  @override
  String get networkOsdSmall => '小';

  @override
  String get networkOsdMedium => '中';

  @override
  String get networkOsdLarge => '大';

  @override
  String networkOsdBitrate(String value) {
    return '码率$value Mbps';
  }

  @override
  String networkOsdLoss(String value) {
    return '丢包$value%';
  }

  @override
  String get viewDetailedStats => '查看详细统计';

  @override
  String get statNetworkLatency => '网络延时';

  @override
  String get statFrameLatency => '帧延时';

  @override
  String get statFrameRate => '帧率';

  @override
  String get statBandwidth => '带宽占用';

  @override
  String get statPacketLoss => '丢包率';

  @override
  String get statConnectionTime => '连接时间';

  @override
  String get statTransportChannel => '传输通道';

  @override
  String get statEncryptedChannel => '加密通道';

  @override
  String get statSignalProtocol => '信令协议';

  @override
  String get statRelayProtocol => '中继协议';

  @override
  String get statHostIp => '被控端IP';

  @override
  String get statClientIp => '控制端IP';

  @override
  String get statClientVersion => '客户端版本';

  @override
  String get statClientSystem => '客户端系统';

  @override
  String get statResolution => '分辨率';

  @override
  String get statCodecMode => '编码模式';

  @override
  String get statColorFormat => '色彩格式';

  @override
  String get statDecoder => '解码方式';

  @override
  String get statHardwareDecode => '硬件解码';

  @override
  String get statRouteLanDirect => 'UDP 局域网直连';

  @override
  String get statRouteIpv6Direct => 'UDP IPv6 直连';

  @override
  String get statRouteP2pDirect => 'UDP P2P 直连';

  @override
  String get statRouteRelay => '云端中继';

  @override
  String statRouteRelayWithLocation(String location) {
    return '云端中继 ($location)';
  }

  @override
  String get compact2 => '精简';

  @override
  String get standard2 => '标准';

  @override
  String get detailed2 => '详细';

  @override
  String get appearance => '外观';

  @override
  String get light => '浅色';

  @override
  String get dark => '深色';

  @override
  String get about => '关于';

  @override
  String get aboutGithubRepository => 'GitHub开源地址';

  @override
  String get aboutGithubContributors => 'GitHub贡献者';

  @override
  String get aboutViewContributors => '在GitHub查看完整名单';

  @override
  String get aboutVersion => '软件版本号';

  @override
  String get aboutBuildHash => '编译Git哈希';

  @override
  String get aboutBuildInfoUnavailable => '不可用';

  @override
  String get aboutOpenSourceLicenses => '开源许可';

  @override
  String get aboutLinkFailed => '无法打开链接';

  @override
  String get checkForUpdates => '检查更新';

  @override
  String get checking => '正在检查…';

  @override
  String get signOut => '退出登录';

  @override
  String get restoreTheDefaultServer => '恢复默认官方服';

  @override
  String get changeDisplayName => '修改昵称';

  @override
  String get saving => '保存中…';

  @override
  String get bindEmail => '绑定邮箱';

  @override
  String get changeEmail => '更换绑定邮箱';

  @override
  String get currentEmail => '当前邮箱';

  @override
  String get currentPassword => '当前密码';

  @override
  String get newEmail => '新邮箱';

  @override
  String get confirm => '确认';

  @override
  String get setSignInPassword => '设置登录密码';

  @override
  String get confirmEmail => '确认邮箱';

  @override
  String get emailCode => '邮箱验证码';

  @override
  String get emailCodeSpamHint => '若未收到验证码邮件，请检查垃圾箱。';

  @override
  String get signInPassword8128Characters => '登录密码（8-128位）';

  @override
  String get confirmSignInPassword => '确认登录密码';

  @override
  String get exit => '退出';

  @override
  String get youLlReturnToTheAppAutomaticallyOnceAuthorized =>
      '授权完成后将自动返回应用并完成绑定';

  @override
  String get unlinkAccount => '解除账号绑定';

  @override
  String get working => '处理中…';

  @override
  String get unlink => '解绑';

  @override
  String get aLoginKeyLetsYouSignInToOsmiumWithoutAPasswordOr =>
      '使用登录密钥可免密码登录。已开启两步验证的账号仍需完成验证。';

  @override
  String get noLoginKeysYet => '暂未创建登录密钥';

  @override
  String get newKey => '新建密钥';

  @override
  String get remove => '移除';

  @override
  String get createLoginKey => '创建登录密钥';

  @override
  String get keyNameOptional => '密钥名称（可选）';

  @override
  String get creating => '创建中…';

  @override
  String get create => '创建';

  @override
  String get loginKeyCreated => '登录密钥已创建';

  @override
  String get thisKeyIsShownOnlyOnceCopyAndStoreItSomewhereSaf =>
      '密钥仅展示这一次，关闭后将无法再次查看，请立即复制并妥善保存。';

  @override
  String get copyKey => '复制密钥';

  @override
  String get iVeSavedIt => '我已保存';

  @override
  String get manageRecoveryEmail => '管理保密邮箱';

  @override
  String get addRecoveryEmail => '添加保密邮箱';

  @override
  String get change => '更换';

  @override
  String get newRecoveryEmail => '新保密邮箱';

  @override
  String get remove2 => '确认移除';

  @override
  String get osmiumUser => 'Osmium用户';

  @override
  String get noEmailBound => '未绑定邮箱';

  @override
  String get incomplete => '待完善';

  @override
  String get locked => '已锁定';

  @override
  String get forYourAccountSSecurityBindAnEmailAndSetASignInP =>
      '为了保障账号安全，请先绑定邮箱并设置登录密码。完成后即可使用远程开关机及修改个人资料。';

  @override
  String get forYourAccountSSecuritySetASignInPasswordFirstRe =>
      '为了保障账号安全，请先设置登录密码。设置完成后即可使用远程开关机及修改个人资料。';

  @override
  String get changeAvatar => '修改头像';

  @override
  String get avatarTitle => '头像';

  @override
  String get downloadAvatar => '下载头像';

  @override
  String get avatarSaved => '头像已保存';

  @override
  String get avatarSaveFailed => '头像保存失败，请重试';

  @override
  String get removeAvatarConfirm => '确定移除当前头像并恢复默认头像吗？';

  @override
  String get noAvatar => '暂无头像';

  @override
  String get avatarProfileRequired => '绑定邮箱并设置登录密码后即可更换头像';

  @override
  String get passwordRequired => '需先设密码';

  @override
  String get completeYourAccount => '请先完善账号';

  @override
  String get removeAvatar => '移除头像';

  @override
  String get notSet => '未设置';

  @override
  String get bindAnEmailFirst => '请先绑定邮箱';

  @override
  String get linkedPlatforms => '第三方平台绑定';

  @override
  String get tapToRetry => '点击重试';

  @override
  String get loading => '加载中…';

  @override
  String get googleAccount => 'Google账号';

  @override
  String get appleAccount => 'Apple账号';

  @override
  String get appleSignIn => '通过Apple登录';

  @override
  String get microsoftAccount => 'Microsoft账号';

  @override
  String get githubAccount => 'GitHub账号';

  @override
  String get qqAccount => 'QQ账号';

  @override
  String get wechatAccount => '微信账号';

  @override
  String get linked => '已绑定';

  @override
  String get link => '去绑定';

  @override
  String newVersionAvailable(Object version) {
    return '发现新版本 $version';
  }

  @override
  String linkedProviderAccount(Object provider) {
    return '已绑定$provider账号，之后可直接使用$provider登录';
  }

  @override
  String unlinkedProviderAccount(Object provider) {
    return '已解除$provider账号绑定';
  }

  @override
  String currentEmailValue(Object email) {
    return '当前邮箱：$email';
  }

  @override
  String linkProviderAccount(Object provider) {
    return '绑定$provider账号';
  }

  @override
  String completeProviderLinkInBrowser(Object provider) {
    return '请在打开的浏览器中完成$provider账号授权';
  }

  @override
  String confirmUnlinkProvider(Object provider) {
    return '确定要解除$provider账号的绑定吗？解除后将无法通过$provider登录当前账号。';
  }

  @override
  String lastUsedSuffix(Object time) {
    return ' | 最近使用$time';
  }

  @override
  String currentRecoveryEmailValue(Object email) {
    return '当前保密邮箱：$email';
  }

  @override
  String serverAddressHint(Object url) {
    return '留空使用默认官方服 ($url)，支持HTTPS地址或域名。';
  }

  @override
  String get auto => '自动';

  @override
  String get audioTransfer2 => '音频与传输';

  @override
  String durationHoursMinutes(Object hours, Object minutes) {
    return '$hours小时$minutes分钟';
  }

  @override
  String durationHours(Object hours) {
    return '$hours小时';
  }

  @override
  String durationMinutes(Object minutes) {
    return '$minutes分钟';
  }

  @override
  String durationSeconds(Object seconds) {
    return '$seconds秒';
  }

  @override
  String nameChangeCooldownWait(Object wait) {
    return '请在$wait后再修改名称';
  }

  @override
  String avatarChangeCooldownWait(Object wait) {
    return '请在$wait后再修改头像';
  }

  @override
  String emailChangeCooldownWait(Object wait) {
    return '邮箱每24小时最多更换一次，请在$wait后重试';
  }

  @override
  String recoveryEmailCooldownWait(Object wait) {
    return '请在$wait后再修改保密邮箱';
  }

  @override
  String passwordResetCooldownWait(Object wait) {
    return '密码每24小时最多重置一次，请在$wait后重试';
  }

  @override
  String networkError(Object error) {
    return '网络连接失败: $error';
  }

  @override
  String requestFailedWithStatus(Object status) {
    return '请求失败($status)';
  }

  @override
  String remotePowerFailedWithStatus(Object status) {
    return '远程电源操作失败($status)';
  }

  @override
  String get dailySignUpLimitReached => '今日注册用户已达上限';

  @override
  String get displayNameChangeCooldown => '名称刚修改过，请稍后再试';

  @override
  String get avatarChangeCooldown => '头像刚修改过，请稍后再试';

  @override
  String get emailCanBeChangedOnceEvery24HoursTryAgainLater =>
      '邮箱每24小时最多更换一次，请稍后再试';

  @override
  String get recoveryEmailCanBeChangedOnlyOnceEvery24Hours => '保密邮箱每24小时仅可修改一次';

  @override
  String get passwordCanBeResetOnceEvery24HoursTryAgainLater =>
      '密码每24小时最多重置一次，请稍后再试';

  @override
  String get enterAValidEmailAddress2 => '请输入有效的电子邮箱地址';

  @override
  String get theEmailAddressesDonTMatch => '邮箱地址不匹配';

  @override
  String get noRecoveryEmailSet => '未设置保密邮箱';

  @override
  String get thisEmailIsAlreadyInUse => '该邮箱已被使用';

  @override
  String get theRecoveryEmailCanTBeTheSameAsThePrimaryEmail => '保密邮箱不能与主邮箱相同';

  @override
  String get tooManyIncorrectEmailAttemptsTryAgainLater => '邮箱错误次数过多，请稍后再试';

  @override
  String get thePasswordCanTMatchYourUsernameOrEmail => '密码不能与用户名或邮箱相同';

  @override
  String get enterAValidDisplayName => '请输入有效的用户名称';

  @override
  String get theAvatarImageIsInvalidOrTooLarge => '头像图片无效或超出大小限制';

  @override
  String get incorrectEmailOrPassword => '邮箱或密码错误';

  @override
  String get thisEmailIsAlreadyRegistered => '该电子邮箱已被注册';

  @override
  String get noAccountFoundForThisEmail => '未找到该邮箱对应的账户';

  @override
  String get theAccountIsLockedUnlockItFirst => '账号已锁定，请先解锁';

  @override
  String get theCodeExpiredRequestANewOne => '验证码已过期，请重新获取';

  @override
  String get incorrectCode => '验证码不正确';

  @override
  String get tooManyIncorrectCodesRequestANewOne => '验证码错误次数过多，请重新获取';

  @override
  String get codesAreBeingRequestedTooOftenTryAgainLater => '验证码发送过于频繁，请稍后再试';

  @override
  String get thisServerHasnTConfiguredEmailDeliveryYet => '服务器暂未配置验证码邮件服务';

  @override
  String get mailRejected => '邮件被收件服务器拒收，请核对邮箱地址或更换验证方式。';

  @override
  String get errorCodeReference => '错误码对照表';

  @override
  String get errorCodeReferenceOpen => '查看对照表';

  @override
  String get errorCodeReferenceUnavailable => '无法读取本地错误码对照表。';

  @override
  String get couldnTSendTheCodeEmailTryAgainLater => '验证码邮件发送失败，请稍后重试';

  @override
  String get theMailServerTimedOutTryAgainLater => '等待邮件服务器响应超时，请稍后重试';

  @override
  String get tooManyRequestsTryAgainLater => '请求过于频繁，请稍后再试';

  @override
  String get theServiceIsTemporarilyUnavailableTryAgainLater => '服务暂不可用，请稍后重试';

  @override
  String get bindAnEmailAndSetASignInPasswordBeforeDoingThis =>
      '请先绑定邮箱并设置登录密码后再进行此操作';

  @override
  String get thisAccountAlreadyHasASignInPassword => '当前账号已设置登录密码';

  @override
  String get thisAccountIsAlreadyLinkedToAnotherOsmiumAccount =>
      '该账号已绑定其他Osmium账号';

  @override
  String get thisAccountIsAlreadyLinkedToThatPlatform => '当前账号已绑定该平台';

  @override
  String get thisSignInMethodIsnTSupported => '不支持该登录方式';

  @override
  String get signInAuthorizationTimedOutPleaseTryAgain => '登录授权已超时，请重试';

  @override
  String get thisSignInMethodIsnTAvailableYetTryAgainLaterOrS =>
      '暂不支持该登录方式，请稍后再试或使用邮箱登录';

  @override
  String get youVeReachedTheLoginKeyLimit10 => '登录密钥数量已达上限（最多10个）';

  @override
  String get thisAppVersionIsNoLongerSupportedUpdateToTheLate =>
      '当前客户端版本已停用，请更新到最新版本';

  @override
  String get deviceIdConflictPleaseTryAgain => '设备 ID 发生冲突，请重试';

  @override
  String get yourSessionExpiredPleaseSignInAgain => '登录状态已失效，请重新登录';

  @override
  String get verificationFailed => '验证失败';

  @override
  String get canTReachTheAccountServiceCheckYourNetworkAndTry =>
      '无法连接到账号服务，请检查网络后重试';

  @override
  String get authorizationWasnTCompletedPleaseTryAgain => '授权未完成，请重试';

  @override
  String get notSignedIn => '未登录';

  @override
  String get couldnTLoadLinkedPlatformAccounts => '获取第三方账号绑定信息失败';

  @override
  String get couldnTUnlinkPleaseTryAgain => '解除绑定失败，请重试';

  @override
  String get yourSignInCredentialsExpired => '登录凭证已失效';

  @override
  String get theQrCodeExpiredRefreshItOnThePcAndScanAgain =>
      '二维码已过期，请在电脑端刷新后重扫';

  @override
  String get theSignInQrCodeDoesnTExistOrHasExpired => '登录二维码不存在或已失效';

  @override
  String get qrCodeSignatureCheckFailed => '二维码签名校验失败';

  @override
  String get theQrCodeChangedPleaseScanAgain => '该二维码状态已变更，请重新扫码';

  @override
  String get checkTheSignInDetailsBeforeConfirming => '请先核对登录信息后再确认';

  @override
  String get thisSignInRequestWasCancelled => '该登录请求已取消';

  @override
  String get theAccountIsLockedSoQrSignInCanTBeAuthorized => '账号已锁定，无法授权扫码登录';

  @override
  String get tooManyAttemptsTryAgainLater => '操作过于频繁，请稍后再试';

  @override
  String get signInToYourOsmiumAccountFirst => '请先登录Osmium账号';

  @override
  String get theVerificationAddressHasAnUnexpectedDomainReque =>
      '验证地址域名异常，已拒绝请求';

  @override
  String get couldnTLoadTheAccount => '获取账号信息失败';

  @override
  String get couldnTUpdateTheProfile => '更新资料失败';

  @override
  String get couldnTFindTheAccount => '查找账号失败';

  @override
  String get couldnTUpdateTheEmail => '更新邮箱失败';

  @override
  String get couldnTUpdateTheRecoveryEmail => '更新保密邮箱失败';

  @override
  String get couldnTRemoveTheRecoveryEmail => '移除保密邮箱失败';

  @override
  String get couldnTLoadTheDeviceList => '获取设备列表失败';

  @override
  String get couldnTLoadQuickLaunchApps => '获取快速启动列表失败';

  @override
  String get remotePowerIsOffOnTheTargetPc => '目标电脑未开启远程开关机功能';

  @override
  String get theTargetDeviceDoesnTSupportRemotePowerYetOrItsM =>
      '目标设备暂不支持远程开关机，或尚未获取到网卡MAC地址';

  @override
  String get tooManyPowerActionsWaitAFewSecondsAndTryAgain =>
      '电源操作过于频繁，请稍候几秒后再试';

  @override
  String get theTargetPcIsOfflineSoItCanTBeShutDownOrRestarte =>
      '目标电脑当前离线，无法执行关机或重启';

  @override
  String get remotePowerCanTBeAppliedToThisDevice => '无法对当前设备执行远程电源操作';

  @override
  String get theAccountIsLockedSoRemotePowerIsnTAvailable => '账号已锁定，无法执行远程电源操作';

  @override
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass2 =>
      '为了保障设备安全，请先在「我的」中绑定邮箱并设置登录密码，完成后即可使用远程开关机功能';

  @override
  String get onlyDevicesSignedInToTheSameAccountCanControlThe =>
      '仅限登录同一账户的设备可操作目标计算机';

  @override
  String get yourSessionIsInvalidOrYouCanTControlThisDevice => '登录状态无效或无权操作该设备';

  @override
  String get signInToTheSameAccountBeforeUsingRemotePower =>
      '请先登录同一账户后再执行远程电源操作';

  @override
  String get missingSignInCredentialsPleaseTryAgain => '登录凭证缺失，请重试';

  @override
  String get onlySignedInAccountsInGoodStandingCanStartARemot =>
      '仅已登录且状态正常的账户可发起远程控制，被控无需登录';

  @override
  String get youVeReachedTheDailyRemoteSessionSecurityThresho =>
      '当日远控次数已达安全验证阈值，请先完成人机验证';

  @override
  String get thisAccountIsLockedUnlockItFirst => '该账户当前处于安全锁定状态，请先解锁';

  @override
  String get theHostAccountBlockedYouSoYouCanTStartARemoteSes =>
      '被控端账户已将您拉黑，无法发起远程控制';

  @override
  String get theTargetDeviceIsOffline => '目标设备当前不在线';

  @override
  String get remoteControlIsDisabledOnTheTargetDevice => '目标设备已关闭允许远程控制';

  @override
  String get incompatibleRemoteVersions => '两台设备的Osmium版本不兼容，请更新两端的Osmium后重试。';

  @override
  String get youCanTConnectToThisDeviceItself => '不能连接本机自身';

  @override
  String get encryptionSettingsDonTMatchTheHostAndTheControll =>
      '加密传输设置不一致，需被控端与主控端同时开启或关闭';

  @override
  String get incorrectAccessCodeTheHostDeclinedTheConnection =>
      '远控代码不正确，对方拒绝接入';

  @override
  String get anotherDeviceIsAlreadyControllingTheTarget => '目标设备正在被其他设备远程控制';

  @override
  String get theOtherSideDeclinedThisConnection => '对方已拒绝本次连接';

  @override
  String get thePcDoesnTHaveTheVirtualExtendedDisplayDriverYe =>
      '电脑端尚未安装虚拟扩展显示器驱动，请在电脑端安装后重试';

  @override
  String get thePcCouldnTCreateTheVirtualExtendedDisplayPleas =>
      '电脑端创建虚拟扩展显示器失败，请重试';

  @override
  String get wirelessExtendedDisplayOnlyWorksBetweenDevicesOn =>
      '无线扩展显示器仅支持同一账号下的设备使用';

  @override
  String get theTargetDeviceDoesnTSupportWirelessExtendedDisp =>
      '目标设备不支持无线扩展显示器功能（仅支持 Windows 电脑）';

  @override
  String get thePcCouldnTStartExtendedScreenStreaming => '电脑端启动扩展屏幕串流失败';

  @override
  String get theHostDeclinedTheConnection => '目标主机拒绝连接';

  @override
  String get failedToLoadTheNativeEngineLibraryOnlyAndroidDev =>
      '原生引擎库加载失败，仅支持Android设备运行';

  @override
  String get notConnectedToSignalingCheckYourNetworkAndTryAga =>
      '信令服务未连接，请检查网络后重试';

  @override
  String get contactingTheHost => '正在联络目标主机';

  @override
  String get keyGenerationFailed => '密钥生成失败';

  @override
  String get signalingDisconnectedPleaseTryAgain => '信令连接已断开，请重试';

  @override
  String get connectionTimedOutMakeSureTheTargetDeviceIsOnlin =>
      '连接超时，请确认目标设备在线';

  @override
  String get encryptionMismatchTheHostAndControllerMustBothEn =>
      '加密设置不一致：主机和控制器必须同时启用或关闭加密传输';

  @override
  String get verifyingTheSecurityKey => '正在验证安全密钥';

  @override
  String get invalidAccessCode => '访问码无效';

  @override
  String get keyNegotiationFailed => '密钥协商失败';

  @override
  String get probingForADirectConnection => '正在探测网络直连';

  @override
  String get failedToInitializeTheTransport => '网络传输初始化失败';

  @override
  String get establishingADirectConnection => '正在建立网络直连';

  @override
  String get connectingToTheCloudRelay => '正在连接云端中继';

  @override
  String get cloudRelayConnectionFailed => '云端中继连接失败';

  @override
  String get bothDirectAndRelayConnectionsFailed => '直连与云端中继均失败';

  @override
  String get startingHardwareLowLatencyDecoding => '正在启动硬件低延迟解码';

  @override
  String get streamAuthenticationFailed => '流媒体鉴权失败';

  @override
  String get failedToInitializeTheVideoCanvas => '视频渲染画布初始化失败';

  @override
  String get failedToStartTheDecoder => '解码会话启动失败';

  @override
  String get wirelessExtendedDisplayConnected => '无线扩展显示器已连接';

  @override
  String get connected => '已连接';

  @override
  String get refreshingSignInState => '正在刷新登录状态';

  @override
  String get securityCheckCancelled => '已取消安全人机验证';

  @override
  String get theHostCouldnTToggleMutePleaseTryAgain => '被控端静音切换失败，请重试';

  @override
  String get theHostCouldnTAttachTheVirtualAudioDevicePleaseT =>
      '被控端虚拟音频设备挂载失败，请重试';

  @override
  String get theHostSVirtualAudioDriverIsnTReadySoItCanTBeEna =>
      '被控端虚拟音频驱动未就绪，无法启用';

  @override
  String get theHostEndedTheSession => '被控端已主动断开连接';

  @override
  String get theHostCouldnTStartScreenCapture => '被控端屏幕采集初始化失败';

  @override
  String get hardwareEncodingIsnTAvailableOnTheHostSwitchToAu =>
      '被控端硬件编码不可用，请改用自动编码或检查显卡驱动';

  @override
  String get theHostDoesnTSupportThisEncodingConfiguration => '被控端不支持当前编码配置';

  @override
  String get theHostSVideoEncoderFailedToStart => '被控端视频编码器初始化失败';

  @override
  String get grantMicrophoneAccess => '请授予麦克风权限';

  @override
  String get canTStartTheMicrophone => '无法启动麦克风';

  @override
  String get connectAnExternalMouseThatSupportsCapture => '请连接支持捕获的外接鼠标';

  @override
  String get clipboardIsEmpty => '剪贴板为空';

  @override
  String get theRemoteSessionEnded => '远程会话已结束。';

  @override
  String get thatFolderDoesnTExistOnTheTargetPcCheckThePath =>
      '目标计算机上不存在该目录，请检查路径是否正确';

  @override
  String get noRunnableExecutableFoundInTheTargetFolder =>
      '目标目录中未找到有效的可执行二进制文件';

  @override
  String get theAppExitedBeforeAWindowAppeared => '程序启动后已提前退出，未检测到前台窗口';

  @override
  String get timedOutWaitingForTheAppWindowCheckTheTargetPc =>
      '等待程序窗口抵达前台超时，请检查目标计算机状态';

  @override
  String get theTargetPcIsInAnotherRemoteSessionTryAgainLater =>
      '目标计算机当前正在进行其他远程会话，请稍后再试';

  @override
  String get noPermissionToAccessThatFolderOnTheTargetPc => '无权访问目标计算机上的该目录';

  @override
  String get theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau =>
      '目标计算机当前离线，无法校验并启动程序';

  @override
  String get theTargetDeviceIsnTOnTheSignedInAccount => '目标设备不属于当前登录账户，无法操作';

  @override
  String get quickLaunchIsDisabledOnTheTargetPc => '目标计算机未开启快速启动功能';

  @override
  String get remoteControlIsnTAllowedOnTheTargetPc => '目标计算机未允许远程控制';

  @override
  String get youCanTStartARemoteSessionOnThisDevice => '无法对当前设备发起远程控制';

  @override
  String get signInToTheSameAccountBeforeUsingQuickLaunch => '请先登录同一账户后再使用快速启动';

  @override
  String get launchFailedCheckYourNetworkAndTheTargetPcThenTr =>
      '启动失败，请检查网络与目标计算机状态后重试';

  @override
  String get notConnectedToSignalingYetTryAgainShortly => '尚未连接到信令服务器，请稍候重试';

  @override
  String get checksPassedLaunchingTheAppAndWaitingForItsWindo =>
      '校验通过，正在启动程序并等待窗口抵达前台…';

  @override
  String get signalingIsnTAvailableTryAgainShortly => '信令连接不可用，请稍后重试';

  @override
  String get theAppWindowIsReadyStartingRemoteControl => '程序窗口已抵达前台，正在启动远程控制…';

  @override
  String get remotePowerWorksOnlyOnComputersOnTheSameAccount =>
      '仅支持对同账户电脑设备执行远程电源操作';

  @override
  String get remotePowerActionFailed => '远程电源操作失败';

  @override
  String tooManyAttemptsWait(Object seconds) {
    return '操作过于频繁，请等待$seconds秒后再试';
  }

  @override
  String directRetry(Object attempt, Object max) {
    return '直连通道重试中（第$attempt/$max次）…';
  }

  @override
  String relayQueue(Object position, Object total) {
    return '中继满载，排队第 $position 位，共 $total 人';
  }

  @override
  String connectionError(Object error) {
    return '连接异常: $error';
  }

  @override
  String savedFilesToOsmiumFolder(Object count) {
    return '已保存 $count 个文件到「文件」中的 OsmiumReceived';
  }

  @override
  String receivedFiles(Object count) {
    return '已接收$count个文件';
  }

  @override
  String codecHardwareUnavailable(Object codec) {
    return '被控端不支持或无法启动 $codec 硬件编码，请切换编码格式或改用自动编码';
  }

  @override
  String codecModeUnsupported(Object codec) {
    return '被控端不支持当前 $codec 编码模式';
  }

  @override
  String codecInitFailed(Object codec) {
    return '被控端 $codec 视频编码器初始化失败';
  }

  @override
  String switchingDisplay(Object index) {
    return '正在切换显示器$index';
  }

  @override
  String connectionDeclinedWithCode(Object code) {
    return '连接被拒绝 - $code';
  }

  @override
  String deviceAlreadyOnline(Object name) {
    return '「$name」当前已处于在线状态，无需唤醒。';
  }

  @override
  String wakeRelayed(Object count, Object name) {
    return '已向「$name」发送远程开机信号（通过本机局域网及$count台在线设备协助唤醒），请等待15-60秒。';
  }

  @override
  String wakeLocal(Object name) {
    return '已通过本机局域网向「$name」发送远程开机信号。若不在同一Wi-Fi/局域网，需目标局域网内有同账号在线电脑协助唤醒。';
  }

  @override
  String restartSent(Object name, Object seconds) {
    return '已向「$name」发送远程重启指令，目标电脑将在约$seconds秒后重启。';
  }

  @override
  String shutdownSent(Object name, Object seconds) {
    return '已向「$name」发送远程关机指令，目标电脑将在约$seconds秒后关机。';
  }

  @override
  String get enterAValidAddressAndPort => '请输入有效的地址和端口。';

  @override
  String get thisRuleIsAlreadyInUse => '这条规则正在使用。';

  @override
  String get theRemoteSideDoesnTSupportPortMappingOrTheTransp =>
      '对端不支持端口映射，或当前传输通道不可用。';

  @override
  String get theHostRejectedThisMapping => '被控端拒绝了此映射。';

  @override
  String get theHostCanTEnableThisMappingRightNow => '被控端暂时无法启用此映射。';

  @override
  String get theLocalPortIsInUseOrCanTBeBound => '本地端口已被占用或无法监听。';

  @override
  String get timedOutWaitingForTheHostToConfirm => '等待被控端确认超时。';

  @override
  String get chat => '气泡';

  @override
  String get radial => '圆盘';

  @override
  String get mic => '麦';

  @override
  String get menu => '菜单';

  @override
  String get thirdPerson => '第三人称';

  @override
  String get crouch => '蹲';

  @override
  String get prone => '趴';

  @override
  String get jump => '跳';

  @override
  String get engineIsnTReady => '引擎未就绪';

  @override
  String get theHostRefusedTheTransfer => '主机拒绝接收';

  @override
  String get transferTimedOut => '传输超时';

  @override
  String fileTooLarge(int maxMb) {
    return '文件过大（最大 $maxMb MB）';
  }

  @override
  String get couldnTReadSelectedFile => '无法读取所选文件';

  @override
  String get hostDisabledFileTransfer => '被控端未开启文件传输';

  @override
  String get receiverFailedToSaveFile => '接收端未能保存文件';

  @override
  String get grantStorageAccess => '请授予文件访问权限';

  @override
  String get sessionEnded => '会话已结束';

  @override
  String portMappingSummary(
    int localPort,
    String targetAddress,
    int targetPort,
  ) {
    return '本机 :$localPort → $targetAddress:$targetPort';
  }

  @override
  String touchLayoutLimit(int limit) {
    return '最多可保存$limit个方案。';
  }

  @override
  String get touchLayoutTooLarge => '每个方案不得超过16KB。';

  @override
  String get touchLayoutButtonLimit => '每个方案最多100个控件。';

  @override
  String get touchLayoutsOffline => '暂时无法连接云端，仍可使用本机保存的方案。';

  @override
  String get touchLayoutsConflict => '已同步最新方案，请重新应用本次修改。';

  @override
  String get touchLayoutsSaveFailed => '方案保存失败，请重试。';

  @override
  String get touchLayoutsSync => '刷新云端方案';

  @override
  String get touchLayoutsOnDevice => '导入本机方案';

  @override
  String get touchLayoutsMy => '我的方案';

  @override
  String get touchLayoutsBuiltIn => '内置方案';

  @override
  String get touchLayoutsSearch => '搜索方案';

  @override
  String touchLayoutsCount(int count, int limit) {
    return '$count/$limit个方案';
  }

  @override
  String get touchLayoutsNone => '没有匹配的方案';

  @override
  String get touchLayoutToggle => '点按锁定或松开';

  @override
  String get touchLayoutAimDrag => '按住时可拖动视角';

  @override
  String get touchButtonName => '按键名称';

  @override
  String get touchButtonReset => '恢复默认';

  @override
  String get touchRenamePreset => '重命名方案';

  @override
  String get touchButtonTextRejected => '按键文本未通过审核，请修改后重试。';

  @override
  String get touchLayoutConfirmDelete => '删除此方案？';

  @override
  String get touchLayoutSaved => '方案已保存。';

  @override
  String get touchLayoutDeleted => '方案已删除。';

  @override
  String get touchEditorBlank => '新建空白方案';

  @override
  String get touchEditorCopyAndEdit => '创建副本并编辑';

  @override
  String get touchEditorDiscard => '放弃未保存的修改？';

  @override
  String get touchEditorDiscardAction => '放弃修改';

  @override
  String touchEditorNameLength(int max) {
    return '请输入1至$max个字符。';
  }

  @override
  String get touchToolbarMove => '拖动工具栏';

  @override
  String get touchToolbarExpand => '展开工具栏';

  @override
  String get touchToolbarCollapse => '收起工具栏';

  @override
  String get layoutExchangeTitle => '键位模板';

  @override
  String get layoutExchangeDetails => '模板详情';

  @override
  String get layoutExchangePublisher => '发布者';

  @override
  String get layoutExchangeComponents => '模板组件';

  @override
  String get layoutExchangeLike => '点赞';

  @override
  String get layoutExchangeUnlike => '取消点赞';

  @override
  String get layoutExchangeFavorite => '收藏';

  @override
  String get layoutExchangeUnfavorite => '取消收藏';

  @override
  String get layoutExchangeFavoritesOnly => '只看收藏';

  @override
  String get layoutExchangeUpdate => '更新模板';

  @override
  String get layoutExchangeUpdated => '模板已更新。';

  @override
  String get layoutExchangeUpdateRejected => '更新未通过敏感词审核，原版本已保留。';

  @override
  String get layoutExchangeTemplateEmpty => '请至少添加一个模板按键。';

  @override
  String get layoutExchangeInbox => '收件箱';

  @override
  String get layoutExchangeMarket => '模板商城';

  @override
  String get layoutExchangeMine => '发布记录';

  @override
  String get layoutExchangeShare => '分享方案';

  @override
  String get layoutExchangePublish => '发布到商城';

  @override
  String get layoutExchangeRecipient => '收件人的账户邮箱';

  @override
  String get layoutExchangeDescription => '简介';

  @override
  String get layoutExchangeDescriptionLimit => '简介最多300字。';

  @override
  String get layoutExchangeEmailInvalid => '请输入有效的邮箱地址。';

  @override
  String get layoutExchangeIcon => '选择图标';

  @override
  String get layoutExchangeIconInvalid => '请选择8 MB以内的JPG或PNG图片。';

  @override
  String get layoutExchangeRemoveIcon => '移除图标';

  @override
  String get layoutExchangeAccept => '确认接收';

  @override
  String get layoutExchangeAcceptPrompt => '接收此键位模板并加入我的模板？';

  @override
  String get layoutExchangeAdd => '加入我的模板';

  @override
  String get layoutExchangeImported => '已加入我的模板。';

  @override
  String get layoutExchangePublished => '已发布';

  @override
  String get layoutExchangeRejected => '未通过审核';

  @override
  String get layoutExchangeDelete => '删除发布';

  @override
  String get layoutExchangeDeleteConfirm => '删除已提交的公共方案？';

  @override
  String get layoutExchangeDeleted => '公共方案已删除。';

  @override
  String get layoutExchangeShareSubmitted => '已提交分享请求。收件人可在键位工坊的收件箱查看，无需等待邮件。';

  @override
  String get layoutExchangeShareLimit => '今日分享次数已用完，请明天再试。';

  @override
  String get layoutExchangeMarketLimit => '今日已达5个商城模板的提交上限。';

  @override
  String get layoutExchangeMore => '下一页';

  @override
  String get layoutExchangePrevious => '上一页';

  @override
  String get layoutExchangeGame => '游戏标准名称';

  @override
  String get layoutExchangeGameRequired => '请填写游戏标准名称。';

  @override
  String get layoutExchangeGameFilter => '按游戏筛选';

  @override
  String get layoutExchangeAllGames => '全部游戏';

  @override
  String get layoutExchangeSearch => '搜索名称或ID';

  @override
  String layoutExchangeIdentifier(String id) {
    return '模板ID-$id';
  }

  @override
  String layoutExchangeEngagement(int uses, int shares) {
    return '$uses人使用 - $shares人接收分享';
  }

  @override
  String get extendedDisplayResolution => '副屏分辨率';

  @override
  String get extendedDisplayCustomResolution => '自定义分辨率';

  @override
  String extendedDisplayConfigureInvite(String device) {
    return '$device请求将本设备用作Windows无线扩展显示器。';
  }

  @override
  String extendedDisplayNativeResolution(int width, int height) {
    return '手机原生分辨率$width×$height';
  }

  @override
  String get extendedDisplayInvalidResolution =>
      '请输入偶数像素值，宽度320至8192，高度320至4320。';

  @override
  String get extendedDisplayWidth => '宽度（像素）';

  @override
  String get extendedDisplayHeight => '高度（像素）';

  @override
  String get extendedDisplayApplyAndReconnect => '应用并重连';

  @override
  String get extendedDisplayChange => '更改';

  @override
  String get layoutWorkshopCloudQuota => '云端配额';

  @override
  String layoutWorkshopCloudUsage(int used, int limit, int remaining) {
    return '已用$used/$limit套 - 剩余$remaining套';
  }

  @override
  String get layoutWorkshopQuotaSignIn => '登录后查看云端配额';

  @override
  String get layoutWorkshopQuotaLoading => '正在读取云端配额…';

  @override
  String get layoutWorkshopQuotaUnavailable => '暂无法获取云端配额';

  @override
  String get layoutWorkshopBuiltIn => '系统内置';

  @override
  String get layoutWorkshopOnCloud => '已上云';

  @override
  String get layoutWorkshopLocalOnly => '未上云';

  @override
  String get layoutWorkshopCloudStatusUnknown => '上云状态待确认';

  @override
  String get layoutWorkshopUploadToCloud => '一键上云';

  @override
  String get layoutWorkshopRemoveFromCloud => '从云端移除';

  @override
  String get layoutWorkshopRemoveFromCloudHint => '移除后，这台设备仍可使用本地副本。';

  @override
  String get layoutWorkshopRemovedFromCloud => '已从云端移除并保留本地副本';

  @override
  String get clipboardInlineLimit => '剪贴板同步上限';

  @override
  String get clipboardInlineLimitDetails => '超过此上限时显示剪贴板过大。';

  @override
  String clipboardSettingRange(int maximum) {
    return '请输入 1 到 $maximum 之间的整数。';
  }

  @override
  String get clipboardSyncing => '正在同步剪贴板';

  @override
  String get clipboardSynced => '剪贴板已同步';

  @override
  String get clipboardTooLargeToPaste => '剪贴板过大，无法粘贴';

  @override
  String get clipboardTransferFailed => '剪贴板未同步';

  @override
  String get clipboardHostDenied => '被控端未允许同步剪贴板';

  @override
  String get clipboardTransferDisabled => '剪贴板同步已关闭';

  @override
  String get themeColor => '主题色';

  @override
  String get themeColorCustom => '自定义颜色';

  @override
  String get themeColorReset => '恢复默认';

  @override
  String get themeColorHexHint => '十六进制颜色（如#64748B）';

  @override
  String get themeColorInvalidHex => '请输入6位十六进制颜色，例如#64748B。';

  @override
  String get themeColorPreview => '效果预览';

  @override
  String get themeColorTiffanyCream => '蒂芙尼蓝与奶酪色';

  @override
  String get themeColorMint => '薄荷青';

  @override
  String get themeColorSkyBlue => '晴空蓝';

  @override
  String get themeColorIndigo => '靛青蓝';

  @override
  String get themeColorViolet => '星云紫';

  @override
  String get themeColorSakura => '樱花粉';

  @override
  String get themeColorCoral => '珊瑚红';

  @override
  String get themeColorAmber => '琥珀橙';

  @override
  String get themeColorEmerald => '翡翠绿';

  @override
  String get themeColorSlate => '石板灰';

  @override
  String get cropAvatarTitle => '裁切头像';

  @override
  String get cropAvatarHint => '拖动或双指缩放调整头像区域';

  @override
  String get cropAvatarRotate => '旋转';

  @override
  String get cropAvatarReset => '重置';

  @override
  String get cropAvatarCancel => '取消';

  @override
  String get cropAvatarConfirm => '确认并上传';

  @override
  String get editDeviceAnnotations => '备注和颜色标签';

  @override
  String get deviceNote => '设备备注';

  @override
  String get deviceTagColor => '标签颜色';

  @override
  String get deviceAnnotationsSaveFailed => '保存失败，请稍后重试';

  @override
  String get deviceTagNone => '默认颜色';

  @override
  String get deviceTagBlue => '蓝色';

  @override
  String get deviceTagGreen => '绿色';

  @override
  String get deviceTagOrange => '橙色';

  @override
  String get deviceTagRed => '红色';

  @override
  String get deviceTagPurple => '紫色';

  @override
  String deviceNoteLimit(int limit) {
    return '备注最多$limit个字符';
  }

  @override
  String get messageCenter => '消息中心';

  @override
  String get messageCenterUnread => '消息中心，有新消息';

  @override
  String get messageCenterEmpty => '暂无消息';

  @override
  String get messageCenterLoadFailed => '消息加载失败，请重试。';

  @override
  String get messageCenterMore => '加载更多';

  @override
  String get avatarReviewPending => '审核中';

  @override
  String get avatarReviewApproved => '头像已通过审核并更新。';

  @override
  String get avatarReviewRejected => '头像未通过审核，请查看消息中心。';

  @override
  String get avatarReviewUnavailable => '头像审核暂时不可用，请稍后重新上传。';

  @override
  String get avatarReviewRejectedTitle => '头像未通过审核';

  @override
  String get layoutIconPending => '图标审核中，审核通过后自动发布。';

  @override
  String get layoutIconUnavailable => '图标审核暂时不可用，请稍后重新提交。';

  @override
  String get layoutIconUpdateRejected => '新图标未通过审核，已保留原方案。';

  @override
  String get layoutIconRejectedTitle => '按键方案图标未通过审核';

  @override
  String get layoutIconRejectedBody =>
      '你提交的按键方案图标未通过审核，本次更改未发布。请在发布记录中更换符合社区规范的图标后重新提交。';

  @override
  String get avatarReviewRejectedBody =>
      '你提交的头像未通过审核，原头像已保留。请选择符合社区规范的清晰静态图片，在账户设置中重新上传。';

  @override
  String get layoutShareMessageTitle => '收到新的键位方案';

  @override
  String layoutShareMessageBody(String name) {
    return '对方向你分享了键位方案“$name”。';
  }

  @override
  String get layoutShareGuide =>
      '打开我的-键位工坊-收件箱，选择该方案，检查按键后点击确认接收。分享自发送起30天内有效。';

  @override
  String get layoutShareAccepted => '你已接收这份方案，可在我的方案中查看。';

  @override
  String get layoutShareSender => '分享者';

  @override
  String get layoutShareMissingEmail => '未绑定邮箱';

  @override
  String get layoutShareDisclosure => '请填写对方已绑定的邮箱。收件人可看到你的用户名、头像和账号邮箱。';

  @override
  String get messageCenterDelete => '删除消息';

  @override
  String get messageCenterDeleteTitle => '永久删除这条消息？';

  @override
  String get messageCenterDeleteBody => '这条消息将从你的云端消息中心和所有已登录设备中移除，无法恢复。';

  @override
  String get messageCenterDeleteFailed => '未能删除消息，请刷新后重试。';

  @override
  String get messageCenterDeleteSignIn => '请先登录再删除消息。';

  @override
  String get messageCenterMarkAllRead => '一键已读';

  @override
  String get appBackground => '背景图';

  @override
  String get appBackgroundHint => '自动保存本地副本，移除时保留原图。';

  @override
  String get appBackgroundFile => '选择本地图片';

  @override
  String get appBackgroundUrl => '使用图片链接';

  @override
  String get appBackgroundUrlHint => '请输入有效的图片直链，建议使用HTTPS。';

  @override
  String get appBackgroundImportError => '无法载入背景图，请检查图片或链接。文件不能超过64MB。';

  @override
  String get appBackgroundRemoveError => '无法删除背景图副本，请稍后重试。';

  @override
  String get appBackgroundAccent => '从背景图自动取色';

  @override
  String get appBackgroundAccentHint => '更换背景图时自动调整主题色。';

  @override
  String get appBackgroundNeutral => '未提取到明显的颜色，继续使用原主题色。';

  @override
  String get signInToSyncDevices => '登录后可同步设备，一键连接。';

  @override
  String get lanDevices => '局域网设备';

  @override
  String get lanTab => '局域网';

  @override
  String get lanScanSettings => '扫描与设置';

  @override
  String get lanLayout => '设备列表位置';

  @override
  String get lanTabLayout => '独立标签';

  @override
  String get lanHomeLayout => '首页入口';

  @override
  String get lanEmpty => '还没有配对的电脑';

  @override
  String get offlineDevices => '离线设备';

  @override
  String get lanPairedTab => '已配对，可在“局域网”中连接';

  @override
  String get scanQrCode => '扫一扫';

  @override
  String get scanFromAlbum => '从相册选择';

  @override
  String get noQrCodeInImage => '图片中未识别到二维码';

  @override
  String get invalidQrCode => '二维码无效或不合法';

  @override
  String get lanScanPair => '扫码配对';

  @override
  String get lanScanHint => '扫描可信电脑上的配对二维码';

  @override
  String get lanAlreadyPaired => '已配对，可直接连接';

  @override
  String get lanPairSuccess => '配对成功';

  @override
  String get lanEntryHint => '同一网络下，无需登录即可配对';

  @override
  String get lanIntro => '请先在电脑上开启局域网控制。手机仅能发起连接。';

  @override
  String get lanSearch => '刷新';

  @override
  String get lanScanning => '正在查找电脑…';

  @override
  String get lanNearby => '附近的电脑';

  @override
  String get lanSaved => '已配对';

  @override
  String get lanOffline => '离线或未开启局域网控制';

  @override
  String get lanNoPeers => '未找到电脑。请连接同一网络，或手动添加。';

  @override
  String get lanManual => '手动添加';

  @override
  String get lanAddress => '电脑的局域网IPv4地址';

  @override
  String get lanPort => '端口';

  @override
  String get lanProbe => '查找';

  @override
  String get lanPair => '配对';

  @override
  String get lanVerify => '等待电脑确认';

  @override
  String get lanVerifyHint => '确认两边配对码一致后，在电脑上点允许。';

  @override
  String get lanReject => '取消配对';

  @override
  String get lanForget => '取消配对';

  @override
  String get lanForgetHint => '下次连接需重新配对。要撤销手机权限，请同时在电脑上取消配对。';

  @override
  String get lanControl => '连接';

  @override
  String get lanUnavailable => '电脑未响应。请检查网络、本地网络权限和电脑的局域网设置。';

  @override
  String get lanInvalidAddress => '请输入同一局域网中电脑的IPv4地址和端口（1024至65535）。';

  @override
  String get lanIdentityMismatch => '设备证书不匹配，已停止连接。请核实电脑身份后重新配对。';

  @override
  String get lanPairClosed => '请在电脑上允许新设备配对，或更新电脑端。';

  @override
  String get lanDenied => '配对已拒绝或取消。';

  @override
  String get lanRevoked => '授权已撤销，请取消旧配对后重新配对。';

  @override
  String get lanBusy => '设备正忙，请稍后重试。';

  @override
  String get lanPairingRateLimited => '配对过于频繁，请稍后重试。';

  @override
  String get lanInvalidPairingCode => '二维码已失效，请重新扫码。';

  @override
  String get lanFull => '配对已满，请先移除旧设备。';

  @override
  String get lanStorage => '无法读取或保存本机配对信息。';

  @override
  String get lanMedia => '无法建立加密局域网媒体连接。';

  @override
  String get lanTimeout => '局域网连接超时，请重试。';

  @override
  String get vpnConnectionWarning =>
      'VPN已开启，可能影响P2P直连和中转的速度与稳定性。建议在远控期间临时关闭VPN。';
}
