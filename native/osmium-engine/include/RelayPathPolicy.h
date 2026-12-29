#pragma once

#include "OsmiumProtocol.h"

#include <array>
#include <atomic>
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

namespace osmium::relaypath
{
    constexpr uint64_t kProbeSpacingMs = 8;
    constexpr int kProbeTimeoutMs = 3200;
    constexpr uint16_t kSamplesPerWindow = 100;
    constexpr uint16_t kProbeSamples = 2 * kSamplesPerWindow;
    constexpr uint64_t kReadyHoldMs = 180;
    constexpr uint64_t kStandbyKeepaliveMs = 600;
    constexpr uint64_t kStandbyFreshMs = 3000;
    constexpr uint64_t kDirectStandbyKeepaliveMs = 900;
    constexpr uint64_t kIdleDirectKeepaliveMs = 1000;
    constexpr uint64_t kDirectUnreachableMs = 5500;
    constexpr uint64_t kDirectVideoLossMs = 10000;
    constexpr uint64_t kVideoRecoverySilenceMs = 2500;
    constexpr uint64_t kVideoRecoveryLossMs = 2000;
    constexpr uint64_t kVerifiedIpv4StandbyGraceMs = 750;

    inline bool DirectUnreachable(uint64_t now, uint64_t lastRx, uint64_t timeoutMs = kDirectUnreachableMs)
    {
        return lastRx != 0 && now >= lastRx && now - lastRx >= timeoutMs;
    }

    inline bool StandbyFresh(uint64_t now, uint64_t lastRx)
    {
        return lastRx != 0 && now >= lastRx && now - lastRx < kStandbyFreshMs;
    }

    inline bool HasFreshLossSample(uint64_t now, uint64_t lastSample, uint64_t receivedSamples,
                                   uint64_t minimumSamples = 24)
    {
        return lastSample != 0 && now >= lastSample && now - lastSample < 1800 && receivedSamples >= minimumSamples;
    }

    inline bool SevereDirectLoss(uint64_t now, uint64_t lastLoss, uint32_t lossX100,
                                 uint64_t receivedSamples, bool ipv6, bool videoAssemblyStalled)
    {
        return lossX100 >= (ipv6 ? 1500U : 2500U) &&
            lastLoss != 0 && now >= lastLoss && now - lastLoss < 750 &&
            receivedSamples >= (videoAssemblyStalled ? 6U : 24U);
    }

    inline bool IdleDirectKeepaliveDue(uint64_t now, uint64_t lastSend, uint64_t lastAttempt)
    {
        const auto last = (std::max)(lastSend, lastAttempt);
        return last != 0 && now >= last && now - last >= kIdleDirectKeepaliveMs;
    }

    // Only a working direct path that fell back needs a cooldown. Starting
    // on relay must leave the first background attempt armed.
    struct RelayRetry
    {
        void OnFallback(uint64_t now)
        {
            cooldownMs = (std::min)(cooldownMs + 30000, 90000);
            retryAt = now + cooldownMs;
        }

        int DelayMs(uint64_t now, int delay) const
        {
            return now < retryAt ? (std::max)(delay, static_cast<int>(retryAt - now)) : delay;
        }

        int cooldownMs = 0;
        uint64_t retryAt = 0;
    };

    inline int RetryDelayMs(int intervalMs, unsigned failures)
    {
        const int base = std::clamp(intervalMs, 10000, 180000);
        const int steps = static_cast<int>((std::min)(failures, 4U));
        return (std::min)(base * (1 + steps), (std::max)(base, 45000));
    }

    // Answer is sent before the host starts punching. Compensate for its
    // transit time without requiring synchronized clocks. The upper five
    // offer bits carry a bounded host delay in 40 ms units, zero is immediate.
    struct PunchTiming
    {
        uint8_t offerFlags = 0;
        int clientDelayMs = 0;

        static PunchTiming ForRelay(uint32_t rttMs, unsigned silentRounds)
        {
            const unsigned transit = rttMs ? (std::min)(rttMs / 2, 1000U) : 120U;
            // With a fresh mapping, change the order only after zero replies.
            if (silentRounds % 3 == 2) return {0, 120};
            const unsigned delay = transit + (silentRounds % 3 == 1 ? 160U : 0U);
            return {static_cast<uint8_t>(((delay + 20) / 40) << 3), 0};
        }

        static int HostDelayMs(uint8_t flags) { return (flags >> 3) * 40; }
    };

    inline uint16_t NextProbeRound(uint16_t previous)
    {
        return previous == UINT16_MAX ? 1 : static_cast<uint16_t>(previous + 1);
    }

    inline bool IsNewProbeRound(uint16_t received, uint16_t current)
    {
        return received != 0 && (current == 0 ||
            (received != current && static_cast<uint16_t>(received - current) < 0x8000));
    }

    inline std::mutex& BackgroundPunchMutex(proto::PeerRole role)
    {
        static std::mutex client;
        static std::mutex host;
        return role == proto::PeerRole::Host ? host : client;
    }

    static_assert(sizeof(proto::P2pPathProbePayload) + sizeof(proto::EncryptedFrameHeader) + 48 <= 1200);

    // Advertise the same bidirectional commit protocol on every paced
    // quality sample. A peer that passes verification cannot miss the marker.
    constexpr uint8_t kStandbyEcho = 0x53;

    struct ProbeResult
    {
        explicit ProbeResult(bool paced = false)
            : windowSize(paced ? 20 : kSamplesPerWindow), windows(paced ? 3 : 2) {}

        void Record(uint16_t sample, bool peerReady)
        {
            const uint16_t total = windowSize * windows;
            if (sample < total && !received[sample])
            {
                received[sample] = true;
                ++counts[sample / windowSize];
            }
            endSeen |= sample >= total;
            peerPassed |= peerReady;
        }

        bool Passed(int relayLossX100 = -1, bool fasterControl = false) const
        {
            if (!endSeen) return false;
            if (windows == 2) return counts[0] >= 95 && counts[1] >= 95;

            // Judge the whole three-second sample, but reject stalls even
            // when a burst of missing packets crosses a window boundary.
            if (*std::min_element(counts.begin(), counts.end()) < (fasterControl ? 17 : 18)) return false;
            const int receivedCount = counts[0] + counts[1] + counts[2];
            // Keep the video direction strict. Only accept slightly more
            // loss on input when the candidate has a clear latency advantage.
            const int minimum = fasterControl ? 55 : (relayLossX100 >= 800 ? 56 : 57);
            if (receivedCount < minimum) return false;
            int missing = 0;
            for (int i = 0; i < 60; ++i)
            {
                missing = received[i] ? 0 : missing + 1;
                if (missing >= 3) return false;
            }
            return true;
        }

        const uint16_t windowSize;
        const uint16_t windows;
        std::array<bool, kProbeSamples> received{};
        std::array<uint16_t, 3> counts{};
        bool endSeen = false;
        bool peerPassed = false;
    };

    // Echo a sample number plus time spent waiting for the next outbound
    // packet. Both timestamps used for RTT are local. Peers without echoes
    // leave reserved at zero and use only the loss test.
    struct ProbeFeedback
    {
        bool echo = false;
        uint32_t rttP90 = 0;
    };

    struct ProbeRtt
    {
        std::array<uint64_t, 60> sent{};
        std::array<uint16_t, 60> samples{};
        size_t count = 0;
        uint64_t receivedAt = 0;
        uint16_t echo = 0;

        void Sending(proto::P2pPathProbePayload& packet, uint64_t now)
        {
            if (packet.sample < sent.size()) sent[packet.sample] = now;
            const auto held = now - receivedAt;
            packet.hdr.reserved = echo && held <= 255 ? static_cast<uint16_t>((held << 8) | echo) : 0;
            echo = 0;
        }

        void Received(const proto::P2pPathProbePayload& packet, uint64_t now, uint16_t sentCount)
        {
            receivedAt = now;
            echo = packet.sample < sent.size() ? packet.sample + 1 : 0;
            const unsigned id = packet.hdr.reserved & 255;
            const unsigned held = packet.hdr.reserved >> 8;
            if (!id || id > sentCount || id > sent.size()) return;
            const auto elapsed = now - sent[id - 1];
            if (elapsed <= held || elapsed > 5200 || count == samples.size()) return;
            samples[count++] = static_cast<uint16_t>(elapsed - held);
        }

        uint32_t P90() const
        {
            if (count < 10) return 0;
            auto sorted = samples;
            auto rank = sorted.begin() + (count * 9 - 1) / 10;
            std::nth_element(sorted.begin(), rank, sorted.begin() + count);
            return *rank;
        }
    };

    template <typename Clock, typename Send, typename Receive, typename Cancelled>
    bool VerifyProbe(Clock nowMs, Send send, Receive receive, Cancelled cancelled, bool paced = false,
                     int relayLossX100 = -1, uint32_t relayRttMs = 0, bool receivingInput = false,
                     ProbeFeedback* feedback = nullptr)
    {
        const uint64_t deadline = nowMs() + (paced ? 5200 : kProbeTimeoutMs);
        ProbeResult result(paced);
        ProbeRtt rtt;
        if (feedback) *feedback = {};
        uint64_t nextSend = 0;
        uint64_t bothReadyAt = 0;
        bool ready = false;
        proto::P2pPathProbePayload packet{};
        std::vector<uint8_t> received;

        while (!cancelled())
        {
            const uint64_t now = nowMs();
            if (now >= deadline) return false;
            if (ready && result.peerPassed)
            {
                if (bothReadyAt == 0) bothReadyAt = now;
                if (now - bothReadyAt >= kReadyHoldMs) return true;
            }
            if (now >= nextSend)
            {
                packet.ready = ready;
                if (paced)
                {
                    packet.hdr.flags = kStandbyEcho;
                    rtt.Sending(packet, now);
                }
                send(packet);
                ++packet.sample;
                // Preserve the cadence across late wakeups without catch-up bursts.
                nextSend = paced ? (std::max)(now + 25, nextSend ? nextSend + 50 : now + 50)
                                 : now + kProbeSpacingMs;
            }
            const int n = receive(received);
            if (n < 0) return false;
            if (n > 0 && received.size() == sizeof(packet) &&
                received[0] == static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe))
            {
                proto::P2pPathProbePayload sample;
                std::memcpy(&sample, received.data(), sizeof(sample));
                result.Record(sample.sample, sample.ready != 0);
                if (paced)
                {
                    if (feedback && sample.hdr.flags == kStandbyEcho) feedback->echo = true;
                    rtt.Received(sample, nowMs(), packet.sample);
                }
                if (!ready && result.endSeen)
                {
                    const auto p90 = rtt.P90();
                    if (feedback) feedback->rttP90 = p90;
                    if (relayRttMs && p90 > relayRttMs + (std::max)(60U, relayRttMs / 3)) return false;
                    const bool fasterControl = receivingInput && p90 && p90 + 50 < relayRttMs;
                    ready = result.Passed(relayLossX100, fasterControl);
                }
            }
        }
        return false;
    }

    inline bool IsDirectCommit(const std::vector<uint8_t>& bytes, const uint8_t* token)
    {
        if (!token || bytes.size() != sizeof(proto::P2pUpgradeHeader)) return false;
        proto::P2pUpgradeHeader message{};
        std::memcpy(&message, bytes.data(), sizeof(message));
        return message.hdr.type == static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl) &&
            message.op == static_cast<uint8_t>(proto::P2pUpgradeOp::DirectCommitted) &&
            message.roundId != 0 && !message.jsonLen &&
            std::memcmp(message.probeToken, token, sizeof(message.probeToken)) == 0;
    }

    // Per session. A missing echo disables only direct-to-direct probing.
    // Relay upgrades negotiate echo support during the quality probe.
    class StandbyPolicy
    {
    public:
        bool CanProbe(bool fromRelay, bool encrypted, uint8_t peerCaps) const
        {
            return fromRelay || (encrypted && (peerCaps & proto::kPeerCapPersistentRoutes) != 0 &&
                !missingEcho.load(std::memory_order_relaxed));
        }

        static constexpr uint8_t echoProtocol = kStandbyEcho;

        bool AcceptEcho(uint8_t marker)
        {
            if (marker == echoProtocol) return true;
            missingEcho.store(true, std::memory_order_relaxed);
            return false;
        }

    private:
        std::atomic<bool> missingEcho{false};
    };

    // A legacy ready bit does not prove receipt by the other endpoint.
    // Only the existing upgrade from relay can use this exchange.
    template <typename Clock, typename Send, typename Receive, typename Active>
    bool ConfirmLegacyRelayUpgrade(bool fromRelay, proto::PeerRole role, Clock nowMs, Send send,
                                   Receive receive, Active active)
    {
        if (!fromRelay) return false;
        constexpr uint16_t standbySample = UINT16_MAX;
        const bool controlsSwitch = role == proto::PeerRole::Client;
        uint64_t lastRx = nowMs(), nextSend = 0, committedAt = 0;
        bool localReady = false, peerReady = false;
        std::vector<uint8_t> received;
        while (active())
        {
            const auto now = nowMs();
            if (!localReady && (controlsSwitch || peerReady))
            {
                localReady = true;
                nextSend = 0;
            }
            if (now - lastRx >= 1800) return false;
            if (localReady && peerReady && committedAt == 0) committedAt = now;
            if (committedAt != 0 && now - committedAt >= 220)
                return true;
            if (now >= nextSend)
            {
                proto::P2pPathProbePayload packet{};
                packet.sample = standbySample;
                packet.ready = localReady;
                send(packet);
                nextSend = now + (localReady ? 40 : 600);
            }
            const int size = receive(received);
            if (size < 0) return false;
            if (size != sizeof(proto::P2pPathProbePayload) ||
                received[0] != static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe)) continue;
            proto::P2pPathProbePayload packet{};
            std::memcpy(&packet, received.data(), sizeof(packet));
            if (packet.sample != standbySample) continue;
            lastRx = nowMs();
            peerReady |= packet.ready != 0;
        }
        return false;
    }

    // The first authenticated session packet is also evidence that an older
    // peer switched. Preserve it for the normal receiver, even if both of
    // the peer's initial pings were lost.
    struct FirstDirectPacket
    {
        std::vector<uint8_t> bytes;
        uint64_t sequence = 0;

        // Called under the same receive lock as the route change.
        void Publish(FirstDirectPacket* first)
        {
            if (first) bytes = std::move(first->bytes);
            else bytes.clear();
            sequence = first ? first->sequence : 0;
            pending.store(!bytes.empty(), std::memory_order_release);
        }

        bool Take(std::mutex& receiveLock, std::vector<uint8_t>& out, uint64_t* wireSequence = nullptr)
        {
            if (!pending.load(std::memory_order_acquire)) return false;
            std::lock_guard<std::mutex> lock(receiveLock);
            if (!pending.exchange(false)) return false;
            out = std::move(bytes);
            if (wireSequence)
                *wireSequence = out[0] == static_cast<uint8_t>(proto::AppPacketType::KcpSegment) ? 0 : sequence;
            return true;
        }

    private:
        std::atomic<bool> pending{false};
    };

    template <typename Clock, typename Send, typename Receive, typename WantsSwitch, typename Active, typename Report>
    bool HoldDirectStandby(Clock nowMs, Send send, Receive receive, WantsSwitch wantsSwitch, Active active,
                           Report reportFresh, const uint8_t* directToken, StandbyPolicy& policy,
                           uint32_t candidateRttMs = 0, FirstDirectPacket* first = nullptr)
    {
        constexpr uint64_t spacingMs = 60;
        if (!directToken)
        {
            // Older relay peers send ready without an echo. Only advertise
            // after hearing them, then wait for their authenticated session
            // traffic on this candidate. Repeated ready packets prove nothing.
            uint64_t deadline = nowMs() + kStandbyFreshMs, nextSend = 0;
            bool peerReady = false;
            std::vector<uint8_t> bytes;
            while (active() && nowMs() < deadline)
            {
                if (peerReady && nowMs() >= nextSend)
                {
                    proto::P2pStandbyPayload response{};
                    response.ready = 1;
                    send(response);
                    nextSend = nowMs() + spacingMs;
                }
                const int n = receive(bytes, peerReady);
                if (n < 0) return false;
                if (n == 0) continue;
                if (peerReady && first && !first->bytes.empty()) return active();
                if (!peerReady && bytes.size() == sizeof(proto::P2pStandbyPayload) &&
                    bytes[0] == static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe))
                {
                    proto::P2pStandbyPayload packet{};
                    std::memcpy(&packet, bytes.data(), sizeof(packet));
                    if (packet.ready)
                    {
                        peerReady = true;
                        deadline = nowMs() + kStandbyFreshMs;
                    }
                }
            }
            return false;
        }

        // Allow for the measured round trip and the next scheduled echo.
        const uint64_t echoWindowMs = std::clamp(candidateRttMs + 250U, 750U, 2500U);
        uint64_t lastRx = nowMs(), nextSend = 0, bothReadyAt = 0, peerReadyAt = 0;
        bool ready = false, peerSupportsEcho = false;
        uint8_t serial = 0, echo = 0, acknowledged = 0;
        std::array<uint64_t, kStandbyFreshMs / spacingMs + 1> sentAt{};
        std::vector<uint8_t> received;
        while (active())
        {
            const uint64_t now = nowMs();
            if (!serial && now - lastRx >= kStandbyFreshMs) return false;
            if (!ready && (wantsSwitch() || peerReadyAt != 0))
            {
                ready = true;
                nextSend = 0;
            }
            // Stop advertising before giving up, leaving time for an in-flight commit.
            const bool draining = serial && now - sentAt[1] >= kStandbyFreshMs;
            if (draining && now - sentAt[1] >= kStandbyFreshMs + echoWindowMs) return false;
            if (!draining && ready && peerReadyAt != 0 && now - peerReadyAt < 250)
            {
                if (bothReadyAt == 0) bothReadyAt = now;
                if (now - bothReadyAt >= 300 && peerReadyAt >= bothReadyAt + 250) return true;
            }
            else bothReadyAt = 0;
            if (!draining && now >= nextSend)
            {
                proto::P2pStandbyPayload packet{};
                packet.ready = ready && peerSupportsEcho;
                packet.hdr.flags = StandbyPolicy::echoProtocol;
                if (packet.ready) sentAt[++serial] = now;
                packet.hdr.reserved = static_cast<uint16_t>((echo << 8) | serial);
                send(packet);
                nextSend = now + (ready ? spacingMs : kDirectStandbyKeepaliveMs);
            }
            const int size = receive(received, serial != 0);
            if (size < 0) return false;
            if (size == 0) continue;
            if (serial && IsDirectCommit(received, directToken)) return active();
            if (received.size() != sizeof(proto::P2pStandbyPayload) ||
                received[0] != static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe)) continue;
            proto::P2pStandbyPayload packet{};
            std::memcpy(&packet, received.data(), sizeof(packet));
            lastRx = nowMs();
            if (!policy.AcceptEcho(packet.hdr.flags)) return false;
            reportFresh(lastRx);
            if (!peerSupportsEcho && ready) nextSend = 0;
            peerSupportsEcho = true;
            const auto incoming = static_cast<uint8_t>(packet.hdr.reserved);
            if (!packet.ready || incoming <= echo) continue;
            echo = incoming;
            if (!ready)
            {
                ready = true;
                nextSend = 0;
            }
            const auto ack = static_cast<uint8_t>(packet.hdr.reserved >> 8);
            if (ack > acknowledged && ack <= serial && lastRx - sentAt[ack] < echoWindowMs)
            {
                acknowledged = ack;
                peerReadyAt = lastRx;
            }
        }
        return false;
    }

    // Send under the session key after the socket handoff. A peer that missed
    // the last standby echo can still finish without accepting any media as proof.
    template <typename Send, typename Wait>
    void AnnounceDirectCommit(uint16_t round, const uint8_t* token, Send send, Wait done)
    {
        proto::P2pUpgradeHeader commit{};
        commit.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl);
        commit.op = static_cast<uint8_t>(proto::P2pUpgradeOp::DirectCommitted);
        commit.roundId = round;
        std::memcpy(commit.probeToken, token, sizeof(commit.probeToken));
        constexpr unsigned intervalMs = 100;
        for (unsigned elapsed = 0; elapsed < kStandbyFreshMs; elapsed += intervalMs)
        {
            send(commit);
            if (done(intervalMs)) break;
        }
    }

    struct DirectHealth
    {
        bool ShouldReturn(uint64_t now, uint64_t promotedAt, uint64_t directRx, uint64_t relayRx,
                          uint32_t lossX100, bool videoStalled)
        {
            if (now < promotedAt || now - promotedAt < 1600) return false;
            const auto lastDirect = (std::max)(directRx, promotedAt);
            const bool silent = DirectUnreachable(now, lastDirect);
            if (lossX100 < 1500 || !videoStalled) badSince = 0;
            else if (badSince == 0 || badSince < promotedAt) badSince = now;
            const bool poor = badSince != 0 && now >= badSince && now - badSince >= kDirectVideoLossMs;
            return StandbyFresh(now, relayRx) && (silent || poor);
        }

        uint64_t badSince = 0;
    };

    struct MediaPathHealth
    {
        uint64_t Update(uint64_t now, uint64_t lastRx, uint32_t lossX100, uint32_t rttMs)
        {
            const bool silent = lastRx != 0 && now >= lastRx && now - lastRx >= 1700;
            const bool poor = silent || lossX100 >= 1200 || (rttMs >= 240 && lossX100 >= 300);
            if (!poor) badSince = 0;
            else if (badSince == 0) badSince = now;
            return silent ? lastRx : badSince;
        }

        uint64_t badSince = 0;
    };
}
