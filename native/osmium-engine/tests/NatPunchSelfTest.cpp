
#include "OsmiumPortMapper.h"
#include "OsmiumNatPunch.h"

#include <cstdio>
#include <set>

using namespace osmium::natpunch;

static int g_Failures = 0;

#define CHECK(cond)                                                           \
    do                                                                        \
    {                                                                         \
        if (!(cond))                                                          \
        {                                                                     \
            std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond);      \
            ++g_Failures;                                                     \
        }                                                                     \
    } while (0)

static StunObservation Obs(int seq, uint32_t server, uint32_t ip, uint16_t port)
{
    return StunObservation{seq, server, 3478, ip, port};
}

static void TestIPv6Fallbacks()
{
    struct Endpoint
    {
        sockaddr_in6 addr{};
        int addrLen = sizeof(sockaddr_in6);
        std::string type = "pub6";
        int tier = 2;
    };
    auto candidate = [](uint8_t suffix, uint16_t port)
    {
        Endpoint endpoint;
        const uint8_t ip[16] = {0x24, 0x0e, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, suffix};
        endpoint.addr.sin6_family = AF_INET6;
        endpoint.addr.sin6_port = port;
        std::memcpy(&endpoint.addr.sin6_addr, ip, sizeof(ip));
        return endpoint;
    };
    const auto first = candidate(1, 51001), second = candidate(2, 51002);
    auto vpn = candidate(1, 51004);
    vpn.type = "vpn6";
    vpn.tier = 4;
    constexpr uint16_t wildcard = 51003;
    std::vector<Endpoint> peers{first, vpn, second};
    CHECK(ContainsPublicIPv6Address(peers, candidate(1, wildcard).addr));
    CHECK(!ContainsPublicIPv6Address(peers, candidate(3, wildcard).addr));
    CHECK(AppendIPv6Fallbacks<sockaddr_in6>(peers, false, wildcard) == 0);
    CHECK(AppendIPv6Fallbacks<sockaddr_in6>(peers, true, 0) == 0);
    const auto legacy = PlanIPv6Targets<sockaddr_in6>(peers, true);
    for (size_t i = 0; i < legacy.size(); ++i)
        CHECK(!legacy[i].alternate && legacy[i].wildcardIndex == i);

    CHECK(AppendIPv6Fallbacks<sockaddr_in6>(peers, true, wildcard) == 2);
    CHECK(AppendIPv6Fallbacks<sockaddr_in6>(peers, true, wildcard) == 0);
    CHECK(peers.size() == 5 && peers[0].addr.sin6_port == 51001 && peers[1].type == "vpn6" &&
          peers[2].addr.sin6_port == 51002 && peers[3].addr.sin6_port == wildcard &&
          peers[4].addr.sin6_port == wildcard);
    const auto paired = PlanIPv6Targets<sockaddr_in6>(peers, true);
    CHECK(!CrossIPv6Pair(149, true, true, false, paired[0], 0));
    CHECK(CrossIPv6Pair(150, true, true, false, paired[0], 0));
    CHECK(!CrossIPv6Pair(250, true, true, false, paired[0], 0));
    CHECK(CrossIPv6Pair(450, true, true, false, paired[2], 2));
    CHECK(!CrossIPv6Pair(450, false, true, false, paired[2], 2));
    CHECK(!CrossIPv6Pair(450, true, false, false, paired[2], 2));
    CHECK(!CrossIPv6Pair(450, true, true, true, paired[2], 2));
    CHECK(!CrossIPv6Pair(450, true, true, false, legacy[0], 0));
    CHECK(!CrossIPv6Pair(450, true, true, false, paired[3], 3));
    CHECK(paired.size() == 5 && paired[0].wildcardIndex == 3 && paired[1].wildcardIndex == 1 &&
          paired[2].wildcardIndex == 4 && paired[3].alternate && paired[4].alternate);
    CHECK(std::count_if(paired.begin(), paired.end(), [](const auto& t) { return !t.alternate; }) == 3);
    const auto background = PlanIPv6Targets<sockaddr_in6>(peers, false);
    for (size_t i = 0; i < background.size(); ++i)
        CHECK(!background[i].alternate && background[i].wildcardIndex == i);

    std::vector<Endpoint> oneSocket{candidate(1, wildcard)};
    CHECK(AppendIPv6Fallbacks<sockaddr_in6>(oneSocket, true, wildcard) == 0);
    std::vector<Endpoint> partial{first, second, candidate(3, 51005)};
    CHECK(AppendIPv6Fallbacks<sockaddr_in6>(partial, true, wildcard) == 1);
    CHECK(partial.size() == kMaxPublicIPv6Candidates && partial[2].addr.sin6_port == 51005);
    std::vector<Endpoint> crowded(20, vpn);
    crowded.push_back(first);
    crowded.push_back(second);
    CHECK(AppendIPv6Fallbacks<sockaddr_in6>(crowded, true, wildcard) == 1);
    CHECK(crowded.size() == 23 && AppendIPv6Fallbacks<sockaddr_in6>(crowded, true, wildcard) == 0);
}

int main()
{
    TestIPv6Fallbacks();
    const uint32_t ip = 0x01020304, ip2 = 0x01020305;
    {
        GatewayDiscoveryMiss miss{1, 2, {0x20, 0x01, 0x01}, 46000};
        CHECK(miss.Matches(1, 2, miss.address, 3000));
        CHECK(!miss.Matches(1, 2, miss.address, 46000));
        CHECK(!miss.Matches(1, 3, miss.address, 3000));
        CHECK(!miss.Matches(2, 2, miss.address, 3000));
        CHECK(!miss.Matches(1, 2, {0x20, 0x01, 0x02}, 3000));
        std::vector<StunObservation> wide{Obs(0, 1, ip, 5000), Obs(1, 2, ip, 22000), Obs(2, 3, ip, 46000)};
        const auto info = ClassifyNat(wide);
        CHECK(!ExtraBindMayHelp(info, wide, 55000, true));
        CHECK(ExtraBindMayHelp(info, wide, 22000, true));
        CHECK(ExtraBindMayHelp(info, wide, 55000, false));
        for (uint16_t port : {1100, 4999, 46001, 55000, 65535})
        {
            const auto extra = ClassifyNat(wide, port, 55000, 55000);
            CHECK(extra.kind == info.kind && extra.basePort == info.basePort &&
                extra.portPreserving == info.portPreserving && extra.portSpan > 4096);
        }
        wide.pop_back();
        CHECK(ExtraBindMayHelp(ClassifyNat(wide), wide, 55000, true));
    }

    CHECK(ClassifyNat({}).kind == NatKind::Unknown);
    CHECK(ClassifyNat({Obs(0, 1, ip, 5000)}).kind == NatKind::Unknown);
    CHECK(ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 1, ip, 6000)}).kind == NatKind::Unknown);
    CHECK(ClassifyNat({Obs(0, 1, ip, 5000), {1, 1, 19302, ip, 5000}}).kind == NatKind::Unknown);

    auto cone = ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5000), Obs(2, 3, ip, 5000)});
    CHECK(cone.kind == NatKind::Cone);
    CHECK(cone.basePort == 5000);

    auto inc = ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5001), Obs(2, 3, ip, 5002)});
    CHECK(inc.kind == NatKind::SymEasy && inc.delta == 1 && inc.basePort == 5002);

    auto gap = ClassifyNat({Obs(0, 1, ip, 5000), Obs(2, 3, ip, 5004)}); 
    CHECK(gap.kind == NatKind::SymEasy && gap.delta == 2);

    auto dec = ClassifyNat({Obs(1, 2, ip, 7998), Obs(0, 1, ip, 8000)});
    CHECK(dec.kind == NatKind::SymEasy && dec.delta == -2 && dec.basePort == 7998);

    CHECK(ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 31000)}).kind == NatKind::SymHard);
    CHECK(ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5003), Obs(2, 3, ip, 4999)}).kind == NatKind::SymHard);
    CHECK(ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip2, 5000)}).kind == NatKind::SymHard);
    CHECK(ClassifyNat({Obs(-1, 1, ip, 5000), Obs(-1, 2, ip, 5001)}).kind == NatKind::SymHard);

    
    
    auto splitCone = ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5000), Obs(2, 3, ip2, 41234)});
    CHECK(splitCone.kind == NatKind::Cone && splitCone.publicIp == ip && splitCone.basePort == 5000);

    
    
    auto reorderedEasy = ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5003), Obs(2, 3, ip, 5001)}, 5006);
    CHECK(reorderedEasy.kind == NatKind::SymEasy && reorderedEasy.delta == 1 && reorderedEasy.basePort == 5006);
    auto reorderedDec = ClassifyNat({Obs(0, 1, ip, 5003), Obs(1, 2, ip, 5000)}, 4996);
    CHECK(reorderedDec.kind == NatKind::SymEasy && reorderedDec.delta == -3 && reorderedDec.basePort == 4996);
    auto jumpedHard = ClassifyNat({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5001)}, 31000);
    CHECK(jumpedHard.kind == NatKind::SymHard);

    CHECK(NatCandidatePort({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5001), Obs(2, 3, ip, 5002)}, 5000) == 5002);
    CHECK(NatCandidatePort({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5000)}, 5000) == 0);
    CHECK(NatCandidatePort({Obs(0, 1, ip, 5000), Obs(1, 2, ip, 5001)}, 5000, ip, 5006) == 5006);

    const auto backgroundCone = PlanBackgroundPunch(cone, NatKind::SymHard, 0, 41020, 41080);
    CHECK(backgroundCone.mode == PunchMode::SymToCone_ConeSide);
    CHECK(backgroundCone.sweepPortsPerSocket == 320 && backgroundCone.extraSockets == 0);
    const auto backgroundSymmetric = PlanBackgroundPunch(jumpedHard, NatKind::Unknown, 0, 41000, 0);
    CHECK(backgroundSymmetric.mode == PunchMode::SymToCone_SymSide);
    CHECK(backgroundSymmetric.extraSockets == 16 && !backgroundSymmetric.sweepPorts);
    CHECK(PlanBackgroundPunch(cone, NatKind::SymHard, 0, 41020, 0).IsDefault());
    CHECK(PlanBackgroundPunch(cone, NatKind::SymHard, 0, 41020, 41500).IsDefault());
    CHECK(PlanBackgroundPunch(cone, NatKind::SymHard, 0, 41020, 41020).IsDefault());
    CHECK(PlanBackgroundPunch(jumpedHard, NatKind::SymHard, 0, 41020, 41080).IsDefault());
    CHECK(PlanBackgroundPunch(NatInfo{}, NatKind::SymHard, 0, 41020, 41080).IsDefault());

    NatKind k{};
    int d = 0;
    CHECK(EncodeNatType(cone).empty());
    CHECK(EncodeNatType(inc) == "nat-s+1");
    CHECK(EncodeNatType(dec) == "nat-s-2");
    CHECK(EncodeNatType(NatInfo{NatKind::SymHard}) == "nat-sh");
    CHECK(DecodeNatType("nat-s+1", k, d) && k == NatKind::SymEasy && d == 1);
    CHECK(DecodeNatType("nat-s-2", k, d) && k == NatKind::SymEasy && d == -2);
    CHECK(DecodeNatType("nat-sh", k, d) && k == NatKind::SymHard);
    CHECK(!DecodeNatType("srflx", k, d));
    CHECK(!DecodeNatType("nat-s+0", k, d));
    CHECK(!DecodeNatType("nat-s+99", k, d));
    CHECK(!DecodeNatType("nat-s+1x", k, d));
    CHECK(EncodeNatType(inc).size() <= 24); 

    
    CHECK(PlanPunch(cone, NatKind::Cone, 0, 0).IsDefault());
    CHECK(PlanPunch(NatInfo{}, NatKind::Unknown, 0, 0).IsDefault());

    
    
    auto coneVsEasy = PlanPunch(cone, NatKind::SymEasy, 2, 6000);
    CHECK(coneVsEasy.mode == PunchMode::SymToCone_ConeSide && coneVsEasy.extraSockets == 0 &&
          coneVsEasy.sprayPeerPorts && !coneVsEasy.peerPorts.empty() && coneVsEasy.sweepPorts &&
          coneVsEasy.sweepDelayMs > 0);
    auto coneVsHard = PlanPunch(cone, NatKind::SymHard, 0, 6000);
    CHECK(coneVsHard.mode == PunchMode::SymToCone_ConeSide && coneVsHard.extraSockets == 0 &&
          !coneVsHard.sprayPeerPorts && coneVsHard.sweepPorts &&
          coneVsHard.sweepPortsPerSocket == kSymToConeSweepPorts);
    auto coneVsHardPba = PlanPunch(cone, NatKind::SymHard, 0, 62707, 62655);
    CHECK(coneVsHardPba.mode == PunchMode::SymToCone_ConeSide && coneVsHardPba.extraSockets == 0 &&
          coneVsHardPba.sweepPorts && coneVsHardPba.sweepPortsPerSocket == kSymToConeSweepPortsPba);
    NatInfo fullCone = cone;
    fullCone.filtering = NatFiltering::FullCone;
    CHECK(PlanPunch(fullCone, NatKind::SymHard, 0, 6000).sweepDelayMs > 0);

    
    auto symVsCone = PlanPunch(inc, NatKind::Cone, 0, 0);
    CHECK(symVsCone.mode == PunchMode::SymToCone_SymSide && symVsCone.extraSockets == kSymToConeSocketsPba &&
          !symVsCone.sweepPorts);
    auto hardVsUnknown = PlanPunch(NatInfo{NatKind::SymHard}, NatKind::Unknown, 0, 0);
    CHECK(hardVsUnknown.mode == PunchMode::SymToCone_SymSide && hardVsUnknown.extraSockets == kSymToConeSockets &&
          !hardVsUnknown.sweepPorts);
    auto tightPbaVsCone = PlanPunch(NatInfo{NatKind::SymHard, NatFiltering::Unknown, 0, ip, 62707, 115},
                                    NatKind::Cone, 0, 0);
    CHECK(tightPbaVsCone.mode == PunchMode::SymToCone_SymSide &&
          tightPbaVsCone.extraSockets == kSymToConeSocketsPba && !tightPbaVsCone.sweepPorts);
    auto tightPbaVsConeCons = PlanPunch(NatInfo{NatKind::SymHard, NatFiltering::Unknown, 0, ip, 62707, 115},
                                        NatKind::Cone, 0, 0, 0, PunchBudgetProfile::Conservative);
    CHECK(tightPbaVsConeCons.extraSockets == kSymToConeSocketsPbaConservative);

    
    auto easyEasy = PlanPunch(inc, NatKind::SymEasy, 2, 6000);
    CHECK(easyEasy.mode == PunchMode::BothEasySym && easyEasy.extraSockets == kBothEasySymSockets);
    CHECK(easyEasy.anchorWave0.size() == 1 && easyEasy.anchorWave0.front() == 6090);
    CHECK(easyEasy.anchorWave1.size() == 1 && easyEasy.anchorWave1.front() == 6330);
    CHECK(easyEasy.sweepPorts && easyEasy.sweepDelayMs > easyEasy.anchorWave1DelayMs);

    
    CHECK(ClassifyPortCluster(25100, 25500) == PeerPortCluster::TightPba1k);
    CHECK(ClassifyPortCluster(25100, 26500) == PeerPortCluster::MediumPba4k);
    CHECK(ClassifyPortCluster(12000, 45000) == PeerPortCluster::Wide);
    CHECK(ClassifyPortCluster(25100, 0) == PeerPortCluster::Unknown);
    auto wideHardObs = ClassifyNat({Obs(0, 1, ip, 12000), Obs(1, 2, ip, 45000)});
    CHECK(wideHardObs.kind == NatKind::SymHard && wideHardObs.portSpan == 33000);
    auto tightHardObs = ClassifyNat({Obs(0, 1, ip, 25100), Obs(1, 2, ip, 25500)});
    CHECK(tightHardObs.kind == NatKind::SymHard && tightHardObs.portSpan == 400);

    
    auto hardHardPba4k = PlanPunch(NatInfo{NatKind::SymHard, NatFiltering::Unknown, 0, ip, 25100, 1800},
                                   NatKind::SymHard, 0, 26000, 25100);
    CHECK(hardHardPba4k.mode == PunchMode::SymToSymHard &&
          hardHardPba4k.extraSockets == kHardSymSocketsPba4k &&
          hardHardPba4k.sweepPortsPerSocket == kHardSymPortsPba4k &&
          hardHardPba4k.sweepPortsPerSocketRetry == kHardSymPortsPba4kRetry);
    CHECK((hardHardPba4k.extraSockets + 1) *
              (hardHardPba4k.sweepPortsPerSocket + hardHardPba4k.sweepPortsPerSocketRetry) <= 3000);

    auto hardHardPba1k = PlanPunch(tightHardObs, NatKind::SymHard, 0, 25500, 25100);
    CHECK(hardHardPba1k.mode == PunchMode::SymToSymHard &&
          hardHardPba1k.extraSockets == kHardSymSocketsPba1k &&
          (hardHardPba1k.extraSockets + 1) *
              (hardHardPba1k.sweepPortsPerSocket + hardHardPba1k.sweepPortsPerSocketRetry) <= 1800);

    auto hardHardWide = PlanPunch(wideHardObs, NatKind::SymHard, 0, 45000, 12000);
    CHECK(hardHardWide.mode == PunchMode::SymToSymHard &&
          hardHardWide.extraSockets == kHardSymSocketsWide &&
          hardHardWide.sweepPortsPerSocketRetry == 0 &&
          (hardHardWide.extraSockets + 1) * hardHardWide.sweepPortsPerSocket <= 350);

    auto hardHardConservative = PlanPunch(tightHardObs, NatKind::SymHard, 0, 26000, 25100,
                                          PunchBudgetProfile::Conservative);
    CHECK(hardHardConservative.mode == PunchMode::SymToSymHard &&
          hardHardConservative.extraSockets == kHardSymSocketsConservative &&
          (hardHardConservative.extraSockets + 1) *
              (hardHardConservative.sweepPortsPerSocket + hardHardConservative.sweepPortsPerSocketRetry) <= 800);

    auto hardEasy = PlanPunch(NatInfo{NatKind::SymHard}, NatKind::SymEasy, -1, 9000);
    CHECK(hardEasy.mode == PunchMode::SymToSymHard && hardEasy.extraSockets <= 32 &&
          hardEasy.sweepPorts && hardEasy.sprayPeerPorts);
    CHECK(!hardEasy.peerPorts.empty() && hardEasy.peerPorts.front() == 8999);

    // IPv6 gets a head start over the extra sockets, within the existing deadline.
    const int wideDelay = PunchPlanDelayMs(hardHardWide, 1800, false, true, true);
    CHECK(wideDelay == 450);
    CHECK(PunchPlanDelayMs(hardHardWide, 1800, false, false, true) == 0);
    CHECK(PunchPlanDelayMs(hardHardWide, 1800, true, true, true) == 380);
    CHECK(PunchPlanDelayMs(hardHardWide, 1800, false, true, false) == 100);
    CHECK(PunchPlanDelayMs(coneVsHard, 1800, false, true, true) == 100);
    CHECK(PunchPlanDelayMs(hardEasy, 1800, false, true, true) == 100);
    CHECK(HasPunchPlanWork(hardHardWide, SweepPortsForAttempt(hardHardWide, 1)));
    CHECK(!HasPunchPlanWork(hardHardWide, SweepPortsForAttempt(hardHardWide, 2)));
    CHECK(HasPunchPlanWork(hardHardPba1k, SweepPortsForAttempt(hardHardPba1k, 2)));
    CHECK(HasPunchPlanWork(symVsCone, 0));
    CHECK(!HasPunchPlanWork(PunchPlan{}, 0));
    CHECK(PunchTimeoutMs(hardHardWide, 1800, wideDelay, SweepPortsForAttempt(hardHardWide, 1)) == 2400);
    CHECK(DirectAttemptMs(hardHardWide, 1800, wideDelay, 1, true) == 3000);
    CHECK(DirectAttemptMs(hardHardWide, 1800, 100, 2, true) == 1800);
    CHECK(DirectAttemptMs(hardHardWide, 1800, 100, 3, true) == 2400);
    CHECK(DirectAttemptMs(hardHardWide, 1800, 0, 1, false) == 2400);
    CHECK(DirectAttemptMs(hardHardWide, 1800, 0, 2, false) == 2400);
    CHECK(DirectAttemptMs(hardHardWide, 2050, wideDelay, 1, true) == 2750);
    CHECK(DirectAttemptMs(hardHardWide, 2050, 100, 2, true) == 2050);
    CHECK(DirectAttemptMs(hardHardWide, 3200, wideDelay, 1, true) == 3200);
    CHECK(DirectAttemptMs(hardHardWide, 3200, 100, 2, true) == 3200);
    for (const auto* plan : {&hardHardWide, &hardHardPba1k, &hardHardPba4k, &hardHardConservative})
    {
        for (const int requested : {600, 1800, 2400, 3000, 6000})
        {
            const int delay = PunchPlanDelayMs(*plan, requested, false, true, true);
            const int budget = SweepPortsForAttempt(*plan, 1);
            CHECK(delay >= 100 && delay <= 450);
            CHECK(PunchTimeoutMs(*plan, requested, delay, budget) ==
                  PunchTimeoutMs(*plan, requested, 100, budget));
            const int oldSum = PunchTimeoutMs(*plan, requested, delay, budget) +
                PunchTimeoutMs(*plan, requested, 100, SweepPortsForAttempt(*plan, 2));
            const int first = DirectAttemptMs(*plan, requested, delay, 1, true);
            const int retry = DirectAttemptMs(*plan, requested, 100, 2, true);
            CHECK(first + retry == oldSum);
            CHECK(retry >= requested);
            if (SweepPortsForAttempt(*plan, 2) > 0)
                CHECK(first == PunchTimeoutMs(*plan, requested, delay, budget));
        }
    }
    IPv6PunchStats v6;
    CHECK(v6.firstTxMs == -1 && v6.firstRxMs == -1 && v6.firstAckMs == -1 && v6.firstNominationMs == -1);
    CHECK(v6.firstRawRxMs == -1 && v6.txBeforeRx == 0 && v6.lastTxBeforeRxMs == -1 && v6.maxTxGapMs == 0);
    v6.ReceivedRaw(0);
    v6.Received(0, false, false);
    v6.Sent(20, true);
    v6.Received(150, true, false);
    v6.Received(210, true, true);
    v6.Received(240, true, true);
    CHECK(v6.firstRxMs == 0 && v6.firstAckMs == 150 && v6.firstNominationMs == 210);
    CHECK(v6.firstRawRxMs == 0 && v6.firstTxMs == 20 && v6.txBeforeRx == 0 && v6.lastTxBeforeRxMs == -1);

    IPv6PunchStats delayed;
    delayed.Sent(0, true);
    delayed.Sent(2, false);
    delayed.ReceivedRaw(5); // Unrelated datagram, rejected before token validation.
    delayed.Sent(25, true);
    delayed.Sent(28, false);
    delayed.Sent(110, true);
    delayed.Sent(111, false);
    CHECK(delayed.firstRawRxMs == 5 && delayed.firstRxMs == -1);
    CHECK(delayed.firstTxMs == 0 && delayed.txBeforeRx == 6);
    CHECK(delayed.maxTxGapMs == 85 && delayed.lastTxBeforeRxMs == 111);
    delayed.ReceivedRaw(120);
    delayed.Received(120, true, false);
    delayed.Sent(350, true);
    CHECK(delayed.firstRawRxMs == 5 && delayed.firstRxMs == 120 && delayed.firstAckMs == 120);
    CHECK(delayed.txBeforeRx == 6 && delayed.maxTxGapMs == 85 && delayed.lastTxBeforeRxMs == 111);

    
    ClearRouterNatPressure();
    SetConservativePunchMode(false);
    CHECK(GetEffectivePunchProfile(1000) == PunchBudgetProfile::Balanced);
    RecordRouterNatPressure(1000, 5000);
    CHECK(GetEffectivePunchProfile(2000) == PunchBudgetProfile::Conservative);
    CHECK(GetEffectivePunchProfile(6001) == PunchBudgetProfile::Balanced);
    SetConservativePunchMode(true);
    CHECK(GetEffectivePunchProfile(999999) == PunchBudgetProfile::Conservative);
    SetConservativePunchMode(false);
    ClearRouterNatPressure();

    CHECK(PredictWindow(65530, 1, 96).size() == 5);
    CHECK(PredictWindow(1030, -1, 96).size() == 6);

    
    PortSweep sweep;
    std::set<uint16_t> seen;
    std::vector<uint16_t> batch;
    for (int i = 0; i < 64512 / 512; ++i)
    {
        sweep.Take(512, batch);
        for (uint16_t p : batch)
        {
            CHECK(p >= 1024);
            seen.insert(p);
        }
    }
    CHECK(seen.size() == 64512);

    
    
    // A narrow mapping can straddle a block boundary. Do not spend the
    // beginning of a short background attempt on the surrounding range.
    const auto clustered = PlanPunch(cone, NatKind::SymHard, 0, 40951, 40969);
    PortSweep foreground(40951, 40969, clustered, NatKind::SymHard);
    foreground.Take(768, batch);
    CHECK(std::set<uint16_t>(batch.begin(), batch.end()).size() == 768);
    PortSweep nearby(40951, 40969, clustered, NatKind::SymHard, true);
    nearby.Take(64, batch);
    CHECK(std::set<uint16_t>(batch.begin(), batch.end()).size() == 64);
    for (uint16_t port : batch) CHECK(port >= 40928 && port < 40992);
    nearby.Take(256, batch);
    CHECK(std::set<uint16_t>(batch.begin(), batch.end()).size() == 256);
    for (uint16_t port : batch) CHECK(port < 40928 || port >= 40992);

    PortSweep pbaSweep(25100, 26000);
    pbaSweep.Take(512, batch);
    for (uint16_t p : batch)
    {
        CHECK(p >= 24576 && p <= 28671);
    }
    PortSweep pba1kSweep(25100, 25500);
    std::vector<uint16_t> batch1k;
    pba1kSweep.Take(512, batch1k);
    for (uint16_t p : batch1k)
    {
        CHECK(p >= 24576 && p <= 25599);
    }
    PortSweep pba256Sweep(62650, 62710);
    std::vector<uint16_t> batch256;
    pba256Sweep.Take(256, batch256);
    for (uint16_t p : batch256)
    {
        CHECK(p >= 62464 && p <= 62719);
    }
    std::set<uint16_t> seenPba(batch.begin(), batch.end());
    for (int i = 1; i < 64512 / 512; ++i)
    {
        pbaSweep.Take(512, batch);
        seenPba.insert(batch.begin(), batch.end());
    }
    CHECK(seenPba.size() == 64512);

    CHECK(BlastProbesDue(0) == 1);
    CHECK(BlastProbesDue(kBlastSpreadMs / 2) == kBlastPortsPerSocket / 2 + 1);
    CHECK(BlastProbesDue(kBlastSpreadMs * 3) == kBlastPortsPerSocket);
    CHECK(SweepProbesDue(0, 1800, 1800) == 1);
    CHECK(SweepProbesDue(900, 1800, 1800) == 901);
    CHECK(SweepProbesDue(2000, 1800, 1800) == 1800);

    
    CHECK(IsLocalProxyAdapterText("FlClash"));
    CHECK(IsLocalProxyAdapterText("Mihomo Meta"));
    CHECK(!IsVirtualMeshAdapterText("FlClash Wintun"));
    CHECK(IsHypervisorVirtualAdapterText("vEthernet (WSL (Hyper-V firewall))"));
    CHECK(IsHypervisorVirtualAdapterText("VMware Network Adapter VMnet8"));
    CHECK(!IsHypervisorVirtualAdapterText("Intel(R) Ethernet Controller"));
    CHECK(IsSameSubnet24((192U << 24) | (168U << 16) | (1U << 8) | 9U,
                         (192U << 24) | (168U << 16) | (1U << 8) | 25U));
    CHECK(!IsSameSubnet24((192U << 24) | (168U << 16) | (1U << 8) | 9U,
                          (192U << 24) | (168U << 16) | (2U << 8) | 25U));

    
    const uint32_t tailscaleIp = (100U << 24) | (101U << 16) | (102U << 8) | 103U;
    const uint32_t lanIp = (192U << 24) | (168U << 16) | (1U << 8) | 10U;
    const uint32_t pubIp = (8U << 24) | (8U << 16) | (8U << 8) | 8U;
    const uint32_t benchIp = (198U << 24) | (18U << 16) | (0U << 8) | 1U;
    CHECK(ClassifyIPv4(tailscaleIp) == IPv4Class::SharedCgnat);
    CHECK(!IsValidStunMappedIPv4(tailscaleIp));
    CHECK(IsValidStunMappedIPv4(pubIp));
    CHECK(ClassifyIPv4(benchIp) == IPv4Class::Invalid);

    const char* localType = nullptr;
    int tier = 0;
    CHECK(!ClassifyLocalIPv4Candidate(tailscaleIp, false, localType, tier)); 
    CHECK(ClassifyLocalIPv4Candidate(tailscaleIp, true, localType, tier) && std::string(localType) == "vpn4" &&
          tier == 4);
    CHECK(ClassifyLocalIPv4Candidate(lanIp, false, localType, tier) && std::string(localType) == "lan4" && tier == 1);
    CHECK(ClassifyLocalIPv4Candidate(lanIp, true, localType, tier) && std::string(localType) == "vpn4" && tier == 4);
    CHECK(ClassifyLocalIPv4Candidate(pubIp, false, localType, tier) && std::string(localType) == "pub4" && tier == 3);
    CHECK(!ClassifyLocalIPv4Candidate(pubIp, true, localType, tier));

    CHECK(ClassifyPeerIPv4Candidate(tailscaleIp, "vpn4", tier) && tier == 4);
    CHECK(!ClassifyPeerIPv4Candidate(tailscaleIp, "srflx", tier));
    CHECK(!ClassifyPeerIPv4Candidate(tailscaleIp, "lan4", tier));
    CHECK(ClassifyPeerIPv4Candidate(lanIp, "lan4", tier) && tier == 1);
    CHECK(ClassifyPeerIPv4Candidate(lanIp, "vpn4", tier) && tier == 4);
    CHECK(ClassifyIncomingIPv4Tier(tailscaleIp) == 4);
    CHECK(ClassifyIncomingIPv4Tier(lanIp) == 1);
    CHECK(ClassifyIncomingIPv4Tier(pubIp) == 3);

    CHECK(IsVirtualMeshInterfaceName("tun0"));
    CHECK(IsVirtualMeshInterfaceName("utun4"));
    CHECK(IsVirtualMeshInterfaceName("tailscale0"));
    CHECK(IsVirtualMeshInterfaceName("wg0"));
    CHECK(!IsVirtualMeshInterfaceName("rmnet_data0"));
    CHECK(!IsVirtualMeshInterfaceName("wlan0"));
    CHECK(IsVirtualMeshAdapterText("Tailscale Tunnel"));
    CHECK(IsVirtualMeshAdapterText("Wintun Userspace Tunnel"));
    CHECK(!IsVirtualMeshAdapterText("Intel(R) Wi-Fi 6 AX200"));

    
    const uint8_t tailscaleV6[16] = {0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
    const uint8_t pubV6[16] = {0x24, 0x0e, 0x01, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
    const uint8_t linkLocalV6[16] = {0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
    CHECK(IsUniqueLocalIPv6Bytes(tailscaleV6));
    CHECK(!IsPublicDynamicIPv6Bytes(tailscaleV6));
    CHECK(IsPublicDynamicIPv6Bytes(pubV6));
    CHECK(!ClassifyLocalIPv6Candidate(tailscaleV6, false, localType, tier));
    CHECK(ClassifyLocalIPv6Candidate(tailscaleV6, true, localType, tier) && std::string(localType) == "vpn6" &&
          tier == 4);
    CHECK(ClassifyLocalIPv6Candidate(pubV6, false, localType, tier) && std::string(localType) == "pub6" && tier == 2);
    CHECK(!ClassifyLocalIPv6Candidate(pubV6, true, localType, tier));
    CHECK(!ClassifyLocalIPv6Candidate(linkLocalV6, true, localType, tier));
    CHECK(ClassifyPeerIPv6Candidate(tailscaleV6, "vpn6", localType, tier) && std::string(localType) == "vpn6" &&
          tier == 4);
    CHECK(!ClassifyPeerIPv6Candidate(tailscaleV6, "pub6", localType, tier));
    CHECK(ClassifyPeerIPv6Candidate(pubV6, "pub6", localType, tier) && std::string(localType) == "pub6" && tier == 2);
    CHECK(ClassifyOptedInIPv6Candidate(pubV6, "pub6-optin", localType, tier) && tier == 2);
    CHECK(!ClassifyOptedInIPv6Candidate(pubV6, "pub6", localType, tier));
    CHECK(!ClassifyOptedInIPv6Candidate(tailscaleV6, "pub6-optin", localType, tier));
    CHECK(!ClassifyOptedInIPv6Candidate(linkLocalV6, "pub6-optin", localType, tier));
    CHECK(ClassifyIncomingIPv6Tier(tailscaleV6) == 4);
    CHECK(ClassifyIncomingIPv6Tier(pubV6) == 2);

    
    auto ppHard = ClassifyNat({Obs(0, 1, ip, 51234), Obs(1, 2, ip, 39111)}, 54321, 51234, 54321);
    CHECK(ppHard.kind == NatKind::SymHard && ppHard.portPreserving);
    CHECK(EncodeNatType(ppHard) == "nat-shp");
    bool decPp = false;
    CHECK(DecodeNatType("nat-shp", k, d, &decPp) && k == NatKind::SymHard && d == 0 && decPp);
    CHECK(DecodeNatType("nat-sh", k, d, &decPp) && k == NatKind::SymHard && d == 0 && !decPp);

    auto ppBoth = PlanPunch(ppHard, NatKind::SymHard, 0, 51234, 39111, PunchBudgetProfile::Balanced, true);
    CHECK(ppBoth.mode == PunchMode::PortPreservingBoth && ppBoth.useDeterministicLocalPorts &&
          ppBoth.extraSockets == 24 && !ppBoth.sweepPorts);
    auto ppVsHard = PlanPunch(ppHard, NatKind::SymHard, 0, 45000, 12000, PunchBudgetProfile::Balanced, false);
    CHECK(ppVsHard.mode == PunchMode::SymToCone_ConeSide && ppVsHard.extraSockets == 0 && ppVsHard.sweepPorts);
    auto hardVsPp = PlanPunch(wideHardObs, NatKind::SymHard, 0, 51234, 39111, PunchBudgetProfile::Balanced, true);
    CHECK(hardVsPp.mode == PunchMode::SymToCone_SymSide && hardVsPp.extraSockets == kSymToConeSockets &&
          !hardVsPp.sweepPorts);

    const uint8_t tok1[16] = {1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16};
    const uint16_t detPort = DeterministicPunchBasePort(tok1);
    CHECK(detPort >= 41000 && detPort < 57000);

    
    std::string h, path;
    uint16_t port = 0;
    CHECK(osmium::portmap::detail::ParseHttpUrl("http://192.168.1.1:5000/rootDesc.xml", h, port, path) &&
          h == "192.168.1.1" && port == 5000 && path == "/rootDesc.xml");
    CHECK(!osmium::portmap::detail::ParseHttpUrl("http://8.8.8.8:80/evil.xml", h, port, path)); 
    CHECK(!osmium::portmap::detail::ParseHttpUrl("https://192.168.1.1/rootDesc.xml", h, port, path));
    const std::string fakeIgdXml =
        "<root><device><serviceList><service>"
        "<serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>"
        "<controlURL>/ctl/IPConn</controlURL>"
        "</service></serviceList></device></root>";
    std::string svcType, ctrlPath;
    CHECK(osmium::portmap::detail::ParseIgdControlService(fakeIgdXml, svcType, ctrlPath) &&
          svcType == "urn:schemas-upnp-org:service:WANIPConnection:1" && ctrlPath == "/ctl/IPConn");

    std::printf(g_Failures == 0 ? "NatPunchSelfTest: all passed\n" : "NatPunchSelfTest: %d failure(s)\n",
                g_Failures);
    return g_Failures == 0 ? 0 : 1;
}
