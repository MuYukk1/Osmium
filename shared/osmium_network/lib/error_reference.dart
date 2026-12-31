import 'dart:convert';

class ErrorCodeEntry {
  const ErrorCodeEntry(this.code, this.group, this.symbol, this.description);

  final String code;
  final String group;
  final String symbol;
  final String description;
}

class ErrorReference {
  ErrorReference._(this._labels, this.entries);

  final Map<String, String> _labels;
  final List<ErrorCodeEntry> entries;
  String label(String key) => _labels[key]!;
  Map<String, String> get groups => {
    'All': label('All'),
    for (final item in entries) item.group: label(item.group),
  };

  static Future<ErrorReference> load(
    String language,
    Future<String> Function(String) read,
  ) async {
    final raw = await read('packages/osmium_network/assets/error_codes.json');
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final locale = language == 'zh' ? 'zh' : 'en';
    final texts = data['labels'] as Map<String, dynamic>;
    final labels = texts.map(
      (key, value) => MapEntry(key, value[locale] as String),
    );
    final entries = [
      for (final item in (data['entries'] as List).cast<Map<String, dynamic>>())
        ErrorCodeEntry(
          item['code'] as String,
          item['group'] as String,
          item['name'] as String,
          item[locale] as String,
        ),
    ];
    return ErrorReference._(labels, entries);
  }

  List<ErrorCodeEntry> search(String input, String group) {
    final query = input.trim().toLowerCase();
    final terms = query.split(RegExp(r'\s+'));
    final matches = <ErrorCodeEntry>[];
    for (final entry in entries) {
      if (group != 'All' && entry.group != group) continue;
      final code = entry.code.toLowerCase();
      if (query == code) {
        matches.insert(0, entry);
        continue;
      }
      final text =
          '$code ${entry.symbol} ${entry.description} ${label(entry.group)}'
              .toLowerCase();
      if (terms.every(text.contains)) matches.add(entry);
    }
    return matches;
  }
}
