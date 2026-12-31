import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:webview_flutter/webview_flutter.dart';

import 'feedback.dart';

const _entryUrl = 'https://feedback.osmium.org.cn/client';
const _manualUrl = 'https://web.osmium.org.cn/?feedback=login';
const _guard = "if (window === top && location.href === '$_entryUrl')";
const _dismissed =
    "window.dispatchEvent(new Event('osmium-feedback-auth-closed'));";

bool _allowed(Uri uri, {required bool popup, required bool frame}) {
  if (uri.toString() == 'about:blank') return popup || frame;
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 443) {
    return false;
  }
  final host = uri.host;
  if (host == 'feedback.osmium.org.cn' || host == 'web.osmium.org.cn') {
    return true;
  }
  if (frame &&
      const [
        'geetest.com',
        'geevisit.com',
        'gsensebot.com',
      ].any((domain) => host == domain || host.endsWith('.$domain'))) {
    return true;
  }
  return popup &&
      const {
        'api.osmium.org.cn',
        'accounts.google.com',
        'github.com',
        'login.microsoftonline.com',
        'login.live.com',
        'appleid.apple.com',
        'account.apple.com',
        'graph.qq.com',
        'open.weixin.qq.com',
        'xui.ptlogin2.qq.com',
      }.contains(host);
}

class FeedbackSuggestionAction extends StatefulWidget {
  const FeedbackSuggestionAction({
    super.key,
    required this.account,
    required this.present,
    required this.builder,
    required this.onFailure,
  });

  final FeedbackAccount account;
  final Future<bool> Function(BuildContext, FeedbackEntry, Stream<void>)
  present;
  final Widget Function(bool busy, VoidCallback onTap) builder;
  final VoidCallback onFailure;

  @override
  State<FeedbackSuggestionAction> createState() =>
      _FeedbackSuggestionActionState();
}

class _FeedbackSuggestionActionState extends State<FeedbackSuggestionAction> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    final account = widget.account;
    var presented = false;
    final portal = FeedbackPortal(account, (entry, changed) async {
      if (!mounted || widget.account != account) return false;
      presented = true;
      return widget.present(context, entry, changed);
    });
    try {
      var ok = await portal.launch(target: FeedbackTarget.suggest);
      if (!ok &&
          mounted &&
          !presented &&
          account.feedbackUserId == portal.userId) {
        ok = await portal.launch(target: FeedbackTarget.suggest, manual: true);
      }
      if (!ok && mounted && account.feedbackUserId == portal.userId) {
        widget.onFailure();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(_busy, _open);
}

class FeedbackWebView extends StatefulWidget {
  const FeedbackWebView({
    super.key,
    required this.entry,
    required this.title,
    required this.closeLabel,
    required this.failure,
    required this.background,
    required this.foreground,
    required this.accountChanged,
    required this.saveAttachment,
    this.configurePortal,
    this.onPortalPageFinished,
    this.viewBuilder,
  });

  final FeedbackEntry entry;
  final Widget title;
  final String closeLabel;
  final String failure;
  final Color background;
  final Color foreground;
  final Stream<void> accountChanged;
  final Future<void> Function(String, Uint8List) saveAttachment;
  final Future<void> Function(WebViewController view)? configurePortal;
  final Future<void> Function(WebViewController view)? onPortalPageFinished;
  final Widget Function(WebViewController view)? viewBuilder;

  @override
  State<FeedbackWebView> createState() => _FeedbackWebViewState();
}

class _FeedbackWebViewState extends State<FeedbackWebView> {
  final _portal = WebViewController();
  WebViewController? _popup;
  late final StreamSubscription<void> _subscription;
  bool _sent = false;
  bool _loading = true;
  bool _failed = false;
  bool _closed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.accountChanged.listen((_) => _close());
    unawaited(_configure(_portal, Uri.parse(_entryUrl), false));
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_subscription.cancel());
    super.dispose();
  }

  void _close() {
    if (!mounted || _closed) return;
    _closed = true;
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> _configure(WebViewController view, Uri uri, bool popup) async {
    try {
      await view.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!popup) {
        await widget.configurePortal?.call(view);
        await view.addJavaScriptChannel(
          'OsmiumFileHost',
          onMessageReceived: (message) => unawaited(_save(message.message)),
        );
        await view.addJavaScriptChannel(
          'OsmiumFeedbackHost',
          onMessageReceived: (message) => unawaited(_auth(message.message)),
        );
      }
      await view.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final target = Uri.tryParse(request.url);
            if (_closed ||
                target == null ||
                !_allowed(target, popup: popup, frame: !request.isMainFrame)) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (url) {
            if (!_closed &&
                !popup &&
                url.startsWith('https://feedback.osmium.org.cn/')) {
              setState(() => _popup = null);
            }
          },
          onPageFinished: (url) {
            if (_closed || popup) return;
            if (!_sent && url == _entryUrl) {
              _sent = true;
              setState(() => _loading = false);
              unawaited(_sendEntry());
            } else if (url != _entryUrl &&
                url.startsWith('https://feedback.osmium.org.cn/')) {
              unawaited(widget.onPortalPageFinished?.call(view));
            }
          },
          onWebResourceError: (error) {
            if (!popup && !_sent && error.isForMainFrame == true) _fail();
          },
        ),
      );
      if (!_closed && (!popup || _popup == view)) await view.loadRequest(uri);
    } catch (_) {
      if (popup) {
        await _dismissPopup();
      } else {
        _fail();
      }
    }
  }

  void _fail() {
    if (!_closed) setState(() => _failed = true);
  }

  Future<void> _sendEntry() async {
    try {
      final entry = widget.entry;
      if (entry.ticket == null) {
        await _portal.runJavaScript(
          '$_guard window.osmiumFeedbackManual(${jsonEncode(entry.target.name)});',
        );
        return;
      }
      final payload = entry.payload!;
      const step = 96 * 1024;
      for (int start = 0; start < payload.length; start += step) {
        if (_closed) return;
        final end = (start + step).clamp(0, payload.length);
        final chunk = base64Encode(Uint8List.sublistView(payload, start, end));
        await _portal.runJavaScript(
          "$_guard window.osmiumFeedbackChunk('$chunk');",
        );
      }
      if (!_closed) {
        await _portal.runJavaScript(
          "$_guard void window.osmiumFeedbackLogin(${jsonEncode(entry.ticket)},${jsonEncode(entry.target.name)});",
        );
      }
    } catch (_) {
      _fail();
    }
  }

  Future<void> _save(String nonce) async {
    if (_closed || _saving || !RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) return;
    _saving = true;
    var outcome = 'fail';
    Future<String> read(Object offset) async {
      if (_closed || _popup != null) throw StateError('closed');
      final raw = await _portal.runJavaScriptReturningResult(
        "window === top && location.origin === 'https://feedback.osmium.org.cn' && "
        r"/^\/d\/[1-9][0-9]{0,11}$/.test(location.pathname) && "
        "window.osmiumAttachment?.('$nonce', ${jsonEncode(offset)}) || ''",
      );
      if (raw is! String || raw.length > 131074) throw const FormatException();
      return raw.startsWith('"') ? jsonDecode(raw) as String : raw;
    }

    try {
      final encoded = await read('header');
      if (encoded.isEmpty || encoded.length > 2048) return;
      final header = jsonDecode(utf8.decode(base64Decode(encoded)));
      final name = header['name'] as String;
      final size = header['size'] as int;
      if (size <= 0 || size > 30000000 || name.length > 240 ||
          name.trim().isEmpty || name == '.' || name == '..' ||
          RegExp(r'[/\\:\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(name)) return;
      final data = Uint8List(size);
      for (var offset = 0; offset < size; offset += 98304) {
        final bytes = base64Decode(await read(offset));
        final end = (offset + 98304).clamp(0, size);
        if (bytes.length != end - offset) return;
        data.setRange(offset, end, bytes);
      }
      if (await read('header') != encoded || _closed || _popup != null) return;
      await widget.saveAttachment(name, data);
      outcome = 'finish';
    } catch (_) {
      outcome = 'fail';
    } finally {
      try {
        if (!_closed) await read(outcome);
      } catch (_) {
      } finally {
        _saving = false;
      }
    }
  }

  Future<void> _auth(String message) async {
    if (message.length > 2048 || _closed) return;
    try {
      if (await _portal.currentUrl() != _manualUrl || _closed) return;
      if (message == 'close') {
        setState(() => _popup = null);
        return;
      }
      final target = Uri.tryParse(message);
      if (target == null ||
          _popup != null ||
          target.host != 'api.osmium.org.cn' ||
          !_allowed(target, popup: true, frame: false) ||
          !(target.path == '/api/auth/oauth/launch' ||
              target.path.startsWith('/captcha/'))) {
        return;
      }
      final view = WebViewController();
      setState(() => _popup = view);
      await _configure(view, target, true);
    } catch (_) {
      await _dismissPopup();
    }
  }

  Future<void> _dismissPopup() async {
    if (_closed) return;
    setState(() => _popup = null);
    try {
      await _portal.runJavaScript(_dismissed);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final popup = _popup;
    return PopScope(
      canPop: popup == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _popup != null) unawaited(_dismissPopup());
      },
      child: ColoredBox(
        color: widget.background,
        child: SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: 48,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    widget.title,
                    Align(
                      alignment: Alignment.centerRight,
                      child: CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        onPressed: () {
                          if (_popup == null) {
                            Navigator.of(context).pop();
                          } else {
                            unawaited(_dismissPopup());
                          }
                        },
                        child: Icon(
                          Icons.close_rounded,
                          size: 24,
                          color: widget.foreground,
                          semanticLabel: widget.closeLabel,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (!_failed)
                      widget.viewBuilder?.call(_portal) ?? WebViewWidget(controller: _portal),
                    if (_loading && !_failed)
                      const Center(child: CupertinoActivityIndicator()),
                    if (_failed)
                      Center(
                        child: Text(
                          widget.failure,
                          style: TextStyle(color: widget.foreground),
                        ),
                      ),
                    if (popup != null)
                      ColoredBox(
                        color: widget.background,
                        child: widget.viewBuilder?.call(popup) ?? WebViewWidget(
                          key: ObjectKey(popup),
                          controller: popup,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
