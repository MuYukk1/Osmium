#pragma once

#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>

namespace osmium
{
    struct AdvancedTuningState
    {
        std::atomic<int32_t> kcpIntervalMs{10};
        std::atomic<int32_t> kcpMinRtoMs{20};
        std::atomic<int32_t> kcpWndSize{128};
        std::atomic<int32_t> swapChainBufferCount{2};
        std::atomic<int32_t> presentSyncMode{0};
        std::atomic<int32_t> swDecodeThreads{4};
        std::atomic<int32_t> hostGpuZeroCopyEncode{1};
        std::atomic<int32_t> hostFecMode{0};
        std::atomic<int32_t> hostCaptureMode{0};
    };

    inline AdvancedTuningState& GetAdvancedTuning()
    {
        static AdvancedTuningState s_State;
        return s_State;
    }

    enum class NetworkAdapterPolicy : int32_t
    {
        Auto = 0,
        PreferSelected = 1,
        OnlySelected = 2
    };

    struct NetworkPreferencesState
    {
        std::atomic<int32_t> packetSizeOverride{0}; // 0 = Auto (PLPMTUD), 512..1380 = fixed payload bytes
        std::atomic<int32_t> adapterPolicy{0};      // NetworkAdapterPolicy
        mutable std::mutex mutex;
        std::string preferredAdapterId;
        std::string dataDirectory;

        std::string GetPreferredAdapterId() const
        {
            std::lock_guard<std::mutex> lock(mutex);
            return preferredAdapterId;
        }

        void SetPreferredAdapterId(const char* id)
        {
            std::lock_guard<std::mutex> lock(mutex);
            preferredAdapterId = id ? std::string(id) : std::string();
        }

        std::string GetDataDirectory() const
        {
            std::lock_guard<std::mutex> lock(mutex);
            return dataDirectory;
        }

        void SetDataDirectory(const char* path)
        {
            std::lock_guard<std::mutex> lock(mutex);
            dataDirectory = path ? std::string(path) : std::string();
        }
    };

    inline NetworkPreferencesState& GetNetworkPreferences()
    {
        static NetworkPreferencesState s_Prefs;
        return s_Prefs;
    }
}
