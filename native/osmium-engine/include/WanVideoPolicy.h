#pragma once

#include <algorithm>
#include <cstdint>

namespace osmium::video
{
    struct WanVideoProfile
    {
        int maxBitrateKbps;
        int width;
        int height;
        int fps;
    };

    inline constexpr WanVideoProfile kWanVideoProfiles[] = {
        {2600, 1280, 720, 30},
        {6000, 1920, 1080, 60},
        {11000, 2560, 1440, 90},
        {0, 0, 0, 0},
    };
    inline constexpr int kWanFullProfile = sizeof(kWanVideoProfiles) / sizeof(kWanVideoProfiles[0]) - 1;
    inline constexpr int kWanHighFpsProbeCeiling = kWanVideoProfiles[kWanFullProfile - 1].maxBitrateKbps * 5 / 4 + 1;
    inline constexpr int kWanMinBitrateKbps = 500;
    inline constexpr int kRelayRecoveryCeilingKbps = 8000;

    constexpr int DecreaseWanBitrateKbps(int bitrateKbps, int percent)
    {
        return (std::max)(kWanMinBitrateKbps, bitrateKbps * percent / 100);
    }

    constexpr int StartWanBitrateKbps(int ceilingKbps)
    {
        return (std::min)(ceilingKbps, std::clamp(ceilingKbps / 4, 1500, 4500));
    }

    constexpr int UpdateBitrateLimit(int current, int oldLimit, int newLimit, bool uncongestedLan)
    {
        if (uncongestedLan && current == oldLimit) return newLimit;
        return (std::min)(current, newLimit);
    }

    enum class BitrateProbePath { Wan, Lan, Relay };

    class RelayRateGuard
    {
    public:
        bool TakePressureSample(uint64_t eventMs)
        {
            if (eventMs <= lastPressureMs) return false;
            lastPressureMs = eventMs;
            return true;
        }

        int Observe(uint64_t now, uint32_t rtt, uint32_t baseline, uint32_t loss, bool pressure, bool loaded)
        {
            if (now - lastSample > 1300) noisy = 0;
            lastSample = now;
            const bool delayed = loaded && baseline && rtt > baseline + (std::max)(35U, baseline / 3);
            const bool stalled = loaded && rtt >= 750;
            noisy = pressure || loss >= 6 || delayed ? (std::min)(noisy + 1, 4) : 0;
            if (loss >= 100 || stalled || (pressure && delayed && rtt >= baseline + 100)) return 3;
            if (loss >= 25 || (pressure && delayed) || (noisy >= 2 && (pressure || (delayed && rtt >= baseline + 100)))) return 2;
            return noisy >= 2 || loss >= 15 ? 1 : 0;
        }

        int Cut(uint64_t now, int current, int floor, int severity)
        {
            const int percent = severity == 3 ? 45 : (severity == 2 ? 65 : 85);
            const int next = (std::max)(floor, current * percent / 100);
            holdUntil = now + 20000;
            safeLimit = (std::max)(next, current * 82 / 100);
            return next;
        }

        int Ceiling(uint64_t now, int configured) const
        {
            return now < holdUntil ? (std::min)(configured, safeLimit) : configured;
        }

    private:
        int noisy = 0;
        int safeLimit = 0;
        uint64_t lastPressureMs = 0;
        uint64_t lastSample = 0;
        uint64_t holdUntil = 0;
    };

    class VideoBitrateProbe
    {
    public:
        void Reset(uint64_t now)
        {
            *this = {};
            lastChangeMs = now;
        }

        int Interrupt(uint64_t now, int current)
        {
            cleanSinceMs = 0;
            cleanSamples = 0;
            if (!previousKbps) return current;
            const int rollback = (std::min)(current, previousKbps);
            if (current > previousKbps) {
                rejectedKbps = current;
                cautiousUntilMs = now + 12'000;
            }
            previousKbps = 0;
            failures = (std::min)(failures + 1U, 4U);
            retryAtMs = now + (1250ULL << failures);
            lastChangeMs = now;
            return rollback;
        }

        void Cut(uint64_t now)
        {
            Interrupt(now, 0);
            retryAtMs = (std::max)(retryAtMs, now + uint64_t{1400});
        }

        int Observe(uint64_t now, uint32_t rttMs, uint32_t lossPermille, int offeredVideoKbps,
                    int current, int applied, int ceiling, bool disruptiveEncoder, bool pressured,
                    BitrateProbePath path = BitrateProbePath::Wan, bool highFps = false)
        {
            const bool relay = path == BitrateProbePath::Relay;
            const bool lan = path == BitrateProbePath::Lan;
            if (pressured || lossPermille >= 20) return Interrupt(now, current);
            if (!rttMs) return current;
            CheckTimeout(now);
            if (lastFeedbackMs && now - lastFeedbackMs > (lan ? 2500ULL : FeedbackTimeout())) {
                cleanSinceMs = 0;
                cleanSamples = 0;
            }
            lastFeedbackMs = now;
            const bool hasEnoughTraffic = offeredVideoKbps >= current / 3;
            const bool lightVideo = path == BitrateProbePath::Wan && highFps && !hasEnoughTraffic &&
                offeredVideoKbps > 0 && lossPermille == 0 && failures == 0 && now >= cautiousUntilMs &&
                current < kWanHighFpsProbeCeiling;
            if (!lan && !hasEnoughTraffic && previousKbps && !lightVideo) FinishUnverifiedProbe(now);
            if (relay) {
                const uint32_t previousRttMs = lastRelayRttMs;
                lastRelayRttMs = rttMs;
                if (olderRelayRttMs) {
                    rttMs = std::clamp(rttMs, (std::min)(olderRelayRttMs, previousRttMs),
                                       (std::max)(olderRelayRttMs, previousRttMs));
                } else if (previousRttMs) {
                    const uint32_t lowRttMs = (std::min)(rttMs, previousRttMs);
                    rttMs = (std::max)(rttMs, previousRttMs);
                    if (rttMs > lowRttMs + (std::max)(35U, lowRttMs / 3) && hasEnoughTraffic)
                        return Interrupt(now, current);
                }
                olderRelayRttMs = previousRttMs;
            }
            if ((!relay || olderRelayRttMs) && (!bestRttMs || rttMs < bestRttMs)) bestRttMs = rttMs;
            const auto delayMargin = lan ? 50U : (relay ? 35U : 25U);
            const bool risingDelay = bestRttMs && rttMs > bestRttMs + (std::max)(delayMargin, bestRttMs / 3);
            const bool probeDelay = previousKbps && rttMs > probeRttMs + (std::max)(20U, probeRttMs / 4);
            if (risingDelay || probeDelay || lossPermille > 6) {
                cleanSinceMs = 0;
                cleanSamples = 0;
                if (hasEnoughTraffic && ++noisySamples >= 2) return Interrupt(now, current);
                return current;
            }

            noisySamples = 0;
            if (!cleanSinceMs) cleanSinceMs = now;
            // Decay stale failure count after 15s of completely clean link so static desktops
            // can resume gentle clarity recovery after an earlier transient probe rejection.
            if (failures > 0 && now - cleanSinceMs >= 15000ULL)
            {
                --failures;
                cleanSinceMs = now - 3000ULL;
            }
            const bool gentleProbe = lightVideo && now - cleanSinceMs >= 1500 && now - lastChangeMs >= 900;
            const int lowTrafficCeiling = relay ? kRelayRecoveryCeilingKbps :
                (lan ? ceiling : (gentleProbe ? kWanHighFpsProbeCeiling : 0));
            const int recoveryCeiling = (std::min)(ceiling, lowTrafficCeiling);
            if (applied != current || (!hasEnoughTraffic && current > recoveryCeiling)) {
                cleanSamples = 0;
                return current;
            }
            if (previousKbps && now - lastChangeMs < (std::max)(200U, probeRttMs)) return current;
            cleanSamples = (std::min)(cleanSamples + 1U, 3U);
            const bool sustainedRelay = relay && current >= kRelayRecoveryCeilingKbps;
            const uint64_t settleMs = sustainedRelay ? (disruptiveEncoder ? 3200ULL : 2000ULL) : std::clamp<uint64_t>(rttMs * 2ULL + 200,
                disruptiveEncoder ? 850 : 450, disruptiveEncoder ? 2000 : 1600);
            if (previousKbps) {
                if (now - lastChangeMs < settleMs || cleanSamples < 2) return current;
                previousKbps = 0;
                if (failures) --failures;
            }
            const bool cautious = now < cautiousUntilMs;
            if (cautious) ceiling = (std::min)(ceiling, rejectedKbps * 9 / 10);
            const bool recovering = current < recoveryCeiling;
            const int relayStartTarget = (std::min)(recoveryCeiling, std::clamp(ceiling / 2, 2500, 5000));
            const bool fastRelayStart = relay && current < relayStartTarget && retryAtMs == 0;
            if (recovering) ceiling = (std::min)(ceiling, recoveryCeiling);
            if (!lan && !hasEnoughTraffic && (!recovering || offeredVideoKbps == 0)) return current;
            if (current >= ceiling || now < retryAtMs || cleanSamples < 2 ||
                now - cleanSinceMs < (fastRelayStart ? 200U : 250U) ||
                (!fastRelayStart && now - lastChangeMs < settleMs)) return current;

            const bool rapid = !gentleProbe && !cautious && failures == 0 && (!retryAtMs || now - cleanSinceMs >= 1400);
            const int step = lan && rapid ? (std::max)(current, 4000) :
                             sustainedRelay ? std::clamp(current / (disruptiveEncoder ? 6 : 14), 400, 1200) :
                             rapid ? std::clamp(current * 65 / 100,
                                               recovering ? 1200 : 500, recovering ? 3500 : 12000)
                                   : std::clamp(current / (disruptiveEncoder ? 4 : 5),
                                                disruptiveEncoder ? 500 : 120, 3500);
            previousKbps = current;
            lastChangeMs = now;
            probeRttMs = rttMs;
            cleanSamples = 0;
            const int probeCeiling = fastRelayStart ? (std::min)(ceiling, relayStartTarget) : ceiling;
            int nextBitrate = (std::min)(probeCeiling, current + step);
            // Snap to ceiling when close enough for disruptive encoders so we don't stall below target.
            if (disruptiveEncoder && !fastRelayStart && nextBitrate < probeCeiling &&
                (probeCeiling - nextBitrate) * 100 <= probeCeiling * 10)
            {
                nextBitrate = probeCeiling;
            }
            return nextBitrate;
        }

        void CheckTimeout(uint64_t now)
        {
            if (previousKbps && (now - lastFeedbackMs > FeedbackTimeout() || now - lastChangeMs > 4500))
                FinishUnverifiedProbe(now);
        }

    private:
        void FinishUnverifiedProbe(uint64_t now)
        {
            previousKbps = 0;
            cleanSinceMs = 0;
            cleanSamples = 0;
            noisySamples = 0;
            lastChangeMs = now;
        }

        uint64_t FeedbackTimeout() const { return std::clamp(bestRttMs * 4ULL + 700, 1300ULL, 3500ULL); }

        uint64_t lastChangeMs = 0;
        uint64_t lastFeedbackMs = 0;
        uint64_t cleanSinceMs = 0;
        uint64_t retryAtMs = 0;
        uint64_t cautiousUntilMs = 0;
        int previousKbps = 0;
        int rejectedKbps = 0;
        uint32_t bestRttMs = 0;
        uint32_t probeRttMs = 0;
        uint32_t olderRelayRttMs = 0;
        uint32_t lastRelayRttMs = 0;
        uint32_t cleanSamples = 0;
        uint32_t noisySamples = 0;
        uint32_t failures = 0;
    };

    constexpr int SelectWanVideoProfile(int current, int bitrateKbps, bool allowIncrease,
                                        int configuredBitrateKbps)
    {
        while (current > 0 && bitrateKbps <= kWanVideoProfiles[current - 1].maxBitrateKbps)
            --current;
        while (allowIncrease && current < kWanFullProfile &&
               bitrateKbps > kWanVideoProfiles[current].maxBitrateKbps &&
               (bitrateKbps >= configuredBitrateKbps ||
                bitrateKbps > kWanVideoProfiles[current].maxBitrateKbps * 5 / 4))
            ++current;
        return current;
    }

    constexpr uint64_t WanPacingRateKbps(int bitrateKbps, int congestionLevel)
    {
        const auto rateKbps = static_cast<uint64_t>((std::max)(600, bitrateKbps));
        if (congestionLevel >= 2) return rateKbps;
        if (congestionLevel == 1) return rateKbps * 12 / 10;
        return rateKbps * 15 / 10;
    }

    struct WanPacketPacer
    {
        uint64_t nextSendUs = 0;

        constexpr uint64_t ReadyAt(uint64_t nowUs) const
        {
            return (std::max)(nowUs, nextSendUs);
        }

        constexpr void ScheduleNext(uint64_t nowUs, uint64_t wireBytes, uint64_t rateKbps)
        {
            const uint64_t spacingUs = (wireBytes * 8000 + rateKbps - 1) / rateKbps;
            const uint64_t creditUs = (std::min)(uint64_t{6000}, uint64_t{3 * 1200 * 8000} / rateKbps);
            const uint64_t earliestUs = nowUs - (std::min)(nowUs, creditUs);
            const auto spacingFloor = std::clamp<uint64_t>(1200ULL * 8000 / rateKbps, 12, 80);
            nextSendUs = (std::max)(earliestUs, nextSendUs) + (std::max)(spacingFloor, spacingUs);
        }
    };
}
