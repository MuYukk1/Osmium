import 'dart:async';

import 'package:flutter/material.dart';

import 'steam_library.dart';

export 'steam_library.dart';

Future<T?> _page<T>(
  BuildContext context,
  SteamClient client,
  String title,
  Widget child,
) {
  final inherited = Theme.of(context);
  final desktop = MediaQuery.sizeOf(context).width >= 680;
  final theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff3075b8),
      brightness: inherited.brightness,
    ),
    fontFamily: DefaultTextStyle.of(context).style.fontFamily,
    useMaterial3: true,
  );
  return Navigator.of(context).push<T>(
    MaterialPageRoute<T>(
      builder: (context) => Theme(
        data: theme,
        child: Scaffold(
          appBar: AppBar(
            title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            centerTitle: !desktop,
            leading: IconButton(
              tooltip: client.text('Back'),
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: child,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<SteamGame?> openSteamLibrary(
  BuildContext context,
  SteamClient client,
  SteamTarget target,
  Set<String> added,
) => _page(
  context,
  client,
  client.text('Library'),
  _Library(client, target, added),
);

Future<SteamChoice?> openSteamDetail(
  BuildContext context,
  SteamClient client,
  SteamTarget target,
  String id,
  String name,
  Future<bool> Function(String) openUrl,
) => _page(context, client, name, _Detail(client, target, id, name, openUrl));

Future<void> openSteamModes(
  BuildContext context,
  SteamClient client, {
  String id = '',
  String name = '',
}) async {
  await _page<void>(
    context,
    client,
    client.text('Settings'),
    _Modes(client, id, name),
  );
}

Future<SteamTarget?> selectSteamTarget(
  BuildContext context,
  SteamClient client,
  List<SteamTarget> targets,
) {
  if (targets.length == 1) return Future.value(targets.single);
  return showDialog<SteamTarget>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(client.text('Target')),
      children: [
        if (targets.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(client.text('NoHost')),
          ),
        for (final t in targets)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, t),
            child: ListTile(
              leading: const Icon(Icons.desktop_windows_rounded),
              title: Text(t.name),
              subtitle: Text(t.id),
            ),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context),
          child: Text(client.text('Cancel')),
        ),
      ],
    ),
  );
}

String _size(int bytes) {
  var size = bytes.toDouble();
  var unit = 0;
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit++;
  }
  return size.toStringAsFixed(size > 100 || unit == 0 ? 0 : 1) +
      ' ' +
      units[unit];
}

class _Notice extends StatelessWidget {
  const _Notice(this.message, {this.retry, this.retryLabel});
  final String message;
  final VoidCallback? retry;
  final String? retryLabel;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
    child: Row(
      children: [
        Icon(
          retry == null
              ? Icons.info_outline_rounded
              : Icons.warning_amber_rounded,
          size: 20,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(message, style: Theme.of(context).textTheme.bodyMedium),
        ),
        if (retry != null)
          TextButton(onPressed: retry, child: Text(retryLabel!)),
      ],
    ),
  );
}

class _Library extends StatefulWidget {
  const _Library(this.client, this.target, this.added);
  final SteamClient client;
  final SteamTarget target;
  final Set<String> added;
  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  Timer? _timer;
  int _revision = 0, _page = 1, _total = 0;
  String _query = '';
  String? _error, _picking;
  bool _busy = true, _partial = false;
  List<SteamGame> _games = [];
  String t(String key) => widget.client.text(key);
  @override
  void initState() {
    super.initState();
    _load(1);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load(int page, {bool refresh = false}) async {
    _timer?.cancel();
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _error = null;
      _picking = null;
    });
    try {
      final data = await widget.client.call({
        'action': 'list',
        'device_id': widget.target.id,
        'page': page,
        'query': _query.trim(),
        'refresh': refresh,
      });
      if (!mounted || revision != _revision) return;
      final games = (data['games'] as List)
          .whereType<Map>()
          .take(40)
          .map(SteamGame.parse)
          .toList();
      setState(() {
        _games = games;
        _total = data['total'] as int;
        _page = page;
        _partial = data['partial'] == true;
      });
    } catch (e) {
      if (mounted && revision == _revision)
        setState(() {
          _error = widget.client.error(e);
          _games = [];
          _total = 0;
        });
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  Future<void> _pick(SteamGame game) async {
    if (_picking != null || _busy) return;
    final revision = ++_revision;
    setState(() {
      _picking = game.id;
      _error = null;
    });
    try {
      final details = await widget.client.detail(
        widget.target.id,
        game.id,
        Localizations.localeOf(context).languageCode,
      );
      if (mounted &&
          revision == _revision &&
          ModalRoute.of(context)?.isCurrent == true)
        Navigator.pop(context, details);
    } catch (e) {
      if (mounted && revision == _revision)
        setState(() {
          _error = widget.client.error(e);
          _picking = null;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.desktop_windows_rounded),
            title: Text(widget.target.name),
            subtitle: Text(t('Installed') + '  ' + _total.toString()),
            trailing: IconButton.filledTonal(
              tooltip: t('Refresh'),
              onPressed: _busy || _picking != null
                  ? null
                  : () => _load(1, refresh: true),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ),
          TextField(
            maxLength: 80,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              counterText: '',
              hintText: t('Search'),
              filled: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (v) {
              _query = v;
              _revision++;
              _timer?.cancel();
              setState(() {
                _busy = true;
                _picking = null;
              });
              _timer = Timer(const Duration(milliseconds: 350), () => _load(1));
            },
            onSubmitted: (_) => _load(1),
          ),
          const SizedBox(height: 10),
          if (_partial && !_busy && _error == null) _Notice(t('Partial')),
          if (_error != null)
            _Notice(
              _error!,
              retry: () => _load(_page),
              retryLabel: t('Refresh'),
            ),
          Expanded(
            child: _busy
                ? Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: t('Loading'),
                    ),
                  )
                : _games.isEmpty
                ? Center(child: Text(_error == null ? t('Empty') : ''))
                : ListView.separated(
                    key: ValueKey((_query, _page)),
                    itemCount: _games.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, i) {
                      final game = _games[i];
                      final added = widget.added.contains(game.id);
                      return Material(
                        color: colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: Icon(
                            Icons.sports_esports_rounded,
                            color: colors.primary,
                          ),
                          title: Text(
                            game.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            t('Id') +
                                ' ' +
                                game.id +
                                (game.size > 0
                                    ? '    ' + _size(game.size)
                                    : ''),
                          ),
                          trailing: added
                              ? Text(t('Added'))
                              : _picking == game.id
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.add_circle_outline_rounded),
                          enabled: !added && _picking == null,
                          onTap: () => _pick(game),
                        ),
                      );
                    },
                  ),
          ),
          if (_total > 40)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  tooltip: t('Previous'),
                  icon: const Icon(Icons.chevron_left),
                  onPressed: !_busy && _picking == null && _page > 1
                      ? () => _load(_page - 1)
                      : null,
                ),
                Text(
                  _page.toString() + ' / ' + ((_total + 39) ~/ 40).toString(),
                ),
                IconButton(
                  tooltip: t('Next'),
                  icon: const Icon(Icons.chevron_right),
                  onPressed: !_busy && _picking == null && _page * 40 < _total
                      ? () => _load(_page + 1)
                      : null,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Detail extends StatefulWidget {
  const _Detail(this.client, this.target, this.id, this.name, this.openUrl);
  final SteamClient client;
  final SteamTarget target;
  final String id, name;
  final Future<bool> Function(String) openUrl;
  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  SteamGame? _game;
  String? _error;
  bool _busy = false, _opening = false, _started = false;
  String t(String k) => widget.client.text(k);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final game = await widget.client.detail(
        widget.target.id,
        widget.id,
        Localizations.localeOf(context).languageCode,
      );
      if (mounted) setState(() => _game = game);
    } catch (e) {
      if (mounted) setState(() => _error = widget.client.error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _community() async {
    var ok = false;
    try {
      ok = await widget.openUrl(
        'https://steamcommunity.com/app/' + widget.id + '/',
      );
    } catch (_) {}
    if (!ok && mounted) setState(() => _error = t('OpenError'));
  }

  Future<void> _chooseAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(t('Account')),
        content: Text(t('Guest')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Switch')),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _launch(action: 'chooser');
  }

  Future<void> _launch({String action = 'play'}) async {
    if (_opening || !widget.client.active) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      var mode = 'online';
      if (action == 'play') {
        final modes = await widget.client.settings();
        mode = modes.resolve(widget.id);
        if (!mounted) return;
        if (mode != 'online' && mode != 'offline') {
          var remember = false;
          final result = await showDialog<String>(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, update) => AlertDialog(
                title: Text(t('Choose')),
                scrollable: true,
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(t('Note')),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, 'online'),
                      icon: const Icon(Icons.cloud_done_outlined),
                      label: Text(t('Online')),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: () => Navigator.pop(context, 'offline'),
                      icon: const Icon(Icons.cloud_off_outlined),
                      label: Text(t('Offline')),
                    ),
                    CheckboxListTile(
                      value: remember,
                      onChanged: (v) => update(() => remember = v == true),
                      title: Text(t('Remember')),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(t('Cancel')),
                  ),
                ],
              ),
            ),
          );
          if (result == null || !mounted) return;
          mode = result;
          if (remember)
            await widget.client.save(
              mode,
              id: widget.id,
              name: _game?.name ?? widget.name,
            );
        }
      }
      if (mounted &&
          widget.client.active &&
          ModalRoute.of(context)?.isCurrent == true)
        Navigator.pop<SteamChoice>(context, (mode: mode, action: action));
    } catch (e) {
      if (mounted) setState(() => _error = t('SaveFailed'));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final game = _game;
    final details = <String, String>{
      'Id': widget.id,
      'Publisher': game?.publisher ?? '',
      'Build': game?.build ?? '',
      'Version': game?.version ?? '',
      'Size': game != null && game.size > 0 ? _size(game.size) : '',
      'Target': widget.target.name,
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (game?.hero case final image?)
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Image.memory(
              image,
              width: double.infinity,
              fit: BoxFit.cover,
              cacheWidth: 960,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        const SizedBox(height: 16),
        Text(
          game?.name ?? widget.name,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _opening ? null : () => _launch(),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(t('Launch')),
            ),
            FilledButton.tonalIcon(
              onPressed: _opening
                  ? null
                  : () => openSteamModes(
                      context,
                      widget.client,
                      id: widget.id,
                      name: game?.name ?? widget.name,
                    ),
              icon: const Icon(Icons.tune_rounded),
              label: Text(t('Settings')),
            ),
          ],
        ),
        if (_opening && ModalRoute.of(context)?.isCurrent == true)
          const LinearProgressIndicator(),
        if (_error != null)
          _Notice(_error!, retry: _load, retryLabel: t('Refresh')),
        _Notice(t('AuthHint')),
        ListTile(
          leading: const Icon(Icons.switch_account_outlined),
          title: Text(t('Account')),
          trailing: const Icon(Icons.chevron_right_rounded),
          enabled: !_opening,
          onTap: _chooseAccount,
        ),
        Card.filled(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('About'), style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (_busy && game == null)
                  const LinearProgressIndicator()
                else
                  Text(
                    game != null && game.description.isNotEmpty
                        ? game.description
                        : t('NoDescription'),
                  ),
                const Divider(height: 26),
                for (final d in details.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: Text(
                            t(d.key),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            d.value.isNotEmpty ? d.value : t('Unknown'),
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.groups_rounded),
          title: Text(t('Community')),
          trailing: const Icon(Icons.open_in_new_rounded),
          onTap: _community,
        ),
        ListTile(
          leading: const Icon(Icons.handyman_outlined),
          title: Text(t('Workshop')),
          subtitle: Text(
            t(game?.workshop == false ? 'NoWorkshop' : 'OpenWorkshop'),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          enabled: !_opening && game?.workshop != false,
          onTap: () => _launch(action: 'workshop'),
        ),
      ],
    );
  }
}

class _Modes extends StatefulWidget {
  const _Modes(this.client, this.id, this.name);
  final SteamClient client;
  final String id, name;
  @override
  State<_Modes> createState() => _ModesState();
}

class _ModesState extends State<_Modes> {
  SteamModes? _modes;
  String? _error;
  bool _busy = false;
  String t(String k) => widget.client.text(k);
  @override
  void initState() {
    super.initState();
    _change();
  }

  Future<void> _change({
    String? value,
    String id = '',
    String name = '',
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final modes = value == null
          ? await widget.client.settings()
          : await widget.client.save(value, id: id, name: name);
      if (mounted) setState(() => _modes = modes);
    } catch (e) {
      if (mounted)
        setState(
          () => _error = t(value == null ? 'Unavailable' : 'SaveFailed'),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _label(String mode) => t(switch (mode) {
    'online' => 'Online',
    'offline' => 'Offline',
    'inherit' => 'Inherit',
    _ => 'Ask',
  });
  Widget _row(String id, String name, String value) {
    return ListTile(
      title: Text(id.isEmpty ? t('Global') : name),
      subtitle: Text(_label(value)),
      trailing: const Icon(Icons.expand_more_rounded),
      enabled: !_busy,
      onTap: () async {
        final choice = await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(id.isEmpty ? t('Global') : name),
            children: [
              for (final mode in [
                if (id.isNotEmpty) 'inherit',
                'ask',
                'online',
                'offline',
              ])
                ListTile(
                  title: Text(_label(mode)),
                  trailing: mode == value
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(context, mode),
                ),
            ],
          ),
        );
        if (mounted && choice != null && value != choice)
          await _change(value: choice, id: id, name: name);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final modes = _modes;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      children: [
        Text(t('PolicyHint')),
        const SizedBox(height: 14),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          _Notice(_error!, retry: () => _change(), retryLabel: t('Refresh')),
        if (modes != null) ...[
          Card.filled(child: _row('', '', modes.global)),
          if (widget.id.isNotEmpty || modes.entries.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              t(widget.id.isNotEmpty ? 'Specific' : 'Overrides'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (widget.id.isNotEmpty)
              Card.filled(
                child: _row(widget.id, widget.name, modes.choice(widget.id)),
              )
            else
              for (final e in modes.entries)
                Card.filled(
                  child: _row(
                    e['id'] as String,
                    e['name'] as String,
                    e['mode'] as String,
                  ),
                ),
          ],
        ],
        const SizedBox(height: 18),
        _Notice(t('Note')),
      ],
    );
  }
}
