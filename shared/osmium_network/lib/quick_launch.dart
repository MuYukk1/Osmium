class QuickLaunchBrowseEntry {
  const QuickLaunchBrowseEntry({required this.name, required this.path});

  final String name;
  final String path;

  static List<QuickLaunchBrowseEntry> listFromJson(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .take(1000)
        .map(
          (m) => QuickLaunchBrowseEntry(
            name: (m['name'] ?? '').toString(),
            path: (m['path'] ?? '').toString(),
          ),
        )
        .toList(growable: false);
  }
}

class QuickLaunchBrowseResult {
  const QuickLaunchBrowseResult({
    this.requestId = '',
    this.hostDeviceId = '',
    this.ok = false,
    this.code = 0,
    this.reason = '',
    this.currentPath = '',
    this.parentPath = '',
    this.directories = const [],
    this.executables = const [],
  });

  final String requestId;
  final String hostDeviceId;
  final bool ok;
  final int code;
  final String reason;
  final String currentPath;
  final String parentPath;
  final List<QuickLaunchBrowseEntry> directories;
  final List<QuickLaunchBrowseEntry> executables;

  factory QuickLaunchBrowseResult.fromJson(Map<String, dynamic> json) {
    return QuickLaunchBrowseResult(
      requestId: (json['requestId'] ?? '').toString(),
      hostDeviceId: (json['hostDeviceId'] ?? '').toString(),
      ok: json['ok'] == true,
      code: (json['code'] as num?)?.toInt() ?? 0,
      reason: (json['reason'] ?? '').toString(),
      currentPath: (json['currentPath'] ?? '').toString(),
      parentPath: (json['parentPath'] ?? '').toString(),
      directories: QuickLaunchBrowseEntry.listFromJson(json['directories']),
      executables: QuickLaunchBrowseEntry.listFromJson(json['executables']),
    );
  }
}

class QuickLaunchValidateResult {
  const QuickLaunchValidateResult({
    this.requestId = '',
    this.hostDeviceId = '',
    this.ok = false,
    this.code = 0,
    this.reason = '',
    this.needsExeSelection = false,
    this.directoryPath = '',
    this.resolvedExePath = '',
    this.suggestedName = '',
    this.iconData,
    this.candidates = const [],
  });

  final String requestId;
  final String hostDeviceId;
  final bool ok;
  final int code;
  final String reason;
  final bool needsExeSelection;
  final String directoryPath;
  final String resolvedExePath;
  final String suggestedName;
  final String? iconData;
  final List<QuickLaunchBrowseEntry> candidates;

  factory QuickLaunchValidateResult.fromJson(Map<String, dynamic> json) {
    return QuickLaunchValidateResult(
      requestId: (json['requestId'] ?? '').toString(),
      hostDeviceId: (json['hostDeviceId'] ?? '').toString(),
      ok: json['ok'] == true,
      code: (json['code'] as num?)?.toInt() ?? 0,
      reason: (json['reason'] ?? '').toString(),
      needsExeSelection: json['needsExeSelection'] == true,
      directoryPath: (json['directoryPath'] ?? '').toString(),
      resolvedExePath: (json['resolvedExePath'] ?? '').toString(),
      suggestedName: (json['suggestedName'] ?? '').toString(),
      iconData: json['iconData'] is String ? json['iconData'] as String : null,
      candidates: QuickLaunchBrowseEntry.listFromJson(json['candidates']),
    );
  }
}
