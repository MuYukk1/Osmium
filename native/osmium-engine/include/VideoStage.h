#pragma once

#include <algorithm>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>
#include <system_error>
#include <thread>
#include <utility>

namespace osmium::video
{
    template<class Job>
    class VideoStage
    {
    public:
        explicit VideoStage(std::function<void(Job&)> consume, void (*initialize)() = nullptr)
            : m_Consume(std::move(consume))
        {
            try
            {
                m_Worker = std::thread([this, initialize] {
                    if (initialize) initialize();
                    Run();
                });
            }
            catch (const std::system_error&)
            {
            }
        }

        ~VideoStage()
        {
            if (!m_Worker.joinable()) return;
            {
                std::lock_guard lock(m_Mutex);
                m_Stopping = true;
            }
            m_Ready.notify_one();
            m_Worker.join();
        }

        bool Threaded() const { return m_Worker.joinable(); }

        void Wait()
        {
            std::unique_lock lock(m_Mutex);
            m_Idle.wait(lock, [this] { return !m_Busy; });
        }

        bool WaitFor(std::chrono::milliseconds timeout)
        {
            std::unique_lock lock(m_Mutex);
            return m_Idle.wait_for(lock, timeout, [this] { return !m_Busy; });
        }

        void Submit(Job&& job)
        {
            if (!Threaded())
            {
                m_Consume(job);
                return;
            }
            {
                std::unique_lock lock(m_Mutex);
                m_Idle.wait(lock, [this] { return !m_Busy; });
                m_Job = std::move(job);
                m_Busy = true;
            }
            m_Ready.notify_one();
        }

    private:
        void Run()
        {
            std::unique_lock lock(m_Mutex);
            for (;;)
            {
                m_Ready.wait(lock, [this] { return m_Busy || m_Stopping; });
                if (!m_Busy) return;
                lock.unlock();
                m_Consume(m_Job);
                m_Job = Job{};
                lock.lock();
                m_Busy = false;
                m_Idle.notify_one();
            }
        }

        std::function<void(Job&)> m_Consume;
        std::mutex m_Mutex;
        std::condition_variable m_Ready;
        std::condition_variable m_Idle;
        Job m_Job{};
        bool m_Stopping = false;
        bool m_Busy = false;
        std::thread m_Worker;
    };

    // Bound the cached desktop wait during interaction without changing the
    // first-frame budget, the fixed-rate policy or the idle backoff.
    constexpr int CachedFrameWaitMs(int initialMs, bool fixedRate, uint64_t nowMs, uint64_t inputMs)
    {
        if (fixedRate) return std::clamp(initialMs / 4, 1, 6);
        if (!inputMs || (nowMs >= inputMs && nowMs - inputMs >= 150)) return -1;
        return std::clamp(initialMs / 4, 1, 4);
    }

    class LanDesktopRefresh
    {
    public:
        struct Decision
        {
            bool encode = false;
            bool keyFrame = false;
        };

        Decision Observe(uint64_t now, bool updated, uint64_t input, uint64_t lastKeyFrame)
        {
            if (updated)
            {
                const bool interacting = input && now >= input && now - input <= 300;
                if (!interacting || now < lastUpdateMs || now - lastUpdateMs > 250) updates = 0;
                if (interacting && updates < 3) ++updates;
                lastUpdateMs = now;
                nextRefreshMs = now + 20;
                return {};
            }
            if (updates < 2 || now < nextRefreshMs) return {};
            const auto age = now - lastUpdateMs;
            if (age >= 160)
            {
                const bool refresh = updates >= 3 && age < 500 &&
                    (!lastKeyFrame || (now >= lastKeyFrame && now - lastKeyFrame >= 2000));
                updates = 0;
                return {refresh, refresh};
            }
            if (age > 70) return {};
            nextRefreshMs = now + 20;
            return {true, false};
        }

    private:
        uint64_t lastUpdateMs = 0;
        uint64_t nextRefreshMs = 0;
        unsigned updates = 0;
    };

    struct StageTiming
    {
        std::uint64_t sumUs = 0;
        std::uint64_t maxUs = 0;
        std::uint32_t samples = 0;
        std::array<std::uint32_t, 513> buckets{};

        void Record(std::uint64_t elapsedUs)
        {
            sumUs += elapsedUs;
            if (elapsedUs > maxUs) maxUs = elapsedUs;
            ++samples;
            const auto bucket = elapsedUs <= 64000 ? (elapsedUs + 249) / 250 :
                256 + (elapsedUs - 64000 + 3999) / 4000;
            ++buckets[bucket < buckets.size() ? bucket : buckets.size() - 1];
        }

        double MeanMs() const { return samples ? sumUs / (1000.0 * samples) : 0.0; }
        double MaxMs() const { return maxUs / 1000.0; }

        double PercentileMs(std::uint32_t percent) const
        {
            const auto rank = (samples * percent + 99) / 100;
            std::uint32_t count = 0;
            for (std::size_t i = 0; i + 1 < buckets.size(); ++i)
            {
                count += buckets[i];
                if (count >= rank) return i <= 256 ? i * 0.25 : 64.0 + (i - 256) * 4.0;
            }
            return MaxMs();
        }
    };
}
