#pragma once



//








#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <numeric>
#include <random>
#include <string>
#include <vector>

namespace osmium::natpunch
{
    constexpr uint8_t kPunchFlagNominate = 0x01;
    constexpr uint64_t kRouterPressureCooldownMs = 30ULL * 60ULL * 1000ULL;

    enum class PunchBudgetProfile : uint8_t
    {
        Balanced,
        Conservative
    };

    inline const char* PunchBudgetProfileName(PunchBudgetProfile p)
    {
        return (p == PunchBudgetProfile::Conservative) ? "conservative" : "balanced";
    }

    enum class PeerPortCluster : uint8_t
    {
        Unknown,
        TightPba1k,
        MediumPba4k,
        Wide
    };

    inline PeerPortCluster ClassifyPortCluster(uint16_t h1, uint16_t h2)
    {
        if (h1 < 1024 || h2 < 1024 || h1 == h2) return PeerPortCluster::Unknown;
        const int diff = std::abs(static_cast<int>(h1) - static_cast<int>(h2));
        if (diff <= 1024 && (h1 >> 10) == (h2 >> 10)) return PeerPortCluster::TightPba1k;
        if (diff <= 4096) return PeerPortCluster::MediumPba4k;
        return PeerPortCluster::Wide;
    }

    
    
    
    
    inline std::atomic<bool>& ConservativePunchOverrideFlag()
    {
        static std::atomic<bool> flag{false};
        return flag;
    }

    inline std::atomic<uint64_t>& RouterPressureUntilMsFlag()
    {
        static std::atomic<uint64_t> untilMs{0};
        return untilMs;
    }

    inline void SetConservativePunchMode(bool enabled)
    {
        ConservativePunchOverrideFlag().store(enabled, std::memory_order_relaxed);
    }

    inline bool IsConservativePunchOverride()
    {
        return ConservativePunchOverrideFlag().load(std::memory_order_relaxed);
    }

    inline void RecordRouterNatPressure(uint64_t nowMs, uint64_t cooldownMs = kRouterPressureCooldownMs)
    {
        const uint64_t target = nowMs + cooldownMs;
        uint64_t prev = RouterPressureUntilMsFlag().load(std::memory_order_relaxed);
        while (prev < target &&
               !RouterPressureUntilMsFlag().compare_exchange_weak(prev, target, std::memory_order_relaxed))
        {
        }
    }

    inline void ClearRouterNatPressure()
    {
        RouterPressureUntilMsFlag().store(0, std::memory_order_relaxed);
    }

    inline PunchBudgetProfile GetEffectivePunchProfile(uint64_t nowMs)
    {
        if (IsConservativePunchOverride()) return PunchBudgetProfile::Conservative;
        if (nowMs < RouterPressureUntilMsFlag().load(std::memory_order_relaxed))
        {
            return PunchBudgetProfile::Conservative;
        }
        return PunchBudgetProfile::Balanced;
    }

    struct StunSchedule
    {
        uint64_t fallbackMs;
        uint64_t quietMs;
        uint64_t deadlineMs;
    };

    inline StunSchedule PlanStun(uint64_t start, bool background, bool hasAlternative)
    {
        const bool balanced = !background && GetEffectivePunchProfile(start) == PunchBudgetProfile::Balanced;
        const uint64_t deadline = start + 950;
        if (!balanced) return {start + 270, deadline, deadline};
        return {start + 75, start + (hasAlternative ? 280 : 500), deadline};
    }

    // Remember a slow, unsuccessful gateway discovery only on the very same
    // dual-stack network. Never cache a mapping, public port or STUN result.
    struct GatewayDiscoveryMiss
    {
        uint32_t local = 0;
        uint32_t gateway = 0;
        std::array<uint8_t, 16> address{};
        uint64_t expires = 0;

        bool Matches(uint32_t lan, uint32_t gw, const std::array<uint8_t, 16>& v6, uint64_t now) const
        {
            return lan && gw && now < expires && local == lan && gateway == gw && address == v6;
        }
    };

    enum class NatKind : uint8_t
    {
        Unknown,
        Cone,
        SymEasy,
        SymHard
    };

    enum class NatFiltering : uint8_t
    {
        Unknown,
        FullCone,
        RestrictedCone,
        PortRestricted
    };

    inline const char* NatKindName(NatKind k)
    {
        switch (k)
        {
        case NatKind::Cone: return "cone";
        case NatKind::SymEasy: return "sym-easy";
        case NatKind::SymHard: return "sym-hard";
        default: return "unknown";
        }
    }

    inline const char* NatFilteringName(NatFiltering f)
    {
        switch (f)
        {
        case NatFiltering::FullCone: return "full-cone";
        case NatFiltering::RestrictedCone: return "restricted-cone";
        case NatFiltering::PortRestricted: return "port-restricted";
        default: return "unknown";
        }
    }

    struct StunObservation
    {
        int sendSeq = -1; 
        uint32_t serverIp = 0; 
        uint16_t serverPort = 0;
        uint32_t mappedIp = 0; 
        uint16_t mappedPort = 0;
    };

    struct NatInfo
    {
        NatKind kind = NatKind::Unknown;
        NatFiltering filtering = NatFiltering::Unknown;
        int delta = 0; 
        uint32_t publicIp = 0; 
        uint16_t basePort = 0; 
        uint16_t portSpan = 0; 
        bool portPreserving = false;
        bool multipleExits = false;
        bool remapped = false;
    };

    constexpr int kMaxEasyStep = 15;
    constexpr int kMaxEasySpan = 32;
    constexpr const char* kNatTypePrefix = "nat-s";

    inline NatInfo ClassifyNat(const std::vector<StunObservation>& raw, uint16_t extraBindPort = 0,
                               uint16_t localPrimaryPort = 0, uint16_t extraLocalPort = 0)
    {
        std::vector<StunObservation> obs;
        bool remapped = false;
        for (const auto& o : raw)
        {
            if (o.mappedPort == 0) continue;
            bool dup = false;
            for (const auto& e : obs)
            {
                if (e.serverIp == o.serverIp && e.serverPort == o.serverPort)
                {
                    remapped |= e.mappedIp != o.mappedIp || e.mappedPort != o.mappedPort;
                    dup = true;
                    break;
                }
            }
            if (!dup) obs.push_back(o);
        }

        NatInfo info;
        if (obs.empty()) return info;

        
        
        
        
        struct IpGroup
        {
            uint32_t ip = 0;
            int minSeq = 0x7fffffff;
            std::vector<StunObservation> items;
        };
        std::vector<IpGroup> groups;
        for (const auto& o : obs)
        {
            IpGroup* found = nullptr;
            for (auto& g : groups)
            {
                if (g.ip == o.mappedIp)
                {
                    found = &g;
                    break;
                }
            }
            if (!found)
            {
                groups.push_back(IpGroup{o.mappedIp, o.sendSeq >= 0 ? o.sendSeq : 0x7fffffff, {o}});
            }
            else
            {
                if (o.sendSeq >= 0 && o.sendSeq < found->minSeq) found->minSeq = o.sendSeq;
                found->items.push_back(o);
            }
        }

        info.multipleExits = groups.size() > 1;
        info.remapped = remapped;
        const IpGroup* bestGroup = &groups.front();
        for (const auto& g : groups)
        {
            if (g.items.size() > bestGroup->items.size() ||
                (g.items.size() == bestGroup->items.size() && g.minSeq < bestGroup->minSeq))
            {
                bestGroup = &g;
            }
        }

        const std::vector<StunObservation>& active =
            (groups.size() == 1 || bestGroup->items.size() >= 2) ? bestGroup->items : obs;

        const StunObservation* latest = &active.front();
        for (const auto& o : active)
        {
            if (o.sendSeq > latest->sendSeq) latest = &o;
        }
        info.publicIp = latest->mappedIp;
        info.basePort = latest->mappedPort;
        if (obs.size() < 2) return info;

        
        if (groups.size() > 1 && bestGroup->items.size() < 2)
        {
            info.kind = NatKind::SymHard;
            info.portSpan = 65535;
            return info;
        }

        bool samePort = true;
        uint16_t minPort = active.front().mappedPort;
        uint16_t maxPort = active.front().mappedPort;
        for (const auto& o : active)
        {
            samePort &= (o.mappedPort == active.front().mappedPort);
            minPort = (std::min)(minPort, o.mappedPort);
            maxPort = (std::max)(maxPort, o.mappedPort);
        }
        uint16_t effMin = minPort;
        uint16_t effMax = maxPort;
        if (extraBindPort != 0)
        {
            effMin = (std::min)(effMin, extraBindPort);
            effMax = (std::max)(effMax, extraBindPort);
        }
        info.portSpan = static_cast<uint16_t>(effMax - effMin);
        if (samePort)
        {
            if (std::any_of(active.begin(), active.end(), [&](const StunObservation& o)
            {
                return o.serverIp != active.front().serverIp;
            }))
            {
                info.kind = NatKind::Cone;
            }
            return info;
        }

        info.kind = NatKind::SymHard;

        
        
        
        
        if (extraBindPort >= 1024 && extraLocalPort >= 1024 && extraBindPort == extraLocalPort)
        {
            bool primaryMatched = (localPrimaryPort == 0);
            if (!primaryMatched)
            {
                for (const auto& o : active)
                {
                    if (o.mappedPort == localPrimaryPort)
                    {
                        primaryMatched = true;
                        break;
                    }
                }
            }
            if (primaryMatched)
            {
                info.portPreserving = true;
            }
        }

        
        std::vector<StunObservation> seq;
        for (const auto& o : active)
        {
            if (o.sendSeq >= 0) seq.push_back(o);
        }
        std::sort(seq.begin(), seq.end(),
                  [](const StunObservation& a, const StunObservation& b) { return a.sendSeq < b.sendSeq; });

        int seqDelta = 0;
        bool seqMonotonic = false;
        if (seq.size() >= 2)
        {
            int sumPorts = 0, sumSeq = 0, sign = 0;
            bool ok = true;
            for (size_t i = 1; i < seq.size(); ++i)
            {
                const int dp = static_cast<int>(seq[i].mappedPort) - static_cast<int>(seq[i - 1].mappedPort);
                const int ds = seq[i].sendSeq - seq[i - 1].sendSeq;
                if (dp == 0 || ds <= 0 || std::abs(dp) > kMaxEasyStep * ds)
                {
                    ok = false;
                    break;
                }
                const int s = dp > 0 ? 1 : -1;
                if (sign != 0 && s != sign)
                {
                    ok = false;
                    break;
                }
                sign = s;
                sumPorts += dp;
                sumSeq += ds;
            }
            if (ok && sign != 0 && sumSeq > 0)
            {
                seqDelta = (sumPorts + sign * (sumSeq / 2)) / sumSeq;
                if (seqDelta == 0) seqDelta = sign;
                seqDelta = std::clamp(seqDelta, -kMaxEasyStep, kMaxEasyStep);
                seqMonotonic = true;
            }
        }

        
        
        
        if (extraBindPort != 0 && static_cast<int>(maxPort) - static_cast<int>(minPort) <= kMaxEasySpan)
        {
            if (extraBindPort > maxPort && static_cast<int>(extraBindPort - maxPort) < 100)
            {
                info.kind = NatKind::SymEasy;
                info.delta = (seqMonotonic && seqDelta > 0) ? seqDelta : 1;
                info.basePort = extraBindPort;
                return info;
            }
            if (extraBindPort < minPort && static_cast<int>(minPort - extraBindPort) < 100)
            {
                info.kind = NatKind::SymEasy;
                info.delta = (seqMonotonic && seqDelta < 0) ? seqDelta : -1;
                info.basePort = extraBindPort;
                return info;
            }
            
            return info;
        }

        if (seqMonotonic)
        {
            info.kind = NatKind::SymEasy;
            info.delta = seqDelta;
        }
        return info;
    }

    
    
    
    // For a single, already wide symmetric mapping, a further bind can only
    // increase the span. It cannot make the mapping port-preserving if no
    // primary observation matches the local port. Keep the probe whenever it
    // can still change the classification or the selected IPv4 punch plan.
    inline bool ExtraBindMayHelp(const NatInfo& info, const std::vector<StunObservation>& obs,
                                 uint16_t localPort, bool foregroundDualStack)
    {
        if (!foregroundDualStack || !localPort || info.kind != NatKind::SymHard ||
            info.multipleExits || info.remapped || info.portSpan <= 4096 || obs.size() < 3)
            return true;
        return std::any_of(obs.begin(), obs.end(), [&](const auto& sample)
        {
            return sample.mappedIp != info.publicIp || sample.mappedPort == localPort;
        });
    }

    inline uint16_t NatCandidatePort(const std::vector<StunObservation>& obs, uint16_t srflxPort,
                                     uint32_t targetIp = 0, uint16_t preferredPort = 0)
    {
        if (preferredPort != 0 && preferredPort != srflxPort) return preferredPort;
        int bestSeq = -2;
        uint16_t port = 0;
        for (const auto& o : obs)
        {
            if (o.mappedPort == 0 || o.mappedPort == srflxPort) continue;
            if (targetIp != 0 && o.mappedIp != targetIp) continue;
            if (o.sendSeq > bestSeq)
            {
                bestSeq = o.sendSeq;
                port = o.mappedPort;
            }
        }
        return port;
    }

    inline std::string EncodeNatType(const NatInfo& info)
    {
        if (info.kind == NatKind::SymHard) return info.portPreserving ? "nat-shp" : "nat-sh";
        if (info.kind != NatKind::SymEasy) return {};
        char buf[16];
        std::snprintf(buf, sizeof(buf), "nat-s%+d", info.delta);
        return buf;
    }

    inline bool DecodeNatType(const std::string& type, NatKind& kind, int& delta,
                              bool* outPortPreserving = nullptr)
    {
        if (outPortPreserving) *outPortPreserving = false;
        if (type.rfind(kNatTypePrefix, 0) != 0) return false;
        const std::string rest = type.substr(5);
        if (rest == "h")
        {
            kind = NatKind::SymHard;
            delta = 0;
            return true;
        }
        if (rest == "hp")
        {
            kind = NatKind::SymHard;
            delta = 0;
            if (outPortPreserving) *outPortPreserving = true;
            return true;
        }
        if (rest.size() < 2 || (rest[0] != '+' && rest[0] != '-')) return false;
        char* end = nullptr;
        const long d = std::strtol(rest.c_str(), &end, 10);
        if (!end || *end != '\0' || d == 0 || std::labs(d) > kMaxEasyStep) return false;
        kind = NatKind::SymEasy;
        delta = static_cast<int>(d);
        return true;
    }

    enum class PunchMode : uint8_t
    {
        Standard,           
        SymToCone_SymSide,  
        SymToCone_ConeSide, 
        BothEasySym,        
        PortPreservingBoth, 
        SymToSymHard        
    };

    inline const char* PunchModeName(PunchMode mode)
    {
        switch (mode)
        {
        case PunchMode::SymToCone_SymSide: return "sym->cone(sym)";
        case PunchMode::SymToCone_ConeSide: return "sym->cone(cone)";
        case PunchMode::BothEasySym: return "easy-sym<->easy-sym";
        case PunchMode::PortPreservingBoth: return "port-preserving<->port-preserving";
        case PunchMode::SymToSymHard: return "sym<->sym-hard";
        default: return "standard";
        }
    }

    
    
    inline uint16_t DeterministicPunchBasePort(const uint8_t sessionToken[16])
    {
        uint32_t h = 2166136261u;
        if (sessionToken)
        {
            for (int i = 0; i < 16; ++i)
            {
                h ^= sessionToken[i];
                h *= 16777619u;
            }
        }
        return static_cast<uint16_t>(41000u + (h % 16000u));
    }

    struct PunchPlan
    {
        PunchMode mode = PunchMode::Standard;
        PunchBudgetProfile profile = PunchBudgetProfile::Balanced;
        int extraSockets = 0;               
        bool useDeterministicLocalPorts = false; 
        bool sweepPorts = false;            
        int sweepPortsPerSocket = 0;        
        int sweepPortsPerSocketRetry = 0;   
        int sweepSpreadMs = 1800;           
        int sweepDelayMs = 0;               
        bool sprayPeerPorts = false;        
        std::vector<uint16_t> peerPorts;
        std::vector<uint16_t> anchorWave0;  
        std::vector<uint16_t> anchorWave1;  
        int anchorWave1DelayMs = 300;
        int minTimeoutMs = 0;

        bool IsDefault() const { return mode == PunchMode::Standard; }
    };

    inline int SweepPortsForAttempt(const PunchPlan& plan, int attempt)
    {
        return (attempt <= 1) ? plan.sweepPortsPerSocket : plan.sweepPortsPerSocketRetry;
    }

    inline bool RefreshSweepForAttempt(const PunchPlan& plan, int attempt, uint16_t first, uint16_t second)
    {
        return attempt == 1 ||
            (plan.mode == PunchMode::SymToSymHard && ClassifyPortCluster(first, second) == PeerPortCluster::TightPba1k);
    }

    constexpr int kSprayIntervalMs = 140;

    
    
    
    
    
    
    
    constexpr int kSymToConeSockets = 96;
    constexpr int kSymToConeSocketsConservative = 64;
    constexpr int kSymToConeSocketsPba = 32;
    constexpr int kSymToConeSocketsPbaConservative = 20;
    constexpr int kSymToConeSweepPorts = 1800;
    constexpr int kSymToConeSweepPortsConservative = 1200;
    constexpr int kSymToConeSweepPortsPba = 768;
    constexpr int kSymToConeSweepPortsPbaConservative = 512;
    constexpr int kSymToConeSweepSpreadMs = 1800;

    constexpr int kBothEasySymSockets = 84;
    constexpr int kBothEasySymSocketsConservative = 64;
    constexpr int kBothEasySymFallbackPortsPerSocket = 16;
    constexpr int kBothEasySymFallbackPortsPerSocketRetry = 8;
    constexpr int kBothEasySymFallbackSpreadMs = 1500;

    constexpr int kHardSymSocketsPba4k = 48;
    constexpr int kHardSymPortsPba4k = 34;
    constexpr int kHardSymPortsPba4kRetry = 24;
    constexpr int kHardSymSpreadMsPba4k = 2100;

    constexpr int kHardSymSocketsPba1k = 32;
    constexpr int kHardSymPortsPba1k = 32;
    constexpr int kHardSymPortsPba1kRetry = 22;
    constexpr int kHardSymSpreadMsPba1k = 1900;

    constexpr int kHardSymSocketsWide = 16;
    constexpr int kHardSymPortsWide = 18;
    constexpr int kHardSymSpreadMsWide = 1600;

    constexpr int kHardSymSocketsConservative = 24;
    constexpr int kHardSymPortsConservative = 22;
    constexpr int kHardSymPortsConservativeRetry = 8;
    constexpr int kHardSymSpreadMsConservative = 2000;

    
    constexpr int kHardSymSockets = kHardSymSocketsPba4k;
    constexpr int kHardSymPortsPerSocket = kHardSymPortsPba4k;
    constexpr int kHardSymSpreadMs = kHardSymSpreadMsPba4k;
    constexpr int kBlastSockets = kSymToConeSockets;
    constexpr int kBlastPortsPerSocket = kHardSymPortsPerSocket;
    constexpr int kBlastSpreadMs = kHardSymSpreadMs;

    inline std::vector<uint16_t> PredictWindow(uint16_t base, int delta, int maxPorts, int backMargin = 0)
    {
        std::vector<uint16_t> out;
        if (base == 0 || delta == 0 || maxPorts <= 0) return out;
        const int sign = delta > 0 ? 1 : -1;
        const int step = std::abs(delta);
        const int span = (std::min)(maxPorts, (std::max)(step * 40, 120));

        
        
        if (step > 1)
        {
            for (int k = step; k <= span; k += step)
            {
                const int p = static_cast<int>(base) + sign * k;
                if (p < 1024 || p > 65535) break;
                out.push_back(static_cast<uint16_t>(p));
            }
            for (int k = 1; k <= span; ++k)
            {
                if ((k % step) == 0) continue;
                const int p = static_cast<int>(base) + sign * k;
                if (p < 1024 || p > 65535) break;
                out.push_back(static_cast<uint16_t>(p));
            }
        }
        else
        {
            for (int k = 1; k <= span; ++k)
            {
                const int p = static_cast<int>(base) + sign * k;
                if (p < 1024 || p > 65535) break;
                out.push_back(static_cast<uint16_t>(p));
            }
        }

        for (int b = 1; b <= backMargin; ++b)
        {
            const int p = static_cast<int>(base) - sign * b;
            if (p < 1024 || p > 65535) break;
            out.push_back(static_cast<uint16_t>(p));
        }
        return out;
    }

    
    
    
    
    inline std::vector<uint16_t> BuildEasySymAnchorBand(uint16_t base, int delta, int stepOffset)
    {
        std::vector<uint16_t> out;
        if (base == 0 || delta == 0) return out;
        const int clampedDelta = std::clamp(delta, -kMaxEasyStep, kMaxEasyStep);
        const int target = std::clamp(static_cast<int>(base) + stepOffset * clampedDelta, 1024, 65535);
        out.push_back(static_cast<uint16_t>(target));
        return out;
    }

    
    
    
    
    
    
    
    
    
    
    
    
    
    inline PunchPlan PlanPunch(
        const NatInfo& local,
        NatKind peerKind,
        int peerDelta,
        uint16_t peerBasePort,
        uint16_t peerAltPort = 0,
        PunchBudgetProfile profile = PunchBudgetProfile::Balanced,
        bool peerPortPreserving = false)
    {
        auto isSym = [](NatKind k) { return k == NatKind::SymEasy || k == NatKind::SymHard; };
        const bool localSym = isSym(local.kind);
        const bool peerSym = isSym(peerKind);
        const bool conservative = (profile == PunchBudgetProfile::Conservative);

        PunchPlan plan;
        plan.profile = profile;
        if (!localSym && !peerSym)
        {
            return plan; 
        }

        
        
        if (localSym && peerSym)
        {
            const bool localPp = (local.kind == NatKind::SymHard && local.portPreserving);
            const bool peerPp = (peerKind == NatKind::SymHard && peerPortPreserving);
            if (localPp && peerPp)
            {
                plan.mode = PunchMode::PortPreservingBoth;
                plan.extraSockets = 24;
                plan.useDeterministicLocalPorts = true;
                plan.sweepPorts = false;
                plan.minTimeoutMs = 2000;
                return plan;
            }
            if (localPp && !peerPp)
            {
                plan.mode = PunchMode::SymToCone_ConeSide;
                plan.extraSockets = 0;
                plan.sweepPorts = true;
                plan.sweepPortsPerSocket = conservative ? kSymToConeSweepPortsConservative : kSymToConeSweepPorts;
                plan.sweepPortsPerSocketRetry = plan.sweepPortsPerSocket;
                plan.sweepSpreadMs = conservative ? 2000 : kSymToConeSweepSpreadMs;
                if (peerKind == NatKind::SymEasy && peerDelta != 0 && peerBasePort != 0)
                {
                    plan.peerPorts = PredictWindow(peerBasePort, peerDelta, conservative ? 200 : 320, 16);
                    plan.sprayPeerPorts = true;
                    plan.sweepDelayMs = 350;
                }
                plan.minTimeoutMs = 2400;
                return plan;
            }
            if (!localPp && peerPp)
            {
                const bool localTightPba = (local.portSpan > 0 && local.portSpan <= 1024);
                plan.mode = PunchMode::SymToCone_SymSide;
                plan.extraSockets = localTightPba
                                        ? (conservative ? kSymToConeSocketsPbaConservative : kSymToConeSocketsPba)
                                        : (conservative ? kSymToConeSocketsConservative : kSymToConeSockets);
                plan.sweepPorts = false;
                plan.minTimeoutMs = 2400;
                return plan;
            }
        }

        if (localSym && !peerSym)
        {
            const bool localTightPba = (local.portSpan > 0 && local.portSpan <= 1024);
            plan.mode = PunchMode::SymToCone_SymSide;
            plan.extraSockets = localTightPba
                                    ? (conservative ? kSymToConeSocketsPbaConservative : kSymToConeSocketsPba)
                                    : (conservative ? kSymToConeSocketsConservative : kSymToConeSockets);
            plan.sweepPorts = false;
            plan.minTimeoutMs = 2400;
            return plan;
        }

        if (!localSym && peerSym)
        {
            const PeerPortCluster peerCluster = ClassifyPortCluster(peerBasePort, peerAltPort);
            const bool peerTightPba = (peerCluster == PeerPortCluster::TightPba1k);
            plan.mode = PunchMode::SymToCone_ConeSide;
            plan.extraSockets = 0;
            plan.sweepPorts = true;
            plan.sweepPortsPerSocket = peerTightPba
                                           ? (conservative ? kSymToConeSweepPortsPbaConservative : kSymToConeSweepPortsPba)
                                           : (conservative ? kSymToConeSweepPortsConservative : kSymToConeSweepPorts);
            plan.sweepPortsPerSocketRetry = plan.sweepPortsPerSocket;
            plan.sweepSpreadMs = (conservative || peerTightPba) ? 2000 : kSymToConeSweepSpreadMs;
            if (peerKind == NatKind::SymEasy && peerDelta != 0 && peerBasePort != 0)
            {
                plan.peerPorts = PredictWindow(peerBasePort, peerDelta, conservative ? 200 : 320, 16);
                plan.sprayPeerPorts = true;
                plan.sweepDelayMs = 350;
            }
            else if (local.filtering == NatFiltering::FullCone ||
                     local.filtering == NatFiltering::RestrictedCone)
            {
                
                plan.sweepDelayMs = 120;
            }
            else if (local.filtering == NatFiltering::PortRestricted)
            {
                plan.sweepDelayMs = 40;
            }
            plan.minTimeoutMs = 2400;
            return plan;
        }

        
        if (local.kind == NatKind::SymEasy && peerKind == NatKind::SymEasy &&
            peerDelta != 0 && peerBasePort != 0)
        {
            
            
            
            plan.mode = PunchMode::BothEasySym;
            plan.extraSockets = conservative ? kBothEasySymSocketsConservative : kBothEasySymSockets;
            plan.anchorWave0 = BuildEasySymAnchorBand(peerBasePort, peerDelta, conservative ? 35 : 45);
            plan.anchorWave1 = BuildEasySymAnchorBand(peerBasePort, peerDelta, conservative ? 125 : 165);
            plan.anchorWave1DelayMs = 300;
            plan.peerPorts = PredictWindow(peerBasePort, peerDelta, conservative ? 96 : 160, 8);
            plan.sweepPorts = true;
            plan.sweepDelayMs = 700;
            plan.sweepPortsPerSocket = conservative ? 8 : kBothEasySymFallbackPortsPerSocket;
            plan.sweepPortsPerSocketRetry = conservative ? 4 : kBothEasySymFallbackPortsPerSocketRetry;
            plan.sweepSpreadMs = kBothEasySymFallbackSpreadMs;
            plan.minTimeoutMs = 2400;
            return plan;
        }

        plan.mode = PunchMode::SymToSymHard;
        plan.sweepPorts = true;
        plan.minTimeoutMs = 2400;

        const bool isHardVsEasy = (local.kind == NatKind::SymEasy) != (peerKind == NatKind::SymEasy);
        if (isHardVsEasy)
        {
            if (peerKind == NatKind::SymEasy && peerDelta != 0 && peerBasePort != 0)
            {
                plan.extraSockets = conservative ? 16 : 28;
                plan.peerPorts = PredictWindow(peerBasePort, peerDelta, conservative ? 96 : 160, 8);
                plan.sprayPeerPorts = true;
                plan.sweepDelayMs = 250;
                plan.sweepPortsPerSocket = conservative ? 14 : 22;
                plan.sweepPortsPerSocketRetry = conservative ? 6 : 10;
                plan.sweepSpreadMs = 2000;
            }
            else
            {
                plan.extraSockets = conservative ? 20 : 32;
                plan.sweepPortsPerSocket = conservative ? 16 : 24;
                plan.sweepPortsPerSocketRetry = conservative ? 6 : 12;
                plan.sweepSpreadMs = 2000;
            }
            return plan;
        }

        
        
        
        const PeerPortCluster peerCluster = ClassifyPortCluster(peerBasePort, peerAltPort);
        const bool localWide = (local.portSpan > 4096);
        const bool localTight1k = (local.portSpan > 0 && local.portSpan <= 1024);

        if (localWide || peerCluster == PeerPortCluster::Wide)
        {
            plan.extraSockets = kHardSymSocketsWide;
            plan.sweepPortsPerSocket = conservative ? 10 : kHardSymPortsWide;
            plan.sweepPortsPerSocketRetry = 0; 
            plan.sweepSpreadMs = kHardSymSpreadMsWide;
            return plan;
        }

        if (conservative)
        {
            plan.extraSockets = kHardSymSocketsConservative;
            plan.sweepPortsPerSocket = kHardSymPortsConservative;
            plan.sweepPortsPerSocketRetry = kHardSymPortsConservativeRetry; 
            plan.sweepSpreadMs = kHardSymSpreadMsConservative;
            return plan;
        }

        if (peerCluster == PeerPortCluster::TightPba1k && (localTight1k || local.portSpan == 0))
        {
            plan.extraSockets = kHardSymSocketsPba1k;
            plan.sweepPortsPerSocket = kHardSymPortsPba1k;
            plan.sweepPortsPerSocketRetry = kHardSymPortsPba1kRetry; 
            plan.sweepSpreadMs = kHardSymSpreadMsPba1k;
            return plan;
        }

        if (peerCluster == PeerPortCluster::MediumPba4k || peerCluster == PeerPortCluster::TightPba1k)
        {
            plan.extraSockets = kHardSymSocketsPba4k;
            plan.sweepPortsPerSocket = kHardSymPortsPba4k;
            plan.sweepPortsPerSocketRetry = kHardSymPortsPba4kRetry; 
            plan.sweepSpreadMs = kHardSymSpreadMsPba4k;
            return plan;
        }

        
        plan.extraSockets = 32;
        plan.sweepPortsPerSocket = 24;
        plan.sweepPortsPerSocketRetry = 12;
        plan.sweepSpreadMs = 1900;
        return plan;
    }

    
    
    
    
    
    
    
    inline PunchPlan PlanBackgroundPunch(const NatInfo& local, NatKind peerKind, int peerDelta,
                                         uint16_t peerBasePort, uint16_t peerAltPort)
    {
        const bool localSymmetric = local.kind == NatKind::SymEasy || local.kind == NatKind::SymHard;
        const bool peerSymmetric = peerKind == NatKind::SymEasy || peerKind == NatKind::SymHard;
        if (peerBasePort < 1024 || localSymmetric == peerSymmetric || local.kind == NatKind::Unknown)
            return {};

        // Sweep only when two mappings agree on a narrow range. The symmetric peer
        // can instead try several local sockets against the advertised endpoint.
        if (peerSymmetric && (peerAltPort < 1024 || peerAltPort == peerBasePort ||
            std::abs(static_cast<int>(peerBasePort) - static_cast<int>(peerAltPort)) > 256))
            return {};

        PunchPlan plan = PlanPunch(local, peerKind, peerDelta, peerBasePort, peerAltPort,
                                   PunchBudgetProfile::Conservative);
        plan.extraSockets = (std::min)(plan.extraSockets, 16);
        plan.sweepPortsPerSocket = (std::min)(plan.sweepPortsPerSocket, 320);
        plan.sweepPortsPerSocketRetry = plan.sweepPortsPerSocket;
        if (plan.peerPorts.size() > 32) plan.peerPorts.resize(32);
        return plan;
    }

    class PortSweep
    {
    public:
        PortSweep(uint16_t hintPort1 = 0, uint16_t hintPort2 = 0,
                  const PunchPlan& plan = {}, NatKind peer = NatKind::Unknown, bool background = false)
        {
            const bool predicted = plan.mode == PunchMode::BothEasySym && !plan.peerPorts.empty();
            const bool repeat = plan.mode == PunchMode::SymToSymHard;
            const bool nearby = peer == NatKind::SymHard && (repeat || plan.mode == PunchMode::SymToCone_ConeSide);
            constexpr uint16_t kMinPort = 1024;
            constexpr uint16_t kMaxPort = 65535;
            constexpr size_t kTotalPorts = kMaxPort - kMinPort + 1;

            std::random_device rd;
            std::mt19937 rng((static_cast<uint32_t>(rd()) << 1) ^ static_cast<uint32_t>(rd()));

            auto validHint = [](uint16_t p) { return p >= kMinPort; };
            const bool hasH1 = validHint(hintPort1);
            const bool hasH2 = validHint(hintPort2);

            if (!hasH1 && !hasH2 && !predicted)
            {
                m_Ports.resize(kTotalPorts);
                std::iota(m_Ports.begin(), m_Ports.end(), kMinPort);
                std::shuffle(m_Ports.begin(), m_Ports.end(), rng);
                m_Cursor = rng() % m_Ports.size();
                return;
            }

            std::vector<uint8_t> used(kTotalPorts, 0);
            m_Ports.reserve(kTotalPorts);
            if (predicted)
            {
                for (uint16_t port : plan.peerPorts)
                {
                    if (port < kMinPort || used[port - kMinPort]) continue;
                    used[port - kMinPort] = 1;
                    m_Ports.push_back(port);
                }
            }
            auto appendRange = [&](uint16_t lo, uint16_t hi)
            {
                if (lo < kMinPort) lo = kMinPort;
                if (hi > kMaxPort) hi = kMaxPort;
                if (lo > hi) return;
                std::vector<uint16_t> chunk;
                chunk.reserve(static_cast<size_t>(hi - lo + 1));
                for (uint32_t p = lo; p <= hi; ++p)
                {
                    if (!used[p - kMinPort])
                    {
                        used[p - kMinPort] = 1;
                        chunk.push_back(static_cast<uint16_t>(p));
                    }
                }
                std::shuffle(chunk.begin(), chunk.end(), rng);
                m_Ports.insert(m_Ports.end(), chunk.begin(), chunk.end());
            };

            
            
            
            if (hasH1 && hasH2)
            {
                const int diff = std::abs(static_cast<int>(hintPort1) - static_cast<int>(hintPort2));
                if (nearby && diff <= 256)
                {
                    const int width = (std::max)(320, diff + 128);
                    const int midpoint = (static_cast<int>(hintPort1) + static_cast<int>(hintPort2)) / 2;
                    const int start = std::clamp(midpoint - width / 2, static_cast<int>(kMinPort),
                                                 static_cast<int>(kMaxPort) - width + 1);
                    // Try the measured cluster before the outer range, with the
                    // same packet budget, including across port block boundaries.
                    const int inner = (std::max)(64, 2 * diff);
                    if (inner < width)
                    {
                        const int lo = std::clamp(midpoint - inner / 2, start, start + width - inner);
                        appendRange(static_cast<uint16_t>(lo), static_cast<uint16_t>(lo + inner - 1));
                    }
                    appendRange(static_cast<uint16_t>(start), static_cast<uint16_t>(start + width - 1));
                    if (background) return; // At most 320 entries are consumed.
                    if (repeat)
                    {
                        auto window = m_Ports;
                        for (int pass = 0; pass < 2; ++pass)
                        {
                            std::shuffle(window.begin(), window.end(), rng);
                            m_Ports.insert(m_Ports.end(), window.begin(), window.end());
                        }
                    }
                }
                if (diff <= 256 && (hintPort1 >> 8) == (hintPort2 >> 8))
                {
                    const uint16_t blkLo = static_cast<uint16_t>(hintPort1 & ~255u);
                    appendRange(blkLo, static_cast<uint16_t>(blkLo + 255u));
                }
                if (diff <= 512 && (hintPort1 >> 9) == (hintPort2 >> 9))
                {
                    const uint16_t blkLo = static_cast<uint16_t>(hintPort1 & ~511u);
                    appendRange(blkLo, static_cast<uint16_t>(blkLo + 511u));
                }
                if (diff <= 1024 && (hintPort1 >> 10) == (hintPort2 >> 10))
                {
                    const uint16_t blkLo = static_cast<uint16_t>(hintPort1 & ~1023u);
                    appendRange(blkLo, static_cast<uint16_t>(blkLo + 1023u));
                }
                if (diff <= 2048 && (hintPort1 >> 11) == (hintPort2 >> 11))
                {
                    const uint16_t blkLo = static_cast<uint16_t>(hintPort1 & ~2047u);
                    appendRange(blkLo, static_cast<uint16_t>(blkLo + 2047u));
                }
                if (diff <= 4096 && (hintPort1 >> 12) == (hintPort2 >> 12))
                {
                    const uint16_t blkLo = static_cast<uint16_t>(hintPort1 & ~4095u);
                    appendRange(blkLo, static_cast<uint16_t>(blkLo + 4095u));
                }
                if (diff <= 4096)
                {
                    const int lo = (std::max)(static_cast<int>(kMinPort),
                                              static_cast<int>((std::min)(hintPort1, hintPort2)) - 2048);
                    const int hi = (std::min)(static_cast<int>(kMaxPort),
                                              static_cast<int>((std::max)(hintPort1, hintPort2)) + 2048);
                    appendRange(static_cast<uint16_t>(lo), static_cast<uint16_t>(hi));
                }
            }
            else if (hasH1 && !hasH2)
            {
                const int lo = (std::max)(static_cast<int>(kMinPort), static_cast<int>(hintPort1) - 1024);
                const int hi = (std::min)(static_cast<int>(kMaxPort), static_cast<int>(hintPort1) + 1024);
                appendRange(static_cast<uint16_t>(lo), static_cast<uint16_t>(hi));
            }

            auto allHintsIn = [&](uint16_t lo, uint16_t hi)
            {
                if (hasH1 && (hintPort1 < lo || hintPort1 > hi)) return false;
                if (hasH2 && (hintPort2 < lo || hintPort2 > hi)) return false;
                return hasH1 || hasH2;
            };

            
            if (allHintsIn(49152, 65535))
            {
                appendRange(49152, 65535);
            }
            
            if (allHintsIn(32768, 60999))
            {
                appendRange(32768, 60999);
            }
            
            appendRange(kMinPort, kMaxPort);
            m_Cursor = 0;
        }

        void Take(size_t n, std::vector<uint16_t>& out)
        {
            out.clear();
            for (size_t i = 0; i < n; ++i)
            {
                out.push_back(m_Ports[m_Cursor]);
                m_Cursor = (m_Cursor + 1) % m_Ports.size();
            }
        }

    private:
        std::vector<uint16_t> m_Ports;
        size_t m_Cursor = 0;
    };

    
    inline int SweepProbesDue(uint64_t elapsedMs, int totalPorts, int spreadMs)
    {
        if (totalPorts <= 0) return 0;
        if (spreadMs <= 0 || elapsedMs >= static_cast<uint64_t>(spreadMs)) return totalPorts;
        return (std::min)(totalPorts,
                          static_cast<int>(static_cast<int64_t>(totalPorts) * static_cast<int64_t>(elapsedMs) /
                                           spreadMs) + 1);
    }

    class PredictedPortProbes
    {
    public:
        static constexpr int kDurationMs = 400;

        template <typename Send>
        void SendDue(const std::vector<uint16_t>& ports, uint64_t elapsedMs, Send send)
        {
            const int count = static_cast<int>(ports.size());
            if (count == 0) return;
            constexpr int waveIntervalMs = 220;
            constexpr int waveSpreadMs = 180;
            constexpr int maxPerPoll = 16;
            int due = SweepProbesDue(elapsedMs, count, waveSpreadMs);
            if (elapsedMs >= waveIntervalMs)
                due = count + SweepProbesDue(elapsedMs - waveIntervalMs, count, waveSpreadMs);
            const int end = (std::min)(due, m_Sent + maxPerPoll);
            while (m_Sent < end)
            {
                send(ports[static_cast<size_t>(m_Sent % count)]);
                ++m_Sent;
            }
        }

    private:
        int m_Sent = 0;
    };

    inline std::vector<uint16_t> InitialPredictedPorts(NatKind peerKind, uint16_t port, int delta)
    {
        if (peerKind != NatKind::SymEasy || port < 1024 || delta == 0 ||
            delta < -kMaxEasyStep || delta > kMaxEasyStep)
        {
            return {};
        }
        std::vector<uint16_t> ports;
        constexpr int predictionSteps = 8;
        for (int step = 1; step <= predictionSteps; ++step)
        {
            const int next = static_cast<int>(port) + step * delta;
            if (next < 1024 || next > 65535) break;
            ports.push_back(static_cast<uint16_t>(next));
        }
        return ports;
    }

    inline int SweepStartMs(const PunchPlan& plan)
    {
        return plan.sprayPeerPorts
            ? (std::max)(plan.sweepDelayMs, PredictedPortProbes::kDurationMs)
            : plan.sweepDelayMs;
    }

    constexpr int kSweepAckGraceMs = 250;

    // Ordinary IPv4 and IPv6 candidates are probed in parallel. Only postpone
    // the extra IPv4 sockets and port sweep, and only within the existing budget.
    inline int PunchPlanDelayMs(const PunchPlan& plan, int requestedMs, bool likelySameLan,
                                bool publicIPv6, bool firstForegroundAttempt)
    {
        if (likelySameLan) return 380;
        if (!publicIPv6) return 0;
        constexpr int normalDelayMs = 100;
        if (!firstForegroundAttempt || plan.mode != PunchMode::SymToSymHard ||
            !plan.sweepPorts || plan.sprayPeerPorts)
            return normalDelayMs;

        constexpr int ipv6WindowMs = 450;
        const int available = (std::max)(requestedMs, plan.minTimeoutMs) -
            SweepStartMs(plan) - plan.sweepSpreadMs - kSweepAckGraceMs;
        return std::clamp(available, normalDelayMs, ipv6WindowMs);
    }

    inline bool HasPunchPlanWork(const PunchPlan& plan, int sweepBudget)
    {
        // A wide symmetric NAT retry has no sweep and no predicted ports.
        return !plan.IsDefault() && (plan.mode != PunchMode::SymToSymHard ||
            sweepBudget > 0 || plan.sprayPeerPorts);
    }

    inline int PunchTimeoutMs(const PunchPlan& plan, int requestedMs, int planDelayMs, int sweepBudget)
    {
        if (sweepBudget == 0) return (std::max)(requestedMs, plan.minTimeoutMs);
        const int sweepEndMs = planDelayMs + SweepStartMs(plan) + plan.sweepSpreadMs;
        return (std::max)({requestedMs, plan.minTimeoutMs, sweepEndMs + kSweepAckGraceMs});
    }

    // A wide symmetric NAT gets no second port sweep. On a dual-stack WAN,
    // keep listening across the usual 2.4 s retry boundary. Borrow only from
    // the idle part of the second attempt, never from its requested timeout.
    inline int DirectAttemptMs(const PunchPlan& plan, int requestedMs, int planDelayMs,
                               int attempt, bool foregroundIPv6)
    {
        const int budget = SweepPortsForAttempt(plan, attempt);
        const int normal = PunchTimeoutMs(plan, requestedMs, planDelayMs, budget);
        if (!foregroundIPv6 || attempt > 2 || plan.mode != PunchMode::SymToSymHard ||
            !plan.sweepPorts || plan.sprayPeerPorts || plan.sweepPortsPerSocketRetry != 0)
            return normal;
        const int borrow = std::clamp(plan.minTimeoutMs - (std::max)(requestedMs, 1800), 0, 600);
        return attempt == 1 ? normal + borrow : normal - borrow;
    }

    // Keep the original public addresses first. A second port for the same
    // address represents the already-bound wildcard socket, never a prediction.
    constexpr size_t kMaxPublicIPv6Candidates = 4;

    // Address6 is sockaddr_in6 supplied by the platform. The candidate has
    // already passed the local or opt-in peer address and type checks.
    template<class Address6, class Endpoint>
    inline bool ReadPublicIPv6(const Endpoint& candidate, Address6& address)
    {
        static_assert(sizeof(candidate.addr) >= sizeof(Address6));
        if (candidate.tier != 2 || candidate.type != "pub6" || candidate.addrLen != sizeof(Address6))
            return false;
        std::memcpy(&address, &candidate.addr, sizeof(address));
        return address.sin6_port != 0;
    }

    template<class Address6, class Endpoint>
    inline bool ContainsPublicIPv6Address(const std::vector<Endpoint>& candidates, const Address6& address)
    {
        return std::any_of(candidates.begin(), candidates.end(), [&](const auto& candidate)
        {
            Address6 existing{};
            return ReadPublicIPv6(candidate, existing) &&
                std::memcmp(&existing.sin6_addr, &address.sin6_addr, sizeof(address.sin6_addr)) == 0;
        });
    }

    struct IPv6ProbeTarget
    {
        size_t wildcardIndex;
        bool alternate;
    };

    // Once a normal pair has had several RTTs without any authenticated
    // response, periodically swap its destinations for one short window.
    // Each source still sends once per batch. A peer with only one port
    // always uses the original path, including when talking to an older build.
    inline bool CrossIPv6Pair(uint64_t elapsedMs, bool foreground, bool exactSource,
                              bool received, const IPv6ProbeTarget& target, size_t primary)
    {
        return foreground && exactSource && !received && !target.alternate &&
               target.wildcardIndex != primary && elapsedMs >= 150 && (elapsedMs - 150) % 300 < 100;
    }

    // Resolve pairs once, after filtering and sorting. Each primary still gets
    // all explicit source sockets, but one wildcard probe moves to its alternate.
    template<class Address6, class Endpoint>
    inline std::vector<IPv6ProbeTarget> PlanIPv6Targets(const std::vector<Endpoint>& candidates, bool enabled)
    {
        std::vector<IPv6ProbeTarget> targets;
        targets.reserve(candidates.size());
        std::array<size_t, kMaxPublicIPv6Candidates> publicIndices{};
        size_t count = 0;
        for (size_t i = 0; i < candidates.size(); ++i)
        {
            targets.push_back({i, false});
            Address6 current{};
            if (!enabled || count == publicIndices.size() || !ReadPublicIPv6(candidates[i], current)) continue;
            for (size_t j = 0; j < count; ++j)
            {
                const size_t primary = publicIndices[j];
                Address6 first{};
                ReadPublicIPv6(candidates[primary], first);
                if (std::memcmp(&current.sin6_addr, &first.sin6_addr, sizeof(first.sin6_addr)) != 0) continue;
                if (first.sin6_port != current.sin6_port && targets[primary].wildcardIndex == primary)
                    targets[primary].wildcardIndex = i;
                targets[i].alternate = true;
                break;
            }
            publicIndices[count++] = i;
        }
        return targets;
    }

    template<class Address6, class Endpoint>
    inline size_t AppendIPv6Fallbacks(std::vector<Endpoint>& candidates, bool enabled, uint16_t wildcardPort)
    {
        // The bridge keeps 24 entries. Leave room for its public IPv4 hint.
        constexpr size_t maxAdvertised = 23;
        const size_t original = candidates.size();
        if (!enabled || !wildcardPort || original >= maxAdvertised) return 0;
        size_t count = 0;
        for (const auto& candidate : candidates)
        {
            Address6 address{};
            if (ReadPublicIPv6(candidate, address)) ++count;
        }
        if (!count || count >= kMaxPublicIPv6Candidates) return 0;
        const auto targets = PlanIPv6Targets<Address6>(candidates, true);
        for (size_t i = 0; i < original && count < kMaxPublicIPv6Candidates && candidates.size() < maxAdvertised; ++i)
        {
            Address6 address{};
            if (targets[i].alternate || targets[i].wildcardIndex != i ||
                !ReadPublicIPv6(candidates[i], address) || address.sin6_port == wildcardPort) continue;
            address.sin6_port = wildcardPort; // network byte order
            auto fallback = candidates[i];
            std::memcpy(&fallback.addr, &address, sizeof(address));
            candidates.push_back(fallback);
            ++count;
        }
        return candidates.size() - original;
    }

    struct IPv6PunchStats
    {
        int probes = 0;
        int crossTx = 0;
        int sendFailures = 0;
        int lastError = 0;
        int pollErrorEvents = 0;
        int lastPollError = 0;
        int firstTxMs = -1;
        int firstRawRxMs = -1;
        int txBeforeRx = 0;
        int lastTxBeforeRxMs = -1;
        int maxTxGapMs = 0;
        int firstRxMs = -1;
        int firstAckMs = -1;
        int firstNominationMs = -1;

        // Count each successful probe, but measure pacing between the first
        // successful sends of consecutive batches, independent of socket count.
        void Sent(uint64_t elapsedMs, bool firstInBatch)
        {
            const int ms = static_cast<int>(elapsedMs);
            if (firstTxMs < 0) firstTxMs = ms;
            if (firstRxMs >= 0) return;
            ++txBeforeRx;
            lastTxBeforeRxMs = ms;
            if (!firstInBatch) return;
            if (lastBatchTxMs >= 0)
                maxTxGapMs = (std::max)(maxTxGapMs, ms - lastBatchTxMs);
            lastBatchTxMs = ms;
        }

        void ReceivedRaw(uint64_t elapsedMs)
        {
            if (firstRawRxMs < 0) firstRawRxMs = static_cast<int>(elapsedMs);
        }

        void Received(uint64_t elapsedMs, bool ack, bool nominated)
        {
            const int ms = static_cast<int>(elapsedMs);
            if (firstRxMs < 0) firstRxMs = ms;
            if (ack && firstAckMs < 0) firstAckMs = ms;
            if (nominated && firstNominationMs < 0) firstNominationMs = ms;
        }

    private:
        int lastBatchTxMs = -1;
    };

    constexpr uint64_t kMaxWanNominationGraceMs = 520;

    inline uint64_t NominationGraceMs(int tier, uint64_t timeToAckMs)
    {
        if (tier == 1) return 60;
        // Time to ACK includes NAT setup and can overestimate RTT. Cap its effect.
        return 240 + 2 * (std::min)(timeToAckMs, uint64_t{140});
    }

    enum class Carrier : uint8_t { Unknown, Telecom, Unicom, Mobile };
    enum class RegionPair : uint8_t { Unknown, SameCity, SameProvince, DifferentProvinces };

    struct MainlandProfile
    {
        Carrier carrier = Carrier::Unknown;
        RegionPair area = RegionPair::Unknown;
        bool crossCarrier = false;

        static MainlandProfile Decode(int hint)
        {
            if (hint < 0 || hint > 31) return {};
            return {static_cast<Carrier>(hint & 3), static_cast<RegionPair>((hint >> 2) & 3),
                    (hint & 16) != 0};
        }

        PunchBudgetProfile Budget(PunchBudgetProfile configured, const NatInfo& local, NatKind peer) const
        {
            if (carrier == Carrier::Unknown || configured == PunchBudgetProfile::Conservative)
                return configured;
            const bool hard = local.kind == NatKind::SymHard;
            const bool unstable = local.multipleExits || local.remapped;
            const bool wide = local.portSpan > 4096 && !local.portPreserving;
            const bool distant = crossCarrier || area == RegionPair::DifferentProvinces;
            if (unstable || (hard && wide) ||
                (carrier == Carrier::Mobile && (hard || (peer == NatKind::SymHard && distant))) ||
                (carrier == Carrier::Unicom && distant && (hard || peer == NatKind::SymHard)))
                return PunchBudgetProfile::Conservative;
            return configured;
        }

        uint64_t ConfirmationMs(int tier, uint64_t ackMs, const NatInfo& local, NatKind peer) const
        {
            const auto normal = NominationGraceMs(tier, ackMs);
            if (tier != 3 || local.kind != NatKind::Cone || local.multipleExits || local.remapped ||
                peer == NatKind::SymEasy || peer == NatKind::SymHard || ackMs > 90 ||
                crossCarrier || (area != RegionPair::SameCity && area != RegionPair::SameProvince))
                return normal;
            const uint64_t base = area == RegionPair::SameCity ? 150 : 185;
            const uint64_t margin = carrier == Carrier::Telecom ? 0 : 40;
            return carrier == Carrier::Unknown ? normal : (std::min)(normal, base + margin + 2 * ackMs);
        }

        uint32_t ElevatedRttMs() const
        {
            if (area == RegionPair::SameCity) return crossCarrier ? 135 : 110;
            if (area == RegionPair::SameProvince) return crossCarrier ? 165 : 145;
            return 180;
        }
    };

    inline uint64_t NominationRetryMs(int tier)
    {
        return tier == 1 ? 25 : 65;
    }

    inline int BlastProbesDue(uint64_t elapsedMs)
    {
        return SweepProbesDue(elapsedMs, kBlastPortsPerSocket, kBlastSpreadMs);
    }

    enum class IPv4Class : uint8_t
    {
        Invalid,
        Loopback,
        Lan,
        SharedCgnat,
        Public
    };

    inline IPv4Class ClassifyIPv4(uint32_t ipHost)
    {
        if ((ipHost >> 24) == 0 || ipHost >= 0xE0000000U) return IPv4Class::Invalid;
        if ((ipHost >> 24) == 127) return IPv4Class::Loopback;
        if ((ipHost & 0xFFC00000U) == 0x64400000U) return IPv4Class::SharedCgnat; 
        if ((ipHost >> 16) == 0xA9FEU) return IPv4Class::Invalid;                 
        if ((ipHost & 0xFFFE0000U) == 0xC6120000U) return IPv4Class::Invalid;     
        if ((ipHost & 0xFFFFFF00U) == 0xC0000000U ||
            (ipHost & 0xFFFFFF00U) == 0xC0000200U ||
            (ipHost & 0xFFFFFF00U) == 0xC6336400U ||
            (ipHost & 0xFFFFFF00U) == 0xCB007100U)
        {
            return IPv4Class::Invalid;
        }
        if ((ipHost >> 24) == 10 ||
            (ipHost & 0xFFF00000U) == 0xAC100000U ||
            (ipHost >> 16) == 0xC0A8U)
        {
            return IPv4Class::Lan;
        }
        return IPv4Class::Public;
    }

    inline bool IsSameSubnet24(uint32_t ipAHost, uint32_t ipBHost)
    {
        return ClassifyIPv4(ipAHost) == IPv4Class::Lan &&
               ClassifyIPv4(ipBHost) == IPv4Class::Lan &&
               (ipAHost & 0xFFFFFF00U) == (ipBHost & 0xFFFFFF00U);
    }

    
    inline bool IsValidStunMappedIPv4(uint32_t ipHost)
    {
        const IPv4Class cls = ClassifyIPv4(ipHost);
        return cls == IPv4Class::Public || cls == IPv4Class::Lan;
    }

    inline std::string ToLowerAscii(const char* text)
    {
        std::string out;
        if (!text) return out;
        for (const unsigned char* p = reinterpret_cast<const unsigned char*>(text); *p; ++p)
        {
            const unsigned char c = *p;
            out.push_back((c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : static_cast<char>(c));
        }
        return out;
    }

    
    
    inline bool IsLocalProxyAdapterText(const char* text)
    {
        const std::string lower = ToLowerAscii(text);
        if (lower.empty()) return false;
        static constexpr const char* kProxyTokens[] = {
            "clash", "mihomo", "metacube", "sing-box", "singbox", "v2ray", "xray",
            "shadowrocket", "nekoray", "nekobox", "hiddify", "v2tun", "tun2socks"
        };
        for (const char* tok : kProxyTokens)
        {
            if (lower.find(tok) != std::string::npos) return true;
        }
        return false;
    }

    
    
    inline bool IsHypervisorVirtualAdapterText(const char* text)
    {
        const std::string lower = ToLowerAscii(text);
        if (lower.empty()) return false;
        static constexpr const char* kVirtTokens[] = {
            "vethernet", "hyper-v", "wsl", "default switch", "vmware", "vmnet",
            "virtualbox", "vbox", "host-only", "docker", "npcap", "bluetooth",
            "teredo", "isatap", "km-test"
        };
        for (const char* tok : kVirtTokens)
        {
            if (lower.find(tok) != std::string::npos) return true;
        }
        return false;
    }

    inline bool IsVirtualMeshInterfaceName(const char* ifName)
    {
        const std::string lower = ToLowerAscii(ifName);
        if (lower.empty()) return false;
        if (IsLocalProxyAdapterText(lower.c_str())) return false;
        static constexpr const char* kPrefixes[] = {
            "tun", "utun", "tap", "wg", "tailscale", "zerotier", "zt", "easytier", "nebula", "headscale"
        };
        for (const char* prefix : kPrefixes)
        {
            if (lower.rfind(prefix, 0) == 0) return true;
        }
        return false;
    }

    inline bool IsVirtualMeshAdapterText(const char* text)
    {
        const std::string lower = ToLowerAscii(text);
        if (lower.empty()) return false;
        if (IsLocalProxyAdapterText(lower.c_str())) return false;
        static constexpr const char* kTokens[] = {
            "tailscale", "wireguard", "wintun", "zerotier", "easytier", "nebula", "headscale"
        };
        for (const char* tok : kTokens)
        {
            if (lower.find(tok) != std::string::npos) return true;
        }
        return false;
    }

    inline bool ClassifyLocalIPv4Candidate(uint32_t ipHost, bool isVirtualMesh, const char*& outType, int& outTier)
    {
        const IPv4Class cls = ClassifyIPv4(ipHost);
        if (cls == IPv4Class::Invalid || cls == IPv4Class::Loopback) return false;
        if (cls == IPv4Class::SharedCgnat)
        {
            if (!isVirtualMesh) return false;
            outType = "vpn4";
            outTier = 4;
            return true;
        }
        if (cls == IPv4Class::Lan)
        {
            outType = isVirtualMesh ? "vpn4" : "lan4";
            outTier = isVirtualMesh ? 4 : 1;
            return true;
        }
        if (isVirtualMesh) return false;
        outType = "pub4";
        outTier = 3;
        return true;
    }

    inline bool ClassifyPeerIPv4Candidate(uint32_t ipHost, const std::string& candType, int& outTier)
    {
        const IPv4Class cls = ClassifyIPv4(ipHost);
        if (cls == IPv4Class::Invalid) return false;
        if (cls == IPv4Class::SharedCgnat)
        {
            if (candType != "vpn4") return false;
            outTier = 4;
            return true;
        }
        if (cls == IPv4Class::Loopback)
        {
            outTier = 1;
            return true;
        }
        if (cls == IPv4Class::Lan)
        {
            outTier = (candType == "vpn4") ? 4 : 1;
            return true;
        }
        outTier = 3;
        return true;
    }

    inline int ClassifyIncomingIPv4Tier(uint32_t ipHost)
    {
        const IPv4Class cls = ClassifyIPv4(ipHost);
        if (cls == IPv4Class::Lan || cls == IPv4Class::Loopback) return 1;
        if (cls == IPv4Class::SharedCgnat) return 4;
        return 3;
    }

    inline bool IsPublicDynamicIPv6Bytes(const uint8_t b[16])
    {
        if (!b) return false;
        if ((b[0] & 0xE0) != 0x20) return false;
        if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x00 && b[3] == 0x00) return false; 
        if (b[0] == 0x20 && b[1] == 0x02) return false; 
        if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0D && b[3] == 0xB8) return false; 
        return true;
    }

    inline bool IsUniqueLocalIPv6Bytes(const uint8_t b[16])
    {
        
        return b && ((b[0] & 0xFE) == 0xFC);
    }

    struct IPv6OnLinkNetwork
    {
        std::array<uint8_t, 16> prefix{};
        std::array<uint8_t, 16> mask{};

        bool operator==(const IPv6OnLinkNetwork&) const = default;

        bool Contains(const uint8_t address[16]) const
        {
            for (size_t i = 0; i < prefix.size(); ++i)
            {
                if ((address[i] & mask[i]) != prefix[i]) return false;
            }
            return true;
        }
    };

    inline void AddIPv6OnLinkNetwork(std::vector<IPv6OnLinkNetwork>& networks, const uint8_t address[16],
                                    const uint8_t mask[16])
    {
        IPv6OnLinkNetwork network;
        std::copy_n(mask, network.mask.size(), network.mask.begin());
        if (std::all_of(network.mask.begin(), network.mask.end(), [](uint8_t byte) { return byte == 0; })) return;
        for (size_t i = 0; i < network.prefix.size(); ++i)
        {
            network.prefix[i] = address[i] & network.mask[i];
        }
        if (std::find(networks.begin(), networks.end(), network) == networks.end()) networks.push_back(network);
    }

    inline void AddIPv6OnLinkNetwork(std::vector<IPv6OnLinkNetwork>& networks, const uint8_t address[16],
                                    unsigned prefixLength)
    {
        if (prefixLength == 0 || prefixLength > 128) return;
        std::array<uint8_t, 16> mask{};
        const unsigned fullBytes = prefixLength / 8;
        const unsigned remainingBits = prefixLength % 8;
        std::fill_n(mask.begin(), fullBytes, uint8_t{0xff});
        if (remainingBits != 0) mask[fullBytes] = static_cast<uint8_t>(0xffu << (8 - remainingBits));
        AddIPv6OnLinkNetwork(networks, address, mask.data());
    }

    inline bool IsIPv6OnLink(const std::vector<IPv6OnLinkNetwork>& networks, const uint8_t address[16])
    {
        if (address[0] == 0xfe && (address[1] & 0xc0) == 0x80) return true;
        if (address[15] == 1 && std::all_of(address, address + 15, [](uint8_t byte) { return byte == 0; })) return true;
        return std::any_of(networks.begin(), networks.end(), [address](const IPv6OnLinkNetwork& network)
        {
            return network.Contains(address);
        });
    }

    inline bool ClassifyLocalIPv6Candidate(const uint8_t b[16], bool isVirtualMesh, const char*& outType, int& outTier)
    {
        if (IsPublicDynamicIPv6Bytes(b))
        {
            if (isVirtualMesh) return false;
            outType = "pub6";
            outTier = 2;
            return true;
        }
        if (IsUniqueLocalIPv6Bytes(b) && isVirtualMesh)
        {
            outType = "vpn6";
            outTier = 4;
            return true;
        }
        return false;
    }

    inline bool ClassifyPeerIPv6Candidate(const uint8_t b[16], const std::string& candType, const char*& outType,
                                          int& outTier)
    {
        if (IsPublicDynamicIPv6Bytes(b))
        {
            outType = "pub6";
            outTier = 2;
            return true;
        }
        if (IsUniqueLocalIPv6Bytes(b) && candType == "vpn6")
        {
            outType = "vpn6";
            outTier = 4;
            return true;
        }
        return false;
    }

    inline std::string DirectCandidateType(const std::string& type)
    {
        if (type == "pub6") return "pub6-optin";
        if (type == "vpn6") return "vpn6-optin";
        return type;
    }

    inline bool ClassifyOptedInIPv6Candidate(const uint8_t address[16], const std::string& type,
                                            const char*& outType, int& outTier)
    {
        if (type != "pub6-optin" && type != "vpn6-optin") return false;
        const auto base = type.substr(0, 4);
        return ClassifyPeerIPv6Candidate(address, base, outType, outTier) && base == outType;
    }

    inline int ClassifyIncomingIPv6Tier(const uint8_t b[16])
    {
        return IsUniqueLocalIPv6Bytes(b) ? 4 : 2;
    }
}
