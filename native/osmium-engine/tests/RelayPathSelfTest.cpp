#include "RelayPathPolicy.h"

#include <cassert>
#include <deque>
#include <optional>

namespace
{
    bool RunProbe(uint16_t droppedPerWindow, bool peerReady, bool paced = false)
    {
        using namespace osmium;
        uint64_t now = 1;
        std::optional<proto::P2pPathProbePayload> onWire;
        const relaypath::ProbeResult expected(paced);
        const bool verified = relaypath::VerifyProbe(
            [&] { return now; },
            [&](const proto::P2pPathProbePayload& outgoing)
            {
                if (outgoing.sample < expected.windowSize * expected.windows &&
                    outgoing.sample % expected.windowSize < droppedPerWindow) return;
                onWire = outgoing;
                onWire->hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
                onWire->ready = peerReady && outgoing.ready;
            },
            [&](std::vector<uint8_t>& incoming)
            {
                now += 4;
                if (!onWire) return 0;
                incoming.resize(sizeof(*onWire));
                std::memcpy(incoming.data(), &*onWire, incoming.size());
                onWire.reset();
                return static_cast<int>(incoming.size());
            },
            [] { return false; }, paced);
        if (paced && verified) assert(now >= 3000);
        return verified;
    }

    // Symmetric virtual path. Both peers send every sample on the same clock,
    // so the local outgoing packet is also the peer packet in flight.
    bool TimedProbe(int rtt, int tick, unsigned relayRtt, bool echo = true,
                    osmium::relaypath::ProbeFeedback* feedback = nullptr)
    {
        using namespace osmium;
        uint64_t now = 0;
        std::deque<std::pair<uint64_t, proto::P2pPathProbePayload>> wire;
        return relaypath::VerifyProbe(
            [&] { return now; },
            [&](proto::P2pPathProbePayload packet)
            {
                packet.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
                if (!echo) { packet.hdr.flags = 0; packet.hdr.reserved = 0; }
                wire.emplace_back(now + rtt / 2, packet);
            },
            [&](std::vector<uint8_t>& incoming)
            {
                now += tick;
                if (wire.empty() || wire.front().first > now) return 0;
                const auto& packet = wire.front().second;
                incoming.resize(sizeof(packet));
                std::memcpy(incoming.data(), &packet, sizeof(packet));
                wire.pop_front();
                return static_cast<int>(incoming.size());
            },
            [] { return false; }, true, -1, relayRtt, false, feedback);
    }

    bool DelayedStandby(uint32_t rtt, uint32_t measured)
    {
        using namespace osmium;
        uint64_t now = 1;
        uint8_t token[16]{1};
        std::deque<std::pair<uint64_t, proto::P2pStandbyPayload>> wire;
        relaypath::StandbyPolicy policy;
        return relaypath::HoldDirectStandby(
            [&] { return now; },
            [&](proto::P2pStandbyPayload packet)
            {
                packet.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
                wire.emplace_back(now + rtt / 2, packet);
            },
            [&](std::vector<uint8_t>& bytes, bool)
            {
                now += 10;
                if (wire.empty() || wire.front().first > now) return 0;
                const auto& packet = wire.front().second;
                bytes.resize(sizeof(packet));
                std::memcpy(bytes.data(), &packet, sizeof(packet));
                wire.pop_front();
                return static_cast<int>(bytes.size());
            },
            [] { return true; }, [&] { return now < 7000; }, [](uint64_t) {},
            token, policy, measured);
    }

    enum class Reply { Echo, Stale, Lost, Commit, WrongToken, Legacy, NoResponse, Relay, ReadyOnly, SilentRelay };

    bool RunStandby(Reply reply, uint64_t& now, osmium::relaypath::StandbyPolicy& policy)
    {
        using namespace osmium;
        const uint8_t token[16]{1};
        proto::P2pStandbyPayload peer{};
        bool sent = false;
        uint8_t serial = 0;
        relaypath::FirstDirectPacket first;
        const bool mixed = reply == Reply::Relay || reply == Reply::ReadyOnly || reply == Reply::SilentRelay;
        return relaypath::HoldDirectStandby(
            [&] { return now; },
            [&](const proto::P2pStandbyPayload& outgoing)
            {
                if (reply == Reply::Legacy) assert(!outgoing.ready);
                peer = outgoing;
                peer.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
                if (reply == Reply::Legacy) peer.hdr.flags = 0;
                const auto ack = static_cast<uint8_t>(outgoing.hdr.reserved);
                const auto echo = reply == Reply::Stale && ack > 1 ? 1 : ack;
                peer.hdr.reserved = static_cast<uint16_t>((echo << 8) | ++serial);
                sent = true;
            },
            [&](std::vector<uint8_t>& bytes, bool switching)
            {
                now += 40;
                if (reply == Reply::NoResponse || reply == Reply::SilentRelay) return 0;
                if (mixed)
                {
                    if (switching && reply == Reply::Relay)
                    {
                        assert(sent);
                        first.bytes.assign(sizeof(proto::PingPongPayload), 0);
                        first.bytes[0] = static_cast<uint8_t>(proto::AppPacketType::Ping);
                    }
                    else
                    {
                        peer.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
                        peer.ready = 1;
                        bytes.resize(sizeof(peer));
                        std::memcpy(bytes.data(), &peer, sizeof(peer));
                    }
                    return 1; // MobileTransport returns success rather than a byte count.
                }
                if (switching && (reply == Reply::Commit || reply == Reply::WrongToken))
                {
                    if (now < 1600) return 0;
                    proto::P2pUpgradeHeader msg{};
                    msg.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl);
                    msg.op = static_cast<uint8_t>(proto::P2pUpgradeOp::DirectCommitted);
                    msg.roundId = 1;
                    msg.probeToken[0] = reply == Reply::Commit ? 1 : 2;
                    bytes.resize(sizeof(msg));
                    std::memcpy(bytes.data(), &msg, sizeof(msg));
                }
                else
                {
                    if (!sent || (reply == Reply::Lost && now >= 80 && now < 320)) return 0;
                    sent = false;
                    bytes.resize(sizeof(peer));
                    std::memcpy(bytes.data(), &peer, sizeof(peer));
                }
                return static_cast<int>(bytes.size());
            },
            [] { return true; }, [&] { return now < 4500; }, [](uint64_t) {},
            mixed ? nullptr : token, policy, 0, &first);
    }

    void CheckLegacyReady(bool fromRelay, bool dropHostReplies)
    {
        using namespace osmium;
        unsigned readySent = 0;
        for (const auto role : {proto::PeerRole::Host, proto::PeerRole::Client})
        {
            uint64_t now = 1;
            const bool promoted = relaypath::ConfirmLegacyRelayUpgrade(fromRelay, role,
                [&] { return now; },
                [&](const proto::P2pPathProbePayload& packet) { readySent += packet.ready; },
                [&](std::vector<uint8_t>& bytes)
                {
                    now += 40;
                    if (dropHostReplies && role == proto::PeerRole::Client) return 0;
                    proto::P2pPathProbePayload packet{};
                    packet.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
                    packet.sample = UINT16_MAX;
                    packet.ready = 1;
                    bytes.resize(sizeof(packet));
                    std::memcpy(bytes.data(), &packet, sizeof(packet));
                    return static_cast<int>(bytes.size());
                },
                [&] { return now < 2500; });
            assert(promoted == fromRelay);
        }
        if (!fromRelay) assert(readySent == 0);
    }

    void CheckMixedVersions()
    {
        using namespace osmium;
        constexpr uint8_t legacy = proto::kPeerCapAdaptiveRoute | proto::kPeerCapDirectRecovery;
        constexpr uint8_t persistent = legacy | proto::kPeerCapPersistentRoutes;
        relaypath::StandbyPolicy session;

        // The old one-way ready exchange cannot be used to leave a direct path.
        // Neither initiating a probe nor accepting an offer may depend on a reply.
        assert(!session.CanProbe(false, true, legacy));
        assert(!session.CanProbe(false, false, persistent));
        assert(session.CanProbe(true, true, legacy));
        CheckLegacyReady(false, true);
        CheckLegacyReady(true, false);

        // Lost packets are retryable. Only an authenticated legacy standby
        // packet stops further direct probes, including urgent IPv4 retries.
        uint64_t now = 0;
        assert(!RunStandby(Reply::NoResponse, now, session));
        unsigned attempts = 0;
        for (int cycle = 0; cycle < 5; ++cycle)
        {
            if (!session.CanProbe(false, true, persistent)) continue;
            ++attempts;
            assert(!RunStandby(Reply::Legacy, now, session));
        }
        assert(attempts == 1);
        assert(session.CanProbe(true, true, persistent));
        now = 0;
        assert(RunStandby(Reply::Relay, now, session));
        now = 0;
        assert(!RunStandby(Reply::ReadyOnly, now, session));
        now = 0;
        assert(!RunStandby(Reply::SilentRelay, now, session));
        assert(!session.CanProbe(false, true, persistent));
        assert(relaypath::StandbyPolicy{}.CanProbe(false, true, persistent));
    }

    void CheckHandoff()
    {
        using namespace osmium;
        for (auto reply : {Reply::Echo, Reply::Lost, Reply::Commit, Reply::Relay})
        {
            uint64_t now = 0;
            relaypath::StandbyPolicy policy;
            assert(RunStandby(reply, now, policy));
            if (reply == Reply::Lost) assert(now >= 620);
            if (reply == Reply::Commit) assert(now == 1600);
        }
        for (auto reply : {Reply::Legacy, Reply::Stale, Reply::WrongToken})
        {
            uint64_t now = 0;
            relaypath::StandbyPolicy policy;
            assert(!RunStandby(reply, now, policy));
            assert(now < 4500);
        }

        uint8_t token[16]{1};
        unsigned elapsed = 0, lastSent = 0;
        relaypath::AnnounceDirectCommit(1, token,
            [&](const proto::P2pUpgradeHeader& msg)
            {
                assert(msg.probeToken[0] == 1 && msg.roundId == 1);
                lastSent = elapsed;
            },
            [&](unsigned ms) { elapsed += ms; return elapsed >= 1600; });
        assert(lastSent >= 1500 && elapsed == 1600);
    }
}

int main()
{
    using namespace osmium;
    std::mutex receiveLock;
    relaypath::FirstDirectPacket first, session;
    std::vector<uint8_t> out;
    uint64_t sequence = 0;
    for (auto type : {proto::AppPacketType::AuxData, proto::AppPacketType::KcpSegment})
    {
        first.bytes = {static_cast<uint8_t>(type), 1, 2, 3, 4};
        first.sequence = 42;
        session.Publish(&first);
        assert(session.Take(receiveLock, out, &sequence));
        assert(out.size() == 5 && out[0] == static_cast<uint8_t>(type));
        assert(sequence == (type == proto::AppPacketType::KcpSegment ? 0u : 42u));
        assert(!session.Take(receiveLock, out, &sequence));
    }
    first.bytes = {1, 2, 3, 4};
    session.Publish(&first);
    session.Publish(nullptr);
    assert(!session.Take(receiveLock, out));
    CheckMixedVersions();
    CheckHandoff();
    assert(RunProbe(0, true));
    assert(RunProbe(5, true));
    assert(!RunProbe(6, true));
    assert(!RunProbe(0, false));
    assert(RunProbe(1, true, true));
    assert(!RunProbe(2, true, true));
    assert(!RunProbe(0, false, true));

    using osmium::relaypath::PunchTiming;
    const auto aligned = PunchTiming::ForRelay(250, 0);
    assert(PunchTiming::HostDelayMs(aligned.offerFlags | 7) == 120 && !aligned.clientDelayMs);
    assert(PunchTiming::HostDelayMs(PunchTiming::ForRelay(250, 1).offerFlags) == 280);
    const auto reverse = PunchTiming::ForRelay(250, 2);
    assert(reverse.offerFlags == 0 && reverse.clientDelayMs == 120);
    assert(PunchTiming::HostDelayMs(PunchTiming::ForRelay(2000, 0).offerFlags) == 1000);
    assert(PunchTiming::HostDelayMs(PunchTiming::ForRelay(850, 1).offerFlags) > 425);
    osmium::relaypath::ProbeFeedback feedback;
    assert(TimedProbe(850, 4, 1200, true, &feedback));
    assert(feedback.echo && feedback.rttP90 >= 850 && feedback.rttP90 < 865);
    assert(DelayedStandby(850, feedback.rttP90));
    assert(!DelayedStandby(850, 0));
    assert(TimedProbe(250, 40, 260));
    assert(TimedProbe(30, 4, 200));
    assert(!TimedProbe(350, 4, 100));
    assert(TimedProbe(350, 4, 100, false, &feedback)); // No echo from an older peer.
    assert(!feedback.echo && !feedback.rttP90);
    assert(TimedProbe(350, 4, 0));
    assert(!TimedProbe(2200, 4, 0));

    // Isolated loss within one window is fine; a stall across windows is not.
    const auto sample = [](std::initializer_list<int> dropped, int relayLoss = -1, bool fasterControl = false)
    {
        osmium::relaypath::ProbeResult result(true);
        for (int i = 0; i <= 60; ++i)
            if (std::find(dropped.begin(), dropped.end(), i) == dropped.end())
                result.Record(static_cast<uint16_t>(i), true);
        return result.Passed(relayLoss, fasterControl);
    };
    assert(sample({1, 14}));
    assert(sample({1, 14, 35}));
    assert(!sample({18, 19, 20}));
    assert(!sample({1, 8, 14}));
    assert(!sample({1, 14, 35, 47}));
    assert(sample({1, 14, 35, 47}, 1000));
    assert(!sample({1, 14, 35, 47, 49}, 1500));
    assert(!sample({60}));
    assert(sample({1, 14, 35, 47, 49}, -1, true));
    assert(!sample({1, 14, 35, 47, 49, 51}, -1, true));
    assert(!sample({19, 20, 21}, -1, true));

    osmium::relaypath::RelayRetry retry;
    assert(retry.DelayMs(0, 1000) == 1000);
    retry.OnFallback(1000);
    assert(retry.DelayMs(1000, 1000) == 30000);
    assert(retry.DelayMs(16000, 1000) == 15000);
    assert(retry.DelayMs(31000, 1000) == 1000);
    retry.OnFallback(32000);
    assert(retry.DelayMs(32000, 1000) == 60000);
    for (int i = 0; i < 10; ++i) retry.OnFallback(100000);
    assert(retry.DelayMs(100000, 1000) == 90000);
    assert(retry.DelayMs(190000, 1000) == 1000);
    assert(osmium::relaypath::RetryDelayMs(15000, 0) == 15000);
    assert(osmium::relaypath::RetryDelayMs(15000, 1) == 30000);
    assert(osmium::relaypath::RetryDelayMs(15000, 999) == 45000);
    assert(osmium::relaypath::RetryDelayMs(120000, 3) == 120000);
    assert(osmium::relaypath::NextProbeRound(UINT16_MAX) == 1);
    assert(osmium::relaypath::IsNewProbeRound(1, UINT16_MAX));
    assert(!osmium::relaypath::IsNewProbeRound(UINT16_MAX, 1));

    using osmium::relaypath::IdleDirectKeepaliveDue;
    assert(!IdleDirectKeepaliveDue(2000, 0, 0));
    assert(!IdleDirectKeepaliveDue(1999, 1000, 0));
    assert(IdleDirectKeepaliveDue(2000, 1000, 0));
    assert(!IdleDirectKeepaliveDue(2500, 1000, 2000));
    assert(IdleDirectKeepaliveDue(3000, 1000, 2000));
    assert(!IdleDirectKeepaliveDue(1800, 2100, 0));

    constexpr uint64_t promotedAt = 1000;
    using osmium::relaypath::DirectUnreachable;
    assert(!DirectUnreachable(6499, promotedAt));
    assert(DirectUnreachable(6500, promotedAt));
    assert(!DirectUnreachable(6500, 6400));

    using osmium::relaypath::SevereDirectLoss;
    assert(!SevereDirectLoss(3000, 2990, 0, 200, false, false));
    assert(!SevereDirectLoss(3000, 2990, 4800, 5, false, true));
    assert(!SevereDirectLoss(3000, 2990, 4800, 6, false, false));
    assert(SevereDirectLoss(3000, 2990, 4800, 6, false, true));
    assert(!SevereDirectLoss(3000, 1200, 4800, 50, false, false));
    assert(!SevereDirectLoss(3000, 2990, 1800, 50, false, false));
    assert(SevereDirectLoss(3000, 2990, 1800, 50, true, false));

    osmium::relaypath::DirectHealth loss;
    assert(!loss.ShouldReturn(3000, promotedAt, 3000, 3000, 1500, false));
    assert(!loss.ShouldReturn(13000, promotedAt, 13000, 13000, 1500, false));
    assert(!loss.ShouldReturn(14000, promotedAt, 14000, 14000, 1500, true));
    assert(!loss.ShouldReturn(23999, promotedAt, 23999, 23999, 1500, true));
    assert(!loss.ShouldReturn(24000, promotedAt, 24000, 21000, 1500, true));
    assert(loss.ShouldReturn(24000, promotedAt, 24000, 23900, 1500, true));
    assert(!loss.ShouldReturn(24100, promotedAt, 24100, 24100, 100, true));

    osmium::relaypath::DirectHealth noMedia;
    assert(!noMedia.ShouldReturn(6499, promotedAt, promotedAt, 6399, 0, false));
    assert(!noMedia.ShouldReturn(6500, promotedAt, promotedAt, 0, 0, false));
    assert(noMedia.ShouldReturn(6500, promotedAt, promotedAt, 6400, 0, false));
    assert(noMedia.ShouldReturn(6500, promotedAt, 0, 6400, 0, false));
    assert(!noMedia.ShouldReturn(6600, promotedAt, 6500, 6500, 0, false));

    osmium::relaypath::DirectHealth afterSwitch{2000};
    assert(!afterSwitch.ShouldReturn(4600, 3000, 4600, 4600, 1500, true));
    assert(!afterSwitch.ShouldReturn(12000, 3000, 12000, 12000, 1500, true));

    osmium::relaypath::DirectHealth reassembly;
    assert(!reassembly.ShouldReturn(3000, promotedAt, 3000, 3000, 0, true));
    assert(!reassembly.ShouldReturn(15000, promotedAt, 15000, 14900, 0, true));

    osmium::relaypath::MediaPathHealth live;
    assert(live.Update(3000, 2990, 0, 21) == 0);
    assert(live.Update(3200, 3190, 7309, 21) == 3200);
    assert(live.Update(6000, 5990, 5900, 21) == 3200);
    assert(live.Update(6300, 6290, 0, 21) == 0);
    assert(live.Update(7000, 5000, 0, 21) == 5000);
    assert(live.Update(7020, 7010, 0, 21) == 0);
    assert(live.Update(7400, 7390, 0, 330) == 0);
    assert(live.Update(7500, 7490, 320, 330) == 7500);
}
