import 'dart:convert';

const directAttemptMs = 1800;

// Only consider an early relay after a full direct attempt. The second native
// attempt expands public IPv4 ports, which does not help a LAN-only peer list.
// A public mapping on the phone can still let the host initiate the connection.
bool preferRelayBeforeRetry({
  required bool automatic,
  required bool samePublicNetwork,
  required String localCandidates,
  required String peerCandidates,
  Map<String, int>? firstPunch,
}) {
  if (!automatic || samePublicNetwork) return false;
  const localOnly = {'lan4', 'loopback'};
  final peer = _candidateTypes(peerCandidates);
  final local = _candidateTypes(localCandidates);
  if (local.isEmpty || peer.isEmpty) return false;
  // Native code can prove that round one ran to its full deadline, saw
  // neither IPv6 traffic nor a valid peer packet, and has no new port sweep
  // for round two. Older engines, unknown paths and partial replies retry.
  if (firstPunch?['silentRepeat'] == 1) {
    const supported = {...localOnly, 'nat-sh', 'srflx', 'pub6-optin'};
    bool exhausted(Set<String> types) =>
        types.contains('nat-sh') &&
        types.contains('pub6-optin') &&
        types.every(supported.contains);
    if (exhausted(peer) && exhausted(local)) return true;
  }
  if (!peer.every(localOnly.contains)) return false;
  if (local.every(localOnly.contains)) return true;
  // nat-shp (port preserving), predictable NAT, VPN, public IPv4/IPv6
  // and unknown future candidate types retain the normal retry.
  return local.contains('nat-sh') &&
      local.every(
        (t) => localOnly.contains(t) || t == 'nat-sh' || t == 'srflx',
      );
}

Set<String> _candidateTypes(String json) {
  try {
    final entries = jsonDecode(json);
    if (entries is! List) return {};
    final types = <String>{};
    for (final entry in entries) {
      if (entry is! Map || entry['type'] is! String) return {};
      types.add(entry['type'] as String);
    }
    return types;
  } on FormatException {
    return {};
  }
}

// Spend part of the existing second attempt on relay allocation, leaving the
// original offer live for normal fallback if it arrives during the retry.
Future<int> remainingDirectRetryMs(Future<bool> available) async {
  const limit = Duration(milliseconds: 800);
  final clock = Stopwatch()..start();
  if (await available.timeout(limit, onTimeout: () => false)) return 0;
  return directAttemptMs -
      clock.elapsedMilliseconds.clamp(0, limit.inMilliseconds);
}
