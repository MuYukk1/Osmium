import 'dart:convert';
import 'dart:typed_data';

abstract interface class SteamAccess {
  String? get steamUserId;
  Future<Map<String, dynamic>> steamCall(
    Map<String, dynamic> data, {
    bool add = false,
  });
}

typedef SteamTarget = ({String id, String name});
typedef SteamChoice = ({String mode, String action});

String? steamId(String path) {
  if (!path.startsWith('steam:')) return null;
  final value = path.substring(6);
  return RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(value) &&
          int.parse(value) <= 4294967295 &&
          value != '228980'
      ? value
      : null;
}

String steamFailure(String reason) => switch (reason) {
  'STEAM_MISSING' => 'Missing',
  'STEAM_GAME_MISSING' => 'GameMissing',
  'STEAM_DISABLED' => 'Disabled',
  'STEAM_UNSUPPORTED' => 'NotSupported',
  'STEAM_DEVICE_OFFLINE' => 'OfflineHost',
  'STEAM_BUSY' => 'Busy',
  'STEAM_CLIENT_INVALID' => 'InvalidClient',
  'STEAM_RESTART_REQUIRED' => 'Restart',
  'STEAM_ALREADY_ADDED' => 'AlreadyAdded',
  _ => 'Unavailable',
};

final class SteamGame {
  const SteamGame(
    this.id,
    this.name,
    this.size,
    this.build,
    this.version,
    this.description,
    this.publisher,
    this.workshop,
    this.icon,
    this.hero,
  );
  final String id, name, build, version, description, publisher;
  final int size;
  final bool? workshop;
  final String? icon;
  final Uint8List? hero;
  String get shortcut => 'steam:' + id;

  factory SteamGame.parse(Map data) {
    String field(String name, int max) {
      final v = data[name];
      return v is String && v.length <= max ? v : '';
    }

    final id = field('id', 10);
    if (steamId('steam:' + id) == null)
      throw const FormatException('STEAM_GAME_MISSING');
    final image = field('icon', 16000);
    final art = field('hero', 80000);
    Uint8List? hero;
    if (art.startsWith('data:image/jpeg;base64,')) {
      try {
        hero = base64Decode(art.split(',').last);
      } on FormatException {}
    }
    return SteamGame(
      id,
      field('name', 80),
      data['size'] is int ? data['size'] as int : 0,
      field('build', 16),
      field('version', 64),
      field('description', 800),
      field('publisher', 180),
      data['workshop'] is bool ? data['workshop'] as bool : null,
      image.startsWith('data:image/jpeg;base64,') ? image : null,
      hero,
    );
  }
}

final class SteamClient {
  SteamClient(this.service, this.labels) : owner = service.steamUserId;
  final SteamAccess service;
  final String? owner;
  final Map<String, String> labels;
  bool get active => owner != null && service.steamUserId == owner;
  String text(String key) => labels[key] ?? labels['Unavailable']!;
  String error(Object e) =>
      text(steamFailure(e is FormatException ? e.message : ''));
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> body, {
    bool add = false,
  }) async {
    if (!active) throw const FormatException('STEAM_DISABLED');
    final payload = await service.steamCall(body, add: add);
    if (!active) throw const FormatException('STEAM_DISABLED');
    if (payload['reason'] case final String reason) {
      if (reason.isNotEmpty) throw FormatException(reason);
    }
    return payload;
  }

  Future<SteamGame> detail(String device, String id, String language) async {
    final data = await call({
      'action': 'detail',
      'device_id': device,
      'app_id': id,
      'language': language,
    });
    final game = SteamGame.parse((data['games'] as List).single as Map);
    if (game.id != id) throw const FormatException('STEAM_GAME_MISSING');
    return game;
  }

  Future<void> add(SteamTarget target, SteamGame game, String name) async {
    await call({
      'device_id': target.id,
      'name': name.trim(),
      'exe_path': game.shortcut,
      if (game.icon != null) 'icon_data': game.icon,
    }, add: true);
  }

  Future<SteamModes> settings() async =>
      SteamModes(await call({'action': 'settings'}));
  Future<SteamModes> save(
    String mode, {
    String id = '',
    String name = '',
  }) async => SteamModes(
    await call({'action': 'save', 'app_id': id, 'name': name, 'mode': mode}),
  );
}

final class SteamModes {
  SteamModes(this.value);
  final Map<String, dynamic> value;
  String get global => value['global'] as String? ?? 'ask';
  Iterable<Map> get entries =>
      (value['entries'] as List? ?? const []).whereType<Map>();
  String choice(String id) {
    for (final row in entries) {
      if (row['id'] == id) return row['mode'] as String;
    }
    return 'inherit';
  }

  String resolve(String id) => choice(id) == 'inherit' ? global : choice(id);
}
