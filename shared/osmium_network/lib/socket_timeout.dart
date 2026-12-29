import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'client_version.dart';
import 'https_channel.dart';
import 'tls_socket.dart';

// Future.timeout stops waiting, but the handshake can still return a live socket.
Future<T> withSocketTimeout<T extends Object>(
  Future<T> opening,
  Duration timeout,
  void Function(T) close,
) => opening.timeout(
  timeout,
  onTimeout: () {
    opening.then<void>(close).ignore();
    throw TimeoutException('Socket handshake timed out', timeout);
  },
);

String httpsServerUrl(String raw) {
  var url = raw.trim().replaceFirst(
    RegExp(r'^(?:wss?|http)://', caseSensitive: false),
    'https://',
  );
  if (!url.contains('://')) url = 'https://$url';
  return url.replaceFirst(RegExp(r'/+$'), '');
}

Future<T> openVerifiedRelaySocket<T>(
  Uri endpoint,
  String? address,
  Future<T> Function() byHostname,
  Future<T> Function(HttpClient client)? byAddress,
) async {
  final target = address == null ? null : InternetAddress.tryParse(address);
  if (target == null ||
      target.type != InternetAddressType.IPv4 ||
      byAddress == null) {
    return byHostname();
  }
  final client = HttpsChannel.pinnedClient(endpoint, target);
  try {
    return await byAddress(client);
  } catch (_) {
    client.close(force: true);
    return byHostname();
  }
}

Future<HttpsChannel> connectSignalingSocket(
  String url,
  Duration timeout, {
  String version = clientVersion,
  bool pollOnly = false,
  bool retryStreamTimeout = true,
  String Function(Uri) findProxy = HttpClient.findProxyFromEnvironment,
}) async {
  final base = Uri.parse(httpsServerUrl(url));
  if (!base.isScheme('https') ||
      base.hasQuery ||
      base.hasFragment ||
      base.userInfo.isNotEmpty) {
    throw const HttpException('Expected HTTPS origin');
  }
  final endpoint = base.replace(
    path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/api/v2/signal',
  );
  var tlsConnected = false;
  Future<HttpsChannel> openChannel(bool poll) async {
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (request, _, _) async {
      final clock = Stopwatch()..start();
      final uri = request;
      if (uri.scheme != 'https') throw const HttpException('Expected HTTPS');
      RawSocket? pending;
      var cancelled = false;
      Future<Socket> open() async {
        final routes = findProxy(uri)
            .split(';')
            .map((r) => r.trim())
            .where((r) => r.isNotEmpty)
            .iterator;
        if (!routes.moveNext()) throw const HttpException('No proxy route');
        while (!cancelled) {
          final route = routes.current;
          final proxy = route == 'DIRECT' ? null : _proxyAddress(route);
          final remaining = timeout - clock.elapsed;
          if (remaining <= Duration.zero) break;
          try {
            final tcp = pending = await RawSocket.connect(
              proxy?.host ?? uri.host,
              proxy?.port ?? uri.port,
              timeout: remaining,
            );
            if (cancelled) throw const SocketException.closed();
            final subscription = proxy == null
                ? null
                : await _tunnel(tcp, uri, proxy);
            final secure = await secureWithTimeout(
              tcp,
              uri.host,
              timeout,
              subscription: subscription,
            );
            tlsConnected = true;
            return secure;
          } catch (_) {
            await pending?.close();
            pending = null;
            if (!routes.moveNext()) rethrow;
          }
        }
        throw const SocketException.closed();
      }

      return ConnectionTask.fromSocket(open(), () {
        cancelled = true;
        pending?.close();
      });
    };
    try {
      return await withSocketTimeout(
        HttpsChannel.connect(
          endpoint.toString(),
          customClient: client,
          signalVersion: version,
          allowHttp3: findProxy(endpoint).split(';').first.trim() == 'DIRECT',
          poll: poll,
        ),
        timeout,
        (socket) => socket.close(1006).ignore(),
      );
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  if (pollOnly) return openChannel(true);
  try {
    return await openChannel(false);
  } on TimeoutException {
    if (!retryStreamTimeout || !tlsConnected) rethrow;
    return openChannel(true);
  }
}

Uri _proxyAddress(String route) {
  if (!route.startsWith('PROXY ')) throw const HttpException('Invalid proxy');
  final value = route.substring(6).trim();
  final proxy = Uri.tryParse('http://$value');
  if (proxy == null ||
      proxy.host.isEmpty ||
      !RegExp(r':\d+$').hasMatch(value) ||
      proxy.hasQuery ||
      proxy.hasFragment ||
      proxy.path.isNotEmpty) {
    throw const HttpException('Invalid proxy');
  }
  return proxy;
}

Future<StreamSubscription<RawSocketEvent>> _tunnel(
  RawSocket tcp,
  Uri uri,
  Uri proxy,
) async {
  final target = Uri(host: uri.host, port: uri.port).authority;
  final auth = proxy.userInfo.isEmpty
      ? ''
      : 'Proxy-Authorization: Basic ${base64Encode(utf8.encode(proxy.userInfo))}\r\n';
  final request = ascii.encode(
    'CONNECT $target HTTP/1.1\r\nHost: $target\r\n$auth\r\n',
  );
  final reply = StringBuffer();
  final ready = Completer<void>();
  var sent = 0;
  void fail([Object? error]) {
    if (!ready.isCompleted) {
      ready.completeError(error ?? const HttpException('Proxy CONNECT failed'));
    }
  }

  void onEvent(RawSocketEvent event) {
    if (ready.isCompleted) return;
    if (event == RawSocketEvent.write) {
      sent += tcp.write(request, sent);
      tcp.writeEventsEnabled = sent < request.length;
    } else if (event == RawSocketEvent.read) {
      final bytes = tcp.read();
      if (bytes == null) return;
      reply.write(latin1.decode(bytes));
      if (reply.length > 16384) return fail();
      final text = reply.toString();
      if (!text.contains('\r\n\r\n')) return;
      if (!RegExp(r'^HTTP/1\.[01] 200(?: |\r)').hasMatch(text)) return fail();
      ready.complete();
    } else {
      fail();
    }
  }

  final sub = tcp.listen(
    (event) {
      try {
        onEvent(event);
      } on SocketException catch (error) {
        fail(error);
      }
    },
    onDone: fail,
    onError: fail,
  );
  await ready.future;
  return sub;
}
