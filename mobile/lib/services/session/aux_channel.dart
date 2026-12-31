import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:osmium_network/session_sign_out.dart';

import 'package:osmium_clipboard/clipboard_control.dart';
import 'package:osmium_clipboard/clipboard_source.dart';
import 'package:path_provider/path_provider.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

enum AuxTransferType {
  fileBatch(3),
  desktopWallpaper(4),
  portMapping(6),
  clipboardRaw(10);

  const AuxTransferType(this.wireValue);
  final int wireValue;

  static AuxTransferType? fromWire(int v) => switch (v) {
    3 => AuxTransferType.fileBatch,
    4 => AuxTransferType.desktopWallpaper,
    6 => AuxTransferType.portMapping,
    10 => AuxTransferType.clipboardRaw,
    _ => null,
  };

  bool get isClipboardContent => this == clipboardRaw;

}

enum ClipboardTransferPhase {
  idle,
  syncing,
  succeeded,
  failed,
  tooLarge,
  disabled,
  hostDenied,
}

class AuxTransferProgressEvent {
  const AuxTransferProgressEvent({
    required this.isOutgoing,
    required this.type,
    required this.summaryName,
    required this.transferredBytes,
    required this.totalBytes,
    required this.completed,
    this.failed = false,
    this.message = '',
  });

  final bool isOutgoing;
  final AuxTransferType type;
  final String summaryName;
  final int transferredBytes;
  final int totalBytes;
  final bool completed;
  final bool failed;
  final String message;

  double get progress =>
      totalBytes <= 0 ? 0.0 : (transferredBytes / totalBytes).clamp(0.0, 1.0);
}

class _OutgoingTransfer {
  _OutgoingTransfer({
    required this.id,
    required this.type,
    required this.totalBytes,
    required this.itemCount,
    required this.summaryName,
    required this.totalChunks,
    this.payload,
    this.headerPrefix,
    this.fileSource,
    this.directUpload = false,
    this.completion,
    this.allowed,
  }) : createdMs = DateTime.now().millisecondsSinceEpoch,
       lastActivityMs = DateTime.now().millisecondsSinceEpoch;

  final int id;
  final AuxTransferType type;
  final int totalBytes;
  final int itemCount;
  final String summaryName;
  final int totalChunks;
  final bool directUpload;
  final Completer<ClipboardReceipt>? completion;
  final bool Function()? allowed;

  final Uint8List? payload;
  final Uint8List? headerPrefix;
  RandomAccessFile? fileSource;

  bool startAccepted = false;
  int baseSeq = 0;
  int nextSendSeq = 0;
  int createdMs;
  int lastStartSendMs = 0;
  int lastActivityMs;
  final Map<int, int> inFlightLastSentMs = {};
  final Map<int, Uint8List> chunkCache = {};
  final Set<int> acked = {};

  Uint8List readChunk(int seq, int chunkSize) {
    final cached = chunkCache[seq];
    if (cached != null) return cached;

    final start = seq * chunkSize;
    final end = (start + chunkSize).clamp(0, totalBytes);
    final len = end - start;
    if (len <= 0) return Uint8List(0);

    final mem = payload;
    if (mem != null) {
      return Uint8List.sublistView(mem, start, end);
    }

    final prefix = headerPrefix!;
    final out = Uint8List(len);
    var outPos = 0;
    var srcPos = start;

    if (srcPos < prefix.length) {
      final take = (prefix.length - srcPos).clamp(0, len);
      out.setRange(0, take, prefix, srcPos);
      outPos += take;
      srcPos += take;
    }

    if (outPos < len) {
      final raf = fileSource;
      if (raf == null) {
        throw const FileSystemException('Source file closed');
      }
      final fileOffset = srcPos - prefix.length;
      raf.setPositionSync(fileOffset);
      final need = len - outPos;
      final readCount = raf.readIntoSync(out, outPos, outPos + need);
      if (readCount != need) {
        throw const FileSystemException('Unexpected end of file');
      }
    }

    chunkCache[seq] = out;
    return out;
  }

  void close({ClipboardReceipt receipt = ClipboardReceipt.failed}) {
    completion?.complete(receipt);
    chunkCache.clear();
    final raf = fileSource;
    fileSource = null;
    if (raf != null) {
      try {
        raf.closeSync();
      } catch (_) {}
    }
  }
}

class _IncomingTransfer {
  _IncomingTransfer({
    required this.id,
    required this.type,
    required this.totalBytes,
    required this.totalChunks,
    required this.itemCount,
    required this.summaryName,
    this.clipboardRevision,
  }) : lastActivityMs = DateTime.now().millisecondsSinceEpoch;

  final int id;
  final AuxTransferType type;
  final int totalBytes;
  final int totalChunks;
  final int itemCount;
  final String summaryName;
  final Future<int?>? clipboardRevision;

  bool get needsReceipt => type.isClipboardContent || type == AuxTransferType.fileBatch;

  int baseSeq = 0;
  int receivedBytes = 0;
  int lastActivityMs;
  int lastAckSentMs = 0;
  bool ackDirty = false;
  int chunksSinceAck = 0;
  final Map<int, Uint8List> outOfOrder = {};
  final BytesBuilder assembled = BytesBuilder(copy: false);
}

class AuxTransferChannel {
  AuxTransferChannel({
    required bool Function(Uint8List data) sendRaw,
    bool reliableUnderlyingTransport = false,
    this.receiveDirectoryProvider,
    Uint8List? clipboardSource,
    this._clipboardSourceConnected,
    this._clearSessionClipboard,
    this._cancelPendingClipboardWrite,
  }) : _reliableUnderlyingTransport = reliableUnderlyingTransport,
       _startRetransmitMs = reliableUnderlyingTransport ? 500 : 200,
       _chunkRetransmitMs = reliableUnderlyingTransport ? 500 : 140,
       _maxBurst = reliableUnderlyingTransport ? 24 : 16,
       _localClipboardSource = clipboardSource {
    _sendRaw = sendRaw;
    _pumpTimer = Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => _pump(),
    );
  }

  static const int _kindFeatureConfig = 1;
  static const int _kindFeatureConfigAck = 2;
  static const int _kindTransferStart = 10;
  static const int _kindTransferStartAck = 11;
  static const int _kindTransferChunk = 12;
  static const int _kindTransferAck = 13;
  static const int _kindTransferCancel = 14;

  static const int _directionBidirectional = 0;
  static const int _rejectDisabled = 1;
  static const int _rejectTooLarge = 2;
  static const int _rejectDirectionNotAllowed = 3;
  static const int _rejectIoError = 4;

  static const int _chunkSize = 1160;
  static const int _windowSize = 64;
  static const int _maxPortPacketBytes = 16 * 1024 + 5;
  static const int _maxSummaryUtf8Bytes = 200;
  static const int _manifestAllowanceBytes = 4 * 1024 * 1024;
  static const int _configRetransmitMs = 250;

  static const int _mib = 1024 * 1024;
  static const int maxClipboardContentBytes = ClipboardExchange.maxBytes;
  static const int _standardSackCapability = 8;
  static const int _clipboardRawCapability = 0x08;
  static final List<int> _crc32Table = _buildCrc32Table();

  late final bool Function(Uint8List data) _sendRaw;
  final bool _reliableUnderlyingTransport;
  final int _startRetransmitMs;
  final int _chunkRetransmitMs;
  final int _maxBurst;
  final Future<Directory> Function()? receiveDirectoryProvider;
  Timer? _pumpTimer;
  int _nextId = 1;
  int _configSeq = 0;
  bool? acknowledgedSignOut;
  void Function()? onSignOutAcknowledged;
  Uint8List? _featureConfigPacket;
  bool _featureConfigAcked = false;
  bool? _hostAllowsFiles;
  bool _fileTransferEnabled = false;
  bool get canSendFile => !_disposed && _fileTransferEnabled && _hostAllowsFiles != false;
  int _lastConfigSendMs = 0;
  int _maxFileMb = 512;
  int _maxClipboardMb = 16;
  int _clipboardInlineMb = 5;
  Uint8List? _localClipboardSource;
  final Future<void> Function(Uint8List)? _clipboardSourceConnected;
  final Future<void> Function(Uint8List)? _clearSessionClipboard;
  final Future<void> Function()? _cancelPendingClipboardWrite;
  ClipboardPeer? _peerClipboard;
  ClipboardSourceLease? _clipboardSourceLease;
  int _lastRemoteConfigSeq = -1;
  bool _sharedClipboard = false;
  bool _remoteSharedClipboard = true;
  late final _clipboard = ClipboardExchange(
    enabled: () =>
        !_disposed && clipboardSharingActive && peerSupportsRawClipboard,
    body: _sendClipboardPacket,
    status: _clipboardStatus,
  );
  ClipboardReceiver get _receiver => _clipboard.received;

  void _clipboardStatus(bool outgoing, String phase) {
    final state = switch (phase) {
      'transferring' => ClipboardTransferPhase.syncing,
      'synced' => ClipboardTransferPhase.succeeded,
      'tooLarge' => ClipboardTransferPhase.tooLarge,
      'disabled' => ClipboardTransferPhase.disabled,
      _ => ClipboardTransferPhase.failed,
    };
    onClipboardStateChanged?.call(outgoing, state);
  }
  bool get peerSupportsRawClipboard =>
      _localClipboardSource != null && _peerClipboard != null;
  bool get hostClipboardDenied => ((_peerClipboard?.features ?? 0) & hostClipboardDeniedFlag) != 0;
  bool get clipboardSharingActive => _sharedClipboard && _remoteSharedClipboard && !hostClipboardDenied;
  int get clipboardLimitBytes =>
      min(_clipboardInlineMb, _peerClipboard?.limitMiB ?? 5) * _mib;
  bool _disposed = false;

  final Map<int, _OutgoingTransfer> _outgoing = {};
  final Map<int, _IncomingTransfer> _incoming = {};
  final Map<int, (int totalChunks, int completedAtMs, bool superseded, int rejection)> _recentlyCompleted = {};

  Future<int?> Function()? clipboardRevision;
  ClipboardWrite? writeClipboardContent;
  void Function(bool outgoing, ClipboardTransferPhase phase)?
  onClipboardStateChanged;
  final _filesReceivedCtrl = StreamController<List<String>>.broadcast();
  final _desktopWallpaperCtrl = StreamController<Uint8List>.broadcast();
  final _portPacketCtrl = StreamController<Uint8List>.broadcast();
  final _progressCtrl = StreamController<AuxTransferProgressEvent>.broadcast();

  Stream<List<String>> get filesReceivedStream => _filesReceivedCtrl.stream;
  Stream<Uint8List> get desktopWallpaperStream => _desktopWallpaperCtrl.stream;

  /// Port mapping control and data packets relayed by the host.
  Stream<Uint8List> get portPacketStream => _portPacketCtrl.stream;
  Stream<AuxTransferProgressEvent> get progressStream => _progressCtrl.stream;

  /// Sends one port mapping packet; the host accepts at most 16 KiB plus the
  /// five byte header and rejects anything smaller.
  Future<bool> sendTerminalPacket(Uint8List packet) async {
    if (_disposed || packet.length < 5 || packet.length > _maxPortPacketBytes) return false;
    final completion = Completer<ClipboardReceipt>();
    _startOutgoingTransfer(
      type: AuxTransferType.portMapping,
      totalBytes: packet.length,
      itemCount: 1,
      summary: 'port',
      payload: packet,
      completion: completion,
    );
    return await completion.future == ClipboardReceipt.synced;
  }

  bool sendPortPacket(Uint8List packet) {
    if (_disposed || packet.length < 5 || packet.length > _maxPortPacketBytes) {
      return false;
    }
    _startOutgoingMemory(AuxTransferType.portMapping, packet, 1, 'port');
    return true;
  }

  void sendFeatureConfig({
    required bool sharedClipboard,
    required bool fileTransfer,
    bool requestDesktopWallpaper = false,
    bool signOutAfterSession = false,
    int maxFileMb = 512,
    int maxClipMb = 16,
    int clipboardInlineMb = 5,
  }) {
    if (_disposed) return;
    _configSeq++;
    _fileTransferEnabled = fileTransfer;
    _maxFileMb = maxFileMb.clamp(1, 8192);
    _maxClipboardMb = maxClipMb.clamp(1, 64);
    _clipboardInlineMb = clipboardInlineMb.clamp(1, 64);
    final wasShared = _sharedClipboard;
    _sharedClipboard = sharedClipboard;
    if (wasShared && !sharedClipboard) {
      _disableClipboardSharing();
    }
    final packet = SessionSignOut.append(_clipboardConfigPacket(12), 12, signOutAfterSession);
    if (requestDesktopWallpaper) packet[12] |= desktopWallpaperCapability;
    final bd = ByteData.sublistView(packet);
    bd.setUint8(0, _kindFeatureConfig);
    bd.setUint32(1, _configSeq, Endian.little);
    bd.setUint8(5, sharedClipboard ? 1 : 0);
    bd.setUint8(6, fileTransfer ? 1 : 0);
    // 0 = Bidirectional (matches Windows FileTransferDirection.Bidirectional
    // and macOS/Linux FileTransferDirection.bidirectional).
    bd.setUint8(7, _directionBidirectional);
    bd.setUint16(8, _maxFileMb, Endian.little);
    bd.setUint16(10, _maxClipboardMb, Endian.little);
    _featureConfigPacket = packet;
    _featureConfigAcked = false;
    _lastConfigSendMs = DateTime.now().millisecondsSinceEpoch;
    _sendRaw(_featureConfigPacket!);
  }

  Uint8List _clipboardConfigPacket(int offset) => clipboardFeaturePacket(
    offset, _standardSackCapability, _clipboardInlineMb, _clipboardRawCapability, _localClipboardSource,
  );

  Future<bool> sendClipboardSnapshot(
    Map<Object?, Object?> snapshot,
    bool Function() current, {
    required int copiedAt,
    required int revision,
    required Future<bool> Function() ownsClipboard,
  }) {
    final source = _localClipboardSource;
    if (source == null) return Future.value(false);
    return _clipboard.copyRaw(
      snapshot,
      stamp: ClipboardStamp(copiedAt, source, revision),
      inlineLimit: clipboardLimitBytes,
      current: current,
      ownsClipboard: ownsClipboard,
    );
  }

  Future<ClipboardReceipt> _sendClipboardPacket(
    Uint8List bytes,
    bool Function() allowed,
  ) {
    if (_disposed) return Future.value(ClipboardReceipt.failed);
    final completion = Completer<ClipboardReceipt>();
    _startOutgoingTransfer(
      type: AuxTransferType.clipboardRaw,
      totalBytes: bytes.length,
      itemCount: 1,
      summary: '',
      payload: bytes,
      completion: completion,
      allowed: allowed,
    );
    return completion.future;
  }

  void replaceLocalClipboardSelection() {
    _clipboard.clear();
    onClipboardStateChanged?.call(true, ClipboardTransferPhase.idle);
  }

  void _disableClipboardSharing() {
    final hadIncoming = _incoming.values.any(
      (transfer) => transfer.type.isClipboardContent,
    );
    final outgoingBodies = _outgoing.values
        .where((transfer) => transfer.type.isClipboardContent)
        .toList();
    for (final transfer in outgoingBodies) {
      _outgoing.remove(transfer.id);
      transfer.close();
      _sendTransferCancel(transfer.id, _rejectDisabled);
    }
    replaceLocalClipboardSelection();
    final incomingBodies = _incoming.values
        .where((transfer) => transfer.type.isClipboardContent)
        .toList();
    for (final transfer in incomingBodies) {
      _incoming.remove(transfer.id);
      _rememberRejection(transfer.id, _rejectDisabled);
      _sendTransferCancel(transfer.id, _rejectDisabled);
    }
    onClipboardStateChanged?.call(true, ClipboardTransferPhase.disabled);
    if (hadIncoming) {
      onClipboardStateChanged?.call(false, ClipboardTransferPhase.disabled);
    }
  }

  Future<int?> _getClipboardRevision() => ClipboardReceiver.ordered(() async {
    try {
      return await clipboardRevision?.call();
    } on Exception {
      return null;
    }
  });

  Future<bool> sendFile(File file, {String? fileName}) async {
    if (_disposed || !_fileTransferEnabled) return false;
    final safeName = _safeFileName(
      (fileName != null && fileName.trim().isNotEmpty) ? fileName : file.path,
    );

    if (_hostAllowsFiles == false) {
      _emitFileFailure(
        safeName,
        0,
        OsmiumI18n.current.hostDisabledFileTransfer,
      );
      return false;
    }

    int fileSize;
    RandomAccessFile? raf;
    try {
      if (!await file.exists()) {
        _emitFileFailure(
          safeName,
          0,
          OsmiumI18n.current.couldnTReadSelectedFile,
        );
        return false;
      }
      fileSize = await file.length();
      final prefix = _buildSingleFileHeader(safeName, fileSize);
      final totalBytes = prefix.length + fileSize;
      final maxBytes = _maxFileMb * 1024 * 1024 + _manifestAllowanceBytes;
      if (totalBytes > maxBytes) {
        _emitFileFailure(
          safeName,
          totalBytes,
          OsmiumI18n.current.fileTooLarge(_maxFileMb),
        );
        return false;
      }
      if (fileSize > 0) {
        raf = await file.open(mode: FileMode.read);
      }
      // Opening a file can finish after the user switches to view only.
      if (!canSendFile) {
        try {
          raf?.closeSync();
        } catch (_) {}
        return false;
      }
      _startOutgoingTransfer(
        type: AuxTransferType.fileBatch,
        totalBytes: totalBytes,
        itemCount: 1,
        summary: safeName,
        headerPrefix: prefix,
        fileSource: raf,
        directUpload: true,
      );
      return true;
    } catch (_) {
      try {
        raf?.closeSync();
      } catch (_) {}
      _emitFileFailure(
        safeName,
        0,
        OsmiumI18n.current.couldnTReadSelectedFile,
      );
      return false;
    }
  }

  bool sendFileBytes(Uint8List raw, String fileName) {
    if (_disposed || !_fileTransferEnabled) return false;
    final safeName = _safeFileName(fileName);
    if (_hostAllowsFiles == false) {
      _emitFileFailure(
        safeName,
        raw.length,
        OsmiumI18n.current.hostDisabledFileTransfer,
      );
      return false;
    }
    final prefix = _buildSingleFileHeader(safeName, raw.length);
    final totalBytes = prefix.length + raw.length;
    final maxBytes = _maxFileMb * 1024 * 1024 + _manifestAllowanceBytes;
    if (totalBytes > maxBytes) {
      _emitFileFailure(
        safeName,
        totalBytes,
        OsmiumI18n.current.fileTooLarge(_maxFileMb),
      );
      return false;
    }
    final combined = Uint8List(totalBytes)
      ..setAll(0, prefix)
      ..setAll(prefix.length, raw);
    _startOutgoingTransfer(
      type: AuxTransferType.fileBatch,
      totalBytes: totalBytes,
      itemCount: 1,
      summary: safeName,
      payload: combined,
      directUpload: true,
    );
    return true;
  }

  /// Packs Osmium FileBatch header + JSON manifest compatible with Windows
  /// (`FileBatchManifest`) and macOS/Linux (`AuxTransferChannel`):
  /// `[4B LE manifestLen][{"roots":[name],"items":[{"rel":name,"size":n,"dir":false}]}]`
  static Uint8List _buildSingleFileHeader(String safeName, int fileSize) {
    final manifestJson = jsonEncode({
      'roots': [safeName],
      'items': [
        {'rel': safeName, 'size': fileSize, 'dir': false},
      ],
    });
    final manifestBytes = utf8.encode(manifestJson);
    final prefix = Uint8List(4 + manifestBytes.length);
    ByteData.sublistView(
      prefix,
    ).setUint32(0, manifestBytes.length, Endian.little);
    prefix.setAll(4, manifestBytes);
    return prefix;
  }

  void _emitFileFailure(String summaryName, int totalBytes, String message) {
    if (_disposed) return;
    _progressCtrl.add(
      AuxTransferProgressEvent(
        isOutgoing: true,
        type: AuxTransferType.fileBatch,
        summaryName: summaryName,
        transferredBytes: 0,
        totalBytes: totalBytes,
        completed: false,
        failed: true,
        message: message,
      ),
    );
  }

  void _startOutgoingMemory(
    AuxTransferType type,
    Uint8List payload,
    int itemCount,
    String summary,
  ) {
    _startOutgoingTransfer(
      type: type,
      totalBytes: payload.length,
      itemCount: itemCount,
      summary: summary,
      payload: payload,
    );
  }

  void _startOutgoingTransfer({
    required AuxTransferType type,
    required int totalBytes,
    required int itemCount,
    required String summary,
    Uint8List? payload,
    Uint8List? headerPrefix,
    RandomAccessFile? fileSource,
    bool directUpload = false,
    Completer<ClipboardReceipt>? completion,
    bool Function()? allowed,
  }) {
    final id = _nextId;
    _nextId += 2; // Odd IDs for client/controller
    final totalChunks = _chunkCount(totalBytes);
    final safeSummary = _truncateUtf8(summary, _maxSummaryUtf8Bytes);
    final tr = _OutgoingTransfer(
      id: id,
      type: type,
      totalBytes: totalBytes,
      itemCount: itemCount,
      summaryName: safeSummary,
      totalChunks: totalChunks,
      payload: payload,
      headerPrefix: headerPrefix,
      fileSource: fileSource,
      directUpload: directUpload,
      completion: completion,
      allowed: allowed,
    );
    _outgoing[id] = tr;

    // Ensure the host receives FeatureConfig before validating TransferStart
    // if the initial config packet has not been acknowledged yet.
    if (!_featureConfigAcked && _featureConfigPacket != null) {
      _lastConfigSendMs = DateTime.now().millisecondsSinceEpoch;
      _sendRaw(_featureConfigPacket!);
    }

    _sendTransferStart(tr);
    tr.lastStartSendMs = DateTime.now().millisecondsSinceEpoch;

    if (type == AuxTransferType.fileBatch) {
      _progressCtrl.add(
        AuxTransferProgressEvent(
          isOutgoing: true,
          type: type,
          summaryName: safeSummary,
          transferredBytes: 0,
          totalBytes: totalBytes,
          completed: false,
        ),
      );
    }
  }

  void handleIncomingPacket(Uint8List data) {
    if (_disposed || data.isEmpty) return;
    final kind = data[0];
    switch (kind) {
      case _kindFeatureConfig:
        if (data.length >= 12) {
          final config = ByteData.sublistView(data);
          final seq = config.getUint32(1, Endian.little);
          if (seq > _lastRemoteConfigSeq) {
            _lastRemoteConfigSeq = seq;
            final wasShared = clipboardSharingActive;
            _remoteSharedClipboard = data[5] != 0;
            if (wasShared && !clipboardSharingActive) {
              _disableClipboardSharing();
            }
            _updatePeerClipboardCapabilities(data, 12);
          }
          final response = _clipboardConfigPacket(6);
          ByteData.sublistView(response)
            ..setUint8(0, _kindFeatureConfigAck)
            ..setUint32(1, seq, Endian.little)
            ..setUint8(5, 1);
          _sendRaw(response);
        }
        break;
      case _kindFeatureConfigAck:
        if (data.length >= 6) {
          final seq = ByteData.sublistView(data).getUint32(1, Endian.little);
          if (seq == _configSeq) {
            _featureConfigAcked = true;
            final signOut = SessionSignOut.read(data, 6);
            if (acknowledgedSignOut != signOut) {
              acknowledgedSignOut = signOut;
              onSignOutAcknowledged?.call();
            }
            _hostAllowsFiles = data[5] != 0;
            if (_lastRemoteConfigSeq == -1) {
              _updatePeerClipboardCapabilities(data, 6);
            }
          }
        }
        break;
      case _kindTransferStart:
        _handleTransferStart(data);
        break;
      case _kindTransferStartAck:
        _handleTransferStartAck(data);
        break;
      case _kindTransferChunk:
        _handleTransferChunk(data);
        break;
      case _kindTransferAck:
        _handleTransferAck(data);
        break;
      case _kindTransferCancel:
        if (data.length >= 6) {
          final id = ByteData.sublistView(data).getUint32(1, Endian.little);
          final out = _outgoing.remove(id);
          if (out != null) {
            out.close();
            if (out.type == AuxTransferType.fileBatch) {
              _emitFileFailure(
                out.summaryName,
                out.totalBytes,
                OsmiumI18n.current.receiverFailedToSaveFile,
              );
            }
          }
          final inc = _incoming.remove(id);
          if (inc != null && inc.needsReceipt) {
            final reason = data[5];
            _rememberRejection(id, reason == 0 ? _rejectIoError : reason);
            if (inc.type.isClipboardContent) {
              _receiver.endTransfer(id, reason == _rejectDisabled ? 'disabled' : 'failed');
            }
          }
        }
        break;
    }
  }

  void _updatePeerClipboardCapabilities(Uint8List data, int offset) {
    final previous = _peerClipboard;
    final peer = readClipboardPeer(data, offset, previous?.source);
    if (peer == null) return;
    final wasShared = clipboardSharingActive;
    _peerClipboard = peer;
    if (wasShared && !clipboardSharingActive) _disableClipboardSharing();
    if (previous == null) _connectClipboardSource();
  }

  void attachClipboardSource(Uint8List source) {
    if (_disposed || _localClipboardSource != null) return;
    _localClipboardSource = source;
    _connectClipboardSource();
  }

  void _connectClipboardSource() {
    final peer = _peerClipboard;
    if (peer == null || _localClipboardSource == null || _clipboardSourceLease != null) return;
    final lease = ClipboardSourceLease(peer.source);
    _clipboardSourceLease = lease;
    final connected = _clipboardSourceConnected;
    if (lease.isFirst && connected != null) unawaited(connected(peer.source));
  }

  void _handleTransferStart(Uint8List data) {
    if (data.length < 24) return;
    final bd = ByteData.sublistView(data);
    final id = bd.getUint32(1, Endian.little);
    final type = AuxTransferType.fromWire(data[5]);
    final totalBytes = bd.getInt64(6, Endian.little);
    final wireChunkCount = bd.getUint32(14, Endian.little);
    final itemCount = bd.getInt32(18, Endian.little);
    final summaryLen = bd.getUint16(22, Endian.little);
    if (type == null || 24 + summaryLen > data.length) {
      _sendStartAck(id, false, _rejectIoError);
      return;
    }
    final completed = _recentlyCompleted[id];
    if (completed != null) {
      _sendStartAck(id, completed.$4 == 0, completed.$4);
      if (completed.$4 == 0) {
        _sendTransferAck(id, completed.$1, 0, 0, complete: true, superseded: completed.$3);
      }
      return;
    }
    if (_incoming.containsKey(id)) {
      _sendStartAck(id, true, 0);
      return;
    }
    if (totalBytes < 0 || itemCount < 0) {
      _sendStartAck(id, false, _rejectIoError);
      return;
    }
    final summaryEnd = 24 + summaryLen;
    if (type == AuxTransferType.fileBatch && data.length >= summaryEnd + 4) {
      final fileRequest = bd.getUint32(summaryEnd, Endian.little);
      final fileClipboard =
          data.length > summaryEnd + 4 && (data[summaryEnd + 4] & 2) != 0;
      if (fileRequest != 0 || fileClipboard) {
        _sendStartAck(id, false, _rejectDisabled);
        return;
      }
    }
    if (type.isClipboardContent) {
      if (!clipboardSharingActive ||
          !peerSupportsRawClipboard ||
          writeClipboardContent == null ||
          data.length != summaryEnd) {
        _sendStartAck(id, false, _rejectDisabled);
        return;
      }
      final limit = ClipboardExchange.rawPacketLimit(clipboardLimitBytes);
      if (totalBytes <= 0 || totalBytes > limit) {
        _sendStartAck(id, false, _rejectTooLarge);
        return;
      }
    }
    final totalChunks = _chunkCount(totalBytes);
    if (wireChunkCount != (totalChunks & 0xFFFFFFFF)) {
      _sendStartAck(id, false, _rejectIoError);
      return;
    }
    if (type == AuxTransferType.desktopWallpaper &&
        (totalBytes <= 0 || totalBytes > 4 * 1024 * 1024)) {
      _sendStartAck(id, false, _rejectTooLarge);
      return;
    }
    if (type == AuxTransferType.portMapping &&
        (totalBytes < 5 || totalBytes > _maxPortPacketBytes)) {
      _sendStartAck(id, false, _rejectTooLarge);
      return;
    }
    final summary = summaryLen > 0
        ? utf8.decode(data.sublist(24, 24 + summaryLen), allowMalformed: true)
        : '';
    if (type.isClipboardContent) {
      final previous = _receiver.latestTransfer;
      if (!_receiver.beginTransfer(id)) {
        _sendStartAck(id, false, _rejectDisabled);
        return;
      }
      if (previous != null && _incoming.remove(previous) != null) {
        unawaited(_cancelPendingClipboardWrite?.call());
        _rememberRejection(previous, _rejectIoError);
        _sendTransferCancel(previous, _rejectIoError);
      }
    }
    final inc = _IncomingTransfer(
      id: id,
      type: type,
      totalBytes: totalBytes,
      totalChunks: totalChunks,
      itemCount: itemCount,
      summaryName: summary,
      clipboardRevision: type.isClipboardContent
          ? _getClipboardRevision()
          : null,
    );
    _incoming[id] = inc;
    _sendStartAck(id, true, 0);
    if (totalChunks == 0) {
      _completeIncoming(inc);
    }
  }

  void _handleTransferStartAck(Uint8List data) {
    if (data.length < 7) return;
    final bd = ByteData.sublistView(data);
    final id = bd.getUint32(1, Endian.little);
    final accepted = data[5] != 0;
    final reason = data[6];
    final tr = _outgoing[id];
    if (tr == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    tr.lastActivityMs = now;
    if (!accepted) {
      _outgoing.remove(id);
      tr.close();
      if (tr.type == AuxTransferType.fileBatch) {
        final message = switch (reason) {
          _rejectDisabled => OsmiumI18n.current.hostDisabledFileTransfer,
          _rejectTooLarge => OsmiumI18n.current.fileTooLarge(_maxFileMb),
          _rejectDirectionNotAllowed =>
            OsmiumI18n.current.theHostRefusedTheTransfer,
          _ => OsmiumI18n.current.theHostRefusedTheTransfer,
        };
        _emitFileFailure(tr.summaryName, tr.totalBytes, message);
      }
      return;
    }
    final wasAccepted = tr.startAccepted;
    tr.startAccepted = true;
    if (!wasAccepted && tr.allowed?.call() != false) {
      _pumpOutgoingTransfer(tr, now);
    }
  }

  void _handleTransferChunk(Uint8List data) {
    if (data.length < 14) return;
    final bd = ByteData.sublistView(data);
    final id = bd.getUint32(1, Endian.little);
    final chunkIndex = bd.getUint32(5, Endian.little);
    final expectedCrc = bd.getUint32(9, Endian.little);
    final payload = Uint8List.sublistView(data, 13);
    if (_crc32(payload) != expectedCrc) return;

    final completed = _recentlyCompleted[id];
    if (completed != null) {
      if (completed.$4 != 0) {
        _sendTransferCancel(id, completed.$4);
      } else {
        _sendTransferAck(id, completed.$1, 0, 0, complete: true, superseded: completed.$3);
      }
      return;
    }

    final inc = _incoming[id];
    if (inc == null || inc.baseSeq >= inc.totalChunks) return;
    if (inc.needsReceipt &&
        (chunkIndex >= inc.totalChunks ||
            payload.length !=
                (inc.totalBytes - chunkIndex * _chunkSize).clamp(
                  0,
                  _chunkSize,
                ))) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    inc.lastActivityMs = now;

    if (chunkIndex >= inc.baseSeq && chunkIndex < inc.baseSeq + _windowSize) {
      inc.outOfOrder.putIfAbsent(chunkIndex, () => Uint8List.fromList(payload));
      while (inc.outOfOrder.containsKey(inc.baseSeq)) {
        final next = inc.outOfOrder.remove(inc.baseSeq)!;
        inc.assembled.add(next);
        inc.baseSeq++;
        inc.receivedBytes += next.length;
      }
    }

    inc.ackDirty = true;
    inc.chunksSinceAck++;

    if (inc.baseSeq >= inc.totalChunks) {
      inc.ackDirty = false;
      _completeIncoming(inc);
    } else if (inc.chunksSinceAck >= 6 || now - inc.lastAckSentMs >= 25) {
      final (low, high) = _buildSackMask(inc);
      _sendTransferAck(id, inc.baseSeq, low, high, complete: false);
      inc.ackDirty = false;
      inc.chunksSinceAck = 0;
      inc.lastAckSentMs = now;
    }
  }

  void _completeIncoming(_IncomingTransfer inc) {
    if (inc.type.isClipboardContent) {
      unawaited(_completeClipboard(inc));
      return;
    }
    if (inc.type == AuxTransferType.fileBatch) {
      unawaited(_receiveFiles(inc));
      return;
    }
    _acknowledgeIncoming(inc);
    _finalizeIncoming(inc);
  }

  Future<void> _completeClipboard(_IncomingTransfer inc) async {
    final bytes = inc.assembled.takeBytes();
    bool active() =>
        !_disposed &&
        clipboardSharingActive &&
        peerSupportsRawClipboard &&
        identical(_incoming[inc.id], inc);
    final receipt = bytes.length != inc.totalBytes
        ? ClipboardReceipt.failed
        : await _receiver.deliver(
            inc.id, bytes, inc.clipboardRevision,
            source: _peerClipboard?.source, limit: clipboardLimitBytes,
            active: active, write: writeClipboardContent,
          );
    if (_disposed || !identical(_incoming[inc.id], inc)) return;
    if (receipt == ClipboardReceipt.failed) {
      _incoming.remove(inc.id);
      _rememberRejection(inc.id, _rejectIoError);
      _sendTransferCancel(inc.id, _rejectIoError);
    } else {
      _acknowledgeIncoming(inc, superseded: receipt == ClipboardReceipt.cancelled);
    }
    _receiver.endTransfer(inc.id, receipt.name);
  }

  void _rememberRejection(int id, int reason) {
    _recentlyCompleted[id] = (0, DateTime.now().millisecondsSinceEpoch, false, reason);
  }

  void _acknowledgeIncoming(_IncomingTransfer inc, {bool superseded = false}) {
    _incoming.remove(inc.id);
    _recentlyCompleted[inc.id] = (
      inc.totalChunks,
      DateTime.now().millisecondsSinceEpoch, superseded, 0,
    );
    final ackCopies = _reliableUnderlyingTransport ? 1 : 3;
    for (var i = 0; i < ackCopies; i++) {
      _sendTransferAck(inc.id, inc.totalChunks, 0, 0, complete: true, superseded: superseded);
    }
  }

  void _handleTransferAck(Uint8List data) {
    if (data.length < 18) return;
    final bd = ByteData.sublistView(data);
    final id = bd.getUint32(1, Endian.little);
    final baseSeq = bd.getUint32(5, Endian.little);
    final sackLow = bd.getUint32(9, Endian.little);
    final sackHigh = bd.getUint32(13, Endian.little);
    final complete = (data[17] & 0x01) != 0;
    final superseded = (data[17] & 0x02) != 0;

    final tr = _outgoing[id];
    if (tr == null) return;
    if (tr.type.isClipboardContent &&
        (baseSeq > tr.totalChunks || complete && baseSeq != tr.totalChunks)) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    tr.lastActivityMs = now;
    tr.startAccepted = true;

    if (baseSeq > tr.baseSeq) {
      for (var seq = tr.baseSeq; seq < baseSeq; seq++) {
        tr.inFlightLastSentMs.remove(seq);
        tr.chunkCache.remove(seq);
        tr.acked.remove(seq);
      }
      tr.baseSeq = baseSeq;
    }

    // SACK bits cover baseSeq + 1 .. baseSeq + 64 (matching Windows
    // AuxTransferChannel.BuildSackMaskLocked / HandleTransferAckPacket).
    for (var bit = 0; bit < 32; bit++) {
      if ((sackLow & (1 << bit)) != 0) {
        final s = baseSeq + 1 + bit;
        if (s < tr.nextSendSeq) tr.acked.add(s);
      }
      if ((sackHigh & (1 << bit)) != 0) {
        final s = baseSeq + 33 + bit;
        if (s < tr.nextSendSeq) tr.acked.add(s);
      }
    }

    if (complete ||
        (!tr.type.isClipboardContent && tr.baseSeq >= tr.totalChunks)) {
      _outgoing.remove(id);
      tr.close(receipt: superseded ? ClipboardReceipt.cancelled : ClipboardReceipt.synced);
      if (tr.type == AuxTransferType.fileBatch) {
        _progressCtrl.add(
          AuxTransferProgressEvent(
            isOutgoing: true,
            type: tr.type,
            summaryName: tr.summaryName,
            transferredBytes: tr.totalBytes,
            totalBytes: tr.totalBytes,
            completed: true,
          ),
        );
      }
    } else if (tr.type == AuxTransferType.fileBatch) {
      _progressCtrl.add(
        AuxTransferProgressEvent(
          isOutgoing: true,
          type: tr.type,
          summaryName: tr.summaryName,
          transferredBytes: (tr.baseSeq * _chunkSize).clamp(0, tr.totalBytes),
          totalBytes: tr.totalBytes,
          completed: false,
        ),
      );
    }
  }

  Future<Directory> _resolveReceiveBaseDir() async {
    final provider = receiveDirectoryProvider;
    if (provider != null) return provider();
    if (Platform.isAndroid) {
      final external = await getExternalStorageDirectory();
      if (external != null) return external;
    }
    return getApplicationDocumentsDirectory();
  }

  void _finalizeIncoming(_IncomingTransfer inc) {
    final bytes = inc.assembled.takeBytes();
    if (_disposed) return;
    if (inc.type == AuxTransferType.desktopWallpaper) {
      if (bytes.isNotEmpty && bytes.length == inc.totalBytes) {
        _desktopWallpaperCtrl.add(bytes);
      }
    } else if (inc.type == AuxTransferType.portMapping && bytes.length >= 5) {
      _portPacketCtrl.add(bytes);
    }
  }

  Future<void> _receiveFiles(_IncomingTransfer inc) async {
    final bytes = inc.assembled.takeBytes();
    bool active() => !_disposed && identical(_incoming[inc.id], inc);
    Directory? batch;
    final savedPaths = <String>[];
    try {
      if (bytes.length != inc.totalBytes || bytes.length < 4) return;
      final manifestLen = ByteData.sublistView(bytes).getUint32(0, Endian.little);
      var offset = 4 + manifestLen;
      if (offset > bytes.length) return;
      final manifest = jsonDecode(utf8.decode(Uint8List.sublistView(bytes, 4, offset)));
      if (manifest is! Map) return;
      final entries = manifest['items'] ?? manifest['entries'];
      if (entries is! List || entries.isEmpty) return;
      final dir = await _resolveReceiveBaseDir();
      if (!active()) return;
      final outDir = Directory('${dir.path}/OsmiumReceived');
      await outDir.create(recursive: true);
      // A retry or another transfer with the same name must never replace a saved file.
      batch = await outDir.createTemp('Transfer-');
      for (final item in entries) {
        if (!active() || item is! Map) return;
        final name = item['rel'] ?? item['relativePath'];
        final size = item['size'];
        if (name is! String || size is! int ||
            size < 0 || size > bytes.length - offset) {
          return;
        }
        final path = _safeRelativePath(name);
        if (path == null) return;
        final output = '${batch.path}/$path';
        if ((item['dir'] ?? item['isDirectory']) == true) {
          if (size != 0) return;
          await Directory(output).create(recursive: true);
          continue;
        }
        final file = File(output);
        await file.parent.create(recursive: true);
        await file.create(exclusive: true);
        await file.writeAsBytes(Uint8List.sublistView(bytes, offset, offset + size));
        savedPaths.add(file.path);
        offset += size;
      }
      if (offset != bytes.length || !active()) return;
      batch = null;
      _acknowledgeIncoming(inc);
      if (savedPaths.isNotEmpty) _filesReceivedCtrl.add(savedPaths);
      _progressCtrl.add(
        AuxTransferProgressEvent(
          isOutgoing: false,
          type: AuxTransferType.fileBatch,
          summaryName: inc.summaryName,
          transferredBytes: inc.totalBytes,
          totalBytes: inc.totalBytes,
          completed: true,
        ),
      );
    } on Exception {
      // Report write and format failures through the same transfer receipt.
    } finally {
      if (active()) {
        _incoming.remove(inc.id);
        _rememberRejection(inc.id, _rejectIoError);
        _sendTransferCancel(inc.id, _rejectIoError);
      }
      if (batch != null) {
        try {
          await batch.delete(recursive: true);
        } on FileSystemException {
          // The destination may have been removed during a transfer.
        }
      }
    }
  }

  void _pump() {
    if (_disposed) return;
    final now = DateTime.now().millisecondsSinceEpoch;

    // Retransmit FeatureConfig until acknowledged so the host always knows
    // file transfer / clipboard capabilities even if early UDP packets drop.
    if ((!_featureConfigAcked || _sharedClipboard) &&
        _featureConfigPacket != null &&
        now - _lastConfigSendMs >= (_featureConfigAcked ? 5000 : _configRetransmitMs)) {
      _lastConfigSendMs = now;
      _sendRaw(_featureConfigPacket!);
    }

    _recentlyCompleted.removeWhere(
      (_, entry) => now - entry.$2 >= 30000,
    );

    final expiredOut = <(int id, String reason)>[];
    for (final tr in _outgoing.values) {
      if (tr.allowed?.call() == false) {
        expiredOut.add((tr.id, ''));
        continue;
      }
      if (!tr.startAccepted) {
        if (now - tr.createdMs >= 8000) {
          expiredOut.add((tr.id, OsmiumI18n.current.transferTimedOut));
        } else if (now - tr.lastStartSendMs >= _startRetransmitMs) {
          tr.lastStartSendMs = now;
          if (!_featureConfigAcked && _featureConfigPacket != null) {
            _lastConfigSendMs = now;
            _sendRaw(_featureConfigPacket!);
          }
          _sendTransferStart(tr);
        }
        continue;
      }

      if (now - tr.lastActivityMs >= 18000) {
        expiredOut.add((tr.id, OsmiumI18n.current.transferTimedOut));
        continue;
      }

      if (!_pumpOutgoingTransfer(tr, now)) {
        expiredOut.add((tr.id, OsmiumI18n.current.couldnTReadSelectedFile));
      }
    }
    for (final (id, reason) in expiredOut) {
      final tr = _outgoing.remove(id);
      if (tr != null) {
        tr.close();
        _sendTransferCancel(id, _rejectIoError);
        if (tr.type == AuxTransferType.fileBatch) {
          _emitFileFailure(tr.summaryName, tr.totalBytes, reason);
        }
      }
    }

    final expiredIn = <int>[];
    for (final inc in _incoming.values) {
      if (now - inc.lastActivityMs >= 18000) {
        expiredIn.add(inc.id);
        continue;
      }
      if (inc.ackDirty && now - inc.lastAckSentMs >= 30) {
        final (low, high) = _buildSackMask(inc);
        _sendTransferAck(inc.id, inc.baseSeq, low, high, complete: false);
        inc.ackDirty = false;
        inc.chunksSinceAck = 0;
        inc.lastAckSentMs = now;
      }
    }
    for (final id in expiredIn) {
      final inc = _incoming.remove(id);
      if (inc == null || !inc.needsReceipt) continue;
      _rememberRejection(id, _rejectIoError);
      _sendTransferCancel(id, _rejectIoError);
      if (inc.type.isClipboardContent) _receiver.endTransfer(id, 'failed');
    }
  }

  /// Returns false if a fatal local I/O error occurred reading the source file.
  bool _pumpOutgoingTransfer(_OutgoingTransfer tr, int now) {
    var burst = 0;
    final winEnd = (tr.baseSeq + _windowSize).clamp(0, tr.totalChunks);

    for (
      var seq = tr.baseSeq;
      seq < tr.nextSendSeq && burst < _maxBurst;
      seq++
    ) {
      if (tr.acked.contains(seq)) continue;
      final last = tr.inFlightLastSentMs[seq] ?? 0;
      if (now - last >= _chunkRetransmitMs) {
        final sent = _sendTransferChunk(tr, seq);
        if (sent == null) return false;
        if (!sent) return true;
        tr.inFlightLastSentMs[seq] = now;
        burst++;
      }
    }

    while (tr.nextSendSeq < winEnd && burst < _maxBurst) {
      final seq = tr.nextSendSeq;
      final sent = _sendTransferChunk(tr, seq);
      if (sent == null) return false;
      if (!sent) return true;
      tr.inFlightLastSentMs[seq] = now;
      tr.nextSendSeq++;
      burst++;
    }
    return true;
  }

  void _sendTransferStart(_OutgoingTransfer tr) {
    final nameBytes = utf8.encode(tr.summaryName);
    final extra = tr.directUpload ? 5 : 0;
    final buf = Uint8List(24 + nameBytes.length + extra);
    final bd = ByteData.sublistView(buf);
    bd.setUint8(0, _kindTransferStart);
    bd.setUint32(1, tr.id, Endian.little);
    bd.setUint8(5, tr.type.wireValue);
    bd.setInt64(6, tr.totalBytes, Endian.little);
    bd.setUint32(14, tr.totalChunks & 0xFFFFFFFF, Endian.little);
    bd.setInt32(18, tr.itemCount, Endian.little);
    bd.setUint16(22, nameBytes.length, Endian.little);
    buf.setAll(24, nameBytes);
    if (tr.directUpload) {
      // [4B clipboardRequestId = 0][1B flags = 1 (directUpload)]
      // Tells Windows host to save into Documents\OsmiumReceived; ignored by
      // macOS/Linux hosts which only inspect the first 24 + summaryLen bytes.
      buf[24 + nameBytes.length + 4] = 1;
    }
    _sendRaw(buf);
  }

  void _sendStartAck(int id, bool accepted, int reason) {
    final bd = ByteData(7)
      ..setUint8(0, _kindTransferStartAck)
      ..setUint32(1, id, Endian.little)
      ..setUint8(5, accepted ? 1 : 0)
      ..setUint8(6, reason);
    _sendRaw(bd.buffer.asUint8List());
  }

  void _sendTransferCancel(int id, int reason) {
    final bd = ByteData(6)
      ..setUint8(0, _kindTransferCancel)
      ..setUint32(1, id, Endian.little)
      ..setUint8(5, reason);
    _sendRaw(bd.buffer.asUint8List());
  }

  /// Returns `true` if sent, `false` if transport backpressured, `null` on I/O error.
  bool? _sendTransferChunk(_OutgoingTransfer tr, int seq) {
    Uint8List slice;
    try {
      slice = tr.readChunk(seq, _chunkSize);
    } catch (_) {
      return null;
    }
    final crc = _crc32(slice);
    final buf = Uint8List(13 + slice.length);
    final bd = ByteData.sublistView(buf);
    bd.setUint8(0, _kindTransferChunk);
    bd.setUint32(1, tr.id, Endian.little);
    bd.setUint32(5, seq & 0xFFFFFFFF, Endian.little);
    bd.setUint32(9, crc, Endian.little);
    buf.setAll(13, slice);
    return _sendRaw(buf);
  }

  (int low, int high) _buildSackMask(_IncomingTransfer inc) {
    var low = 0;
    var high = 0;
    for (final seq in inc.outOfOrder.keys) {
      final bit = seq - inc.baseSeq - 1;
      if (bit >= 0 && bit < 32) {
        low |= (1 << bit);
      } else if (bit >= 32 && bit < 64) {
        high |= (1 << (bit - 32));
      }
    }
    return (low, high);
  }

  void _sendTransferAck(
    int id,
    int baseSeq,
    int sackLow,
    int sackHigh, {
    required bool complete,
    bool superseded = false,
  }) {
    final bd = ByteData(18)
      ..setUint8(0, _kindTransferAck)
      ..setUint32(1, id, Endian.little)
      ..setUint32(5, baseSeq & 0xFFFFFFFF, Endian.little)
      ..setUint32(9, sackLow & 0xFFFFFFFF, Endian.little)
      ..setUint32(13, sackHigh & 0xFFFFFFFF, Endian.little)
      ..setUint8(17, complete ? (superseded ? 3 : 1) : 0);
    _sendRaw(bd.buffer.asUint8List());
  }

  static int _chunkCount(int totalBytes) =>
      totalBytes <= 0 ? 0 : (totalBytes + _chunkSize - 1) ~/ _chunkSize;

  static String _safeFileName(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    final parts = normalized.split('/').where((p) => p.isNotEmpty).toList();
    var name = parts.isNotEmpty ? parts.last : 'file.bin';
    name = name.replaceAll(':', '_').replaceAll('\u0000', '').trim();
    if (name.isEmpty || name == '.' || name == '..') {
      return 'file.bin';
    }
    return name;
  }

  static String? _safeRelativePath(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    if (normalized.contains(':') || normalized.contains('\u0000')) {
      return null;
    }
    final parts = normalized
        .split('/')
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty || parts.any((p) => p == '.' || p == '..')) {
      return null;
    }
    return parts.join('/');
  }

  static String _truncateUtf8(String value, int maxBytes) {
    final encoded = utf8.encode(value);
    if (encoded.length <= maxBytes) return value;
    final buf = StringBuffer();
    var used = 0;
    for (final rune in value.runes) {
      final ch = String.fromCharCode(rune);
      final len = utf8.encode(ch).length;
      if (used + len > maxBytes) break;
      buf.write(ch);
      used += len;
    }
    return buf.toString();
  }

  static List<int> _buildCrc32Table() {
    final table = List<int>.filled(256, 0);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var j = 0; j < 8; j++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[i] = c & 0xFFFFFFFF;
    }
    return table;
  }

  static int _crc32(Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (var i = 0; i < data.length; i++) {
      crc = _crc32Table[(crc ^ data[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  void dispose() {
    _disposed = true;
    _pumpTimer?.cancel();
    for (final tr in _outgoing.values) {
      tr.close();
    }
    _outgoing.clear();
    _incoming.clear();
    _recentlyCompleted.clear();
    _clipboard.clear();
    final source = _peerClipboard?.source;
    final clear = _clearSessionClipboard;
    if (_clipboardSourceLease?.close() == true && source != null) {
      ClipboardCopyHistory.clear(source);
      if (clear != null) unawaited(clear(source));
    }
    _clipboardSourceLease = null;
    clipboardRevision = null;
    writeClipboardContent = null;
    onClipboardStateChanged = null;
    _filesReceivedCtrl.close();
    _desktopWallpaperCtrl.close();
    _portPacketCtrl.close();
    _progressCtrl.close();
  }
}
