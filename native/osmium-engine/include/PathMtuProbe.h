#pragma once

#include "OsmiumProtocol.h"

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace osmium::video
{
    // RFC 8899 (PLPMTUD) inspired discrete video chunk payload probe state machine.
    // Cold-starts at a tunnel-safe payload (1072B) so first keyframes never hit a
    // tunnel MTU blackhole, probes upward/downward with DF probes to lock the exact
    // path MTU within ~1-2 RTTs, and self-heals if the path MTU later shrinks.
    class PathMtuProber
    {
    public:
        static constexpr std::array<size_t, 5> kTiers = {
            proto::kMaxWanCongestedVideoChunkPayload, // 912 B  (nested VPN / cellular)
            proto::kMaxWanVideoChunkPayload,          // 1072 B (QUIC / Wintun / WireGuard safe)
            1200,                                     // 1200 B (standard tunnel)
            1280,                                     // 1280 B (IPv6 / generous tunnel)
            proto::kMaxLanVideoChunkPayload           // 1380 B (1500B physical LAN)
        };
        static constexpr size_t kColdStartTier = 1; // 1072 B
        static constexpr size_t kMaxTier = kTiers.size() - 1;
        static constexpr uint32_t kMaxRounds = 3;

        // Exact wire-equivalent AppPacket length for probing payload tier `chunkPayload`.
        // VideoFecHeader is the largest video app header (36 bytes > VideoChunkHeader 28 bytes).
        static constexpr size_t ProbeAppPacketBytes(size_t chunkPayload)
        {
            if (chunkPayload == 0) return sizeof(proto::MtuProbeHeader);
            return sizeof(proto::VideoFecHeader) + chunkPayload;
        }

        static int FindTierIndex(size_t payloadSize)
        {
            for (size_t i = 0; i < kTiers.size(); ++i)
            {
                if (kTiers[i] == payloadSize) return static_cast<int>(i);
            }
            return -1;
        }

        void Reset(int32_t route, uint32_t migration, uint64_t nowMs, uint32_t minValidProbeId = 0)
        {
            m_Route = route;
            m_Migration = migration;
            m_ActiveTier = kColdStartTier;
            m_CeilingTier = kMaxTier;
            m_PeerSupportsProbe = false;
            m_Done = false;
            m_Round = 0;
            m_MinValidProbeId = minValidProbeId;
            m_NextProbeAtMs = nowMs + 40ULL;
            m_FinalizeAtMs = 0;
            m_ReprobeAtMs = 0;
            m_LastBlackholeStepMs = 0;
            m_LossHeuristicStreak = 0;
            m_LossHeuristicSinceMs = 0;
            m_Acked.fill(false);
            m_HardFailed.fill(false);
        }

        bool NeedsReset(int32_t route, uint32_t migration) const
        {
            return m_Route != route || m_Migration != migration;
        }

        // Collect payload sizes to probe right now (0 = tiny capability ping).
        void CollectDueProbes(
            uint64_t nowMs,
            uint32_t rttMs,
            bool isRelay,
            int32_t manualOverride,
            uint32_t nextProbeId,
            std::vector<uint16_t>& outPayloads)
        {
            outPayloads.clear();
            if (isRelay || manualOverride > 0) return;

            if (m_Done)
            {
                if (m_ReprobeAtMs > 0 && nowMs >= m_ReprobeAtMs)
                {
                    m_ReprobeAtMs = 0;
                    m_CeilingTier = kMaxTier;
                    m_Done = false;
                    m_Round = 0;
                    m_MinValidProbeId = nextProbeId;
                    m_NextProbeAtMs = nowMs;
                    m_FinalizeAtMs = 0;
                    m_Acked.fill(false);
                    m_HardFailed.fill(false);
                }
                else
                {
                    return;
                }
            }

            if (m_Round >= kMaxRounds)
            {
                if (m_FinalizeAtMs > 0 && nowMs >= m_FinalizeAtMs)
                {
                    Finalize(nowMs);
                }
                return;
            }

            if (nowMs < m_NextProbeAtMs) return;

            if (m_Round == 0 || !m_PeerSupportsProbe)
            {
                outPayloads.push_back(0);
            }

            const size_t highestAcked = HighestAckedTier();
            for (size_t i = 0; i <= m_CeilingTier; ++i)
            {
                if (m_HardFailed[i] || m_Acked[i]) continue;
                if (m_Round > 0 && m_PeerSupportsProbe && highestAcked != kNoTier && i < highestAcked)
                    continue;
                outPayloads.push_back(static_cast<uint16_t>(kTiers[i]));
            }

            ++m_Round;
            // Use conservative 150ms default RTT when no RTT sample has arrived yet (H-2).
            const uint64_t effectiveRtt = rttMs > 0 ? static_cast<uint64_t>(rttMs) : 150ULL;
            const uint64_t stepWait = std::clamp<uint64_t>(effectiveRtt * 2ULL + 80ULL, 150ULL, 650ULL);
            m_NextProbeAtMs = nowMs + stepWait;
            if (m_Round >= kMaxRounds)
            {
                m_FinalizeAtMs = nowMs + std::clamp<uint64_t>(effectiveRtt * 2ULL + 120ULL, 220ULL, 800ULL);
            }
        }

        // Local OS rejected DF datagram with WSAEMSGSIZE.
        bool OnLocalSendTooBig(size_t payloadSize)
        {
            const int idx = FindTierIndex(payloadSize);
            if (idx < 0) return false;
            const size_t uIdx = static_cast<size_t>(idx);
            for (size_t i = uIdx; i < kTiers.size(); ++i)
            {
                m_HardFailed[i] = true;
            }
            if (uIdx > 0 && m_CeilingTier >= uIdx)
            {
                m_CeilingTier = uIdx - 1;
            }
            else if (uIdx == 0)
            {
                m_CeilingTier = 0;
            }
            if (m_ActiveTier > m_CeilingTier)
            {
                m_ActiveTier = m_CeilingTier;
                return true;
            }
            return false;
        }

        // Returns true if ActiveChunkPayload changed.
        // Rejects late ACKs from older paths or pre-blackhole probe generations (H-2).
        bool OnProbeAck(uint32_t probeId, uint16_t payloadSize)
        {
            if (probeId < m_MinValidProbeId) return false;

            m_PeerSupportsProbe = true;
            if (payloadSize == 0) return false;

            const int idx = FindTierIndex(payloadSize);
            if (idx < 0) return false;
            const size_t uIdx = static_cast<size_t>(idx);
            m_Acked[uIdx] = true;

            const size_t prev = m_ActiveTier;
            if (uIdx <= m_CeilingTier && uIdx > m_ActiveTier)
            {
                m_ActiveTier = uIdx;
            }
            if (m_ActiveTier == m_CeilingTier)
            {
                m_Done = true;
            }
            return m_ActiveTier != prev;
        }

        // Called on explicit client 1/N blackhole hint or host high-loss/low-RTT heuristic.
        // Returns true if active payload stepped down.
        bool OnBlackholeSignal(uint64_t nowMs, uint32_t nextProbeId)
        {
            if (m_LastBlackholeStepMs > 0 && nowMs - m_LastBlackholeStepMs < 2500ULL)
                return false;

            m_LastBlackholeStepMs = nowMs;
            m_LossHeuristicStreak = 0;
            m_LossHeuristicSinceMs = 0;
            if (m_ActiveTier == 0) return false;

            --m_ActiveTier;
            m_CeilingTier = m_ActiveTier;
            m_MinValidProbeId = nextProbeId;
            m_Done = true;
            // Only schedule upward reprobe when peer actually speaks MtuProbe (H-2).
            // Unmodified peers stay safely at the stepped-down tier without 30s bounce loops.
            m_ReprobeAtMs = m_PeerSupportsProbe ? (nowMs + 30000ULL) : 0ULL;
            return true;
        }

        // Fallback blackhole detector that works even against unmodified peers:
        // small Ping/Pong packets keep returning at normal RTT, yet video loss saturates
        // near the 6-bit Ping telemetry ceiling (kPingMaxLossPermille = 126‰).
        bool ObserveHostLossHeuristic(
            uint64_t nowMs,
            bool isRelay,
            int32_t manualOverride,
            uint32_t lossPermille,
            uint32_t rttMs,
            uint32_t baselineRttMs,
            uint32_t nextProbeId)
        {
            if (isRelay || manualOverride > 0 || m_ActiveTier == 0 || rttMs == 0)
            {
                m_LossHeuristicStreak = 0;
                m_LossHeuristicSinceMs = 0;
                return false;
            }

            const bool rttNormal = (baselineRttMs == 0) ||
                (rttMs <= baselineRttMs + (std::max)(40U, baselineRttMs / 2U));
            // Ping telemetry caps at 126‰ (63 * 2‰); require strictly consecutive >= 100‰ (10%+)
            // with normal RTT sustained over >= 1.5s (>= 3 samples) so sporadic Wi-Fi loss does not false-trigger.
            if (lossPermille >= 100U && rttNormal)
            {
                if (m_LossHeuristicStreak == 0) m_LossHeuristicSinceMs = nowMs;
                ++m_LossHeuristicStreak;
                if (m_LossHeuristicStreak >= 3 && nowMs - m_LossHeuristicSinceMs >= 1500ULL)
                {
                    return OnBlackholeSignal(nowMs, nextProbeId);
                }
            }
            else
            {
                m_LossHeuristicStreak = 0;
                m_LossHeuristicSinceMs = 0;
            }
            return false;
        }

        size_t ActiveChunkPayload(bool congestedWan, int32_t manualOverride, bool ipv6WithFec = false) const
        {
            const size_t maxAllowed = ipv6WithFec ? size_t{1360} : proto::kMaxLanVideoChunkPayload;
            if (manualOverride > 0)
            {
                return std::clamp<size_t>(static_cast<size_t>(manualOverride), 512, maxAllowed);
            }
            size_t payload = (std::min)(kTiers[m_ActiveTier], maxAllowed);
            if (congestedWan && payload > proto::kMaxWanCongestedVideoChunkPayload)
            {
                payload = proto::kMaxWanCongestedVideoChunkPayload;
            }
            return payload;
        }

        size_t ConfirmedPayload() const { return kTiers[m_ActiveTier]; }
        bool PeerSupportsProbe() const { return m_PeerSupportsProbe; }
        bool IsDone() const { return m_Done; }

    private:
        static constexpr size_t kNoTier = kTiers.size();

        size_t HighestAckedTier() const
        {
            for (size_t i = m_CeilingTier + 1; i-- > 0;)
            {
                if (m_Acked[i] && !m_HardFailed[i]) return i;
            }
            return kNoTier;
        }

        void Finalize(uint64_t nowMs)
        {
            m_Done = true;
            if (m_PeerSupportsProbe)
            {
                const size_t highest = HighestAckedTier();
                m_ActiveTier = (highest != kNoTier) ? highest : 0;
                // If transient loss forced us down to 912B without a local DF error at 1072B,
                // schedule a cautious reprobe so we don't stay stuck at 912B forever (H-2).
                if (m_ActiveTier == 0 && !m_HardFailed[kColdStartTier])
                {
                    m_ReprobeAtMs = nowMs + 45000ULL;
                }
            }
            else
            {
                // Peer ignored MtuProbe (older upstream build). Stay at safe 1072B unless local DF
                // or blackhole heuristic stepped lower.
                m_ActiveTier = (std::min)(m_ActiveTier, (std::min)(kColdStartTier, m_CeilingTier));
            }
        }

        int32_t m_Route = 0;
        uint32_t m_Migration = UINT32_MAX;
        size_t m_ActiveTier = kColdStartTier;
        size_t m_CeilingTier = kMaxTier;
        uint32_t m_MinValidProbeId = 0;
        bool m_PeerSupportsProbe = false;
        bool m_Done = false;
        uint32_t m_Round = 0;
        uint64_t m_NextProbeAtMs = 0;
        uint64_t m_FinalizeAtMs = 0;
        uint64_t m_ReprobeAtMs = 0;
        uint64_t m_LastBlackholeStepMs = 0;
        uint32_t m_LossHeuristicStreak = 0;
        uint64_t m_LossHeuristicSinceMs = 0;
        std::array<bool, kTiers.size()> m_Acked{};
        std::array<bool, kTiers.size()> m_HardFailed{};
    };
}
