import 'dart:convert';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/stream_display_options.dart';

typedef OsdPosition = ({double x, double y});
typedef ExtendedDisplayResolution = ({int width, int height});

ExtendedDisplayResolution? extendedDisplayResolution(int? width, int? height) {
  if (width == null ||
      height == null ||
      width < 320 ||
      width > OsmiumConstants.maxStreamWidth ||
      height < 320 ||
      height > OsmiumConstants.maxStreamHeight ||
      width.isOdd ||
      height.isOdd) {
    return null;
  }
  return (width: width, height: height);
}

/// Choices made while controlling one host, restored on the next session with it.
class RemoteSessionProfile {
  static const _streamFields = [
    ['resolutionSource', 'desiredWidth', 'desiredHeight'],
    ['frameRateSource', 'desiredFps'],
  ];
  static final _streamKeys = _streamFields.expand((group) => group).toSet();

  RemoteSessionProfile({
    Map<String, dynamic>? settings,
    this.displayIndex,
    this.displayKey,
    this.privacyScreen,
    this.signOutAfterSession = false,
    this.audioMuted,
    this.audioVolume,
    this.virtualSpeaker,
    this.micEnabled,
    this.orientationMode,
    this.performanceOsdPosition,
    this.networkOsdPosition,
    this.extendedDisplaySize,
  }) : settings = settings ?? {};

  /// Only the [OsmiumSettings] JSON keys changed during sessions with this host.
  final Map<String, dynamic> settings;
  int? displayIndex;
  String? displayKey;
  bool? privacyScreen;
  bool signOutAfterSession;
  bool? audioMuted;

  /// Controller-side playback level, 0..1.
  double? audioVolume;
  bool? virtualSpeaker;
  bool? micEnabled;
  int? orientationMode;
  OsdPosition? performanceOsdPosition;
  OsdPosition? networkOsdPosition;
  ExtendedDisplayResolution? extendedDisplaySize;

  final Map<String, dynamic> _extendedStream = {};

  OsmiumSettings apply(OsmiumSettings base, {bool extendedDisplay = false}) {
    if (settings.isEmpty && !extendedDisplay) return base.forStreamSession();
    final values = {
      ...base.toJson(),
      if (settings.containsKey('desiredWidth') ||
          settings.containsKey('desiredHeight'))
        'resolutionSource': StreamDisplaySource.fixed.name,
      if (settings.containsKey('desiredFps'))
        'frameRateSource': StreamDisplaySource.fixed.name,
      ...settings,
      'enableAudio': base.enableAudio,
    };
    if (extendedDisplay) {
      values.removeWhere((key, _) => _streamKeys.contains(key));
      values['resolutionSource'] = StreamDisplaySource.host.name;
      values['frameRateSource'] = StreamDisplaySource.host.name;
      values.addAll(_extendedStream);
    }
    values['enableIpv6Direct'] = base.enableIpv6Direct;
    return OsmiumSettings.fromJson(values)
        .forStreamSession(extendedDisplay: extendedDisplay);
  }

  void recordChanges(
    Map<String, dynamic> changes, {
    required bool extendedDisplay,
  }) {
    for (final entry in changes.entries) {
      final useExtended = extendedDisplay && _streamKeys.contains(entry.key);
      (useExtended ? _extendedStream : settings)[entry.key] = entry.value;
    }
  }

  /// Settings JSON entries in [next] that differ from [prev].
  static Map<String, dynamic> diff(OsmiumSettings prev, OsmiumSettings next) {
    final a = prev.toJson();
    final b = next.toJson();
    final changed = {
      for (final e in b.entries)
        if (jsonEncode(a[e.key]) != jsonEncode(e.value)) e.key: e.value,
    };
    for (final fields in _streamFields) {
      if (fields.any(changed.containsKey)) {
        for (final field in fields) {
          changed[field] = b[field];
        }
      }
    }
    return changed;
  }

  Map<String, dynamic> toJson() => {
    'settings': settings,
    if (_extendedStream.isNotEmpty) 'extendedStream': _extendedStream,
    'displayIndex': ?displayIndex,
    'displayKey': ?displayKey,
    'privacyScreen': ?privacyScreen,
    'signOutAfterSession': signOutAfterSession,
    'audioMuted': ?audioMuted,
    'audioVolume': ?audioVolume,
    'virtualSpeaker': ?virtualSpeaker,
    'micEnabled': ?micEnabled,
    'orientationMode': ?orientationMode,
    if (performanceOsdPosition case final position?)
      'performanceOsdPosition': [position.x, position.y],
    if (networkOsdPosition case final position?)
      'networkOsdPosition': [position.x, position.y],
    if (extendedDisplaySize case final size?)
      'extendedDisplaySize': [size.width, size.height],
  };

  static OsdPosition? _decodePosition(Object? value) {
    if (value is! List || value.length != 2) return null;
    final x = value[0];
    final y = value[1];
    if (x is! num || y is! num || !x.isFinite || !y.isFinite) return null;
    return (x: x.toDouble().clamp(-1.0, 1.0), y: y.toDouble().clamp(-1.0, 1.0));
  }

  static ExtendedDisplayResolution? _decodeExtendedDisplaySize(Object? value) {
    if (value case [final int width, final int height]) {
      return extendedDisplayResolution(width, height);
    }
    return null;
  }

  factory RemoteSessionProfile.fromJson(Map<String, dynamic> json) {
    final profile = RemoteSessionProfile(
      settings: json['settings'] is Map
          ? Map<String, dynamic>.from(json['settings'] as Map)
          : null,
      displayIndex: (json['displayIndex'] as num?)?.toInt(),
      displayKey: json['displayKey'] as String?,
      privacyScreen: json['privacyScreen'] as bool?,
      signOutAfterSession: json['signOutAfterSession'] == true,
      audioMuted: json['audioMuted'] as bool?,
      audioVolume: (json['audioVolume'] as num?)?.toDouble(),
      virtualSpeaker: json['virtualSpeaker'] as bool?,
      micEnabled: json['micEnabled'] as bool?,
      orientationMode: (json['orientationMode'] as num?)?.toInt(),
      performanceOsdPosition: _decodePosition(json['performanceOsdPosition']),
      networkOsdPosition: _decodePosition(json['networkOsdPosition']),
      extendedDisplaySize: _decodeExtendedDisplaySize(
        json['extendedDisplaySize'],
      ),
    );
    final stream = json['extendedStream'];
    if (stream is Map) {
      for (final field in _streamKeys) {
        if (stream.containsKey(field)) {
          profile._extendedStream[field] = stream[field];
        }
      }
    }
    return profile;
  }
}
