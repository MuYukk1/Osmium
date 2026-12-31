import 'dart:async';
import 'dart:convert';

import 'device_secrets.dart';

typedef _Data = Map<String, dynamic>;

String _emailHint(Object? value) {
  final email = (value ?? '').toString().trim();
  final at = email.lastIndexOf('@');
  if (at < 1 || at == email.length - 1) return '';
  final prefix = email.substring(0, at).runes.take(at > 3 ? 2 : 1);
  return '${String.fromCharCodes(prefix)}***${email.substring(at)}';
}

bool _expired(_Data data) {
  final expiry = (data['stoken_expires_at'] as num?)?.toInt() ?? 0;
  return (data['stoken'] as String? ?? '').isEmpty ||
      (expiry > 0 &&
          expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30);
}

class SavedAccount {
  SavedAccount._(_Data data, {this.current = false})
    : userId = data['user_id'] as String,
      name = (data['username'] as String? ?? '').trim(),
      avatar = data['avatar_data'] as String?,
      emailHint = _emailHint(data['email']),
      expired = _expired(data);

  final String userId;
  final String name;
  final String? avatar;
  final String emailHint;
  final bool current;
  final bool expired;

  String get displayName => name.isEmpty ? userId : name;
}

enum AccountChange { done, expired, unavailable, busy }

class AccountVault {
  AccountVault(this._secrets);
  AccountVault.memory(this._memory) : _secrets = null;

  static const _key = 'osmium_account_session_v1';
  static const _others = '_other_accounts';
  static const _server = '_account_service';
  final DeviceSecrets? _secrets;
  _Data? _memory;
  Future<void> _tail = Future.value();

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<_Data> _read() async {
    final storage = _secrets;
    if (storage == null) return {...?_memory};
    final raw = await storage.read(key: _key);
    if (raw == null || raw.isEmpty) return {};
    return jsonDecode(raw) as _Data;
  }

  Future<void> _write(_Data data) async {
    final storage = _secrets;
    if (storage == null) {
      _memory = data;
    } else if (data.isEmpty) {
      await storage.delete(key: _key);
    } else {
      await storage.write(key: _key, value: jsonEncode(data));
    }
  }

  static List<_Data> _saved(_Data data) =>
      ((data[_others] as List?) ?? const []).whereType<_Data>().toList();

  static bool _matches(_Data data, String server, String id) =>
      data[_server] == server && data['user_id'] == id;

  Future<_Data?> loadActive() async {
    final data = await _read();
    data.remove(_others);
    if ((data['user_id'] as String? ?? '').isEmpty) return null;
    return data;
  }

  Future<List<SavedAccount>> list(String server, _Data? current) async {
    final saved = _saved(await _read());
    return [
      if (current != null && !_expired(current))
        SavedAccount._(current, current: true),
      for (final entry in saved)
        if (entry[_server] == server && entry['user_id'] != current?['user_id'])
          SavedAccount._(entry),
    ];
  }

  Future<void> remove(String server, String id, {String? rejectedToken}) =>
      _serial(() async {
        final data = await _read();
        final saved = _saved(data);
        saved.removeWhere(
          (row) =>
              _matches(row, server, id) &&
              (rejectedToken == null || row['stoken'] == rejectedToken),
        );
        if (saved.isEmpty) {
          data.remove(_others);
        } else {
          data[_others] = saved;
        }
        await _write(data);
      });

  Future<void> replace({
    required String server,
    required String? expectedToken,
    required _Data? next,
    bool remember = false,
    bool switching = false,
    required bool Function() stillCurrent,
  }) => _serial(() async {
    final old = await _read();
    final origin = old[_server] as String? ?? server;
    final prior = origin == server ? old['stoken'] : null;
    if (!stillCurrent() || prior != expectedToken) {
      throw StateError('Session changed');
    }
    final saved = _saved(old);
    if (switching &&
        (next == null ||
            !saved.any(
              (row) =>
                  _matches(row, server, next['user_id'] as String) &&
                  row['stoken'] == next['stoken'] &&
                  !_expired(row),
            ))) {
      throw StateError('Account removed');
    }
    final id = old['user_id'];
    saved.removeWhere(
      (row) =>
          (id is String && _matches(row, origin, id)) ||
          (next != null && _matches(row, server, next['user_id'] as String)),
    );
    if ((remember || origin != server) &&
        id is String &&
        id.isNotEmpty &&
        (origin != server || next?['user_id'] != id) &&
        old['locked'] != true &&
        !_expired(old)) {
      saved.insert(0, {
        _server: origin,
        'user_id': id,
        'username': old['username'],
        'avatar_data': old['avatar_data'],
        'email': _emailHint(old['email']),
        'stoken': old['stoken'],
        'stoken_expires_at': old['stoken_expires_at'],
        'device_id': old['device_id'],
      });
    }
    await _write({
      if (next != null) ...{...next, _server: server},
      if (saved.isNotEmpty) _others: saved,
    });
  });

  Future<AccountChange> switchTo({
    required String server,
    required String userId,
    required String deviceId,
    required Future<(int, Object?)> Function(String token) validate,
    required Future<void> Function(_Data data) activate,
  }) async {
    final endpoint = Uri.tryParse(server);
    if (endpoint == null ||
        !endpoint.isScheme('https') ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        deviceId.isEmpty) {
      return AccountChange.unavailable;
    }
    final saved = _saved(await _read());
    final row = saved.where((e) => _matches(e, server, userId)).firstOrNull;
    if (row == null || _expired(row)) return AccountChange.expired;
    final bound = (row['device_id'] as String? ?? '').trim();
    if (bound.isNotEmpty && bound != deviceId) return AccountChange.expired;
    final token = row['stoken'] as String;
    final (status, response) = await validate(token);
    if ((status == 401 || status == 403) &&
        response is Map &&
        response['ok'] == false) {
      await remove(server, userId, rejectedToken: token);
      return AccountChange.expired;
    }
    if (status != 200 || response is! Map || response['ok'] != true) {
      return AccountChange.unavailable;
    }
    final data = response['data'];
    if (data is! _Data ||
        data['user_id'] != userId ||
        data['device_id'] != deviceId ||
        data['token_scope'] != 'client' ||
        data['locked'] == true ||
        data['account_status'] != 'active' ||
        (data['ltoken'] as String? ?? '').isEmpty ||
        ((data['expires_in'] as num?)?.toInt() ?? 0) <= 30 ||
        _expired(row)) {
      return AccountChange.unavailable;
    }
    await activate({
      ...data,
      'stoken': token,
      'stoken_expires_at': row['stoken_expires_at'],
      'ltoken_expires_at':
          DateTime.now().millisecondsSinceEpoch ~/ 1000 +
          (data['expires_in'] as num).toInt(),
    });
    return AccountChange.done;
  }
}

class AccountSwitcher<T extends Object> {
  AccountSwitcher({
    required this.vault,
    required this.endpoint,
    required this.current,
    required this.encode,
    required this.decode,
    required this.publish,
    required this.validate,
  });

  final AccountVault vault;
  final String Function() endpoint;
  final T? Function() current;
  final _Data Function(T) encode;
  final T Function(_Data) decode;
  final void Function(T?) publish;
  final Future<(int, Object?)> Function(String, String) validate;
  bool _busy = false;

  _Data? get _active {
    final value = current();
    return value == null ? null : encode(value);
  }

  Future<List<SavedAccount>> list() => vault.list(endpoint(), _active);

  Future<void> forget(String userId) async {
    if (_busy || _active?['user_id'] == userId) return;
    await vault.remove(endpoint(), userId);
  }

  Future<void> save(T value, {bool refresh = false}) async {
    final next = encode(value);
    final old = _active;
    final token = old?['stoken'] as String?;
    if ((refresh && token != next['stoken']) ||
        (old != null && !_expired(old) && old['user_id'] != next['user_id'])) {
      throw StateError('Account changed');
    }
    final server = endpoint();
    bool currentSession() =>
        endpoint() == server && _active?['stoken'] == token;
    await vault.replace(
      server: server,
      expectedToken: token,
      next: next,
      stillCurrent: currentSession,
    );
    if (currentSession()) publish(value);
  }

  Future<void> clear() async {
    final old = _active;
    if (old == null) return;
    final server = endpoint();
    publish(null);
    await vault.replace(
      server: server,
      expectedToken: old['stoken'] as String,
      next: null,
      stillCurrent: () => current() == null,
    );
  }

  Future<AccountChange> change({
    required String deviceId,
    required bool Function() allowed,
    String? userId,
  }) async {
    if (_busy || !allowed()) return AccountChange.busy;
    _busy = true;
    try {
      final server = endpoint();
      final token = _active?['stoken'] as String?;
      bool unchanged() => endpoint() == server && _active?['stoken'] == token;
      Future<void> apply(_Data? next) async {
        final target = next == null ? null : decode(next);
        await vault.replace(
          server: server,
          expectedToken: token,
          next: target == null ? null : encode(target),
          remember: true,
          switching: target != null,
          stillCurrent: () => unchanged() && allowed(),
        );
        if (!unchanged()) throw StateError('Session changed');
        publish(target);
      }

      if (userId == null) {
        if (token != null) await apply(null);
        return AccountChange.done;
      }
      if (userId == _active?['user_id']) return AccountChange.done;
      return await vault.switchTo(
        server: server,
        userId: userId,
        deviceId: deviceId,
        validate: (token) => validate(server, token),
        activate: apply,
      );
    } catch (_) {
      return AccountChange.unavailable;
    } finally {
      _busy = false;
    }
  }
}
