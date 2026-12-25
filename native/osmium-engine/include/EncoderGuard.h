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

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace osmium::video
{
    // Universal reopen throttle for encoders that cannot hot-update bitrate without
    // tearing down and reopening the FFmpeg codec context (e.g., Intel QSV, AMD AMF, MF).
    struct BitrateReopenDecision
    {
        bool shouldReopen = false;
        bool severeDrop = false;
    };

    constexpr uint64_t kNonRuntimeBitrateReopenCooldownMs = 6000ULL;
    constexpr uint64_t kNonRuntimeBitrateSevereCooldownMs = 3500ULL;
    constexpr uint64_t kNonRuntimeBitrateCatchupCooldownMs = 12000ULL;
    constexpr uint64_t kNonRuntimeProfileReopenCooldownMs = 4000ULL;
    constexpr int32_t kNonRuntimeBitrateMinDeltaPercent = 15;

    inline BitrateReopenDecision EvaluateBitrateReopen(
        bool supportsRuntimeBitrate,
        int32_t activeKbps,
        int32_t effectiveKbps,
        uint64_t reopenElapsedMs,
        int32_t configuredKbps = 0,
        int32_t floorKbps = 0,
        bool sendPressure = false)
    {
        if (supportsRuntimeBitrate || activeKbps <= 0 || effectiveKbps <= 0 || effectiveKbps == activeKbps)
        {
            return {false, false};
        }

        const int64_t diff = std::abs(static_cast<int64_t>(effectiveKbps) - static_cast<int64_t>(activeKbps));
        const bool severeDrop =
            (static_cast<int64_t>(effectiveKbps) * 10LL <= static_cast<int64_t>(activeKbps) * 6LL) ||
            (sendPressure && effectiveKbps < activeKbps && diff * 100LL >= static_cast<int64_t>(activeKbps) * 10LL);
        if (severeDrop)
        {
            return {reopenElapsedMs >= kNonRuntimeBitrateSevereCooldownMs, true};
        }

        // Catch-up guarantee (C-1): after 12s, apply any pending target change so
        // VideoBitrateProbe (which checks applied == current) can never deadlock.
        if (reopenElapsedMs >= kNonRuntimeBitrateCatchupCooldownMs)
        {
            return {true, false};
        }

        const bool hitBoundary = (configuredKbps > 0 && effectiveKbps == configuredKbps) ||
                                 (floorKbps > 0 && effectiveKbps == floorKbps);
        const bool significantDelta =
            (diff * 100LL >= static_cast<int64_t>(activeKbps) * kNonRuntimeBitrateMinDeltaPercent) ||
            (hitBoundary && diff * 100LL >= static_cast<int64_t>(activeKbps) * 8LL) ||
            (diff >= 1200LL && activeKbps <= 4000);
        if (!significantDelta)
        {
            return {false, false};
        }

        return {reopenElapsedMs >= kNonRuntimeBitrateReopenCooldownMs, false};
    }

    // Cross-process crash circuit breaker for hardware video encoders.
    // Uses per-PID breadcrumb files + live-PID verification so concurrent processes
    // never falsely penalize each other, and disarms after 5 healthy frames so static
    // desktops do not linger armed.
    class EncoderCrashGuard
    {
    public:
        static constexpr int64_t kPenaltyTtlSeconds = 24LL * 3600LL;
        static constexpr uint32_t kHealthyFramesToDisarm = 5U;

        struct Penalty
        {
            int level = 0; // 1 = disable zero-copy + soft demote, >= 2 = defer behind MF/SW encoders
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
            InspectStaleBreadcrumbsLocked(nowSec);
        }

        bool Arm(const std::string& dataDir, const std::string& encoderName, const std::string& gpuId, bool d3dInput)
        {
            EnsureInitialized(dataDir);
            std::lock_guard<std::mutex> lock(m_Mutex);
            if (m_DataDir.empty() || encoderName.empty()) return false;

            const auto path = OwnBreadcrumbPathLocked();
            std::ofstream out(path, std::ios::binary | std::ios::trunc);
            if (!out.is_open()) return false;
            out << SanitizeField(encoderName) << "|"
                << SanitizeField(gpuId) << "|"
                << (d3dInput ? 1 : 0) << "|"
                << NowUnixSec() << "|"
                << CurrentPid() << "\n";
            out.flush();
            m_Armed = true;
            m_ArmedKey = MakeKey(encoderName, gpuId);
            return true;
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
                std::filesystem::remove(OwnBreadcrumbPathLocked(), ec);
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
        static uint32_t CurrentPid()
        {
#ifdef _WIN32
            return static_cast<uint32_t>(GetCurrentProcessId());
#else
            return 0U;
#endif
        }

        static bool IsProcessAlive(uint32_t pid)
        {
            if (pid == 0) return false;
            if (pid == CurrentPid()) return true;
#ifdef _WIN32
            HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
            if (!h)
            {
                // ERROR_ACCESS_DENIED means the process exists under a higher privilege (e.g. SYSTEM service).
                return GetLastError() == ERROR_ACCESS_DENIED;
            }
            DWORD exitCode = 0;
            const bool alive = GetExitCodeProcess(h, &exitCode) && exitCode == STILL_ACTIVE;
            CloseHandle(h);
            return alive;
#else
            return false;
#endif
        }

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

        std::filesystem::path OwnBreadcrumbPathLocked() const
        {
            return Utf8Path(m_DataDir) / ("encoder_crash_guard_" + std::to_string(CurrentPid()) + ".txt");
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
            const auto finalPath = PenaltiesPathLocked();
            const auto tmpPath = Utf8Path(m_DataDir) /
                ("encoder_penalties_" + std::to_string(CurrentPid()) + ".tmp");
            {
                std::ofstream out(tmpPath, std::ios::binary | std::ios::trunc);
                if (!out.is_open()) return;
                for (const auto& kv : m_Penalties)
                {
                    if (kv.second.expiresAtUnix <= nowSec || kv.second.level <= 0) continue;
                    out << kv.first << "|" << kv.second.level << "|" << kv.second.expiresAtUnix << "\n";
                }
                out.flush();
                if (!out.good()) return;
            }
#ifdef _WIN32
            if (!MoveFileExW(tmpPath.c_str(), finalPath.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
            {
                std::error_code ec;
                std::filesystem::remove(tmpPath, ec);
            }
#else
            std::error_code ec;
            std::filesystem::rename(tmpPath, finalPath, ec);
#endif
        }

        void InspectStaleBreadcrumbsLocked(int64_t nowSec)
        {
            std::error_code ec;
            const auto dir = Utf8Path(m_DataDir);
            if (!std::filesystem::exists(dir, ec)) return;

            bool updated = false;
            for (const auto& entry : std::filesystem::directory_iterator(dir, ec))
            {
                if (!entry.is_regular_file(ec)) continue;
                const std::string name = entry.path().filename().string();
                const bool isLegacy = (name == "encoder_crash_guard.txt");
                const bool isPerPid = (name.rfind("encoder_crash_guard_", 0) == 0 && name.ends_with(".txt"));
                if (!isLegacy && !isPerPid) continue;

                std::ifstream in(entry.path(), std::ios::binary);
                if (!in.is_open()) continue;
                std::string line;
                std::getline(in, line);
                in.close();

                while (!line.empty() && (line.back() == '\r' || line.back() == '\n')) line.pop_back();
                std::vector<std::string> parts;
                std::stringstream ss(line);
                std::string tok;
                while (std::getline(ss, tok, '|')) parts.push_back(tok);

                if (parts.size() >= 5)
                {
                    const uint32_t pid = static_cast<uint32_t>(std::strtoul(parts[4].c_str(), nullptr, 10));
                    if (IsProcessAlive(pid))
                    {
                        // Still running in another live process (e.g., service host) — do NOT touch!
                        continue;
                    }
                }

                std::filesystem::remove(entry.path(), ec);
                if (parts.size() < 4) continue;

                const std::string& enc = parts[0];
                const std::string& gpu = parts[1];
                const bool d3dInput = (std::atoi(parts[2].c_str()) != 0);
                const int64_t ts = std::atoll(parts[3].c_str());
                if (enc.empty() || ts <= 0 || nowSec - ts > kPenaltyTtlSeconds) continue;

                const std::string key = enc + "|" + gpu;
                auto& p = m_Penalties[key];
                if (p.expiresAtUnix <= nowSec) p.level = 0;
                p.level = std::min(3, p.level + (d3dInput ? 1 : 2));
                p.expiresAtUnix = nowSec + kPenaltyTtlSeconds;
                updated = true;

                m_LastCrashSummary = enc + " (gpu=" + (gpu.empty() ? "auto" : gpu) +
                    ", d3d=" + (d3dInput ? "1" : "0") + ", penalty=" + std::to_string(p.level) + ")";
            }

            if (updated) SavePenaltiesLocked(nowSec);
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
