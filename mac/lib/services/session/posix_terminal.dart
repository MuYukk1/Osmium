import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../engine/native_bindings.dart';

class PosixTerminal {
  PosixTerminal._(this._handle, this._api);

  Pointer<Void> _handle;
  final _PosixTerminalApi _api;

  static Future<bool> confirmLocally(Future<bool> Function() action) async {
    try {
      _PosixTerminalApi.instance.consent(1);
      try {
        return await action();
      } finally {
        _PosixTerminalApi.instance.consent(0);
      }
    } on ArgumentError {
      return false;
    }
  }

  static PosixTerminal? openAdministrator() {
    try {
      final api = _PosixTerminalApi.instance;
      final handle = api.openAdministrator();
      return handle == nullptr ? null : PosixTerminal._(handle, api);
    } on ArgumentError {
      return null;
    }
  }

  static bool get hasGit {
    try {
      return _PosixTerminalApi.instance.gitAvailable() != 0;
    } on ArgumentError {
      return false;
    }
  }

  static PosixTerminal? open({bool git = false}) {
    try {
      final api = _PosixTerminalApi.instance;
      final handle = git ? api.openGit() : api.open();
      return handle == nullptr ? null : PosixTerminal._(handle, api);
    } on ArgumentError {
      return null;
    }
  }

  Uint8List? read(int capacity) {
    if (_handle == nullptr) return null;
    final buffer = malloc<Uint8>(capacity);
    try {
      final count = _api.read(_handle, buffer, capacity);
      if (count < 0) return null;
      return Uint8List.fromList(buffer.asTypedList(count));
    } finally {
      malloc.free(buffer);
    }
  }

  Future<bool> write(Uint8List bytes) async {
    final buffer = malloc<Uint8>(bytes.length);
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    final wait = Stopwatch()..start();
    try {
      for (var offset = 0; offset < bytes.length;) {
        if (_handle == nullptr || wait.elapsed >= const Duration(seconds: 8)) {
          return false;
        }
        final count = _api.write(
          _handle,
          buffer + offset,
          bytes.length - offset,
        );
        if (count < 0) return false;
        if (count == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
        }
        offset += count;
      }
      return true;
    } finally {
      malloc.free(buffer);
    }
  }

  void resize(int columns, int rows) {
    if (_handle != nullptr) _api.resize(_handle, columns, rows);
  }

  void close() {
    final handle = _handle;
    _handle = nullptr;
    if (handle != nullptr) _api.close(handle);
  }
}

class _PosixTerminalApi {
  _PosixTerminalApi(this._lib);
  static final instance = _PosixTerminalApi(
    DynamicLibrary.open(NativeBindings.engineLibraryPath),
  );

  final DynamicLibrary _lib;
  late final open = _lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'OsmiumPosix_OpenTerminal',
      );
  late final openAdministrator = _lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'OsmiumPosix_OpenAdminTerminal',
      );
  late final openGit = _lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'OsmiumPosix_OpenGitTerminal',
      );
  late final consent = _lib
      .lookupFunction<Void Function(Int32), void Function(int)>(
        'OsmiumPosix_LocalConsent',
      );
  late final gitAvailable = _lib
      .lookupFunction<Int32 Function(), int Function()>(
        'OsmiumPosix_GitAvailable',
      );
  late final read = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('OsmiumPosix_ReadTerminal');
  late final write = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('OsmiumPosix_WriteTerminal');
  late final resize = _lib
      .lookupFunction<
        Void Function(Pointer<Void>, Int32, Int32),
        void Function(Pointer<Void>, int, int)
      >('OsmiumPosix_ResizeTerminal');
  late final close = _lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('OsmiumPosix_CloseTerminal');
}
