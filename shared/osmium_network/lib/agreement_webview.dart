import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

Future<bool> openAgreementWebView(
  BuildContext context,
  Uri document,
  String title,
) async {
  if (!context.mounted) return false;
  await Navigator.of(context, rootNavigator: true).push<void>(
    CupertinoPageRoute<void>(
      builder: (_) => _AgreementReader(document: document, title: title),
    ),
  );
  return true;
}

class _AgreementReader extends StatefulWidget {
  const _AgreementReader({required this.document, required this.title});

  final Uri document;
  final String title;

  @override
  State<_AgreementReader> createState() => _AgreementReaderState();
}

class _AgreementReaderState extends State<_AgreementReader> {
  WebViewController? _controller;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_failed) {
      setState(() {
        _controller = null;
        _loading = true;
        _failed = false;
      });
    }
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.disabled);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final url = Uri.tryParse(request.url);
            return request.isMainFrame &&
                    url?.removeFragment() == widget.document
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageFinished: (_) {
            if (mounted && controller == _controller) {
              setState(() => _loading = false);
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && controller == _controller) {
              _fail();
            }
          },
          onHttpError: (error) {
            final uri = error.request?.uri ?? error.response?.uri;
            if (controller == _controller &&
                uri == widget.document &&
                error.response?.statusCode != 409) {
              _fail();
            }
          },
        ),
      );
      if (!mounted) return;
      setState(() => _controller = controller);
      await controller.loadRequest(widget.document);
    } catch (_) {
      _fail();
    }
  }

  void _fail() {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: ColoredBox(
        color: CupertinoColors.white,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 18, end: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: CupertinoColors.black,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    CupertinoButton(
                      padding: const EdgeInsets.all(12),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Icon(
                        Icons.close_rounded,
                        color: CupertinoColors.black,
                        semanticLabel: zh ? '关闭' : 'Close',
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (controller != null && !_failed)
                      WebViewWidget(
                        key: ObjectKey(controller),
                        controller: controller,
                      ),
                    if (_loading)
                      const Center(
                        child: CupertinoActivityIndicator(
                          color: CupertinoColors.black,
                        ),
                      ),
                    if (_failed)
                      Center(
                        child: CupertinoButton(
                          onPressed: _load,
                          child: Text(
                            zh ? '协议加载失败，点击重试' : 'Document unavailable. Retry',
                            style: const TextStyle(
                              color: CupertinoColors.black,
                            ),
                          ),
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
