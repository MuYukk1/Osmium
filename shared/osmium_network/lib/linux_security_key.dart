import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Handle = Pointer<Void>;
typedef _Buffer = Pointer<Uint8>;
typedef _BytesCall = Int Function(_Handle, _Buffer, Size);
typedef _BytesFunction = int Function(_Handle, _Buffer, int);
typedef _UserCall = Int Function(
  _Handle,
  _Buffer,
  Size,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
);
typedef _UserFunction = int Function(
  _Handle,
  _Buffer,
  int,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
);
typedef _Operation = Int Function(_Handle, _Handle, Pointer<Utf8>);
typedef _OperationFunction = int Function(_Handle, _Handle, Pointer<Utf8>);

class LinuxSecurityKey {
  LinuxSecurityKey._(this._arena);

  final Arena _arena;
  final _lib = DynamicLibrary.open('libfido2.so.1');
  static const _capacity = 16;
  static const _enabled = 2;
  static const _rp = 'web.osmium.org.cn';

  static Future<List<Map<String, String>>> confirm(
    Map<String, dynamic> options,
    bool create,
    String pin,
  ) {
    if (options['origin'] != 'https://$_rp' ||
        options['rp_id'] != _rp ||
        pin.contains('\x00') ||
        utf8.encode(pin).length > 63) {
      throw const FormatException();
    }
    return Isolate.run(
      () => using(
        (arena) => LinuxSecurityKey._(arena)._perform(options, create, pin),
      ),
    );
  }

  void _check(int code) {
    if (code != 0) throw StateError('FIDO2 error $code');
  }

  Pointer<Utf8> _text(String value) => value.toNativeUtf8(allocator: _arena);

  void _setBytes(String name, _Handle obj, Uint8List bytes) {
    final buffer = _arena<Uint8>(bytes.length);
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    _check(
      _lib.lookupFunction<_BytesCall, _BytesFunction>(name)(
        obj,
        buffer,
        bytes.length,
      ),
    );
  }

  void _option(String name, _Handle obj, int value) {
    _check(
      _lib.lookupFunction<
        Int Function(_Handle, Int),
        int Function(_Handle, int)
      >(name)(obj, value),
    );
  }

  Pointer<_Handle> _create(String kind) {
    final handle = _arena<_Handle>();
    handle.value = _lib.lookupFunction<_Handle Function(), _Handle Function()>(
      'fido_${kind}_new',
    )();
    if (handle.value == nullptr) throw StateError('FIDO2 unavailable');
    return handle;
  }

  void _release(String kind, Pointer<_Handle> obj) {
    _lib.lookupFunction<
      Void Function(Pointer<_Handle>),
      void Function(Pointer<_Handle>)
    >('fido_${kind}_free')(obj);
  }

  Uint8List _field(_Handle obj, String name, [int? index]) {
    final length = index == null
        ? _lib.lookupFunction<Size Function(_Handle), int Function(_Handle)>(
            '${name}_len',
          )(obj)
        : _lib.lookupFunction<
            Size Function(_Handle, Size),
            int Function(_Handle, int)
          >('${name}_len')(obj, index);
    if (length < 1 || length > 4101) throw const FormatException();
    final pointer = index == null
        ? _lib.lookupFunction<
            _Buffer Function(_Handle),
            _Buffer Function(_Handle)
          >('${name}_ptr')(obj)
        : _lib.lookupFunction<
            _Buffer Function(_Handle, Size),
            _Buffer Function(_Handle, int)
          >('${name}_ptr')(obj, index);
    if (pointer == nullptr) throw const FormatException();
    return Uint8List.fromList(pointer.asTypedList(length));
  }

  Uint8List _assertion(_Handle obj, int index) {
    if (_lib.providesSymbol('fido_assert_authdata_raw_ptr')) {
      return _field(obj, 'fido_assert_authdata_raw', index);
    }
    final encoded = _field(obj, 'fido_assert_authdata', index);
    final width = switch (encoded.first) {
      0x58 => 1,
      0x59 => 2,
      0x5a => 4,
      _ => throw const FormatException(),
    };
    if (encoded.length < 38 + width) throw const FormatException();
    var size = 0;
    for (var i = 1; i <= width; ++i) {
      size = (size << 8) | encoded[i];
    }
    if (size != encoded.length - width - 1) throw const FormatException();
    return Uint8List.sublistView(encoded, width + 1);
  }

  String _encode(Uint8List bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  _Handle _open() {
    final list = _arena<_Handle>();
    list.value = _lib
        .lookupFunction<_Handle Function(Size), _Handle Function(int)>(
          'fido_dev_info_new',
        )(_capacity);
    if (list.value == nullptr) throw StateError('FIDO2 unavailable');
    try {
      final count = _arena<Size>();
      _check(
        _lib.lookupFunction<
          Int Function(_Handle, Size, Pointer<Size>),
          int Function(_Handle, int, Pointer<Size>)
        >('fido_dev_info_manifest')(list.value, _capacity, count),
      );
      if (count.value != 1) throw StateError('Connect a single security key');
      final info = _lib
          .lookupFunction<
            _Handle Function(_Handle, Size),
            _Handle Function(_Handle, int)
          >('fido_dev_info_ptr')(list.value, 0);
      if (info == nullptr) throw StateError('FIDO2 unavailable');
      final device = _lib
          .lookupFunction<_Handle Function(_Handle), _Handle Function(_Handle)>(
            'fido_dev_new_with_info',
          )(info);
      if (device == nullptr) throw StateError('FIDO2 unavailable');
      return device;
    } finally {
      _lib.lookupFunction<
        Void Function(Pointer<_Handle>, Size),
        void Function(Pointer<_Handle>, int)
      >('fido_dev_info_free')(list, _capacity);
    }
  }

  List<Map<String, String>> _perform(
    Map<String, dynamic> options,
    bool create,
    String pin,
  ) {
    _lib.lookupFunction<Void Function(Int), void Function(int)>('fido_init')(0);
    final device = _arena<_Handle>();
    device.value = _open();
    try {
      _option('fido_dev_set_timeout', device.value, 75000);
      _check(
        _lib.lookupFunction<Int Function(_Handle), int Function(_Handle)>(
          'fido_dev_open_with_info',
        )(device.value),
      );
      try {
        final client = utf8.encode(
          jsonEncode({
            'type': create ? 'webauthn.create' : 'webauthn.get',
            'challenge': options['challenge'],
            'origin': 'https://$_rp',
            'crossOrigin': false,
          }),
        );
        final secret = pin.isEmpty ? nullptr.cast<Utf8>() : _text(pin);
        try {
          final choices = create
              ? [_enroll(device.value, options, client, secret)]
              : _assert(device.value, client, secret);
          for (final item in choices) {
            item['client_data'] = _encode(client);
          }
          return choices;
        } finally {
          if (secret != nullptr) {
            final count = secret.length;
            secret.cast<Uint8>().asTypedList(count).fillRange(0, count, 0);
          }
        }
      } finally {
        _lib.lookupFunction<Int Function(_Handle), int Function(_Handle)>(
          'fido_dev_close',
        )(device.value);
      }
    } finally {
      _release('dev', device);
    }
  }

  Map<String, String> _enroll(
    _Handle device,
    Map<String, dynamic> options,
    Uint8List client,
    Pointer<Utf8> pin,
  ) {
    final holder = _create('cred');
    try {
      final cred = holder.value;
      _option('fido_cred_set_type', cred, -7);
      _option('fido_cred_set_rk', cred, _enabled);
      if (pin == nullptr) _option('fido_cred_set_uv', cred, _enabled);
      _check(
        _lib.lookupFunction<
          Int Function(_Handle, Pointer<Utf8>, Pointer<Utf8>),
          int Function(_Handle, Pointer<Utf8>, Pointer<Utf8>)
        >('fido_cred_set_rp')(cred, _text(_rp), _text('Osmium')),
      );
      final user = base64Url.decode(
        base64Url.normalize(options['user_handle'] as String),
      );
      if (user.length != 32) throw const FormatException();
      final uid = _arena<Uint8>(user.length);
      uid.asTypedList(user.length).setAll(0, user);
      final label = _text(options['user_name'] as String);
      _check(
        _lib.lookupFunction<_UserCall, _UserFunction>('fido_cred_set_user')(
          cred,
          uid,
          user.length,
          label,
          label,
          nullptr,
        ),
      );
      for (final id in (options['exclude'] as List).cast<String>()) {
        _setBytes(
          'fido_cred_exclude',
          cred,
          base64Url.decode(base64Url.normalize(id)),
        );
      }
      _setBytes('fido_cred_set_clientdata', cred, client);
      _check(
        _lib.lookupFunction<_Operation, _OperationFunction>(
          'fido_dev_make_cred',
        )(device, cred, pin),
      );
      return {
        'credential_id': _encode(_field(cred, 'fido_cred_id')),
        'authenticator_data': _encode(_field(cred, 'fido_cred_authdata_raw')),
      };
    } finally {
      _release('cred', holder);
    }
  }

  List<Map<String, String>> _assert(
    _Handle device,
    Uint8List client,
    Pointer<Utf8> pin,
  ) {
    final holder = _create('assert');
    try {
      final assertion = holder.value;
      _option('fido_assert_set_up', assertion, _enabled);
      if (pin == nullptr) _option('fido_assert_set_uv', assertion, _enabled);
      _check(
        _lib.lookupFunction<
          Int Function(_Handle, Pointer<Utf8>),
          int Function(_Handle, Pointer<Utf8>)
        >('fido_assert_set_rp')(assertion, _text(_rp)),
      );
      _setBytes('fido_assert_set_clientdata', assertion, client);
      _check(
        _lib.lookupFunction<_Operation, _OperationFunction>(
          'fido_dev_get_assert',
        )(device, assertion, pin),
      );
      final count = _lib
          .lookupFunction<Size Function(_Handle), int Function(_Handle)>(
            'fido_assert_count',
          )(assertion);
      if (count < 1 || count > 64) throw const FormatException();
      return [
        for (var i = 0; i < count; ++i)
          {
            'credential_id': _encode(_field(assertion, 'fido_assert_id', i)),
            'user_handle': _encode(_field(assertion, 'fido_assert_user_id', i)),
            'authenticator_data': _encode(_assertion(assertion, i)),
            'signature': _encode(_field(assertion, 'fido_assert_sig', i)),
            'label': _label(assertion, i),
          },
      ];
    } finally {
      _release('assert', holder);
    }
  }

  String _label(_Handle assertion, int index) {
    final label = _lib
        .lookupFunction<
          Pointer<Utf8> Function(_Handle, Size),
          Pointer<Utf8> Function(_Handle, int)
        >('fido_assert_user_name')(assertion, index);
    if (label == nullptr) return '#${index + 1}';
    return label.toDartString().replaceAll(
      RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'),
      '',
    );
  }
}
