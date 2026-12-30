#include "MobileTransport.h"
#include <mbedtls/platform_util.h>

#include <android/log.h>
#include <algorithm>
#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <cstddef>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <future>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <map>
#include <regex>
#include <sched.h>
#include <sstream>
#include <thread>
#include <unistd.h>
#include <unordered_map>
#include <utility>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "OsmiumTransport", __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, "OsmiumTransport", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "OsmiumTransport", __VA_ARGS__)

namespace osmium::mobile
{
    namespace
    {
        uint64_t ReadWireSequence(const uint8_t* wire)
        {
            const auto* header = reinterpret_cast<const proto::EncryptedFrameHeader*>(wire);
            return (static_cast<uint64_t>(header->flags) << 32) | header->sequence;
        }

        bool IsSameAddr(const sockaddr_storage& a, const sockaddr_storage& b)
        {
            if (a.ss_family != b.ss_family) return false;
            if (a.ss_family == AF_INET)
            {
                const auto* a4 = reinterpret_cast<const sockaddr_in*>(&a);
                const auto* b4 = reinterpret_cast<const sockaddr_in*>(&b);
                return a4->sin_addr.s_addr == b4->sin_addr.s_addr && a4->sin_port == b4->sin_port;
            }
            if (a.ss_family == AF_INET6)
            {
                const auto* a6 = reinterpret_cast<const sockaddr_in6*>(&a);
                const auto* b6 = reinterpret_cast<const sockaddr_in6*>(&b);
                return std::memcmp(&a6->sin6_addr, &b6->sin6_addr, sizeof(in6_addr)) == 0 &&
                       a6->sin6_port == b6->sin6_port;
            }
            return false;
        }

        void AddInterfaceIPv6Network(std::vector<natpunch::IPv6OnLinkNetwork>& networks, const ifaddrs& iface,
                                     const in6_addr& address)
        {
            if (!iface.ifa_netmask || (iface.ifa_flags & IFF_POINTOPOINT) != 0) return;
            const auto* netmask = reinterpret_cast<const sockaddr_in6*>(iface.ifa_netmask);
#ifdef __APPLE__
            constexpr size_t offset = offsetof(sockaddr_in6, sin6_addr);
            if (netmask->sin6_len <= offset) return;
            std::array<uint8_t, 16> mask{};
            const size_t maskLength = netmask->sin6_len - offset;
            std::memcpy(mask.data(), reinterpret_cast<const uint8_t*>(netmask) + offset,
                        std::min(mask.size(), maskLength));
            natpunch::AddIPv6OnLinkNetwork(networks, address.s6_addr, mask.data());
#else
            if (netmask->sin6_family != AF_INET6) return;
            natpunch::AddIPv6OnLinkNetwork(networks, address.s6_addr, netmask->sin6_addr.s6_addr);
#endif
        }

        // Ask the kernel which source a fresh wildcard UDP socket would use.
        // Never connect a live punch socket: that would filter other endpoints.
        // No payload is sent. Only run this after a silent foreground attempt.
        int IPv6RouteMatch(const CandidateEndpoint& peer, const std::vector<in6_addr>& advertised, int& error)
        {
            const int fd = ::socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
            if (fd < 0)
            {
                error = errno;
                return -1;
            }
            sockaddr_in6 source{};
            socklen_t len = sizeof(source);
            if (::fcntl(fd, F_SETFL, O_NONBLOCK) != 0 ||
                ::connect(fd, reinterpret_cast<const sockaddr*>(&peer.addr), peer.addrLen) != 0 ||
                ::getsockname(fd, reinterpret_cast<sockaddr*>(&source), &len) != 0)
            {
                error = errno;
                ::close(fd);
                return -1;
            }
            ::close(fd);
            if (IN6_IS_ADDR_UNSPECIFIED(&source.sin6_addr)) return -1;
            return std::any_of(advertised.begin(), advertised.end(), [&](const in6_addr& address)
            {
                return std::memcmp(&address, &source.sin6_addr, sizeof(address)) == 0;
            }) ? 1 : 0;
        }

        std::string SummarizeCandidateTypes(const std::vector<CandidateEndpoint>& list)
        {
            std::map<std::string, int> counts;
            for (const auto& c : list)
            {
                ++counts[c.type.empty() ? "unknown" : c.type];
            }
            std::ostringstream oss;
            bool first = true;
            for (const auto& kv : counts)
            {
                if (!first) oss << ",";
                first = false;
                oss << kv.first << ":" << kv.second;
            }
            return oss.str();
        }

        int RouteFromTier(int tier)
        {
            if (tier == 1) return static_cast<int>(TransportRoute::LanIPv4);
            if (tier == 2) return static_cast<int>(TransportRoute::PublicIPv6);
            return static_cast<int>(TransportRoute::P2pIPv4);
        }

        int ClassifySockAddrTier(const sockaddr_storage& ss)
        {
            if (ss.ss_family == AF_INET)
            {
                uint32_t ipHost = ntohl(reinterpret_cast<const sockaddr_in*>(&ss)->sin_addr.s_addr);
                return natpunch::ClassifyIncomingIPv4Tier(ipHost);
            }
            if (ss.ss_family == AF_INET6)
            {
                const auto* sa6 = reinterpret_cast<const sockaddr_in6*>(&ss);
                return natpunch::ClassifyIncomingIPv6Tier(sa6->sin6_addr.s6_addr);
            }
            return 3;
        }

        uint16_t ReadBE16(const uint8_t* p)
        {
            return static_cast<uint16_t>((uint16_t(p[0]) << 8) | uint16_t(p[1]));
        }

        void ConfigureUdpBuffers(int sock)
        {
            int rcvBuf = 2 * 1024 * 1024;
#ifdef __APPLE__
            int sndBuf = 512 * 1024;
#else
            int sndBuf = 256 * 1024;
#endif
            setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf));
            setsockopt(sock, SOL_SOCKET, SO_SNDBUF, &sndBuf, sizeof(sndBuf));
        }

        using DnsClock = std::chrono::steady_clock;

        struct StunLookup
        {
            std::shared_future<in_addr> result;
            DnsClock::time_point expires;
        };

        std::shared_future<in_addr> ResolveStunHost(const std::string& host)
        {
            static std::mutex mutex;
            static std::unordered_map<std::string, StunLookup> cache;
            std::lock_guard lock(mutex);
            const auto now = DnsClock::now();
            for (auto it = cache.begin(); it != cache.end();)
            {
                if (it->second.result.wait_for(std::chrono::seconds(0)) == std::future_status::ready &&
                    (it->second.expires <= now || it->second.result.get().s_addr == INADDR_ANY))
                {
                    it = cache.erase(it);
                }
                else ++it;
            }
            if (auto found = cache.find(host); found != cache.end()) return found->second.result;
            if (cache.size() >= 16) return {};
            try
            {
                auto result = std::async(std::launch::async, [host]
                {
                    addrinfo hints{};
                    hints.ai_family = AF_INET;
                    hints.ai_socktype = SOCK_DGRAM;
                    addrinfo* addresses = nullptr;
                    in_addr ip{};
                    if (getaddrinfo(host.c_str(), nullptr, &hints, &addresses) == 0 && addresses)
                    {
                        ip = reinterpret_cast<const sockaddr_in*>(addresses->ai_addr)->sin_addr;
                        freeaddrinfo(addresses);
                    }
                    return ip;
                }).share();
                cache.emplace(host, StunLookup{result, now + std::chrono::seconds(60)});
                return result;
            }
            catch (const std::system_error&)
            {
                return {};
            }
        }

        int OpenExtraPunchSocketOnPort(uint16_t localPort)
        {
            int s = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
            if (s < 0) return -1;
            sockaddr_in any{};
            any.sin_family = AF_INET;
            any.sin_port = htons(localPort);
            if (::bind(s, reinterpret_cast<const sockaddr*>(&any), sizeof(any)) != 0)
            {
                ::close(s);
                return -1;
            }
            int f = fcntl(s, F_GETFL, 0);
            if (f >= 0) fcntl(s, F_SETFL, f | O_NONBLOCK);
            return s;
        }

        int OpenExtraPunchSocket()
        {
            return OpenExtraPunchSocketOnPort(0);
        }
    }

    uint64_t MobileTransport::NowMillis()
    {
        using namespace std::chrono;
        return static_cast<uint64_t>(
            duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count());
    }

    uint64_t MobileTransport::NowMicros()
    {
        using namespace std::chrono;
        return static_cast<uint64_t>(
            duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count());
    }

    MobileTransport::MobileTransport(bool enableIPv6Direct)
        : m_EnableIPv6Direct(enableIPv6Direct)
    {
        if (!RandomBytes(m_NoncePrefix, sizeof(m_NoncePrefix)))
        {
            uint64_t t = NowMicros();
            std::memcpy(m_NoncePrefix, &t, sizeof(m_NoncePrefix));
        }
    }

    MobileTransport::~MobileTransport()
    {
        Close();
    }

    void MobileTransport::Close()
    {
        m_Closed.store(true, std::memory_order_release);
        m_Connected.store(false, std::memory_order_release);
        StopUpgradeLoop();
        StopKcp();
        if (m_PortMap.mapped)
        {
            portmap::PortMapResult pm = m_PortMap;
            m_PortMap.mapped = false;
            portmap::UnmapUdp(pm);
        }
        m_RelayRecvCv.notify_all();

        int s4 = m_Sock4;
        int s6 = m_Sock6;
        m_Sock4 = -1;
        m_Sock6 = -1;
        m_ActiveSock.store(-1, std::memory_order_release);
        m_UdpConnected.store(false, std::memory_order_release);
        m_PunchAttemptCount = 0;
        CloseExtraSockets();
        CloseBoundSockets();
        if (s4 >= 0) ::close(s4);
        if (s6 >= 0 && s6 != s4) ::close(s6);
        {
            std::lock_guard<std::mutex> sl(m_SendMutex);
            volatile uint8_t* p = m_MasterKey;
            for (size_t i = 0; i < sizeof(m_MasterKey); ++i) p[i] = 0;
            m_HasMasterKey = false;
        }
    }

    void MobileTransport::CloseExtraSockets(int keep)
    {
        for (int s : m_ExtraSocks)
        {
            if (s != keep) ::close(s);
        }
        m_ExtraSocks.clear();
    }

    void MobileTransport::CloseBoundSockets(int keep)
    {
        for (const auto& bv : m_ExtraV6Socks)
        {
            if (bv.sock >= 0 && bv.sock != keep) ::close(bv.sock);
        }
        m_ExtraV6Socks.clear();
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
        for (const auto& candidate : m_LanCandidates)
        {
            if (candidate.sock != keep) ::close(candidate.sock);
        }
        m_LanCandidates.clear();
#endif
    }

#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
    uint16_t MobileTransport::LanCandidatePort(uint32_t address)
    {
        for (const auto& candidate : m_LanCandidates)
            if (candidate.route.local == address) return candidate.port;
        if (m_LanCandidates.size() >= 4) return m_LocalPort4;
        const auto route = LanRoute::Find(address);
        if (!route.network) return m_LocalPort4;
        const int fd = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (fd < 0) return m_LocalPort4;
        sockaddr_in source{};
        source.sin_family = AF_INET;
        source.sin_addr.s_addr = htonl(address);
        socklen_t size = sizeof(source);
        if (!route.Bind(fd) || ::fcntl(fd, F_SETFL, O_NONBLOCK) != 0 ||
            ::bind(fd, reinterpret_cast<const sockaddr*>(&source), size) != 0 ||
            ::getsockname(fd, reinterpret_cast<sockaddr*>(&source), &size) != 0)
        {
            ::close(fd);
            return m_LocalPort4;
        }
        const uint16_t port = ntohs(source.sin_port);
        m_LanCandidates.push_back({route, fd, port});
        return port;
    }
#endif

    bool MobileTransport::InitializeLan(uint32_t localAddress, uint16_t& port)
    {
        if (natpunch::ClassifyIPv4(localAddress) != natpunch::IPv4Class::Lan || m_Sock4 >= 0) return false;
        m_Sock4 = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (m_Sock4 < 0) return false;
        ConfigureUdpBuffers(m_Sock4);
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
        const auto route = LanRoute::Find(localAddress);
        if (route.Bind(m_Sock4)) m_ActiveLanRoute = route;
#endif
        sockaddr_in local{};
        local.sin_family = AF_INET;
        local.sin_addr.s_addr = htonl(localAddress);
        socklen_t size = sizeof(local);
        if (::bind(m_Sock4, reinterpret_cast<sockaddr*>(&local), size) != 0 ||
            ::getsockname(m_Sock4, reinterpret_cast<sockaddr*>(&local), &size) != 0) return false;
        m_LanOnly = true;
        port = m_LocalPort4 = ntohs(local.sin_port);
        return port != 0;
    }

    bool MobileTransport::ConnectLanPeer(uint32_t peerAddress, uint16_t port, const uint8_t key[32])
    {
        if (!m_LanOnly || m_Sock4 < 0 || m_Connected.load() || !port || !key ||
            natpunch::ClassifyIPv4(peerAddress) != natpunch::IPv4Class::Lan) return false;
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
        if (m_ActiveLanRoute.network && !m_ActiveLanRoute.Reaches(peerAddress)) return false;
#endif
        sockaddr_in peer{};
        peer.sin_family = AF_INET;
        peer.sin_addr.s_addr = htonl(peerAddress);
        peer.sin_port = htons(port);
        const int flags = fcntl(m_Sock4, F_GETFL, 0);
        if (flags < 0 || ::connect(m_Sock4, reinterpret_cast<sockaddr*>(&peer), sizeof(peer)) != 0 ||
            fcntl(m_Sock4, F_SETFL, flags | O_NONBLOCK) != 0 || !SetSessionKey(key)) return false;
        std::memcpy(&m_PeerAddr, &peer, sizeof(peer));
        m_PeerAddrLen = sizeof(peer);
        m_ActiveSock.store(m_Sock4);
        m_UdpConnected.store(true);
        m_LastAuthRxMs.store(NowMillis());
        m_Route.store(static_cast<int32_t>(TransportRoute::LanIPv4));
        m_Connected.store(true);
        return true;
    }

    bool MobileTransport::InitializeAndProbeStun(
        const char* stunHost,
        uint16_t stunPort,
        std::string& outCandidatesJson,
        bool probeStun,
        bool ipv4Only)
    {
        m_Sock4 = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (m_Sock4 < 0)
        {
            LOGE("Failed to create IPv4 UDP socket: %d", errno);
            return false;
        }
        ConfigureUdpBuffers(m_Sock4);

        sockaddr_in bindAddr4{};
        bindAddr4.sin_family = AF_INET;
        bindAddr4.sin_addr.s_addr = INADDR_ANY;
        bindAddr4.sin_port = 0;
        if (::bind(m_Sock4, reinterpret_cast<const sockaddr*>(&bindAddr4), sizeof(bindAddr4)) != 0)
        {
            LOGE("Failed to bind IPv4 UDP socket: %d", errno);
            Close();
            return false;
        }
        socklen_t len4 = sizeof(bindAddr4);
        ::getsockname(m_Sock4, reinterpret_cast<sockaddr*>(&bindAddr4), &len4);
        m_LocalPort4 = ntohs(bindAddr4.sin_port);

        if (m_EnableIPv6Direct && !ipv4Only) m_Sock6 = ::socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
        if (m_Sock6 >= 0)
        {
            int v6Only = 1;
            setsockopt(m_Sock6, IPPROTO_IPV6, IPV6_V6ONLY, &v6Only, sizeof(v6Only));
            ConfigureUdpBuffers(m_Sock6);
            sockaddr_in6 bindAddr6{};
            bindAddr6.sin6_family = AF_INET6;
            bindAddr6.sin6_addr = in6addr_any;
            bindAddr6.sin6_port = 0;
            if (::bind(m_Sock6, reinterpret_cast<const sockaddr*>(&bindAddr6), sizeof(bindAddr6)) != 0)
            {
                ::close(m_Sock6);
                m_Sock6 = -1;
            }
            else
            {
                socklen_t len6 = sizeof(bindAddr6);
                ::getsockname(m_Sock6, reinterpret_cast<sockaddr*>(&bindAddr6), &len6);
                m_LocalPort6 = ntohs(bindAddr6.sin6_port);
            }
        }

        std::vector<CandidateEndpoint> primaryLan4;
        std::vector<CandidateEndpoint> directPub4;
        std::vector<CandidateEndpoint> pub6List;
        std::vector<CandidateEndpoint> vpnList;
        m_LocalLanIps.clear();
        m_LocalPublicIps.clear();
        m_AdvertisedV6.clear();
        m_IPv6OnLinkNetworks.clear();
        m_HasPublicV6 = false;

        auto appendUnique = [](std::vector<CandidateEndpoint>& dst, const CandidateEndpoint& ep)
        {
            for (const auto& existing : dst)
            {
                if (IsSameAddr(existing.addr, ep.addr)) return false;
            }
            dst.push_back(ep);
            return true;
        };

        // Enumerate local interfaces via getifaddrs
        ifaddrs* ifap = nullptr;
        if (getifaddrs(&ifap) == 0 && ifap)
        {
            for (ifaddrs* ifa = ifap; ifa != nullptr; ifa = ifa->ifa_next)
            {
                if (!ifa->ifa_addr) continue;
                if ((ifa->ifa_flags & IFF_UP) == 0 || (ifa->ifa_flags & IFF_LOOPBACK) != 0) continue;
                if (natpunch::IsLocalProxyAdapterText(ifa->ifa_name)) continue;

                if (ifa->ifa_addr->sa_family == AF_INET)
                {
                    auto* sa4 = reinterpret_cast<sockaddr_in*>(ifa->ifa_addr);
                    uint32_t ipHost = ntohl(sa4->sin_addr.s_addr);
                    const bool isVirtualMesh = natpunch::IsVirtualMeshInterfaceName(ifa->ifa_name);
                    const char* candType = nullptr;
                    int candTier = 0;
                    if (!natpunch::ClassifyLocalIPv4Candidate(ipHost, isVirtualMesh, candType, candTier)) continue;

                    CandidateEndpoint ep;
                    std::memcpy(&ep.addr, sa4, sizeof(sockaddr_in));
                    reinterpret_cast<sockaddr_in*>(&ep.addr)->sin_port = htons(m_LocalPort4);
                    ep.addrLen = sizeof(sockaddr_in);
                    ep.type = candType;
                    ep.tier = candTier;
                    if (candTier == 4)
                    {
                        appendUnique(vpnList, ep);
                    }
                    else if (candTier == 3)
                    {
                        if (appendUnique(directPub4, ep)) m_LocalPublicIps.push_back(ipHost);
                    }
                    else
                    {
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
                        if (candTier == 1)
                            reinterpret_cast<sockaddr_in*>(&ep.addr)->sin_port = htons(LanCandidatePort(ipHost));
#endif
                        if (appendUnique(primaryLan4, ep)) m_LocalLanIps.push_back(ipHost);
                    }
                }
                else if (ifa->ifa_addr->sa_family == AF_INET6 && m_Sock6 >= 0)
                {
                    auto* sa6 = reinterpret_cast<sockaddr_in6*>(ifa->ifa_addr);
                    const bool isVirtualMesh = natpunch::IsVirtualMeshInterfaceName(ifa->ifa_name);
                    if (!isVirtualMesh) AddInterfaceIPv6Network(m_IPv6OnLinkNetworks, *ifa, sa6->sin6_addr);
                    const char* candType = nullptr;
                    int candTier = 0;
                    if (!natpunch::ClassifyLocalIPv6Candidate(sa6->sin6_addr.s6_addr, isVirtualMesh, candType, candTier))
                    {
                        continue;
                    }

                    if (candTier == 2 && (pub6List.size() >= natpunch::kMaxPublicIPv6Candidates ||
                        natpunch::ContainsPublicIPv6Address(pub6List, *sa6))) continue;
                    uint16_t v6CandPort = m_LocalPort6;
                    if (!m_BackgroundProbe && candTier == 2 && m_ExtraV6Socks.size() < 3)
                    {
                        int sv6 = ::socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
                        if (sv6 >= 0)
                        {
                            int v6Only = 1;
                            setsockopt(sv6, IPPROTO_IPV6, IPV6_V6ONLY, &v6Only, sizeof(v6Only));
                            ConfigureUdpBuffers(sv6);
                            sockaddr_in6 bindExact{};
                            bindExact.sin6_family = AF_INET6;
                            bindExact.sin6_addr = sa6->sin6_addr;
                            bindExact.sin6_port = 0;
                            if (::bind(sv6, reinterpret_cast<const sockaddr*>(&bindExact), sizeof(bindExact)) == 0)
                            {
                                socklen_t bl = sizeof(bindExact);
                                if (::getsockname(sv6, reinterpret_cast<sockaddr*>(&bindExact), &bl) == 0 &&
                                    ntohs(bindExact.sin6_port) > 0)
                                {
                                    int f = fcntl(sv6, F_GETFL, 0);
                                    if (f >= 0) fcntl(sv6, F_SETFL, f | O_NONBLOCK);
                                    v6CandPort = ntohs(bindExact.sin6_port);
                                    m_ExtraV6Socks.push_back(BoundV6Socket{sv6, v6CandPort});
                                }
                                else
                                {
                                    ::close(sv6);
                                }
                            }
                            else
                            {
                                ::close(sv6);
                            }
                        }
                    }

                    CandidateEndpoint ep;
                    sockaddr_in6 clean6{};
                    clean6.sin6_family = AF_INET6;
                    clean6.sin6_addr = sa6->sin6_addr;
                    clean6.sin6_port = htons(v6CandPort);
                    std::memcpy(&ep.addr, &clean6, sizeof(sockaddr_in6));
                    ep.addrLen = sizeof(sockaddr_in6);
                    ep.type = candType;
                    ep.tier = candTier;
                    if (candTier == 4)
                    {
                        appendUnique(vpnList, ep);
                    }
                    else if (v6CandPort != 0 && appendUnique(pub6List, ep))
                    {
                        m_HasPublicV6 = true;
                    }
                }
            }
            freeifaddrs(ifap);
        }

        std::vector<CandidateEndpoint> stunCandidates;
        if (probeStun)
        {
        // Run UPnP IGD / NAT-PMP UDP port mapping in parallel with STUN (220ms cap, ~0ms added latency).
        portmap::PortMapResult upnpResult;
        std::thread upnpThread;
        if (!m_BackgroundProbe && !m_LocalLanIps.empty() && m_LocalPort4 > 0)
        {
            const uint32_t lanIp = m_LocalLanIps.front();
            // Estimate common /24 gateway (.1) for NAT-PMP; SSDP multicast handles UPnP regardless.
            const uint32_t guessedGw = (lanIp & 0xFFFFFF00u) | 0x00000001u;
            const uint16_t localP4 = m_LocalPort4;
            upnpThread = std::thread([&upnpResult, lanIp, guessedGw, localP4]()
            {
                upnpResult = portmap::TryMapUdp(lanIp, guessedGw, localP4, 3600, 220);
            });
        }

        // Fast racing STUN probe with EasyTier domestic + signaling + global servers,
        // RFC 3489/5780 CHANGE-REQUEST filtering detection, and EasyTier extra_bind_test.
        struct StunTarget
        {
            std::string host;
            uint16_t port;
            bool tryBothFormats;
            sockaddr_in addr4{};
            bool resolved = false;
            int sendSeq = -1;
            uint8_t sentFilterProbes = 0;
        };
        std::vector<StunTarget> stunTargets;
        auto addStunTarget = [&](const char* h, uint16_t p, bool tryBoth)
        {
            if (!h || !*h || p == 0) return;
            const std::string low = natpunch::ToLowerAscii(h);
            for (const auto& t : stunTargets)
            {
                if (natpunch::ToLowerAscii(t.host.c_str()) == low && t.port == p) return;
            }
            stunTargets.push_back({h, p, tryBoth});
        };
        addStunTarget(stunHost, stunPort, stunPort != 19302);
        addStunTarget("stun.chat.bilibili.com", 3478, false);
        addStunTarget("stun.hitv.com", 3478, false);
        addStunTarget("stun.miwifi.com", 3478, false);
        addStunTarget("stun.qq.com", 3478, false);
        addStunTarget("stun.cloudflare.com", 3478, false);
        addStunTarget("fwa.lifesizecloud.com", 3478, false);
        addStunTarget("stun.l.google.com", 19302, false);
        if (m_BackgroundProbe && stunTargets.size() > 3)
        {
            auto fallback = std::move(stunTargets.back());
            stunTargets.resize(2);
            stunTargets.push_back(std::move(fallback));
        }

        const auto dnsStart = DnsClock::now();
        std::vector<std::shared_future<in_addr>> lookups(stunTargets.size());
        for (size_t i = 0; i < stunTargets.size(); ++i)
        {
            auto& target = stunTargets[i];
            target.addr4.sin_family = AF_INET;
            target.addr4.sin_port = htons(target.port);
            if (inet_pton(AF_INET, target.host.c_str(), &target.addr4.sin_addr) != 1)
                lookups[i] = ResolveStunHost(target.host);
        }

        const uint64_t reqId = NowMicros();
        uint8_t osmReq[16]{};
        std::memcpy(osmReq, proto::kMagic, 4);
        osmReq[4] = 1;
        osmReq[5] = static_cast<uint8_t>(proto::WireMsgType::StunReq);
        std::memcpy(osmReq + 8, &reqId, 8);

        auto buildRfcRequest = [&](uint8_t targetIdx, uint8_t probeKind, std::vector<uint8_t>& outBuf)
        {
            const bool hasChangeReq = (probeKind == 1 || probeKind == 2);
            outBuf.assign(hasChangeReq ? 28 : 20, 0);
            outBuf[0] = 0x00;
            outBuf[1] = 0x01;
            outBuf[2] = 0x00;
            outBuf[3] = hasChangeReq ? 0x08 : 0x00;
            outBuf[4] = 0x21;
            outBuf[5] = 0x12;
            outBuf[6] = 0xA4;
            outBuf[7] = 0x42;
            std::memcpy(outBuf.data() + 8, &reqId, 8);
            outBuf[16] = targetIdx;
            outBuf[17] = probeKind;
            outBuf[18] = m_NoncePrefix[0];
            outBuf[19] = m_NoncePrefix[1];
            if (hasChangeReq)
            {
                outBuf[20] = 0x00;
                outBuf[21] = 0x03; // CHANGE-REQUEST
                outBuf[22] = 0x00;
                outBuf[23] = 0x04;
                outBuf[27] = (probeKind == 2) ? 0x06 : 0x02;
            }
        };

        auto parseStunResp = [&](const uint8_t* resp, ssize_t n, uint16_t& outPort,
                                 uint8_t outIp[4], int& outTargetIdx, uint8_t& outProbeKind) -> bool
        {
            outPort = 0;
            outTargetIdx = -1;
            outProbeKind = 0;
            if (n >= 24 && std::memcmp(resp, proto::kMagic, 4) == 0 &&
                resp[5] == static_cast<uint8_t>(proto::WireMsgType::StunResp) &&
                std::memcmp(resp + 8, &reqId, 8) == 0)
            {
                outPort = ReadBE16(resp + 20);
                std::memcpy(outIp, resp + 16, 4);
                return outPort > 0;
            }
            if (n >= 20 && resp[0] == 0x01 && resp[1] == 0x01 &&
                resp[4] == 0x21 && resp[5] == 0x12 && resp[6] == 0xA4 && resp[7] == 0x42 &&
                std::memcmp(resp + 8, &reqId, 8) == 0 &&
                resp[18] == m_NoncePrefix[0] && resp[19] == m_NoncePrefix[1])
            {
                outTargetIdx = static_cast<int>(resp[16]);
                outProbeKind = resp[17];
                uint16_t attrTotal = ReadBE16(resp + 2);
                int pos = 20;
                int limit = std::min(static_cast<int>(n), 20 + static_cast<int>(attrTotal));
                while (pos + 4 <= limit)
                {
                    uint16_t attrType = ReadBE16(resp + pos);
                    uint16_t attrLen = ReadBE16(resp + pos + 2);
                    const uint8_t* val = resp + pos + 4;
                    if (pos + 4 + attrLen > limit) break;
                    if (attrType == 0x0020 && attrLen >= 8 && val[1] == 0x01)
                    {
                        outPort = static_cast<uint16_t>(ReadBE16(val + 2) ^ 0x2112U);
                        outIp[0] = val[4] ^ 0x21;
                        outIp[1] = val[5] ^ 0x12;
                        outIp[2] = val[6] ^ 0xA4;
                        outIp[3] = val[7] ^ 0x42;
                        break;
                    }
                    if (attrType == 0x0001 && attrLen >= 8 && val[1] == 0x01 && outPort == 0)
                    {
                        outPort = ReadBE16(val + 2);
                        std::memcpy(outIp, val + 4, 4);
                    }
                    pos += 4 + ((attrLen + 3) & ~3);
                }
                return outPort > 0;
            }
            return false;
        };

        int nextSendSeq = 0;
        std::vector<natpunch::StunObservation> natObs;
        std::vector<sockaddr_in> responsiveServers;
        bool ipChangedReply = false;
        bool portChangedReply = false;
        bool remapped = false;

        auto ensureResolved = [&](size_t idx) -> bool
        {
            if (idx >= stunTargets.size()) return false;
            auto& t = stunTargets[idx];
            if (t.resolved) return true;
            if (lookups[idx].valid())
            {
                if (lookups[idx].wait_for(std::chrono::seconds(0)) != std::future_status::ready) return false;
                t.addr4.sin_addr = lookups[idx].get();
                lookups[idx] = {};
            }
            if (t.addr4.sin_addr.s_addr == INADDR_ANY) return false;
            for (size_t j = 0; j < stunTargets.size(); ++j)
            {
                if (j == idx || !stunTargets[j].resolved) continue;
                if (stunTargets[j].port == t.port &&
                    stunTargets[j].addr4.sin_addr.s_addr == t.addr4.sin_addr.s_addr)
                {
                    return false;
                }
            }
            t.resolved = true;
            if (!m_HasStunKeepaliveAddr)
            {
                m_StunKeepaliveAddr = t.addr4;
                m_HasStunKeepaliveAddr = true;
            }
            return true;
        };

        auto sendStunTo = [&](size_t idx, uint8_t probeKind = 0)
        {
            if (idx >= stunTargets.size() || !stunTargets[idx].resolved) return;
            auto& target = stunTargets[idx];
            if (probeKind == 0 && target.sendSeq < 0) target.sendSeq = nextSendSeq++;
            sockaddr_storage stunSs{};
            std::memcpy(&stunSs, &target.addr4, sizeof(sockaddr_in));
            std::vector<uint8_t> rfcReq;
            buildRfcRequest(static_cast<uint8_t>(idx), probeKind, rfcReq);
            if (RawSendTo(m_Sock4, stunSs, sizeof(sockaddr_in), rfcReq.data(), rfcReq.size()))
            {
                target.sentFilterProbes |= probeKind;
            }
            if (probeKind == 0 && target.tryBothFormats)
            {
                RawSendTo(m_Sock4, stunSs, sizeof(sockaddr_in), osmReq, sizeof(osmReq));
            }
        };

        auto waitStunReply = [&](uint64_t waitDeadlineMs, size_t wantObs, bool stopOnCone, bool stopOnIpChange = false)
        {
            while (natObs.size() < wantObs || stopOnIpChange)
            {
                if (stopOnIpChange && ipChangedReply) break;
                if (!stopOnIpChange && stopOnCone && natObs.size() >= 2 &&
                    natpunch::ClassifyNat(natObs).kind == natpunch::NatKind::Cone)
                {
                    break;
                }
                uint64_t nowMs = NowMillis();
                if (nowMs >= waitDeadlineMs) break;
                int remMs = static_cast<int>(waitDeadlineMs - nowMs);
                if (remMs <= 0) break;
                pollfd pfd{m_Sock4, POLLIN, 0};
                if (::poll(&pfd, 1, remMs) <= 0) break;

                uint8_t resp[256]{};
                sockaddr_in from{};
                socklen_t fromLen = sizeof(from);
                ssize_t n = ::recvfrom(m_Sock4, resp, sizeof(resp), 0,
                                       reinterpret_cast<sockaddr*>(&from), &fromLen);
                if (n <= 0) continue;

                uint16_t mappedPort = 0;
                uint8_t mappedIp[4]{};
                int targetIdx = -1;
                uint8_t probeKind = 0;
                if (!parseStunResp(resp, n, mappedPort, mappedIp, targetIdx, probeKind)) continue;

                const StunTarget* source = nullptr;
                if (targetIdx >= 0)
                {
                    if (static_cast<size_t>(targetIdx) >= stunTargets.size() ||
                        stunTargets[targetIdx].sendSeq < 0) continue;
                    source = &stunTargets[targetIdx];
                }
                else
                {
                    for (const auto& t : stunTargets)
                    {
                        if (t.sendSeq >= 0 && t.addr4.sin_addr.s_addr == from.sin_addr.s_addr &&
                            t.addr4.sin_port == from.sin_port)
                        {
                            source = &t;
                            break;
                        }
                    }
                }
                if (!source) continue;

                const bool ipChanged = from.sin_addr.s_addr != source->addr4.sin_addr.s_addr;
                const bool portChanged = from.sin_port != source->addr4.sin_port;
                if (probeKind != 0)
                {
                    if ((source->sentFilterProbes & probeKind) == 0 || !portChanged) continue;
                    if (probeKind == 1 && !ipChanged) portChangedReply = true;
                    if (probeKind == 2 && ipChanged) ipChangedReply = true;
                    continue;
                }
                if (ipChanged || portChanged) continue;

                sockaddr_in mapped4{};
                mapped4.sin_family = AF_INET;
                std::memcpy(&mapped4.sin_addr, mappedIp, 4);
                mapped4.sin_port = htons(mappedPort);

                natpunch::StunObservation ob;
                ob.serverIp = ntohl(source->addr4.sin_addr.s_addr);
                ob.serverPort = source->port;
                ob.mappedIp = ntohl(mapped4.sin_addr.s_addr);
                if (!natpunch::IsValidStunMappedIPv4(ob.mappedIp)) continue;
                ob.mappedPort = mappedPort;
                ob.sendSeq = source->sendSeq;

                bool seenServer = false;
                for (const auto& prev : natObs)
                {
                    if (prev.serverIp == ob.serverIp && prev.serverPort == ob.serverPort)
                    {
                        remapped |= prev.mappedIp != ob.mappedIp || prev.mappedPort != ob.mappedPort;
                        seenServer = true;
                        break;
                    }
                }
                if (!seenServer)
                {
                    natObs.push_back(ob);
                    responsiveServers.push_back(source->addr4);
                }
            }
        };

        for (;;)
        {
            size_t resolved = 0;
            for (size_t i = 0; i < stunTargets.size(); ++i)
                if (ensureResolved(i)) ++resolved;
            const auto pending = std::find_if(lookups.begin(), lookups.end(),
                [](const auto& lookup) { return lookup.valid(); });
            if (pending == lookups.end()) break;
            const auto limit = std::chrono::milliseconds(resolved >= 3 ? 40 : 550);
            if (DnsClock::now() - dnsStart >= limit) break;
            pending->wait_for(std::chrono::milliseconds(5));
        }

        const auto schedule = natpunch::PlanStun(NowMillis(), m_BackgroundProbe,
            m_HasPublicV6 || !m_LocalPublicIps.empty());
        const uint64_t totalStunDeadline = schedule.deadlineMs;
        size_t wave0Sent = 0;
        for (size_t i = 0; i < stunTargets.size() && wave0Sent < 3 && NowMillis() < totalStunDeadline; ++i)
        {
            if (ensureResolved(i))
            {
                sendStunTo(i, 0);
                ++wave0Sent;
            }
        }
        if (wave0Sent > 0)
        {
            waitStunReply(schedule.fallbackMs, wave0Sent, true);
        }

        if (natObs.size() < 3 &&
            !(natObs.size() >= 2 && natpunch::ClassifyNat(natObs).kind == natpunch::NatKind::Cone) &&
            NowMillis() < totalStunDeadline)
        {
            for (size_t i = 0; i < stunTargets.size() && NowMillis() < totalStunDeadline; ++i)
            {
                if (!ensureResolved(i)) continue;
                const bool answered = std::any_of(natObs.begin(), natObs.end(),
                    [&](const natpunch::StunObservation& o) { return o.sendSeq == stunTargets[i].sendSeq; });
                if (!answered) sendStunTo(i, 0);
            }
            const auto sent = static_cast<size_t>(nextSendSeq);
            const auto initialDeadline = sent >= 3 && natObs.empty() ? schedule.quietMs : totalStunDeadline;
            // Match the first wave's sample size on a dual-stack phone. A slow
            // fallback server must not hold up advertising a usable IPv6 pair.
            const size_t required = m_HasPublicV6 ? std::min<size_t>(sent, 3) : sent;
            waitStunReply(initialDeadline, required, true);
            if (initialDeadline < totalStunDeadline && !natObs.empty())
                waitStunReply(totalStunDeadline, required, true);
            if (required < sent && natObs.size() >= 3 && natpunch::ClassifyNat(natObs).multipleExits)
                waitStunReply(totalStunDeadline, sent, true);
        }

        if (!natObs.empty())
        {
            natpunch::NatInfo prelim = natpunch::ClassifyNat(natObs);
            uint16_t extraBindPort = 0;
            uint16_t extraLocalPort = 0;

            if (natObs.size() >= 2 &&
                (prelim.kind == natpunch::NatKind::SymEasy || prelim.kind == natpunch::NatKind::SymHard) &&
                prelim.publicIp != 0)
            {
                size_t cntOnIp = 0;
                sockaddr_in probeSrv{};
                bool hasProbeSrv = false;
                for (size_t i = 0; i < natObs.size(); ++i)
                {
                    if (natObs[i].mappedIp != prelim.publicIp) continue;
                    ++cntOnIp;
                    if (!hasProbeSrv && i < responsiveServers.size())
                    {
                        probeSrv = responsiveServers[i];
                        hasProbeSrv = true;
                    }
                }
                if (cntOnIp >= 2 && hasProbeSrv &&
                    natpunch::ExtraBindMayHelp(prelim, natObs, m_LocalPort4, m_HasPublicV6 && !m_BackgroundProbe))
                {
                    int extraSock = OpenExtraPunchSocket();
                    if (extraSock >= 0)
                    {
                        sockaddr_in exLocal{};
                        socklen_t exLocalLen = sizeof(exLocal);
                        if (::getsockname(extraSock, reinterpret_cast<sockaddr*>(&exLocal), &exLocalLen) == 0)
                        {
                            extraLocalPort = ntohs(exLocal.sin_port);
                        }
                        std::vector<uint8_t> extraReq;
                        buildRfcRequest(0xFE, 0, extraReq);
                        sockaddr_storage ss{};
                        std::memcpy(&ss, &probeSrv, sizeof(sockaddr_in));
                        RawSendTo(extraSock, ss, sizeof(sockaddr_in), extraReq.data(), extraReq.size());

                        const uint64_t exDeadline = NowMillis() + 180ULL;
                        for (;;)
                        {
                            const uint64_t now = NowMillis();
                            if (now >= exDeadline) break;
                            const int rem = static_cast<int>(exDeadline - now);
                            pollfd epfd{extraSock, POLLIN, 0};
                            if (::poll(&epfd, 1, rem) <= 0) break;
                            uint8_t resp[256]{};
                            sockaddr_in from{};
                            socklen_t fromLen = sizeof(from);
                            ssize_t n = ::recvfrom(extraSock, resp, sizeof(resp), 0,
                                                   reinterpret_cast<sockaddr*>(&from), &fromLen);
                            if (n <= 0 || from.sin_addr.s_addr != probeSrv.sin_addr.s_addr ||
                                from.sin_port != probeSrv.sin_port) continue;
                            uint16_t mp = 0;
                            uint8_t mip[4]{};
                            int tidx = -1;
                            uint8_t pkind = 0;
                            if (parseStunResp(resp, n, mp, mip, tidx, pkind) && tidx == 0xFE && pkind == 0)
                            {
                                sockaddr_in m4{};
                                std::memcpy(&m4.sin_addr, mip, 4);
                                if (ntohl(m4.sin_addr.s_addr) == prelim.publicIp) extraBindPort = mp;
                                break;
                            }
                        }
                        ::close(extraSock);
                    }
                }
            }
            else if (prelim.kind == natpunch::NatKind::Cone)
            {
                size_t sentFilter = 0;
                for (size_t i = 0; i < stunTargets.size() && sentFilter < 2; ++i)
                {
                    if (stunTargets[i].sendSeq < 0) continue;
                    const bool answered = std::any_of(natObs.begin(), natObs.end(),
                        [&](const natpunch::StunObservation& o) { return o.sendSeq == stunTargets[i].sendSeq; });
                    if (!answered) continue;
                    sendStunTo(i, 2);
                    sendStunTo(i, 1);
                    ++sentFilter;
                }
                if (sentFilter > 0)
                {
                    waitStunReply(NowMillis() + 110ULL, natObs.size() + 1, false, true);
                }
            }

            m_LocalNat = natpunch::ClassifyNat(natObs, extraBindPort, m_LocalPort4, extraLocalPort);
            m_LocalNat.remapped |= remapped;
            if (m_LocalNat.kind == natpunch::NatKind::Cone)
            {
                if (ipChangedReply) m_LocalNat.filtering = natpunch::NatFiltering::FullCone;
                else if (portChangedReply) m_LocalNat.filtering = natpunch::NatFiltering::RestrictedCone;
                else m_LocalNat.filtering = natpunch::NatFiltering::PortRestricted;
            }

            uint16_t primarySrflxPort = 0;
            auto emitSrflx = [&](uint32_t hostIp, uint16_t port) -> bool
            {
                if (!natpunch::IsValidStunMappedIPv4(hostIp) || port == 0) return false;
                sockaddr_in mapped4{};
                mapped4.sin_family = AF_INET;
                mapped4.sin_addr.s_addr = htonl(hostIp);
                mapped4.sin_port = htons(port);
                CandidateEndpoint srflx;
                std::memcpy(&srflx.addr, &mapped4, sizeof(sockaddr_in));
                srflx.addrLen = sizeof(sockaddr_in);
                srflx.type = "srflx";
                srflx.tier = 3;
                if (!appendUnique(stunCandidates, srflx)) return false;
                if (std::find(m_LocalPublicIps.begin(), m_LocalPublicIps.end(), hostIp) == m_LocalPublicIps.end())
                {
                    m_LocalPublicIps.push_back(hostIp);
                }
                return true;
            };

            int earliestSeq = 0x7fffffff;
            for (size_t i = 0; i < natObs.size(); ++i)
            {
                const auto& ob = natObs[i];
                if (ob.mappedIp == m_LocalNat.publicIp && ob.sendSeq < earliestSeq)
                {
                    earliestSeq = ob.sendSeq;
                    primarySrflxPort = ob.mappedPort;
                    if (i < responsiveServers.size())
                    {
                        m_StunKeepaliveAddr = responsiveServers[i];
                        m_HasStunKeepaliveAddr = true;
                    }
                }
            }
            if (primarySrflxPort == 0) primarySrflxPort = natObs.front().mappedPort;
            emitSrflx(m_LocalNat.publicIp, primarySrflxPort);

            const std::string natType = natpunch::EncodeNatType(m_LocalNat);
            const uint16_t natPort = natpunch::NatCandidatePort(natObs, primarySrflxPort,
                                                                m_LocalNat.publicIp, m_LocalNat.basePort);
            if (!natType.empty() && natPort != 0 &&
                natpunch::ClassifyIPv4(m_LocalNat.publicIp) == natpunch::IPv4Class::Public)
            {
                sockaddr_in nat4{};
                nat4.sin_family = AF_INET;
                nat4.sin_addr.s_addr = htonl(m_LocalNat.publicIp);
                nat4.sin_port = htons(natPort);
                CandidateEndpoint natCand;
                std::memcpy(&natCand.addr, &nat4, sizeof(sockaddr_in));
                natCand.addrLen = sizeof(sockaddr_in);
                natCand.type = natType;
                natCand.tier = 3;
                stunCandidates.push_back(natCand);
            }

            for (const auto& ob : natObs)
            {
                if (ob.mappedIp != m_LocalNat.publicIp && emitSrflx(ob.mappedIp, ob.mappedPort)) break;
            }

            LOGI("NAT type %s (filtering=%s, delta=%d, base=%u, extraBind=%u, %zu STUN servers answered)",
                 natpunch::NatKindName(m_LocalNat.kind), natpunch::NatFilteringName(m_LocalNat.filtering),
                 m_LocalNat.delta, m_LocalNat.basePort, extraBindPort, natObs.size());
        }

        m_StunReplies = static_cast<int>(natObs.size());
        m_StunMs = static_cast<int>(std::chrono::duration_cast<std::chrono::milliseconds>(
            DnsClock::now() - dnsStart).count());
        if (upnpThread.joinable()) upnpThread.join();
        if (upnpResult.mapped && upnpResult.externalPort > 0)
        {
            m_PortMap = upnpResult;
            const bool gatewayReportedPublic =
                upnpResult.externalIpHost != 0 &&
                natpunch::ClassifyIPv4(upnpResult.externalIpHost) == natpunch::IPv4Class::Public;
            const bool matchesStunPublic =
                gatewayReportedPublic &&
                (m_LocalNat.publicIp == 0 || m_LocalNat.publicIp == upnpResult.externalIpHost);
            if (matchesStunPublic)
            {
                sockaddr_in pubSa{};
                pubSa.sin_family = AF_INET;
                pubSa.sin_addr.s_addr = htonl(upnpResult.externalIpHost);
                pubSa.sin_port = htons(upnpResult.externalPort);
                CandidateEndpoint pubEp;
                std::memcpy(&pubEp.addr, &pubSa, sizeof(sockaddr_in));
                pubEp.addrLen = sizeof(sockaddr_in);
                pubEp.type = "pub4";
                pubEp.tier = 3;
                appendUnique(directPub4, pubEp);
                if (std::find(m_LocalPublicIps.begin(), m_LocalPublicIps.end(), upnpResult.externalIpHost) == m_LocalPublicIps.end())
                {
                    m_LocalPublicIps.push_back(upnpResult.externalIpHost);
                }
                m_LocalNat.kind = natpunch::NatKind::Cone;
                m_LocalNat.filtering = natpunch::NatFiltering::FullCone;
                m_LocalNat.delta = 0;
                m_LocalNat.publicIp = upnpResult.externalIpHost;
                m_LocalNat.basePort = upnpResult.externalPort;
                m_LocalNat.portPreserving = false;
                stunCandidates.erase(
                    std::remove_if(stunCandidates.begin(), stunCandidates.end(),
                                   [](const CandidateEndpoint& c)
                                   {
                                       return c.type.rfind(natpunch::kNatTypePrefix, 0) == 0;
                                   }),
                    stunCandidates.end());
                LOGI("%s mapped UDP %u -> %s (promoted local NAT to FullCone)",
                     upnpResult.viaNatPmp ? "NAT-PMP" : "UPnP IGD",
                     m_LocalPort4, SockAddrToString(pubEp.addr).c_str());
            }
        }
        }

        std::vector<CandidateEndpoint> candidates;
        for (const auto& c : primaryLan4) appendUnique(candidates, c);
        for (const auto& c : directPub4) appendUnique(candidates, c);
        for (const auto& c : stunCandidates) appendUnique(candidates, c);
        for (const auto& c : pub6List) appendUnique(candidates, c);
        for (const auto& c : vpnList) appendUnique(candidates, c);

        // Windows always advertises a loopback candidate so same-machine /
        // emulator peers can hole-punch without NAT. Omitting it made the
        // Android client unreachable from a host running on the same box.
        {
            CandidateEndpoint loopback;
            sockaddr_in lb4{};
            lb4.sin_family = AF_INET;
            inet_pton(AF_INET, "127.0.0.1", &lb4.sin_addr);
            lb4.sin_port = htons(m_LocalPort4);
            std::memcpy(&loopback.addr, &lb4, sizeof(sockaddr_in));
            loopback.addrLen = sizeof(sockaddr_in);
            loopback.type = "loopback";
            loopback.tier = 1;
            appendUnique(candidates, loopback);
        }

        // The wildcard socket was already sending and listening. Publish its
        // port last so that a second, reciprocal path can pass port filtering.
        natpunch::AppendIPv6Fallbacks<sockaddr_in6>(candidates,
            m_EnableIPv6Direct && !m_BackgroundProbe && m_Sock6 >= 0, htons(m_LocalPort6));
        for (const auto& c : candidates)
        {
            if (c.tier == 2 && c.addr.ss_family == AF_INET6)
                m_AdvertisedV6.push_back(reinterpret_cast<const sockaddr_in6*>(&c.addr)->sin6_addr);
        }
        outCandidatesJson = BuildCandidatesJson(candidates);
        LOGI("UDP bound, candidates=%s", SummarizeCandidateTypes(candidates).c_str());
        return true;
    }

    std::string MobileTransport::SockAddrToString(const sockaddr_storage& ss)
    {
        char ip[INET6_ADDRSTRLEN]{};
        if (ss.ss_family == AF_INET)
        {
            const auto* sa4 = reinterpret_cast<const sockaddr_in*>(&ss);
            inet_ntop(AF_INET, &sa4->sin_addr, ip, sizeof(ip));
            return std::string(ip) + ":" + std::to_string(ntohs(sa4->sin_port));
        }
        if (ss.ss_family == AF_INET6)
        {
            const auto* sa6 = reinterpret_cast<const sockaddr_in6*>(&ss);
            inet_ntop(AF_INET6, &sa6->sin6_addr, ip, sizeof(ip));
            return "[" + std::string(ip) + "]:" + std::to_string(ntohs(sa6->sin6_port));
        }
        return {};
    }

    std::string MobileTransport::BuildCandidatesJson(const std::vector<CandidateEndpoint>& list)
    {
        std::ostringstream oss;
        oss << "[";
        for (size_t i = 0; i < list.size(); ++i)
        {
            if (i > 0) oss << ",";
            char ip[INET6_ADDRSTRLEN]{};
            uint16_t port = 0;
            if (list[i].addr.ss_family == AF_INET)
            {
                const auto* sa4 = reinterpret_cast<const sockaddr_in*>(&list[i].addr);
                inet_ntop(AF_INET, &sa4->sin_addr, ip, sizeof(ip));
                port = ntohs(sa4->sin_port);
            }
            else if (list[i].addr.ss_family == AF_INET6)
            {
                const auto* sa6 = reinterpret_cast<const sockaddr_in6*>(&list[i].addr);
                inet_ntop(AF_INET6, &sa6->sin6_addr, ip, sizeof(ip));
                port = ntohs(sa6->sin6_port);
            }
            oss << "{\"ip\":\"" << ip << "\",\"port\":" << port << ",\"type\":\"" << natpunch::DirectCandidateType(list[i].type) << "\"}";
        }
        oss << "]";
        return oss.str();
    }

    std::vector<CandidateEndpoint> MobileTransport::ParseCandidatesJson(const char* jsonStr)
    {
        std::vector<CandidateEndpoint> result;
        if (!jsonStr) return result;
        std::string s(jsonStr);
        std::regex objRegex(R"(\{[^}]*\})");
        std::regex ipRegex("\"ip\"\\s*:\\s*\"([^\"]+)\"");
        std::regex portRegex("\"port\"\\s*:\\s*(\\d+)");
        std::regex typeRegex("\"type\"\\s*:\\s*\"([^\"]+)\"");

        for (std::sregex_iterator it(s.begin(), s.end(), objRegex), end; it != end; ++it)
        {
            std::string obj = it->str();
            std::smatch mIp, mPort, mType;
            if (!std::regex_search(obj, mIp, ipRegex) || !std::regex_search(obj, mPort, portRegex))
                continue;
            std::string ipStr = mIp[1].str();
            int portVal = std::atoi(mPort[1].str().c_str());
            if (portVal <= 0 || portVal > 65535) continue;
            std::string typeStr = std::regex_search(obj, mType, typeRegex) ? mType[1].str() : "";

            sockaddr_in sa4{};
            if (inet_pton(AF_INET, ipStr.c_str(), &sa4.sin_addr) == 1)
            {
                uint32_t ipHost = ntohl(sa4.sin_addr.s_addr);
                const natpunch::IPv4Class cls = natpunch::ClassifyIPv4(ipHost);
                std::string resolvedType =
                    typeStr.empty() ? (cls == natpunch::IPv4Class::Lan ? "lan4" : "srflx") : typeStr;
                int tier = 0;
                if (!natpunch::ClassifyPeerIPv4Candidate(ipHost, resolvedType, tier)) continue;
                sa4.sin_family = AF_INET;
                sa4.sin_port = htons(static_cast<uint16_t>(portVal));
                CandidateEndpoint ep;
                std::memcpy(&ep.addr, &sa4, sizeof(sockaddr_in));
                ep.addrLen = sizeof(sockaddr_in);
                ep.type = resolvedType;
                ep.tier = tier;
                result.push_back(ep);
                continue;
            }

            sockaddr_in6 sa6{};
            if (inet_pton(AF_INET6, ipStr.c_str(), &sa6.sin6_addr) == 1)
            {
                const char* resolvedType = nullptr;
                int tier = 0;
                if (!natpunch::ClassifyOptedInIPv6Candidate(sa6.sin6_addr.s6_addr, typeStr, resolvedType, tier)) continue;
                sa6.sin6_family = AF_INET6;
                sa6.sin6_port = htons(static_cast<uint16_t>(portVal));
                CandidateEndpoint ep;
                std::memcpy(&ep.addr, &sa6, sizeof(sockaddr_in6));
                ep.addrLen = sizeof(sockaddr_in6);
                ep.type = resolvedType;
                ep.tier = tier;
                result.push_back(ep);
            }
        }
        return result;
    }

    bool MobileTransport::IsOnLinkIPv6Peer(const sockaddr_storage& addr) const
    {
        if (addr.ss_family != AF_INET6) return false;
        const auto* addr6 = reinterpret_cast<const sockaddr_in6*>(&addr);
        return natpunch::IsIPv6OnLink(m_IPv6OnLinkNetworks, addr6->sin6_addr.s6_addr);
    }

    bool MobileTransport::ConnectPeerP2P(
        const uint8_t sessionToken[16],
        const char* peerCandidatesJson,
        int32_t punchTimeoutMs,
        int32_t& outTransportRoute,
        std::string& outActiveEndpoint)
    {
        m_LastPunchTiming.clear();
        if (m_Sock4 < 0 || !sessionToken) return false;
        const uint64_t enteredAt = NowMillis();
        const int32_t attempt = ++m_PunchAttemptCount;
        std::memcpy(m_SessionToken, sessionToken, 16);
        outTransportRoute = 0;

        auto setNonBlock = [](int s)
        {
            if (s < 0) return;
            int f = fcntl(s, F_GETFL, 0);
            if (f >= 0) fcntl(s, F_SETFL, f | O_NONBLOCK);
        };
        setNonBlock(m_Sock4);
        setNonBlock(m_Sock6);

        auto peerCandidates = ParseCandidatesJson(peerCandidatesJson);
        if (!m_EnableIPv6Direct || m_Sock6 < 0)
            std::erase_if(peerCandidates, [](const auto& candidate) { return candidate.addr.ss_family == AF_INET6; });
        if (peerCandidates.empty())
        {
            LOGW("No valid peer candidates for direct P2P");
            return false;
        }
        const size_t onLinkIPv6Count = std::erase_if(peerCandidates, [this](const CandidateEndpoint& candidate)
        {
            return IsOnLinkIPv6Peer(candidate.addr);
        });
        const bool useIPv6 = std::any_of(peerCandidates.begin(), peerCandidates.end(), [](const auto& candidate)
        {
            return candidate.addr.ss_family == AF_INET6;
        });
        if (onLinkIPv6Count > 0)
            LOGI("Excluded %zu on-link IPv6 candidates; LAN uses IPv4", onLinkIPv6Count);

        if (attempt >= 2)
        {
            std::vector<CandidateEndpoint> expanded;
            for (const auto& c : peerCandidates)
            {
                if (c.tier != 3 || c.addr.ss_family != AF_INET) continue;
                const auto* baseSa = reinterpret_cast<const sockaddr_in*>(&c.addr);
                const int basePort = ntohs(baseSa->sin_port);
                static constexpr int kOffsets[] = {-1, 1, 2};
                for (int off : kOffsets)
                {
                    int p = basePort + off;
                    if (p <= 0 || p > 65535) continue;
                    CandidateEndpoint extra = c;
                    reinterpret_cast<sockaddr_in*>(&extra.addr)->sin_port = htons(static_cast<uint16_t>(p));
                    bool exists = false;
                    for (const auto& cur : peerCandidates)
                    {
                        if (IsSameAddr(cur.addr, extra.addr))
                        {
                            exists = true;
                            break;
                        }
                    }
                    if (!exists)
                    {
                        for (const auto& cur : expanded)
                        {
                            if (IsSameAddr(cur.addr, extra.addr))
                            {
                                exists = true;
                                break;
                            }
                        }
                    }
                    if (!exists) expanded.push_back(extra);
                }
            }
            for (auto& ex : expanded)
            {
                peerCandidates.push_back(std::move(ex));
            }
        }

        bool hasRealLan = false;
        int peerV6Count = 0;
        std::vector<CandidateEndpoint> peerPublicEps;
        std::vector<uint32_t> peerLanIps;
        std::vector<uint32_t> peerPublicIps;
        for (const auto& c : peerCandidates)
        {
            if (c.tier == 1 && c.type != "loopback")
            {
                hasRealLan = true;
                if (c.addr.ss_family == AF_INET)
                {
                    peerLanIps.push_back(ntohl(reinterpret_cast<const sockaddr_in*>(&c.addr)->sin_addr.s_addr));
                }
            }
            else if (c.tier == 2 && m_Sock6 >= 0)
            {
                ++peerV6Count;
            }
            else if (c.tier == 3 && c.addr.ss_family == AF_INET)
            {
                peerPublicEps.push_back(c);
                const uint32_t pubHost = ntohl(reinterpret_cast<const sockaddr_in*>(&c.addr)->sin_addr.s_addr);
                if (std::find(peerPublicIps.begin(), peerPublicIps.end(), pubHost) == peerPublicIps.end())
                {
                    peerPublicIps.push_back(pubHost);
                }
            }
        }

        const bool hasTier2 = peerV6Count > 0;
        natpunch::NatKind peerNat = natpunch::NatKind::Unknown;
        int peerNatDelta = 0;
        bool peerPortPreserving = false;
        uint16_t peerNatPort = 0;
        uint16_t peerSrflxPort = 0;
        uint32_t peerPublicIp = 0; // network byte order
        for (const auto& c : peerCandidates)
        {
            if (c.addr.ss_family != AF_INET || c.tier != 3) continue;
            const auto* sa = reinterpret_cast<const sockaddr_in*>(&c.addr);
            if (natpunch::DecodeNatType(c.type, peerNat, peerNatDelta, &peerPortPreserving))
            {
                peerNatPort = ntohs(sa->sin_port);
                peerPublicIp = sa->sin_addr.s_addr;
                break;
            }
        }
        for (const auto& c : peerCandidates)
        {
            if (c.addr.ss_family != AF_INET || c.tier != 3) continue;
            const auto* sa = reinterpret_cast<const sockaddr_in*>(&c.addr);
            if (peerPublicIp == 0) peerPublicIp = sa->sin_addr.s_addr;
            if (sa->sin_addr.s_addr == peerPublicIp && peerSrflxPort == 0 &&
                c.type.rfind(natpunch::kNatTypePrefix, 0) != 0)
            {
                peerSrflxPort = ntohs(sa->sin_port);
            }
        }

        bool samePublicIp = false;
        for (uint32_t lp : m_LocalPublicIps)
        {
            if (std::find(peerPublicIps.begin(), peerPublicIps.end(), lp) != peerPublicIps.end())
            {
                samePublicIp = true;
                break;
            }
        }
        const bool knownDifferentPublicIp = !m_LocalPublicIps.empty() && !peerPublicIps.empty() && !samePublicIp;
        bool sameLanSubnet = false;
        for (uint32_t llan : m_LocalLanIps)
        {
            for (uint32_t planIp : peerLanIps)
            {
                if (natpunch::IsSameSubnet24(llan, planIp))
                {
                    sameLanSubnet = true;
                    break;
                }
            }
            if (sameLanSubnet) break;
        }
        const bool serverSamePublic = m_ServerSamePublicNet.load(std::memory_order_acquire);
        const bool likelySameLan =
            onLinkIPv6Count > 0 ||
            serverSamePublic ||
            samePublicIp ||
            (sameLanSubnet && !knownDifferentPublicIp) ||
            (hasRealLan && (m_LocalPublicIps.empty() || peerPublicIps.empty()));

        // The signaling hint coordinates NAT mappings. Public IPv6 can start
        // immediately while keeping the original IPv4 start time and budget.
        const bool foregroundIPv6 = !m_BackgroundProbe && !likelySameLan && hasTier2 && m_HasPublicV6;
        const int32_t syncDelayMs = attempt == 1 ? m_PunchDelayMs.exchange(0, std::memory_order_acq_rel) : 0;
        const int32_t ipv4DelayMs = foregroundIPv6 ? syncDelayMs : 0;
        if (foregroundIPv6)
        {
            std::stable_partition(peerCandidates.begin(), peerCandidates.end(),
                                  [](const auto& c) { return c.tier == 2; });
        }
        else
        {
            if (syncDelayMs > 0)
            {
                const uint64_t waitEnd = NowMillis() + static_cast<uint64_t>(syncDelayMs);
                while (!m_Closed.load(std::memory_order_acquire) && !m_ProbeCancelled.load() && !IsHostCancelled())
                {
                    const uint64_t cur = NowMillis();
                    if (cur >= waitEnd) break;
                    const uint64_t stepMs = std::min<uint64_t>(10ULL, waitEnd - cur);
                    std::this_thread::sleep_for(std::chrono::milliseconds(stepMs));
                }
                if (m_Closed.load(std::memory_order_acquire) || IsHostCancelled()) return false;
            }
        }

        const auto v6Targets = natpunch::PlanIPv6Targets<sockaddr_in6>(peerCandidates, !m_BackgroundProbe);
        const uint64_t tStart = NowMillis();
        const uint16_t effectivePeerBase = peerNatPort != 0 ? peerNatPort : peerSrflxPort;
        const uint16_t effectivePeerAlt =
            (peerSrflxPort != 0 && peerSrflxPort != effectivePeerBase) ? peerSrflxPort : 0;
        const auto network = likelySameLan || m_BackgroundProbe
            ? natpunch::MainlandProfile{} : m_P2pQuality.Profile();
        const auto budgetProfile = network.Budget(natpunch::GetEffectivePunchProfile(tStart), m_LocalNat, peerNat);
        const auto confirmationMs = [&](int tier, uint64_t elapsed) {
            return network.ConfirmationMs(tier, elapsed, m_LocalNat, peerNat);
        };
        natpunch::PunchPlan plan;
        if (peerPublicIp != 0)
        {
            plan = m_BackgroundProbe
                ? natpunch::PlanBackgroundPunch(m_LocalNat, peerNat, peerNatDelta, effectivePeerBase,
                                                effectivePeerAlt)
                : natpunch::PlanPunch(m_LocalNat, peerNat, peerNatDelta, effectivePeerBase,
                                      effectivePeerAlt, budgetProfile, peerPortPreserving);
        }
        const int sweepBudget = natpunch::SweepPortsForAttempt(plan, attempt);
        const bool hasPlanWork = natpunch::HasPunchPlanWork(plan, sweepBudget);
        // Avoid building the IPv4 port list before the first direct probes.
        auto prepareSweep = [&]()
        {
            if (plan.sweepPorts && sweepBudget > 0)
            {
                const uint16_t h1 = peerSrflxPort != 0 ? peerSrflxPort : peerNatPort;
                const uint16_t h2 = (peerNatPort != 0 && peerNatPort != h1) ? peerNatPort : 0;
                const bool needFreshSweep =
                    !m_PortSweep || natpunch::RefreshSweepForAttempt(plan, attempt, h1, h2) ||
                    m_SweepHintIp != peerPublicIp || m_SweepHintPort1 != h1 || m_SweepHintPort2 != h2;
                if (needFreshSweep)
                {
                    m_PortSweep = std::make_unique<natpunch::PortSweep>(h1, h2, plan, peerNat, m_BackgroundProbe);
                    m_SweepHintIp = peerPublicIp;
                    m_SweepHintPort1 = h1;
                    m_SweepHintPort2 = h2;
                }
            }
        };

        uint8_t punchPkt[24]{};
        std::memcpy(punchPkt, proto::kMagic, 4);
        punchPkt[4] = proto::kVersion;
        punchPkt[5] = static_cast<uint8_t>(proto::WireMsgType::Punch);
        punchPkt[6] = static_cast<uint8_t>(m_LocalRole);
        std::memcpy(punchPkt + 8, m_SessionToken, 16);

        uint8_t punchAckPkt[24]{};
        std::memcpy(punchAckPkt, proto::kMagic, 4);
        punchAckPkt[4] = proto::kVersion;
        punchAckPkt[5] = static_cast<uint8_t>(proto::WireMsgType::PunchAck);
        punchAckPkt[6] = static_cast<uint8_t>(m_LocalRole);
        punchAckPkt[7] = 0;
        std::memcpy(punchAckPkt + 8, m_SessionToken, 16);

        uint8_t punchNomPkt[24]{};
        std::memcpy(punchNomPkt, punchAckPkt, sizeof(punchNomPkt));
        punchNomPkt[7] = natpunch::kPunchFlagNominate;

        const bool localIsSym =
            (m_LocalNat.kind == natpunch::NatKind::SymEasy || m_LocalNat.kind == natpunch::NatKind::SymHard);
        const bool isController = (m_LocalRole == proto::PeerRole::Client);

        const uint64_t tStartNonLan = likelySameLan ? 220ULL : static_cast<uint64_t>(ipv4DelayMs);
        const auto initialPeerPorts = natpunch::InitialPredictedPorts(peerNat, effectivePeerBase, peerNatDelta);
        const uint64_t predictionEnd = tStartNonLan + natpunch::PredictedPortProbes::kDurationMs;
        int tStartPlan = ipv4DelayMs + natpunch::PunchPlanDelayMs(plan, punchTimeoutMs, likelySameLan,
            hasTier2 && m_HasPublicV6, attempt == 1 && !m_BackgroundProbe);
        if (!initialPeerPorts.empty() ||
            (plan.mode == natpunch::PunchMode::SymToCone_SymSide && m_LocalNat.kind == natpunch::NatKind::SymEasy))
        {
            tStartPlan = std::max(tStartPlan, static_cast<int>(predictionEnd));
        }
        const auto sweepStart = static_cast<uint64_t>(natpunch::SweepStartMs(plan));
        punchTimeoutMs = ipv4DelayMs + natpunch::DirectAttemptMs(
            plan, punchTimeoutMs, tStartPlan - ipv4DelayMs, attempt, foregroundIPv6);
        const uint64_t probeDeadline = tStart + static_cast<uint64_t>(std::max(500, punchTimeoutMs));
        uint64_t deadline = probeDeadline;

        uint64_t lastBlastMs = 0;
        uint64_t lastStunKeepaliveMs = 0;
        uint64_t lastCanaryMs = 0;
        uint32_t canarySeq = 0;
        bool canaryPending = false;
        int canaryMissed = 0;
        bool sweepCapped = false;
        int sweepTxFailCount = 0;
        uint64_t upgradeWaitDeadline = 0;
        uint64_t ackGraceDeadline = 0;
        uint64_t lastNominateMs = 0;
        bool receivedPunch = false;
        bool receivedAck = false;
        bool localNominated = false;
        bool peerNominated = false;
        bool planSocketsOpened = false;
        bool unknownNeighborSent = false;
        int bestTier = 99;
        sockaddr_storage bestPeer{};
        socklen_t bestPeerLen = 0;
        int bestSock = -1;
        size_t nextBackgroundCandidate = 0;
        uint64_t lastSprayMs = 0;
        natpunch::PredictedPortProbes initialPortProbes;
        natpunch::PredictedPortProbes predictedProbes;
        size_t predictedSocket = 0;
        int anchorWave0Count = 0;
        int anchorWave1Count = 0;
        int sweepSent = 0;
        int txFailCount = 0;
        int lastTxErr = 0;
        int lastRxErr = 0;
        natpunch::IPv6PunchStats v6;
        int v6AltTx = 0;
        int v6RxSock = 0;
        bool pollFault = false;
        bool sawPeerPacket = false;
        bool timedOut = false;
        std::vector<uint16_t> sweepBatch;
        std::vector<int> punchSocks;
        std::vector<pollfd> pfds;
        sockaddr_storage sprayDst{};
        auto* sprayDst4 = reinterpret_cast<sockaddr_in*>(&sprayDst);
        sprayDst4->sin_family = AF_INET;
        sprayDst4->sin_addr.s_addr = peerPublicIp;

        auto sendProbe = [&](int sock, const sockaddr_storage& addr, socklen_t len)
        {
            if (RawSendTo(sock, addr, len, punchPkt, sizeof(punchPkt))) return true;
            ++txFailCount;
            if (errno != 0) lastTxErr = errno;
            return false;
        };

        auto beginNomination = [&](uint64_t nowMs)
        {
            if (localNominated || bestSock < 0) return;
            localNominated = true;
            lastNominateMs = nowMs;
            for (int k = 0; k < 2; ++k)
            {
                RawSendTo(bestSock, bestPeer, bestPeerLen, punchNomPkt, sizeof(punchNomPkt));
            }
            const uint64_t confirmationLimit = probeDeadline + natpunch::kMaxWanNominationGraceMs;
            ackGraceDeadline = (std::min)(nowMs + confirmationMs(bestTier, nowMs - tStart),
                                          confirmationLimit);
            if (bestTier != 1) deadline = (std::max)(deadline, ackGraceDeadline);
        };

        LOGI("Direct punch start (attempt=%d role=%d sameLan=%d local=%s/%s peer=%s mode=%s profile=%s sweepBudget=%d timeout=%dms)",
             attempt, static_cast<int>(m_LocalRole), likelySameLan ? 1 : 0,
             natpunch::NatKindName(m_LocalNat.kind), natpunch::NatFilteringName(m_LocalNat.filtering),
             natpunch::NatKindName(peerNat), natpunch::PunchModeName(plan.mode),
             natpunch::PunchBudgetProfileName(plan.profile), sweepBudget, punchTimeoutMs);

        while (!m_Closed.load(std::memory_order_acquire) && !m_ProbeCancelled.load() && !IsHostCancelled())
        {
            uint64_t now = NowMillis();
            if (now >= deadline)
            {
                timedOut = true;
                break;
            }
            if (peerNominated) break;
            if (ackGraceDeadline > 0 && now >= ackGraceDeadline) break;

            if (isController && receivedAck && !localNominated &&
                upgradeWaitDeadline > 0 && now >= upgradeWaitDeadline)
            {
                beginNomination(now);
            }

            uint64_t elapsed = now - tStart;
            // Try predictions alongside the advertised candidates, never instead of them.
            const bool predictingPorts = !initialPeerPorts.empty() && elapsed < predictionEnd;
            if (predictingPorts && elapsed >= tStartNonLan && !receivedAck)
            {
                initialPortProbes.SendDue(initialPeerPorts, elapsed - tStartNonLan, [&](uint16_t port)
                {
                    sprayDst4->sin_port = htons(port);
                    sendProbe(m_Sock4, sprayDst, sizeof(sockaddr_in));
                });
            }
            const uint64_t blastInterval = m_BackgroundProbe ? 100ULL :
                (likelySameLan && elapsed < 240ULL) ? 15ULL
                : (elapsed < 350ULL ? 25ULL : (elapsed < 1000ULL ? 45ULL : 80ULL));
            if (lastBlastMs == 0 || now - lastBlastMs >= blastInterval)
            {
                lastBlastMs = now;
                bool firstV6InBatch = true;
                const size_t candidateCount = m_BackgroundProbe
                    ? std::min<size_t>(4, peerCandidates.size()) : peerCandidates.size();
                for (size_t i = 0; i < candidateCount; ++i)
                {
                    const size_t index = (nextBackgroundCandidate + i) % peerCandidates.size();
                    const auto& cand = peerCandidates[index];
                    if (elapsed < tStartNonLan && (foregroundIPv6 ? cand.tier != 2 : cand.tier > 1)) continue;
                    if (cand.tier == 2 && m_Sock6 < 0) continue;
                    if (receivedAck && cand.tier > bestTier) continue;
                    if (localNominated && cand.tier == bestTier) continue;
                    if (cand.addr.ss_family == AF_INET6)
                    {
                        const auto& target = v6Targets[index];
                        if (target.alternate) continue;
                        const bool cross = natpunch::CrossIPv6Pair(elapsed, foregroundIPv6,
                            !m_ExtraV6Socks.empty(), v6.firstRxMs >= 0 || receivedAck, target, index);
                        auto probe = [&](int sock, size_t destination)
                        {
                            const auto& endpoint = peerCandidates[destination];
                            ++v6.probes;
                            if (sendProbe(sock, endpoint.addr, endpoint.addrLen))
                            {
                                if (destination != index) ++v6AltTx;
                                if (cross) ++v6.crossTx;
                                v6.Sent(NowMillis() - tStart, firstV6InBatch);
                                firstV6InBatch = false;
                                return;
                            }
                            ++v6.sendFailures;
                            if (errno != 0) v6.lastError = errno;
                        };
                        // Keep the exact-to-exact path first. Reuse the existing
                        // wildcard send for the peer's paired port when present.
                        for (const auto& bv : m_ExtraV6Socks)
                            if (bv.sock >= 0) probe(bv.sock, cross ? target.wildcardIndex : index);
                        if (m_Sock6 >= 0) probe(m_Sock6, cross ? index : target.wildcardIndex);
                    }
                    else
                    {
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
                        if (cand.tier == 1 && cand.addr.ss_family == AF_INET)
                        {
                            const auto ip = ntohl(reinterpret_cast<const sockaddr_in*>(&cand.addr)->sin_addr.s_addr);
                            bool bound = false;
                            for (const auto& candidate : m_LanCandidates)
                            {
                                if (!candidate.route.Reaches(ip)) continue;
                                bound |= sendProbe(candidate.sock, cand.addr, cand.addrLen);
                            }
                            if (bound) continue;
                        }
#endif
                        if (m_Sock4 >= 0) sendProbe(m_Sock4, cand.addr, cand.addrLen);
                    }
                }
                if (m_BackgroundProbe && !peerCandidates.empty())
                    nextBackgroundCandidate = (nextBackgroundCandidate + candidateCount) % peerCandidates.size();

                if (!m_BackgroundProbe && plan.IsDefault() && peerNat == natpunch::NatKind::Unknown &&
                    peerPublicIp != 0 && peerSrflxPort != 0 && !receivedPunch &&
                    !unknownNeighborSent && elapsed >= tStartNonLan && (attempt >= 2 || elapsed >= 550ULL))
                {
                    unknownNeighborSent = true;
                    for (int off = 1; off <= 8; ++off)
                    {
                        for (int sgn : {1, -1})
                        {
                            const int p = static_cast<int>(peerSrflxPort) + sgn * off;
                            if (p >= 1024 && p <= 65535)
                            {
                                sprayDst4->sin_port = htons(static_cast<uint16_t>(p));
                                RawSendTo(m_Sock4, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt));
                            }
                        }
                    }
                }
                if (m_HasStunKeepaliveAddr && !localIsSym && (attempt >= 2 || elapsed >= 450ULL) &&
                    (lastStunKeepaliveMs == 0 || now - lastStunKeepaliveMs >= 350ULL))
                {
                    lastStunKeepaliveMs = now;
                    uint8_t rfcKa[20]{};
                    rfcKa[0] = 0x00;
                    rfcKa[1] = 0x01;
                    rfcKa[4] = 0x21;
                    rfcKa[5] = 0x12;
                    rfcKa[6] = 0xA4;
                    rfcKa[7] = 0x42;
                    sockaddr_storage stunSs{};
                    std::memcpy(&stunSs, &m_StunKeepaliveAddr, sizeof(sockaddr_in));
                    RawSendTo(m_Sock4, stunSs, sizeof(sockaddr_in), rfcKa, sizeof(rfcKa));
                }
                if (receivedPunch && !localNominated && bestSock >= 0)
                {
                    RawSendTo(bestSock, bestPeer, bestPeerLen, punchAckPkt, sizeof(punchAckPkt));
                }
            }

            if (localNominated && bestSock >= 0 && now - lastNominateMs >= natpunch::NominationRetryMs(bestTier))
            {
                lastNominateMs = now;
                RawSendTo(bestSock, bestPeer, bestPeerLen, punchNomPkt, sizeof(punchNomPkt));
                RawSendTo(bestSock, bestPeer, bestPeerLen, punchPkt, sizeof(punchPkt));
            }

            if (hasPlanWork && !receivedAck && elapsed >= static_cast<uint64_t>(tStartPlan))
            {
                const uint64_t planElapsed = elapsed - tStartPlan;
                if (!planSocketsOpened)
                {
                    prepareSweep();
                    planSocketsOpened = true;
                    if (plan.useDeterministicLocalPorts)
                    {
                        const uint16_t detBase = natpunch::DeterministicPunchBasePort(m_SessionToken);
                        for (int i = 0; i < plan.extraSockets && static_cast<int>(m_ExtraSocks.size()) < plan.extraSockets; ++i)
                        {
                            int xs = OpenExtraPunchSocketOnPort(static_cast<uint16_t>(detBase + i));
                            if (xs >= 0) m_ExtraSocks.push_back(xs);
                        }
                    }
                    else
                    {
                        while (static_cast<int>(m_ExtraSocks.size()) < plan.extraSockets)
                        {
                            int xs = OpenExtraPunchSocket();
                            if (xs < 0) break;
                            m_ExtraSocks.push_back(xs);
                        }
                    }
                    LOGI("NAT punch plan active (attempt=%d mode=%s extraSockets=%zu predictedPorts=%zu sweep=%d/%d)",
                         attempt, natpunch::PunchModeName(plan.mode), m_ExtraSocks.size(),
                         plan.peerPorts.size(), plan.sweepPorts ? 1 : 0, sweepBudget);
                }

                punchSocks.clear();
                if (m_Sock4 >= 0) punchSocks.push_back(m_Sock4);
                punchSocks.insert(punchSocks.end(), m_ExtraSocks.begin(), m_ExtraSocks.end());

                if (plan.mode == natpunch::PunchMode::PortPreservingBoth)
                {
                    if (lastSprayMs == 0 || now - lastSprayMs >= 140ULL)
                    {
                        lastSprayMs = now;
                        const uint16_t detBase = natpunch::DeterministicPunchBasePort(m_SessionToken);
                        for (int xs : m_ExtraSocks)
                        {
                            sockaddr_in la{};
                            socklen_t laLen = sizeof(la);
                            if (::getsockname(xs, reinterpret_cast<sockaddr*>(&la), &laLen) == 0 && la.sin_port != 0)
                            {
                                sprayDst4->sin_port = la.sin_port;
                                RawSendTo(xs, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt));
                            }
                        }
                        for (int i = 0; i < plan.extraSockets; ++i)
                        {
                            sprayDst4->sin_port = htons(static_cast<uint16_t>(detBase + i));
                            RawSendTo(m_Sock4, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt));
                        }
                    }
                }
                else if (plan.mode == natpunch::PunchMode::SymToCone_SymSide)
                {
                    if (lastSprayMs == 0 || now - lastSprayMs >= 160ULL)
                    {
                        const int burst = (lastSprayMs == 0) ? 2 : 1;
                        lastSprayMs = now;
                        for (int xs : punchSocks)
                        {
                            for (const auto& ep : peerPublicEps)
                            {
                                for (int b = 0; b < burst; ++b)
                                {
                                    RawSendTo(xs, ep.addr, ep.addrLen, punchPkt, sizeof(punchPkt));
                                }
                            }
                        }
                    }
                }
                else if (plan.mode == natpunch::PunchMode::SymToCone_ConeSide)
                {
                    if (plan.sprayPeerPorts && !sweepCapped && m_Sock4 >= 0)
                    {
                        predictedProbes.SendDue(plan.peerPorts, planElapsed, [&](uint16_t port)
                        {
                            sprayDst4->sin_port = htons(port);
                            if (!RawSendTo(m_Sock4, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt)))
                                ++sweepTxFailCount;
                        });
                    }
                    if (plan.sweepPorts && !sweepCapped && sweepBudget > 0 && m_PortSweep &&
                        planElapsed >= sweepStart)
                    {
                        const uint64_t sweepElapsed = planElapsed - sweepStart;
                        const int due = natpunch::SweepProbesDue(
                            sweepElapsed, sweepBudget, plan.sweepSpreadMs) - sweepSent;
                        if (due > 0)
                        {
                            sweepSent += due;
                            m_PortSweep->Take(static_cast<size_t>(due), sweepBatch);
                            for (uint16_t port : sweepBatch)
                            {
                                sprayDst4->sin_port = htons(port);
                                if (!RawSendTo(m_Sock4, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt)))
                                {
                                    ++sweepTxFailCount;
                                }
                            }
                        }
                    }
                }
                else if (plan.mode == natpunch::PunchMode::BothEasySym)
                {
                    if (lastSprayMs == 0 || now - lastSprayMs >= static_cast<uint64_t>(natpunch::kSprayIntervalMs))
                    {
                        lastSprayMs = now;
                        const int w0Burst = (anchorWave0Count == 0) ? 2 : 1;
                        ++anchorWave0Count;
                        for (int xs : punchSocks)
                        {
                            for (uint16_t port : plan.anchorWave0)
                            {
                                sprayDst4->sin_port = htons(port);
                                for (int b = 0; b < w0Burst; ++b)
                                {
                                    RawSendTo(xs, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt));
                                }
                            }
                        }
                        if (planElapsed >= static_cast<uint64_t>(plan.anchorWave1DelayMs))
                        {
                            const int w1Burst = (anchorWave1Count == 0) ? 2 : 1;
                            ++anchorWave1Count;
                            for (int xs : punchSocks)
                            {
                                for (uint16_t port : plan.anchorWave1)
                                {
                                    sprayDst4->sin_port = htons(port);
                                    for (int b = 0; b < w1Burst; ++b)
                                    {
                                        RawSendTo(xs, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt));
                                    }
                                }
                            }
                        }
                    }
                    if (plan.sweepPorts && !sweepCapped && sweepBudget > 0 && m_PortSweep &&
                        planElapsed >= sweepStart)
                    {
                        const uint64_t sweepElapsed = planElapsed - sweepStart;
                        const int due = natpunch::SweepProbesDue(
                            sweepElapsed, sweepBudget, plan.sweepSpreadMs) - sweepSent;
                        if (due > 0)
                        {
                            sweepSent += due;
                            for (int xs : punchSocks)
                            {
                                m_PortSweep->Take(static_cast<size_t>(due), sweepBatch);
                                for (uint16_t port : sweepBatch)
                                {
                                    sprayDst4->sin_port = htons(port);
                                    if (!RawSendTo(xs, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt)))
                                    {
                                        ++sweepTxFailCount;
                                    }
                                }
                            }
                        }
                    }
                }
                else
                {
                    if (plan.sprayPeerPorts && !sweepCapped && !punchSocks.empty())
                    {
                        predictedProbes.SendDue(plan.peerPorts, planElapsed, [&](uint16_t port)
                        {
                            sprayDst4->sin_port = htons(port);
                            const auto sock = punchSocks[predictedSocket++ % punchSocks.size()];
                            if (!RawSendTo(sock, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt)))
                                ++sweepTxFailCount;
                        });
                    }
                    if (!sweepCapped && sweepSent > 0 && m_HasStunKeepaliveAddr &&
                        (lastCanaryMs == 0 || now - lastCanaryMs >= 300ULL))
                    {
                        if (canaryPending) ++canaryMissed;
                        lastCanaryMs = now;
                        if (canaryMissed < 2)
                        {
                            uint8_t canaryReq[20]{};
                            canaryReq[1] = 0x01;
                            canaryReq[4] = 0x21;
                            canaryReq[5] = 0x12;
                            canaryReq[6] = 0xA4;
                            canaryReq[7] = 0x42;
                            std::memcpy(canaryReq + 8, "OSMC", 4);
                            ++canarySeq;
                            std::memcpy(canaryReq + 12, &canarySeq, 4);
                            std::memcpy(canaryReq + 16, m_NoncePrefix, 4);
                            sockaddr_storage stunSs{};
                            std::memcpy(&stunSs, &m_StunKeepaliveAddr, sizeof(sockaddr_in));
                            if (RawSendTo(m_Sock4, stunSs, sizeof(sockaddr_in), canaryReq, sizeof(canaryReq)))
                            {
                                canaryPending = true;
                            }
                            else
                            {
                                ++sweepTxFailCount;
                            }
                        }
                    }
                    if (!sweepCapped && (canaryMissed >= 2 || sweepTxFailCount >= 4))
                    {
                        sweepCapped = true;
                        natpunch::RecordRouterNatPressure(now);
                        LOGW("Router/ONT NAT pressure detected (canaryMissed=%d txFail=%d sweepSent=%d); "
                             "halting sweep expansion and enabling conservative mode for 30m",
                             canaryMissed, sweepTxFailCount, sweepSent);
                    }
                    if (plan.sweepPorts && !sweepCapped && sweepBudget > 0 && m_PortSweep &&
                        planElapsed >= sweepStart)
                    {
                        const uint64_t sweepElapsed = planElapsed - sweepStart;
                        const int due = natpunch::SweepProbesDue(
                            sweepElapsed, sweepBudget, plan.sweepSpreadMs) - sweepSent;
                        if (due > 0)
                        {
                            sweepSent += due;
                            for (int xs : punchSocks)
                            {
                                m_PortSweep->Take(static_cast<size_t>(due), sweepBatch);
                                for (uint16_t port : sweepBatch)
                                {
                                    sprayDst4->sin_port = htons(port);
                                    if (!RawSendTo(xs, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt)))
                                    {
                                        ++sweepTxFailCount;
                                    }
                                }
                            }
                        }
                    }
                }
                if (!sweepCapped && sweepTxFailCount >= 4)
                {
                    sweepCapped = true;
                    natpunch::RecordRouterNatPressure(now);
                    LOGW("Local UDP send backpressure detected (txFail=%d sweepSent=%d); "
                         "halting sweep expansion and enabling conservative mode for 30m",
                         sweepTxFailCount, sweepSent);
                }
            }

            pfds.clear();
            pfds.push_back({m_Sock4, POLLIN, 0});
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
            for (const auto& candidate : m_LanCandidates) pfds.push_back({candidate.sock, POLLIN, 0});
#endif
            const size_t firstV6Fd = pfds.size();
            if (useIPv6)
            {
                for (const auto& bv : m_ExtraV6Socks)
                {
                    if (bv.sock >= 0) pfds.push_back({bv.sock, POLLIN, 0});
                }
                pfds.push_back({m_Sock6, POLLIN, 0});
            }
            const size_t endV6Fd = pfds.size();
            for (int xs : m_ExtraSocks) pfds.push_back({xs, POLLIN, 0});
            const nfds_t nfds = static_cast<nfds_t>(pfds.size());

            int sel = ::poll(pfds.data(), nfds, 8);
            if (sel < 0 && errno != EINTR) lastRxErr = errno;
            if (sel > 0)
            {
                for (nfds_t i = 0; i < nfds; ++i)
                {
                    const int rs = pfds[i].fd;
                    const short events = pfds[i].revents;
                    if (events & (POLLERR | POLLNVAL | POLLHUP))
                    {
                        pollFault = true;
                        if (i >= firstV6Fd && i < endV6Fd)
                        {
                            // POLLERR may arrive without POLLIN. Read and clear
                            // SO_ERROR, then still drain any queued datagrams.
                            ++v6.pollErrorEvents;
                            int error = 0;
                            socklen_t len = sizeof(error);
                            if (events & POLLNVAL) error = EBADF;
                            else if (::getsockopt(rs, SOL_SOCKET, SO_ERROR, &error, &len) != 0) error = errno;
                            if (error != 0) v6.lastPollError = error;
                        }
                    }
                    if ((events & POLLIN) == 0) continue;
                    for (int drain = 0; drain < 32; ++drain)
                    {
                        uint8_t buf[2048];
                        sockaddr_storage from{};
                        socklen_t fromLen = sizeof(from);
                        ssize_t n = ::recvfrom(rs, buf, sizeof(buf), MSG_DONTWAIT,
                                               reinterpret_cast<sockaddr*>(&from), &fromLen);
                        if (n >= 0 && from.ss_family == AF_INET6 && v6.firstRawRxMs < 0)
                        {
                            v6RxSock = rs == m_Sock6 ? 2 : 1;
                            v6.ReceivedRaw(NowMillis() - tStart);
                        }
                        if (n <= 0)
                        {
                            if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)
                            {
                                lastRxErr = errno;
                            }
                            break;
                        }
                        if (rs == m_Sock4 && n >= 20 && buf[0] == 0x01 && buf[1] == 0x01 &&
                            buf[4] == 0x21 && buf[5] == 0x12 && buf[6] == 0xA4 && buf[7] == 0x42 &&
                            std::memcmp(buf + 8, "OSMC", 4) == 0)
                        {
                            canaryPending = false;
                            canaryMissed = 0;
                            continue;
                        }
                        if (n < 24 || std::memcmp(buf, proto::kMagic, 4) != 0 || buf[4] != proto::kVersion)
                        {
                            continue;
                        }

                        const auto type = static_cast<proto::WireMsgType>(buf[5]);
                        const uint64_t rxNow = NowMillis();

                        if ((type == proto::WireMsgType::Punch || type == proto::WireMsgType::PunchAck) &&
                            std::memcmp(buf + 8, m_SessionToken, 16) == 0 &&
                            buf[6] == static_cast<uint8_t>(RemoteRole()))
                        {
                            sawPeerPacket = true;
                            if (IsOnLinkIPv6Peer(from)) continue;
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
                            if (std::any_of(m_LanCandidates.begin(), m_LanCandidates.end(), [&](const auto& candidate)
                            {
                                return candidate.sock == rs && (from.ss_family != AF_INET ||
                                    !candidate.route.Reaches(ntohl(reinterpret_cast<const sockaddr_in*>(&from)->sin_addr.s_addr)));
                            })) continue;
#endif
                            int tier = ClassifySockAddrTier(from);
                            for (const auto& c : peerCandidates)
                            {
                                if (IsSameAddr(c.addr, from)) { tier = c.tier; break; }
                            }
                            const bool hasNominate =
                                (type == proto::WireMsgType::PunchAck) &&
                                ((buf[7] & natpunch::kPunchFlagNominate) != 0);
                            if (from.ss_family == AF_INET6)
                                v6.Received(rxNow - tStart, type == proto::WireMsgType::PunchAck, hasNominate);

                            if (!isController && hasNominate)
                            {
                                bestTier = tier;
                                bestPeer = from;
                                bestPeerLen = fromLen;
                                bestSock = rs;
                                receivedPunch = true;
                                receivedAck = true;
                                peerNominated = true;
                                RawSendTo(rs, from, fromLen, punchNomPkt, sizeof(punchNomPkt));
                                break;
                            }

                            if (isController && hasNominate &&
                                (!localNominated || (rs == bestSock && IsSameAddr(from, bestPeer))))
                            {
                                bestTier = tier;
                                bestPeer = from;
                                bestPeerLen = fromLen;
                                bestSock = rs;
                                receivedPunch = true;
                                receivedAck = true;
                                peerNominated = true;
                                break;
                            }

                            const bool replyNom =
                                localNominated && rs == bestSock && IsSameAddr(from, bestPeer);
                            if (!replyNom && (type == proto::WireMsgType::Punch || !isController))
                                RawSendTo(rs, from, fromLen, punchAckPkt, sizeof(punchAckPkt));

                            if (!receivedPunch || (!receivedAck && tier < bestTier))
                            {
                                bestTier = tier;
                                bestPeer = from;
                                bestPeerLen = fromLen;
                                bestSock = rs;
                                receivedPunch = true;
                            }

                            if (type == proto::WireMsgType::PunchAck)
                            {
                                const bool upgraded = receivedAck && (tier < bestTier);
                                if (!receivedAck || upgraded)
                                {
                                    receivedAck = true;
                                    bestTier = tier;
                                    bestPeer = from;
                                    bestPeerLen = fromLen;
                                    bestSock = rs;
                                    if (localNominated && upgraded)
                                    {
                                        localNominated = false;
                                        ackGraceDeadline = 0;
                                    }
                                }

                                if (isController)
                                {
                                    const uint64_t rxElapsed = rxNow - tStart;
                                    const bool waitForLan = (bestTier > 1) && likelySameLan && rxElapsed < 260ULL;
                                    const bool waitForV6 = (bestTier > 2) && !likelySameLan &&
                                                           hasTier2 && m_HasPublicV6 && rxElapsed < 180ULL;
                                    if (!waitForLan && !waitForV6)
                                    {
                                        beginNomination(rxNow);
                                    }
                                    else if (upgradeWaitDeadline == 0)
                                    {
                                        upgradeWaitDeadline = waitForLan
                                            ? std::min(tStart + 300ULL, rxNow + 150ULL)
                                            : std::min(tStart + 220ULL, rxNow + 100ULL);
                                    }
                                }
                                else
                                {
                                    const uint64_t confirmationLimit = probeDeadline + natpunch::kMaxWanNominationGraceMs;
                                    const uint64_t responseDeadline = (std::min)(
                                        rxNow + confirmationMs(bestTier, rxNow - tStart), confirmationLimit);
                                    deadline = (std::max)(deadline, responseDeadline);
                                }
                            }
                        }
                    }
                    if (peerNominated || (ackGraceDeadline > 0 && NowMillis() >= ackGraceDeadline))
                    {
                        break;
                    }
                }
            }
        }

        if (m_Closed.load(std::memory_order_acquire) || IsHostCancelled()) return false;
        if (!m_BackgroundProbe)
        {
            // A foreground IPv6 attempt has public peers sorted first. Query
            // the selected source only after timeout, never in the send loop.
            int routeError = 0;
            const bool silentV6 = foregroundIPv6 && timedOut && !m_ProbeCancelled.load() &&
                v6.firstTxMs >= 0 && v6.firstRawRxMs < 0 && !sawPeerPacket;
            const int routeMatch = silentV6
                ? IPv6RouteMatch(peerCandidates.front(), m_AdvertisedV6, routeError) : -1;
            // A wide symmetric NAT gets no fresh IPv4 sweep on retry. Report
            // only clean, fully elapsed first attempts to the caller. A local
            // failure or even one valid peer packet must preserve the retry.
            const bool silentRepeat = silentV6 && attempt == 1 && punchTimeoutMs >= 3000 &&
                plan.mode == natpunch::PunchMode::SymToSymHard && plan.sweepPorts &&
                !plan.sprayPeerPorts && plan.sweepPortsPerSocketRetry == 0 &&
                planSocketsOpened && txFailCount == 0 && sweepTxFailCount == 0 &&
                lastRxErr == 0 && !pollFault && routeError == 0;
            // No IPs, ports or credentials. Packet offsets use the same zero
            // as the desktop: the start of the native probe loop's budget.
            char timing[1024];
            const int n = std::snprintf(timing, sizeof(timing),
                R"({"stunMs":%d,"stunReplies":%d,"setupMs":%d,"syncHintMs":%d,"ipv4DelayMs":%d,)"
                R"("timeoutMs":%d,"sameLan":%d,"localV6":%d,"peerV6":%d,"v6Probes":%d,)"
                R"("v6TxFail":%d,"v6TxErr":%d,"firstTxMs":%d,"firstRxMs":%d,"firstAckMs":%d,)"
                R"("firstNominationMs":%d,"ipv4PlanStarted":%d,"rxErr":%d,)"
                R"("firstRawRxMs":%d,"txBeforeRx":%d,"maxTxGapMs":%d,"lastTxBeforeRxMs":%d,)"
                R"("v6LocalN":%d,"v6PeerN":%d,"v6AltTx":%d,"v6RxSock":%d,"v6PollN":%d,)"
                R"("v6PollErr":%d,"v6RouteMatch":%d,"v6RouteErr":%d,"silentRepeat":%d,"v6CrossTx":%d})",
                m_StunMs, m_StunReplies, static_cast<int>(tStart - enteredAt), syncDelayMs, ipv4DelayMs,
                punchTimeoutMs, likelySameLan, m_HasPublicV6, hasTier2, v6.probes,
                v6.sendFailures, v6.lastError, v6.firstTxMs, v6.firstRxMs, v6.firstAckMs,
                v6.firstNominationMs, planSocketsOpened, lastRxErr,
                v6.firstRawRxMs, v6.txBeforeRx, v6.maxTxGapMs, v6.lastTxBeforeRxMs,
                static_cast<int>(m_AdvertisedV6.size()), peerV6Count, v6AltTx, v6RxSock, v6.pollErrorEvents,
                v6.lastPollError, routeMatch, routeError, silentRepeat, v6.crossTx);
            if (n > 0 && n < static_cast<int>(sizeof(timing))) m_LastPunchTiming.assign(timing, n);
        }
        if (hasTier2 && !m_BackgroundProbe)
        {
            LOGI("IPv6 punch (attempt=%d probes=%d txFail=%d txErr=%d firstTxMs=%d firstRxMs=%d "
                 "firstAckMs=%d firstNominationMs=%d ipv4PlanDelayMs=%d ipv4PlanStarted=%d "
                 "firstRawRxMs=%d txBeforeRx=%d maxTxGapMs=%d lastTxBeforeRxMs=%d)",
                 attempt, v6.probes, v6.sendFailures, v6.lastError, v6.firstTxMs, v6.firstRxMs,
                 v6.firstAckMs, v6.firstNominationMs, hasPlanWork ? tStartPlan : -1, planSocketsOpened ? 1 : 0,
                 v6.firstRawRxMs, v6.txBeforeRx, v6.maxTxGapMs, v6.lastTxBeforeRxMs);
        }
        if (!peerNominated || bestSock < 0 || m_ProbeCancelled.load())
        {
            m_NoPunchReply = !receivedPunch && !receivedAck;
            CloseExtraSockets();
            const std::string peerTypeSummary = SummarizeCandidateTypes(peerCandidates);
            const size_t sweepSockMul = (plan.mode == natpunch::PunchMode::SymToCone_ConeSide)
                                            ? 1U
                                            : std::max<size_t>(punchSocks.size(), 1U);
            LOGW("P2P punch attempt %d did not complete within %dms (local=%s/%s peer=%s mode=%s sameLan=%d "
                 "peerTypes=%s reply=%d ack=%d txFail=%d txErr=%d rxErr=%d sweepProbes=%d)",
                 attempt, punchTimeoutMs,
                 natpunch::NatKindName(m_LocalNat.kind), natpunch::NatFilteringName(m_LocalNat.filtering),
                 natpunch::NatKindName(peerNat), natpunch::PunchModeName(plan.mode), likelySameLan ? 1 : 0,
                 peerTypeSummary.c_str(), receivedPunch, receivedAck, txFailCount, lastTxErr, lastRxErr,
                 sweepSent * static_cast<int>(sweepSockMul));
            return false;
        }

#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
        for (const auto& candidate : m_LanCandidates)
        {
            if (candidate.sock != bestSock) continue;
            m_ActiveLanRoute = candidate.route;
            bestTier = 1;
            break;
        }
#endif
        bool wonOnExtraV6 = false;
        uint16_t wonExtraV6Port = 0;
        for (const auto& bv : m_ExtraV6Socks)
        {
            if (bv.sock == bestSock)
            {
                wonOnExtraV6 = true;
                wonExtraV6Port = bv.port;
                break;
            }
        }

        if (wonOnExtraV6)
        {
            CloseExtraSockets();
            CloseBoundSockets(bestSock);
            if (m_Sock4 >= 0) ::close(m_Sock4);
            if (m_Sock6 >= 0 && m_Sock6 != bestSock) ::close(m_Sock6);
            m_Sock4 = -1;
            m_Sock6 = bestSock;
            m_LocalPort6 = wonExtraV6Port;
            LOGI("IPv6 direct punch won on explicit source-bound socket (local port %u)", m_LocalPort6);
        }
        else if (bestSock != m_Sock4 && bestSock != m_Sock6)
        {
            CloseExtraSockets(bestSock);
            CloseBoundSockets(bestSock);
            if (m_Sock4 >= 0) ::close(m_Sock4);
            if (m_Sock6 >= 0) ::close(m_Sock6);
            m_Sock6 = -1;
            m_Sock4 = bestSock;
            ConfigureUdpBuffers(bestSock);
            sockaddr_in la{};
            socklen_t laLen = sizeof(la);
            if (::getsockname(bestSock, reinterpret_cast<sockaddr*>(&la), &laLen) == 0)
                m_LocalPort4 = ntohs(la.sin_port);
            LOGI("IPv4 punch won on a bound socket (local port %u)", m_LocalPort4);
        }
        else
        {
            CloseExtraSockets();
            CloseBoundSockets();
        }

        for (int i = 0; i < 3; ++i)
        {
            if (i > 0) usleep(2000);
            RawSendTo(bestSock, bestPeer, bestPeerLen, punchNomPkt, sizeof(punchNomPkt));
        }

        m_ActiveSock.store(bestSock, std::memory_order_release);
        m_PeerAddr = bestPeer;
        m_PeerAddrLen = bestPeerLen;
        m_Route.store(RouteFromTier(bestTier), std::memory_order_release);
        m_Connected.store(true, std::memory_order_release);

        if (bestSock == m_Sock4 && m_Sock6 >= 0) { ::close(m_Sock6); m_Sock6 = -1; }
        else if (bestSock == m_Sock6 && m_Sock4 >= 0) { ::close(m_Sock4); m_Sock4 = -1; }

        setNonBlock(bestSock);

        // Keep DSCP at default Best-Effort (0x00 / WMM AC_BE). Marking UDP sockets with
        // EF (0xB8 / WMM AC_VO) disables A-MPDU aggregation on Android Wi-Fi drivers and
        // routers, causing periodic latency spikes and packet bursts to drop.
        int tos = 0;
        if (m_PeerAddr.ss_family == AF_INET6)
            setsockopt(bestSock, IPPROTO_IPV6, IPV6_TCLASS, &tos, sizeof(tos));
        else
            setsockopt(bestSock, IPPROTO_IP, IP_TOS, &tos, sizeof(tos));

        // Defer ::connect() until first verified application packet arrives in ReceiveEncrypted
        // so secondary IPv6 privacy addresses or NAT port shifts never drop Auth packets.
        m_UdpConnected.store(false, std::memory_order_release);
        m_LastAuthRxMs.store(NowMillis(), std::memory_order_relaxed);

        if (m_KcpEnabled.load(std::memory_order_acquire))
        {
            StartKcp();
        }

        outTransportRoute = m_Route.load(std::memory_order_relaxed);
        outActiveEndpoint = SockAddrToString(m_PeerAddr);
        LOGI("P2P connected route=%d endpoint=%s (nominated=%d, elapsed=%llums)",
             outTransportRoute, outActiveEndpoint.c_str(), peerNominated ? 1 : 0,
             static_cast<unsigned long long>(NowMillis() - tStart));
        return true;
    }

    bool MobileTransport::EnableRelay(const uint8_t sessionToken[16], const char* label)
    {
        std::unique_lock<std::mutex> upgradeLock(m_UpgradeMutex);
        if (!sessionToken || IsLanPath() || m_Closed.load(std::memory_order_acquire)) return false;
        if (m_LocalRole == proto::PeerRole::Client && (!m_RelayPreferred || m_AutomaticRelayRequested) &&
            (GetPeerCaps() & proto::kPeerCapAdaptiveRoute) != 0 && !m_RelayMode.load(std::memory_order_acquire))
            m_RelayRetry.OnFallback(NowMillis());
        m_RelayRebinding.store(true, std::memory_order_release);
        if (m_ActiveUpgradeProbe) m_ActiveUpgradeProbe->m_ProbeCancelled.store(true, std::memory_order_release);
        StopKcp();
        std::memcpy(m_SessionToken, sessionToken, 16);

        int s4 = m_Sock4;
        int s6 = m_Sock6;
        m_Sock4 = -1;
        m_Sock6 = -1;
        m_ActiveSock.store(-1, std::memory_order_release);
        m_UdpConnected.store(false, std::memory_order_release);
        m_PunchAttemptCount = 0;
        CloseExtraSockets();
        CloseBoundSockets();
        if (m_PortMap.mapped)
        {
            portmap::PortMapResult pm = m_PortMap;
            m_PortMap.mapped = false;
            portmap::UnmapUdp(pm);
        }
        if (s4 >= 0) ::close(s4);
        if (s6 >= 0 && s6 != s4) ::close(s6);

        {
            std::lock_guard<std::mutex> sl(m_SendMutex);
            if (m_SendSequence.load(std::memory_order_relaxed) == 0)
            {
                m_SendSequence.store(1, std::memory_order_relaxed);
            }
        }
        {
            std::lock_guard<std::mutex> ql(m_RelayRecvMutex);
            m_RelayRecvQueue.clear();
        }
        {
            std::lock_guard<std::mutex> ql(m_RelaySendMutex);
            m_RelayHighSendQueue.clear();
            m_RelayKeepalivePacket.clear();
            m_RelayAudioSendQueue.clear();
            m_RelayDropSendQueue.clear();
        }

        m_AutomaticRelayRequested = false;
        SwitchMediaPath(static_cast<int32_t>(TransportRoute::CloudRelay), true);
        m_Connected.store(true, std::memory_order_release);
        m_RelayRebinding.store(false, std::memory_order_release);
        LOGI("Cloud Relay enabled: %s", label ? label : "HTTPS");
        upgradeLock.unlock();
        m_UpgradeCv.notify_all();
        MaybeStartUpgradeLoop();
        return true;
    }

    void MobileTransport::PushRelayBatch(const uint8_t* batch, size_t len)
    {
        if (!batch || len < 2 || m_Closed.load(std::memory_order_acquire) ||
            (!m_RelayMode.load(std::memory_order_acquire) &&
             m_DirectPromotedAt.load(std::memory_order_acquire) == 0)) return;
        size_t pos = 0;
        {
            std::lock_guard<std::mutex> lock(m_RelayRecvMutex);
            while (pos + 2 <= len)
            {
                uint16_t pktLen = static_cast<uint16_t>(batch[pos]) |
                                  (static_cast<uint16_t>(batch[pos + 1]) << 8);
                pos += 2;
                if (pktLen == 0 || pos + pktLen > len) break;
                if (m_RelayRecvQueue.size() > 2048)
                {
                    m_RelayRecvQueue.pop_front();
                }
                m_RelayRecvQueue.emplace_back(batch + pos, batch + pos + pktLen);
                pos += pktLen;
            }
        }
        m_RelayRecvCv.notify_one();
    }

    int32_t MobileTransport::PollRelayOutgoing(uint8_t* outBuf, int32_t bufCap, int32_t* outIsDroppable)
    {
        std::lock_guard<std::mutex> lock(m_RelaySendMutex);
        auto* q = !m_RelayHighSendQueue.empty()
                      ? &m_RelayHighSendQueue
                      : (!m_RelayAudioSendQueue.empty()
                             ? &m_RelayAudioSendQueue
                             : (!m_RelayDropSendQueue.empty() ? &m_RelayDropSendQueue : nullptr));
        if (!q)
        {
            const auto len = static_cast<int32_t>(m_RelayKeepalivePacket.size());
            if (len == 0 || len > bufCap) return -len;
            std::memcpy(outBuf, m_RelayKeepalivePacket.data(), m_RelayKeepalivePacket.size());
            m_RelayKeepalivePacket.clear();
            if (outIsDroppable) *outIsDroppable = 0;
            return len;
        }
        const auto& front = q->front();
        int32_t len = static_cast<int32_t>(front.data.size());
        if (len > bufCap)
        {
            return -len;
        }
        std::memcpy(outBuf, front.data.data(), front.data.size());
        if (outIsDroppable) *outIsDroppable = front.isDroppable ? 1 : 0;
        q->pop_front();
        return len;
    }

    bool MobileTransport::SetSessionKey(const uint8_t aesKey[32])
    {
        if (!aesKey) return false;
        std::lock_guard<std::mutex> lockSend(m_SendMutex);
        std::lock_guard<std::mutex> lockRecv(m_RecvCryptoMutex);

        uint8_t c2hKey[32]{};
        uint8_t h2cKey[32]{};
        if (!DeriveDirectionalSubkey(aesKey, "OSM1-C2H-AES256-GCM", c2hKey) ||
            !DeriveDirectionalSubkey(aesKey, "OSM1-H2C-AES256-GCM", h2cKey))
        {
            return false;
        }

        const bool host = m_LocalRole == proto::PeerRole::Host;
        bool ok = m_EncCtx.SetKey(host ? h2cKey : c2hKey) && m_DecCtx.SetKey(host ? c2hKey : h2cKey);
        if (ok)
        {
            std::memcpy(m_MasterKey, aesKey, 32);
            m_HasMasterKey = true;
        }
        std::memset(c2hKey, 0, sizeof(c2hKey));
        std::memset(h2cKey, 0, sizeof(h2cKey));
        return ok;
    }

    bool MobileTransport::RawSendTo(int sock, const sockaddr_storage& target, socklen_t addrLen,
                                    const void* data, size_t len)
    {
        if (sock < 0 || m_Closed.load(std::memory_order_acquire) || addrLen <= 0) return false;
        ssize_t sent = ::sendto(sock, data, len, 0,
                                reinterpret_cast<const sockaddr*>(&target), addrLen);
        if (sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
        {
            usleep(200);
            sent = ::sendto(sock, data, len, 0,
                            reinterpret_cast<const sockaddr*>(&target), addrLen);
        }
        return sent == static_cast<ssize_t>(len);
    }

    bool MobileTransport::EncryptFrame(const uint8_t* plain, size_t plainLen, uint8_t* outWire, size_t& outWireLen)
    {
        if (!m_EncCtx.IsInitialized()) return false;
        outWireLen = sizeof(proto::EncryptedFrameHeader) + plainLen;
        auto* hdr = reinterpret_cast<proto::EncryptedFrameHeader*>(outWire);
        std::memcpy(hdr->magic, proto::kMagic, 4);
        hdr->version = proto::kVersion;
        hdr->msgType = static_cast<uint8_t>(proto::WireMsgType::EncryptedData);

        const uint64_t seq64 = m_SendSequence.fetch_add(1, std::memory_order_relaxed);
        hdr->flags = static_cast<uint16_t>((seq64 >> 32) & 0xFFFFU);
        hdr->sequence = static_cast<uint32_t>(seq64 & 0xFFFFFFFFULL);

        std::memcpy(hdr->nonce, m_NoncePrefix, 4);
        hdr->nonce[4] = static_cast<uint8_t>(m_LocalRole);
        for (int i = 0; i < 7; ++i)
        {
            hdr->nonce[5 + i] = static_cast<uint8_t>((seq64 >> (i * 8)) & 0xFFU);
        }

        return m_EncCtx.Encrypt(
            hdr->nonce,
            outWire,
            12,
            plain,
            plainLen,
            outWire + sizeof(proto::EncryptedFrameHeader),
            hdr->tag);
    }

    bool MobileTransport::FramePlaintext(const uint8_t* plain, size_t plainLen, uint8_t* outWire, size_t& outWireLen)
    {
        outWireLen = sizeof(proto::EncryptedFrameHeader) + plainLen;
        auto* hdr = reinterpret_cast<proto::EncryptedFrameHeader*>(outWire);
        std::memset(hdr, 0, sizeof(*hdr));
        std::memcpy(hdr->magic, proto::kMagic, 4);
        hdr->version = proto::kVersion;
        hdr->msgType = static_cast<uint8_t>(proto::WireMsgType::PlainData);

        const uint64_t seq64 = m_SendSequence.fetch_add(1, std::memory_order_relaxed);
        hdr->flags = static_cast<uint16_t>((seq64 >> 32) & 0xFFFFU);
        hdr->sequence = static_cast<uint32_t>(seq64 & 0xFFFFFFFFULL);
        hdr->nonce[4] = static_cast<uint8_t>(m_LocalRole);
        for (int i = 0; i < 7; ++i)
        {
            hdr->nonce[5 + i] = static_cast<uint8_t>((seq64 >> (i * 8)) & 0xFFU);
        }
        if (plainLen > 0)
        {
            std::memcpy(outWire + sizeof(proto::EncryptedFrameHeader), plain, plainLen);
        }
        return true;
    }

    void MobileTransport::ResetPathQualityLocked()
    {
        m_WinStartMs = m_WinRecv = m_WinLost = m_PrevWinRecv = m_PrevWinLost = 0;
        m_RecentLossX100.store(0, std::memory_order_relaxed);
        m_RecentReceivedSamples.store(0, std::memory_order_relaxed);
        m_RecentLossSampleMs.store(0, std::memory_order_relaxed);
        m_LastPacketLossMs.store(0, std::memory_order_relaxed);
        m_RttMs.store(0, std::memory_order_relaxed);
        m_VideoReassemblyStalled.store(false, std::memory_order_relaxed);
        m_DirectPathChangedAt.store(NowMillis(), std::memory_order_release);
        m_P2pQuality.Reset();
        m_MediaPathChangedAtUs = NowMicros();
    }

    void MobileTransport::SwitchMediaPath(int32_t route, bool resetPacketTotals, relaypath::FirstDirectPacket* first)
    {
        std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
        m_FirstDirect.Publish(first);
        m_FirstRecvSeq = m_MaxRecvSeq = m_RecvWindowMask = 0;
        ResetPathQualityLocked();
        if (resetPacketTotals)
        {
            m_RecvPacketCount.store(0, std::memory_order_relaxed);
            m_LostPacketCount.store(0, std::memory_order_relaxed);
        }
        m_RelayMode.store(route == static_cast<int32_t>(TransportRoute::CloudRelay), std::memory_order_release);
        m_Route.store(route, std::memory_order_release);
    }

    relaypath::P2pFailure MobileTransport::MainlandP2pFailure() const
    {
        const auto route = static_cast<TransportRoute>(GetRoute());
        if ((route != TransportRoute::P2pIPv4 && route != TransportRoute::PublicIPv6) ||
            !m_AutomaticRelayFallback.load(std::memory_order_acquire) || !IsEncryptionEnabled() ||
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) == 0) return relaypath::P2pFailure::None;
        return m_P2pQuality.Failure(NowMillis());
    }

    void MobileTransport::RecordVideoPing(uint64_t sentUs, uint32_t completedFrames)
    {
        if (!m_P2pQuality.Enabled()) return;
        std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
        const auto route = static_cast<TransportRoute>(GetRoute());
        if (sentUs < m_MediaPathChangedAtUs || (route != TransportRoute::P2pIPv4 && route != TransportRoute::PublicIPv6) ||
            !m_AutomaticRelayFallback.load(std::memory_order_acquire) || !IsEncryptionEnabled() ||
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) == 0)
        {
            m_P2pQuality.Reset();
            return;
        }
        m_P2pQuality.Ping(sentUs, NowMillis(), m_RecvPacketCount.load(std::memory_order_relaxed),
            m_LostPacketCount.load(std::memory_order_relaxed), completedFrames, m_FirstRecvSeq, m_MaxRecvSeq, m_RecvWindowMask);
    }

    bool MobileTransport::RecordPongRtt(uint64_t sentAtUs, uint64_t receivedAtUs, uint8_t flags, uint16_t progress)
    {
        std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
        if (sentAtUs < m_MediaPathChangedAtUs || receivedAtUs < sentAtUs) return false;
        const auto rtt = static_cast<uint32_t>(std::clamp<uint64_t>((receivedAtUs - sentAtUs) / 1000, 1, 65535));
        RecordRttMs(rtt);
        m_P2pQuality.Pong(sentAtUs, rtt, flags, progress);
        return true;
    }

    bool MobileTransport::RecordReceivedSequence(uint64_t seq, bool viaRelay)
    {
        std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
        if (!m_ReplayWindow.Accept(seq)) return false;
        if (m_MaxRecvSeq == 0 && viaRelay != m_RelayMode.load(std::memory_order_relaxed)) return true;

        uint64_t newlyLost = 0;
        if (m_MaxRecvSeq == 0)
        {
            m_FirstRecvSeq = seq;
            m_MaxRecvSeq = seq;
            m_RecvWindowMask = 1ULL;
        }
        else if (seq > m_MaxRecvSeq)
        {
            uint64_t adv = seq - m_MaxRecvSeq;
            if (adv >= 64)
            {
                for (uint64_t b = 0; b < 64; ++b)
                {
                    if ((m_RecvWindowMask & (1ULL << b)) == 0 &&
                        m_MaxRecvSeq >= b && (m_MaxRecvSeq - b) >= m_FirstRecvSeq)
                    {
                        newlyLost++;
                    }
                }
                newlyLost += (adv - 64);
                m_RecvWindowMask = 1ULL;
            }
            else
            {
                for (uint64_t b = 64 - adv; b < 64; ++b)
                {
                    if ((m_RecvWindowMask & (1ULL << b)) == 0 &&
                        m_MaxRecvSeq >= b && (m_MaxRecvSeq - b) >= m_FirstRecvSeq)
                    {
                        newlyLost++;
                    }
                }
                m_RecvWindowMask = (m_RecvWindowMask << adv) | 1ULL;
            }
            if (newlyLost > 0) m_LostPacketCount.fetch_add(newlyLost, std::memory_order_relaxed);
            m_MaxRecvSeq = seq;
        }
        else
        {
            uint64_t diff = m_MaxRecvSeq - seq;
            if (diff < 64)
            {
                m_RecvWindowMask |= 1ULL << diff;
            }
        }
        m_RecvPacketCount.fetch_add(1, std::memory_order_relaxed);

        // Live 1-2 second sliding window loss rate (0.01% units) for HUD & host congestion feedback.
        const uint64_t nowMs = NowMillis();
        if (m_WinStartMs == 0)
        {
            m_WinStartMs = nowMs;
        }
        else if (nowMs - m_WinStartMs >= 1000ULL)
        {
            if (nowMs - m_WinStartMs >= 2000ULL)
            {
                m_PrevWinRecv = 0;
                m_PrevWinLost = 0;
            }
            else
            {
                m_PrevWinRecv = m_WinRecv;
                m_PrevWinLost = m_WinLost;
            }
            m_WinRecv = 0;
            m_WinLost = 0;
            m_WinStartMs = nowMs;
        }
        m_WinRecv += 1;
        m_WinLost += newlyLost;
        const uint64_t winTotal = m_WinRecv + m_PrevWinRecv + m_WinLost + m_PrevWinLost;
        const uint32_t pctX100 = (winTotal > 0)
                                     ? static_cast<uint32_t>(std::min<uint64_t>(
                                           10000ULL, ((m_WinLost + m_PrevWinLost) * 10000ULL) / winTotal))
                                     : 0U;
        m_RecentReceivedSamples.store(m_WinRecv + m_PrevWinRecv, std::memory_order_relaxed);
        m_RecentLossX100.store(pctX100, std::memory_order_relaxed);
        m_RecentLossSampleMs.store(nowMs, std::memory_order_release);
        if (newlyLost) m_LastPacketLossMs.store(nowMs, std::memory_order_release);
        return true;
    }

    bool MobileTransport::DecryptFrame(
        const uint8_t* wire, size_t wireLen, std::vector<uint8_t>& outPlain, bool viaRelay)
    {
        if (wireLen < sizeof(proto::EncryptedFrameHeader)) return false;
        const auto* hdr = reinterpret_cast<const proto::EncryptedFrameHeader*>(wire);
        if (std::memcmp(hdr->magic, proto::kMagic, 4) != 0 ||
            hdr->version != proto::kVersion ||
            hdr->msgType != static_cast<uint8_t>(proto::WireMsgType::EncryptedData))
        {
            return false;
        }
        if (hdr->nonce[4] != static_cast<uint8_t>(RemoteRole())) return false;

        const uint64_t seq = ReadWireSequence(wire);
        if (seq == 0) return false;
        for (int i = 0; i < 6; ++i)
        {
            if (hdr->nonce[5 + i] != static_cast<uint8_t>((seq >> (i * 8)) & 0xFFU)) return false;
        }

        size_t cipherLen = wireLen - sizeof(proto::EncryptedFrameHeader);
        outPlain.resize(cipherLen);
        {
            std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
            if (!m_DecCtx.Decrypt(
                    hdr->nonce,
                    wire,
                    12,
                    wire + sizeof(proto::EncryptedFrameHeader),
                    cipherLen,
                    hdr->tag,
                    outPlain.data()))
            {
                return false;
            }
        }
        if (!m_QualityProbe && !outPlain.empty() &&
            outPlain[0] == static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe)) return false;
        return RecordReceivedSequence(seq, viaRelay);
    }

    bool MobileTransport::UnframePlaintext(
        const uint8_t* wire, size_t wireLen, std::vector<uint8_t>& outPlain, bool viaRelay)
    {
        if (wireLen < sizeof(proto::EncryptedFrameHeader)) return false;
        const auto* hdr = reinterpret_cast<const proto::EncryptedFrameHeader*>(wire);
        if (std::memcmp(hdr->magic, proto::kMagic, 4) != 0 ||
            hdr->version != proto::kVersion ||
            hdr->msgType != static_cast<uint8_t>(proto::WireMsgType::PlainData))
        {
            return false;
        }
        if (hdr->nonce[4] != static_cast<uint8_t>(RemoteRole())) return false;

        const uint64_t seq = ReadWireSequence(wire);
        if (seq == 0) return false;
        for (int i = 0; i < 6; ++i)
        {
            if (hdr->nonce[5 + i] != static_cast<uint8_t>((seq >> (i * 8)) & 0xFFU)) return false;
        }
        const bool qualityProbe = wireLen > sizeof(proto::EncryptedFrameHeader) &&
            wire[sizeof(proto::EncryptedFrameHeader)] == static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
        if ((qualityProbe && !m_QualityProbe) || !RecordReceivedSequence(seq, viaRelay)) return false;

        size_t bodyLen = wireLen - sizeof(proto::EncryptedFrameHeader);
        outPlain.resize(bodyLen);
        if (bodyLen > 0)
        {
            std::memcpy(outPlain.data(), wire + sizeof(proto::EncryptedFrameHeader), bodyLen);
        }
        return true;
    }

    void MobileTransport::SetKcpEnabled(bool enabled)
    {
        m_KcpEnabled.store(enabled, std::memory_order_release);
        if (enabled)
        {
            if (m_Connected.load(std::memory_order_acquire) &&
                !m_RelayMode.load(std::memory_order_acquire) &&
                !m_Closed.load(std::memory_order_acquire))
            {
                StartKcp();
            }
        }
        else
        {
            StopKcp();
        }
    }

    int32_t MobileTransport::GetAuxKcpWaitSnd()
    {
        if (!m_KcpActive.load(std::memory_order_acquire) || m_Closed.load(std::memory_order_acquire))
        {
            return 0;
        }
        std::lock_guard<std::mutex> kl(m_KcpMutex);
        return m_KcpAux ? static_cast<int32_t>(m_KcpAux->WaitSnd()) : 0;
    }

    void MobileTransport::StartKcp()
    {
        if (m_Closed.load(std::memory_order_acquire) ||
            !m_Connected.load(std::memory_order_acquire) ||
            m_RelayMode.load(std::memory_order_acquire))
        {
            return;
        }

        bool needLaunch = false;
        {
            std::lock_guard<std::mutex> kl(m_KcpMutex);
            if (!m_KcpCtrl)
            {
                m_KcpCtrl = std::make_unique<kcp::KcpSession>(proto::kKcpConvControl);
                m_KcpCtrl->SetMtu(proto::kKcpMtu);
                m_KcpCtrl->SetNoDelay(1, 10, 2, 1);
                m_KcpCtrl->SetMinRto(20);
                m_KcpCtrl->SetWndSize(128, 128);
            }
            if (!m_KcpAux)
            {
                m_KcpAux = std::make_unique<kcp::KcpSession>(proto::kKcpConvAux);
                m_KcpAux->SetMtu(proto::kKcpMtu);
                m_KcpAux->SetNoDelay(1, 10, 2, 0);
                m_KcpAux->SetMinRto(30);
                m_KcpAux->SetWndSize(128, 256);
            }
            m_KcpStop = false;
            m_KcpActive.store(true, std::memory_order_release);
            if (!m_KcpPumpThread.joinable())
            {
                needLaunch = true;
            }
        }
        if (needLaunch)
        {
            m_KcpPumpThread = std::thread(&MobileTransport::KcpPumpLoop, this);
        }
        m_KcpPumpCv.notify_one();
    }

    void MobileTransport::StopKcp()
    {
        m_KcpActive.store(false, std::memory_order_release);
        std::thread pumpToJoin;
        {
            std::lock_guard<std::mutex> kl(m_KcpMutex);
            m_KcpStop = true;
            if (m_KcpPumpThread.joinable())
            {
                pumpToJoin = std::move(m_KcpPumpThread);
            }
        }
        m_KcpPumpCv.notify_all();
        if (pumpToJoin.joinable())
        {
            if (pumpToJoin.get_id() == std::this_thread::get_id())
            {
                pumpToJoin.detach();
            }
            else
            {
                pumpToJoin.join();
            }
        }
        {
            std::lock_guard<std::mutex> kl(m_KcpMutex);
            m_KcpCtrl.reset();
            m_KcpAux.reset();
            m_AuxChunkRoute = {};
            m_KcpDeliveredQueue.clear();
        }
    }

    void MobileTransport::SendKcpSegments(const std::vector<std::vector<uint8_t>>& segments)
    {
        if (segments.empty() || m_Closed.load(std::memory_order_acquire) || m_RelayMode.load(std::memory_order_acquire))
        {
            return;
        }
        alignas(8) uint8_t pktBuf[sizeof(proto::AppPacketHeader) + 2048];
        for (const auto& seg : segments)
        {
            if (seg.empty()) continue;
            if (seg.size() <= 2048)
            {
                std::memset(pktBuf, 0, sizeof(proto::AppPacketHeader));
                std::memcpy(pktBuf + sizeof(proto::AppPacketHeader), seg.data(), seg.size());
                SendRawEncrypted(proto::AppPacketType::KcpSegment, pktBuf,
                                 sizeof(proto::AppPacketHeader) + seg.size());
            }
            else
            {
                std::vector<uint8_t> dynBuf(sizeof(proto::AppPacketHeader) + seg.size(), 0);
                std::memcpy(dynBuf.data() + sizeof(proto::AppPacketHeader), seg.data(), seg.size());
                SendRawEncrypted(proto::AppPacketType::KcpSegment, dynBuf.data(), dynBuf.size());
            }
        }
    }

    void MobileTransport::KcpPumpLoop()
    {
        while (!m_Closed.load(std::memory_order_acquire))
        {
            std::vector<std::vector<uint8_t>> ctrlSegs;
            std::vector<std::vector<uint8_t>> auxSegs;
            {
                std::unique_lock<std::mutex> kl(m_KcpMutex);
                if (m_KcpStop || !m_KcpActive.load(std::memory_order_acquire))
                {
                    break;
                }
                const uint32_t nowMs = static_cast<uint32_t>(NowMillis());
                if (m_KcpCtrl)
                {
                    m_KcpCtrl->Update(nowMs, ctrlSegs, 0U);
                }
                if (m_KcpAux)
                {
                    m_KcpAux->Update(nowMs, auxSegs, 24U);
                }
                if (ctrlSegs.empty() && auxSegs.empty())
                {
                    uint32_t nextMs = nowMs + 15U;
                    if (m_KcpCtrl)
                    {
                        const uint32_t cNext = m_KcpCtrl->Check(nowMs);
                        if (static_cast<int32_t>(cNext - nextMs) < 0) nextMs = cNext;
                    }
                    if (m_KcpAux)
                    {
                        const uint32_t aNext = m_KcpAux->Check(nowMs);
                        if (static_cast<int32_t>(aNext - nextMs) < 0) nextMs = aNext;
                    }
                    const int32_t diff = static_cast<int32_t>(nextMs - nowMs);
                    const uint32_t sleepMs = static_cast<uint32_t>(std::clamp<int32_t>(diff, 2, 20));
                    m_KcpPumpCv.wait_for(kl, std::chrono::milliseconds(sleepMs));
                }
            }
            if (!ctrlSegs.empty())
            {
                SendKcpSegments(ctrlSegs);
            }
            if (!auxSegs.empty())
            {
                SendKcpSegments(auxSegs);
            }
        }
    }

    bool MobileTransport::HandleIncomingKcpSegment(
        const uint8_t* segData,
        size_t segLen,
        std::vector<uint8_t>& outPlain)
    {
        if (!segData || segLen < kcp::kOverhead || m_RelayMode.load(std::memory_order_acquire))
        {
            return false;
        }
        const uint32_t conv = kcp::ReadConvLE(segData, segLen);
        if (conv != proto::kKcpConvControl && conv != proto::kKcpConvAux)
        {
            return false;
        }
        if (!m_KcpActive.load(std::memory_order_acquire))
        {
            SetKcpEnabled(true);
        }

        std::vector<std::vector<uint8_t>> ackSegs;
        bool delivered = false;
        {
            std::lock_guard<std::mutex> kl(m_KcpMutex);
            kcp::KcpSession* sess = (conv == proto::kKcpConvControl) ? m_KcpCtrl.get() : m_KcpAux.get();
            if (!sess) return false;
            const uint32_t nowMs = static_cast<uint32_t>(NowMillis());
            if (sess->Input(segData, segLen, nowMs) == 0)
            {
                std::vector<uint8_t> msg;
                while (sess->Recv(msg))
                {
                    if (!msg.empty())
                    {
                        m_KcpDeliveredQueue.push_back(std::move(msg));
                        msg.clear();
                    }
                }
                sess->Flush(nowMs, ackSegs, (conv == proto::kKcpConvAux) ? 24U : 0U);
            }
            if (!m_KcpDeliveredQueue.empty())
            {
                outPlain = std::move(m_KcpDeliveredQueue.front());
                m_KcpDeliveredQueue.pop_front();
                delivered = true;
            }
        }
        if (!ackSegs.empty())
        {
            SendKcpSegments(ackSegs);
        }
        m_KcpPumpCv.notify_one();
        return delivered;
    }

    bool MobileTransport::SendEncrypted(proto::AppPacketType type, const void* appPayload, size_t len)
    {
        if (!m_Connected.load(std::memory_order_acquire) || m_Closed.load(std::memory_order_acquire))
            return false;
        if (!appPayload || len < sizeof(proto::AppPacketHeader)) return false;

        if (!m_RelayMode.load(std::memory_order_acquire) && m_KcpActive.load(std::memory_order_acquire))
        {
            const uint32_t conv = proto::SelectKcpChannel(type, appPayload, len);
            if (conv != 0)
            {
                std::vector<uint8_t> appMsg(len);
                std::memcpy(appMsg.data(), appPayload, len);
                appMsg[0] = static_cast<uint8_t>(type);

                std::vector<std::vector<uint8_t>> outSegs;
                bool sent = false;
                {
                    std::lock_guard<std::mutex> kl(m_KcpMutex);
                    kcp::KcpSession* sess = (conv == proto::kKcpConvControl) ? m_KcpCtrl.get() : m_KcpAux.get();
                    if (sess)
                    {
                        const uint32_t nowMs = static_cast<uint32_t>(NowMillis());
                        if (conv == proto::kKcpConvControl &&
                            proto::IsDroppableStalePress(type, appMsg.data(), appMsg.size()) &&
                            sess->IsCongestedStale(nowMs, 48U, 1200U))
                        {
                            return true;
                        }
                        const bool directChunk = conv == proto::kKcpConvAux &&
                            m_EncryptionEnabled.load(std::memory_order_acquire) &&
                            m_AuxChunkRoute.ShouldSendDirect(appMsg.data(), appMsg.size());
                        if (!directChunk && sess->Send(appMsg.data(), appMsg.size(), nowMs))
                        {
                            sess->Flush(nowMs, outSegs, (conv == proto::kKcpConvAux) ? 24U : 0U);
                            sent = true;
                        }
                    }
                }
                if (sent)
                {
                    if (!outSegs.empty())
                    {
                        SendKcpSegments(outSegs);
                    }
                    m_KcpPumpCv.notify_one();
                    return true;
                }
            }
        }

        return SendRawEncrypted(type, appPayload, len);
    }

    bool MobileTransport::SendRawEncrypted(proto::AppPacketType type, const void* appPayload, size_t len, bool forceRelay)
    {
        if (!m_Connected.load(std::memory_order_acquire) || m_Closed.load(std::memory_order_acquire))
            return false;
        if (!appPayload || len < sizeof(proto::AppPacketHeader)) return false;

        constexpr size_t kFastStackPlainCap = 2048;
        alignas(16) uint8_t stackPlain[kFastStackPlainCap];
        alignas(16) uint8_t stackWire[sizeof(proto::EncryptedFrameHeader) + kFastStackPlainCap];
        std::vector<uint8_t> dynPlain;
        std::vector<uint8_t> dynWire;

        uint8_t* plainPtr = nullptr;
        uint8_t* wirePtr = nullptr;
        if (len <= kFastStackPlainCap)
        {
            plainPtr = stackPlain;
            wirePtr = stackWire;
        }
        else
        {
            dynPlain.resize(len);
            dynWire.resize(sizeof(proto::EncryptedFrameHeader) + len);
            plainPtr = dynPlain.data();
            wirePtr = dynWire.data();
        }

        std::memcpy(plainPtr, appPayload, len);
        plainPtr[0] = static_cast<uint8_t>(type);

        size_t wireLen = 0;
        bool ok = false;
        {
            std::lock_guard<std::mutex> lock(m_SendMutex);
            if (m_EncryptionEnabled.load(std::memory_order_acquire))
                ok = EncryptFrame(plainPtr, len, wirePtr, wireLen);
            else if (type != proto::AppPacketType::InputLockPin)
                ok = FramePlaintext(plainPtr, len, wirePtr, wireLen);
        }
        if (type == proto::AppPacketType::InputLockPin) mbedtls_platform_zeroize(plainPtr, len);
        if (!ok) return false;

        if (forceRelay || m_RelayMode.load(std::memory_order_acquire))
        {
            const bool isAudio = (type == proto::AppPacketType::AudioFrame ||
                                  type == proto::AppPacketType::ClientMicAudioFrame);
            const bool droppable = (type == proto::AppPacketType::VideoChunk ||
                                    type == proto::AppPacketType::InputMouseMove);
            std::vector<uint8_t> wireVec(wirePtr, wirePtr + wireLen);
            std::lock_guard<std::mutex> ql(m_RelaySendMutex);
            if (forceRelay && type == proto::AppPacketType::P2pUpgradeControl &&
                len == sizeof(proto::P2pUpgradeHeader) &&
                static_cast<const proto::P2pUpgradeHeader*>(appPayload)->op ==
                    static_cast<uint8_t>(proto::P2pUpgradeOp::RelayKeepalive))
            {
                m_RelayKeepalivePacket = std::move(wireVec);
            }
            else if (isAudio)
            {
                while (m_RelayAudioSendQueue.size() >= 8)
                {
                    m_RelayAudioSendQueue.pop_front();
                }
                m_RelayAudioSendQueue.push_back({std::move(wireVec), true});
            }
            else if (droppable)
            {
                if (m_RelayDropSendQueue.size() > 128)
                {
                    m_RelayDropSendQueue.pop_front();
                }
                m_RelayDropSendQueue.push_back({std::move(wireVec), true});
            }
            else
            {
                m_RelayHighSendQueue.push_back({std::move(wireVec), false});
            }
            return true;
        }

        const int activeSock = m_ActiveSock.load(std::memory_order_acquire);
        if (activeSock < 0 || m_Closed.load(std::memory_order_acquire)) return false;

        if (type == proto::AppPacketType::VideoChunk &&
            len > sizeof(proto::VideoChunkHeader) + proto::kMaxLanVideoChunkPayload) return false;

        if (m_UdpConnected.load(std::memory_order_acquire))
        {
            ssize_t sent = ::send(activeSock, wirePtr, wireLen, 0);
            if (sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
            {
                sched_yield();
                sent = ::send(activeSock, wirePtr, wireLen, 0);
            }
            if (sent != static_cast<ssize_t>(wireLen)) return false;
        }
        else
        {
            sockaddr_storage peer{};
            socklen_t peerLen = 0;
            {
                std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
                peer = m_PeerAddr;
                peerLen = m_PeerAddrLen;
            }
            if (!RawSendTo(activeSock, peer, peerLen, wirePtr, wireLen)) return false;
        }
        m_LastDirectTxMs.store(NowMillis(), std::memory_order_relaxed);
        return true;
    }

    void MobileTransport::OpenPathForMigrationIfSilent(int sock, uint64_t nowMs)
    {
        if (m_LanOnly) return;
        constexpr uint64_t kMigrationSilenceMs = 1500;
        if (!m_EncryptionEnabled.load(std::memory_order_acquire) ||
            !m_UdpConnected.load(std::memory_order_acquire)) return;
        const uint64_t lastMs = m_LastAuthRxMs.load(std::memory_order_relaxed);
        if (lastMs == 0 || nowMs < lastMs || nowMs - lastMs < kMigrationSilenceMs) return;

        std::lock_guard<std::mutex> lock(m_UpgradeMutex);
        if (m_Closed.load() || m_ActiveSock.load() != sock || !m_UdpConnected.load()) return;
        sockaddr unspec{};
        unspec.sa_family = AF_UNSPEC;
        if (::connect(sock, &unspec, sizeof(unspec)) != 0)
        {
            // Darwin can return EAFNOSUPPORT after actually disconnecting UDP.
            // Continuing to use send() on that socket fails with EDESTADDRREQ.
            sockaddr_storage peer{};
            socklen_t len = sizeof(peer);
            if (::getpeername(sock, reinterpret_cast<sockaddr*>(&peer), &len) == 0 || errno != ENOTCONN) return;
        }
#if defined(__linux__)
        // AF_UNSPEC can also release a port assigned by bind(..., 0). Reuse it
        // before sendto() auto-binds to a port unknown to the peer.
        sockaddr_storage local{};
        socklen_t len = sizeof(local);
        if (::getsockname(sock, reinterpret_cast<sockaddr*>(&local), &len) == 0)
        {
            auto& address = reinterpret_cast<sockaddr_in&>(local);
            auto& address6 = reinterpret_cast<sockaddr_in6&>(local);
            if (local.ss_family == AF_INET && !address.sin_port) address.sin_port = htons(m_LocalPort4);
            else if (local.ss_family == AF_INET6 && !address6.sin6_port) address6.sin6_port = htons(m_LocalPort6);
            else len = 0;
            if (len && ::bind(sock, reinterpret_cast<const sockaddr*>(&local), len) != 0)
                LOGW("Unable to retain UDP port for migration: %d", errno);
        }
#endif
        m_UdpConnected.store(false, std::memory_order_release);
        LOGW("Peer silent for %llums; direct path open for migration",
             static_cast<unsigned long long>(nowMs - lastMs));
    }

    void MobileTransport::AdoptPeerAddress(int sock, const sockaddr_storage& from, socklen_t fromLen, bool allowChange)
    {
        if (m_LanOnly || fromLen == 0) return;
        bool changed = false;
        std::string oldEp;
        std::string newEp;
        {
            std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
            if (from.ss_family != m_PeerAddr.ss_family) return;
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
            if (m_ActiveLanRoute.network && (from.ss_family != AF_INET ||
                !m_ActiveLanRoute.Reaches(ntohl(reinterpret_cast<const sockaddr_in*>(&from)->sin_addr.s_addr)))) return;
#endif
            if (m_QualityProbe && IsSameAddr(from, m_PeerAddr)) return;
            oldEp = SockAddrToString(m_PeerAddr);
            newEp = SockAddrToString(from);
            changed = (oldEp != newEp);
            if (changed && !allowChange) return;
            if (changed)
            {
                m_PeerAddr = from;
                m_PeerAddrLen = fromLen;
                if (from.ss_family == AF_INET)
                {
                    const auto ip = ntohl(reinterpret_cast<const sockaddr_in*>(&from)->sin_addr.s_addr);
                    const auto scope = natpunch::ClassifyIPv4(ip);
                    auto expected = static_cast<int32_t>(TransportRoute::LanIPv4);
                    if (scope == natpunch::IPv4Class::Public)
                        m_Route.compare_exchange_strong(expected, static_cast<int32_t>(TransportRoute::P2pIPv4));
                    else if (scope == natpunch::IPv4Class::Lan)
                    {
                        expected = static_cast<int32_t>(TransportRoute::P2pIPv4);
                        m_Route.compare_exchange_strong(expected, static_cast<int32_t>(TransportRoute::LanIPv4));
                    }
                }
            }
        }
        // Keep probes unconnected until the first session packet. Disconnecting
        // a UDP socket during handoff can release its verified ephemeral port.
        if (m_QualityProbe) return;
        if (::connect(sock, reinterpret_cast<const sockaddr*>(&from), fromLen) == 0)
        {
            m_UdpConnected.store(true, std::memory_order_release);
        }
        if (changed)
        {
            {
                std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
                ResetPathQualityLocked();
            }
            LOGI("Peer path migrated %s -> %s", oldEp.c_str(), newEp.c_str());
        }
    }

    int MobileTransport::ReceiveEncrypted(std::vector<uint8_t>& outPlain, int timeoutMs, uint64_t* wireSequence, MobileTransport* handoff)
    {
        if (wireSequence) *wireSequence = 0;
        if (m_Closed.load(std::memory_order_acquire)) return -1;
        if (m_RelayRebinding.load(std::memory_order_acquire)) return 0;

        if (m_RelayMode.load(std::memory_order_acquire)) TickDirectPath();

        if (!m_RelayMode.load(std::memory_order_acquire) && m_KcpActive.load(std::memory_order_acquire))
        {
            std::lock_guard<std::mutex> kl(m_KcpMutex);
            if (!m_KcpDeliveredQueue.empty())
            {
                outPlain = std::move(m_KcpDeliveredQueue.front());
                m_KcpDeliveredQueue.pop_front();
                return 1;
            }
        }

        while (!m_Closed.load(std::memory_order_acquire))
        {
            std::vector<uint8_t> wire;
            {
                std::unique_lock<std::mutex> lock(m_RelayRecvMutex);
                if (m_RelayRecvQueue.empty())
                {
                    if (!m_RelayMode.load(std::memory_order_acquire)) break;
                    if (timeoutMs <= 0) return 0;
                    m_RelayRecvCv.wait_for(
                        lock,
                        std::chrono::milliseconds(timeoutMs),
                        [this]
                        {
                            return !m_RelayRecvQueue.empty() ||
                                   m_Closed.load(std::memory_order_acquire) ||
                                   !m_RelayMode.load(std::memory_order_acquire);
                        });
                }
                if (m_Closed.load(std::memory_order_acquire)) return -1;
                if (m_RelayRecvQueue.empty())
                {
                    if (!m_RelayMode.load(std::memory_order_acquire)) break;
                    return 0;
                }
                wire = std::move(m_RelayRecvQueue.front());
                m_RelayRecvQueue.pop_front();
            }
            if (!m_RelayMode.load(std::memory_order_acquire) &&
                wire.size() != sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pUpgradeHeader)) continue;
            bool ok = m_EncryptionEnabled.load(std::memory_order_acquire)
                          ? DecryptFrame(wire.data(), wire.size(), outPlain, true)
                          : UnframePlaintext(wire.data(), wire.size(), outPlain, true);
            if (!ok) continue;
            if (outPlain.size() >= sizeof(proto::P2pUpgradeHeader) &&
                static_cast<proto::AppPacketType>(outPlain[0]) == proto::AppPacketType::P2pUpgradeControl)
            {
                HandleUpgradeControl(outPlain.data(), outPlain.size());
                continue;
            }
            if (m_RelayMode.load(std::memory_order_acquire))
            {
                if (wireSequence) *wireSequence = ReadWireSequence(wire.data());
                return 1;
            }
        }
        if (m_Closed.load(std::memory_order_acquire)) return -1;

        TickDirectPath();
        if (m_RelayMode.load(std::memory_order_acquire)) return 0;

        if (m_FirstDirect.Take(m_RecvCryptoMutex, outPlain, wireSequence))
        {
            if (outPlain[0] == static_cast<uint8_t>(proto::AppPacketType::KcpSegment))
            {
                auto raw = std::move(outPlain);
                if (!HandleIncomingKcpSegment(raw.data() + sizeof(proto::AppPacketHeader),
                        raw.size() - sizeof(proto::AppPacketHeader), outPlain)) return 0;
            }
            return 1;
        }

        const int activeSock = m_ActiveSock.load(std::memory_order_acquire);
        if (activeSock < 0)
            return m_RelayRebinding.load(std::memory_order_acquire) || m_RelayMode.load(std::memory_order_acquire) ? 0 : -1;
        OpenPathForMigrationIfSilent(activeSock, NowMillis());
        const bool udpConn = m_UdpConnected.load(std::memory_order_acquire);
        const bool nonBlocking = (timeoutMs <= 0);
        uint64_t deadline = 0;
        while (!m_Closed.load(std::memory_order_acquire))
        {
            uint8_t wireBuf[32768];
            sockaddr_storage from{};
            socklen_t fromLen = sizeof(from);
            ssize_t n = udpConn
                            ? ::recv(activeSock, wireBuf, sizeof(wireBuf), 0)
                            : ::recvfrom(activeSock, wireBuf, sizeof(wireBuf), 0,
                                         reinterpret_cast<sockaddr*>(&from), &fromLen);
            if (n < 0)
            {
                if (errno != EAGAIN && errno != EWOULDBLOCK)
                {
                    return m_Closed.load(std::memory_order_acquire) ? -1 : 0;
                }
                if (nonBlocking) return 0;
                const uint64_t now = NowMillis();
                if (deadline == 0) deadline = now + static_cast<uint64_t>(timeoutMs);
                if (now >= deadline) return 0;
                int rem = static_cast<int>(deadline - now);
                pollfd pfd{activeSock, POLLIN, 0};
                int sel = ::poll(&pfd, 1, std::max(1, rem));
                if (sel == 0) return 0;
                if (sel < 0) return m_Closed.load(std::memory_order_acquire) ? -1 : 0;
                continue;
            }
            if (n == 0 || (!udpConn && IsOnLinkIPv6Peer(from))) continue;
            if (n >= 24 && std::memcmp(wireBuf, proto::kMagic, 4) == 0 && wireBuf[4] == proto::kVersion)
            {
                auto wireType = static_cast<proto::WireMsgType>(wireBuf[5]);
                if (wireType == proto::WireMsgType::Punch &&
                    std::memcmp(wireBuf + 8, m_SessionToken, 16) == 0 &&
                    wireBuf[6] == static_cast<uint8_t>(RemoteRole()))
                {
                    uint8_t ack[24]{};
                    std::memcpy(ack, proto::kMagic, 4);
                    ack[4] = proto::kVersion;
                    ack[5] = static_cast<uint8_t>(proto::WireMsgType::PunchAck);
                    ack[6] = static_cast<uint8_t>(m_LocalRole);
                    ack[7] = natpunch::kPunchFlagNominate;
                    std::memcpy(ack + 8, m_SessionToken, 16);
                    if (udpConn)
                    {
                        ::send(activeSock, ack, sizeof(ack), 0);
                    }
                    else
                    {
                        RawSendTo(activeSock, from, fromLen, ack, sizeof(ack));
                    }
                    continue;
                }
                if (wireType == proto::WireMsgType::PunchAck)
                {
                    if (((wireBuf[7] & natpunch::kPunchFlagNominate) == 0 || m_LocalRole == proto::PeerRole::Host) &&
                        std::memcmp(wireBuf + 8, m_SessionToken, 16) == 0 &&
                        wireBuf[6] == static_cast<uint8_t>(RemoteRole()))
                    {
                        uint8_t ack[24]{};
                        std::memcpy(ack, proto::kMagic, 4);
                        ack[4] = proto::kVersion;
                        ack[5] = static_cast<uint8_t>(proto::WireMsgType::PunchAck);
                        ack[6] = static_cast<uint8_t>(m_LocalRole);
                        ack[7] = natpunch::kPunchFlagNominate;
                        std::memcpy(ack + 8, m_SessionToken, 16);
                        if (udpConn)
                        {
                            ::send(activeSock, ack, sizeof(ack), 0);
                        }
                        else
                        {
                            RawSendTo(activeSock, from, fromLen, ack, sizeof(ack));
                        }
                    }
                    continue;
                }
            }

            if (m_RelayMode.load(std::memory_order_acquire) ||
                m_ActiveSock.load(std::memory_order_acquire) != activeSock) return 0;
            // The peer may already be using the session key on this socket.
            // Keep the first authenticated session packet when the peer has no commit echo.
            if (handoff && !m_ProbeFeedback.echo && handoff->m_RelayMode.load())
            {
                // A small session packet can have the same size as a probe.
                if (static_cast<size_t>(n) == sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pStandbyPayload) &&
                    DecryptFrame(wireBuf, static_cast<size_t>(n), outPlain, false))
                    return static_cast<int>(outPlain.size());
                if ((!udpConn && !IsSameAddr(from, m_PeerAddr)) ||
                    !handoff->DecryptFrame(wireBuf, static_cast<size_t>(n), outPlain, false) ||
                    outPlain.size() < sizeof(proto::AppPacketHeader) ||
                    outPlain[0] == static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl)) return 0;
                m_FirstDirect.sequence = ReadWireSequence(wireBuf);
                m_FirstDirect.bytes = std::move(outPlain);
                return 1;
            }
            if (handoff && static_cast<size_t>(n) != sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pStandbyPayload))
            {
                if (static_cast<size_t>(n) == sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pUpgradeHeader) &&
                    (udpConn || from.ss_family == m_PeerAddr.ss_family) &&
                    handoff->DecryptFrame(wireBuf, static_cast<size_t>(n), outPlain, false) &&
                    relaypath::IsDirectCommit(outPlain, m_SessionToken))
                {
                    // Roaming may change the source port between the last echo and the commit.
                    if (!udpConn) AdoptPeerAddress(activeSock, from, fromLen, true);
                    return static_cast<int>(outPlain.size());
                }
                return 0;
            }
            bool ok = m_EncryptionEnabled.load(std::memory_order_acquire)
                          ? DecryptFrame(wireBuf, static_cast<size_t>(n), outPlain, false)
                          : UnframePlaintext(wireBuf, static_cast<size_t>(n), outPlain, false);
            if (!ok) continue;
            if (m_RelayMode.load(std::memory_order_acquire) ||
                m_ActiveSock.load(std::memory_order_acquire) != activeSock) return 0;
            m_LastAuthRxMs.store(NowMillis(), std::memory_order_relaxed);
            if (!udpConn && !m_UdpConnected.load(std::memory_order_acquire))
            {
                AdoptPeerAddress(activeSock, from, fromLen, m_EncryptionEnabled.load(std::memory_order_acquire));
            }

            if (outPlain.size() >= sizeof(proto::P2pUpgradeHeader) &&
                static_cast<proto::AppPacketType>(outPlain[0]) == proto::AppPacketType::P2pUpgradeControl)
            {
                const auto* upgrade = reinterpret_cast<const proto::P2pUpgradeHeader*>(outPlain.data());
                const auto op = static_cast<proto::P2pUpgradeOp>(upgrade->op);
                if (UsesPersistentRoutes() && op != proto::P2pUpgradeOp::RelayKeepalive &&
                    op != proto::P2pUpgradeOp::ReturnToRelay)
                    HandleUpgradeControl(outPlain.data(), outPlain.size());
                continue;
            }
            if (outPlain.size() > sizeof(proto::AppPacketHeader) &&
                static_cast<proto::AppPacketType>(outPlain[0]) == proto::AppPacketType::KcpSegment)
            {
                std::vector<uint8_t> kcpRaw = std::move(outPlain);
                if (HandleIncomingKcpSegment(
                        kcpRaw.data() + sizeof(proto::AppPacketHeader),
                        kcpRaw.size() - sizeof(proto::AppPacketHeader),
                        outPlain))
                {
                    return 1;
                }
                continue;
            }
            if (wireSequence) *wireSequence = ReadWireSequence(wireBuf);
            return 1;
        }
        return -1;
    }

    int32_t MobileTransport::AuthenticateClient(
        const uint8_t authTag[32],
        int32_t desiredWidth,
        int32_t desiredHeight,
        int32_t desiredFps,
        int32_t desiredBitrateKbps,
        int32_t codecPreference,
        int32_t enableHdr,
        int32_t timeoutMs,
        std::string& outError)
    {
        proto::AuthRequestPayload req{};
        req.hdr.type = static_cast<uint8_t>(proto::AppPacketType::AuthRequest);
        req.hdr.flags = proto::kLocalPeerCaps | proto::kPeerCapGamepadRumble | proto::kPeerCapDirectRecovery;
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(__APPLE__) || defined(__linux__)
        req.hdr.flags |= proto::kPeerCapSystemDisplaySettings;
#endif
        if (authTag) std::memcpy(req.authTag, authTag, 32);
        req.desiredWidth = desiredWidth;
        req.desiredHeight = desiredHeight;
        req.desiredFps = desiredFps;
        req.desiredBitrateKbps = desiredBitrateKbps;
        req.codecPreference = codecPreference;
        req.enableHdr = enableHdr;

        uint64_t deadline = NowMillis() + static_cast<uint64_t>(std::max(1000, timeoutMs));
        uint64_t lastSend = 0;
        int sendCount = 0;

        std::vector<uint8_t> plain;
        while (!m_Closed.load(std::memory_order_acquire) && NowMillis() < deadline)
        {
            uint64_t now = NowMillis();
            const uint64_t retryInterval = (sendCount < 5) ? 35ULL : 80ULL;
            if (lastSend == 0 || now - lastSend >= retryInterval)
            {
                SendEncrypted(proto::AppPacketType::AuthRequest, &req, sizeof(req));
                lastSend = now;
                sendCount++;
            }

            int r = ReceiveEncrypted(plain, 25);
            if (r < 0)
            {
                outError = "Transport closed during authentication";
                return 0;
            }
            if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader)) continue;

            auto type = static_cast<proto::AppPacketType>(plain[0]);
            if (type == proto::AppPacketType::AuthResponse &&
                plain.size() >= sizeof(proto::AuthResponsePayload))
            {
                const auto* resp = reinterpret_cast<const proto::AuthResponsePayload*>(plain.data());
                if (resp->accepted != 0)
                {
                    SetPeerCaps(resp->hdr.flags);
                    LOGI("Client authenticated with host");
                    return 1;
                }
                char msgBuf[97]{};
                std::memcpy(msgBuf, resp->message, 96);
                outError = msgBuf[0] ? std::string(msgBuf) : "Host rejected authentication";
                return -1;
            }
        }
        outError = "Timed out waiting for host authentication response";
        return 0;
    }

    uint32_t MobileTransport::GetPacketLossPercentX100() const
    {
        return m_RecentLossX100.load(std::memory_order_relaxed);
    }

    int32_t MobileTransport::GetCongestionFeedbackLossX100() const
    {
        return relaypath::HasFreshLossSample(NowMillis(), m_RecentLossSampleMs.load(std::memory_order_acquire),
            m_RecentReceivedSamples.load(std::memory_order_relaxed)) ? static_cast<int32_t>(GetPacketLossPercentX100()) : -1;
    }

#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
    void MobileTransport::RequestIpv4StandbySwitch(bool enabled)
    {
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            const bool previous = m_Ipv4StandbySwitchRequested.exchange(enabled, std::memory_order_relaxed);
            if (!enabled || !previous) m_Ipv4StandbyProbeUrgent = enabled && !m_ActiveUpgradeProbe;
        }
        m_UpgradeCv.notify_all();
    }

    int32_t MobileTransport::GetDirectStandbyStatus()
    {
        constexpr int32_t silenceFlag = 1 << 16;
        constexpr int32_t ipv4AvailableFlag = 1 << 17;
        constexpr int32_t severeLossFlag = 1 << 18;
        constexpr int32_t ipv4VerifiedFlag = 1 << 19;
        const auto route = static_cast<TransportRoute>(GetRoute());
        if (!IsConnected() || !IsEncryptionEnabled() ||
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) == 0 ||
            (route != TransportRoute::PublicIPv6 && route != TransportRoute::P2pIPv4)) return 0;

        const auto lastRx = m_LastAuthRxMs.load(std::memory_order_relaxed);
        const auto now = NowMillis();
        const bool silent = relaypath::DirectUnreachable(now, lastRx, relaypath::kVideoRecoverySilenceMs);
        const auto lastLoss = m_LastPacketLossMs.load(std::memory_order_acquire);
        const bool severeLoss = relaypath::SevereDirectLoss(now, lastLoss, GetPacketLossPercentX100(),
            m_RecentReceivedSamples.load(std::memory_order_relaxed), route == TransportRoute::PublicIPv6,
            IsVideoReassemblyStalled());
        std::lock_guard<std::mutex> lock(m_UpgradeMutex);
        const auto round = m_ActiveUpgradeProbe && !m_ActiveUpgradeProbe->m_ProbeCancelled.load()
            ? m_ActiveIpv4ProbeRound : 0;
        const bool canProbeIpv4 = route == TransportRoute::PublicIPv6 &&
            m_Ipv4StandbyEnabled.load(std::memory_order_acquire) && CanStartProbe(false) &&
            (GetPeerCaps() & proto::kPeerCapAdaptiveRoute) != 0 &&
            m_UpgradeEnabled && !m_UpgradeStop && !m_UpgradeDeclined;
        const bool ipv4Verified = canProbeIpv4 && round != 0 &&
            relaypath::StandbyFresh(now, m_DirectStandbyRxMs.load(std::memory_order_relaxed));
        return round | (silent ? silenceFlag : 0) | (canProbeIpv4 ? ipv4AvailableFlag : 0) |
            (severeLoss ? severeLossFlag : 0) | (ipv4Verified ? ipv4VerifiedFlag : 0);
    }
#endif

    void MobileTransport::SetPeerCaps(uint8_t caps)
    {
        m_PeerCaps.store(caps, std::memory_order_release);
        MaybeStartUpgradeLoop();
    }

    void MobileTransport::ConfigureP2pUpgrade(
        bool enabled,
        const char* stunHost,
        uint16_t stunPort,
        int32_t initialDelayMs,
        int32_t intervalMs)
    {
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            // Reapplying an active relay configuration after an interface
            // change invalidates the old path's backoff, not user preferences.
            if (enabled && m_UpgradeEnabled && m_RelayMode.load() && !m_RelayPreferred)
            {
                m_RelayRetry = {};
                m_ResumeProbeNow = true;
            }
            m_UpgradeEnabled = enabled;
            m_UpgradeStunHost = (stunHost && *stunHost) ? stunHost : "";
            m_UpgradeStunPort = stunPort;
            m_UpgradeInitialDelayMs = std::max(50, initialDelayMs);
            m_UpgradeIntervalMs = std::max(100, intervalMs);
        }
        m_UpgradeCv.notify_all();
        if (enabled)
        {
            MaybeStartUpgradeLoop();
        }
    }

    bool MobileTransport::UsesPersistentRoutes() const
    {
        return m_EncryptionEnabled.load(std::memory_order_acquire) &&
            (GetPeerCaps() & proto::kPeerCapPersistentRoutes) != 0;
    }

    bool MobileTransport::IsLanPath() const
    {
        return m_LanOnly || GetRoute() == static_cast<int32_t>(TransportRoute::LanIPv4);
    }

    int32_t MobileTransport::SetRelayPreference(bool enabled, bool automaticFallback, bool resumeDirect)
    {
        if (m_Closed.load(std::memory_order_acquire) || !m_Connected.load(std::memory_order_acquire)) return 0;
        uint8_t sessionToken[16]{};
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            if (enabled && (IsLanPath() ||
                (automaticFallback && !m_AutomaticRelayFallback.load(std::memory_order_acquire)))) return 0;
            m_RelayPreferred = enabled;
            m_AutomaticRelayRequested = enabled && automaticFallback;
            if (resumeDirect)
            {
                // An explicit request to leave the relay overrides earlier automatic declines.
                m_UpgradeDeclined = false;
                m_RelayRetry = {};
                m_ResumeProbeNow = true;
            }
            m_ResumeDirectRequested = !enabled && (resumeDirect || m_ResumeDirectRequested);
            if (enabled) std::memcpy(sessionToken, m_SessionToken, sizeof(sessionToken));
            if (enabled && m_RelayMode.load(std::memory_order_acquire) && m_ActiveUpgradeProbe)
                m_ActiveUpgradeProbe->m_ProbeCancelled.store(true, std::memory_order_release);
        }
        m_UpgradeCv.notify_all();
        if (!enabled)
        {
            MaybeStartUpgradeLoop();
            if (resumeDirect && m_RelayMode.load(std::memory_order_acquire) &&
                !m_UpgradeLoopRunning.load(std::memory_order_acquire)) return 0;
            return GetRoute();
        }

        if (!m_RelayMode.load(std::memory_order_acquire) && m_DirectPromotedAt.load(std::memory_order_acquire) != 0)
        {
            const auto standbyRx = m_LastStandbyRxMs.load(std::memory_order_acquire);
            if (standbyRx != 0 && NowMillis() - standbyRx < relaypath::kStandbyFreshMs)
            {
                const auto epoch = m_RelayEpoch.load(std::memory_order_acquire);
                if (SendUpgradeControl(proto::P2pUpgradeOp::ReturnToRelay, epoch, sessionToken, "", true))
                    ReturnToRelay(epoch, false);
            }
        }
        if (m_RelayMode.load(std::memory_order_acquire)) return static_cast<int32_t>(TransportRoute::CloudRelay);
        return m_EncryptionEnabled.load(std::memory_order_acquire) &&
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) != 0 ? 1 : 0;
    }

    void MobileTransport::MaybeStartUpgradeLoop()
    {
        if (m_Closed.load(std::memory_order_acquire) || IsLanPath()) return;
        if (!CanStartProbe(m_RelayMode.load(std::memory_order_acquire))) return;
        if (m_LocalRole != proto::PeerRole::Client) return;
        if ((GetPeerCaps() & proto::kPeerCapAdaptiveRoute) == 0) return;

        std::lock_guard<std::mutex> lock(m_UpgradeMutex);
        if (!m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined ||
            (m_RelayPreferred && m_RelayMode.load(std::memory_order_acquire))) return;
        if (m_UpgradeThread.joinable())
        {
            if (m_UpgradeLoopRunning.load(std::memory_order_acquire)) return;
            // The previous loop gave up and no longer touches the mutex.
            m_UpgradeThread.join();
        }
        m_UpgradeLoopRunning.store(true, std::memory_order_release);
        m_UpgradeThread = std::thread(&MobileTransport::ClientUpgradeLoop, this);
    }

    void MobileTransport::StopUpgradeLoop()
    {
        std::shared_ptr<MobileTransport> activeProbe;
        std::thread clientTh;
        std::thread hostTh;
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            m_UpgradeStop = true;
            activeProbe = m_ActiveUpgradeProbe;
            m_ActiveUpgradeProbe.reset();
            if (m_UpgradeThread.joinable()) clientTh = std::move(m_UpgradeThread);
            if (m_HostUpgradeThread.joinable()) hostTh = std::move(m_HostUpgradeThread);
        }
        m_UpgradeCv.notify_all();
        if (activeProbe) activeProbe->m_ProbeCancelled.store(true, std::memory_order_release);

        auto joinSafe = [](std::thread& th)
        {
            if (!th.joinable()) return;
            if (th.get_id() == std::this_thread::get_id()) th.detach();
            else th.join();
        };
        joinSafe(clientTh);
        joinSafe(hostTh);
    }

    bool MobileTransport::SendUpgradeControl(
        proto::P2pUpgradeOp op,
        uint16_t roundId,
        const uint8_t probeToken[16],
        const std::string& candidatesJson, bool standby, uint8_t flags)
    {
        if (m_Closed.load(std::memory_order_acquire) ||
            (!standby && !m_RelayMode.load(std::memory_order_acquire) &&
             !UsesPersistentRoutes())) return false;
        const size_t jsonBytes = (std::min<size_t>)(candidatesJson.size(), 4096U);
        std::vector<uint8_t> buf(sizeof(proto::P2pUpgradeHeader) + jsonBytes, 0);
        auto* hdr = reinterpret_cast<proto::P2pUpgradeHeader*>(buf.data());
        hdr->hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl);
        hdr->op = static_cast<uint8_t>(op);
        hdr->flags = flags;
        hdr->roundId = roundId;
        if (probeToken) memcpy(hdr->probeToken, probeToken, 16);
        hdr->jsonLen = static_cast<uint16_t>(jsonBytes);
        if (jsonBytes > 0) memcpy(buf.data() + sizeof(proto::P2pUpgradeHeader), candidatesJson.data(), jsonBytes);
        return SendRawEncrypted(proto::AppPacketType::P2pUpgradeControl, buf.data(), buf.size(), standby);
    }

    bool MobileTransport::VerifyProbeDirectEncrypted(MobileTransport& probe, bool separateKey)
    {
        const auto wipeKey = [](uint8_t (&key)[32])
        {
            volatile uint8_t* p = key;
            for (size_t i = 0; i < sizeof(key); ++i) p[i] = 0;
        };
        uint8_t keyCopy[32]{};
        bool hasKey = false;
        const bool encEnabled = m_EncryptionEnabled.load(std::memory_order_acquire);
        if (separateKey && !encEnabled) return false;
        {
            std::lock_guard<std::mutex> sl(m_SendMutex);
            if (m_HasMasterKey)
            {
                memcpy(keyCopy, m_MasterKey, 32);
                hasKey = true;
            }
        }
        probe.SetEncryptionEnabled(encEnabled);
        if (encEnabled)
        {
            uint8_t probeKey[32]{};
            bool keyReady = hasKey;
            if (keyReady && separateKey)
            {
                std::string label = "OSM1-DIRECT-STANDBY-";
                static constexpr char digits[] = "0123456789abcdef";
                for (uint8_t byte : probe.m_SessionToken)
                {
                    label += digits[byte >> 4];
                    label += digits[byte & 0x0f];
                }
                keyReady = DeriveDirectionalSubkey(keyCopy, label.c_str(), probeKey);
            }
            const bool installed = keyReady && probe.SetSessionKey(separateKey ? probeKey : keyCopy);
            wipeKey(probeKey);
            if (!installed)
            {
                wipeKey(keyCopy);
                return false;
            }
        }
        wipeKey(keyCopy);

        probe.m_QualityProbe = true;
        const bool passed = relaypath::VerifyProbe(
            [] { return NowMillis(); },
            [&](const proto::P2pPathProbePayload& sample)
            {
                probe.SendRawEncrypted(proto::AppPacketType::P2pPathProbe, &sample, sizeof(sample));
            },
            [&](std::vector<uint8_t>& received) { return probe.ReceiveEncrypted(received, 4); },
            [&] { return m_Closed.load(std::memory_order_acquire) || probe.m_ProbeCancelled.load(); },
            UsesPersistentRoutes(), m_RelayMode.load() ? GetCongestionFeedbackLossX100() : -1,
            m_RelayMode.load() ? GetLastRttMs() : 0, m_LocalRole == proto::PeerRole::Host,
            &probe.m_ProbeFeedback);
        LOGI("Direct media-sized probe: %s", passed ? "passed" : "failed; keeping relay");
        return passed;
    }

    bool MobileTransport::ConfirmProbeOnRelay(uint16_t round, const uint8_t token[16])
    {
        std::unique_lock<std::mutex> lock(m_UpgradeMutex);
        const auto peerReady = [this, round, token]
        {
            return m_PeerProbeReadyRound == round && std::memcmp(m_PeerProbeReadyToken, token, 16) == 0;
        };
        for (int attempt = 0; attempt < 10 && !m_UpgradeStop && !m_UpgradeDeclined; ++attempt)
        {
            lock.unlock();
            SendUpgradeControl(proto::P2pUpgradeOp::ProbeReady, round, token, "");
            lock.lock();
            if (m_UpgradeCv.wait_for(lock, std::chrono::milliseconds(100), [&]
                { return m_UpgradeStop || m_UpgradeDeclined || peerReady(); }))
                return !m_UpgradeStop && !m_UpgradeDeclined && peerReady();
        }
        return false;
    }

    bool MobileTransport::WaitForAlternateDirect(MobileTransport& probe, int32_t fromRoute)
    {
        const bool readyToLeaveRelay = fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay);
        if (!CanStartProbe(readyToLeaveRelay)) return false;
        const bool shouldPromote = relaypath::HoldDirectStandby(
            [] { return NowMillis(); },
            [&](const proto::P2pStandbyPayload& packet)
            {
                probe.SendRawEncrypted(proto::AppPacketType::P2pPathProbe, &packet, sizeof(packet));
            },
            [&](std::vector<uint8_t>& received, bool switching)
            {
                return probe.ReceiveEncrypted(received, 40, nullptr, switching ? this : nullptr);
            },
            [&]
            {
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
                if (fromRoute == static_cast<int32_t>(TransportRoute::PublicIPv6) &&
                    m_Ipv4StandbySwitchRequested.load(std::memory_order_relaxed)) return true;
#endif
                const auto since = m_DirectBadSince.load(std::memory_order_acquire);
                return readyToLeaveRelay || (since != 0 && NowMillis() >= since + 750);
            },
            [&] { return !m_Closed.load(std::memory_order_acquire) &&
                         !probe.m_ProbeCancelled.load() && GetRoute() == fromRoute; },
            [&](uint64_t seen) { m_DirectStandbyRxMs.store(seen, std::memory_order_relaxed); },
            readyToLeaveRelay && !probe.m_ProbeFeedback.echo ? nullptr : probe.m_SessionToken,
            m_StandbyPolicy, readyToLeaveRelay ? probe.m_ProbeFeedback.rttP90 : 0, &probe.m_FirstDirect);
        m_DirectStandbyRxMs.store(0, std::memory_order_relaxed);
        return shouldPromote;
    }

    bool MobileTransport::FinishUpgrade(MobileTransport& probe, int32_t fromRoute, uint16_t round, bool confirmOnCandidate)
    {
        const bool ready = confirmOnCandidate ? WaitForAlternateDirect(probe, fromRoute)
                                              : ConfirmProbeOnRelay(round, probe.m_SessionToken);
        if (ready && PromoteFromProbeTransport(probe, fromRoute, round)) return true;

        // An older peer may have already switched before its first packet
        // reached us. Cancel only that round on the original relay.
        if (UsesPersistentRoutes() && !probe.m_ProbeFeedback.echo &&
            fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay))
        {
            uint8_t token[16];
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                if (m_UpgradeStop || !m_RelayMode.load() || m_ActiveUpgradeProbe.get() != &probe ||
                    (probe.m_ProbeCancelled.load() && !m_RelayPreferred)) return false;
                std::memcpy(token, m_SessionToken, sizeof(token));
            }
            SendUpgradeControl(proto::P2pUpgradeOp::ReturnToRelay, round, token, "", true);
        }
        return false;
    }

    void MobileTransport::TickDirectPath()
    {
        const uint64_t promotedAt = m_DirectPromotedAt.load(std::memory_order_acquire);
        const uint64_t now = NowMillis();
        const uint64_t changed = m_DirectPathChangedAt.load(std::memory_order_acquire);
        if (!m_RelayMode.load(std::memory_order_acquire) && !IsLanPath() &&
            (changed == 0 || now >= changed + 1500) &&
            UsesPersistentRoutes())
        {
            const uint64_t since = m_MediaPathHealth.Update(now, m_LastAuthRxMs.load(std::memory_order_relaxed),
                (std::max)(0, GetCongestionFeedbackLossX100()), m_RttMs.load(std::memory_order_relaxed));
            const uint64_t previous = m_DirectBadSince.exchange(since, std::memory_order_acq_rel);
            if (since != 0 && previous == 0) m_UpgradeCv.notify_all();
        }
        else
        {
            m_DirectBadSince.store(0, std::memory_order_release);
            m_MediaPathHealth.badSince = 0;
        }
        if (m_RelayMode.load(std::memory_order_acquire) || (changed != 0 && now < changed + 1500))
            m_DirectHealth.badSince = 0;
        if ((GetPeerCaps() & proto::kPeerCapAdaptiveRoute) == 0) return;
        if (!m_RelayMode.load(std::memory_order_acquire))
        {
            if (m_EncryptionEnabled.load(std::memory_order_acquire) &&
                relaypath::IdleDirectKeepaliveDue(now, m_LastDirectTxMs.load(std::memory_order_relaxed),
                                                  m_LastDirectKeepaliveAttemptMs))
            {
                m_LastDirectKeepaliveAttemptMs = now;
                SendUpgradeControl(proto::P2pUpgradeOp::RelayKeepalive, 0, m_SessionToken, "");
            }
            if (promotedAt == 0 || IsLanPath()) return;
        }

        if (now - m_LastStandbyTxMs >= relaypath::kStandbyKeepaliveMs)
        {
            m_LastStandbyTxMs = now;
            SendUpgradeControl(proto::P2pUpgradeOp::RelayKeepalive, 0, m_SessionToken, "", true);
        }

        if (promotedAt == 0 || m_RelayMode.load(std::memory_order_acquire) ||
            !m_AutomaticRelayFallback.load(std::memory_order_acquire)) return;

        if ((GetPeerCaps() & proto::kPeerCapDirectRecovery) != 0)
        {
            if (GetRoute() == static_cast<int32_t>(TransportRoute::P2pIPv4) && m_P2pQuality.Enabled()) return;
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
            if (ManagesDirectRecovery() || m_ReceivingVideo.load(std::memory_order_relaxed)) return;
#endif
        }
        const auto lastDirect = m_LastAuthRxMs.load(std::memory_order_relaxed);
        const bool shouldReturn = m_DirectHealth.ShouldReturn(now, promotedAt, lastDirect, m_LastStandbyRxMs,
            (std::max)(0, GetCongestionFeedbackLossX100()),
            m_VideoReassemblyStalled.load(std::memory_order_relaxed));
        if (!shouldReturn) return;

        const auto alternateRx = m_DirectStandbyRxMs.load(std::memory_order_relaxed);
        const auto badSince = m_DirectBadSince.load(std::memory_order_acquire);
        if (UsesPersistentRoutes() && alternateRx != 0 && now < alternateRx + relaypath::kStandbyFreshMs &&
            badSince != 0 && now < badSince + 3200) return;

        const auto epoch = m_RelayEpoch.load(std::memory_order_acquire);
        if (SendUpgradeControl(proto::P2pUpgradeOp::ReturnToRelay, epoch, m_SessionToken, "", true))
            ReturnToRelay(epoch, false);
    }

    void MobileTransport::ReturnToRelay(uint16_t epoch, bool stayOnRelay)
    {
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            if (IsLanPath() || m_RelayMode.load(std::memory_order_acquire) ||
                m_DirectPromotedAt.load(std::memory_order_acquire) == 0 || epoch != m_RelayEpoch.load(std::memory_order_acquire)) return;
            if (stayOnRelay) m_UpgradeDeclined = true;
            else if (m_LocalRole == proto::PeerRole::Client && (!m_RelayPreferred || m_AutomaticRelayRequested))
                m_RelayRetry.OnFallback(NowMillis());
            m_AutomaticRelayRequested = false;
            if (m_ActiveUpgradeProbe) m_ActiveUpgradeProbe->m_ProbeCancelled.store(true);
            m_DirectPromotedAt.store(0, std::memory_order_release);
            m_DirectStandbyRxMs.store(0, std::memory_order_relaxed);
            SwitchMediaPath(static_cast<int32_t>(TransportRoute::CloudRelay));
            StopKcp();
        }
        m_UpgradeCv.notify_all();
        m_RelayRecvCv.notify_all();
        LOGI("Active session switched to relay (stay on relay: %d)", stayOnRelay ? 1 : 0);
    }

    int MobileTransport::DetachWinningDirectSocket(
        sockaddr_storage& outPeer,
        socklen_t& outPeerLen,
        int32_t& outRoute,
        uint16_t& outLocalPort,
        portmap::PortMapResult& outPortMap)
    {
        StopKcp();
        int won = m_ActiveSock.exchange(-1, std::memory_order_acq_rel);
        if (won < 0) return -1;
        {
            std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
            outPeer = m_PeerAddr;
            outPeerLen = m_PeerAddrLen;
        }
        outRoute = m_Route.load(std::memory_order_acquire);
        outLocalPort = 0;
        sockaddr_storage localAddr{};
        socklen_t localLen = sizeof(localAddr);
        if (::getsockname(won, reinterpret_cast<sockaddr*>(&localAddr), &localLen) == 0)
        {
            if (localAddr.ss_family == AF_INET)
            {
                outLocalPort = ntohs(reinterpret_cast<const sockaddr_in*>(&localAddr)->sin_port);
            }
            else if (localAddr.ss_family == AF_INET6)
            {
                outLocalPort = ntohs(reinterpret_cast<const sockaddr_in6*>(&localAddr)->sin6_port);
            }
        }
        outPortMap = m_PortMap;
        m_PortMap.mapped = false;
        if (m_Sock4 == won) m_Sock4 = -1;
        if (m_Sock6 == won) m_Sock6 = -1;
        CloseExtraSockets(won);
        CloseBoundSockets(won);
        m_Connected.store(false, std::memory_order_release);
        return won;
    }

    bool MobileTransport::PromoteFromProbeTransport(MobileTransport& probe, int32_t fromRoute, uint16_t round)
    {
        std::unique_lock<std::mutex> lock(m_UpgradeMutex);
        if (m_UpgradeDeclined || m_UpgradeStop || m_Closed.load(std::memory_order_acquire) || IsLanPath() ||
            probe.m_ProbeCancelled.load(std::memory_order_acquire) ||
            (m_RelayPreferred && fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay)) ||
            GetRoute() != fromRoute)
        {
            return false;
        }

        sockaddr_storage peerAddr{};
        socklen_t peerLen = 0;
        int32_t wonRoute = 0;
        uint16_t wonLocalPort = 0;
        portmap::PortMapResult wonPortMap;
        int wonSock = probe.DetachWinningDirectSocket(peerAddr, peerLen, wonRoute, wonLocalPort, wonPortMap);
        if (wonSock < 0) return false;

        {
            std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
            m_ActiveLanRoute = probe.m_ActiveLanRoute;
#endif
            m_PeerAddr = peerAddr;
            m_PeerAddrLen = peerLen;
        }
        if (peerAddr.ss_family == AF_INET6)
        {
            if (m_Sock6 >= 0) ::close(m_Sock6);
            m_Sock6 = wonSock;
            m_LocalPort6 = wonLocalPort;
        }
        else
        {
            if (m_Sock4 >= 0) ::close(m_Sock4);
            m_Sock4 = wonSock;
            m_LocalPort4 = wonLocalPort;
        }
        if (m_PortMap.mapped) portmap::UnmapUdp(m_PortMap);
        m_PortMap = wonPortMap;
        m_UdpConnected.store(probe.m_UdpConnected.load(), std::memory_order_release);
        m_LastAuthRxMs.store(NowMillis(), std::memory_order_relaxed);
        m_ActiveSock.store(wonSock, std::memory_order_release);
        const auto now = NowMillis();
        m_DirectPathChangedAt.store(now, std::memory_order_release);
        if (fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay))
        {
            m_RelayEpoch.store(UsesPersistentRoutes() ? round : 0, std::memory_order_release);
            m_DirectPromotedAt.store(now, std::memory_order_release);
        }
        m_DirectStandbyRxMs.store(0, std::memory_order_relaxed);
        m_DirectBadSince.store(0, std::memory_order_release);
        SwitchMediaPath(wonRoute, false, &probe.m_FirstDirect);
        m_RelayRecvCv.notify_all();
        {
            std::lock_guard<std::mutex> lock(m_RelaySendMutex);
            m_RelayAudioSendQueue.clear();
            m_RelayDropSendQueue.clear();
        }

        if (m_KcpEnabled.load(std::memory_order_acquire))
        {
            StartKcp();
        }

        proto::PingPongPayload ping{};
        ping.hdr.type = static_cast<uint8_t>(proto::AppPacketType::Ping);
        ping.timestampUs = NowMicros();
        SendRawEncrypted(proto::AppPacketType::Ping, &ping, sizeof(ping));
        SendRawEncrypted(proto::AppPacketType::Ping, &ping, sizeof(ping));

        if (UsesPersistentRoutes() && (probe.m_ProbeFeedback.echo || fromRoute != static_cast<int32_t>(TransportRoute::CloudRelay)))
        {
            relaypath::AnnounceDirectCommit(round, probe.m_SessionToken,
                [&](const proto::P2pUpgradeHeader& commit)
                {
                    SendRawEncrypted(proto::AppPacketType::P2pUpgradeControl, &commit, sizeof(commit));
                },
                [&](unsigned ms)
                {
                    return m_UpgradeCv.wait_for(lock, std::chrono::milliseconds(ms), [&] {
                        return m_UpgradeStop || m_Closed.load() || m_RelayMode.load() ||
                            m_ActiveSock.load() != wonSock || m_LastAuthRxMs.load() > now;
                    });
                });
        }

        const char* routeLabel = wonRoute == 1
                                     ? "LAN-IPv4 Direct"
                                     : (wonRoute == 2 ? "IPv6 Direct" : "IPv4 P2P Direct");
        LOGI("P2P path switched: route=%d -> %s (%s)",
                     fromRoute, routeLabel, SockAddrToString(peerAddr).c_str());
        return true;
    }

    void MobileTransport::HandleUpgradeControl(const uint8_t* data, size_t len)
    {
        if (!data || len < sizeof(proto::P2pUpgradeHeader)) return;
        const auto* hdr = reinterpret_cast<const proto::P2pUpgradeHeader*>(data);
        if (sizeof(proto::P2pUpgradeHeader) + hdr->jsonLen > len) return;
        const auto op = static_cast<proto::P2pUpgradeOp>(hdr->op);
        std::string candJson(reinterpret_cast<const char*>(data + sizeof(proto::P2pUpgradeHeader)), hdr->jsonLen);

        if (op == proto::P2pUpgradeOp::RelayKeepalive || op == proto::P2pUpgradeOp::ReturnToRelay)
        {
            if ((GetPeerCaps() & proto::kPeerCapAdaptiveRoute) == 0 ||
                hdr->jsonLen != 0 || std::memcmp(hdr->probeToken, m_SessionToken, 16) != 0) return;
            if (op == proto::P2pUpgradeOp::RelayKeepalive)
            {
                if (hdr->roundId == 0) m_LastStandbyRxMs = NowMillis();
            }
            else if (m_LocalRole == proto::PeerRole::Host || m_AutomaticRelayFallback.load(std::memory_order_acquire))
                ReturnToRelay(hdr->roundId, (hdr->flags & proto::kP2pUpgradeFlagStayOnRelay) != 0);
            return;
        }

        if (op == proto::P2pUpgradeOp::ProbeReady)
        {
            if ((GetPeerCaps() & proto::kPeerCapAdaptiveRoute) == 0 ||
                hdr->roundId == 0 || hdr->jsonLen != 0) return;
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                if (hdr->roundId < m_PeerProbeReadyRound) return;
                m_PeerProbeReadyRound = hdr->roundId;
                std::memcpy(m_PeerProbeReadyToken, hdr->probeToken, 16);
            }
            m_UpgradeCv.notify_all();
            return;
        }

        if (op == proto::P2pUpgradeOp::Decline)
        {
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                m_UpgradeDeclined = true;
                m_ResumeDirectRequested = false;
                if (m_ActiveUpgradeProbe) m_ActiveUpgradeProbe->m_ProbeCancelled.store(true, std::memory_order_release);
            }
            m_UpgradeCv.notify_all();
            LOGI("Peer declined direct upgrades for this session");
            return;
        }

        if (op == proto::P2pUpgradeOp::Answer && m_LocalRole == proto::PeerRole::Client)
        {
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                m_UpgradeAnswerRound = hdr->roundId;
                memcpy(m_UpgradeAnswerToken, hdr->probeToken, 16);
                m_UpgradeAnswerCandidates = std::move(candJson);
                m_UpgradeAnswerReady = true;
            }
            m_UpgradeCv.notify_all();
            return;
        }

        if (op == proto::P2pUpgradeOp::Offer && m_LocalRole == proto::PeerRole::Host)
        {
            const int32_t fromRoute = GetRoute();
            const bool fromRelay = fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay);
            if (hdr->roundId == 0 || !CanStartProbe(fromRelay)) return;
            std::string stunHost;
            uint16_t stunPort = 0;
            std::thread oldHostTh;
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                if (m_UpgradeStop || m_Closed.load(std::memory_order_acquire) ||
                    GetRoute() != fromRoute)
                {
                    return;
                }
                if ((hdr->flags & proto::kP2pUpgradeFlagResumeDirect) != 0)
                {
                    m_UpgradeDeclined = false;
                    m_RelayRetry = {};
                    // A restarted client loop numbers its rounds from one again.
                    m_LastHostProbeRound = 0;
                }
                if (!m_UpgradeEnabled || m_UpgradeDeclined || (fromRelay && m_RelayPreferred) ||
                    (GetPeerCaps() & proto::kPeerCapAdaptiveRoute) == 0)
                {
                    stunPort = 0xFFFF;
                }
                else
                {
                    if (m_HostUpgradeRunning || !relaypath::IsNewProbeRound(hdr->roundId, m_LastHostProbeRound))
                        return;
                    m_LastHostProbeRound = hdr->roundId;
                    if (m_HostUpgradeThread.joinable()) oldHostTh = std::move(m_HostUpgradeThread);
                    m_HostUpgradeRunning = true;
                    stunHost = m_UpgradeStunHost;
                    stunPort = m_UpgradeStunPort;
                }
            }
            if (oldHostTh.joinable()) oldHostTh.join();
            if (stunPort == 0xFFFF)
            {
                SendUpgradeControl(proto::P2pUpgradeOp::Decline, hdr->roundId, hdr->probeToken, "");
                return;
            }

            uint8_t tok[16];
            memcpy(tok, hdr->probeToken, 16);
            const uint16_t roundId = hdr->roundId;
            const int delayMs = fromRelay ? relaypath::PunchTiming::HostDelayMs(hdr->flags) : 0;
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            if (m_UpgradeStop || m_Closed.load(std::memory_order_acquire) ||
                GetRoute() != fromRoute)
            {
                m_HostUpgradeRunning = false;
                return;
            }
            m_HostUpgradeThread = std::thread([this, roundId, tok, delayMs, candJson = std::move(candJson),
                                                stunHost, stunPort, fromRoute]()
            {
                auto clearRunning = [&]()
                {
                    std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                    m_ActiveUpgradeProbe.reset();
                    m_HostUpgradeRunning = false;
                };

                std::unique_lock<std::mutex> budget(relaypath::BackgroundPunchMutex(proto::PeerRole::Host),
                                                    std::try_to_lock);
                if (!budget.owns_lock())
                {
                    clearRunning();
                    return;
                }

                auto probe = std::make_shared<MobileTransport>(m_EnableIPv6Direct);
                probe->m_BackgroundProbe = true;
                {
                    std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                    if (m_UpgradeStop || m_Closed.load(std::memory_order_acquire) ||
                        GetRoute() != fromRoute)
                    {
                        m_HostUpgradeRunning = false;
                        return;
                    }
                    m_ActiveUpgradeProbe = probe;
                }

                std::string hostCands;
                if (!probe->InitializeAndProbeStun(stunHost.empty() ? nullptr : stunHost.c_str(),
                                                   stunPort, hostCands, true) ||
                    hostCands.empty() || m_Closed.load(std::memory_order_acquire))
                {
                    probe->Close();
                    clearRunning();
                    return;
                }

                if (!SendUpgradeControl(proto::P2pUpgradeOp::Answer, roundId, tok, hostCands))
                {
                    probe->Close();
                    clearRunning();
                    return;
                }

                probe->m_PunchDelayMs.store(delayMs);
                int32_t route = 0;
                std::string ep;
                probe->SetHostRole();
                if (probe->ConnectPeerP2P(tok, candJson.c_str(), 2200, route, ep) &&
                    !m_Closed.load(std::memory_order_acquire) &&
                    GetRoute() == fromRoute)
                {
                    const bool confirmOnCandidate = UsesPersistentRoutes();
                    budget.unlock();
                    const bool verified = VerifyProbeDirectEncrypted(*probe, confirmOnCandidate);
                    if (verified) FinishUpgrade(*probe, fromRoute, roundId, confirmOnCandidate);
                }
                probe->Close();
                clearRunning();
            });
        }
    }

    void MobileTransport::ClientUpgradeLoop()
    {
        struct RunningReset
        {
            std::atomic<bool>& running;
            ~RunningReset() { running.store(false, std::memory_order_release); }
        } runningReset{m_UpgradeLoopRunning};
        const bool persistent = UsesPersistentRoutes();
        uint16_t roundId = 0;
        unsigned failures = 0;
        unsigned silentRounds = 0;
        int32_t previousRoute = 0;
        while (persistent || roundId < 6)
        {
            int32_t fromRoute;
            bool fromRelay;
            bool ipv4Standby = false;
            bool resumeDirect = false;
            std::string stunHost;
            uint16_t stunPort = 0;
            std::unique_lock<std::mutex> budget(relaypath::BackgroundPunchMutex(proto::PeerRole::Client),
                                                std::defer_lock);
            int32_t waitMs = 0;
            {
                std::unique_lock<std::mutex> lock(m_UpgradeMutex);
                m_UpgradeCv.wait(lock, [this]
                {
                    const bool relay = m_RelayMode.load(std::memory_order_acquire);
                    return !m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined || m_Closed.load(std::memory_order_acquire) ||
                        (relay ? !m_RelayPreferred : CanStartProbe(false));
                });
                if (!m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined || m_Closed.load(std::memory_order_acquire) || IsLanPath()) break;
                fromRoute = GetRoute();
                fromRelay = fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay);
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
                if (persistent && m_Ipv4StandbyEnabled.load(std::memory_order_acquire) &&
                    fromRoute == static_cast<int32_t>(TransportRoute::PublicIPv6))
                    m_Ipv4StandbyActive.store(true, std::memory_order_release);
                ipv4Standby = !fromRelay && m_Ipv4StandbyActive.load(std::memory_order_acquire);
#endif
                const bool firstOnRoute = fromRoute != previousRoute;
                if (firstOnRoute) failures = silentRounds = 0;
                waitMs = persistent
                    ? (firstOnRoute ? (std::max)(m_UpgradeInitialDelayMs, fromRelay ? 1000 : 3500)
                                    : relaypath::RetryDelayMs(m_UpgradeIntervalMs, failures > 0 ? failures - 1 : 0))
                    : (roundId == 0 ? m_UpgradeInitialDelayMs : m_UpgradeIntervalMs);
                if (ipv4Standby) waitMs = firstOnRoute ? 0 : (1500 << std::min(failures, 3U));
                if (fromRelay) waitMs = m_RelayRetry.DelayMs(NowMillis(), waitMs);
                if (std::exchange(m_ResumeProbeNow, false))
                {
                    failures = silentRounds = 0;
                    waitMs = (std::min)(waitMs, 1000);
                }
                auto stopped = [this, fromRoute]
                {
                    return !m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined || m_Closed.load(std::memory_order_acquire) ||
                        (m_RelayPreferred && fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay)) ||
                        GetRoute() != fromRoute;
                };
                m_UpgradeCv.wait_for(lock, std::chrono::milliseconds(waitMs), [&]
                {
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
                    if (ipv4Standby && fromRoute == static_cast<int32_t>(TransportRoute::PublicIPv6) &&
                        m_Ipv4StandbyProbeUrgent) return true;
#endif
                    return stopped() || m_ResumeProbeNow || (!fromRelay && firstOnRoute &&
                        m_DirectBadSince.load(std::memory_order_acquire) != 0);
                });
                // A busy local puncher is not a failed network attempt.
                while (!stopped() && !budget.try_lock())
                    m_UpgradeCv.wait_for(lock, std::chrono::milliseconds(250), stopped);
                if (m_ResumeProbeNow) failures = silentRounds = 0;
                m_ResumeProbeNow = false;
                if (stopped())
                {
                    if (fromRelay && m_RelayPreferred && !m_UpgradeStop && !m_UpgradeDeclined && !m_Closed.load())
                        continue;
                    if (!persistent || m_UpgradeStop || m_UpgradeDeclined || m_Closed.load()) break;
                    continue;
                }
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
                m_Ipv4StandbyProbeUrgent = false;
#endif
                previousRoute = fromRoute;
                roundId = relaypath::NextProbeRound(roundId);
                if (failures < 4) ++failures;
                stunHost = m_UpgradeStunHost;
                stunPort = m_UpgradeStunPort;
                resumeDirect = m_ResumeDirectRequested;
                m_UpgradeAnswerReady = false;
                m_UpgradeAnswerCandidates.clear();
            }

            auto probe = std::make_shared<MobileTransport>(m_EnableIPv6Direct);
            probe->m_BackgroundProbe = true;
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                if (!m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined || m_Closed.load(std::memory_order_acquire)) break;
                if (GetRoute() != fromRoute) continue;
                m_ActiveUpgradeProbe = probe;
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
                m_ActiveIpv4ProbeRound = ipv4Standby ? roundId : 0;
#endif
            }

            std::string clientCands;
            if (!probe->InitializeAndProbeStun(stunHost.empty() ? nullptr : stunHost.c_str(),
                                                stunPort, clientCands, true, ipv4Standby) ||
                clientCands.empty())
            {
                probe->Close();
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                m_ActiveUpgradeProbe.reset();
                continue;
            }

            uint8_t probeToken[16]{};
            if (!RandomBytes(probeToken, sizeof(probeToken)))
            {
                probe->Close();
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                m_ActiveUpgradeProbe.reset();
                continue;
            }

            LOGI("Background %s probe round %u", ipv4Standby ? "IPv4 standby" : "P2P", roundId);
            const auto timing = fromRelay && persistent
                ? relaypath::PunchTiming::ForRelay(GetLastRttMs(), silentRounds) : relaypath::PunchTiming{};
            const auto flags = static_cast<uint8_t>(timing.offerFlags | (ipv4Standby ? proto::kP2pUpgradeFlagIpv4Standby : 0) |
                (resumeDirect ? proto::kP2pUpgradeFlagResumeDirect : 0));
            if (!SendUpgradeControl(proto::P2pUpgradeOp::Offer, roundId, probeToken, clientCands, false, flags))
            {
                probe->Close();
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                m_ActiveUpgradeProbe.reset();
                if (!persistent) break;
                continue;
            }

            std::string hostCands;
            bool gotAnswer = false;
            {
                std::unique_lock<std::mutex> lock(m_UpgradeMutex);
                m_UpgradeCv.wait_for(lock, std::chrono::milliseconds(persistent ? 4200 : (fromRelay ? 3000 : 1700)), [this, roundId, fromRoute]
                {
                    return m_UpgradeStop || m_UpgradeDeclined || m_Closed.load(std::memory_order_acquire) ||
                        GetRoute() != fromRoute ||
                        (m_UpgradeAnswerReady && m_UpgradeAnswerRound == roundId);
                });
                if (!m_UpgradeStop && !m_UpgradeDeclined && m_UpgradeAnswerReady &&
                    m_UpgradeAnswerRound == roundId &&
                    memcmp(m_UpgradeAnswerToken, probeToken, 16) == 0)
                {
                    hostCands = std::move(m_UpgradeAnswerCandidates);
                    m_UpgradeAnswerReady = false;
                    gotAnswer = !hostCands.empty();
                }
            }

            if (gotAnswer && !m_Closed.load(std::memory_order_acquire) &&
                GetRoute() == fromRoute)
            {
                if (ipv4Standby)
                {
                    auto candidates = ParseCandidatesJson(hostCands.c_str());
                    candidates.erase(std::remove_if(candidates.begin(), candidates.end(), [](const auto& candidate)
                    {
                        return candidate.addr.ss_family != AF_INET;
                    }), candidates.end());
                    hostCands = candidates.empty() ? std::string{} : BuildCandidatesJson(candidates);
                }
                int32_t route = 0;
                std::string ep;
                probe->SetPunchHint(timing.clientDelayMs, false);
                if (!hostCands.empty() && probe->ConnectPeerP2P(probeToken, hostCands.c_str(), 2200, route, ep) &&
                    !m_Closed.load(std::memory_order_acquire) &&
                    GetRoute() == fromRoute)
                {
                    const bool confirmOnCandidate = UsesPersistentRoutes();
                    budget.unlock();
                    const bool verified = VerifyProbeDirectEncrypted(*probe, confirmOnCandidate);
                    if (verified && ipv4Standby) LOGI("IPv4 P2P standby verified (round=%u)", roundId);
                    if (verified && FinishUpgrade(*probe, fromRoute, roundId, confirmOnCandidate))
                    {
                        probe->Close();
                        std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                        m_ActiveUpgradeProbe.reset();
                        m_ResumeDirectRequested = false;
                        previousRoute = 0;
                        failures = 0;
                        continue;
                    }
                }
                silentRounds = probe->m_NoPunchReply ? silentRounds + 1 : 0;
            }

            probe->Close();
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            m_ActiveUpgradeProbe.reset();
        }
    }
}
