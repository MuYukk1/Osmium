#pragma once

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace osmium::video
{
    // Universal reopen throttle for encoders that cannot hot-update bitrate without
    // tearing down and reopening the FFmpeg codec context (e.g., Intel QSV, AMD AMF, MF).
    struct BitrateReopenDecision
    {
        bool shouldReopen = false;
        bool severeDrop = false;
    };

    constexpr uint64_t kNonRuntimeBitrateReopenCooldownMs = 6500ULL;
    constexpr uint64_t kNonRuntimeBitrateSevereCooldownMs = 3500ULL;
    constexpr uint64_t kNonRuntimeProfileReopenCooldownMs = 4000ULL;
    constexpr int32_t kNonRuntimeBitrateMinDeltaPercent = 25;

    inline BitrateReopenDecision EvaluateBitrateReopen(
        bool supportsRuntimeBitrate,
        int32_t activeKbps,
        int32_t effectiveKbps,
        uint64_t reopenElapsedMs)
    {
        if (supportsRuntimeBitrate || activeKbps <= 0 || effectiveKbps <= 0 || effectiveKbps == activeKbps)
        {
            return {false, false};
        }

        const bool severeDrop = (static_cast<int64_t>(effectiveKbps) * 10LL <= static_cast<int64_t>(activeKbps) * 6LL);
        if (severeDrop)
        {
            return {reopenElapsedMs >= kNonRuntimeBitrateSevereCooldownMs, true};
        }

        const int64_t diff = std::abs(static_cast<int64_t>(effectiveKbps) - static_cast<int64_t>(activeKbps));
        const bool significantDelta =
            (diff * 100LL >= static_cast<int64_t>(activeKbps) * kNonRuntimeBitrateMinDeltaPercent) ||
            (diff >= 1500LL && activeKbps <= 4000);
        if (!significantDelta)
        {
            return {false, false};
        }

        return {reopenElapsedMs >= kNonRuntimeBitrateReopenCooldownMs, false};
    }

    // Cross-process crash circuit breaker for hardware video encoders.
    // Arms a lightweight breadcrumb during high-risk phases (open, reopen, and first N frames),
    // disarms once frames encode cleanly or on graceful Shutdown(). If the process crashes
    // inside a buggy driver/FFmpeg DLL, the next launch detects the leftover breadcrumb and
    // demotes or disables zero-copy for that (encoder, gpu) pair for 24 hours.
    class EncoderCrashGuard
    {
    public:
        static constexpr int64_t kPenaltyTtlSeconds = 24LL * 3600LL;
        static constexpr uint32_t kHealthyFramesToDisarm = 30U;

        struct Penalty
        {
            int level = 0; // 1 = disable zero-copy + soft demote, >= 2 = hard demote behind other encoders
            int64_t expiresAtUnix = 0;
        };

        static EncoderCrashGuard& Instance()
        {
            static EncoderCrashGuard s_Guard;
            return s_Guard;
        }

        void EnsureInitialized(const std::string& dataDir)
        {
            std::lock_guard<std::mutex> lock(m_Mutex);
            if (dataDir.empty()) return;
            if (m_Initialized && m_DataDir == dataDir) return;

            m_DataDir = dataDir;
            m_Initialized = true;
            m_Penalties.clear();

            const int64_t nowSec = NowUnixSec();
            LoadPenaltiesLocked(nowSec);
            InspectStaleBreadcrumbLocked(nowSec);
        }

        void Arm(const std::string& dataDir, const std::string& encoderName, const std::string& gpuId, bool d3dInput)
        {
            EnsureInitialized(dataDir);
            std::lock_guard<std::mutex> lock(m_Mutex);
            if (m_DataDir.empty() || encoderName.empty()) return;

            m_Armed = true;
            m_ArmedKey = MakeKey(encoderName, gpuId);
            const auto path = BreadcrumbPathLocked();
            std::ofstream out(path, std::ios::binary | std::ios::trunc);
            if (out.is_open())
            {
                out << SanitizeField(encoderName) << "|"
                    << SanitizeField(gpuId) << "|"
                    << (d3dInput ? 1 : 0) << "|"
                    << NowUnixSec() << "\n";
                out.flush();
            }
        }

        void Disarm()
        {
            std::lock_guard<std::mutex> lock(m_Mutex);
            if (!m_Armed) return;
            m_Armed = false;
            m_ArmedKey.clear();
            if (!m_DataDir.empty())
            {
                std::error_code ec;
                std::filesystem::remove(BreadcrumbPathLocked(), ec);
            }
        }

        void RecordRuntimeFailure(const std::string& dataDir, const std::string& encoderName, const std::string& gpuId,
                                  bool d3dInput)
        {
            EnsureInitialized(dataDir);
            std::lock_guard<std::mutex> lock(m_Mutex);
            if (encoderName.empty()) return;
            const int64_t nowSec = NowUnixSec();
            const std::string key = MakeKey(encoderName, gpuId);
            auto& entry = m_Penalties[key];
            if (entry.expiresAtUnix <= nowSec) entry.level = 0;
            entry.level = std::min(3, entry.level + (d3dInput ? 1 : 2));
            entry.expiresAtUnix = nowSec + kPenaltyTtlSeconds;
            if (!m_DataDir.empty()) SavePenaltiesLocked(nowSec);
        }

        int GetPenaltyLevel(const std::string& dataDir, const std::string& encoderName, const std::string& gpuId)
        {
            EnsureInitialized(dataDir);
            std::lock_guard<std::mutex> lock(m_Mutex);
            const int64_t nowSec = NowUnixSec();
            const std::string key = MakeKey(encoderName, gpuId);
            auto it = m_Penalties.find(key);
            if (it == m_Penalties.end()) return 0;
            if (it->second.expiresAtUnix <= nowSec)
            {
                m_Penalties.erase(it);
                return 0;
            }
            return it->second.level;
        }

        int GetMaxPenaltyForGpu(const std::string& dataDir, const std::string& gpuId)
        {
            EnsureInitialized(dataDir);
            std::lock_guard<std::mutex> lock(m_Mutex);
            const int64_t nowSec = NowUnixSec();
            int maxLevel = 0;
            const std::string suffix = "|" + SanitizeField(gpuId);
            for (const auto& kv : m_Penalties)
            {
                if (kv.second.expiresAtUnix <= nowSec) continue;
                if (kv.first.size() >= suffix.size() &&
                    kv.first.compare(kv.first.size() - suffix.size(), suffix.size(), suffix) == 0)
                {
                    maxLevel = (std::max)(maxLevel, kv.second.level);
                }
            }
            return maxLevel;
        }

        std::string ConsumeLastDetectedCrashSummary()
        {
            std::lock_guard<std::mutex> lock(m_Mutex);
            std::string summary = std::move(m_LastCrashSummary);
            m_LastCrashSummary.clear();
            return summary;
        }

    private:
        static int64_t NowUnixSec()
        {
            using namespace std::chrono;
            return duration_cast<seconds>(system_clock::now().time_since_epoch()).count();
        }

        static std::string SanitizeField(const std::string& s)
        {
            std::string out;
            out.reserve(s.size());
            for (char ch : s)
            {
                if (ch != '|' && ch != '\r' && ch != '\n') out.push_back(ch);
            }
            return out;
        }

        static std::string MakeKey(const std::string& encoderName, const std::string& gpuId)
        {
            return SanitizeField(encoderName) + "|" + SanitizeField(gpuId);
        }

        static std::filesystem::path Utf8Path(const std::string& utf8)
        {
            const auto* begin = reinterpret_cast<const char8_t*>(utf8.data());
            return std::filesystem::path(begin, begin + utf8.size());
        }

        std::filesystem::path BreadcrumbPathLocked() const
        {
            return Utf8Path(m_DataDir) / "encoder_crash_guard.txt";
        }

        std::filesystem::path PenaltiesPathLocked() const
        {
            return Utf8Path(m_DataDir) / "encoder_penalties.txt";
        }

        void LoadPenaltiesLocked(int64_t nowSec)
        {
            std::ifstream in(PenaltiesPathLocked(), std::ios::binary);
            if (!in.is_open()) return;
            std::string line;
            while (std::getline(in, line))
            {
                while (!line.empty() && (line.back() == '\r' || line.back() == '\n')) line.pop_back();
                if (line.empty()) continue;
                std::vector<std::string> parts;
                std::stringstream ss(line);
                std::string tok;
                while (std::getline(ss, tok, '|')) parts.push_back(tok);
                if (parts.size() < 4) continue;
                const int level = std::atoi(parts[2].c_str());
                const int64_t expires = std::atoll(parts[3].c_str());
                if (level > 0 && expires > nowSec)
                {
                    m_Penalties[parts[0] + "|" + parts[1]] = Penalty{level, expires};
                }
            }
        }

        void SavePenaltiesLocked(int64_t nowSec)
        {
            std::ofstream out(PenaltiesPathLocked(), std::ios::binary | std::ios::trunc);
            if (!out.is_open()) return;
            for (const auto& kv : m_Penalties)
            {
                if (kv.second.expiresAtUnix <= nowSec || kv.second.level <= 0) continue;
                out << kv.first << "|" << kv.second.level << "|" << kv.second.expiresAtUnix << "\n";
            }
            out.flush();
        }

        void InspectStaleBreadcrumbLocked(int64_t nowSec)
        {
            const auto path = BreadcrumbPathLocked();
            std::ifstream in(path, std::ios::binary);
            if (!in.is_open()) return;
            std::string line;
            std::getline(in, line);
            in.close();
            std::error_code ec;
            std::filesystem::remove(path, ec);

            while (!line.empty() && (line.back() == '\r' || line.back() == '\n')) line.pop_back();
            if (line.empty()) return;

            std::vector<std::string> parts;
            std::stringstream ss(line);
            std::string tok;
            while (std::getline(ss, tok, '|')) parts.push_back(tok);
            if (parts.size() < 4) return;

            const std::string& enc = parts[0];
            const std::string& gpu = parts[1];
            const bool d3dInput = (std::atoi(parts[2].c_str()) != 0);
            const int64_t ts = std::atoll(parts[3].c_str());
            if (enc.empty() || ts <= 0 || nowSec - ts > kPenaltyTtlSeconds) return;

            const std::string key = enc + "|" + gpu;
            auto& entry = m_Penalties[key];
            if (entry.expiresAtUnix <= nowSec) entry.level = 0;
            entry.level = std::min(3, entry.level + (d3dInput ? 1 : 2));
            entry.expiresAtUnix = nowSec + kPenaltyTtlSeconds;
            SavePenaltiesLocked(nowSec);

            m_LastCrashSummary = enc + " (gpu=" + (gpu.empty() ? "auto" : gpu) +
                ", d3d=" + (d3dInput ? "1" : "0") + ", penalty=" + std::to_string(entry.level) + ")";
        }

        std::mutex m_Mutex;
        bool m_Initialized = false;
        bool m_Armed = false;
        std::string m_DataDir;
        std::string m_ArmedKey;
        std::string m_LastCrashSummary;
        std::unordered_map<std::string, Penalty> m_Penalties;
    };
}
