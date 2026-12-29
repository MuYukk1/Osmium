#pragma once
#include <atomic>
#include <cstdint>
#include <chrono>

namespace osmium {
class LocalConsent {
    inline static std::atomic<int> depth{};
    inline static std::atomic<int64_t> releaseAfter{};
    static int64_t Now() {
        return std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
    }
public:
    static void Enter() { depth.fetch_add(1); }
    static void Leave() {
        releaseAfter.store(Now() + 500);
        int current = depth.load();
        while (current > 0 && !depth.compare_exchange_weak(current, current - 1)) {}
    }
    static bool Active() {
        if (depth.load() > 0) return true;
        const auto deadline = releaseAfter.load();
        return deadline != 0 && Now() < deadline;
    }
    static bool Blocks(uint8_t type) {
        return ((type >= 0x30 && type <= 0x3d) || type == 0x41 ||
                (type >= 0x45 && type <= 0x4f)) && Active();
    }
};
}
