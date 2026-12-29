using System.Buffers;
using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using Osmium.Core.Interop;
using Osmium.Core.Services;
using SIPSorcery.Net;
using SIPSorceryMedia.Abstractions;

namespace Osmium.Core.Network;

public sealed class WebRtcPeerTransport : IDisposable
{
    private const int MaxPacketBytes = 32768;
    private const int MaxQueuedVideoBytes = 384 * 1024;
    private const int MaxQueuedAudioPackets = 12;
    private const int MaxBufferedControlBytes = 1024 * 1024;
    private const int MaxBufferedMediaBytes = 256 * 1024;
    private const int MaxBufferedAudioBytes = 128 * 1024;

    private readonly IntPtr _nativeTransport;
    private readonly IntPtr _nativeAudioTransport;
    private readonly SignalingClient _signaling;
    private readonly string _sessionId;
    private readonly LoggingService _log;
    private readonly CancellationTokenSource _cts = new();
    private readonly TaskCompletionSource<bool> _readyTcs = new(TaskCreationOptions.RunContinuationsAsynchronously);

    private readonly TaskCompletionSource<bool>
        _mediaReadyTcs = new(TaskCreationOptions.RunContinuationsAsynchronously);


    private readonly ConcurrentQueue<(byte[] Buf, int Len)> _ctrlQueue = new();
    private readonly object _videoQueueLock = new();
    private readonly Queue<(byte[] Buf, int Len, int GroupId)> _videoQueue = new();
    private readonly SemaphoreSlim _sendSignal = new(0, 1);
    private int _signalPending;
    private int _queuedVideoBytes;
    private int _droppedVideoGroupId;


    private readonly object _audioQueueLock = new();
    private readonly Queue<(byte[] Buf, int Len)> _audioQueue = new();
    private readonly SemaphoreSlim _audioSendSignal = new(0, 1);
    private int _audioSignalPending;

    private readonly object _iceLock = new();
    private readonly List<RTCIceCandidateInit> _pendingRemoteIce = [];

    private RTCPeerConnection? _pc;
    private RTCDataChannel? _ctrlChannel;
    private RTCDataChannel? _mediaChannel;
    private RTCDataChannel? _audioChannel;
    private MediaStreamTrack? _videoTrack;
    private int _mediaVideoCodec;
    private int _mediaVideoActive;
    private long _lastMediaCaptureUs;
    private OsmiumRelaySendDelegate? _sendDelegate;
    private OsmiumRelaySendDelegate? _audioSendDelegate;
    private Task? _sendTask;
    private Task? _audioSendTask;
    private bool _remoteDescSet;
    private int _disposed;

    public string EndpointLabel
    {
        get;
        private set;
    } = "WebRTC P2P";

    public WebRtcPeerTransport(
        IntPtr nativeTransport,
        IntPtr nativeAudioTransport,
        SignalingClient signaling,
        string sessionId,
        LoggingService log)
    {
        _nativeTransport = nativeTransport;
        _nativeAudioTransport = nativeAudioTransport;
        _signaling = signaling;
        _sessionId = sessionId;
        _log = log;
    }

    public bool InitializePeerConnection(
        string stunHost,
        ushort stunPort,
        byte[] sessionToken16,
        byte[]? audioSessionToken16 = null)
    {
        try
        {
            var iceServers = new List<RTCIceServer>();
            if (!string.IsNullOrWhiteSpace(stunHost))
            {
                ushort port = stunPort > 0 ? stunPort : (ushort)3478;
                iceServers.Add(new RTCIceServer { urls = $"stun:{stunHost}:{port}" });
            }

            iceServers.Add(new RTCIceServer { urls = "stun:stun.l.google.com:19302" });
            iceServers.Add(new RTCIceServer { urls = "stun:stun1.l.google.com:19302" });

            var config = new RTCConfiguration
            {
                iceServers = iceServers,
                X_ICEIncludeAllInterfaceAddresses = true
            };

            _pc = new RTCPeerConnection(config);
            _videoTrack = new MediaStreamTrack(
                [new VideoFormat(VideoCodecsEnum.H264, 102, 90000, "profile-level-id=42e01f;packetization-mode=1")],
                MediaStreamStatusEnum.SendOnly);
            _pc.addTrack(_videoTrack);

            _pc.onicecandidate += cand =>
            {
                if (Volatile.Read(ref _disposed) != 0 || cand == null) return;
                try
                {
                    string raw = cand.ToString();
                    if (string.IsNullOrWhiteSpace(raw)) return;
                    if (!raw.StartsWith("candidate:", StringComparison.OrdinalIgnoreCase))
                    {
                        raw = "candidate:" + raw;
                    }

                    _ = _signaling.SendWebRtcIceAsync(
                        _sessionId,
                        raw,
                        cand.sdpMid,
                        cand.sdpMLineIndex);
                }
                catch
                {
                }
            };

            _pc.onconnectionstatechange += state =>
            {
                _log.Info($"WebRTC P2P connection state ({_sessionId}): {state}");
                if (state == RTCPeerConnectionState.failed || state == RTCPeerConnectionState.closed)
                {
                    _readyTcs.TrySetResult(false);
                    _mediaReadyTcs.TrySetResult(false);
                }
            };

            _pc.ondatachannel += dc =>
            {
                if (Volatile.Read(ref _disposed) != 0 || dc == null) return;
                AttachDataChannel(dc);
            };

            _sendDelegate = OnNativeSendRelay;
            if (NativeMethods.Osmium_EnableTransportRelay(
                    _nativeTransport,
                    sessionToken16,
                    2,
                    _sendDelegate,
                    EndpointLabel) == 0)
            {
                _log.Warn("Osmium_EnableTransportRelay returned 0 for WebRTC video transport");
                return false;
            }

            if (_nativeAudioTransport != IntPtr.Zero && audioSessionToken16 != null && audioSessionToken16.Length == 16)
            {
                _audioSendDelegate = OnNativeSendAudioRelay;
                if (NativeMethods.Osmium_EnableTransportRelay(
                        _nativeAudioTransport,
                        audioSessionToken16,
                        2,
                        _audioSendDelegate,
                        "WebRTC Audio") != 0)
                {
                    _audioSendTask = Task.Run(() => AudioSendLoopAsync(_cts.Token));
                }
                else
                {
                    _log.Warn("Osmium_EnableTransportRelay returned 0 for WebRTC audio transport; video continues");
                }
            }

            _sendTask = Task.Run(() => SendLoopAsync(_cts.Token));
            return true;
        }
        catch (Exception ex)
        {
            _log.Warn($"WebRtcPeerTransport initialize failed: {ex.Message}");
            return false;
        }
    }

    public async Task<string?> HandleRemoteOfferAndCreateAnswerAsync(string offerSdp)
    {
        if (_pc == null || Volatile.Read(ref _disposed) != 0 || string.IsNullOrWhiteSpace(offerSdp))
        {
            return null;
        }

        try
        {
            var setResult = _pc.setRemoteDescription(new RTCSessionDescriptionInit
            {
                type = RTCSdpType.offer,
                sdp = offerSdp
            });

            if (setResult != SetDescriptionResultEnum.OK)
            {
                _log.Warn($"WebRTC setRemoteDescription failed: {setResult}");
                return null;
            }

            _mediaVideoCodec = offerSdp.IndexOf(" H264/90000", StringComparison.OrdinalIgnoreCase) >= 0 ? 1 : 0;
            Volatile.Write(ref _mediaVideoActive, _mediaVideoCodec == 0 ? 0 : 1);

            List<RTCIceCandidateInit> queued;
            lock (_iceLock)
            {
                _remoteDescSet = true;
                queued = [.. _pendingRemoteIce];
                _pendingRemoteIce.Clear();
            }

            foreach (var cand in queued)
            {
                try
                {
                    _pc.addIceCandidate(cand);
                }
                catch
                {
                }
            }

            var answer = _pc.createAnswer(null);
            await _pc.setLocalDescription(answer);
            return answer.sdp;
        }
        catch (Exception ex)
        {
            _log.Warn($"WebRTC offer handling failed: {ex.Message}");
            return null;
        }
    }

    public int TrySendEncodedVideoFrame(IntPtr data, int length, int codecId, int isKeyFrame,
        int width, int height, int colorFlags, ulong captureTimeUs)
    {
        if (Volatile.Read(ref _disposed) != 0 || Volatile.Read(ref _mediaVideoActive) == 0 ||
            data == IntPtr.Zero || length <= 0 || length > 16 * 1024 * 1024 || codecId != _mediaVideoCodec || _pc == null) return 0;
        try
        {
            byte[] frame = ArrayPool<byte>.Shared.Rent(length);
            try
            {
                Marshal.Copy(data, frame, 0, length);
                long previous = Interlocked.Exchange(ref _lastMediaCaptureUs, unchecked((long)captureTimeUs));
                uint duration = previous <= 0 || captureTimeUs <= (ulong)previous ? 1500u :
                    (uint)Math.Clamp(((long)captureTimeUs - previous) * 90L / 1000L, 1L, 90000L);
                _pc.SendVideo(duration, frame.AsSpan(0, length));
                return 1;
            }
            finally { ArrayPool<byte>.Shared.Return(frame); }
        }
        catch (Exception ex)
        {
            Volatile.Write(ref _mediaVideoActive, 0);
            _log.Warn($"WebRTC media-track video send disabled ({_sessionId}): {ex.Message}");
            return 0;
        }
    }

    public void AddRemoteIceCandidate(string candidate, string? sdpMid, int sdpMLineIndex)
    {
        if (Volatile.Read(ref _disposed) != 0 || string.IsNullOrWhiteSpace(candidate)) return;
        var init = new RTCIceCandidateInit
        {
            candidate = candidate,
            sdpMid = string.IsNullOrWhiteSpace(sdpMid) ? "0" : sdpMid,
            sdpMLineIndex = (ushort)Math.Clamp(sdpMLineIndex, 0, ushort.MaxValue)
        };

        bool canApply;
        lock (_iceLock)
        {
            canApply = _remoteDescSet && _pc != null;
            if (!canApply)
            {
                _pendingRemoteIce.Add(init);
            }
        }

        if (canApply)
        {
            try
            {
                _pc?.addIceCandidate(init);
            }
            catch
            {
            }
        }
    }

    public async Task<bool> WaitForChannelsReadyAsync(int timeoutMs, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct, _cts.Token);
        linked.CancelAfter(Math.Max(3000, timeoutMs));
        bool controlReady = false;
        try
        {
            controlReady = await _readyTcs.Task.WaitAsync(linked.Token);
            if (!controlReady) return false;
            if (!await _mediaReadyTcs.Task.WaitAsync(TimeSpan.FromMilliseconds(1500), linked.Token)) return false;
        }
        catch (TimeoutException)
        {
            // Only the optional media channel can time out while control remains usable.
        }
        catch (OperationCanceledException)
        {
            // The overall deadline may expire during the optional media wait.
            ct.ThrowIfCancellationRequested();
            if (!controlReady) return false;
        }

        ct.ThrowIfCancellationRequested();
        return !_cts.IsCancellationRequested && Volatile.Read(ref _disposed) == 0;
    }

    private void AttachDataChannel(RTCDataChannel dc)
    {
        string label = (dc.label ?? string.Empty).Trim().ToLowerInvariant();
        if (label == "audio")
        {
            _audioChannel = dc;
            dc.onopen += () =>
            {
                _log.Info("WebRTC DataChannel opened: audio (independent)");
                SignalAudioSender();
            };
            dc.onclose += () =>
            {
                _log.Info("WebRTC DataChannel closed: audio");
            };
            dc.onmessage += (channel, protocol, data) =>
            {
                if (Volatile.Read(ref _disposed) != 0 || _nativeAudioTransport == IntPtr.Zero ||
                    data == null || data.Length < 8 || data.Length > MaxPacketBytes)
                {
                    return;
                }

                NativeMethods.Osmium_PushTransportRelayPacket(_nativeAudioTransport, data, data.Length);
            };
            if (dc.readyState == RTCDataChannelState.open)
            {
                SignalAudioSender();
            }

            return;
        }

        if (label == "media")
        {
            _mediaChannel = dc;
        }
        else
        {
            _ctrlChannel = dc;
        }

        dc.onopen += () =>
        {
            _log.Info($"WebRTC DataChannel opened: {label}");
            if (label == "media")
            {
                _mediaReadyTcs.TrySetResult(true);
            }
            else
            {
                _readyTcs.TrySetResult(true);
            }

            SignalSender();
        };

        dc.onclose += () =>
        {
            _log.Info($"WebRTC DataChannel closed: {label}");
            if (label != "media")
            {
                _readyTcs.TrySetResult(false);
            }
        };

        dc.onmessage += (channel, protocol, data) =>
        {
            if (Volatile.Read(ref _disposed) != 0 || data == null || data.Length < 8 || data.Length > MaxPacketBytes)
            {
                return;
            }

            NativeMethods.Osmium_PushTransportRelayPacket(_nativeTransport, data, data.Length);
        };

        if (dc.readyState == RTCDataChannelState.open)
        {
            if (label == "media")
            {
                _mediaReadyTcs.TrySetResult(true);
            }
            else
            {
                _readyTcs.TrySetResult(true);
            }

            SignalSender();
        }
    }

    private void SignalSender()
    {
        if (Interlocked.Exchange(ref _signalPending, 1) == 0)
        {
            try
            {
                _sendSignal.Release();
            }
            catch
            {
            }
        }
    }

    private void SignalAudioSender()
    {
        if (Interlocked.Exchange(ref _audioSignalPending, 1) == 0)
        {
            try
            {
                _audioSendSignal.Release();
            }
            catch
            {
            }
        }
    }

    private int OnNativeSendAudioRelay(IntPtr dataPtr, int length, int dropGroupId)
    {
        if (Volatile.Read(ref _disposed) != 0 || dataPtr == IntPtr.Zero || length <= 0 || length > MaxPacketBytes)
        {
            return 0;
        }

        var audioCh = _audioChannel;
        if (audioCh == null || audioCh.readyState != RTCDataChannelState.open)
        {
            return 1;
        }

        byte[] rented = ArrayPool<byte>.Shared.Rent(length);
        Marshal.Copy(dataPtr, rented, 0, length);
        lock (_audioQueueLock)
        {
            while (_audioQueue.Count >= MaxQueuedAudioPackets)
            {
                var stale = _audioQueue.Dequeue();
                ArrayPool<byte>.Shared.Return(stale.Buf);
            }

            _audioQueue.Enqueue((rented, length));
        }

        SignalAudioSender();
        return 1;
    }

    private int OnNativeSendRelay(IntPtr dataPtr, int length, int dropGroupId)
    {
        if (Volatile.Read(ref _disposed) != 0 || dataPtr == IntPtr.Zero || length <= 0 || length > MaxPacketBytes)
        {
            return 0;
        }

        if (dropGroupId == 0)
        {
            byte[] rented = ArrayPool<byte>.Shared.Rent(length);
            Marshal.Copy(dataPtr, rented, 0, length);
            _ctrlQueue.Enqueue((rented, length));
        }
        else
        {
            bool isKeyframe = dropGroupId <= -2;
            if (!isKeyframe && dropGroupId == Volatile.Read(ref _droppedVideoGroupId))
            {
                return 1;
            }

            lock (_videoQueueLock)
            {
                if (!isKeyframe && dropGroupId == _droppedVideoGroupId)
                {
                    return 1;
                }

                int byteLimit = isKeyframe ? MaxQueuedVideoBytes * 2 : MaxQueuedVideoBytes;
                while (_queuedVideoBytes + length > byteLimit && _videoQueue.Count > 0)
                {
                    int targetGroup = _videoQueue.Peek().GroupId;
                    bool targetIsKeyframe = targetGroup <= -2;
                    if (targetIsKeyframe && (!isKeyframe || targetGroup == dropGroupId))
                    {
                        if (!isKeyframe)
                        {
                            Volatile.Write(ref _droppedVideoGroupId, dropGroupId);
                            return 1;
                        }

                        break;
                    }

                    if (!targetIsKeyframe)
                    {
                        Volatile.Write(ref _droppedVideoGroupId, targetGroup);
                    }

                    while (_videoQueue.Count > 0 && _videoQueue.Peek().GroupId == targetGroup)
                    {
                        var stale = _videoQueue.Dequeue();
                        _queuedVideoBytes -= stale.Len;
                        ArrayPool<byte>.Shared.Return(stale.Buf);
                    }

                    if (targetGroup == dropGroupId)
                    {
                        return 1;
                    }
                }

                byte[] rentedVideo = ArrayPool<byte>.Shared.Rent(length);
                Marshal.Copy(dataPtr, rentedVideo, 0, length);
                _queuedVideoBytes += length;
                _videoQueue.Enqueue((rentedVideo, length, dropGroupId));
            }
        }

        SignalSender();
        return 1;
    }

    private bool TryDequeueAudioPacket(out (byte[] Buf, int Len) item)
    {
        lock (_audioQueueLock)
        {
            if (_audioQueue.Count > 0)
            {
                item = _audioQueue.Dequeue();
                return true;
            }
        }

        item = default;
        return false;
    }

    private bool TryDequeueVideoChunk(out (byte[] Buf, int Len, int GroupId) item)
    {
        lock (_videoQueueLock)
        {
            while (_videoQueue.Count > 0)
            {
                var next = _videoQueue.Dequeue();
                _queuedVideoBytes -= next.Len;
                if (next.GroupId > 0 && next.GroupId == _droppedVideoGroupId)
                {
                    ArrayPool<byte>.Shared.Return(next.Buf);
                    continue;
                }

                item = next;
                return true;
            }
        }

        item = default;
        return false;
    }

    private async Task AudioSendLoopAsync(CancellationToken ct)
    {
        try
        {
            while (!ct.IsCancellationRequested)
            {
                await _audioSendSignal.WaitAsync(ct);
                Interlocked.Exchange(ref _audioSignalPending, 0);

                while (!ct.IsCancellationRequested && TryDequeueAudioPacket(out var aud))
                {
                    try
                    {
                        var audioCh = _audioChannel;
                        if (audioCh != null &&
                            audioCh.readyState == RTCDataChannelState.open &&
                            audioCh.bufferedAmount <= MaxBufferedAudioBytes)
                        {
                            audioCh.send(aud.Buf, 0, aud.Len);
                        }
                    }
                    catch
                    {
                    }
                    finally
                    {
                        ArrayPool<byte>.Shared.Return(aud.Buf);
                    }
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            _log.Warn($"WebRtcPeerTransport audio send loop error: {ex.Message}");
        }
    }

    private async Task SendLoopAsync(CancellationToken ct)
    {
        try
        {
            while (!ct.IsCancellationRequested)
            {
                await _sendSignal.WaitAsync(ct);
                Interlocked.Exchange(ref _signalPending, 0);

                while (!ct.IsCancellationRequested)
                {
                    bool didWork = false;
                    var ctrl = _ctrlChannel;
                    var media = _mediaChannel;
                    bool ctrlOpen = ctrl != null && ctrl.readyState == RTCDataChannelState.open;
                    bool mediaOpen = media != null && media.readyState == RTCDataChannelState.open;

                    if (!ctrlOpen && !mediaOpen)
                    {
                        break;
                    }

                    while (ctrlOpen && _ctrlQueue.TryDequeue(out var hi))
                    {
                        didWork = true;
                        try
                        {
                            if (ctrl!.bufferedAmount <= MaxBufferedControlBytes)
                            {
                                ctrl.send(hi.Buf, 0, hi.Len);
                            }
                        }
                        catch
                        {
                        }
                        finally
                        {
                            ArrayPool<byte>.Shared.Return(hi.Buf);
                        }
                    }

                    if (TryDequeueVideoChunk(out var vid))
                    {
                        didWork = true;
                        try
                        {
                            bool isKeyframe = vid.GroupId <= -2;
                            var targetCh = isKeyframe
                                ? (ctrlOpen ? ctrl : media)
                                : (mediaOpen ? media : ctrl);
                            if (targetCh != null && targetCh.readyState == RTCDataChannelState.open)
                            {
                                ulong cap = isKeyframe ? (ulong)MaxBufferedControlBytes : (ulong)MaxBufferedMediaBytes;
                                if (targetCh.bufferedAmount > cap)
                                {
                                    if (!isKeyframe)
                                    {
                                        Volatile.Write(ref _droppedVideoGroupId, vid.GroupId);
                                    }
                                }
                                else
                                {
                                    targetCh.send(vid.Buf, 0, vid.Len);
                                }
                            }
                        }
                        catch
                        {
                        }
                        finally
                        {
                            ArrayPool<byte>.Shared.Return(vid.Buf);
                        }
                    }

                    if (!didWork)
                    {
                        break;
                    }
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            _log.Warn($"WebRtcPeerTransport send loop error: {ex.Message}");
        }
        finally
        {
            DrainQueues();
        }
    }

    private void DrainQueues()
    {
        while (_ctrlQueue.TryDequeue(out var hi))
        {
            ArrayPool<byte>.Shared.Return(hi.Buf);
        }

        lock (_audioQueueLock)
        {
            while (_audioQueue.Count > 0)
            {
                var aud = _audioQueue.Dequeue();
                ArrayPool<byte>.Shared.Return(aud.Buf);
            }
        }

        lock (_videoQueueLock)
        {
            while (_videoQueue.Count > 0)
            {
                var vid = _videoQueue.Dequeue();
                ArrayPool<byte>.Shared.Return(vid.Buf);
            }

            _queuedVideoBytes = 0;
        }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        _readyTcs.TrySetResult(false);
        _mediaReadyTcs.TrySetResult(false);
        try
        {
            _cts.Cancel();
        }
        catch
        {
        }

        try
        {
            _ctrlChannel?.close();
        }
        catch
        {
        }

        try
        {
            _mediaChannel?.close();
        }
        catch
        {
        }

        try
        {
            _audioChannel?.close();
        }
        catch
        {
        }

        try
        {
            _pc?.close();
            _pc?.Dispose();
        }
        catch
        {
        }

        DrainQueues();
        _cts.Dispose();
        _sendSignal.Dispose();
        _audioSendSignal.Dispose();
    }
}
