import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'native_http3.dart';
import 'tls_socket.dart';

abstract interface class SignalingSocket implements Stream<dynamic> {
  int get readyState;
  String get protocol;
  void add(dynamic data);
  Future<void> close([int? code, String? reason]);
}

final class HttpsChannel extends Stream<dynamic> implements SignalingSocket {
  HttpsChannel._(this._uri, this._http, this._version) {
    _http.connectionTimeout = const Duration(seconds: 5);
    _http.autoUncompress = false;
  }

  static const int open = 1;
  final Uri _uri;
  final HttpClient _http;
  final String? _version;
  final _events = StreamController<dynamic>();
  final _done = Completer<void>();
  final _outgoing = Queue<Uint8List>();
  final _activity = Stopwatch()..start();
  NativeHttp3? _h3;
  WebSocket? _socket;
  // Connection metadata only. Never export the channel key or remote address.
  bool _polling = false;
  int? _getFamily;
  int? _firstPostFamily;
  int? _firstPostStatus;

  Map<String, Object> get signalingDiagnostics => {
    'poll': _polling,
    'getFamily': ?_getFamily,
    'firstPostFamily': ?_firstPostFamily,
    'firstPostStatus': ?_firstPostStatus,
  };

  static int? _family(HttpClientResponse response) {
    final type = response.connectionInfo?.remoteAddress.type;
    if (type == InternetAddressType.IPv4) return 4;
    if (type == InternetAddressType.IPv6) return 6;
    return null;
  }

  String get protocol => _socket != null
      ? 'WSS'
      : _h3 == null
      ? 'HTTP/1.1'
      : 'HTTP/3';
  HttpClientRequest? _upload;
  Timer? _heartbeat;
  String? _key;
  int _queued = 0;
  int _received = 0;
  int _sent = 0;
  bool _sending = false;
  int readyState = 0;
  int? closeCode;
  Future<void> get done => _done.future;

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _events.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  static HttpClient pinnedClient(Uri endpoint, InternetAddress address) {
    final origin = endpoint.replace(scheme: 'https').origin;
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      if (proxyHost != null || !uri.isScheme('https') || uri.origin != origin) {
        throw StateError('Relay endpoint changed');
      }
      const timeout = Duration(seconds: 5);
      RawSocket? raw;
      var cancelled = false;
      Future<Socket> secure() async {
        final tcp = raw = await RawSocket.connect(
          address,
          uri.port,
          timeout: timeout,
        );
        if (cancelled) {
          await tcp.close();
          throw const SocketException.closed();
        }
        return secureWithTimeout(tcp, uri.host, timeout);
      }

      return ConnectionTask.fromSocket(secure(), () {
        cancelled = true;
        raw?.close();
      });
    };
    return client;
  }

  static Future<HttpsChannel> connect(
    String url, {
    Map<String, dynamic>? headers,
    HttpClient? customClient,
    String? signalVersion,
    bool poll = false,
    bool? allowHttp3,
    String? address,
  }) async {
    final target = Uri.parse(url);
    final useSocket = signalVersion == null && target.isScheme('wss');
    final uri = useSocket ? target.replace(scheme: 'https') : target;
    final channel = HttpsChannel._(
      uri,
      customClient ?? HttpClient(),
      signalVersion,
    );
    try {
      if (!uri.isScheme('https') ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment ||
          (signalVersion == null && uri.path != '/relay' && uri.path != '/relay-audio')) {
        throw const HttpException('Expected HTTPS');
      }
      if (useSocket) {
        await channel._startSocket(headers).timeout(const Duration(seconds: 7));
        return channel;
      }
      if (!poll &&
          (allowHttp3 ??
              HttpClient.findProxyFromEnvironment(uri) == 'DIRECT')) {
        channel._h3 = await NativeHttp3.connect(
          uri,
          address,
          signalVersion,
          headers?['Authorization'] as String?,
        );
      }
      await channel._start(headers, poll).timeout(const Duration(seconds: 7));
      return channel;
    } catch (_) {
      await channel.close(1006);
      rethrow;
    }
  }

  Future<HttpClientRequest> _request(String method) async {
    final req = await _http.openUrl(method, _uri);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (_version != null) req.headers.set('X-Client-Version', _version);
    if (_key != null) {
      req.headers.set('X-Osmium-Channel', _key!);
      if (_version != null) req.headers.set('X-Osmium-Ack', _received);
    }
    return req;
  }

  Future<HttpClientResponse> _download(
    Map<String, dynamic>? headers,
    bool poll,
  ) async {
    final request = await _request('GET');
    headers?.forEach(
      (name, value) => request.headers.set(name, value as Object),
    );
    if (poll) request.headers.set('X-Osmium-Poll', '1');
    final response = await request.close();
    _polling = poll;
    _getFamily ??= _family(response);
    final key = response.headers.value('X-Osmium-Channel');
    final type = _version == null
        ? 'application/octet-stream'
        : 'text/event-stream';
    if (response.statusCode != 200 ||
        response.headers.contentType?.mimeType != type ||
        key == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(key) ||
        (_key != null && _key != key)) {
      throw HttpException('Channel rejected (HTTP ${response.statusCode})');
    }
    _key = key;
    return response;
  }

  Future<void> _startSocket(Map<String, dynamic>? headers) async {
    final auth = headers?['Authorization'];
    if (auth is! String || !RegExp(r'^Bearer [a-f0-9]{64}$').hasMatch(auth)) {
      throw const HttpException('Invalid relay ticket');
    }
    final random = Random.secure();
    final nonce = base64.encode(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final request = await _request('GET');
    request.headers
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('Sec-WebSocket-Key', nonce)
      ..set('Sec-WebSocket-Version', '13')
      ..set(HttpHeaders.authorizationHeader, auth);
    final response = await request.close();
    final expected = base64.encode(
      sha1
          .convert(ascii.encode('${nonce}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
          .bytes,
    );
    if (response.statusCode != HttpStatus.switchingProtocols ||
        !(response.headers[HttpHeaders.connectionHeader] ?? const <String>[])
            .expand((value) => value.split(','))
            .any((value) => value.trim().toLowerCase() == 'upgrade') ||
        response.headers.value(HttpHeaders.upgradeHeader)?.toLowerCase() !=
            'websocket' ||
        response.headers.value('Sec-WebSocket-Accept') != expected ||
        response.headers.value('Sec-WebSocket-Extensions') != null ||
        response.headers.value('Sec-WebSocket-Protocol') != null) {
      throw HttpException(
        'Relay upgrade rejected (HTTP ${response.statusCode})',
      );
    }
    final transport = await response.detachSocket();
    if (readyState == 3) {
      transport.destroy();
      return;
    }
    final socket = _socket = WebSocket.fromUpgradedSocket(
      transport,
      serverSide: false,
      compression: CompressionOptions.compressionOff,
    )..pingInterval = const Duration(seconds: 5);
    readyState = open;
    socket.listen(
      (dynamic data) {
        if (readyState != open) return;
        if (data is String
            ? data.length > 4096
            : data is! List<int> || data.length > 131072) {
          unawaited(close(1009));
          return;
        }
        _events.add(data);
      },
      onError: (Object _) => unawaited(close(1006)),
      onDone: () => unawaited(close(socket.closeCode ?? 1006)),
    );
  }

  Future<void> _start(Map<String, dynamic>? headers, bool poll) async {
    final response = _h3?.input ?? await _download(headers, poll);
    if (_version != null) {
      final lines = _lines(response);
      if (!await lines.moveNext() || lines.current != ': open') {
        throw const HttpException('Missing event handshake');
      }
      readyState = open;
      unawaited(_readEvents(lines, poll));
      return;
    }
    if (_h3 == null) {
      final upload = _upload = await _request('POST');
      upload.bufferOutput = false;
      upload.headers.set('X-Osmium-Stream', '1');
      upload.headers.contentType = ContentType.binary;
      upload.add(Uint8List(4));
      await upload.flush();
    }
    readyState = open;
    _activity.reset();
    _heartbeat = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_activity.elapsedMilliseconds >= 3900 && !_sending) {
        _enqueue(Uint8List(4));
      }
    });
    unawaited(_readRelay(response));
  }

  StreamIterator<String> _lines(Stream<List<int>> response) => StreamIterator(
    response
        .timeout(const Duration(seconds: 26))
        .transform(utf8.decoder)
        .transform(const LineSplitter()),
  );

  Future<void> _readEvents(StreamIterator<String> lines, bool poll) async {
    try {
      while (readyState == open) {
        try {
          while (await lines.moveNext()) {
            final line = lines.current;
            if (line.isEmpty || line.startsWith(':')) continue;
            if (line == 'event: close') {
              final code =
                  await lines.moveNext() && lines.current.startsWith('data: ')
                  ? int.tryParse(lines.current.substring(6))
                  : null;
              await close(code ?? 1006);
              return;
            }
            if (line != 'id: ${_received + 1}') {
              throw const FormatException('Invalid event sequence');
            }
            if (!await lines.moveNext()) break;
            final data = lines.current;
            if (data.length > 2097152 || !data.startsWith('data: ')) {
              throw const FormatException('Invalid event data');
            }
            _received++;
            _events.add(data.substring(6));
          }
        } on IOException {
          if (poll) rethrow;
        } finally {
          await lines.cancel();
        }
        if (readyState != open) return;
        if (_h3 != null) {
          await close(1006);
          return;
        }
        poll = true;
        lines = _lines(
          await _download(null, true).timeout(const Duration(seconds: 25)),
        );
      }
    } catch (_) {
      await close(1006);
    }
  }

  Future<void> _readRelay(Stream<List<int>> response) async {
    final header = Uint8List(4);
    Uint8List? payload;
    var offset = 0;
    var binary = false;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 16))) {
        var i = 0;
        while (i < chunk.length && readyState == open) {
          final out = payload ?? header;
          final count = (out.length - offset).clamp(0, chunk.length - i);
          out.setRange(offset, offset + count, chunk, i);
          offset += count;
          i += count;
          if (offset != out.length) continue;
          offset = 0;
          if (payload == null) {
            final size = ByteData.sublistView(header).getInt32(0);
            if (size < -4096 || size > 131072) {
              throw const FormatException('Invalid relay length');
            }
            if (size == 0) continue;
            binary = size > 0;
            payload = Uint8List(size.abs());
          } else {
            _events.add(binary ? payload : utf8.decode(payload));
            payload = null;
          }
        }
      }
    } catch (_) {
      await close(1006);
      return;
    }
    await close(1006);
  }

  void add(dynamic data) {
    if (readyState != open) throw const SocketException.closed();
    final text = data is String;
    final bytes = text ? utf8.encode(data) : data as List<int>;
    if (_version != null) {
      if (!text || bytes.length > 262144) {
        throw const FormatException('Invalid event');
      }
      _enqueue(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
      return;
    }
    if (bytes.isEmpty || bytes.length > (text ? 512 : 131072)) {
      throw const FormatException('Invalid relay packet');
    }
    final socket = _socket;
    if (socket != null) {
      socket.add(data);
      return;
    }
    final record = Uint8List(4 + bytes.length);
    ByteData.sublistView(record)
        .setInt32(0, text ? -bytes.length : bytes.length);
    record.setAll(4, bytes);
    _enqueue(record);
  }

  void _enqueue(Uint8List bytes) {
    final native = _h3;
    if (native != null) {
      if (!native.send(bytes, _received)) unawaited(close(1006));
      _activity.reset();
      return;
    }
    if (_queued + bytes.length > 2097152 || _outgoing.length >= 1024) {
      unawaited(close(1013));
      return;
    }
    _queued += bytes.length;
    _outgoing.add(bytes);
    if (!_sending) unawaited(_drain());
  }

  Future<void> _post(Uint8List data, int seq) async {
    final req = await _request('POST');
    req.headers.set('X-Osmium-Seq', seq);
    req.headers.contentType = ContentType.json;
    req.contentLength = data.length;
    req.add(data);
    final response = await req.close();
    if (seq == 1) {
      _firstPostStatus = response.statusCode;
      _firstPostFamily = _family(response);
    }
    if (response.statusCode != 204) {
      throw StateError('Rejected event (HTTP ${response.statusCode})');
    }
    await response.drain<void>();
  }

  Future<void> _drain() async {
    _sending = true;
    try {
      while (_outgoing.isNotEmpty && readyState == open) {
        final up = _upload;
        if (up == null) {
          final data = _outgoing.removeFirst();
          _queued -= data.length;
          final seq = ++_sent;
          try {
            await _post(data, seq).timeout(const Duration(seconds: 8));
          } on IOException {
            if (readyState != open) return;
            await _post(data, seq).timeout(const Duration(seconds: 8));
          }
        } else {
          while (_outgoing.isNotEmpty) {
            final data = _outgoing.removeFirst();
            _queued -= data.length;
            up.add(data);
          }
          await up.flush().timeout(const Duration(seconds: 8));
          _activity.reset();
        }
      }
    } catch (_) {
      await close(1006);
    } finally {
      _sending = false;
    }
  }

  Future<void> _disconnect() async {
    final req = await _request('DELETE');
    final res = await req.close();
    await res.drain<void>();
  }

  Future<void> close([int? code, String? reason]) async {
    if (readyState == 3) return done;
    readyState = 3;
    closeCode = code ?? 1000;
    _heartbeat?.cancel();
    _outgoing.clear();
    if (_version != null && _key != null && closeCode == 1000) {
      try {
        await _disconnect().timeout(const Duration(seconds: 1));
      } catch (_) {}
    }
    _socket?.close().ignore();
    _h3?.close();
    _upload?.abort();
    _http.close(force: true);
    _done.complete();
    unawaited(_events.close());
  }
}
