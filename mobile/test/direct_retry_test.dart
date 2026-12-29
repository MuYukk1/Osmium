import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/services/session/community_relay_connection.dart';
import 'package:osmium_mobile/services/session/direct_retry.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';

void main() {
  const lan = ['lan4', 'loopback'];
  const hard = ['lan4', 'srflx', 'nat-sh', 'loopback'];
  String candidates(List<String> types) => jsonEncode([
    for (final type in types) {'type': type},
  ]);

  bool early({
    List<String> phone = hard,
    List<String> host = lan,
    bool sameNetwork = false,
    bool automatic = true,
    Map<String, int>? firstPunch,
  }) => preferRelayBeforeRetry(
    automatic: automatic,
    samePublicNetwork: sameNetwork,
    localCandidates: candidates(phone),
    peerCandidates: candidates(host),
    firstPunch: firstPunch,
  );

  test('only an exhausted WAN port plan and a completely silent first round qualify', () {
    const v6 = [...hard, 'pub6-optin'];
    const silent = {'silentRepeat': 1};
    expect(early(phone: v6, host: v6, firstPunch: silent), isTrue);
    expect(early(phone: v6, host: v6), isFalse);
    expect(
      early(phone: v6, host: v6, firstPunch: {'silentRepeat': 0}),
      isFalse,
    );
    expect(
      early(phone: v6, host: v6, automatic: false, firstPunch: silent),
      isFalse,
    );
    expect(
      early(phone: v6, host: v6, sameNetwork: true, firstPunch: silent),
      isFalse,
    );
    expect(early(phone: v6, host: hard, firstPunch: silent), isFalse);
    for (final type in ['vpn6-optin', 'vpn4', 'pub4', 'nat-shp', 'new']) {
      expect(
        early(phone: v6, host: [...v6, type], firstPunch: silent),
        isFalse,
      );
      expect(
        early(phone: [...v6, type], host: v6, firstPunch: silent),
        isFalse,
      );
    }
  });

  test('hard symmetric phone and LAN-only host prefer relay after timeout', () {
    expect(early(), isTrue);
    expect(early(phone: lan), isTrue);
    expect(early(sameNetwork: true), isFalse);
    expect(early(automatic: false), isFalse);
  });

  test('preserve second attempt when a direct path may still work', () {
    for (final type in [
      'pub4',
      'pub6-optin',
      'vpn4',
      'vpn6-optin',
      'unknown',
    ]) {
      expect(early(host: [...lan, type]), isFalse, reason: type);
      expect(early(phone: [...hard, type]), isFalse, reason: type);
    }
    expect(early(host: hard), isFalse);
    expect(early(host: [...lan, 'srflx']), isFalse);
    expect(early(phone: [...lan, 'srflx']), isFalse);
    expect(early(phone: [...lan, 'srflx', 'nat-shp']), isFalse);
    expect(early(phone: [...lan, 'srflx', 'nat-s+1']), isFalse);
  });

  test('unknown or missing candidate data does not force early relay', () {
    for (final invalid in ['[]', 'null', '{', '[{}]', '[{"type":42}]']) {
      expect(
        preferRelayBeforeRetry(
          automatic: true,
          samePublicNetwork: false,
          localCandidates: candidates(hard),
          peerCandidates: invalid,
        ),
        isFalse,
      );
    }
  });

  test('only valid admission may skip the retry', () async {
    final ticket = 'a' * 64;
    RelayFallbackEvent offer({bool unavailable = false, String id = 'route'}) =>
        RelayFallbackEvent(
          sessionId: 'test',
          routeId: id,
          relayPath: '/relay',
          relayToken: ticket,
          unavailable: unavailable,
        );
    expect(hasRelayAdmission(offer(unavailable: true), ticket), isFalse);
    expect(hasRelayAdmission(offer(id: ''), ticket), isFalse);
    expect(hasRelayAdmission(offer(), 'bad'), isFalse);
    expect(hasRelayAdmission(offer(), ticket), isTrue);
    expect(await remainingDirectRetryMs(Future.value(true)), 0);
    expect(
      await remainingDirectRetryMs(Future.value(false)),
      inInclusiveRange(1000, 1800),
    );
  });

  test('a slow allocation leaves a bounded retry and remains usable', () async {
    final allocation = Completer<bool>();
    final remaining = await remainingDirectRetryMs(allocation.future);
    expect(remaining, inInclusiveRange(1000, 1050));
    allocation.complete(true);
    expect(await allocation.future, isTrue);
  });
}
