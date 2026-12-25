#pragma once

#include "OsmiumFec.h"
#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

namespace osmium::video
{
    struct FecProtection
    {
        int percent;
        int minimum;
    };

    class VideoFecPolicy
    {
    public:
        void Reset()
        {
            std::lock_guard lock(m_Mutex);
            Clear();
        }

        void Observe(uint64_t nowMs, bool lan, uint32_t rttMs, uint32_t lossPermille)
        {
            std::lock_guard lock(m_Mutex);
            if (lan != m_Lan || nowMs < m_LastMs || nowMs - m_LastMs >= kFeedbackTimeoutMs)
                Clear();
            if (lossPermille || !rttMs || rttMs > (lan ? 35U : 180U) ||
                (m_MinRttMs && rttMs > m_MinRttMs + (std::max)(lan ? 10U : 20U, m_MinRttMs / 3)))
            {
                Clear();
                return;
            }
            if (m_LastMs == nowMs) return;
            m_Lan = lan;
            m_LastMs = nowMs;
            if (!m_MinRttMs || rttMs < m_MinRttMs) m_MinRttMs = rttMs;
            if (!m_Samples) m_FirstMs = nowMs;
            const unsigned required = lan ? 6U : 12U;
            if (m_Samples < required) ++m_Samples;
            if (m_Samples >= required && nowMs - m_FirstMs >= (lan ? 1500ULL : 3000ULL))
                m_ReducedUntilMs.store(nowMs + kFeedbackTimeoutMs, std::memory_order_relaxed);
        }

        FecProtection Select(uint64_t nowMs, bool lan, uint32_t lossPermille, bool keyFrame,
                             int congestion, size_t chunks) const
        {
            const int loss = static_cast<int>((std::min)(lossPermille, 1000U));
            if (!keyFrame && !loss && !congestion && nowMs < m_ReducedUntilMs.load(std::memory_order_relaxed))
            {
                if (chunks <= 2) return {0, 0};
                return {lan ? 2 : 5, 1};
            }
            if (lan) return {std::clamp(10 + loss * 2 / 10, 10, 40), 1};
            if (keyFrame) return {std::clamp(20 + loss * 25 / 100, 20, 45), 2};
            if (congestion >= 2) return {std::clamp(12 + loss * 8 / 100, 12, 20), 1};
            if (congestion == 1) return {std::clamp(15 + loss * 10 / 100, 15, 25), 1};
            return {std::clamp(15 + loss * 2 / 10, 15, 35), loss >= 15 ? 2 : 1};
        }

    private:
        void Clear()
        {
            m_ReducedUntilMs.store(0, std::memory_order_relaxed);
            m_Samples = 0;
            m_MinRttMs = 0;
            m_LastMs = 0;
        }

        static constexpr uint64_t kFeedbackTimeoutMs = 1000;
        std::mutex m_Mutex;
        std::atomic<uint64_t> m_ReducedUntilMs{0};
        uint64_t m_FirstMs = 0;
        uint64_t m_LastMs = 0;
        uint32_t m_MinRttMs = 0;
        unsigned m_Samples = 0;
        bool m_Lan = false;
    };

    struct VideoFecPlan
    {
        struct Block
        {
            uint16_t start;
            uint8_t dataCount;
            uint8_t parityCount;
        };

        std::vector<Block> blocks;
        std::vector<uint8_t> parity;
        size_t shardBytes = 0;
        size_t parityTotal = 0;

        void Clear()
        {
            blocks.clear();
            parityTotal = 0;
            shardBytes = 0;
        }

        void Build(const uint8_t* data, size_t bytes, size_t chunks, FecProtection protection)
        {
            Clear();
            if (!data || !bytes || !chunks || chunks > UINT16_MAX || !protection.percent) return;
            const size_t stride = 1 + (bytes - 1) / chunks;
            if (stride > UINT16_MAX || (chunks - 1) * stride >= bytes) return;
            shardBytes = stride;
            constexpr size_t maxData = 120;
            const size_t count = (chunks + maxData - 1) / maxData;
            size_t start = 0;
            for (size_t b = 0; b < count; ++b)
            {
                const int k = static_cast<int>(chunks / count + (b < chunks % count ? 1 : 0));
                const int m = std::clamp((k * protection.percent + 99) / 100, protection.minimum,
                                         fec::kMaxBlockShards - k);
                blocks.push_back({static_cast<uint16_t>(start), static_cast<uint8_t>(k), static_cast<uint8_t>(m)});
                parityTotal += static_cast<size_t>(m);
                start += static_cast<size_t>(k);
            }
            parity.resize(parityTotal * shardBytes);
            const size_t lastOffset = (chunks - 1) * shardBytes;
            const size_t lastBytes = bytes - lastOffset;
            if (lastBytes < shardBytes)
            {
                m_Tail.assign(shardBytes, 0);
                std::memcpy(m_Tail.data(), data + lastOffset, lastBytes);
            }
            const uint8_t* inputs[fec::kMaxBlockShards];
            uint8_t* outputs[fec::kMaxBlockShards];
            size_t offset = 0;
            for (const auto& block : blocks)
            {
                for (int i = 0; i < block.dataCount; ++i)
                {
                    const size_t pos = (block.start + static_cast<size_t>(i)) * shardBytes;
                    inputs[i] = pos == lastOffset && lastBytes < shardBytes ? m_Tail.data() : data + pos;
                }
                for (int j = 0; j < block.parityCount; ++j)
                    outputs[j] = parity.data() + (offset + static_cast<size_t>(j)) * shardBytes;
                fec::Encode(inputs, block.dataCount, outputs, block.parityCount, shardBytes);
                offset += block.parityCount;
            }
        }

    private:
        std::vector<uint8_t> m_Tail;
    };
}
