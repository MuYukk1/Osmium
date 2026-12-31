import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' as vt;

import 'terminal_wire.dart';

class TerminalPhoneUi {
  const TerminalPhoneUi({required this.confirm, required this.notify, required this.editor});

  final Future<bool> Function(BuildContext context, String title, String message) confirm;
  final void Function(BuildContext context, String message) notify;
  final Widget Function(BuildContext context, TextEditingController controller, FocusNode focus,
    VoidCallback send) editor;
}

Future<void> openTerminals(
  BuildContext context,
  TerminalLink? Function() connection,
  Map<String, String> labels, {
  bool local = false,
}) async {
  final theme = Theme.of(context);
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => Theme(
        data: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xff4275cf),
            brightness: theme.brightness,
          ),
          fontFamily: DefaultTextStyle.of(context).style.fontFamily,
        ),
        child: TerminalManager(
          connection: connection,
          labels: labels,
          local: local,
        ),
      ),
    ),
  );
}

class TerminalManager extends StatefulWidget {
  const TerminalManager({
    super.key,
    required this.connection,
    required this.labels,
    this.local = false,
    this.phone,
  });
  final TerminalLink? Function() connection;
  final Map<String, String> labels;
  final bool local;
  final TerminalPhoneUi? phone;
  @override
  State<TerminalManager> createState() => _TerminalManagerState();
}

class _TerminalManagerState extends State<TerminalManager> {
  String t(String k) => widget.labels[k] ?? k;
  TerminalLink? _peer;
  TerminalList? _catalog;
  TerminalBinding? _binding;
  Timer? _poll;
  StreamSubscription<String>? _reading;
  final _controller = vt.TerminalController();
  final _screen = GlobalKey<vt.TerminalViewState>();
  vt.Terminal? _terminal;
  int _resume = 0, _cycles = 0, _generation = 0;
  bool _opening = false,
      _refreshing = false,
      _legacy = false,
      _ctrl = false,
      _alt = false;
  double _font = 15;

  final _draft = TextEditingController();
  final _draftFocus = FocusNode();
  final _scroll = ScrollController();
  bool _editing = false, _selecting = false;
  Offset? _selectionStart;
  Timer? _resizeTimer;
  (int, int)? _lastSize;
  (int, int)? _desiredSize;

  void _resize(TerminalBinding session, int cols, int rows) {
    final size = (cols.clamp(2, 1000), rows.clamp(2, 600));
    if (_desiredSize == size) return;
    _desiredSize = size;
    _resizeTimer?.cancel();
    void apply() {
      if (!mounted || session != _binding || _lastSize == size) return;
      _lastSize = size;
      session.resize(size.$1, size.$2);
    }
    if (_lastSize == null) {
      apply();
    } else {
      _resizeTimer = Timer(const Duration(milliseconds: 140), apply);
    }
  }

  void _notice(String message) {
    if (widget.phone case final ui?) {
      ui.notify(context, message);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _edit() {
    _screen.currentState?.closeKeyboard();
    setState(() { _editing = !_editing; _selecting = false; });
    if (_editing) {
      _draftFocus.requestFocus();
    } else {
      _draftFocus.unfocus();
    }
  }

  Future<void> _submitDraft() async {
    final session = _binding;
    if (session == null || session.closed) return;
    final command = _draft.text;
    if (utf8.encode(command).length > 131060) {
      _notice(t('TooLong'));
      return;
    }
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(command) && !await _confirm('Paste', 'PasteConfirm')) return;
    if (!mounted || session != _binding || session.closed || _draft.text != command) return;
    _draft.clear();
    if (command.isNotEmpty) _terminal?.paste(command);
    _send('\r', session);
    _draftFocus.requestFocus();
  }

  void _selectAll() {
    if (_editing && _draftFocus.hasFocus && _draft.text.isNotEmpty) {
      _draft.selection = TextSelection(baseOffset: 0, extentOffset: _draft.text.length);
      return;
    }
    final terminal = _terminal;
    if (terminal == null || terminal.buffer.height == 0) return;
    _controller.setSelection(
      terminal.buffer.createAnchor(0, 0),
      terminal.buffer.createAnchor(terminal.viewWidth, terminal.buffer.height - 1),
    );
  }

  void _select(Offset start, [Offset? end]) {
    final render = _screen.currentState?.renderTerminal;
    if (render == null || !render.attached) return;
    render.selectCharacters(render.globalToLocal(start), end == null ? null : render.globalToLocal(end));
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed) {
      if (key == LogicalKeyboardKey.keyA && (widget.phone != null || keys.isShiftPressed || keys.isMetaPressed)) {
        _selectAll();
        return KeyEventResult.handled;
      }
      if ((key == LogicalKeyboardKey.keyC || key == LogicalKeyboardKey.keyX) && _controller.selection != null) {
        _copy();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        unawaited(_paste());
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      final session = _binding;
      if (session != null) _send('\r', session);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _terminalScreen() {
    final terminal = _terminal!;
    return RepaintBoundary(
      child: Stack(fit: StackFit.expand, children: [
        vt.TerminalView(
          terminal,
          key: _screen,
          controller: _controller,
          scrollController: _scroll,
          textStyle: vt.TerminalStyle(fontSize: _font),
          keyboardType: TextInputType.multiline,
          deleteDetection: true,
          simulateScroll: false,
          onKeyEvent: _key,
          autofocus: widget.phone == null && MediaQuery.sizeOf(context).width > 700,
          padding: const EdgeInsets.all(8),
        ),
        if (_selecting) GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (tap) => _select(tap.globalPosition, tap.globalPosition),
          onPanStart: (event) => _selectionStart = event.globalPosition,
          onPanUpdate: (event) {
            final start = _selectionStart;
            if (start != null) _select(start, event.globalPosition);
          },
          onPanEnd: (_) => _selectionStart = null,
          onPanCancel: () => _selectionStart = null,
        ),
      ]),
    );
  }
  String? _error;

  @override
  void initState() {
    super.initState();
    _peer = widget.connection();
    unawaited(_reload());
    _poll = Timer.periodic(const Duration(seconds: 1), (_) {
      final link = widget.connection();
      if (link != _peer || (link?.closed == true && _binding != null)) {
        _generation++;
        _detach(reconnect: true);
        _peer = link;
        _catalog = null;
        _legacy = false;
        _opening = _refreshing = false;
        unawaited(_reload());
      } else if (++_cycles % 8 == 0 &&
          _binding == null &&
          !_opening &&
          !_legacy) {
        unawaited(_reload(quiet: true));
      }
    });
  }

  @override
  void dispose() {
    _generation++;
    _poll?.cancel();
    _detach();
    _controller.dispose();
    _scroll.dispose();
    _draftFocus.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _detach({bool reconnect = false}) {
    final previous = _binding;
    if (!reconnect)
      _resume = 0;
    else if (previous != null && !previous.legacy)
      _resume = previous.id;
    _binding = null;
    _resizeTimer?.cancel();
    _lastSize = _desiredSize = null;
    _selectionStart = null;
    _selecting = _editing = false;
    _draft.clear();
    _terminal?.onOutput = null;
    _terminal?.onResize = null;
    _terminal = null;
    _controller.clearSelection();
    _ctrl = false;
    _alt = false;
    unawaited(_reading?.cancel());
    _reading = null;
    previous?.detach();
  }

  String _failure(Object e) => t(switch (e) {
    ShellFailure.denied => 'Denied',
    ShellFailure.busy => 'Busy',
    ShellFailure.ended => 'Ended',
    ShellFailure.timeout => 'Timeout',
    _ => 'Unavailable',
  });

  String _name(ShellKind kind) => t(switch (kind) {
    ShellKind.powerShell => 'PowerShell',
    ShellKind.cmd => 'Cmd',
    ShellKind.shell => 'Shell',
    ShellKind.git =>
      _catalog?.supports(ShellKind.cmd) == true ? 'GitBash' : 'Git',
    _ => 'Default',
  });

  String _time(int seconds) {
    if (seconds >= 3600)
      return (seconds ~/ 3600).toString() +
          t('Hours') +
          (seconds % 3600 < 60
              ? ''
              : ' ' + (seconds % 3600 ~/ 60).toString() + t('Minutes'));
    if (seconds >= 60) return (seconds ~/ 60).toString() + t('Minutes');
    return seconds.toString() + t('Seconds');
  }

  Future<void> _reload({bool quiet = false}) async {
    if (!_alive || _refreshing || _opening || _binding != null) return;
    final generation = _generation, peer = _peer;
    if (peer == null || peer.closed) {
      setState(() => _error = t('Unavailable'));
      return;
    }
    if (!quiet)
      setState(() {
        _error = null;
        _refreshing = true;
      });
    else
      _refreshing = true;
    try {
      final catalog = await peer.list();
      if (!_alive || generation != _generation) return;
      if (catalog == null) throw ShellFailure.unavailable;
      _legacy = false;
      _catalog = catalog;
      _error = null;
    } catch (e) {
      if (!_alive || generation != _generation) return;
      _legacy =
          !widget.local && _catalog == null && !peer.closed && _resume == 0;
      _error = _legacy ? null : _failure(e);
    } finally {
      if (_alive && generation == _generation)
        setState(() => _refreshing = false);
    }
    if (_alive &&
        generation == _generation &&
        _resume > 0 &&
        _catalog != null) {
      final target = _resume;
      final rows = _catalog!.rows.where((r) => r.id == target);
      if (rows.isNotEmpty && rows.first.attached) return;
      _resume = 0;
      if (rows.isNotEmpty)
        await _open(id: target);
      else
        setState(() => _error = t('Expired'));
    }
  }

  bool get _alive => mounted;
  Future<void> _open({int id = 0, ShellKind kind = ShellKind.automatic}) async {
    final peer = _peer;
    if (peer == null || _opening || _refreshing || peer.closed) return;
    final generation = ++_generation;
    final old = _binding;
    setState(() {
      _detach();
      _resume = id;
      _opening = true;
      _error = null;
    });
    try {
      if (old != null)
        await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted || generation != _generation) return;
      final session = await peer.acquire(
        terminalId: id,
        kind: kind,
        legacy: _legacy,
      );
      if (!mounted ||
          generation != _generation ||
          peer != widget.connection()) {
        session.detach();
        return;
      }
      _binding = session;
      final renderer = _terminal = vt.Terminal(
        maxLines: 4000,
        reflowEnabled: widget.phone == null && !(_catalog?.supports(ShellKind.cmd) ?? false),
        onResize: (cols, rows, _, _) => _resize(session, cols, rows),
        onOutput: (text) => _send(text, session),
      );
      _reading = session.output
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(
            (data) {
              if (mounted && session == _binding) renderer.write(data);
            },
            onDone: () {
              if (!mounted || session != _binding) return;
              setState(() {
                _opening = false;
                _detach(reconnect: peer.closed);
                _error = t('Ended');
              });
              if (!peer.closed) unawaited(_reload());
            },
          );
    } catch (e) {
      if (mounted && generation == _generation) _error = _failure(e);
    } finally {
      if (mounted && generation == _generation) {
        if (!peer.closed && peer == widget.connection()) _resume = 0;
        setState(() => _opening = false);
      }
    }
  }

  void _send(String text, TerminalBinding session) {
    if (_binding != session ||
        session.closed ||
        text.isEmpty ||
        widget.connection() != _peer)
      return;
    if (text == '\n' || text == '\r\n') text = '\r';
    if (_ctrl && text.length == 1) {
      final key = text.toUpperCase().codeUnitAt(0);
      if (key >= 64 && key <= 95) text = String.fromCharCode(key - 64);
    }
    if (_alt) text = '\x1b' + text;
    if (_ctrl || _alt)
      setState(() {
        _ctrl = false;
        _alt = false;
      });
    session.input(Uint8List.fromList(utf8.encode(text)));
  }

  Future<bool> _confirm(String title, String message) async {
    if (widget.phone case final phone?) {
      return phone.confirm(context, t(title), t(message));
    }
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(t(title)),
            content: Text(t(message)),
            scrollable: true,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(t(title)),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _admin(TerminalBinding session) async {
    final peer = _peer;
    if (peer == null ||
        _opening ||
        !await _confirm(widget.local ? 'AdminHost' : 'Admin', 'AdminInfo') ||
        !mounted ||
        peer != _peer ||
        peer != widget.connection() ||
        session != _binding)
      return;
    setState(() => _opening = true);
    try {
      await peer.requestAdmin(session.id);
      if (!mounted || session != _binding || peer != widget.connection()) return;
      _notice(t('AdminRequested'));
    } catch (_) {
      if (mounted && session == _binding) {
        _notice(t('AdminDenied'));
      }
    } finally {
      if (mounted && peer == _peer && session == _binding) {
        setState(() => _opening = false);
      }
    }
  }

  Future<void> _terminate(int id) async {
    final peer = _peer;
    if (peer == null ||
        _opening ||
        id == 0 ||
        !await _confirm('Terminate', 'EndConfirm') ||
        !mounted ||
        peer != _peer)
      return;
    setState(() => _opening = true);
    try {
      await peer.terminate(id);
      if (!mounted || peer != _peer) return;
      if (_binding?.id == id) _detach();
    } catch (e) {
      if (mounted && peer == _peer) setState(() => _error = _failure(e));
    } finally {
      if (mounted && peer == _peer) setState(() => _opening = false);
    }
    if (mounted && _binding == null) await _reload();
  }

  void _copy({bool cut = false}) {
    final range = _draft.selection;
    if (_editing && range.isValid && !range.isCollapsed) {
      unawaited(Clipboard.setData(ClipboardData(text: range.textInside(_draft.text))));
      if (cut) {
        _draft.value = TextEditingValue(
          text: _draft.text.replaceRange(range.start, range.end, ''),
          selection: TextSelection.collapsed(offset: range.start),
        );
      }
      return;
    }
    if (cut) return;
    final selection = _controller.selection;
    final terminal = _terminal;
    if (selection == null || terminal == null) return;
    final text = terminal.buffer.getText(selection);
    if (text.isNotEmpty && utf8.encode(text).length <= 1048576) {
      if (_selecting) setState(() => _selecting = false);
      unawaited(Clipboard.setData(ClipboardData(text: text)));
      _controller.clearSelection();
    }
  }

  Future<void> _paste() async {
    final session = _binding;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted || session != _binding || session == null)
      return;
    if (utf8.encode(text).length > 131060) {
      _notice(t('TooLong'));
      return;
    }
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(text) &&
        !await _confirm('Paste', 'PasteConfirm'))
      return;
    if (session != _binding || !mounted) return;
    if (_editing) {
      final selection = _draft.selection;
      final start = selection.isValid ? selection.start : _draft.text.length;
      final end = selection.isValid ? selection.end : start;
      _draft.value = TextEditingValue(text: _draft.text.replaceRange(start, end, text),
        selection: TextSelection.collapsed(offset: start + text.length));
      _draftFocus.requestFocus();
    } else {
      _terminal?.paste(text);
    }
  }

  void _back() {
    if (_binding == null) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _detach();
      _opening = false;
    });
    unawaited(_reload());
  }

  Widget _keyboard() {
    final binding = _binding!;
    Widget key(String label, String input) => TextButton(
      onPressed: () => _send(input, binding),
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 42),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        foregroundColor: Colors.white,
      ),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
    Widget held(String label, bool active, VoidCallback fn) => TextButton(
      onPressed: fn,
      style: TextButton.styleFrom(
        minimumSize: const Size(46, 42),
        backgroundColor: active ? const Color(0xff395b88) : null,
        foregroundColor: active ? Colors.white : const Color(0xffa7cfff),
      ),
      child: Text(label),
    );
    Widget action(String name, IconData icon, VoidCallback fn) => IconButton(
      onPressed: fn,
      icon: Icon(icon, size: 21),
      tooltip: t(name),
      color: Colors.white,
    );
    return ColoredBox(
      color: const Color(0xff202530),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            action('Keyboard', Icons.keyboard_rounded, () {
              if (_editing) _edit();
              _screen.currentState?.requestKeyboard();
            }),
            if (widget.phone != null) ...[
              action('Compose', _editing ? Icons.edit_off_rounded : Icons.edit_rounded, _edit),
              action('Select', _selecting ? Icons.deselect_rounded : Icons.text_fields_rounded, () {
                _screen.currentState?.closeKeyboard();
                setState(() => _selecting = !_selecting);
              }),
              action('SelectAll', Icons.select_all_rounded, _selectAll),
              if (_editing) action('Cut', Icons.content_cut_rounded, () => _copy(cut: true)),
              action('Copy', Icons.copy_rounded, _copy),
              action('Paste', Icons.content_paste_rounded, _paste),
            ],
            key(t('Esc'), '\x1b'),
            key(t('Tab'), '\t'),
            held(t('Ctrl'), _ctrl, () => setState(() => _ctrl = !_ctrl)),
            held(t('Alt'), _alt, () => setState(() => _alt = !_alt)),
            key('↑', '\x1b[A'),
            key('↓', '\x1b[B'),
            key('←', '\x1b[D'),
            key('→', '\x1b[C'),
            if (_editing) action('Enter', Icons.keyboard_return_rounded, _submitDraft)
            else key(t('Enter'), '\r'),
            key(t('Home'), '\x1b[H'),
            key(t('End'), '\x1b[F'),
            key('Ctrl+C', '\x03'),
            key('Ctrl+L', '\x0c'),
            if (widget.phone == null) ...[
              action('Copy', Icons.copy_rounded, _copy),
              action('Paste', Icons.content_paste_rounded, _paste),
            ],
            action(
              'Clear',
              Icons.cleaning_services_outlined,
              () => _terminal?.write('\x1b[2J\x1b[H\x1b[3J'),
            ),
            action(
              'ZoomOut',
              Icons.text_decrease_rounded,
              () => setState(() => _font = math.max(10, _font - 1)),
            ),
            action(
              'ZoomIn',
              Icons.text_increase_rounded,
              () => setState(() => _font = math.min(30, _font + 1)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final catalog = _catalog;
    final theme = Theme.of(context);
    final waiting = _opening || _refreshing;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (catalog != null || _legacy)
              Wrap(
                spacing: 8,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: waiting ? null : () => _open(),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(t('New')),
                  ),
                  if (catalog != null)
                    for (final kind in [
                      ShellKind.powerShell,
                      ShellKind.cmd,
                      ShellKind.git,
                    ])
                      if (catalog.supports(kind))
                        FilledButton.tonalIcon(
                          onPressed: waiting ? null : () => _open(kind: kind),
                          icon: Icon(
                            kind == ShellKind.git
                                ? Icons.account_tree_outlined
                                : Icons.terminal_rounded,
                          ),
                          label: Text(_name(kind)),
                        ),
                ],
              ),
            const SizedBox(height: 12),
            if (catalog != null)
              Text(
                t('Retained') + '   ' + _time(catalog.minutes * 60),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            if (_legacy) Text(t('Old')),
            if (_opening || (_refreshing && catalog == null))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text(t(_opening ? 'Wait' : 'Loading'))),
              ),
            if (catalog != null && catalog.rows.isEmpty && !_opening)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 72),
                child: Column(
                  children: [
                    Icon(
                      Icons.terminal_rounded,
                      size: 52,
                      color: theme.colorScheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text(t('Empty'), style: theme.textTheme.titleMedium),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            if (catalog != null)
              for (final row in catalog.rows)
                Card.filled(
                  margin: const EdgeInsets.only(bottom: 10),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: waiting || row.attached
                        ? null
                        : () => _open(id: row.id),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _name(row.kind) + '  #' + row.id.toString(),
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  t(row.attached ? 'Attached' : 'Idle') +
                                      '   ' +
                                      t('Elapsed') +
                                      ' ' +
                                      _time(row.age),
                                  style: theme.textTheme.bodySmall,
                                ),
                                if (!row.attached)
                                  Text(
                                    t('Left') +
                                        ' ' +
                                        _time(
                                          math.max(
                                            0,
                                            catalog.minutes * 60 - row.idle,
                                          ),
                                        ),
                                    style: theme.textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                          if (!row.attached)
                            IconButton(
                              tooltip: t('Open'),
                              onPressed: waiting
                                  ? null
                                  : () => _open(id: row.id),
                              icon: const Icon(Icons.play_arrow_rounded),
                            ),
                          IconButton(
                            tooltip: t('Terminate'),
                            onPressed: waiting
                                ? null
                                : () => _terminate(row.id),
                            icon: Icon(
                              Icons.stop_circle_outlined,
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = _binding;
    final waiting = _opening || _refreshing;
    return PopScope(
      canPop: session == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && mounted) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: t(session == null ? 'Back' : 'Detach'),
            icon: Icon(
              session == null ? Icons.close_rounded : Icons.view_list_rounded,
            ),
            onPressed: _back,
          ),
          titleSpacing: 0,
          title: Text(
            session == null
                ? t(widget.local ? 'Local' : 'List')
                : session.legacy
                ? t('Title')
                : _name(session.kind) + ' #' + session.id.toString(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (session == null)
              IconButton(
                tooltip: t('Refresh'),
                icon: const Icon(Icons.refresh_rounded),
                onPressed: waiting ? null : () => _reload(),
              )
            else if (!session.legacy) ...[
              IconButton(
                tooltip: t(widget.local ? 'AdminHost' : 'Admin'),
                icon: const Icon(Icons.admin_panel_settings_outlined),
                onPressed: waiting ? null : () => _admin(session),
              ),
              if (_catalog?.supports(ShellKind.git) == true)
                IconButton(
                  tooltip: t('Git'),
                  onPressed: waiting ? null : () => _open(kind: ShellKind.git),
                  icon: const Icon(Icons.account_tree_outlined),
                ),
              IconButton(
                tooltip: t('New'),
                onPressed: waiting ? null : () => _open(),
                icon: const Icon(Icons.add_rounded),
              ),
              IconButton(
                tooltip: t('Terminate'),
                onPressed: waiting ? null : () => _terminate(session.id),
                icon: const Icon(Icons.stop_circle_outlined),
              ),
            ],
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (waiting) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (session == null)
                Expanded(child: _list(context))
              else ...[
                Expanded(child: _terminalScreen()),
                if (_editing && widget.phone != null)
                  widget.phone!.editor(context, _draft, _draftFocus, _submitDraft),
                _keyboard(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
