import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';

class AgreementGate extends Interceptor with ChangeNotifier {
  AgreementGate(this._http) {
    _http.interceptors.add(this);
  }

  final Dio _http;
  static const _protected = {
    '/api/auth/login',
    '/api/auth/login/key',
    '/api/auth/login/2fa/verify',
    '/api/auth/login/2fa/email/send-code',
    '/api/auth/login/passkey/options',
    '/api/auth/login/passkey/verify',
    '/api/auth/login/2fa/phone/options',
    '/api/auth/login/2fa/phone/request',
    '/api/auth/login/2fa/phone/status',
    '/api/auth/login/2fa/phone/cancel',
    '/api/auth/register/send-code',
    '/api/auth/register/confirm',
    '/api/auth/qr/create',
    '/api/auth/oauth/start',
    '/api/auth/recovery-login/send-code',
    '/api/auth/recovery-login/confirm',
  };
  static const documents = ['terms', 'privacy', 'cross-border', 'recipients'];
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  final _hashes = <String, String>{};
  int _generation = 0;
  bool _disposed = false;
  String _server = '';
  bool _terms = false;
  bool _privacy = false;
  bool _loading = false;
  bool _changed = false;

  bool get ready => _hashes.isNotEmpty && _server == _http.options.baseUrl;
  bool get accepted => ready && _terms && _privacy;

  void clear() {
    _generation++;
    _hashes.clear();
    _terms = _privacy = _loading = _changed = false;
    _server = '';
  }

  void changeServer() {
    final active = _server.isNotEmpty;
    clear();
    if (active) unawaited(load());
  }

  Future<void> load({bool changed = false}) async {
    if (_disposed) return;
    clear();
    final generation = _generation;
    _loading = true;
    _changed = changed;
    _server = _http.options.baseUrl;
    notifyListeners();
    try {
      final response = await _http.get<dynamic>(
        '/api/legal',
        options: Options(followRedirects: false),
      );
      if (generation != _generation || _server != _http.options.baseUrl) return;
      final body = response.data;
      if (response.statusCode != 200 || body is! Map || body['ok'] != true)
        return;
      final data = body['data'];
      if (data is! Map || data['documents'] is! List) return;
      final hashes = <String, String>{};
      for (final doc in data['documents'] as List) {
        if (doc is! Map || !documents.contains(doc['id'])) continue;
        final id = doc['id'] as String;
        final hash = doc['hash'];
        if (hash is! String ||
            !_digest.hasMatch(hash) ||
            hashes.containsKey(id))
          return;
        hashes[id] = hash;
      }
      if (hashes.length == documents.length &&
          hashes['terms'] == data['terms'] &&
          hashes['privacy'] == data['privacy']) {
        _hashes.addAll(hashes);
      }
    } catch (_) {
      if (generation == _generation) _hashes.clear();
    } finally {
      if (generation == _generation && !_disposed) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Uri documentUri(String id) {
    if (!documents.contains(id)) throw ArgumentError.value(id);
    final base = Uri.parse(_http.options.baseUrl);
    if ((base.scheme != 'https' && base.scheme != 'http') ||
        base.host.isEmpty || base.userInfo.isNotEmpty) {
      throw FormatException('Invalid agreement origin');
    }
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/api/legal/$id',
      queryParameters: ready ? {'v': _hashes[id]!} : null,
    );
  }

  void setConsent(String id, bool value) {
    if (id == 'terms') _setConsent(value, _privacy);
    if (id == 'privacy') _setConsent(_terms, value);
  }

  void setCombinedConsent(bool value) => _setConsent(value, value);

  void _setConsent(bool terms, bool privacy) {
    if (!ready || (_terms == terms && _privacy == privacy)) return;
    _terms = terms;
    _privacy = privacy;
    if (accepted) _changed = false;
    notifyListeners();
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (options.method == 'POST' && _protected.contains(options.path)) {
      if (!accepted || options.baseUrl != _server) {
        handler.resolve(
          Response<dynamic>(
            requestOptions: options,
            statusCode: 428,
            data: {'ok': false, 'code': 1016},
          ),
        );
        return;
      }
      options.followRedirects = false;
      options.headers['X-Osmium-Terms'] = _hashes['terms'];
      options.headers['X-Osmium-Privacy'] = _hashes['privacy'];
      options.extra['agreementGeneration'] = _generation;
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    if (response.statusCode == 428 &&
        response.requestOptions.extra['agreementGeneration'] == _generation) {
      unawaited(load(changed: true));
    }
    handler.next(response);
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    _http.interceptors.remove(this);
    super.dispose();
  }
}

typedef AgreementCheckboxBuilder = Widget Function(
  bool value,
  ValueChanged<bool?>? onChanged,
);

class AgreementPanel extends StatelessWidget {
  const AgreementPanel({
    super.key,
    required this.gate,
    required this.open,
    required this.color,
    required this.foreground,
    this.busy = false,
    this.combinedCheckboxBuilder,
  });

  final AgreementGate gate;
  final Future<bool> Function(Uri document, String title) open;
  final Color color;
  final Color foreground;
  final bool busy;
  final AgreementCheckboxBuilder? combinedCheckboxBuilder;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final labels = zh
        ? const ['用户服务协议', '隐私政策', '跨境传输告知书', '第三方及接收方清单']
        : const [
            'Terms of Service',
            'Privacy Policy',
            'Cross-border transfers',
            'Third parties and recipients',
          ];
    final style = TextStyle(fontSize: 13, color: foreground, height: 1.35);
    Future<void> read(int index) async {
      try {
        final document = gate.documentUri(AgreementGate.documents[index]);
        if (await open(document, labels[index])) return;
      } catch (_) {}
      if (context.mounted) {
        await showCupertinoDialog<void>(
          context: context,
          builder: (c) => CupertinoAlertDialog(
            content: Text(
              zh
                  ? '无法打开协议，请稍后重试。'
                  : 'Unable to open the document. Please try again.',
            ),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(c),
                child: Text(zh ? '确定' : 'OK'),
              ),
            ],
          ),
        );
      }
    }

    final checkboxBuilder = combinedCheckboxBuilder;
    const leadingWidth = 36.0;
    const rowHeight = 36.0;
    Widget link(int index) {
      final combined = checkboxBuilder != null;
      final primary = index < 2;
      return CupertinoButton(
        padding: EdgeInsets.symmetric(vertical: combined ? 4 : 6),
        minimumSize: Size(0, combined && primary ? rowHeight : 32),
        onPressed: () => read(index),
        child: Text(
          labels[index],
          style: combined
              ? style.copyWith(
                  fontSize: primary ? 13 : 12,
                  color: primary ? color : foreground.withValues(alpha: 0.76),
                  fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                )
              : style.copyWith(
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                  decorationColor: color,
                  decorationThickness: 1.4,
                ),
        ),
      );
    }

    Widget combinedAgreement(AgreementCheckboxBuilder builder) {
      final enabled = gate.ready && !busy;
      final checked = gate.accepted;
      final intro = zh ? '我已阅读并同意' : 'I agree to the';
      final join = zh ? '与' : 'and';
      final label = [intro, labels[0], join, labels[1]].join(zh ? '' : ' ');
      void change(bool? value) => gate.setCombinedConsent(value == true);
      final toggle = enabled ? () => change(!checked) : null;

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: label,
            checked: checked,
            enabled: enabled,
            onTap: toggle,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: toggle,
              child: SizedBox(
                width: leadingWidth,
                height: rowHeight,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: builder(checked, enabled ? change : null),
                ),
              ),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, rowHeight),
                  onPressed: toggle,
                  child: Text(intro, style: style),
                ),
                link(0),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(join, style: style),
                    const SizedBox(width: 4),
                    Flexible(child: link(1)),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    }

    Widget agreement(int index, bool value) => Row(
      children: [
        CupertinoCheckbox(
          value: value,
          semanticLabel: labels[index],
          activeColor: color,
          onChanged: busy || !gate.ready
              ? null
              : (next) => gate.setConsent(
                  AgreementGate.documents[index],
                  next == true,
                ),
        ),
        Flexible(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 5,
            children: [
              Text(zh ? '我已阅读并同意' : 'I agree to the', style: style),
              link(index),
            ],
          ),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (checkboxBuilder != null)
          combinedAgreement(checkboxBuilder)
        else ...[
          agreement(0, gate._terms),
          agreement(1, gate._privacy),
        ],
        Padding(
          padding: EdgeInsetsDirectional.only(
            start: checkboxBuilder == null ? 8 : leadingWidth,
          ),
          child: Wrap(spacing: 16, children: [link(2), link(3)]),
        ),
        if (gate._loading)
          const CupertinoActivityIndicator()
        else if (!gate.ready)
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () => gate.load(),
            child: Text(
              zh ? '协议加载失败，点击重试' : 'Documents unavailable. Retry',
              style: style,
            ),
          )
        else if (gate._changed)
          Text(
            zh
                ? '协议已更新，请重新确认。'
                : 'Documents updated. Review and confirm again.',
            style: style,
          ),
      ],
    );
  }
}
