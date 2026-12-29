using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed partial class SignalingClient : IDisposable
{
    private static int? ParseP2pQualityHint(JsonElement root)
    {
        if (!root.TryGetProperty("mainlandP2p", out var policy)) return BridgeReadyEventArgs.UnclassifiedP2p;
        if (policy.ValueKind != JsonValueKind.True) return null;
        return root.TryGetProperty("mainlandHint", out var hint) && hint.ValueKind == JsonValueKind.Number &&
               hint.TryGetInt32(out var value) && value is >= 0 and < BridgeReadyEventArgs.UnclassifiedP2p ? value : 0;
    }

    private async Task ReceiveLoopAsync(HttpsSignalChannel ws, CancellationToken ct)
    {
        while (ws.Open && !ct.IsCancellationRequested && await ws.ReceiveAsync(ct) is { } text)
        {
            if (ws == _ws) ProcessMessage(ws, text);
        }
    }

    private static string ReadCodeProperty(JsonElement root, string fallback)
    {
        if (!root.TryGetProperty("code", out var c)) return fallback;
        return c.ValueKind switch
        {
            JsonValueKind.Number => c.TryGetInt32(out int num)
                ? num.ToString(System.Globalization.CultureInfo.InvariantCulture)
                : c.GetRawText(),
            JsonValueKind.String => c.GetString() ?? fallback,
            _ => fallback
        };
    }

    private static ExtendedDisplaySpec? ParseExtendedDisplaySpec(JsonElement root, string propName)
    {
        if (!root.TryGetProperty(propName, out var spec) || spec.ValueKind != JsonValueKind.Object)
        {
            return null;
        }

        int ReadInt(string name, int def) =>
            spec.TryGetProperty(name, out var el) && el.ValueKind == JsonValueKind.Number && el.TryGetInt32(out int v)
                ? v
                : def;

        return new ExtendedDisplaySpec
        {
            Width = Math.Clamp(ReadInt("width", 1920), 320, OsmiumSettings.MaxStreamWidth) & ~1,
            Height = Math.Clamp(ReadInt("height", 1080), 320, OsmiumSettings.MaxStreamHeight) & ~1,
            RefreshRate = Math.Clamp(ReadInt("refreshRate", ReadInt("refreshHz", 60)), 30, OsmiumSettings.MaxStreamFps),
            PhysicalWidthMm = Math.Clamp(ReadInt("physicalWidthMm", 0), 0, 1500),
            PhysicalHeightMm = Math.Clamp(ReadInt("physicalHeightMm", 0), 0, 1000),
            InviteId = spec.TryGetProperty("inviteId", out var iid) && iid.ValueKind == JsonValueKind.String
                ? iid.GetString() ?? string.Empty
                : string.Empty
        };
    }

    private long? CurrentLoginGeneration(JsonElement root)
        => root.TryGetProperty("userId", out var id) && id.ValueKind == JsonValueKind.String
            ? GetLoginGeneration?.Invoke(id.GetString()!) : null;

    // Pushes carry a user ID but cannot authenticate a new login of the same user.
    private long? AccountPushGeneration(HttpsSignalChannel socket, JsonElement root)
        => _isTransportRegistered && socket == _ws && _authenticatedLogin is { } login &&
           login.Socket == socket && login.Generation == CurrentLoginGeneration(root)
            ? login.Generation : null;

    private void ProcessMessage(HttpsSignalChannel socket, string json)
    {
        if (socket != _ws) return;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (!root.TryGetProperty("type", out var typeEl)) return;
            string type = typeEl.GetString() ?? string.Empty;
            if (_registerInFlight) ObserveRegistration(socket, type);

            switch (type)
            {
                case "pong":
                {
                    if (root.TryGetProperty("clientTs", out var cts) && cts.ValueKind == JsonValueKind.Number &&
                        cts.TryGetInt64(out long sentTick) && sentTick > 0)
                    {
                        long sample = Environment.TickCount64 - sentTick;
                        if (sample is >= 1 and <= 5000)
                        {
                            Interlocked.Exchange(ref _lastSignalingRttMs, (int)sample);
                        }
                    }

                    MarkHeartbeatAlive(socket);
                    if (State == SignalingConnectionState.Connected) RequestRelayPathProbe();
                    break;
                }
                case "avatar_review_changed":
                    if (socket == _ws) AvatarReviewChanged?.Invoke();
                    break;
                case "message_center_changed":
                {
                    if (socket != _ws) break;
                    var recipient = root.TryGetProperty("recipient", out var recipientValue) &&
                        recipientValue.ValueKind == JsonValueKind.String ? recipientValue.GetString() : null;
                    long? removed = root.TryGetProperty("deletedId", out var noticeId) &&
                        noticeId.ValueKind == JsonValueKind.Number && noticeId.TryGetInt64(out var valueId) ? valueId : null;
                    var progress = recipient != null && root.TryGetProperty("readState", out var readState) &&
                        readState.ValueKind == JsonValueKind.Object
                        ? readState.Deserialize<MessageReadProgress>(JsonSerializerOptions.Web) : null;
                    MessageCenterChanged?.Invoke(recipient, removed, progress);
                    break;
                }
                case "service_policy":
                    SetGuestControllerPolicy(root.TryGetProperty("guestControllerEnabled", out var guestEnabled) &&
                                             guestEnabled.ValueKind == JsonValueKind.True);
                    break;
                case "registered":
                {
                    if (socket != _ws || !_registerInFlight) break;
                    RequestRelayPathProbe(true);
                    EncryptionRequired = root.TryGetProperty("encryptionRequired", out var encryptionPolicy) &&
                                         encryptionPolicy.ValueKind == JsonValueKind.True;
                    string assignedId = root.TryGetProperty("deviceId", out var did) &&
                                        did.ValueKind == JsonValueKind.String
                        ? DeviceIdentity.NormalizeDeviceId(did.GetString())
                        : string.Empty;
                    bool reassigned = root.TryGetProperty("deviceIdReassigned", out var dr) &&
                                      dr.ValueKind == JsonValueKind.True;
                    bool useFallbackSecret = root.TryGetProperty("useFallbackSecret", out var ufs) &&
                                             ufs.ValueKind == JsonValueKind.True;
                    bool accountAuthed = root.TryGetProperty("accountAuthenticated", out var aa) &&
                                         aa.ValueKind == JsonValueKind.True;

                    string requestedId = _lastRegisterDeviceId;
                    string sentRegisterLtoken = _lastRegisterLtoken;
                    bool isStalePreviousAck = !reassigned &&
                                              !string.IsNullOrEmpty(assignedId) &&
                                              !string.Equals(assignedId, _deviceId, StringComparison.Ordinal) &&
                                              !string.Equals(assignedId, requestedId, StringComparison.Ordinal) &&
                                              string.Equals(assignedId, _previousRegisterDeviceId,
                                                  StringComparison.Ordinal);
                    if (isStalePreviousAck)
                    {
                        _log.Info(
                            $"Ignoring stale signaling registered ack for {assignedId} (pending registration is {_deviceId})");
                        break;
                    }

                    bool serverReassigned = assignedId.Length is >= 6 and <= 12 &&
                                            (reassigned || (!string.IsNullOrEmpty(requestedId) &&
                                                            !string.Equals(assignedId, requestedId,
                                                                StringComparison.Ordinal)));

                    if (serverReassigned)
                    {
                        string? rotatedSecret = null;
                        if (!string.IsNullOrEmpty(requestedId) &&
                            !string.IsNullOrEmpty(sentRegisterLtoken) &&
                            !accountAuthed)
                        {
                            _rejectedAuthDeviceId = requestedId;
                            _log.Warn(
                                $"Signaling server reassigned device ID from {requestedId} to {assignedId} despite active account token (accountAuthenticated=False)");
                        }

                        _deviceId = assignedId;
                        if (useFallbackSecret && !string.IsNullOrWhiteSpace(_pendingFallbackDeviceSecret))
                        {
                            _deviceSecret = _pendingFallbackDeviceSecret;
                            rotatedSecret = _deviceSecret;
                        }

                        _log.Info(
                            $"Signaling server reassigned device ID to {_deviceId} (secretRotated={rotatedSecret != null})");
                        DeviceIdReassigned?.Invoke(_deviceId, rotatedSecret);
                    }
                    else if (assignedId.Length is >= 6 and <= 12 &&
                             !string.Equals(assignedId, _deviceId, StringComparison.Ordinal))
                    {
                        if (!FinishRegistration(socket, "registered")) break;
                        SetGuestControllerPolicy(root.TryGetProperty("guestControllerEnabled", out var guestSetting) &&
                                                 guestSetting.ValueKind == JsonValueKind.True);
                        _authenticatedLogin = null;
                        _log.Info(
                            $"Re-registering signaling socket with updated device ID {_deviceId} (previous ack was for {assignedId})");
                        _ = ReRegisterActiveSocketAsync();
                        break;
                    }

                    if (root.TryGetProperty("stunHost", out var sh) && sh.ValueKind == JsonValueKind.String)
                        AdvertisedStunHost = sh.GetString() ?? string.Empty;
                    if (root.TryGetProperty("stunPort", out var p) && p.ValueKind == JsonValueKind.Number)
                        AdvertisedStunPort = (ushort)p.GetInt32();
                    if (root.TryGetProperty("observedIp", out var ip))
                        ObservedPublicIp = ip.GetString() ?? string.Empty;
                    int registeredCooldownMs = root.TryGetProperty("cooldownRemainingMs", out var cd) &&
                                               cd.ValueKind == JsonValueKind.Number
                        ? Math.Max(0, cd.GetInt32())
                        : 0;
                    if (!FinishRegistration(socket, "registered")) break;
                    _peerSessionSocket = root.TryGetProperty("peerSessionActions", out var peerActions) &&
                                         peerActions.ValueKind == JsonValueKind.True ? socket : null;
                    _supportsSessionEndAck = root.TryGetProperty("sessionEndAck", out var endAck) &&
                                             endAck.ValueKind == JsonValueKind.True;
                    _authenticatedLogin = accountAuthed && sentRegisterLtoken.Length > 0 &&
                                          sentRegisterLtoken == _ltoken && CurrentLoginGeneration(root) is long generation
                        ? new AuthenticatedLogin(socket, generation) : null;
                    if (_authenticatedLogin != null)
                    {
                        _rejectedAuthDeviceId = string.Empty;
                    }

                    LastError = string.Empty;
                    Interlocked.Exchange(ref _consecutiveFailures, 0);
                    CompletePendingPong(true);
                    SetState(SignalingConnectionState.Connected, $"Connected ({ObservedPublicIp})");

                    // Replay changes made while this socket was registering.
                    if (_statusPending) _ = UpdateStatusAsync(_allowRemote, _deviceName);

                    bool tokenChangedInFlight = !string.Equals(_ltoken, _registeredLtoken, StringComparison.Ordinal);
                    if (tokenChangedInFlight)
                    {
                        _authenticatedLogin = null;
                        _registeredLtoken = _ltoken;
                        _ = SendJsonAsync(new
                        {
                            type = "auth_update",
                            ltoken = _ltoken
                        });
                    }

                    // The host may have changed its grant while registration was in flight.
                    if (_registeredStandaloneFiles != CanHostStandaloneFiles())
                        _ = UpdateStatusAsync(_allowRemote, _deviceName);

                    _ = RestoreSessionStateAsync(_ws);
                    Registered?.Invoke();
                    if (!tokenChangedInFlight)
                    {
                        AccountAuthStatusChanged?.Invoke(IsAccountAuthenticated);
                    }

                    ConnectCooldownUpdated?.Invoke(registeredCooldownMs, "REGISTERED");
                    _log.Info($"Registered on signaling server (accountAuthenticated={IsAccountAuthenticated})");
                    break;
                }
                case "auth_updated":
                {
                    bool accountAuthed = root.TryGetProperty("accountAuthenticated", out var aa) &&
                                         aa.ValueKind == JsonValueKind.True;
                    if (socket != _ws || !_isTransportRegistered || _registerInFlight) break;
                    if (accountAuthed)
                    {
                        if (_ltoken.Length == 0 || CurrentLoginGeneration(root) is not long generation) break;
                        _authenticatedLogin = new AuthenticatedLogin(socket, generation);
                        _rejectedAuthDeviceId = string.Empty;
                    }
                    else
                    {
                        _authenticatedLogin = null;
                    }

                    _log.Info($"Signaling auth updated (accountAuthenticated={IsAccountAuthenticated})");
                    AccountAuthStatusChanged?.Invoke(IsAccountAuthenticated);
                    break;
                }
                case "connect_cooldown":
                {
                    int remainingMs = root.TryGetProperty("remainingMs", out var rm) &&
                                      rm.ValueKind == JsonValueKind.Number
                        ? Math.Max(0, rm.GetInt32())
                        : (root.TryGetProperty("cooldownMs", out var cm) && cm.ValueKind == JsonValueKind.Number
                            ? Math.Max(0, cm.GetInt32())
                            : 0);
                    string reason = root.TryGetProperty("reason", out var r) && r.ValueKind == JsonValueKind.String
                        ? r.GetString() ?? "COOLDOWN"
                        : "COOLDOWN";
                    ConnectCooldownUpdated?.Invoke(remainingMs, reason);
                    break;
                }
                case "peer_session_result":
                {
                    if (root.TryGetProperty("requestId", out var id) && id.ValueKind == JsonValueKind.String &&
                        _peerActions.TryGetValue(id.GetString()!, out var reply) &&
                        root.TryGetProperty("status", out var status) && status.ValueKind == JsonValueKind.String)
                        reply.TrySetResult(status.GetString() switch
                        {
                            "ok" => PeerSessionResult.Applied,
                            "changed" => PeerSessionResult.Changed,
                            _ => PeerSessionResult.Failed
                        });
                    break;
                }
                case "account_devices_sync":
                {
                    if (AccountPushGeneration(socket, root) is not long generation ||
                        !root.TryGetProperty("devices", out var devices) || devices.ValueKind != JsonValueKind.Array)
                        break;

                    var list = devices.Deserialize<List<AccountDeviceDto>>(JsonOpts) ?? [];
                    if (generation == AccountPushGeneration(socket, root))
                        AccountDevicesSyncReceived?.Invoke(generation, list);
                    break;
                }
                case "account_revoked":
                {
                    if (AccountPushGeneration(socket, root) is long generation)
                        AccountRevokedReceived?.Invoke(generation);
                    break;
                }
                case "power_command":
                {
                    var args = new PowerCommandEventArgs
                    {
                        CommandId = root.TryGetProperty("commandId", out var cid) &&
                                    cid.ValueKind == JsonValueKind.String
                            ? cid.GetString() ?? string.Empty
                            : string.Empty,
                        Action = root.TryGetProperty("action", out var act) && act.ValueKind == JsonValueKind.String
                            ? act.GetString() ?? string.Empty
                            : string.Empty,
                        TargetDeviceId = root.TryGetProperty("targetDeviceId", out var tid) &&
                                         tid.ValueKind == JsonValueKind.String
                            ? tid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterUserId = root.TryGetProperty("requesterUserId", out var ruid) &&
                                          ruid.ValueKind == JsonValueKind.String
                            ? ruid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterDeviceId = root.TryGetProperty("requesterDeviceId", out var rdid) &&
                                            rdid.ValueKind == JsonValueKind.String
                            ? rdid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterDeviceName = root.TryGetProperty("requesterDeviceName", out var rdn) &&
                                              rdn.ValueKind == JsonValueKind.String
                            ? rdn.GetString() ?? string.Empty
                            : string.Empty,
                        DelaySeconds = root.TryGetProperty("delaySeconds", out var ds) &&
                                       ds.ValueKind == JsonValueKind.Number
                            ? ds.GetInt32()
                            : 3,
                        IssuedAtUnixMs = root.TryGetProperty("issuedAt", out var ia) &&
                                         ia.ValueKind == JsonValueKind.Number
                            ? ia.GetInt64()
                            : 0
                    };
                    PowerCommandReceived?.Invoke(args);
                    break;
                }
                case "power_wol_relay":
                {
                    var macs = new List<string>();
                    if (root.TryGetProperty("macs", out var macsEl) && macsEl.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var item in macsEl.EnumerateArray())
                        {
                            if (item.ValueKind == JsonValueKind.String)
                            {
                                string? s = item.GetString();
                                if (!string.IsNullOrWhiteSpace(s)) macs.Add(s);
                            }
                        }
                    }

                    var broadcasts = new List<string>();
                    if (root.TryGetProperty("broadcasts", out var bEl) && bEl.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var item in bEl.EnumerateArray())
                        {
                            if (item.ValueKind == JsonValueKind.String)
                            {
                                string? s = item.GetString();
                                if (!string.IsNullOrWhiteSpace(s)) broadcasts.Add(s);
                            }
                        }
                    }

                    var ports = new List<int>();
                    if (root.TryGetProperty("ports", out var pEl) && pEl.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var item in pEl.EnumerateArray())
                        {
                            if (item.ValueKind == JsonValueKind.Number && item.TryGetInt32(out int portVal) &&
                                portVal is > 0 and <= 65535)
                            {
                                ports.Add(portVal);
                            }
                        }
                    }

                    if (ports.Count == 0)
                    {
                        ports.Add(9);
                        ports.Add(7);
                    }

                    var args = new PowerWolRelayEventArgs
                    {
                        CommandId = root.TryGetProperty("commandId", out var cid) &&
                                    cid.ValueKind == JsonValueKind.String
                            ? cid.GetString() ?? string.Empty
                            : string.Empty,
                        TargetDeviceId = root.TryGetProperty("targetDeviceId", out var tid) &&
                                         tid.ValueKind == JsonValueKind.String
                            ? tid.GetString() ?? string.Empty
                            : string.Empty,
                        TargetDeviceName = root.TryGetProperty("targetDeviceName", out var tdn) &&
                                           tdn.ValueKind == JsonValueKind.String
                            ? tdn.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterUserId = root.TryGetProperty("requesterUserId", out var ruid) &&
                                          ruid.ValueKind == JsonValueKind.String
                            ? ruid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterDeviceId = root.TryGetProperty("requesterDeviceId", out var rdid) &&
                                            rdid.ValueKind == JsonValueKind.String
                            ? rdid.GetString() ?? string.Empty
                            : string.Empty,
                        Macs = macs,
                        Broadcasts = broadcasts,
                        Ports = ports,
                        IssuedAtUnixMs = root.TryGetProperty("issuedAt", out var ia) &&
                                         ia.ValueKind == JsonValueKind.Number
                            ? ia.GetInt64()
                            : 0
                    };
                    PowerWolRelayReceived?.Invoke(args);
                    break;
                }
                case "remote_update_check_req":
                    ReceiveRemoteUpdate(socket, root, checkOnly: true);
                    break;
                case "remote_update_req":
                    ReceiveRemoteUpdate(socket, root, checkOnly: false);
                    break;
                case "quick_launch_steam_req":
                    ReceiveSteamLibrary(socket, root);
                    break;
                case "quick_launch_apps_sync":
                {
                    QuickLaunchAppsSyncReceived?.Invoke();
                    break;
                }
                case "quick_launch_browse_req":
                {
                    var args = new QuickLaunchBrowseRequestEventArgs
                    {
                        RequestId = root.TryGetProperty("requestId", out var rid) &&
                                    rid.ValueKind == JsonValueKind.String
                            ? rid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterDeviceId = root.TryGetProperty("requesterDeviceId", out var rdid) &&
                                            rdid.ValueKind == JsonValueKind.String
                            ? rdid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterUserId = root.TryGetProperty("requesterUserId", out var ruid) &&
                                          ruid.ValueKind == JsonValueKind.String
                            ? ruid.GetString() ?? string.Empty
                            : string.Empty,
                        Path = root.TryGetProperty("path", out var p) && p.ValueKind == JsonValueKind.String
                            ? p.GetString() ?? string.Empty
                            : string.Empty
                    };
                    QuickLaunchBrowseRequestReceived?.Invoke(args);
                    break;
                }
                case "quick_launch_browse_res":
                {
                    var res = root.Deserialize<QuickLaunchBrowseResult>(JsonOpts);
                    if (res != null)
                    {
                        QuickLaunchBrowseResponseReceived?.Invoke(res);
                    }

                    break;
                }
                case "quick_launch_validate_req":
                {
                    var args = new QuickLaunchValidateRequestEventArgs
                    {
                        RequestId = root.TryGetProperty("requestId", out var rid) &&
                                    rid.ValueKind == JsonValueKind.String
                            ? rid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterDeviceId = root.TryGetProperty("requesterDeviceId", out var rdid) &&
                                            rdid.ValueKind == JsonValueKind.String
                            ? rdid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterUserId = root.TryGetProperty("requesterUserId", out var ruid) &&
                                          ruid.ValueKind == JsonValueKind.String
                            ? ruid.GetString() ?? string.Empty
                            : string.Empty,
                        Path = root.TryGetProperty("path", out var p) && p.ValueKind == JsonValueKind.String
                            ? p.GetString() ?? string.Empty
                            : string.Empty
                    };
                    QuickLaunchValidateRequestReceived?.Invoke(args);
                    break;
                }
                case "quick_launch_validate_res":
                {
                    var res = root.Deserialize<QuickLaunchValidateResult>(JsonOpts);
                    if (res != null)
                    {
                        QuickLaunchValidateResponseReceived?.Invoke(res);
                    }

                    break;
                }
                case "quick_launch_start_req":
                {
                    var args = new QuickLaunchStartRequestEventArgs
                    {
                        SteamMode = root.TryGetProperty("steamMode", out var mode) && mode.ValueKind == JsonValueKind.String
                            ? mode.GetString() : null,
                        SteamAction = root.TryGetProperty("steamAction", out var action) && action.ValueKind == JsonValueKind.String
                            ? action.GetString() : null,
                        RequestId = root.TryGetProperty("requestId", out var rid) &&
                                    rid.ValueKind == JsonValueKind.String
                            ? rid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterDeviceId = root.TryGetProperty("requesterDeviceId", out var rdid) &&
                                            rdid.ValueKind == JsonValueKind.String
                            ? rdid.GetString() ?? string.Empty
                            : string.Empty,
                        RequesterUserId = root.TryGetProperty("requesterUserId", out var ruid) &&
                                          ruid.ValueKind == JsonValueKind.String
                            ? ruid.GetString() ?? string.Empty
                            : string.Empty,
                        AppId = root.TryGetProperty("appId", out var aid) && aid.ValueKind == JsonValueKind.String
                            ? aid.GetString() ?? string.Empty
                            : string.Empty,
                        ExePath = root.TryGetProperty("exePath", out var ep) && ep.ValueKind == JsonValueKind.String
                            ? ep.GetString() ?? string.Empty
                            : string.Empty,
                        AppName = root.TryGetProperty("appName", out var an) && an.ValueKind == JsonValueKind.String
                            ? an.GetString() ?? string.Empty
                            : string.Empty
                    };
                    QuickLaunchStartRequestReceived?.Invoke(args);
                    break;
                }
                case "quick_launch_start_res":
                {
                    var res = root.Deserialize<QuickLaunchStartResponse>(JsonOpts);
                    if (res != null)
                    {
                        QuickLaunchStartResponseReceived?.Invoke(res);
                    }

                    break;
                }
                case "quick_launch_cancel":
                {
                    string rid = root.TryGetProperty("requestId", out var r) && r.ValueKind == JsonValueKind.String
                        ? r.GetString() ?? string.Empty
                        : string.Empty;
                    string rdid = root.TryGetProperty("requesterDeviceId", out var d) &&
                                  d.ValueKind == JsonValueKind.String
                        ? d.GetString() ?? string.Empty
                        : string.Empty;
                    QuickLaunchCancelReceived?.Invoke(rid, rdid);
                    break;
                }
                case "incoming_connect":
                {
                    var args = new IncomingConnectEventArgs
                    {
                        SessionId = root.GetProperty("sessionId").GetString() ?? string.Empty,
                        ClientDeviceId = root.GetProperty("clientDeviceId").GetString() ?? string.Empty,
                        ClientName = root.TryGetProperty("clientName", out var cn)
                            ? cn.GetString() ?? "Remote Peer"
                            : "Remote Peer",
                        ControllerUserId =
                            root.TryGetProperty("controllerUserId", out var cuid) &&
                            cuid.ValueKind == JsonValueKind.String
                                ? cuid.GetString()
                                : null,
                        ControllerUserName =
                            root.TryGetProperty("controllerUserName", out var cun) &&
                            cun.ValueKind == JsonValueKind.String
                                ? cun.GetString()
                                : null,
                        ControllerDeviceName =
                            root.TryGetProperty("controllerDeviceName", out var cdn) &&
                            cdn.ValueKind == JsonValueKind.String
                                ? cdn.GetString()
                                : null,
                        HostDisplayName =
                            root.TryGetProperty("hostDisplayName", out var hdn) && hdn.ValueKind == JsonValueKind.String
                                ? hdn.GetString()
                                : null,
                        ClientPublicKeyBase64 = root.GetProperty("clientPublicKey").GetString() ?? string.Empty,
                        EncryptionRequired = root.TryGetProperty("encryptionRequired", out var er) &&
                                             er.ValueKind == JsonValueKind.True,
                        RelayOnly = root.TryGetProperty("relayOnly", out var relayOnly) &&
                                    relayOnly.ValueKind == JsonValueKind.True,
                        EnableEncryption = !root.TryGetProperty("enableEncryption", out var ce) ||
                                           ce.ValueKind != JsonValueKind.False,
                        SameAccountVerified = root.TryGetProperty("sameAccountVerified", out var sav) &&
                                              sav.ValueKind == JsonValueKind.True,
                        SameAccountAuthSecret =
                            root.TryGetProperty("sameAccountAuthSecret", out var sas) &&
                            sas.ValueKind == JsonValueKind.String
                                ? sas.GetString()
                                : null,
                        FileTransferOnly = FileWorkspaceSignaling.IsRequested(root),
                        MultiplexedAudioOnly = root.TryGetProperty("requestedProfile", out var profile) &&
                            profile.ValueKind == JsonValueKind.Object &&
                            profile.TryGetProperty("audioMuxOnly", out var mux) && mux.ValueKind == JsonValueKind.True,
                        ViewOnlyRequested = root.TryGetProperty("viewOnlyRequested", out var vor) &&
                                            vor.ValueKind == JsonValueKind.True,
                        WebRtcRequested = root.TryGetProperty("webrtcRequested", out var wr) &&
                                          wr.ValueKind == JsonValueKind.True,
                        ExtendedDisplay = root.TryGetProperty("extendedDisplay", out var extDisp) &&
                                          extDisp.ValueKind == JsonValueKind.True,
                        ExtendedDisplaySpec = ParseExtendedDisplaySpec(root, "extendedDisplaySpec"),
                        CandidatesJson = root.TryGetProperty("candidates", out var cands) ? cands.GetRawText() : "[]",
                        ObservedClientIp = root.TryGetProperty("observedClientIp", out var oip)
                            ? oip.GetString() ?? string.Empty
                            : string.Empty,
                        StunHost = root.TryGetProperty("stunHost", out var sh) && sh.ValueKind == JsonValueKind.String
                            ? sh.GetString() ?? string.Empty
                            : AdvertisedStunHost,
                        StunPort = root.TryGetProperty("stunPort", out var sp) && sp.ValueKind == JsonValueKind.Number
                            ? (ushort)sp.GetInt32()
                            : AdvertisedStunPort
                    };
                    IncomingConnect?.Invoke(args);
                    break;
                }
                case "connect_challenge":
                {
                    var args = new ConnectChallengeEventArgs
                    {
                        ViewOnly = root.TryGetProperty("viewOnly", out var viewOnly) && viewOnly.ValueKind == JsonValueKind.True,
                        SessionId = root.GetProperty("sessionId").GetString() ?? string.Empty,
                        HostDeviceId = root.GetProperty("hostDeviceId").GetString() ?? string.Empty,
                        HostName = root.TryGetProperty("hostName", out var hn)
                            ? hn.GetString() ?? "Osmium Host"
                            : "Osmium Host",
                        ControllerUserName =
                            root.TryGetProperty("controllerUserName", out var cun) &&
                            cun.ValueKind == JsonValueKind.String
                                ? cun.GetString()
                                : null,
                        HostPublicKeyBase64 = root.GetProperty("hostPublicKey").GetString() ?? string.Empty,
                        HostChallengeNonceBase64 = root.GetProperty("hostChallengeNonce").GetString() ?? string.Empty,
                        BoundAuth = root.TryGetProperty("boundAuth", out var boundAuth) && boundAuth.ValueKind == JsonValueKind.True,
                        EncryptionRequired = root.TryGetProperty("encryptionRequired", out var er) &&
                                             er.ValueKind == JsonValueKind.True,
                        RelayOnly = root.TryGetProperty("relayOnly", out var relayOnly) &&
                                    relayOnly.ValueKind == JsonValueKind.True,
                        EnableEncryption = !root.TryGetProperty("enableEncryption", out var he) ||
                                           he.ValueKind != JsonValueKind.False,
                        SameAccountAuthSecret =
                            root.TryGetProperty("sameAccountAuthSecret", out var sas) &&
                            sas.ValueKind == JsonValueKind.String
                                ? sas.GetString()
                                : null,
                        StunHost = root.TryGetProperty("stunHost", out var sh) && sh.ValueKind == JsonValueKind.String
                            ? sh.GetString() ?? string.Empty
                            : AdvertisedStunHost,
                        StunPort = root.TryGetProperty("stunPort", out var up) && up.ValueKind == JsonValueKind.Number
                            ? (ushort)up.GetInt32()
                            : AdvertisedStunPort
                    };
                    ConnectChallengeReceived?.Invoke(args);
                    break;
                }
                case "connect_auth":
                {
                    var args = new ConnectAuthEventArgs
                    {
                        SessionId = root.GetProperty("sessionId").GetString() ?? string.Empty,
                        ClientDeviceId = root.GetProperty("clientDeviceId").GetString() ?? string.Empty,
                        AuthTagBase64 = root.GetProperty("authTag").GetString() ?? string.Empty,
                        BoundAuth = root.TryGetProperty("boundAuth", out var boundAuth) && boundAuth.ValueKind == JsonValueKind.True
                    };
                    ConnectAuthReceived?.Invoke(args);
                    break;
                }
                case "connect_auth_verified":
                {
                    var args = new ConnectAuthVerifiedEventArgs
                    {
                        SessionId = root.GetProperty("sessionId").GetString() ?? string.Empty,
                        HostDeviceId = root.GetProperty("hostDeviceId").GetString() ?? string.Empty,
                        WebRtc = root.TryGetProperty("webrtc", out var wr) && wr.ValueKind == JsonValueKind.True,
                        StunHost = root.TryGetProperty("stunHost", out var sh) && sh.ValueKind == JsonValueKind.String
                            ? sh.GetString() ?? string.Empty
                            : AdvertisedStunHost,
                        StunPort = root.TryGetProperty("stunPort", out var sp) && sp.ValueKind == JsonValueKind.Number
                            ? (ushort)sp.GetInt32()
                            : AdvertisedStunPort
                    };
                    ConnectAuthVerified?.Invoke(args);
                    break;
                }
                case "webrtc_offer":
                {
                    var args = new WebRtcSdpEventArgs
                    {
                        SessionId = root.TryGetProperty("sessionId", out var sid) &&
                                    sid.ValueKind == JsonValueKind.String
                            ? sid.GetString() ?? string.Empty
                            : string.Empty,
                        FromDeviceId = root.TryGetProperty("fromDeviceId", out var fid) &&
                                       fid.ValueKind == JsonValueKind.String
                            ? fid.GetString() ?? string.Empty
                            : string.Empty,
                        Sdp = root.TryGetProperty("sdp", out var sdp) && sdp.ValueKind == JsonValueKind.String
                            ? sdp.GetString() ?? string.Empty
                            : string.Empty
                    };
                    WebRtcOfferReceived?.Invoke(args);
                    break;
                }
                case "webrtc_answer":
                {
                    var args = new WebRtcSdpEventArgs
                    {
                        SessionId = root.TryGetProperty("sessionId", out var sid) &&
                                    sid.ValueKind == JsonValueKind.String
                            ? sid.GetString() ?? string.Empty
                            : string.Empty,
                        FromDeviceId = root.TryGetProperty("fromDeviceId", out var fid) &&
                                       fid.ValueKind == JsonValueKind.String
                            ? fid.GetString() ?? string.Empty
                            : string.Empty,
                        Sdp = root.TryGetProperty("sdp", out var sdp) && sdp.ValueKind == JsonValueKind.String
                            ? sdp.GetString() ?? string.Empty
                            : string.Empty
                    };
                    WebRtcAnswerReceived?.Invoke(args);
                    break;
                }
                case "webrtc_ice":
                {
                    var args = new WebRtcIceEventArgs
                    {
                        SessionId = root.TryGetProperty("sessionId", out var sid) &&
                                    sid.ValueKind == JsonValueKind.String
                            ? sid.GetString() ?? string.Empty
                            : string.Empty,
                        FromDeviceId = root.TryGetProperty("fromDeviceId", out var fid) &&
                                       fid.ValueKind == JsonValueKind.String
                            ? fid.GetString() ?? string.Empty
                            : string.Empty,
                        Candidate = root.TryGetProperty("candidate", out var cand) &&
                                    cand.ValueKind == JsonValueKind.String
                            ? cand.GetString() ?? string.Empty
                            : string.Empty,
                        SdpMid = root.TryGetProperty("sdpMid", out var mid) && mid.ValueKind == JsonValueKind.String
                            ? mid.GetString()
                            : null,
                        SdpMLineIndex = root.TryGetProperty("sdpMLineIndex", out var idx) &&
                                        idx.ValueKind == JsonValueKind.Number
                            ? idx.GetInt32()
                            : 0
                    };
                    WebRtcIceReceived?.Invoke(args);
                    break;
                }
                case "bridge_ready":
                {
                    var args = new BridgeReadyEventArgs
                    {
                        SessionId = root.GetProperty("sessionId").GetString() ?? string.Empty,
                        PeerDeviceId = root.TryGetProperty("peerDeviceId", out var pid)
                            ? pid.GetString() ?? string.Empty
                            : string.Empty,
                        CandidatesJson = root.TryGetProperty("candidates", out var cands) ? cands.GetRawText() : "[]",
                        AudioCandidatesJson = root.TryGetProperty("audioCandidates", out var acands)
                            ? acands.GetRawText()
                            : "[]",
                        StunHost = root.TryGetProperty("stunHost", out var sh) && sh.ValueKind == JsonValueKind.String
                            ? sh.GetString() ?? string.Empty
                            : AdvertisedStunHost,
                        StunPort = root.TryGetProperty("stunPort", out var up) && up.ValueKind == JsonValueKind.Number
                            ? (ushort)up.GetInt32()
                            : AdvertisedStunPort,
                        RelayToken = root.TryGetProperty("relayToken", out var rt) &&
                                     rt.ValueKind == JsonValueKind.String
                            ? rt.GetString() ?? string.Empty
                            : string.Empty,
                        RelayPath = root.TryGetProperty("relayPath", out var rp) && rp.ValueKind == JsonValueKind.String
                            ? rp.GetString() ?? "/relay"
                            : "/relay",
                        AudioRelayToken = root.TryGetProperty("audioRelayToken", out var art) &&
                                          art.ValueKind == JsonValueKind.String
                            ? art.GetString() ?? string.Empty
                            : string.Empty,
                        AudioRelayPath = root.TryGetProperty("audioRelayPath", out var arp) &&
                                         arp.ValueKind == JsonValueKind.String
                            ? arp.GetString() ?? "/relay-audio"
                            : "/relay-audio",
                        SeparateAudioNegotiated = root.TryGetProperty("transportCaps", out var caps) &&
                            caps.ValueKind == JsonValueKind.Array &&
                            caps.EnumerateArray().Any(cap => cap.ValueKind == JsonValueKind.String &&
                                cap.GetString() == "audio-sep-v2"),
                        KcpEnabled =
                            root.TryGetProperty("kcpEnabled", out var ke) && ke.ValueKind == JsonValueKind.True,
                        P2pQualityHint = ParseP2pQualityHint(root),
                        SamePublicNetwork = root.TryGetProperty("samePublicNetwork", out var spn) &&
                                            spn.ValueKind == JsonValueKind.True,
                        PunchDelayMs = root.TryGetProperty("punchDelayMs", out var pd) &&
                                       pd.ValueKind == JsonValueKind.Number
                            ? Math.Clamp(pd.GetInt32(), 0, 300)
                            : 0
                    };
                    BridgeReady?.Invoke(args);
                    break;
                }
                case "extended_display_invite_reply":
                {
                    var args = new ExtendedDisplayInviteReplyEventArgs
                    {
                        InviteId = root.TryGetProperty("inviteId", out var invId) && invId.ValueKind == JsonValueKind.String
                            ? invId.GetString() ?? string.Empty
                            : string.Empty,
                        TargetDeviceId = root.TryGetProperty("targetDeviceId", out var tdid) && tdid.ValueKind == JsonValueKind.String
                            ? tdid.GetString() ?? string.Empty
                            : string.Empty,
                        TargetDeviceName = root.TryGetProperty("targetDeviceName", out var tdn) && tdn.ValueKind == JsonValueKind.String
                            ? tdn.GetString() ?? string.Empty
                            : string.Empty,
                        Accepted = root.TryGetProperty("accepted", out var acc) && acc.ValueKind == JsonValueKind.True,
                        Code = ReadCodeProperty(root, string.Empty),
                        Reason = root.TryGetProperty("reason", out var rsn) && rsn.ValueKind == JsonValueKind.String
                            ? rsn.GetString() ?? string.Empty
                            : string.Empty,
                        DisplaySpec = ParseExtendedDisplaySpec(root, "displaySpec")
                    };
                    if (!string.IsNullOrWhiteSpace(args.InviteId))
                    {
                        ExtendedDisplayInviteReplyReceived?.Invoke(args);
                    }

                    break;
                }
                case "relay_auth_result":
                {
                    var key = (root.GetProperty("sessionId").GetString()?.ToUpperInvariant() ?? string.Empty,
                        root.GetProperty("channel").GetString() ?? string.Empty,
                        root.GetProperty("routeId").GetString() ?? string.Empty);
                    if (_relayProofChecks.TryGetValue(key, out var check))
                        check.TrySetResult(root.TryGetProperty("ok", out var accepted) &&
                                           accepted.ValueKind == JsonValueKind.True);
                    break;
                }
                case "relay_quota":
                {
                    SetRelayBitrate(root.GetProperty("sessionId").GetString() ?? "",
                        root.GetProperty("routeId").GetString() ?? "", root.GetProperty("bitrateKbps").GetInt32(),
                        false);
                    break;
                }
                case "relay_queue":
                {
                    string sid = root.GetProperty("sessionId").GetString()?.ToUpperInvariant() ?? "";
                    string channel = root.GetProperty("channel").GetString() ?? "";
                    int position = root.GetProperty("position").GetInt32();
                    int total = root.GetProperty("total").GetInt32();
                    if (sid.Length != 32 || channel is not ("video" or "audio") ||
                        position < 1 || total < position || total > 1000) break;
                    if (!HoldRelayChannel(sid, channel)) break;
                    long now = Environment.TickCount64;
                    foreach (var entry in _relayQueues)
                        if (now - entry.Value.Received >= 135_000)
                            _relayQueues.TryRemove(entry.Key, out _);
                    var status = new RelayQueueStatus(sid, channel, position, total);
                    if (_relayQueues.Count < 512) _relayQueues[(sid, channel)] = (status, now);
                    RelayQueueUpdated?.Invoke(status);
                    break;
                }
                case "relay_path_probe":
                    _ = ReplyToRelayPathProbeAsync(root.Clone(), _ws);
                    break;
                case "relay_switch_commit":
                    RelaySwitchCommit?.Invoke(root.GetProperty("sessionId").GetString() ?? "",
                        root.GetProperty("channel").GetString() ?? "", root.GetProperty("routeId").GetString() ?? "");
                    break;
                case "relay_diagnosis_request":
                    if (root.TryGetProperty("sessionId", out var diagnosisSession) &&
                        diagnosisSession.ValueKind == JsonValueKind.String &&
                        root.TryGetProperty("channel", out var diagnosisChannel) &&
                        diagnosisChannel.ValueKind == JsonValueKind.String &&
                        root.TryGetProperty("routeId", out var diagnosisRoute) &&
                        diagnosisRoute.ValueKind == JsonValueKind.String)
                    {
                        _ = ReplyToRelayDiagnosisAsync(diagnosisSession.GetString()!, diagnosisChannel.GetString()!,
                            diagnosisRoute.GetString()!);
                    }
                    break;
                case "relay_fallback":
                {
                    var args = new RelayFallbackEventArgs
                    {
                        RouteId = root.TryGetProperty("routeId", out var route) &&
                                  route.ValueKind == JsonValueKind.String
                            ? route.GetString() ?? string.Empty
                            : string.Empty,
                        Unavailable = root.TryGetProperty("unavailable", out var unavailable) &&
                                      unavailable.ValueKind == JsonValueKind.True,
                        Replacement = root.TryGetProperty("replacement", out var replacement) &&
                                      replacement.ValueKind == JsonValueKind.True,
                        InitialBitrateKbps = root.TryGetProperty("bitrateKbps", out var initialBitrate) &&
                                             initialBitrate.TryGetInt32(out var initialKbps) ? initialKbps : 0,
                        SessionId = root.TryGetProperty("sessionId", out var rsid) &&
                                    rsid.ValueKind == JsonValueKind.String
                            ? rsid.GetString() ?? string.Empty
                            : string.Empty,
                        Channel = root.TryGetProperty("channel", out var rch) &&
                                  rch.ValueKind == JsonValueKind.String
                            ? rch.GetString() ?? "video"
                            : "video",
                        Node = root.TryGetProperty("relayNode", out var node) ? ParseRelayNode(node) : null,
                        RelayToken = root.TryGetProperty("relayToken", out var rtok) &&
                                     rtok.ValueKind == JsonValueKind.String
                            ? rtok.GetString() ?? string.Empty
                            : string.Empty,
                        RelayPath = root.TryGetProperty("relayPath", out var rpath) &&
                                    rpath.ValueKind == JsonValueKind.String
                            ? rpath.GetString() ?? "/relay"
                            : "/relay",
                        AudioRelayToken = root.TryGetProperty("audioRelayToken", out var ratok) &&
                                          ratok.ValueKind == JsonValueKind.String
                            ? ratok.GetString() ?? string.Empty
                            : string.Empty,
                        AudioRelayPath = root.TryGetProperty("audioRelayPath", out var rapath) &&
                                         rapath.ValueKind == JsonValueKind.String
                            ? rapath.GetString() ?? "/relay-audio"
                            : "/relay-audio",
                        FromDeviceId = root.TryGetProperty("fromDeviceId", out var rfid) &&
                                       rfid.ValueKind == JsonValueKind.String
                            ? rfid.GetString() ?? string.Empty
                            : string.Empty
                    };
                    if (!args.Replacement && (!string.IsNullOrEmpty(args.RouteId) || args.Unavailable))
                    {
                        if (args.Unavailable) ReleaseRelayChannel(args.SessionId, args.Channel);
                        else if (!HoldRelayChannel(args.SessionId, args.Channel))
                        {
                            RelayFallbackReceived?.Invoke(new RelayFallbackEventArgs
                                { SessionId = args.SessionId, Channel = args.Channel, Unavailable = true });
                            break;
                        }
                        else if (args.Channel == "video" && root.TryGetProperty("bitrateKbps", out var bitrate) &&
                                 bitrate.TryGetInt32(out int kbps))
                        {
                            SetRelayBitrate(args.SessionId, args.RouteId, kbps, true);
                        }

                        _relayQueues.TryRemove((args.SessionId.ToUpperInvariant(), args.Channel), out _);
                        long received = Environment.TickCount64;
                        foreach (var entry in _recentRelayRoutes)
                            if (received - entry.Value.Received >= 60_000)
                                _recentRelayRoutes.TryRemove(entry.Key, out _);
                        if (_recentRelayRoutes.Count < 512)
                            _recentRelayRoutes[(args.SessionId.ToUpperInvariant(), args.Channel)] = (args, received);
                    }

                    RelayFallbackReceived?.Invoke(args);
                    break;
                }
                case "session_established":
                {
                    var args = new SessionEstablishedEventArgs
                    {
                        SessionId = root.TryGetProperty("sessionId", out var esid) &&
                                    esid.ValueKind == JsonValueKind.String
                            ? esid.GetString() ?? string.Empty
                            : string.Empty,
                        StartedAtUnixMs = root.TryGetProperty("startedAt", out var esa) &&
                                          esa.ValueKind == JsonValueKind.Number
                            ? esa.GetInt64()
                            : 0,
                        ClientDeviceId = root.TryGetProperty("clientDeviceId", out var ecid) &&
                                         ecid.ValueKind == JsonValueKind.String
                            ? ecid.GetString() ?? string.Empty
                            : string.Empty,
                        HostDeviceId = root.TryGetProperty("hostDeviceId", out var ehid) &&
                                       ehid.ValueKind == JsonValueKind.String
                            ? ehid.GetString() ?? string.Empty
                            : string.Empty
                    };
                    if (_pendingSessionEnds.ContainsKey(args.SessionId)) break;
                    _liveSessions[args.SessionId] = ((_serverUrl, _deviceId), true);
                    SessionEstablishedReceived?.Invoke(args);
                    break;
                }
                case "connect_reject":
                {
                    string code = ReadCodeProperty(root, "REJECTED");
                    int cooldownMs = root.TryGetProperty("remainingMs", out var rm) &&
                                     rm.ValueKind == JsonValueKind.Number
                        ? Math.Max(0, rm.GetInt32())
                        : (root.TryGetProperty("cooldownMs", out var cm) && cm.ValueKind == JsonValueKind.Number
                            ? Math.Max(0, cm.GetInt32())
                            : 0);
                    if (cooldownMs > 0)
                    {
                        ConnectCooldownUpdated?.Invoke(cooldownMs, code);
                    }

                    AccountChallengeInfo? challenge = null;
                    if (root.TryGetProperty("challenge", out var chEl) && chEl.ValueKind == JsonValueKind.Object)
                    {
                        challenge = chEl.Deserialize<AccountChallengeInfo>(JsonOpts);
                    }

                    ConnectRejected?.Invoke(new ConnectRejectEventArgs
                    {
                        SessionId = root.GetProperty("sessionId").GetString() ?? string.Empty,
                        Code = code,
                        Reason = root.TryGetProperty("reason", out var r) && r.ValueKind == JsonValueKind.String
                            ? r.GetString() ?? string.Empty
                            : string.Empty,
                        CooldownMs = cooldownMs,
                        Challenge = challenge
                    });
                    break;
                }
                case "session_end":
                {
                    string sid = root.TryGetProperty("sessionId", out var s) && s.ValueKind == JsonValueKind.String
                        ? s.GetString() ?? string.Empty
                        : string.Empty;
                    string fromId =
                        root.TryGetProperty("fromDeviceId", out var f) && f.ValueKind == JsonValueKind.String
                            ? f.GetString() ?? string.Empty
                            : string.Empty;
                    string reason = root.TryGetProperty("reason", out var r) && r.ValueKind == JsonValueKind.String
                        ? r.GetString() ?? "Peer ended session"
                        : "Peer ended session";
                    bool peerOffline = root.TryGetProperty("peerOffline", out var po) && po.ValueKind == JsonValueKind.True;
                    if (peerOffline) reason = PeerOfflineReason;
                    else if (reason == PeerOfflineReason) reason = "Peer ended session";

                    int cooldownMs = root.TryGetProperty("remainingMs", out var rm) &&
                                     rm.ValueKind == JsonValueKind.Number
                        ? Math.Max(0, rm.GetInt32())
                        : (root.TryGetProperty("cooldownMs", out var cm) && cm.ValueKind == JsonValueKind.Number
                            ? Math.Max(0, cm.GetInt32())
                            : 0);
                    if (cooldownMs > 0)
                    {
                        ConnectCooldownUpdated?.Invoke(cooldownMs, "SESSION_ENDED");
                    }

                    // A signaling drop can leave direct media running. Its owner retires the
                    // heartbeat entry when the transport actually ends.
                    if (!peerOffline)
                    {
                        ForgetLiveSession(sid);
                        _pendingSessionEnds.TryRemove(sid, out _);
                    }
                    _relayQueues.TryRemove((sid.ToUpperInvariant(), "video"), out _);
                    _relayQueues.TryRemove((sid.ToUpperInvariant(), "audio"), out _);
                    ReleaseRelayChannel(sid);
                    SessionEnded?.Invoke(sid, fromId, reason);
                    break;
                }
                case "session_end_ack":
                    if (root.TryGetProperty("sessionId", out var endedId) && endedId.ValueKind == JsonValueKind.String &&
                        endedId.GetString() is { } endedSessionId)
                        _pendingSessionEnds.TryRemove(endedSessionId, out _);
                    break;
                case "error":
                {
                    string code = ReadCodeProperty(root, OsmiumErrorCode.InternalError.ToString());
                    string msg = root.TryGetProperty("message", out var m) && m.ValueKind == JsonValueKind.String
                        ? m.GetString() ?? string.Empty
                        : string.Empty;
                    string sid = root.TryGetProperty("sessionId", out var s) && s.ValueKind == JsonValueKind.String
                        ? s.GetString() ?? string.Empty
                        : string.Empty;
                    if (!string.IsNullOrEmpty(sid))
                    {
                        ConnectRejected?.Invoke(new ConnectRejectEventArgs
                            { SessionId = sid, Code = code, Reason = msg });
                    }
                    else if (_registerInFlight &&
                             s.ValueKind is JsonValueKind.Null or JsonValueKind.Undefined or JsonValueKind.String)
                    {
                        // Registration errors have no session ID. Keep untrusted
                        // server-provided text out of registration diagnostics.
                        int registrationCode = int.TryParse(code, out int value) && value is >= 1000 and <= 9999
                            ? value : 0;
                        FinishRegistration(socket, "rejected", registrationCode, ReadRegistrationDelay(root));
                    }

                    SignalingErrorReceived?.Invoke(code, msg);
                    break;
                }
            }
        }
        catch (Exception ex)
        {
            _log.Warn($"Failed to parse signaling message: {ex.Message}");
        }
    }

    private static RelayNodeInfo? ParseRelayNode(JsonElement node)
    {
        if (node.ValueKind != JsonValueKind.Object) return null;

        string Read(string key) => node.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString()?.Trim() ?? string.Empty
            : string.Empty;

        string location = string.Join(" · ", new[] { Read("region"), Read("city") }
            .Where(part => part.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase));
        if (location.Length == 0) location = Read("country");

        return new RelayNodeInfo(Read("label"), location, Read("isp"), Read("address"));
    }

    private TaskCompletionSource<bool>? BeginPendingPong(HttpsSignalChannel ws)
    {
        var tcs = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (_heartbeatLock)
        {
            if (ws != _ws) return null;
            _pendingPong?.TrySetResult(false);
            _pendingPong = tcs;
        }

        return tcs;
    }

    private void CompletePendingPong(bool alive)
    {
        TaskCompletionSource<bool>? tcs;
        lock (_heartbeatLock)
        {
            tcs = _pendingPong;
            _pendingPong = null;
        }

        tcs?.TrySetResult(alive);
    }

    private void ClearPendingPong(TaskCompletionSource<bool> expected)
    {
        lock (_heartbeatLock)
        {
            if (ReferenceEquals(_pendingPong, expected))
            {
                _pendingPong = null;
            }
        }
    }

    private void MarkHeartbeatAlive(HttpsSignalChannel socket)
    {
        lock (_heartbeatLock)
        {
            if (socket != _ws || !_isTransportRegistered) return;
            Interlocked.Exchange(ref _consecutiveFailures, 0);
            CompletePendingPong(true);
        }

        if (_isTransportRegistered && State != SignalingConnectionState.Connected)
        {
            LastError = string.Empty;
            SetState(SignalingConnectionState.Connected, $"Connected ({ObservedPublicIp})");
        }
    }

    private int RecordFailure(SignalingConnectionState offlineState, string detail)
    {
        int failures = Interlocked.Increment(ref _consecutiveFailures);
        if (failures >= OfflineFailureThreshold)
        {
            SetState(offlineState, detail);
        }

        return failures;
    }

    private void OnNetworkAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs e)
    {
        if (e.IsAvailable)
        {
            NotifyNetworkRecovered();
        }
    }

    private void OnNetworkAddressChanged(object? sender, EventArgs e)
    {
        NotifyNetworkRecovered();
        if (_isTransportRegistered && Volatile.Read(ref _disposed) == 0)
        {
            _ = _routeIpv4.RefreshAsync(reconnect: true);
            NetworkAddressUpdated?.Invoke();
        }
    }

    private void NotifyNetworkRecovered()
    {
        if (Volatile.Read(ref _disposed) != 0) return;

        CancellationTokenSource? delayWake = null;
        CancellationTokenSource? connectWake = null;
        CancellationTokenSource? heartbeatWake = null;

        lock (_wakeLock)
        {
            delayWake = _reconnectDelayWakeCts;
            if (!_isTransportRegistered)
            {
                long startedTick = _activeConnectStartedTickMs;
                if (_activeConnectWakeCts != null &&
                    startedTick > 0 &&
                    Environment.TickCount64 - startedTick >= StaleConnectAbortMinAgeMs)
                {
                    connectWake = _activeConnectWakeCts;
                }
            }
            else
            {
                heartbeatWake = _heartbeatWakeCts;
            }
        }

        try
        {
            delayWake?.Cancel();
        }
        catch
        {
        }

        try
        {
            connectWake?.Cancel();
        }
        catch
        {
        }

        try
        {
            heartbeatWake?.Cancel();
        }
        catch
        {
        }
    }

    private async Task DelayWithWakeAsync(TimeSpan delay, bool isHeartbeatWait, CancellationToken ct)
    {
        using var wakeCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        lock (_wakeLock)
        {
            if (isHeartbeatWait)
                _heartbeatWakeCts = wakeCts;
            else
                _reconnectDelayWakeCts = wakeCts;
        }

        try
        {
            await Task.Delay(delay, wakeCts.Token);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
        }
        finally
        {
            lock (_wakeLock)
            {
                if (isHeartbeatWait && ReferenceEquals(_heartbeatWakeCts, wakeCts))
                    _heartbeatWakeCts = null;
                else if (!isHeartbeatWait && ReferenceEquals(_reconnectDelayWakeCts, wakeCts))
                    _reconnectDelayWakeCts = null;
            }
        }
    }

    private async Task RunHeartbeatLoopAsync(
        HttpsSignalChannel ws,
        TaskCompletionSource<bool> registerTcs,
        Action markHeartbeatAbort,
        CancellationToken ct)
    {
        if (!await registerTcs.Task.WaitAsync(ct)) return;

        bool firstTick = true;
        while (!ct.IsCancellationRequested)
        {
            TimeSpan waitDelay = firstTick || Volatile.Read(ref _consecutiveFailures) == 0
                ? (_liveSessions.IsEmpty ? HeartbeatInterval : TimeSpan.FromSeconds(10))
                : HeartbeatRetryDelay;
            firstTick = false;

            await DelayWithWakeAsync(waitDelay, isHeartbeatWait: true, ct);
            if (ct.IsCancellationRequested) break;

            var pongTcs = BeginPendingPong(ws);
            if (pongTcs == null) return;
            bool sent;
            try
            {
                int prevRtt = Volatile.Read(ref _lastSignalingRttMs);
                await FlushSessionEndsAsync(ws);
                sent = await SendJsonAsync(ws,
                    new { type = "ping", clientTs = Environment.TickCount64, rttMs = prevRtt, sessionIds = GetLiveSessionIds() }, ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                ClearPendingPong(pongTcs);
                throw;
            }
            catch (Exception ex)
            {
                ClearPendingPong(pongTcs);
                sent = false;
                _log.Warn($"Signaling heartbeat send failed: {ex.Message}");
            }

            bool alive = false;
            if (sent)
            {
                using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeoutCts.CancelAfter(HeartbeatTimeout);
                try
                {
                    alive = await pongTcs.Task.WaitAsync(timeoutCts.Token);
                }
                catch (OperationCanceledException) when (!ct.IsCancellationRequested)
                {
                    alive = false;
                }
                finally
                {
                    ClearPendingPong(pongTcs);
                }
            }

            if (alive)
            {
                MarkHeartbeatAlive(ws);
                continue;
            }

            int failures = RecordFailure(SignalingConnectionState.Error, "Signaling heartbeat timeout");
            _log.Warn($"Signaling heartbeat missed ({failures}/{OfflineFailureThreshold})");

            if (!sent || failures >= OfflineFailureThreshold - 1)
            {
                markHeartbeatAbort();
                try
                {
                    ws.Abort();
                }
                catch
                {
                }

                return;
            }
        }
    }

    private async Task RunLoopAsync(CancellationTokenSource loopCts)
    {
        using var ownedCts = loopCts;
        CancellationToken ct = ownedCts.Token;

        while (!ct.IsCancellationRequested)
        {
            int heartbeatAborted = 0;
            HttpsSignalChannel? activeWs = null;
            Registration? registration = null;

            try
            {
                if (State == SignalingConnectionState.Disconnected &&
                    Volatile.Read(ref _consecutiveFailures) < OfflineFailureThreshold)
                {
                    SetState(SignalingConnectionState.Connecting, $"Connecting to {_serverUrl}");
                }

                var serverUri = new Uri(_serverUrl);
                if (IPAddress.TryParse(serverUri.DnsSafeHost, out var literalIp) &&
                    literalIp.AddressFamily == AddressFamily.InterNetworkV6)
                {
                    throw new NotSupportedException("Signaling server only supports IPv4.");
                }

                _ = _routeIpv4.RefreshAsync(reconnect: true);
                using var ipv4Handler = new SocketsHttpHandler
                {
                    AllowAutoRedirect = false,
                    UseCookies = false,
                    Proxy = LocalProxyPolicy.Instance,
                    ConnectCallback = async (context, token) =>
                    {
                        string host = context.DnsEndPoint.Host;
                        int port = context.DnsEndPoint.Port;
                        IPAddress[] addresses;
                        if (IPAddress.TryParse(host, out var parsed))
                        {
                            if (parsed.AddressFamily != AddressFamily.InterNetwork)
                            {
                                throw new NotSupportedException("Signaling server only supports IPv4.");
                            }

                            addresses = [parsed];
                        }
                        else
                        {
                            addresses = await Dns.GetHostAddressesAsync(host, AddressFamily.InterNetwork, token);
                            if (addresses.Length == 0)
                            {
                                throw new SocketException((int)SocketError.HostNotFound);
                            }
                        }

                        var socket = await StaggeredTcpConnect.ConnectAsync(addresses, port,
                            () => new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp)
                            {
                                NoDelay = true
                            }, token);
                        ResolvedServerIp = ((IPEndPoint?)socket.RemoteEndPoint)?.Address.ToString() ?? string.Empty;
                        return new NetworkStream(socket, ownsSocket: true);
                    }
                };
                using var invoker = new HttpMessageInvoker(ipv4Handler);
                using var ws = new HttpsSignalChannel(serverUri, invoker);
                activeWs = ws;
                using var connectWakeCts = new CancellationTokenSource();
                using var connectCts = CancellationTokenSource.CreateLinkedTokenSource(ct, connectWakeCts.Token);
                connectCts.CancelAfter(ConnectTimeout);

                lock (_wakeLock)
                {
                    _activeConnectWakeCts = connectWakeCts;
                    _activeConnectStartedTickMs = Environment.TickCount64;
                }

                try
                {
                    await ws.ConnectAsync(connectCts.Token);
                }
                catch (OperationCanceledException) when (!ct.IsCancellationRequested &&
                                                         connectWakeCts.IsCancellationRequested)
                {
                    continue;
                }
                finally
                {
                    lock (_wakeLock)
                    {
                        if (ReferenceEquals(_activeConnectWakeCts, connectWakeCts))
                        {
                            _activeConnectWakeCts = null;
                            _activeConnectStartedTickMs = 0;
                        }
                    }
                }

                TaskCompletionSource<bool> registerTcs;
                lock (_heartbeatLock)
                {
                    if (ct.IsCancellationRequested || loopCts != _loopCts) break;
                    _ws = ws;
                    _isTransportRegistered = false;
                    _authenticatedLogin = null;
                    _registerInFlight = true;
                    registration = _registration = new Registration(ws);
                    registerTcs = registration.Begin();
                }
                // A stalled HTTP POST shares the same deadline as its reply.
                _ = WatchRegistrationAsync(ws, registerTcs);
                if (!await SendRegistrationAsync(ws, ct))
                {
                    FinishRegistration(ws, "send-failed", expected: registerTcs);
                    throw new IOException("Failed to send register payload");
                }

                using var pingCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                var pingTask = Task.Run(
                    () => RunHeartbeatLoopAsync(ws, registerTcs, () => Volatile.Write(ref heartbeatAborted, 1),
                        pingCts.Token),
                    pingCts.Token);

                try
                {
                    await ReceiveLoopAsync(ws, ct);
                }
                finally
                {
                    pingCts.Cancel();
                    try
                    {
                        await pingTask;
                    }
                    catch
                    {
                    }
                }

                if (!ct.IsCancellationRequested && Volatile.Read(ref heartbeatAborted) == 0 &&
                    registration.Failure == null)
                {
                    int failures = RecordFailure(SignalingConnectionState.Disconnected, "Signaling connection closed");
                    _log.Warn($"Signaling connection closed ({failures}/{OfflineFailureThreshold})");
                }
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                if (ct.IsCancellationRequested) break;

                if (Volatile.Read(ref heartbeatAborted) == 0 && registration?.Failure == null)
                {
                    LastError = ex.Message;
                    int failures = RecordFailure(SignalingConnectionState.Error, ex.Message);
                    _log.Warn($"Signaling connection error ({failures}/{OfflineFailureThreshold}): {ex.Message}");
                }
            }
            finally
            {
                lock (_heartbeatLock)
                {
                    if (activeWs != null && ReferenceEquals(_ws, activeWs))
                    {
                        _ws = null;
                        ClearTransportState();
                    }
                }
            }

            if (ct.IsCancellationRequested || loopCts != _loopCts) break;

            if (registration?.Failure is { } failure)
            {
                LastError = failure;
                RecordFailure(SignalingConnectionState.Error, failure);
                // A network notification must not bypass server cooldowns.
                try { await Task.Delay(registration.RetryMs, ct); }
                catch (OperationCanceledException) when (ct.IsCancellationRequested) { break; }
                continue;
            }

            bool immediateRetry = Volatile.Read(ref heartbeatAborted) != 0 &&
                                  Volatile.Read(ref _consecutiveFailures) < OfflineFailureThreshold;
            if (!immediateRetry)
            {
                TimeSpan delay = Volatile.Read(ref _consecutiveFailures) < OfflineFailureThreshold
                    ? HeartbeatRetryDelay
                    : ReconnectDelay;
                try
                {
                    await DelayWithWakeAsync(delay, isHeartbeatWait: false, ct);
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    break;
                }
            }
        }
    }

    private void SetState(SignalingConnectionState state, string detail)
    {
        bool changed;
        lock (_stateLock)
        {
            changed = State != state;
            State = state;
        }

        if (changed)
        {
            StateChanged?.Invoke(state, detail);
        }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;

        NetworkChange.NetworkAvailabilityChanged -= OnNetworkAvailabilityChanged;
        NetworkChange.NetworkAddressChanged -= OnNetworkAddressChanged;
        Stop();
        _installation.Dispose();
        _sendLock.Dispose();
    }
}
