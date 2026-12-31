part of 'steam_controls.dart';

Future<T?> _page<T>(
  BuildContext context,
  SteamClient client,
  String title,
  Widget child,
) => Navigator.of(context).push<T>(
  MaterialPageRoute<T>(
    builder: (context) => Scaffold(
      backgroundColor: OsmiumColors.pageBg(
        Theme.of(context).brightness == Brightness.dark,
      ),
      body: Column(
        children: [
          MobileTopBar(title: title, onBack: () => Navigator.pop(context)),
          Expanded(child: SafeArea(top: false, child: child)),
        ],
      ),
    ),
  ),
);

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
  return showMiuixModalSheet<SteamTarget>(
    context: context,
    title: client.text('Target'),
    builder: (ctx) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      children: [
        if (targets.isEmpty) _Hint(client.text('NoHost')),
        for (final target in targets)
          MobileListTile(
            title: target.name,
            subtitle: target.id,
            icon: Icons.computer_rounded,
            onTap: () => Navigator.pop(ctx, target),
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
  return '${size.toStringAsFixed(size > 100 || unit == 0 ? 0 : 1)} ${units[unit]}';
}

class _Hint extends StatelessWidget {
  const _Hint(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
    child: Text(
      message,
      style: TextStyle(
        fontSize: 13,
        height: 1.5,
        color: OsmiumColors.textSecondary(
          Theme.of(context).brightness == Brightness.dark,
        ),
      ),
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
  final _search = TextEditingController();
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
    _search.dispose();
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
      if (mounted && revision == _revision) {
        setState(() {
          _error = widget.client.error(e);
          _games = [];
          _total = 0;
        });
      }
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
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, details);
      }
    } catch (e) {
      if (mounted && revision == _revision) {
        setState(() {
          _error = widget.client.error(e);
          _picking = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_busy && _picking == null;
    final maxPage = (_total + 39) ~/ 40;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              MobileListTile(
                title: widget.target.name,
                subtitle: '${t('Installed')}  $_total',
                padding: const EdgeInsets.symmetric(vertical: 12),
                icon: Icons.computer_outlined,
                showChevron: false,
                trailing: MobilePillButton(
                  label: t('Refresh'),
                  icon: Icons.refresh_rounded,
                  onTap: () {
                    if (enabled) _load(1, refresh: true);
                  },
                ),
              ),
              OsmiumTextField(
                controller: _search,
                hintText: t('Search'),
                textInputAction: TextInputAction.search,
                onChanged: (v) {
                  _query = v.length > 80 ? v.substring(0, 80) : v;
                  _revision++;
                  _timer?.cancel();
                  setState(() {
                    _busy = true;
                    _picking = null;
                  });
                  _timer = Timer(
                    const Duration(milliseconds: 300),
                    () => _load(1),
                  );
                },
                onSubmitted: (_) => _load(1),
              ),
              const SizedBox(height: 12),
              if (_busy || _picking != null)
                const MiuixLinearProgressIndicator(height: 3),
              if (_partial) _Hint(t('Partial')),
              if (_error != null) _Hint(_error!),
            ],
          ),
        ),
        Expanded(
          child: _games.isEmpty
              ? Center(
                  child: _busy
                      ? const MiuixCircularProgressIndicator()
                      : _Hint(_error == null ? t('Empty') : t('Refresh')),
                )
              : ListView.builder(
                  key: ValueKey((_page, _query)),
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                  itemCount: _games.length,
                  itemBuilder: (ctx, i) {
                    final game = _games[i];
                    final added = widget.added.contains(game.id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: MobileCard(
                        child: MobileListTile(
                          title: game.name,
                          subtitle: [
                            game.id,
                            if (game.size > 0) _size(game.size),
                          ].join(' - '),
                          icon: Icons.sports_esports_outlined,
                          trailing: _picking == game.id
                              ? const MiuixCircularProgressIndicator(size: 20)
                              : added
                              ? const Icon(Icons.done_rounded)
                              : const Icon(Icons.add_rounded),
                          showChevron: false,
                          enabled: enabled && !added,
                          onTap: () => _pick(game),
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (maxPage > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Row(
              children: [
                Expanded(
                  child: MiuixTextButton(
                    t('Previous'),
                    onPressed: enabled && _page > 1
                        ? () => _load(_page - 1)
                        : null,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text('$_page / $maxPage'),
                ),
                Expanded(
                  child: MiuixTextButton(
                    t('Next'),
                    onPressed: enabled && _page < maxPage
                        ? () => _load(_page + 1)
                        : null,
                  ),
                ),
              ],
            ),
          ),
      ],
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
      ok = await widget.openUrl('https://steamcommunity.com/app/${widget.id}/');
    } catch (_) {}
    if (!ok && mounted) setState(() => _error = t('OpenError'));
  }

  Future<void> _chooseAccount() async {
    final confirmed = await showMiuixConfirmDialog(
      context: context,
      title: t('Account'),
      message: t('Guest'),
      confirmLabel: t('Switch'),
    );
    if (mounted && confirmed) await _launch(action: 'chooser');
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
          final result = await showMiuixModalDialog<String>(
            context: context,
            title: t('Choose'),
            summary: t('Note'),
            contentBuilder: (ctx) => StatefulBuilder(
              builder: (ctx, update) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MobileListTile(
                    title: t('Remember'),
                    showChevron: false,
                    trailing: MobileSwitch(
                      value: remember,
                      onChanged: (v) => update(() => remember = v),
                    ),
                    onTap: () => update(() => remember = !remember),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: MiuixTextButton(
                          t('Offline'),
                          onPressed: () => Navigator.pop(ctx, 'offline'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: MiuixTextButton(
                          t('Online'),
                          colors: MiuixButtonDefaults.buttonColorsPrimary(ctx),
                          onPressed: () => Navigator.pop(ctx, 'online'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
          if (result == null || !mounted || !widget.client.active) return;
          mode = result;
          if (remember) {
            await widget.client.save(
              mode,
              id: widget.id,
              name: _game?.name ?? widget.name,
            );
          }
        }
      }
      if (mounted &&
          widget.client.active &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop<SteamChoice>(context, (mode: mode, action: action));
      }
    } catch (_) {
      if (mounted) setState(() => _error = t('SaveFailed'));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;
    final text = MiuixTheme.of(context).textStyles;
    final details = {
      'Target': widget.target.name,
      'Id': widget.id,
      'Publisher': game?.publisher ?? '',
      'Version': game?.version ?? '',
      'Build': game?.build ?? '',
      'Size': game != null && game.size > 0 ? _size(game.size) : '',
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        if (game?.hero != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Image.memory(
              game!.hero!,
              fit: BoxFit.fitWidth,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        if (_busy || _opening) const MiuixLinearProgressIndicator(height: 3),
        if (_error != null)
          MobileListTile(
            title: _error!,
            trailingText: t('Refresh'),
            onTap: _load,
          ),
        const SizedBox(height: 14),
        MiuixTextButton(
          t('Launch'),
          colors: MiuixButtonDefaults.buttonColorsPrimary(context),
          onPressed: _opening ? null : _launch,
        ),
        const SizedBox(height: 14),
        MobileCard(
          child: Column(
            children: [
              MobileListTile(
                title: t('Settings'),
                icon: Icons.tune_rounded,
                onTap: () => openSteamModes(
                  context,
                  widget.client,
                  id: widget.id,
                  name: game?.name ?? widget.name,
                ),
              ),
              const MobileDivider(),
              MobileListTile(
                title: t('Account'),
                icon: Icons.switch_account_outlined,
                enabled: !_opening,
                onTap: _chooseAccount,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        MobileCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('About'), style: text.title4),
              _Hint(
                game != null && game.description.isNotEmpty
                    ? game.description
                    : t('NoDescription'),
              ),
              const MobileDivider(indent: 0, endIndent: 0),
              for (final entry in details.entries)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 2, child: Text(t(entry.key))),
                      Expanded(
                        flex: 3,
                        child: Text(
                          entry.value.isNotEmpty ? entry.value : t('Unknown'),
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        MobileCard(
          child: Column(
            children: [
              MobileListTile(
                title: t('Community'),
                icon: Icons.forum_outlined,
                onTap: _community,
              ),
              const MobileDivider(),
              MobileListTile(
                title: t('Workshop'),
                icon: Icons.extension_outlined,
                subtitle: t(
                  game?.workshop == false ? 'NoWorkshop' : 'OpenWorkshop',
                ),
                enabled: game?.workshop != false && !_opening,
                onTap: () => _launch(action: 'workshop'),
              ),
            ],
          ),
        ),
        _Hint(t('AuthHint')),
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
      if (mounted) {
        setState(
          () => _error = t(value == null ? 'Unavailable' : 'SaveFailed'),
        );
      }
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

  Widget _row(String id, String name, String value) =>
      MobileOptionDropdown<String>(
        options: [if (id.isNotEmpty) 'inherit', 'ask', 'online', 'offline'],
        value: value,
        labelFor: _label,
        onSelected: (next) {
          if (!_busy && next != value) _change(value: next, id: id, name: name);
        },
        anchorBuilder: (open) => MobileListTile(
          title: id.isEmpty ? t('Global') : name,
          trailingText: _label(value),
          enabled: !_busy,
          onTap: open,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final modes = _modes;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _Hint(t('PolicyHint')),
        if (_busy) const MiuixLinearProgressIndicator(height: 3),
        if (_error != null)
          MobileListTile(
            title: _error!,
            trailingText: t('Refresh'),
            onTap: _change,
          ),
        if (modes != null) ...[
          MobileCard(child: _row('', '', modes.global)),
          if (widget.id.isNotEmpty || modes.entries.isNotEmpty) ...[
            _Hint(t(widget.id.isNotEmpty ? 'Specific' : 'Overrides')),
            MobileCard(
              child: Column(
                children: [
                  if (widget.id.isNotEmpty)
                    _row(widget.id, widget.name, modes.choice(widget.id))
                  else
                    for (final item in modes.entries)
                      _row(
                        item['id'] as String,
                        item['name'] as String,
                        item['mode'] as String,
                      ),
                ],
              ),
            ),
          ],
        ],
        _Hint(t('Note')),
      ],
    );
  }
}
