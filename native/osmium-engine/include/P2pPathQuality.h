#pragma once

#include "OsmiumNatPunch.h"
#include "OsmiumProtocol.h"
#include "SessionHealth.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>

namespace osmium::relaypath
{
    enum class P2pFailure : uint8_t
    {
        None,
        DelayedAndLossy,
        RepeatedLoss,
        HighLatency,
        NoPong,
        NoVideo
    };

    class P2pPathQuality
    {
    public:
        static constexpr uint64_t kPingIntervalMs = 250;
        static constexpr int kUnclassified = 32;

    private:
        static constexpr uint64_t kObservationMs = 4 * kPingIntervalMs;
        static constexpr uint64_t kCorroboratedMs = 2 * kPingIntervalMs;
        static constexpr uint64_t kIntermittentLossMs = 1500;
        static constexpr uint64_t kSingleSignalMs = 2000;
        static constexpr uint64_t kSteadyVideoMs = 3000;
        static constexpr uint64_t kRecoveryMs = 2 * kPingIntervalMs;

        struct Probe
        {
            uint64_t sentUs = 0;
            uint64_t sentMs = 0;
            uint64_t received = 0;
            uint64_t lost = 0;
            uint32_t completedFrames = 0;
            uint32_t rttMs = 0;
            int videoProgress = -1;
            uint64_t sequence = 0;
            uint64_t gaps = 0;
        };

        struct Evidence
        {
            P2pFailure reason = P2pFailure::None;
            uint64_t confirmationMs = 0;

            void Consider(P2pFailure candidate, uint64_t waitMs)
            {
                if (reason == P2pFailure::None || waitMs < confirmationMs)
                {
                    reason = candidate;
                    confirmationMs = waitMs;
                }
            }
        };

        std::array<Probe, kObservationMs / kPingIntervalMs> probes{};
        uint64_t pendingSince = 0;
        std::atomic<P2pFailure> failure{P2pFailure::None};
        std::atomic<uint64_t> confirmedAt{0};
        std::atomic<int> hint{-1};

    public:
        void Configure(int value) { hint.store(value >= 0 && value <= kUnclassified ? value : -1, std::memory_order_release); }
        bool Enabled() const { return hint.load(std::memory_order_acquire) >= 0; }
        natpunch::MainlandProfile Profile() const
        {
            return natpunch::MainlandProfile::Decode(hint.load(std::memory_order_acquire));
        }
        P2pFailure Failure(uint64_t now) const
        {
            const auto reason = failure.load(std::memory_order_acquire);
            if (reason == P2pFailure::None) return reason;
            const auto last = confirmedAt.load(std::memory_order_acquire);
            return now >= last && now - last >= kRecoveryMs ? P2pFailure::None : reason;
        }

        void Reset()
        {
            probes = {};
            pendingSince = 0;
            failure.store(P2pFailure::None, std::memory_order_release);
            confirmedAt.store(0, std::memory_order_release);
        }

        void Pong(uint64_t sentUs, uint32_t rttMs, uint8_t flags, uint16_t progress)
        {
            if (!Enabled() || !sentUs) return;
            for (auto& probe : probes)
            {
                if (probe.sentUs != sentUs || probe.rttMs) continue;
                probe.rttMs = rttMs;
                if (flags == recovery::progressFlag) probe.videoProgress = progress & 255;
                break;
            }
        }

        void Ping(uint64_t sentUs, uint64_t now, uint64_t received, uint64_t lost, uint32_t completedFrames,
                  uint64_t first = 0, uint64_t latest = 0, uint64_t receivedMask = 0)
        {
            if (!Enabled()) return;
            const auto& last = probes.back();
            if (last.sentUs && (now < last.sentMs || now - last.sentMs > 2 * kPingIntervalMs ||
                received < last.received || latest < last.sequence)) Reset();
            Probe current{sentUs, now, received, lost, completedFrames};
            if (latest && latest >= first)
            {
                current.sequence = latest;
                const auto range = latest - first;
                current.gaps = ~receivedMask & (range >= 63 ? UINT64_MAX : (uint64_t{1} << (range + 1)) - 1);
                const auto advance = latest - last.sequence;
                if (advance < 64)
                {
                    auto persistent = current.gaps & (last.gaps << advance);
                    while (persistent)
                    {
                        ++current.lost;
                        persistent &= persistent - 1;
                    }
                }
            }
            if (current.lost < last.lost)
                for (auto& probe : probes) probe.lost = (std::min)(probe.lost, current.lost);
            Observe(Evaluate(current), now);
            for (std::size_t i = 1; i < probes.size(); ++i) probes[i - 1] = probes[i];
            probes.back() = current;
        }

    private:
        void Observe(Evidence evidence, uint64_t now)
        {
            if (evidence.reason == P2pFailure::None)
            {
                pendingSince = 0;
                return;
            }
            if (!pendingSince) pendingSince = now;
            if (now - pendingSince < evidence.confirmationMs) return;
            confirmedAt.store(now, std::memory_order_release);
            failure.store(evidence.reason, std::memory_order_release);
        }

        Evidence Evaluate(const Probe& current) const
        {
            const auto first = std::find_if(probes.begin(), probes.end(), [](const Probe& p) { return p.sentUs != 0; });
            if (probes.end() - first < 3) return {};
            const auto network = hint.load(std::memory_order_acquire);
            const bool unclassified = network == kUnclassified;
            const auto profile = natpunch::MainlandProfile::Decode(network);
            const auto elevated = unclassified ? 250u : profile.ElevatedRttMs();
            unsigned replies = 0, slow = 0, verySlow = 0, delayed = 0;
            unsigned lossyIntervals = 0, videoChanges = 0, frameIntervals = 0;
            const auto received = current.received - first->received;
            const auto lost = current.lost - first->lost;
            const auto frames = current.completedFrames - first->completedFrames;
            const bool fullWindow = first == probes.begin() && current.sentMs - first->sentMs >= kObservationMs - 50;
            bool recentLoss = false;
            uint32_t latestRtt = 0;
            int progress = -1;
            for (auto it = first; it != probes.end(); ++it)
            {
                const auto& probe = *it;
                const bool latestInterval = it + 1 == probes.end();
                const auto& next = latestInterval ? current : *(it + 1);
                const auto good = next.received - probe.received;
                const auto missing = next.lost - probe.lost;
                if (next.completedFrames != probe.completedFrames) ++frameIntervals;
                if (missing >= 2 && missing * 100 >= (good + missing) * 3)
                {
                    ++lossyIntervals;
                    if (latestInterval) recentLoss = true;
                }
                if (!probe.rttMs) continue;
                ++replies;
                latestRtt = probe.rttMs;
                if (probe.rttMs >= elevated) ++slow;
                if (probe.rttMs >= 250) ++verySlow;
                if (probe.rttMs >= 450) ++delayed;
                if (probe.videoProgress < 0) continue;
                if (progress >= 0 && progress != probe.videoProgress) ++videoChanges;
                progress = probe.videoProgress;
            }

            const bool noPong = fullWindow && !replies;
            if (noPong && !received) return {P2pFailure::NoPong, 0};
            if (fullWindow && videoChanges >= 2 && frames == 0)
                return {P2pFailure::NoVideo, 0};

            Evidence evidence;
            const auto singleSignalMs = frameIntervals >= 3 ? kSteadyVideoMs : kSingleSignalMs;
            if (noPong) evidence.Consider(P2pFailure::NoPong, singleSignalMs);
            const auto total = received + lost;
            const unsigned lossThreshold = profile.crossCarrier && lossyIntervals >= 2 ? 3 : 4;
            const bool repeatedLoss = lossyIntervals >= 2 && recentLoss;
            const bool videoStarved = videoChanges >= 2 && frames <= 1;
            if (latestRtt >= elevated && received >= 24 && lost >= 3 && lost * 100 >= total * lossThreshold &&
                (slow >= 2 || (!unclassified && verySlow && received >= 64 && lost * 100 >= total * 12)))
            {
                if (repeatedLoss && (verySlow >= 2 || lossyIntervals >= 3 || videoStarved))
                    return {P2pFailure::DelayedAndLossy, 0};
                evidence.Consider(P2pFailure::DelayedAndLossy, repeatedLoss ? kCorroboratedMs : singleSignalMs);
            }
            if (received >= 32 && lossyIntervals >= 2 && lost * 100 >= total * 12)
            {
                const bool severe = recentLoss && (lossyIntervals >= 3 || videoStarved || (noPong && frames == 0));
                evidence.Consider(P2pFailure::RepeatedLoss, severe ? 0 : kIntermittentLossMs);
            }
            const bool lateReply = fullWindow && replies == 1 && latestRtt >= kObservationMs - kPingIntervalMs;
            if (!unclassified && latestRtt >= 250 && (verySlow >= 3 || delayed >= 2 || lateReply))
                evidence.Consider(P2pFailure::HighLatency, videoStarved ? 0 : singleSignalMs);
            return evidence;
        }
    };

    class VideoPingSampler
    {
        uint64_t lastPingMs = 0;
        uint64_t lastReportedRttSeq = 0;

    public:
        bool Due(uint64_t nowMs) const
        {
            return nowMs - lastPingMs >= P2pPathQuality::kPingIntervalMs;
        }

        template<typename Transport>
        void Send(Transport& transport, uint64_t nowMs, uint64_t sentUs, uint32_t completedFrames)
        {
            lastPingMs = nowMs;
            const uint32_t lossX100 = (std::max)(0, transport.GetCongestionFeedbackLossX100());
            constexpr uint32_t step = proto::kPingLossStepPermille * 10U;
            const auto lossSteps = (std::min)(proto::kPingMaxLossSteps, (lossX100 + step - 1) / step);
            const auto rttSeq = transport.GetRttSampleSeq();
            const auto rttMs = transport.GetLastRttMs();
            const bool freshRtt = rttMs != 0 && rttSeq != lastReportedRttSeq;
            lastReportedRttSeq = rttSeq;

            proto::PingPongPayload ping{};
            ping.hdr.type = static_cast<uint8_t>(proto::AppPacketType::Ping);
            if (freshRtt || lossSteps)
            {
                ping.hdr.flags = static_cast<uint8_t>(proto::kPingFlagHasTelemetry | (lossSteps << 1));
                if (freshRtt) ping.hdr.reserved = static_cast<uint16_t>((std::min)(rttMs, 65535U));
            }
            ping.timestampUs = sentUs;
            transport.SendEncrypted(proto::AppPacketType::Ping, &ping, sizeof(ping));
            transport.RecordVideoPing(sentUs, completedFrames);
        }
    };
}
