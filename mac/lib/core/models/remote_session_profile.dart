import 'dart:convert';

import 'osmium_settings.dart';

/// Normalized [0, 1] OSD corner position inside the video stage.
class OsdPosition {
  const OsdPosition(this.x, this.y);

  final double x;
  final double y;

  static OsdPosition? fromJson(dynamic json) {
    if (json is! Map) return null;
    final rawX = json['x'];
    final rawY = json['y'];
    if (rawX is! num || rawY is! num) return null;
    final x = rawX.toDouble();
    final y = rawY.toDouble();
    if (!x.isFinite || !y.isFinite) return null;
    return OsdPosition(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
  }

  Map<String, dynamic> toJson() => {
    'x': x.clamp(0.0, 1.0),
    'y': y.clamp(0.0, 1.0),
  };

  @override
  bool operator ==(Object other) =>
      other is OsdPosition && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}

class RemoteOsdLayout {
  const RemoteOsdLayout({this.performance, this.network});

  final OsdPosition? performance;
  final OsdPosition? network;

  bool get isEmpty => performance == null && network == null;

  RemoteOsdLayout copyWith({
    OsdPosition? performance,
    OsdPosition? network,
    bool clearPerformance = false,
    bool clearNetwork = false,
  }) => RemoteOsdLayout(
    performance: clearPerformance ? null : (performance ?? this.performance),
    network: clearNetwork ? null : (network ?? this.network),
  );

  static RemoteOsdLayout? fromJson(dynamic json) {
    if (json is! Map) return null;
    final perf = OsdPosition.fromJson(json['performance']);
    final net = OsdPosition.fromJson(json['network']);
    if (perf == null && net == null) return null;
    return RemoteOsdLayout(performance: perf, network: net);
  }

  Map<String, dynamic> toJson() => {
    if (performance != null) 'performance': performance!.toJson(),
    if (network != null) 'network': network!.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is RemoteOsdLayout &&
      other.performance == performance &&
      other.network == network;

  @override
  int get hashCode => Object.hash(performance, network);
}

/// Choices made while controlling one host, restored on the next session with it.
class RemoteSessionProfile {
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
    this.osdLayout,
  }) : settings = settings ?? {};

  /// Only the [OsmiumSettings] JSON keys changed during sessions with this host.
  final Map<String, dynamic> settings;
  int? displayIndex;
  String? displayKey;
  bool? privacyScreen;
  bool signOutAfterSession;
  bool? audioMuted;
  int? audioVolume;
  bool? virtualSpeaker;
  bool? micEnabled;
  int? orientationMode;
  RemoteOsdLayout? osdLayout;

  OsmiumSettings apply(OsmiumSettings base) => settings.isEmpty
      ? base
      : OsmiumSettings.fromJson({
          ...base.toJson(),
          ...settings,
          'enableIpv6Direct': base.enableIpv6Direct,
          'connectionWarnings': base.connectionWarnings,
          'allowSessionClipboard': base.allowSessionClipboard,
        });

  /// Settings JSON entries in [next] that differ from [prev].
  static Map<String, dynamic> diff(OsmiumSettings prev, OsmiumSettings next) {
    final a = prev.toJson();
    return {
      for (final e in next.toJson().entries)
        if (e.key != 'connectionWarnings' &&
            e.key != 'allowSessionClipboard' &&
            jsonEncode(a[e.key]) != jsonEncode(e.value))
          e.key: e.value,
    };
  }

  Map<String, dynamic> toJson() => {
    'settings': settings,
    'displayIndex': ?displayIndex,
    'displayKey': ?displayKey,
    'privacyScreen': ?privacyScreen,
    'signOutAfterSession': signOutAfterSession,
    'audioMuted': ?audioMuted,
    'audioVolume': ?audioVolume,
    'virtualSpeaker': ?virtualSpeaker,
    'micEnabled': ?micEnabled,
    'orientationMode': ?orientationMode,
    if (osdLayout != null && !osdLayout!.isEmpty)
      'osdLayout': osdLayout!.toJson(),
  };

  factory RemoteSessionProfile.fromJson(Map<String, dynamic> json) =>
      RemoteSessionProfile(
        settings: json['settings'] is Map
            ? Map<String, dynamic>.from(json['settings'] as Map)
            : null,
        displayIndex: (json['displayIndex'] as num?)?.toInt(),
        displayKey: json['displayKey'] as String?,
        privacyScreen: json['privacyScreen'] as bool?,
        signOutAfterSession: json['signOutAfterSession'] == true,
        audioMuted: json['audioMuted'] as bool?,
        audioVolume: (json['audioVolume'] as num?)?.toInt().clamp(0, 100),
        virtualSpeaker: json['virtualSpeaker'] as bool?,
        micEnabled: json['micEnabled'] as bool?,
        orientationMode: (json['orientationMode'] as num?)?.toInt(),
        osdLayout: RemoteOsdLayout.fromJson(json['osdLayout']),
      );
}
