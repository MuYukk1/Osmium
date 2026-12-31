import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

export 'src/avatar_review.dart';
export 'src/message_body.dart';

class _ExpiredSession implements Exception {}

typedef MessageRequest = Future<Object?> Function(
  Uri uri,
  String? token,
  Map<String, Object>? body,
);
typedef MessageNotification = Future<void> Function(InboxMessage message);

Future<Object?> fetchMessageJson(
  Uri uri, {
  required String version,
  String? token,
  Map<String, Object>? body,
  required HttpClient Function() createClient,
}) async {
  final client = createClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    return await (() async {
      final request = await client.openUrl(body == null ? 'GET' : 'POST', uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set('X-Client-Version', version);
      if (token != null) request.headers.set('X-LToken', token);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        final bytes = utf8.encode(jsonEncode(body));
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      if (token != null &&
          (response.statusCode == 401 || response.statusCode == 403)) {
        throw _ExpiredSession();
      }
      if (response.statusCode != HttpStatus.ok)
        throw HttpException('Message request failed', uri: uri);
      final data = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (data.length + chunk.length > 160 * 1024)
          throw const FormatException('Message response is too large');
        data.add(chunk);
      }
      return jsonDecode(utf8.decode(data.takeBytes()));
    })().timeout(const Duration(seconds: 12));
  } finally {
    client.close(force: true);
  }
}

bool _isRejection(Map json) =>
    json['kind'] == 'avatar_rejected' || json['kind'] == 'layout_icon_rejected';

bool _isShare(Map json) =>
    (json['id'] as int) < 0 &&
    !_isRejection(json) &&
    json['kind'] != 'login_ip' &&
    json['kind'] != 'feedback_mention' &&
    json['kind'] != 'mail_rejected';

typedef ReviewNotice = ({String title, String body}) Function(String kind);

class InboxMessage {
  InboxMessage.fromJson(
    Map json,
    this.generation,
    String Function() shareTitle,
    ReviewNotice rejection,
  ) : id = json['id'] as int,
      title = _isRejection(json)
          ? rejection(json['kind'] as String).title
          : _isShare(json)
          ? shareTitle()
          : json['title'] as String,
      preview = _isRejection(json)
          ? rejection(json['kind'] as String).body
          : (json['layoutName'] ?? json['preview']) as String,
      accepted = json['accepted'] == true,
      publishedAt = DateTime.fromMillisecondsSinceEpoch(
        json['publishedAt'] as int,
      );

  final int id;
  final int generation;
  final String title;
  final String preview;
  final bool accepted;
  final DateTime publishedAt;
}

class ShareSender {
  ShareSender.fromJson(Map json)
    : username = json['username'] as String?,
      email = json['email'] as String?,
      avatar = _decodeAvatar(json['avatar']);

  final String? username;
  final String? email;
  final Uint8List? avatar;

  static Uint8List? _decodeAvatar(Object? value) {
    if (value is! String || value.length > 92000) return null;
    final prefix = RegExp(r'^data:image/(?:png|jpeg|webp);base64,')
        .firstMatch(value);
    if (prefix == null) return null;
    try {
      final bytes = base64Decode(value.substring(prefix.end));
      return bytes.length <= 65536 ? bytes : null;
    } on FormatException {
      return null;
    }
  }
}

class MessageDocument {
  MessageDocument.fromJson(Map json, this.message)
    : sender = _isShare(json)
          ? ShareSender.fromJson(json['sender'] as Map)
          : null,
      accepted = json['accepted'] == true,
      blocks = _isRejection(json)
          ? [
              MessageBlock.fromJson({
                'kind': 'paragraph',
                'runs': [
                  {'text': message.preview},
                ],
              }),
            ]
          : (json['blocks'] as List)
                .cast<Map>()
                .map(MessageBlock.fromJson)
                .toList(growable: false);

  final InboxMessage message;
  final ShareSender? sender;
  final bool accepted;
  final List<MessageBlock> blocks;
}

class MessageBlock {
  MessageBlock.fromJson(Map json)
    : kind = json['kind'] as String,
      level = json['level'] as int? ?? 0,
      indent = (json['indent'] as int? ?? 0).clamp(0, 8).toInt(),
      marker = json['marker'] as String?,
      runs = (json['runs'] as List)
          .cast<Map>()
          .map(MessageRun.fromJson)
          .toList(growable: false);

  final String kind;
  final int level;
  final int indent;
  final String? marker;
  final List<MessageRun> runs;
}

class MessageRun {
  MessageRun.fromJson(Map json)
    : text = json['text'] as String,
      bold = json['bold'] == true,
      italic = json['italic'] == true,
      code = json['code'] == true,
      link = _httpsUri(json['link']),
      image = _httpsUri(json['image']);

  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final Uri? link;
  final Uri? image;

  static Uri? _httpsUri(Object? value) {
    if (value is! String || value.length > 2048) return null;
    final parsed = Uri.tryParse(value);
    return parsed != null &&
            parsed.scheme == 'https' &&
            parsed.host.isNotEmpty &&
            parsed.userInfo.isEmpty
        ? parsed
        : null;
  }
}

class _ReadState {
  _ReadState(this.key, [Map? data]) {
    seen = (data?['seen'] as int?) ?? 0;
    notified = (data?['notified'] as int?) ?? 0;
    readThrough = (data?['readThrough'] as int?) ?? 0;
    final stored = data?['read'];
    if (stored is List) {
      read.addAll(stored.whereType<int>().where((id) => id > 0));
    }
  }

  final String key;
  final read = <int>{};
  final confirmed = <int>{};
  int confirmedThrough = 0;
  int latestUnread = 0;
  int latest = 0;
  int seen = 0;
  int notified = 0;
  int readThrough = 0;

  bool get pending => readThrough > 0 || read.isNotEmpty;

  bool unread(int id) =>
      id > confirmedThrough &&
      id > readThrough &&
      !confirmed.contains(id) &&
      !read.contains(id);

  void merge(int through, int unreadId) {
    latestUnread = unreadId;
    if (through <= confirmedThrough) return;
    confirmedThrough = through;
    confirmed.removeWhere((id) => id <= through);
  }

  void acknowledge() {
    if (latest > seen) seen = latest;
  }

  void advanceNotifications() {
    if (latest > notified) notified = latest;
  }

  void markAllRead() {
    acknowledge();
    if (latest > readThrough) readThrough = latest;
    read.removeWhere((id) => id <= readThrough);
  }

  String serialize() => jsonEncode({
    'seen': seen,
    'notified': notified,
    'readThrough': readThrough,
    'read': read.toList(),
  });
}

typedef _Scope = ({Uri origin, String? user});

class MessageCenter extends ChangeNotifier {
  MessageCenter({
    required String Function() baseUrl,
    required String? Function() userId,
    required Future<String> Function(bool refresh) token,
    required String Function() language,
    required String Function() shareTitle,
    required ReviewNotice rejection,
    required MessageRequest request,
    required MessageNotification notify,
    required Future<void> Function(int) dismiss,
  }) : _baseUrl = baseUrl,
       _userId = userId,
       _token = token,
       _language = language,
       _shareTitle = shareTitle,
       _rejection = rejection,
       _request = request,
       _notify = notify,
       _dismiss = dismiss;

  final String Function() _baseUrl;
  final String? Function() _userId;
  final Future<String> Function(bool) _token;
  final String Function() _language;
  final String Function() _shareTitle;
  final _deleted = <int>{};
  final ReviewNotice _rejection;
  final MessageRequest _request;
  final MessageNotification _notify;
  final Future<void> Function(int) _dismiss;
  final _preferences = SharedPreferencesAsync();
  _ReadState _public = _ReadState('');
  _ReadState _private = _ReadState('');
  _Scope? _scope;
  Future<void>? _refreshing;
  Future<void> _saving = Future.value();
  List<InboxMessage> _messages = const [];
  String? _before;
  int _generation = 0;
  bool _queued = false;
  bool _acknowledge = false;
  bool _loadingMore = false;
  bool _loaded = false;
  bool _hasSnapshot = false;
  bool _supportsReadSync = false;
  bool _syncingReads = false;
  bool _failed = false;
  bool _disposed = false;

  _Scope get _current {
    final user = _userId();
    return (
      origin: Uri.parse(Uri.parse(_baseUrl()).origin),
      user: user == null || user.isEmpty ? null : user,
    );
  }

  bool _active(int generation) =>
      !_disposed && generation == _generation && _scope == _current;
  List<InboxMessage> get messages => _messages;
  bool get hasNew => _hasUnreadAfter(_public.seen, _private.seen);
  bool get loading => !_loaded && _refreshing != null;
  bool get failed => _failed;
  bool get hasMore => _before != null;
  bool get loadingMore => _loadingMore;
  bool get canMarkAllRead => !_disposed && _hasUnreadAfter(0, 0);

  bool get signedIn => !_disposed && _scope?.user != null && _scope == _current;

  bool owns(InboxMessage item) {
    if (!_active(item.generation) || _deleted.contains(item.id)) return false;
    if (_messages.any((row) => row.id == item.id)) return true;
    return hasMore &&
        !_messages.any(
          (row) => row.id.sign == item.id.sign && row.id.abs() < item.id.abs(),
        );
  }

  Future<void> delete(InboxMessage item) async {
    final scope = _scope;
    if (scope == null || !signedIn || !owns(item)) {
      throw StateError('Message unavailable');
    }
    final receipt = await _fetch(
      scope,
      item.generation,
      '/api/account/message-center/delete',
      null,
      {'id': item.id},
    );
    if (!_active(item.generation)) return;
    if (receipt['deleted'] != true || receipt['id'] != item.id) {
      throw const FormatException('Invalid deletion receipt');
    }
    if (_forget(item.id)) await refresh();
  }

  Future<void> inboxChanged(Map<String, dynamic> change) {
    final recipient = change['recipient'];
    if (recipient != null && (!signedIn || recipient != _scope?.user)) {
      return Future.value();
    }
    final progress = change['readState'];
    if (recipient != null && _hasSnapshot && _mergeProgress(progress)) {
      _changed();
      return Future.value();
    }
    final removed = change['deletedId'];
    if (removed is int && (recipient == null || !_forget(removed))) {
      return Future.value();
    }
    return refresh();
  }

  bool _forget(int id) {
    if (id == 0 || !_deleted.add(id)) return false;
    _messages = _messages.where((row) => row.id != id).toList(growable: false);
    final state = id < 0 ? _private : _public;
    state.confirmed.remove(id.abs());
    if (state.read.remove(id.abs())) _save();
    unawaited(_dismiss(id).catchError((Object _) {}));
    _changed();
    return true;
  }

  _ReadState _state(InboxMessage message) =>
      message.id < 0 ? _private : _public;

  bool isUnread(InboxMessage message) =>
      _state(message).unread(message.id.abs());

  bool _hasUnreadAfter(int announcements, int notices) {
    bool beyondPage(_ReadState state, int after, int sign) {
      if (!_supportsReadSync) {
        return hasMore &&
            state.latest > after &&
            state.latest > state.readThrough;
      }
      final id = state.latestUnread;
      return id > after && !_deleted.contains(sign * id) && state.unread(id);
    }

    return beyondPage(_public, announcements, 1) ||
        beyondPage(_private, notices, -1) ||
        _messages.any(
          (item) =>
              (item.id > 0 ? item.id > announcements : -item.id > notices) &&
              isUnread(item),
        );
  }

  void markAllRead() {
    if (!canMarkAllRead || !_active(_generation)) return;
    for (final item in _messages.where(isUnread)) {
      unawaited(_dismiss(item.id).catchError((Object _) {}));
    }
    _public.markAllRead();
    _private.markAllRead();
    _save();
    _changed();
    _syncReads();
  }

  Future<void> enter() {
    _acknowledge = true;
    _public.acknowledge();
    _private.acknowledge();
    _save();
    _changed();
    return refresh();
  }

  void accountChanged() {
    if (_disposed || _scope == _current) return;
    _acknowledge = false;
    unawaited(refresh());
  }

  Future<void> refresh() {
    if (_disposed) return Future.value();
    final scope = _current;
    if (_scope != scope) {
      _generation++;
      _scope = scope;
      _deleted.clear();
      _before = null;
      _messages = const [];
      _public = _ReadState('');
      _private = _ReadState('');
      _hasSnapshot = _supportsReadSync = _syncingReads = false;
      _loaded = _failed = false;
      _changed();
    }
    _queued = true;
    return _refreshing ??= _drain();
  }

  Future<void> _drain() async {
    await Future<void>.value();
    try {
      while (_queued && !_disposed) {
        _queued = false;
        final generation = _generation;
        _changed();
        try {
          await _refresh(_scope!, generation);
          if (!_active(generation)) continue;
          _failed = false;
        } catch (_) {
          if (!_active(generation)) continue;
          _failed = true;
        }
        _loaded = true;
        _changed();
      }
    } finally {
      _refreshing = null;
      _changed();
    }
  }

  Future<_ReadState> _load(String key) async {
    try {
      final raw = await _preferences.getString(key);
      if (raw != null) return _ReadState(key, jsonDecode(raw) as Map);
    } catch (_) {}
    return _ReadState(key);
  }

  Future<void> _refresh(_Scope scope, int generation) async {
    if (_public.key.isEmpty) {
      await _saving;
      if (!_active(generation)) return;
      final key = 'message_center.v1.${scope.origin.origin}';
      final states = await Future.wait([
        _load(scope.user == null ? key : '$key.public.${scope.user}'),
        if (scope.user != null) _load('$key.shares.${scope.user}'),
      ]);
      if (!_active(generation)) return;
      _public = states.first;
      if (scope.user != null) _private = states.last;
    }
    final page = await _page(scope, generation, null);
    if (!_active(generation)) return;
    final items = _items(page, generation);
    _mergeProgress(page['readState']);
    _messages = items;
    _before = _cursor(page);
    _public.latest = page['latestId'] as int;
    _private.latest = page['latestShareId'] as int? ?? 0;
    if (_acknowledge) {
      _public.acknowledge();
      _private.acknowledge();
      _acknowledge = false;
    }
    if (_hasSnapshot) {
      for (final message in items) {
        if (message.id.abs() <= _state(message).notified ||
            message.accepted ||
            !isUnread(message)) {
          continue;
        }
        unawaited(_notify(message).catchError((Object _) {}));
        break;
      }
    }
    _hasSnapshot = true;
    _public.advanceNotifications();
    _private.advanceNotifications();
    _save();
    _syncReads();
  }

  Future<void> loadMore() async {
    final before = _before;
    final scope = _scope;
    final generation = _generation;
    if (before == null || scope == null || _loadingMore || !_active(generation))
      return;
    _loadingMore = true;
    _changed();
    try {
      final result = await _page(scope, generation, before);
      if (_active(generation) && _before == before) {
        _mergeProgress(result['readState']);
        _messages = [..._messages, ..._items(result, generation)];
        _before = _cursor(result);
      }
    } finally {
      _loadingMore = false;
      _changed();
    }
  }

  Future<MessageDocument> open(InboxMessage message) async {
    final scope = _scope;
    if (scope == null || !owns(message))
      throw StateError('Message center unavailable');
    final path = message.id < 0
        ? '/api/account/message-center/${-message.id}'
        : scope.user != null
        ? '/api/account/message-center/public/${message.id}'
        : '/api/message-center/${message.id}';
    final data = await _fetch(scope, message.generation, path);
    if (!owns(message) || data['id'] != message.id) {
      throw const FormatException('Invalid message response');
    }
    final document = MessageDocument.fromJson(data, message);
    final state = _state(message);
    if (isUnread(message) && state.read.add(message.id.abs())) {
      unawaited(_dismiss(message.id).catchError((Object _) {}));
      _save();
      _changed();
      _syncReads();
    }
    return document;
  }

  bool _mergeProgress(Object? payload) {
    if (!signedIn || payload is! Map) return false;
    final publicThrough = payload['publicThrough'];
    final privateThrough = payload['privateThrough'];
    final latestUnread = payload['latestUnreadId'];
    final latestPrivateUnread = payload['latestUnreadShareId'];
    final ids = payload['ids'];
    if (publicThrough is! int ||
        publicThrough < 0 ||
        privateThrough is! int ||
        privateThrough < 0 ||
        latestUnread is! int ||
        latestUnread < 0 ||
        latestPrivateUnread is! int ||
        latestPrivateUnread < 0 ||
        ids is! List ||
        ids.length > 64 ||
        ids.any((id) => id is! int || id == 0)) {
      return false;
    }
    _supportsReadSync = true;
    if (_public.confirmedThrough < publicThrough ||
        _private.confirmedThrough < privateThrough) {
      for (final message in _messages.where(isUnread)) {
        if (message.id > 0
            ? message.id <= publicThrough
            : -message.id <= privateThrough) {
          unawaited(_dismiss(message.id).catchError((Object _) {}));
        }
      }
    }
    _public.merge(publicThrough, latestUnread);
    _private.merge(privateThrough, latestPrivateUnread);
    for (final id in ids.cast<int>()) {
      final state = id < 0 ? _private : _public;
      if (id.abs() <= state.confirmedThrough || _deleted.contains(id)) continue;
      if (_hasSnapshot && state.unread(id.abs())) {
        unawaited(_dismiss(id).catchError((Object _) {}));
      }
      state.confirmed.add(id.abs());
    }
    return true;
  }

  void _syncReads() {
    final scope = _scope;
    if (_syncingReads ||
        !_supportsReadSync ||
        scope == null ||
        !signedIn ||
        !(_public.pending || _private.pending)) {
      return;
    }
    _syncingReads = true;
    unawaited(_flushReads(scope, _generation));
  }

  Future<void> _flushReads(_Scope scope, int generation) async {
    var retrySeconds = 3;
    try {
      while (_active(generation) && (_public.pending || _private.pending)) {
        final publicThrough = _public.readThrough;
        final privateThrough = _private.readThrough;
        final ids = _public.read
            .followedBy(_private.read.map((id) => -id))
            .take(64)
            .toList(growable: false);
        try {
          final response = await _fetch(
            scope,
            generation,
            '/api/account/message-center/read',
            null,
            {
              'publicThrough': publicThrough,
              'privateThrough': privateThrough,
              'ids': ids,
            },
          );
          if (!_active(generation)) return;
          if (!_mergeProgress(response)) {
            throw const FormatException('Invalid read receipt');
          }
        } catch (_) {
          if (!_active(generation)) return;
          await Future<void>.delayed(Duration(seconds: retrySeconds));
          retrySeconds = (retrySeconds * 2).clamp(3, 60).toInt();
          continue;
        }
        if (_public.readThrough <= publicThrough) _public.readThrough = 0;
        if (_private.readThrough <= privateThrough) _private.readThrough = 0;
        for (final id in ids) {
          (id < 0 ? _private : _public).read.remove(id.abs());
        }
        retrySeconds = 3;
        _save();
        _changed();
      }
    } finally {
      if (generation == _generation) _syncingReads = false;
    }
  }

  static String? _cursor(Map page) =>
      page['nextCursor'] as String? ?? page['nextBefore']?.toString();

  Future<Map> _page(_Scope scope, int generation, String? before) async {
    final private = scope.user != null;
    return _fetch(
      scope,
      generation,
      private ? '/api/account/message-center' : '/api/message-center',
      before == null ? null : {(private ? 'cursor' : 'before'): before},
    );
  }

  Future<Map> _fetch(
    _Scope scope,
    int generation,
    String path, [
    Map<String, String>? query,
    Map<String, Object>? body,
  ]) async {
    final private = path.startsWith('/api/account/');
    final uri = scope.origin.replace(
      path: path,
      queryParameters: private && body == null
          ? {
              ...?query,
              'loginAlerts': _language() == 'zh' ? 'zh' : 'en',
              'feedbackMentions': '1',
              'mailDelivery': '1',
            }
          : query,
    );
    Future<Object?> send(bool force) async {
      if (!_active(generation)) throw StateError('Account changed');
      final token = private ? await _token(force) : null;
      if (!_active(generation) ||
          (private && (scope.user == null || token!.isEmpty))) {
        throw StateError('Account changed');
      }
      return _request(uri, token, body);
    }

    Object? payload;
    try {
      payload = await send(false);
    } on _ExpiredSession {
      if (!private) rethrow;
      payload = await send(true);
    }
    if (payload is! Map || payload['ok'] != true || payload['data'] is! Map) {
      throw const FormatException('Invalid message response');
    }
    return payload['data'] as Map;
  }

  List<InboxMessage> _items(Map page, int generation) => (page['items'] as List)
      .cast<Map>()
      .where((row) => !_deleted.contains(row['id']))
      .map(
        (row) =>
            InboxMessage.fromJson(row, generation, _shareTitle, _rejection),
      )
      .toList(growable: false);

  void _save() {
    for (final state in [_public, _private]) {
      if (state.key.isEmpty) continue;
      final data = state.serialize();
      _saving = _saving
          .then((_) => _preferences.setString(state.key, data))
          .catchError((Object _) {});
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
