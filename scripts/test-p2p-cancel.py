"""Run with 64-bit Python on Windows after building the x64 Release engine.

    py -3 scripts/test-p2p-cancel.py [--stun] [path/to/OsmiumEngine.dll]

Peers use loopback. The relay is a local stub. With --stun, also run the
engine's network discovery against its public STUN servers with proxy bypass
off and on. Only candidate types and counts are printed.
"""

import argparse
import ctypes as ct
import ipaddress
import json
import socket
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from time import monotonic


DEFAULT_DLL = Path(__file__).resolve().parents[1] / "native/bin/x64/Release/OsmiumEngine.dll"
HOST = 2
RELAY = 4
I32 = ct.c_int32
HANDLE = ct.c_void_p
DATA = ct.POINTER(ct.c_uint8)
TEXT = ct.c_char_p
SEND = ct.CFUNCTYPE(I32, DATA, I32, I32)


def load_engine(path):
    # CDLL releases the GIL while the worker is inside ConnectPeerP2P.
    engine = ct.CDLL(str(path.resolve(strict=True)))
    engine.Osmium_CreateSessionTransport.argtypes = [
        TEXT, ct.c_uint16, I32, I32, ct.POINTER(HANDLE), TEXT, I32,
    ]
    engine.Osmium_CreateSessionTransport.restype = I32
    engine.Osmium_ConnectPeerP2P.argtypes = [
        HANDLE, DATA, I32, TEXT, I32, ct.POINTER(I32), TEXT, I32,
    ]
    engine.Osmium_ConnectPeerP2P.restype = I32
    engine.Osmium_EnableTransportRelay.argtypes = [HANDLE, DATA, I32, SEND, TEXT]
    engine.Osmium_EnableTransportRelay.restype = I32
    engine.Osmium_GetTransportRoute.argtypes = [HANDLE]
    engine.Osmium_GetTransportRoute.restype = I32
    engine.Osmium_CancelDirectProbe.argtypes = [HANDLE]
    engine.Osmium_CancelDirectProbe.restype = None
    engine.Osmium_DestroyTransport.argtypes = [HANDLE]
    engine.Osmium_DestroyTransport.restype = None
    return engine


def create_transport(engine, bypass=None):
    transport = HANDLE()
    local = ct.create_string_buffer(65536)
    if bypass is None:
        ok = engine.Osmium_CreateSessionTransport(
            None, 0, 1, 0, ct.byref(transport), local, len(local)
        )
    else:
        create = engine.Osmium_CreateSessionTransportWithPolicy
        create.argtypes = [TEXT, ct.c_uint16, I32, I32, I32, ct.POINTER(HANDLE), TEXT, I32]
        create.restype = I32
        started = monotonic()
        ok = create(b"stun.cloudflare.com", 3478, 0, 0, int(bypass), ct.byref(transport), local, len(local))
    if not ok or not transport:
        raise RuntimeError("Failed to create transport")
    if bypass is not None:
        try:
            candidates = json.loads(local.value)
            public = sum(c["type"] == "srflx" and ipaddress.ip_address(c["ip"]).is_global
                         for c in candidates)
            print(f"STUN bypass={bypass} elapsed={1000 * (monotonic() - started):.0f}ms "
                  f"public_mappings={public} types={[c['type'] for c in candidates]}")
        except Exception:
            engine.Osmium_DestroyTransport(transport)
            raise
    return transport, local.value


def check_direct(engine, bypass=None):
    peers = []
    token = (ct.c_uint8 * 16)(*range(16))
    try:
        for _ in range(2):
            peers.append(create_transport(engine, bypass))

        def connect(index):
            remote = json.loads(peers[1 - index][1])
            loopback = [c for c in remote if c["ip"] == "127.0.0.1" and c["type"] == "loopback"]
            handle = peers[index][0]
            status = engine.Osmium_ConnectPeerP2P(
                handle, token, index + 1, json.dumps(loopback).encode(), 1800, None, None, 0
            )
            return status, engine.Osmium_GetTransportRoute(handle)

        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(connect, (0, 1)))
        if results != [(1, 1), (1, 1)]:
            raise AssertionError(f"Expected direct loopback on both peers, got {results}")
        print("PASS: client and host connected directly on loopback")
    finally:
        for handle, _ in peers:
            engine.Osmium_DestroyTransport(handle)


def check_cancel(engine):
    token = (ct.c_uint8 * 16)(*range(16))
    send = SEND(lambda data, length, group: 1)  # Keep alive until transport destruction.
    transport, _ = create_transport(engine)

    def connect(port, timeout_ms):
        candidates = json.dumps([{"ip": "127.0.0.1", "port": port, "type": "loopback"}])
        return engine.Osmium_ConnectPeerP2P(
            transport, token, HOST, candidates.encode(), timeout_ms, None, None, 0
        )

    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as first:
            first.bind(("127.0.0.1", 0))
            started = monotonic()
            if connect(first.getsockname()[1], 600) or monotonic() - started < 0.5:
                raise AssertionError("Expected a normal first-attempt timeout")

            # A separate port guarantees the observed packet is from the retry.
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as retry:
                retry.bind(("127.0.0.1", 0))
                retry.settimeout(2)
                # Join the native call even on failure before touching its handle again.
                with ThreadPoolExecutor(max_workers=1) as pool:
                    probe = pool.submit(connect, retry.getsockname()[1], 5000)
                    retry.recv(1024)
                    if probe.done():
                        raise AssertionError("Retry ended before cancellation")
                    started = monotonic()
                    engine.Osmium_CancelDirectProbe(transport)
                    result = probe.result(timeout=1)
                    elapsed = monotonic() - started
                    if result != 0 or elapsed >= 1:
                        raise AssertionError(f"Cancellation returned {result} after {elapsed:.3f}s")

        if not engine.Osmium_EnableTransportRelay(transport, token, HOST, send, b"test"):
            raise AssertionError("Cannot reuse cancelled transport for relay")
        if engine.Osmium_GetTransportRoute(transport) != RELAY:
            raise AssertionError("Transport did not switch to relay")
        print(f"PASS: retry cancelled in {elapsed * 1000:.1f} ms, same transport switched to relay")
    finally:
        engine.Osmium_DestroyTransport(transport)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dll", nargs="?", type=Path, default=DEFAULT_DLL)
    parser.add_argument("--stun", action="store_true", help="also compare live STUN discovery with and without proxy bypass")
    args = parser.parse_args()
    engine = load_engine(args.dll)
    check_direct(engine)
    check_cancel(engine)
    if args.stun:
        baseline, _ = create_transport(engine, bypass=False)
        engine.Osmium_DestroyTransport(baseline)
        # The public probe and LAN loopback share the same bound UDP port.
        check_direct(engine, bypass=True)
