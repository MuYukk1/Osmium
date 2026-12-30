#include "OsmiumTransport.h"
#include "AdvancedTuning.h"

#include <mswsock.h>
#include <iphlpapi.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <map>
#include <regex>
#include <sstream>
#include <unordered_map>
#include <utility>

#pragma comment(lib, "ws2_32.lib")
#pragma comment(lib, "iphlpapi.lib")
#pragma comment(lib, "bcrypt.lib")

namespace osmium
{
    namespace
    {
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
                return memcmp(&a6->sin6_addr, &b6->sin6_addr, sizeof(in6_addr)) == 0 &&
                    a6->sin6_port == b6->sin6_port;
            }
            return false;
        }

        std::string WideToAsciiLossy(const wchar_t* s)
        {
            std::string out;
            if (!s) return out;
            for (; *s; ++s)
            {
                out.push_back((*s < 128) ? static_cast<char>(*s) : ' ');
            }
            return out;
        }

        bool IsWindowsLocalProxyAdapter(const IP_ADAPTER_ADDRESSES* adapter)
        {
            if (!adapter) return false;
            return natpunch::IsLocalProxyAdapterText(WideToAsciiLossy(adapter->FriendlyName).c_str()) ||
                natpunch::IsLocalProxyAdapterText(WideToAsciiLossy(adapter->Description).c_str());
        }

        bool IsWindowsHypervisorAdapter(const IP_ADAPTER_ADDRESSES* adapter)
        {
            if (!adapter) return false;
            return natpunch::IsHypervisorVirtualAdapterText(WideToAsciiLossy(adapter->FriendlyName).c_str()) ||
                natpunch::IsHypervisorVirtualAdapterText(WideToAsciiLossy(adapter->Description).c_str());
        }

        bool IsWindowsVirtualMeshAdapter(const IP_ADAPTER_ADDRESSES* adapter)
        {
            if (!adapter) return false;
            if (IsWindowsLocalProxyAdapter(adapter)) return false;
            if (natpunch::IsVirtualMeshAdapterText(WideToAsciiLossy(adapter->FriendlyName).c_str()) ||
                natpunch::IsVirtualMeshAdapterText(WideToAsciiLossy(adapter->Description).c_str()))
            {
                return true;
            }
            if (IsWindowsHypervisorAdapter(adapter)) return false;
            return adapter->IfType == IF_TYPE_TUNNEL || adapter->IfType == IF_TYPE_PROP_VIRTUAL;
        }

        bool IsPhysicalRelayProbeInterface(const MIB_IF_ROW2& row)
        {
            if (row.OperStatus != IfOperStatusUp || row.TunnelType != TUNNEL_TYPE_NONE ||
                row.Type == IF_TYPE_SOFTWARE_LOOPBACK || row.Type == IF_TYPE_TUNNEL ||
                !row.InterfaceAndOperStatusFlags.HardwareInterface ||
                row.InterfaceAndOperStatusFlags.FilterInterface)
                return false;

            for (const auto* text : { row.Alias, row.Description })
            {
                const auto name = WideToAsciiLossy(text);
                if (natpunch::IsLocalProxyAdapterText(name.c_str()) ||
                    natpunch::IsVirtualMeshAdapterText(name.c_str()))
                    return false;
            }
            return true;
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
                return natpunch::ClassifyIncomingIPv6Tier(sa6->sin6_addr.u.Byte);
            }
            return 3;
        }

        uint16_t ReadBE16(const uint8_t* p)
        {
            return static_cast<uint16_t>((uint16_t(p[0]) << 8) | uint16_t(p[1]));
        }

        void WriteBE16(uint8_t* p, uint16_t v)
        {
            p[0] = static_cast<uint8_t>((v >> 8) & 0xff);
            p[1] = static_cast<uint8_t>(v & 0xff);
        }

        struct CachedIpv4Dns
        {
            in_addr addr{};
            uint64_t expiresMs = 0;
        };

        std::mutex g_StunDnsCacheMutex;
        std::mutex g_GatewayMissMutex;
        natpunch::GatewayDiscoveryMiss g_GatewayMiss;
        std::unordered_map<std::string, CachedIpv4Dns> g_StunDnsCache;

        bool SetOutboundInterface(SOCKET sock, uint32_t index)
        {
            const auto value = htonl(index);
            return setsockopt(sock, IPPROTO_IP, IP_UNICAST_IF,
                              reinterpret_cast<const char*>(&value), sizeof(value)) == 0;
        }

        bool UsesLocalProxyRoute(const sockaddr_in& destination)
        {
            SOCKADDR_INET target{}, source{};
            target.Ipv4 = destination;
            MIB_IPFORWARD_ROW2 route{};
            if (GetBestRoute2(nullptr, 0, nullptr, &target, 0, &route, &source) != NO_ERROR) return false;
            MIB_IF_ROW2 adapter{};
            adapter.InterfaceLuid = route.InterfaceLuid;
            if (GetIfEntry2(&adapter) != NO_ERROR || adapter.InterfaceAndOperStatusFlags.HardwareInterface)
                return false;
            return natpunch::IsLocalProxyAdapterText(WideToAsciiLossy(adapter.Alias).c_str()) ||
                   natpunch::IsLocalProxyAdapterText(WideToAsciiLossy(adapter.Description).c_str());
        }

        SOCKET OpenExtraPunchSocket(uint32_t interfaceIndex, uint16_t localPort = 0)
        {
            SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
            if (s == INVALID_SOCKET) return s;
            if (interfaceIndex && !SetOutboundInterface(s, interfaceIndex))
            {
                closesocket(s);
                return INVALID_SOCKET;
            }
            sockaddr_in any{};
            any.sin_family = AF_INET;
            any.sin_port = htons(localPort);
            if (bind(s, reinterpret_cast<const sockaddr*>(&any), sizeof(any)) == SOCKET_ERROR)
            {
                closesocket(s);
                return INVALID_SOCKET;
            }
            u_long nb = 1;
            ioctlsocket(s, FIONBIO, &nb);
            BOOL newBehavior = FALSE;
            DWORD bytesReturned = 0;
            WSAIoctl(s, SIO_UDP_CONNRESET, &newBehavior, sizeof(newBehavior), nullptr, 0, &bytesReturned, nullptr,
                     nullptr);
            return s;
        }
    }

    OsmiumTransport::OsmiumTransport(bool enableIPv6Direct, bool bypassLocalProxy)
        : m_EnableIPv6Direct(enableIPv6Direct), m_BypassLocalProxy(bypassLocalProxy)
    {
        if (!BCRYPT_SUCCESS(
            BCryptGenRandom(nullptr, m_NoncePrefix, sizeof(m_NoncePrefix), BCRYPT_USE_SYSTEM_PREFERRED_RNG)))
        {
            LARGE_INTEGER pc{};
            QueryPerformanceCounter(&pc);
            uint32_t mix = static_cast<uint32_t>(pc.QuadPart ^ (pc.QuadPart >> 32) ^ GetCurrentProcessId() ^
                GetCurrentThreadId());
            memcpy(m_NoncePrefix, &mix, sizeof(m_NoncePrefix));
        }
    }

    bool OsmiumTransport::ResolveRelayProbeIpv4Route(
        uint32_t destination, uint32_t& interfaceIndex, uint32_t& source)
    {
        interfaceIndex = 0;
        source = 0;
        MIB_IF_TABLE2* table = nullptr;
        if (GetIfTable2(&table) != NO_ERROR || !table) return false;
        const std::unique_ptr<MIB_IF_TABLE2, decltype(&FreeMibTable)> interfaces(table, &FreeMibTable);

        SOCKADDR_INET target{};
        target.Ipv4.sin_family = AF_INET;
        target.Ipv4.sin_addr.s_addr = destination;
        uint8_t bestPrefix = 0;
        uint64_t bestMetric = 0;
        for (ULONG i = 0; i < interfaces->NumEntries; ++i)
        {
            const auto& row = interfaces->Table[i];
            if (!IsPhysicalRelayProbeInterface(row)) continue;

            MIB_IPINTERFACE_ROW ipInterface{};
            ipInterface.Family = AF_INET;
            ipInterface.InterfaceIndex = row.InterfaceIndex;
            if (GetIpInterfaceEntry(&ipInterface) != NO_ERROR || !ipInterface.Connected) continue;

            MIB_IPFORWARD_ROW2 route{};
            SOCKADDR_INET local{};
            if (GetBestRoute2(nullptr, row.InterfaceIndex, nullptr, &target, 0, &route, &local) != NO_ERROR ||
                route.InterfaceIndex != row.InterfaceIndex || route.Loopback ||
                local.si_family != AF_INET || local.Ipv4.sin_addr.s_addr == INADDR_ANY)
                continue;

            const auto prefix = route.DestinationPrefix.PrefixLength;
            const auto metric = static_cast<uint64_t>(route.Metric) + ipInterface.Metric;
            if (interfaceIndex != 0 && (prefix < bestPrefix || (prefix == bestPrefix && metric >= bestMetric)))
                continue;
            bestPrefix = prefix;
            bestMetric = metric;
            interfaceIndex = row.InterfaceIndex;
            source = local.Ipv4.sin_addr.s_addr;
        }
        return interfaceIndex != 0;
    }

    OsmiumTransport::~OsmiumTransport()
    {
        Close();
        std::lock_guard<std::mutex> lockSend(m_SendMutex);
        std::lock_guard<std::mutex> lockRecv(m_RecvCryptoMutex);
        if (m_EncKey)
        {
            BCryptDestroyKey(m_EncKey);
            m_EncKey = nullptr;
        }
        if (m_DecKey)
        {
            BCryptDestroyKey(m_DecKey);
            m_DecKey = nullptr;
        }
        if (!m_EncKeyObj.empty())
        {
            SecureZeroMemory(m_EncKeyObj.data(), m_EncKeyObj.size());
            m_EncKeyObj.clear();
        }
        if (!m_DecKeyObj.empty())
        {
            SecureZeroMemory(m_DecKeyObj.data(), m_DecKeyObj.size());
            m_DecKeyObj.clear();
        }
        SecureZeroMemory(m_MasterKey, sizeof(m_MasterKey));
        m_HasMasterKey = false;
        if (m_AesAlg)
        {
            BCryptCloseAlgorithmProvider(m_AesAlg, 0);
            m_AesAlg = nullptr;
        }
    }

    void OsmiumTransport::Close()
    {
        if (m_Closed.exchange(true)) return;
        m_Connected.store(false);
        StopUpgradeLoop();
        StopKcp();
        if (m_PortMap.mapped)
        {
            portmap::PortMapResult pm = m_PortMap;
            m_PortMap.mapped = false;
            portmap::UnmapUdp(pm);
        }
        {
            std::lock_guard<std::mutex> lockSend(m_SendMutex);
            std::lock_guard<std::mutex> lockRecv(m_RecvCryptoMutex);
            SecureZeroMemory(m_MasterKey, sizeof(m_MasterKey));
            m_HasMasterKey = false;
        }
        {
            std::lock_guard<std::mutex> rl(m_RelaySendMutex);
            m_RelaySendFn = nullptr;
        }
        {
            std::lock_guard<std::mutex> ql(m_RelayRecvMutex);
            m_RelayRecvQueue.clear();
            m_RelayFreePool.clear();
            m_RelayPendingCount.store(0, std::memory_order_release);
        }
        m_RelayRecvCv.notify_all();
        SOCKET s4 = m_Sock4;
        SOCKET s6 = m_Sock6;
        m_Sock4 = INVALID_SOCKET;
        m_Sock6 = INVALID_SOCKET;
        m_ActiveSock = INVALID_SOCKET;
        m_UdpConnected.store(false, std::memory_order_release);
        m_PunchAttemptCount = 0;
        CloseExtraSockets();
        CloseExtraV6Sockets();
        if (s4 != INVALID_SOCKET) closesocket(s4);
        if (s6 != INVALID_SOCKET && s6 != s4) closesocket(s6);
    }

    struct StunProbeTarget
    {
        std::string host;
        uint16_t port;
        bool tryBothFormats;
        sockaddr_in addr4{};
        bool resolved = false;
        int sendSeq = -1;
        uint8_t sentFilterProbes = 0;
    };

    static void ResolveStunTargets(std::vector<StunProbeTarget>& targets)
    {
        struct Lookup
        {
            wchar_t host[256]{};
            OVERLAPPED operation{};
            HANDLE cancel = nullptr;
            PADDRINFOEXW result = nullptr;
            int error = WSAHOST_NOT_FOUND;

            ~Lookup()
            {
                if (result) FreeAddrInfoExW(result);
                if (operation.hEvent) CloseHandle(operation.hEvent);
            }
        };

        std::vector<Lookup> lookups(targets.size());
        ADDRINFOEXW hints{};
        hints.ai_family = AF_INET;
        hints.ai_socktype = SOCK_DGRAM;
        const uint64_t startMs = NowMillis();
        const uint64_t deadline = startMs + 550;
        for (size_t i = 0; i < targets.size(); ++i)
        {
            auto& target = targets[i];
            target.addr4.sin_family = AF_INET;
            target.addr4.sin_port = htons(target.port);
            if (inet_pton(AF_INET, target.host.c_str(), &target.addr4.sin_addr) == 1)
            {
                target.resolved = true;
                continue;
            }
            {
                std::lock_guard<std::mutex> lock(g_StunDnsCacheMutex);
                const auto cached = g_StunDnsCache.find(target.host);
                if (cached != g_StunDnsCache.end() && NowMillis() < cached->second.expiresMs)
                {
                    target.addr4.sin_addr = cached->second.addr;
                    target.resolved = true;
                    continue;
                }
            }

            auto& lookup = lookups[i];
            if (!MultiByteToWideChar(CP_ACP, 0, target.host.c_str(), -1, lookup.host, 256)) continue;
            lookup.operation.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            if (!lookup.operation.hEvent) continue;
            lookup.error = GetAddrInfoExW(lookup.host, nullptr, NS_DNS, nullptr, &hints,
                                          &lookup.result, nullptr, &lookup.operation, nullptr, &lookup.cancel);
        }


        for (;;)
        {
            size_t resolvedCount = 0;
            std::vector<HANDLE> pendingEvents;
            for (size_t i = 0; i < targets.size(); ++i)
            {
                if (targets[i].resolved || lookups[i].error == 0)
                {
                    ++resolvedCount;
                }
                else if (lookups[i].error == WSA_IO_PENDING && lookups[i].operation.hEvent)
                {
                    if (WaitForSingleObject(lookups[i].operation.hEvent, 0) == WAIT_OBJECT_0)
                    {
                        lookups[i].error = GetAddrInfoExOverlappedResult(&lookups[i].operation);
                        if (lookups[i].error == 0) ++resolvedCount;
                    }
                    else
                    {
                        pendingEvents.push_back(lookups[i].operation.hEvent);
                    }
                }
            }
            if (pendingEvents.empty()) break;
            const uint64_t now = NowMillis();
            if (now >= deadline) break;
            const uint64_t stopAt = resolvedCount >= 4
                ? startMs + (lookups.front().error == WSA_IO_PENDING ? 140ULL : 40ULL)
                : deadline;
            if (now >= stopAt) break;
            const DWORD cap = static_cast<DWORD>(stopAt - now);
            WaitForMultipleObjects(static_cast<DWORD>(pendingEvents.size()), pendingEvents.data(), FALSE, cap);
        }

        for (auto& lookup : lookups)
        {
            if (lookup.error != WSA_IO_PENDING) continue;
            if (WaitForSingleObject(lookup.operation.hEvent, 0) != WAIT_OBJECT_0)
            {
                GetAddrInfoExCancel(&lookup.cancel);

                WaitForSingleObject(lookup.operation.hEvent, INFINITE);
            }
            lookup.error = GetAddrInfoExOverlappedResult(&lookup.operation);
        }

        for (size_t i = 0; i < targets.size(); ++i)
        {
            auto& target = targets[i];
            const auto& lookup = lookups[i];
            if (!target.resolved && lookup.error == 0)
            {
                // Prefer a usable A record over a synthetic 198.18/15 answer.
                // Preserve private/custom STUN endpoints and never cache fake IPs.
                for (auto* ai = lookup.result; ai; ai = ai->ai_next)
                {
                    if (ai->ai_family != AF_INET || !ai->ai_addr || ai->ai_addrlen < sizeof(sockaddr_in)) continue;
                    target.addr4.sin_addr = reinterpret_cast<const sockaddr_in*>(ai->ai_addr)->sin_addr;
                    target.resolved = true;
                    if (natpunch::ClassifyIPv4(ntohl(target.addr4.sin_addr.s_addr)) == natpunch::IPv4Class::Invalid)
                        continue;
                    std::lock_guard<std::mutex> lock(g_StunDnsCacheMutex);
                    g_StunDnsCache[target.host] = CachedIpv4Dns{target.addr4.sin_addr, NowMillis() + 300000ULL};
                    break;
                }
            }
            if (target.resolved)
            {
                for (size_t j = 0; j < i; ++j)
                {
                    const auto& previous = targets[j];
                    if (!previous.resolved || previous.port != target.port ||
                        previous.addr4.sin_addr.s_addr != target.addr4.sin_addr.s_addr)
                        continue;
                    target.resolved = false;
                    break;
                }
            }
        }
    }

    void OsmiumTransport::CloseExtraSockets(SOCKET keep)
    {
        for (SOCKET s : m_ExtraSocks)
        {
            if (s != keep) closesocket(s);
        }
        m_ExtraSocks.clear();
    }

    void OsmiumTransport::CloseExtraV6Sockets(SOCKET keep)
    {
        for (const auto& bv : m_ExtraV6Socks)
        {
            if (bv.sock != INVALID_SOCKET && bv.sock != keep) closesocket(bv.sock);
        }
        m_ExtraV6Socks.clear();
    }

    void OsmiumTransport::ConfigureUdpSocket(SOCKET sock)
    {
        int rcvBuf = 4 * 1024 * 1024;
        int sndBuf = 512 * 1024;
        setsockopt(sock, SOL_SOCKET, SO_RCVBUF, reinterpret_cast<const char*>(&rcvBuf), sizeof(rcvBuf));
        setsockopt(sock, SOL_SOCKET, SO_SNDBUF, reinterpret_cast<const char*>(&sndBuf), sizeof(sndBuf));
        BOOL newBehavior = FALSE;
        DWORD bytesReturned = 0;
        WSAIoctl(sock, SIO_UDP_CONNRESET, &newBehavior, sizeof(newBehavior), nullptr, 0, &bytesReturned,
                 nullptr, nullptr);
    }

    bool OsmiumTransport::BindIpv4Socket(uint32_t localAddress)
    {
        m_Sock4 = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (m_Sock4 == INVALID_SOCKET)
        {
            OSM_LOG_ERROR("Failed to create IPv4 UDP socket: %d", WSAGetLastError());
            return false;
        }

        ConfigureUdpSocket(m_Sock4);

        sockaddr_in bindAddr4{};
        bindAddr4.sin_family = AF_INET;
        bindAddr4.sin_addr.s_addr = htonl(localAddress);
        bindAddr4.sin_port = 0;
        if (bind(m_Sock4, reinterpret_cast<const sockaddr*>(&bindAddr4), sizeof(bindAddr4)) == SOCKET_ERROR)
        {
            OSM_LOG_ERROR("Failed to bind IPv4 UDP socket: %d", WSAGetLastError());
            Close();
            return false;
        }

        int addrLen4 = sizeof(bindAddr4);
        if (getsockname(m_Sock4, reinterpret_cast<sockaddr*>(&bindAddr4), &addrLen4) != 0)
        {
            Close();
            return false;
        }
        m_LocalPort4 = ntohs(bindAddr4.sin_port);
        m_ActiveLocalPort.store(m_LocalPort4);
        if (localAddress != INADDR_ANY)
        {
            sockaddr_storage endpoint{};
            memcpy(&endpoint, &bindAddr4, sizeof(bindAddr4));
            m_LocalEndpointStr = SockAddrToString(endpoint);
        }
        return true;
    }

    bool OsmiumTransport::InitializeLan(uint32_t localAddress, uint16_t& outPort)
    {
        const auto cls = natpunch::ClassifyIPv4(localAddress);
        if ((cls != natpunch::IPv4Class::Lan && cls != natpunch::IPv4Class::SharedCgnat) || !BindIpv4Socket(localAddress))
            return false;
        m_LanOnly = true;
        outPort = m_LocalPort4;
        return true;
    }

    bool OsmiumTransport::ConnectLanPeer(uint32_t peerAddress, uint16_t peerPort, proto::PeerRole role,
                                         const uint8_t key[32], bool isVirtualLan)
    {
        const auto peerCls = natpunch::ClassifyIPv4(peerAddress);
        if (!m_LanOnly || m_Sock4 == INVALID_SOCKET || m_Connected.load() || peerPort == 0 ||
            (peerCls != natpunch::IPv4Class::Lan && peerCls != natpunch::IPv4Class::SharedCgnat)) return false;

        sockaddr_in peer{};
        peer.sin_family = AF_INET;
        peer.sin_addr.s_addr = htonl(peerAddress);
        peer.sin_port = htons(peerPort);
        if (connect(m_Sock4, reinterpret_cast<const sockaddr*>(&peer), sizeof(peer)) != 0) return false;
        u_long nonBlocking = 1;
        if (ioctlsocket(m_Sock4, FIONBIO, &nonBlocking) != 0) return false;

        m_LocalRole = role;
        if (!SetSessionKey(key)) return false;
        {
            std::lock_guard<std::mutex> lock(m_PeerAddrMutex);
            memcpy(&m_PeerDirectAddr, &peer, sizeof(peer));
            m_PeerDirectAddrLen = sizeof(peer);
        }
        m_ActiveSock.store(m_Sock4, std::memory_order_release);
        m_UdpConnected.store(true, std::memory_order_release);
        m_LastAuthRxMs.store(NowMillis(), std::memory_order_relaxed);
        // Virtual LANs (EasyTier/Tailscale/ZeroTier) often traverse WAN P2P or relays;
        // use P2pIPv4 media policy (WAN pacing, FEC, bitrate floor & profile) instead of
        // assuming gigabit physical switch headroom, while keeping LAN pairing/encryption.
        m_Route.store(static_cast<int32_t>(isVirtualLan ? TransportRoute::P2pIPv4 : TransportRoute::LanIPv4));
        m_Connected.store(true, std::memory_order_release);
        if (role == proto::PeerRole::Host)
        {
            proto::PingPongPayload ping{};
            SendEncrypted(proto::AppPacketType::Ping, &ping, sizeof(ping));
        }
        return true;
    }

    bool OsmiumTransport::InitializeAndProbeStun(
        const char* stunHost,
        uint16_t stunPort,
        std::string& outCandidatesJson,
        bool probePublic,
        bool ipv4Only)
    {
        if (!BindIpv4Socket(INADDR_ANY)) return false;

        if (m_EnableIPv6Direct && !ipv4Only) m_Sock6 = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
        if (m_Sock6 != INVALID_SOCKET)
        {
            DWORD v6Only = 1;
            setsockopt(m_Sock6, IPPROTO_IPV6, IPV6_V6ONLY, reinterpret_cast<const char*>(&v6Only), sizeof(v6Only));
            ConfigureUdpSocket(m_Sock6);

            sockaddr_in6 bindAddr6{};
            bindAddr6.sin6_family = AF_INET6;
            bindAddr6.sin6_addr = in6addr_any;
            bindAddr6.sin6_port = 0;
            if (bind(m_Sock6, reinterpret_cast<const sockaddr*>(&bindAddr6), sizeof(bindAddr6)) == SOCKET_ERROR)
            {
                closesocket(m_Sock6);
                m_Sock6 = INVALID_SOCKET;
            }
            else
            {
                int addrLen6 = sizeof(bindAddr6);
                m_LocalPort6 = getsockname(m_Sock6, reinterpret_cast<sockaddr*>(&bindAddr6), &addrLen6) == 0
                    ? ntohs(bindAddr6.sin6_port) : 0;
            }
        }

        std::vector<CandidateEndpoint> primaryLan4;
        std::vector<CandidateEndpoint> otherLan4;
        std::vector<CandidateEndpoint> directPub4;
        std::vector<CandidateEndpoint> pub6List;
        std::vector<CandidateEndpoint> vpnList;
        std::vector<CandidateEndpoint> virtLan4;
        m_LocalLanIps.clear();
        m_LocalPublicIps.clear();
        m_SelectedAdapterSubnets.clear();
        m_IPv6OnLinkNetworks.clear();
        m_HasPublicV6 = false;
        CloseExtraV6Sockets();
        uint32_t primaryLanIpHost = 0;
        uint32_t primaryGatewayIpHost = 0;

        const auto& netPrefs = GetNetworkPreferences();
        const int32_t adapterPolicy = netPrefs.adapterPolicy.load(std::memory_order_relaxed);
        const std::string preferredAdapterId = netPrefs.GetPreferredAdapterId();
        const bool hasAdapterFilter = (adapterPolicy != 0) && !preferredAdapterId.empty();
        m_SelectedAdapterPolicy = hasAdapterFilter ? adapterPolicy : 0;
        m_SelectedAdapterMatched = false;
        m_SelectedAdapterIsVirtual = false;
        m_SelectedIfIndex4 = 0;
        m_SelectedIfIndex6 = 0;
        bool selectedHasPublicIpv4 = false;
        bool selectedHasGateway = false;

        auto appendUnique = [](std::vector<CandidateEndpoint>& dst, const CandidateEndpoint& ep)
        {
            for (const auto& existing : dst)
            {
                if (IsSameAddr(existing.addr, ep.addr)) return false;
            }
            dst.push_back(ep);
            return true;
        };

        ULONG adapterBufLen = 32768;
        std::vector<uint8_t> adapterBuf(adapterBufLen);
        auto* addresses = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(adapterBuf.data());
        ULONG gaaFlags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
            GAA_FLAG_SKIP_DNS_SERVER | GAA_FLAG_INCLUDE_GATEWAYS;
        ULONG ret = GetAdaptersAddresses(AF_UNSPEC, gaaFlags, nullptr, addresses, &adapterBufLen);
        if (ret == ERROR_BUFFER_OVERFLOW)
        {
            adapterBuf.resize(adapterBufLen);
            addresses = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(adapterBuf.data());
            ret = GetAdaptersAddresses(AF_UNSPEC, gaaFlags, nullptr, addresses, &adapterBufLen);
        }

        if (ret == NO_ERROR)
        {
            PMIB_IPFORWARD_TABLE2 routeTable = nullptr;
            if (m_Sock6 != INVALID_SOCKET && GetIpForwardTable2(AF_INET6, &routeTable) != NO_ERROR)
                routeTable = nullptr;
            const std::unique_ptr<MIB_IPFORWARD_TABLE2, decltype(&FreeMibTable)> ipv6Routes(routeTable, FreeMibTable);
            for (auto* cur = addresses; cur != nullptr; cur = cur->Next)
            {
                if (cur->OperStatus != IfOperStatusUp) continue;
                if (cur->IfType == IF_TYPE_SOFTWARE_LOOPBACK) continue;
                if (IsWindowsLocalProxyAdapter(cur)) continue;
                const bool isSelectedAdapter = hasAdapterFilter && cur->AdapterName != nullptr &&
                    _stricmp(cur->AdapterName, preferredAdapterId.c_str()) == 0;
                if (hasAdapterFilter && adapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::OnlySelected) &&
                    !isSelectedAdapter)
                {
                    continue;
                }
                const bool isVirtualMesh = IsWindowsVirtualMeshAdapter(cur);
                const bool isHypervisor = !isVirtualMesh && IsWindowsHypervisorAdapter(cur);
                if (isSelectedAdapter)
                {
                    m_SelectedAdapterMatched = true;
                    m_SelectedAdapterIsVirtual = isVirtualMesh;
                    m_SelectedIfIndex4 = cur->IfIndex;
                    m_SelectedIfIndex6 = cur->Ipv6IfIndex;
                    selectedHasGateway = (cur->FirstGatewayAddress != nullptr);
                }
                if (ipv6Routes && !isVirtualMesh && !isHypervisor)
                {
                    for (ULONG i = 0; i < ipv6Routes->NumEntries; ++i)
                    {
                        const auto& route = ipv6Routes->Table[i];
                        if (route.InterfaceLuid.Value != cur->Luid.Value || route.ValidLifetime == 0 ||
                            !IN6_IS_ADDR_UNSPECIFIED(&route.NextHop.Ipv6.sin6_addr)) continue;
                        const auto& destination = route.DestinationPrefix;
                        natpunch::AddIPv6OnLinkNetwork(m_IPv6OnLinkNetworks, destination.Prefix.Ipv6.sin6_addr.u.Byte,
                                                     destination.PrefixLength);
                    }
                }
                const bool hasGateway = (cur->FirstGatewayAddress != nullptr);
                uint32_t ifaceGateway4 = 0;
                for (auto* gw = cur->FirstGatewayAddress; gw != nullptr; gw = gw->Next)
                {
                    if (gw->Address.lpSockaddr && gw->Address.lpSockaddr->sa_family == AF_INET)
                    {
                        uint32_t gwHost =
                            ntohl(reinterpret_cast<sockaddr_in*>(gw->Address.lpSockaddr)->sin_addr.s_addr);
                        if (natpunch::ClassifyIPv4(gwHost) == natpunch::IPv4Class::Lan)
                        {
                            ifaceGateway4 = gwHost;
                            break;
                        }
                    }
                }
                int ifaceTempV6Count = 0;
                int ifaceStableV6Count = 0;

                for (auto* ua = cur->FirstUnicastAddress; ua != nullptr; ua = ua->Next)
                {
                    if (!ua->Address.lpSockaddr) continue;

                    if (ua->Address.lpSockaddr->sa_family == AF_INET)
                    {
                        auto* sa = reinterpret_cast<sockaddr_in*>(ua->Address.lpSockaddr);
                        uint32_t ipHost = ntohl(sa->sin_addr.s_addr);
                        if (isSelectedAdapter)
                        {
                            const uint8_t prefixLen = ua->OnLinkPrefixLength;
                            const uint32_t mask = (prefixLen == 0) ? 0U
                                : (prefixLen >= 32 ? 0xFFFFFFFFU : (~0U << (32U - prefixLen)));
                            if (mask != 0)
                            {
                                m_SelectedAdapterSubnets.emplace_back(ipHost & mask, mask);
                            }
                            if (natpunch::ClassifyIPv4(ipHost) == natpunch::IPv4Class::Public)
                            {
                                selectedHasPublicIpv4 = true;
                            }
                        }
                        const char* candType = nullptr;
                        int candTier = 0;
                        if (!natpunch::ClassifyLocalIPv4Candidate(ipHost, isVirtualMesh, candType, candTier)) continue;

                        CandidateEndpoint ep;
                        memcpy(&ep.addr, sa, sizeof(sockaddr_in));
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
                            if (appendUnique(directPub4, ep))
                            {
                                m_LocalPublicIps.push_back(ipHost);
                            }
                        }
                        else if (isHypervisor)
                        {
                            if (virtLan4.size() < 2) appendUnique(virtLan4, ep);
                        }
                        else if (hasGateway)
                        {
                            if (appendUnique(primaryLan4, ep))
                            {
                                m_LocalLanIps.push_back(ipHost);
                                if (primaryLanIpHost == 0)
                                {
                                    primaryLanIpHost = ipHost;
                                    primaryGatewayIpHost = ifaceGateway4;
                                }
                            }
                        }
                        else
                        {
                            if (appendUnique(otherLan4, ep))
                            {
                                m_LocalLanIps.push_back(ipHost);
                            }
                        }
                    }
                    else if (ua->Address.lpSockaddr->sa_family == AF_INET6 && m_Sock6 != INVALID_SOCKET)
                    {
                        if (isHypervisor) continue;
                        if (!isVirtualMesh &&
                            (ua->DadState != IpDadStatePreferred || ua->ValidLifetime == 0 || ua->PreferredLifetime ==
                                0))
                        {
                            continue;
                        }
                        auto* sa6 = reinterpret_cast<sockaddr_in6*>(ua->Address.lpSockaddr);
                        if (!ipv6Routes && !isVirtualMesh)
                        {
                            natpunch::AddIPv6OnLinkNetwork(m_IPv6OnLinkNetworks, sa6->sin6_addr.u.Byte,
                                                         ua->OnLinkPrefixLength);
                        }
                        const char* candType = nullptr;
                        int candTier = 0;
                        if (!natpunch::ClassifyLocalIPv6Candidate(sa6->sin6_addr.u.Byte, isVirtualMesh, candType,
                                                                  candTier))
                        {
                            continue;
                        }
                        if (candTier == 2)
                        {
                            if (!m_BackgroundProbe && (pub6List.size() >= natpunch::kMaxPublicIPv6Candidates ||
                                natpunch::ContainsPublicIPv6Address(pub6List, *sa6))) continue;
                            const bool isTemp = (ua->SuffixOrigin == IpSuffixOriginRandom);
                            if (isTemp)
                            {
                                if (ifaceTempV6Count >= 1) continue;
                                ++ifaceTempV6Count;
                            }
                            else
                            {
                                if (ifaceStableV6Count >= 1) continue;
                                ++ifaceStableV6Count;
                            }
                        }

                        uint16_t v6CandPort = m_LocalPort6;
                        if (!m_BackgroundProbe && candTier == 2 && m_ExtraV6Socks.size() < 3)
                        {
                            SOCKET sv6 = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
                            if (sv6 != INVALID_SOCKET)
                            {
                                DWORD v6Only = 1;
                                setsockopt(sv6, IPPROTO_IPV6, IPV6_V6ONLY, reinterpret_cast<const char*>(&v6Only),
                                           sizeof(v6Only));
                                ConfigureUdpSocket(sv6);
                                sockaddr_in6 bindExact{};
                                bindExact.sin6_family = AF_INET6;
                                bindExact.sin6_addr = sa6->sin6_addr;
                                bindExact.sin6_port = 0;
                                if (bind(sv6, reinterpret_cast<const sockaddr*>(&bindExact), sizeof(bindExact)) == 0)
                                {
                                    int bl = sizeof(bindExact);
                                    if (getsockname(sv6, reinterpret_cast<sockaddr*>(&bindExact), &bl) == 0 &&
                                        ntohs(bindExact.sin6_port) > 0)
                                    {
                                        u_long nb6 = 1;
                                        ioctlsocket(sv6, FIONBIO, &nb6);
                                        v6CandPort = ntohs(bindExact.sin6_port);
                                        m_ExtraV6Socks.push_back(BoundV6Socket{sv6, v6CandPort});
                                    }
                                    else
                                    {
                                        closesocket(sv6);
                                    }
                                }
                                else
                                {
                                    closesocket(sv6);
                                }
                            }
                        }

                        CandidateEndpoint ep;
                        sockaddr_in6 clean6{};
                        clean6.sin6_family = AF_INET6;
                        clean6.sin6_addr = sa6->sin6_addr;
                        clean6.sin6_port = htons(v6CandPort);
                        memcpy(&ep.addr, &clean6, sizeof(sockaddr_in6));
                        ep.addrLen = sizeof(sockaddr_in6);
                        ep.type = candType;
                        ep.tier = candTier;
                        if (candTier == 4)
                        {
                            appendUnique(vpnList, ep);
                        }
                        else if (appendUnique(pub6List, ep))
                        {
                            m_HasPublicV6 = true;
                        }
                    }
                }
            }
        }


        const bool onlySelectedPolicy =
            m_SelectedAdapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::OnlySelected);
        const bool onlySelectedActive = onlySelectedPolicy && m_SelectedAdapterMatched;
        if (onlySelectedPolicy && !m_SelectedAdapterMatched)
        {
            OSM_LOG_WARN("Network adapter policy=OnlySelected (%s): adapter not found or offline; failing closed",
                         preferredAdapterId.c_str());
            if (m_Sock6 != INVALID_SOCKET)
            {
                closesocket(m_Sock6);
                m_Sock6 = INVALID_SOCKET;
            }
        }
        else if (onlySelectedActive)
        {
            if (m_SelectedIfIndex4 > 0 && m_Sock4 != INVALID_SOCKET)
            {
                const DWORD ifIdxNet = htonl(m_SelectedIfIndex4);
                setsockopt(m_Sock4, IPPROTO_IP, IP_UNICAST_IF,
                           reinterpret_cast<const char*>(&ifIdxNet), sizeof(ifIdxNet));
            }
            if (m_Sock6 != INVALID_SOCKET)
            {
                if (m_SelectedIfIndex6 > 0)
                {
                    // Windows IPV6_UNICAST_IF uses host byte order (unlike IP_UNICAST_IF which uses network byte order).
                    const DWORD ifIdx6 = m_SelectedIfIndex6;
                    setsockopt(m_Sock6, IPPROTO_IPV6, IPV6_UNICAST_IF,
                               reinterpret_cast<const char*>(&ifIdx6), sizeof(ifIdx6));
                }
                else
                {
                    closesocket(m_Sock6);
                    m_Sock6 = INVALID_SOCKET;
                }
            }
            OSM_LOG_INFO("Network adapter policy=OnlySelected (%s): bound egress if4=%lu if6=%lu (virtual=%d gw=%d)",
                         preferredAdapterId.c_str(), static_cast<unsigned long>(m_SelectedIfIndex4),
                         static_cast<unsigned long>(m_SelectedIfIndex6),
                         m_SelectedAdapterIsVirtual ? 1 : 0, selectedHasGateway ? 1 : 0);
        }
        const bool allowPublicProbe = probePublic &&
            (!onlySelectedPolicy ||
             (onlySelectedActive && !m_SelectedAdapterIsVirtual && (selectedHasPublicIpv4 || selectedHasGateway)));

        portmap::PortMapResult upnpResult;
        std::thread upnpThread;
        const uint64_t startedDiscovery = NowMillis();
        const bool mapPort = !m_BackgroundProbe && allowPublicProbe && primaryLanIpHost != 0 && m_LocalPort4 > 0;
        const bool dualStack = mapPort && primaryGatewayIpHost != 0 && !pub6List.empty();
        std::array<uint8_t, 16> v6Network{};
        bool recentMiss = false;
        uint64_t mappingMs = 0;
        if (dualStack)
        {
            const auto& ip = reinterpret_cast<const sockaddr_in6*>(&pub6List.front().addr)->sin6_addr;
            std::memcpy(v6Network.data(), &ip, v6Network.size());
            std::lock_guard lock(g_GatewayMissMutex);
            recentMiss = g_GatewayMiss.Matches(primaryLanIpHost, primaryGatewayIpHost, v6Network, startedDiscovery);
        }
        if (mapPort && !recentMiss)
        {
            const uint16_t localP4 = m_LocalPort4;
            upnpThread = std::thread([&upnpResult, &mappingMs, primaryLanIpHost, primaryGatewayIpHost, localP4]()
            {
                const auto started = NowMillis();
                upnpResult = portmap::TryMapUdp(primaryLanIpHost, primaryGatewayIpHost, localP4, 3600, 220);
                mappingMs = NowMillis() - started;
            });
        }

        std::vector<CandidateEndpoint> stunCandidates;
        if (allowPublicProbe) ProbeStun(stunHost, stunPort, stunCandidates);
        const uint64_t stunDone = NowMillis();
        if (upnpThread.joinable()) upnpThread.join();
        if (dualStack && !recentMiss)
        {
            std::lock_guard lock(g_GatewayMissMutex);
            if (!upnpResult.mapped && mappingMs >= 130 && m_LocalNat.kind == natpunch::NatKind::SymHard)
                g_GatewayMiss = {primaryLanIpHost, primaryGatewayIpHost, v6Network, NowMillis() + 45000};
            else if (upnpResult.mapped)
                g_GatewayMiss = {};
        }
        if (probePublic && !m_BackgroundProbe)
            OSM_LOG_INFO("Candidate discovery stunMs=%llu gatewayMs=%llu gatewayWaitMs=%llu recentGatewayMiss=%d",
                         stunDone - startedDiscovery, mappingMs, NowMillis() - stunDone, recentMiss ? 1 : 0);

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
                memcpy(&pubEp.addr, &pubSa, sizeof(sockaddr_in));
                pubEp.addrLen = sizeof(sockaddr_in);
                pubEp.type = "pub4";
                pubEp.tier = 3;
                appendUnique(directPub4, pubEp);
                if (std::find(m_LocalPublicIps.begin(), m_LocalPublicIps.end(), upnpResult.externalIpHost) ==
                    m_LocalPublicIps.end())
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
                OSM_LOG_INFO("%s mapped UDP %u -> %s (promoted local NAT to FullCone)",
                             upnpResult.viaNatPmp ? "NAT-PMP" : "UPnP IGD",
                             m_LocalPort4, SockAddrToString(pubEp.addr).c_str());
            }
            else
            {
                OSM_LOG_INFO("%s mapped inner router UDP %u -> extPort=%u (outer NAT preserved as %s)",
                             upnpResult.viaNatPmp ? "NAT-PMP" : "UPnP IGD",
                             m_LocalPort4, upnpResult.externalPort, natpunch::NatKindName(m_LocalNat.kind));
            }
        }


        std::vector<CandidateEndpoint> candidates;
        for (const auto& c : primaryLan4) appendUnique(candidates, c);
        for (const auto& c : otherLan4) appendUnique(candidates, c);
        for (const auto& c : directPub4) appendUnique(candidates, c);
        for (const auto& c : stunCandidates) appendUnique(candidates, c);
        for (const auto& c : pub6List) appendUnique(candidates, c);
        for (const auto& c : vpnList) appendUnique(candidates, c);

        {
            CandidateEndpoint loopback;
            sockaddr_in lb4{};
            lb4.sin_family = AF_INET;
            inet_pton(AF_INET, "127.0.0.1", &lb4.sin_addr);
            lb4.sin_port = htons(m_LocalPort4);
            memcpy(&loopback.addr, &lb4, sizeof(sockaddr_in));
            loopback.addrLen = sizeof(sockaddr_in);
            loopback.type = "loopback";
            loopback.tier = 1;
            appendUnique(candidates, loopback);
        }
        for (const auto& c : virtLan4) appendUnique(candidates, c);

        const auto v6Alternates = natpunch::AppendIPv6Fallbacks<sockaddr_in6>(
            candidates, m_EnableIPv6Direct && !m_BackgroundProbe && m_Sock6 != INVALID_SOCKET, htons(m_LocalPort6));
        m_AdvertisedV6.clear();
        for (const auto& candidate : pub6List)
        {
            sockaddr_in6 local{};
            if (natpunch::ReadPublicIPv6(candidate, local))
                m_AdvertisedV6.push_back(local.sin6_addr);
        }
        outCandidatesJson = BuildCandidatesJson(candidates);
        {
            std::string lan4Str, pub6Str, srflxStr, vpn4Str, lbStr;
            for (const auto& c : candidates)
            {
                std::string s = SockAddrToString(c.addr);
                if (c.type == "lan4" && lan4Str.empty()) lan4Str = s;
                else if (c.type == "pub6" && pub6Str.empty()) pub6Str = s;
                else if ((c.type == "srflx" || c.type == "pub4") && srflxStr.empty()) srflxStr = s;
                else if ((c.type == "vpn4" || c.type == "vpn6") && vpn4Str.empty()) vpn4Str = s;
                else if (c.type == "loopback" && lbStr.empty()) lbStr = s;
            }
            std::lock_guard<std::mutex> sl(m_StatsMutex);
            m_LocalEndpointStr = !lan4Str.empty()
                                     ? lan4Str
                                     : (!pub6Str.empty()
                                            ? pub6Str
                                            : (!srflxStr.empty() ? srflxStr : (!vpn4Str.empty() ? vpn4Str : lbStr)));
        }
        OSM_LOG_INFO("Direct UDP transport bound (v4=%u, v6=%u, hasPubV6=%d, v6Alternates=%zu), candidates=%s",
                     m_LocalPort4, m_LocalPort6, m_HasPublicV6 ? 1 : 0, v6Alternates, outCandidatesJson.c_str());
        return true;
    }

    void OsmiumTransport::ProbeStun(const char* stunHost, uint16_t stunPort,
                                    std::vector<CandidateEndpoint>& candidates)
    {
        std::vector<StunProbeTarget> stunTargets;
        auto addStunTarget = [&](const char* h, uint16_t p, bool tryBoth)
        {
            if (!h || !*h || p == 0) return;
            for (const auto& t : stunTargets)
            {
                if (_stricmp(t.host.c_str(), h) == 0 && t.port == p) return;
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

        ResolveStunTargets(stunTargets);
        const auto resolved = std::count_if(stunTargets.begin(), stunTargets.end(),
                                             [](const StunProbeTarget& target) { return target.resolved; });
        if (!resolved)
        {
            OSM_LOG_WARN("STUN: no resolved IPv4 targets (%zu configured)", stunTargets.size());
            return;
        }
        const bool onlySelectedLocked =
            m_SelectedAdapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::OnlySelected) &&
            m_SelectedAdapterMatched;
        if (m_BypassLocalProxy && !onlySelectedLocked)
        {
            const auto wan = std::find_if(stunTargets.begin(), stunTargets.end(), [](const StunProbeTarget& t)
            {
                return t.resolved && natpunch::ClassifyIPv4(ntohl(t.addr4.sin_addr.s_addr)) ==
                    natpunch::IPv4Class::Public;
            });
            if (wan != stunTargets.end() && UsesLocalProxyRoute(wan->addr4))
            {
                uint32_t index = 0, source = 0;
                if (ResolveRelayProbeIpv4Route(wan->addr4.sin_addr.s_addr, index, source) &&
                    SetOutboundInterface(m_Sock4, index))
                {
                    m_ProbeInterface = index;
                    m_ProbeInterfaceApplied = true;
                    // Synthetic proxy DNS addresses are not usable on the physical route.
                    for (auto& target : stunTargets)
                    {
                        if (target.resolved && natpunch::ClassifyIPv4(ntohl(target.addr4.sin_addr.s_addr)) ==
                            natpunch::IPv4Class::Invalid)
                            target.resolved = false;
                    }
                }
                else
                {
                    OSM_LOG_WARN("STUN: local proxy route detected, no usable physical interface");
                }
            }
        }

        uint8_t osmReq[16]{};
        const uint64_t reqId = NowMicros();
        memcpy(osmReq, proto::kMagic, 4);
        osmReq[4] = 1;
        osmReq[5] = static_cast<uint8_t>(proto::WireMsgType::StunReq);
        memcpy(osmReq + 8, &reqId, 8);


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
            memcpy(outBuf.data() + 8, &reqId, 8);
            outBuf[16] = targetIdx;
            outBuf[17] = probeKind;
            outBuf[18] = m_NoncePrefix[0];
            outBuf[19] = m_NoncePrefix[1];
            if (hasChangeReq)
            {
                outBuf[20] = 0x00;
                outBuf[21] = 0x03;
                outBuf[22] = 0x00;
                outBuf[23] = 0x04;
                outBuf[27] = (probeKind == 2) ? 0x06 : 0x02;
            }
        };

        auto parseMappedFromStunPacket = [&](const uint8_t* resp, int n, uint16_t& outPort,
                                             uint8_t outIp[4], int& outTargetIdx, uint8_t& outProbeKind) -> bool
        {
            outPort = 0;
            outTargetIdx = -1;
            outProbeKind = 0;
            if (n >= 24 && memcmp(resp, proto::kMagic, 4) == 0 &&
                resp[5] == static_cast<uint8_t>(proto::WireMsgType::StunResp) &&
                memcmp(resp + 8, &reqId, 8) == 0)
            {
                outPort = ReadBE16(resp + 20);
                memcpy(outIp, resp + 16, 4);
                return outPort > 0;
            }
            if (n >= 20 && resp[0] == 0x01 && resp[1] == 0x01 &&
                resp[4] == 0x21 && resp[5] == 0x12 && resp[6] == 0xA4 && resp[7] == 0x42 &&
                memcmp(resp + 8, &reqId, 8) == 0 &&
                resp[18] == m_NoncePrefix[0] && resp[19] == m_NoncePrefix[1])
            {
                outTargetIdx = static_cast<int>(resp[16]);
                outProbeKind = resp[17];
                uint16_t attrTotalLen = ReadBE16(resp + 2);
                int pos = 20;
                int limit = (std::min)(n, 20 + static_cast<int>(attrTotalLen));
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
                    else if (attrType == 0x0001 && attrLen >= 8 && val[1] == 0x01 && outPort == 0)
                    {
                        outPort = ReadBE16(val + 2);
                        memcpy(outIp, val + 4, 4);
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

        auto sendStunTo = [&](size_t idx, uint8_t probeKind = 0)
        {
            if (idx >= stunTargets.size() || !stunTargets[idx].resolved) return;
            auto& target = stunTargets[idx];
            if (probeKind == 0 && target.sendSeq < 0) target.sendSeq = nextSendSeq++;
            sockaddr_storage stunSs{};
            memcpy(&stunSs, &target.addr4, sizeof(sockaddr_in));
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
                uint64_t remMs = waitDeadlineMs - nowMs;

                fd_set rfds;
                FD_ZERO(&rfds);
                FD_SET(m_Sock4, &rfds);
                timeval tv{};
                tv.tv_sec = static_cast<long>(remMs / 1000);
                tv.tv_usec = static_cast<long>((remMs % 1000) * 1000);
                int sel = select(0, &rfds, nullptr, nullptr, &tv);
                if (sel <= 0) break;

                uint8_t resp[256]{};
                sockaddr_in from{};
                int fromLen = sizeof(from);
                int n = recvfrom(m_Sock4, reinterpret_cast<char*>(resp), sizeof(resp), 0,
                                 reinterpret_cast<sockaddr*>(&from), &fromLen);
                if (n <= 0) continue;

                uint16_t mappedPort = 0;
                uint8_t mappedIpBytes[4]{};
                int targetIdx = -1;
                uint8_t probeKind = 0;
                if (!parseMappedFromStunPacket(resp, n, mappedPort, mappedIpBytes, targetIdx, probeKind)) continue;

                const StunProbeTarget* source = nullptr;
                if (targetIdx >= 0)
                {
                    if (static_cast<size_t>(targetIdx) >= stunTargets.size() ||
                        stunTargets[targetIdx].sendSeq < 0)
                        continue;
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
                memcpy(&mapped4.sin_addr, mappedIpBytes, 4);
                mapped4.sin_port = htons(mappedPort);
                const uint32_t mappedHostIp = ntohl(mapped4.sin_addr.s_addr);
                if (!natpunch::IsValidStunMappedIPv4(mappedHostIp)) continue;

                natpunch::StunObservation ob;
                ob.serverIp = ntohl(source->addr4.sin_addr.s_addr);
                ob.serverPort = source->port;
                ob.mappedIp = mappedHostIp;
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


        const auto schedule = natpunch::PlanStun(NowMillis(), m_BackgroundProbe,
            m_HasPublicV6 || !m_LocalPublicIps.empty());
        const uint64_t deadline = schedule.deadlineMs;
        size_t wave0Sent = 0;
        for (size_t i = 0; i < stunTargets.size() && wave0Sent < 4; ++i)
        {
            if (!stunTargets[i].resolved) continue;
            sendStunTo(i, 0);
            ++wave0Sent;
        }
        waitStunReply(schedule.fallbackMs, wave0Sent, true);


        if (natObs.size() < 3 &&
            !(natObs.size() >= 2 && natpunch::ClassifyNat(natObs).kind == natpunch::NatKind::Cone) &&
            NowMillis() < deadline)
        {
            for (size_t i = 0; i < stunTargets.size(); ++i)
            {
                if (!stunTargets[i].resolved) continue;
                const bool answered = std::any_of(natObs.begin(), natObs.end(),
                                                  [&](const natpunch::StunObservation& o)
                                                  {
                                                      return o.sendSeq == stunTargets[i].sendSeq;
                                                  });
                if (!answered) sendStunTo(i, 0);
            }
            const auto sent = static_cast<size_t>(nextSendSeq);
            const auto initialDeadline = sent >= 3 && natObs.empty() ? schedule.quietMs : deadline;
            // Match the first wave's sample budget instead of waiting for every
            // fallback server. Keep collecting if several public exits were seen.
            const auto required = (std::min<size_t>)(sent, 3);
            waitStunReply(initialDeadline, required, true);
            if (initialDeadline < deadline && !natObs.empty())
                waitStunReply(deadline, required, true);
            if (natObs.size() >= 3 && natpunch::ClassifyNat(natObs).multipleExits)
                waitStunReply(deadline, sent, true);
        }

        OSM_LOG_INFO("STUN: resolved=%d targets=%d replies=%zu interface=%u elapsed=%llums",
                     static_cast<int>(resolved), nextSendSeq, natObs.size(), m_ProbeInterface,
                     (NowMicros() - reqId) / 1000);
        if (natObs.empty())
        {
            // A stale answer after a network change must not poison subsequent sessions.
            std::lock_guard<std::mutex> lock(g_StunDnsCacheMutex);
            for (const auto& target : stunTargets)
            {
                const auto cached = g_StunDnsCache.find(target.host);
                if (target.sendSeq >= 0 && cached != g_StunDnsCache.end() &&
                    cached->second.addr.s_addr == target.addr4.sin_addr.s_addr)
                    g_StunDnsCache.erase(cached);
            }
            return;
        }
        m_StunKeepaliveAddr = responsiveServers.front();
        m_HasStunKeepaliveAddr = true;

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
                const uint32_t boundIf4 =
                    (m_SelectedAdapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::OnlySelected) &&
                     m_SelectedAdapterMatched && m_SelectedIfIndex4 > 0)
                        ? static_cast<uint32_t>(m_SelectedIfIndex4)
                        : m_ProbeInterface;
                SOCKET extraSock = OpenExtraPunchSocket(boundIf4);
                if (extraSock != INVALID_SOCKET)
                {
                    sockaddr_in exLocal{};
                    int exLocalLen = sizeof(exLocal);
                    if (getsockname(extraSock, reinterpret_cast<sockaddr*>(&exLocal), &exLocalLen) == 0)
                    {
                        extraLocalPort = ntohs(exLocal.sin_port);
                    }
                    std::vector<uint8_t> extraReq;
                    buildRfcRequest(0xFE, 0, extraReq);
                    sockaddr_storage ss{};
                    memcpy(&ss, &probeSrv, sizeof(sockaddr_in));
                    RawSendTo(extraSock, ss, sizeof(sockaddr_in), extraReq.data(), extraReq.size());

                    const uint64_t exDeadline = NowMillis() + 180ULL;
                    for (;;)
                    {
                        const uint64_t now = NowMillis();
                        if (now >= exDeadline) break;
                        const uint64_t rem = exDeadline - now;
                        fd_set rfds;
                        FD_ZERO(&rfds);
                        FD_SET(extraSock, &rfds);
                        timeval tv{0, static_cast<long>(rem * 1000)};
                        if (select(0, &rfds, nullptr, nullptr, &tv) <= 0) break;
                        uint8_t resp[256]{};
                        sockaddr_in from{};
                        int fromLen = sizeof(from);
                        int n = recvfrom(extraSock, reinterpret_cast<char*>(resp), sizeof(resp), 0,
                                         reinterpret_cast<sockaddr*>(&from), &fromLen);
                        if (n <= 0 || from.sin_addr.s_addr != probeSrv.sin_addr.s_addr ||
                            from.sin_port != probeSrv.sin_port)
                            continue;
                        uint16_t mp = 0;
                        uint8_t mip[4]{};
                        int tidx = -1;
                        uint8_t pkind = 0;
                        if (parseMappedFromStunPacket(resp, n, mp, mip, tidx, pkind) && tidx == 0xFE && pkind == 0)
                        {
                            sockaddr_in m4{};
                            memcpy(&m4.sin_addr, mip, 4);
                            if (ntohl(m4.sin_addr.s_addr) == prelim.publicIp)
                            {
                                extraBindPort = mp;
                            }
                            break;
                        }
                    }
                    closesocket(extraSock);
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
                                                  [&](const natpunch::StunObservation& o)
                                                  {
                                                      return o.sendSeq == stunTargets[i].sendSeq;
                                                  });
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
            memcpy(&srflx.addr, &mapped4, sizeof(sockaddr_in));
            srflx.addrLen = sizeof(sockaddr_in);
            srflx.type = "srflx";
            srflx.tier = 3;
            for (const auto& c : candidates)
            {
                if (IsSameAddr(c.addr, srflx.addr)) return false;
            }
            candidates.push_back(srflx);
            if (std::find(m_LocalPublicIps.begin(), m_LocalPublicIps.end(), hostIp) == m_LocalPublicIps.end())
            {
                m_LocalPublicIps.push_back(hostIp);
            }
            OSM_LOG_INFO("STUN reflexive IPv4 endpoint discovered -> %s", SockAddrToString(srflx.addr).c_str());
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
        if (primarySrflxPort == 0 && !natObs.empty())
        {
            primarySrflxPort = natObs.front().mappedPort;
        }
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
            memcpy(&natCand.addr, &nat4, sizeof(sockaddr_in));
            natCand.addrLen = sizeof(sockaddr_in);
            natCand.type = natType;
            natCand.tier = 3;
            candidates.push_back(natCand);
        }


        for (const auto& ob : natObs)
        {
            if (ob.mappedIp != m_LocalNat.publicIp && emitSrflx(ob.mappedIp, ob.mappedPort))
            {
                break;
            }
        }

        OSM_LOG_INFO("NAT type %s (filtering=%s, delta=%d, base=%u, extraBind=%u, %zu STUN servers answered)",
                     natpunch::NatKindName(m_LocalNat.kind), natpunch::NatFilteringName(m_LocalNat.filtering),
                     m_LocalNat.delta, m_LocalNat.basePort, extraBindPort, natObs.size());
    }

    std::string OsmiumTransport::BuildCandidatesJson(const std::vector<CandidateEndpoint>& list)
    {
        std::ostringstream oss;
        oss << "[";
        for (size_t i = 0; i < list.size(); ++i)
        {
            if (i > 0) oss << ",";
            char ip[INET6_ADDRSTRLEN] = {};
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
            oss << "{\"ip\":\"" << ip << "\",\"port\":" << port
                << ",\"type\":\"" << natpunch::DirectCandidateType(list[i].type) << "\"}";
        }
        oss << "]";
        return oss.str();
    }

    std::vector<CandidateEndpoint> OsmiumTransport::ParseCandidatesJson(const char* jsonStr)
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
            if (std::regex_search(obj, mIp, ipRegex) && std::regex_search(obj, mPort, portRegex))
            {
                int portVal = std::stoi(mPort[1].str());
                if (portVal <= 0 || portVal > 65535) continue;
                std::string ipStr = mIp[1].str();
                std::string candType = std::regex_search(obj, mType, typeRegex) ? mType[1].str() : "lan4";

                sockaddr_in sa4{};
                if (inet_pton(AF_INET, ipStr.c_str(), &sa4.sin_addr) == 1)
                {
                    uint32_t ipHost = ntohl(sa4.sin_addr.s_addr);
                    int tier = 0;
                    if (!natpunch::ClassifyPeerIPv4Candidate(ipHost, candType, tier)) continue;

                    sa4.sin_family = AF_INET;
                    sa4.sin_port = htons(static_cast<uint16_t>(portVal));
                    CandidateEndpoint ep;
                    memcpy(&ep.addr, &sa4, sizeof(sockaddr_in));
                    ep.addrLen = sizeof(sockaddr_in);
                    ep.type = candType;
                    ep.tier = tier;
                    result.push_back(ep);
                    continue;
                }

                sockaddr_in6 sa6{};
                if (inet_pton(AF_INET6, ipStr.c_str(), &sa6.sin6_addr) == 1)
                {
                    const char* resolvedType = nullptr;
                    int tier = 0;
                    if (!natpunch::ClassifyOptedInIPv6Candidate(sa6.sin6_addr.u.Byte, candType, resolvedType, tier))
                    {
                        continue;
                    }
                    sa6.sin6_family = AF_INET6;
                    sa6.sin6_port = htons(static_cast<uint16_t>(portVal));
                    CandidateEndpoint ep;
                    memcpy(&ep.addr, &sa6, sizeof(sockaddr_in6));
                    ep.addrLen = sizeof(sockaddr_in6);
                    ep.type = resolvedType;
                    ep.tier = tier;
                    result.push_back(ep);
                }
            }
        }
        return result;
    }

    bool OsmiumTransport::IsOnLinkIPv6Peer(const sockaddr_storage& addr) const
    {
        if (addr.ss_family != AF_INET6) return false;
        const auto* addr6 = reinterpret_cast<const sockaddr_in6*>(&addr);
        return natpunch::IsIPv6OnLink(m_IPv6OnLinkNetworks, addr6->sin6_addr.u.Byte);
    }

    bool OsmiumTransport::MatchesSelectedAdapterSubnet(const sockaddr_storage& addr) const
    {
        if (addr.ss_family != AF_INET || m_SelectedAdapterSubnets.empty()) return false;
        const uint32_t ipHost = ntohl(reinterpret_cast<const sockaddr_in*>(&addr)->sin_addr.s_addr);
        for (const auto& [net, mask] : m_SelectedAdapterSubnets)
        {
            if ((ipHost & mask) == net) return true;
        }
        return false;
    }

    bool OsmiumTransport::ConnectPeer(
        const uint8_t sessionToken[16],
        proto::PeerRole localRole,
        const char* peerCandidatesJson,
        int32_t punchTimeoutMs,
        int32_t& outTransportRoute,
        std::string& outActiveEndpoint, int32_t excludedRoute)
    {
        if (m_LanOnly || m_Sock4 == INVALID_SOCKET || !sessionToken) return false;

        const uint64_t enteredAt = NowMillis();
        const int32_t attempt = ++m_PunchAttemptCount;
        memcpy(m_SessionToken, sessionToken, 16);
        m_LocalRole = localRole;
        RefreshSessionKeyForRole();
        outTransportRoute = 0;

        u_long nbInit = 1;
        ioctlsocket(m_Sock4, FIONBIO, &nbInit);
        if (m_Sock6 != INVALID_SOCKET)
        {
            ioctlsocket(m_Sock6, FIONBIO, &nbInit);
        }

        auto peerCandidates = ParseCandidatesJson(peerCandidatesJson);
        if (!m_EnableIPv6Direct || m_Sock6 == INVALID_SOCKET)
            std::erase_if(peerCandidates, [](const auto& candidate) { return candidate.addr.ss_family == AF_INET6; });
        if (excludedRoute != 0)
        {
            peerCandidates.erase(std::remove_if(peerCandidates.begin(), peerCandidates.end(),
                [excludedRoute](const auto& c) { return RouteFromTier(c.tier) == excludedRoute; }), peerCandidates.end());
            if (peerCandidates.empty()) return false;
        }
        if (m_SelectedAdapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::OnlySelected) &&
            !m_SelectedAdapterMatched)
        {
            OSM_LOG_WARN("Network adapter policy=OnlySelected: selected adapter unavailable; aborting direct connect");
            return false;
        }
        if (m_SelectedAdapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::OnlySelected) &&
            m_SelectedAdapterMatched && !peerCandidates.empty())
        {
            std::vector<CandidateEndpoint> filtered;
            for (const auto& c : peerCandidates)
            {
                if (MatchesSelectedAdapterSubnet(c.addr) ||
                    (m_SelectedAdapterIsVirtual && (c.type == "vpn4" || c.type == "vpn6")))
                {
                    filtered.push_back(c);
                }
            }
            if (!filtered.empty())
            {
                OSM_LOG_INFO("Network adapter policy=OnlySelected: filtered peer candidates %zu -> %zu",
                             peerCandidates.size(), filtered.size());
                peerCandidates = std::move(filtered);
            }
            else if (m_SelectedAdapterIsVirtual)
            {
                OSM_LOG_WARN("Network adapter policy=OnlySelected (virtual): peer has no matching virtual-mesh candidates");
                return false;
            }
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
            OSM_LOG_INFO("Excluded %zu on-link IPv6 candidates; LAN uses IPv4", onLinkIPv6Count);
        if (attempt >= 2 && !peerCandidates.empty())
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
                    if (!exists)
                    {
                        expanded.push_back(extra);
                    }
                }
            }
            for (auto& ex : expanded)
            {
                peerCandidates.push_back(std::move(ex));
            }
        }

        bool hasRealLan = false;
        bool hasTier2 = false;
        std::vector<CandidateEndpoint> peerPublicEps;
        std::vector<uint32_t> peerLanIps;
        std::vector<uint32_t> peerPublicIps;
        {
            std::string pLan4, pPub6, pSrflx, pVpn4;
            for (const auto& c : peerCandidates)
            {
                std::string s = SockAddrToString(c.addr);
                if (c.tier == 1)
                {
                    if (c.type != "loopback")
                    {
                        hasRealLan = true;
                        if (pLan4.empty()) pLan4 = s;
                        if (c.addr.ss_family == AF_INET)
                        {
                            peerLanIps.push_back(ntohl(reinterpret_cast<const sockaddr_in*>(&c.addr)->sin_addr.s_addr));
                        }
                    }
                }
                else if (c.tier == 2 && m_Sock6 != INVALID_SOCKET)
                {
                    hasTier2 = true;
                    if (pPub6.empty()) pPub6 = s;
                }
                else if (c.tier == 3)
                {
                    if (pSrflx.empty()) pSrflx = s;
                    if (c.addr.ss_family == AF_INET)
                    {
                        peerPublicEps.push_back(c);
                        const uint32_t pubHost = ntohl(reinterpret_cast<const sockaddr_in*>(&c.addr)->sin_addr.s_addr);
                        if (std::find(peerPublicIps.begin(), peerPublicIps.end(), pubHost) == peerPublicIps.end())
                        {
                            peerPublicIps.push_back(pubHost);
                        }
                    }
                }
                else if (c.tier == 4)
                {
                    if (pVpn4.empty()) pVpn4 = s;
                }
            }
            std::lock_guard<std::mutex> sl(m_StatsMutex);
            m_RemotePeerHintStr = !pLan4.empty()
                                      ? pLan4
                                      : (!pPub6.empty() ? pPub6 : (!pSrflx.empty() ? pSrflx : pVpn4));
        }

        if (peerCandidates.empty() && (onLinkIPv6Count == 0 || excludedRoute != 0))
        {
            OSM_LOG_ERROR("No valid direct/P2P peer candidates (carrier NAT/invalid addresses filtered)");
            return false;
        }

        natpunch::NatKind peerNat = natpunch::NatKind::Unknown;
        int peerNatDelta = 0;
        bool peerPortPreserving = false;
        uint16_t peerNatPort = 0;
        uint16_t peerSrflxPort = 0;
        uint32_t peerPublicIp = 0;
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
            if (peerPublicIp == 0)
            {
                peerPublicIp = sa->sin_addr.s_addr;
            }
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
                while (!m_Closed.load(std::memory_order_acquire) && !m_ProbeCancelled.load())
                {
                    const uint64_t cur = NowMillis();
                    if (cur >= waitEnd) break;
                    Sleep(static_cast<DWORD>((std::min<uint64_t>)(10ULL, waitEnd - cur)));
                }
                if (m_Closed.load(std::memory_order_acquire) || m_ProbeCancelled.load()) return false;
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

        const bool localIsSym =
            (m_LocalNat.kind == natpunch::NatKind::SymEasy || m_LocalNat.kind == natpunch::NatKind::SymHard);
        if (attempt >= 2 && m_HasStunKeepaliveAddr && !localIsSym)
        {
            uint8_t keepReq[20]{};
            uint64_t reqId = NowMicros();
            keepReq[1] = 0x01;
            keepReq[4] = 0x21;
            keepReq[5] = 0x12;
            keepReq[6] = 0xA4;
            keepReq[7] = 0x42;
            memcpy(keepReq + 8, &reqId, 8);
            memcpy(keepReq + 16, m_NoncePrefix, 4);
            sockaddr_storage stunSs{};
            memcpy(&stunSs, &m_StunKeepaliveAddr, sizeof(sockaddr_in));
            RawSendTo(m_Sock4, stunSs, sizeof(sockaddr_in), keepReq, sizeof(keepReq));
        }

        uint8_t punchPkt[24]{};
        memcpy(punchPkt, proto::kMagic, 4);
        punchPkt[4] = proto::kVersion;
        punchPkt[5] = static_cast<uint8_t>(proto::WireMsgType::Punch);
        punchPkt[6] = static_cast<uint8_t>(localRole);
        memcpy(punchPkt + 8, m_SessionToken, 16);

        uint8_t punchAckPkt[24]{};
        memcpy(punchAckPkt, proto::kMagic, 4);
        punchAckPkt[4] = proto::kVersion;
        punchAckPkt[5] = static_cast<uint8_t>(proto::WireMsgType::PunchAck);
        punchAckPkt[6] = static_cast<uint8_t>(localRole);
        punchAckPkt[7] = 0;
        memcpy(punchAckPkt + 8, m_SessionToken, 16);

        uint8_t punchNomPkt[24]{};
        memcpy(punchNomPkt, punchAckPkt, sizeof(punchNomPkt));
        punchNomPkt[7] = natpunch::kPunchFlagNominate;


        const uint64_t tStartNonLan = likelySameLan ? 220ULL : static_cast<uint64_t>(ipv4DelayMs);
        const auto initialPeerPorts = natpunch::InitialPredictedPorts(peerNat, effectivePeerBase, peerNatDelta);
        const uint64_t predictionEnd = tStartNonLan + natpunch::PredictedPortProbes::kDurationMs;
        int tStartPlan = ipv4DelayMs + natpunch::PunchPlanDelayMs(plan, punchTimeoutMs, likelySameLan,
            hasTier2 && m_HasPublicV6, attempt == 1 && !m_BackgroundProbe);
        if (!initialPeerPorts.empty() ||
            (plan.mode == natpunch::PunchMode::SymToCone_SymSide && m_LocalNat.kind == natpunch::NatKind::SymEasy))
        {
            tStartPlan = (std::max)(tStartPlan, static_cast<int>(predictionEnd));
        }
        const auto sweepStart = static_cast<uint64_t>(natpunch::SweepStartMs(plan));
        punchTimeoutMs = ipv4DelayMs + natpunch::DirectAttemptMs(
            plan, punchTimeoutMs, tStartPlan - ipv4DelayMs, attempt, foregroundIPv6);
        const uint64_t probeDeadline = tStart + static_cast<uint64_t>((std::max)(500, punchTimeoutMs));
        uint64_t deadline = probeDeadline;

        uint64_t lastBlastMs = 0;
        uint64_t lastStunKaMs = 0;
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
        uint64_t bestEstRttMs = UINT64_MAX;
        bool bestIsPreferred = false;
        uint64_t firstNonLanSendMs = 0;
        std::vector<uint64_t> candFirstSentMs(peerCandidates.size(), 0);
        sockaddr_storage bestPeer{};
        int bestPeerLen = 0;
        SOCKET bestSock = INVALID_SOCKET;

        const bool preferSelectedAdapter =
            m_SelectedAdapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::PreferSelected) &&
            m_SelectedAdapterMatched;
        auto isPreferredPath = [&](const sockaddr_storage& ep, int tier) -> bool
        {
            if (!preferSelectedAdapter) return false;
            if (MatchesSelectedAdapterSubnet(ep)) return true;
            return m_SelectedAdapterIsVirtual && tier == 4;
        };
        auto isBetterPath = [&](int candTier, uint64_t candRttMs, bool candPreferred,
                                int curTier, uint64_t curRttMs, bool curPreferred) -> bool
        {
            if (curTier >= 99) return true;
            if (likelySameLan && (candTier == 1) != (curTier == 1))
                return candTier == 1;
            if (preferSelectedAdapter && candPreferred != curPreferred)
            {
                if (candPreferred && candRttMs <= curRttMs + 150ULL) return true;
                if (curPreferred && curRttMs <= candRttMs + 150ULL) return false;
            }
            // Equal RTT-based racing across all non-LAN paths (pub6, pub4/srflx, vpn4, vpn6).
            if (candRttMs + 15ULL < curRttMs) return true;
            if (curRttMs + 15ULL < candRttMs) return false;
            return candTier < curTier;
        };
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
        std::vector<uint16_t> sweepBatch;
        std::vector<SOCKET> punchSocks;
        std::vector<WSAPOLLFD> pollFds;
        sockaddr_storage sprayDst{};
        auto* sprayDst4 = reinterpret_cast<sockaddr_in*>(&sprayDst);
        sprayDst4->sin_family = AF_INET;
        sprayDst4->sin_addr.s_addr = peerPublicIp;

        const bool isController = (localRole == proto::PeerRole::Client);
        const uint8_t expectedPeerRole = static_cast<uint8_t>(isController ? proto::PeerRole::Host : proto::PeerRole::Client);

        auto beginNomination = [&](uint64_t nowMs)
        {
            if (localNominated || bestSock == INVALID_SOCKET) return;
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

        OSM_LOG_INFO(
            "Direct punch start (attempt=%d role=%d sameLan=%d local=%s/%s peer=%s mode=%s profile=%s sweepBudget=%d timeout=%dms)",
            attempt, static_cast<int>(localRole), likelySameLan ? 1 : 0,
            natpunch::NatKindName(m_LocalNat.kind), natpunch::NatFilteringName(m_LocalNat.filtering),
            natpunch::NatKindName(peerNat), natpunch::PunchModeName(plan.mode),
            natpunch::PunchBudgetProfileName(plan.profile), sweepBudget, punchTimeoutMs);

        while (!m_Closed.load() && !m_ProbeCancelled.load())
        {
            uint64_t now = NowMillis();
            if (now >= deadline) break;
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
                    RawSendTo(m_Sock4, sprayDst, sizeof(sockaddr_in), punchPkt, sizeof(punchPkt));
                });
            }
            const uint64_t blastIntervalMs = m_BackgroundProbe ? 100ULL :
                (likelySameLan && elapsed < 240ULL)
                    ? 15ULL
                    : (elapsed < 350ULL ? 25ULL : (elapsed < 1000ULL ? 45ULL : 80ULL));
            if (lastBlastMs == 0 || now - lastBlastMs >= blastIntervalMs)
            {
                lastBlastMs = now;
                bool firstV6InBatch = true;
                const size_t candidateCount = m_BackgroundProbe
                    ? (std::min<size_t>)(4, peerCandidates.size()) : peerCandidates.size();
                for (size_t i = 0; i < candidateCount; ++i)
                {
                    const auto index = (nextBackgroundCandidate + i) % peerCandidates.size();
                    const auto& cand = peerCandidates[index];
                    if (elapsed < tStartNonLan && (foregroundIPv6 ? cand.tier != 2 : cand.tier > 1)) continue;
                    if (cand.tier == 2 && m_Sock6 == INVALID_SOCKET) continue;

                    if (localNominated)
                    {
                        continue;
                    }
                    else if (receivedAck && bestTier == 1 && likelySameLan && !preferSelectedAdapter && cand.tier > 1)
                    {
                        continue;
                    }

                    bool sentOk = false;
                    if (cand.addr.ss_family == AF_INET6)
                    {
                        const auto& target = v6Targets[index];
                        if (target.alternate) continue;
                        const bool cross = natpunch::CrossIPv6Pair(elapsed, foregroundIPv6,
                            !m_ExtraV6Socks.empty(), v6.firstRxMs >= 0 || receivedAck, target, index);
                        auto probe = [&](SOCKET sock, const CandidateEndpoint& destination)
                        {
                            ++v6.probes;
                            if (RawSendTo(sock, destination.addr, destination.addrLen, punchPkt, sizeof(punchPkt)))
                            {
                                sentOk = true;
                                if (cross) ++v6.crossTx;
                                v6.Sent(NowMillis() - tStart, firstV6InBatch);
                                firstV6InBatch = false;
                                return;
                            }
                            const int err = m_LastTxErr.load(std::memory_order_relaxed);
                            ++v6.sendFailures;
                            ++txFailCount;
                            if (err != 0) v6.lastError = lastTxErr = err;
                        };
                        // Preserve exact-to-exact probes first, then pair the wildcard
                        // sockets if advertised, with one send per source as before.
                        for (const auto& bv : m_ExtraV6Socks)
                            if (bv.sock != INVALID_SOCKET)
                                probe(bv.sock, cross ? peerCandidates[target.wildcardIndex] : cand);
                        if (m_Sock6 != INVALID_SOCKET)
                            probe(m_Sock6, cross ? cand : peerCandidates[target.wildcardIndex]);
                    }
                    else if (m_Sock4 != INVALID_SOCKET)
                    {
                        sentOk = RawSendTo(m_Sock4, cand.addr, cand.addrLen, punchPkt, sizeof(punchPkt));
                        if (!sentOk)
                        {
                            ++txFailCount;
                            int err = m_LastTxErr.load(std::memory_order_relaxed);
                            if (err != 0) lastTxErr = err;
                        }
                    }
                    if (sentOk)
                    {
                        if (candFirstSentMs[index] == 0) candFirstSentMs[index] = now;
                        if (cand.tier > 1 && firstNonLanSendMs == 0) firstNonLanSendMs = now;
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

                if (m_HasStunKeepaliveAddr && !localIsSym && elapsed >= 450ULL &&
                    (lastStunKaMs == 0 || now - lastStunKaMs >= 350ULL))
                {
                    lastStunKaMs = now;
                    uint8_t keepReq[20]{};
                    uint64_t reqId = NowMicros();
                    keepReq[1] = 0x01;
                    keepReq[4] = 0x21;
                    keepReq[5] = 0x12;
                    keepReq[6] = 0xA4;
                    keepReq[7] = 0x42;
                    memcpy(keepReq + 8, &reqId, 8);
                    memcpy(keepReq + 16, m_NoncePrefix, 4);
                    sockaddr_storage stunSs{};
                    memcpy(&stunSs, &m_StunKeepaliveAddr, sizeof(sockaddr_in));
                    RawSendTo(m_Sock4, stunSs, sizeof(sockaddr_in), keepReq, sizeof(keepReq));
                }
                if (receivedPunch && !localNominated && bestSock != INVALID_SOCKET)
                {
                    RawSendTo(bestSock, bestPeer, bestPeerLen, punchAckPkt, sizeof(punchAckPkt));
                }
            }

            if (localNominated && bestSock != INVALID_SOCKET && now - lastNominateMs >= natpunch::NominationRetryMs(bestTier))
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
                    const uint32_t boundIf4 =
                        (m_SelectedAdapterPolicy == static_cast<int32_t>(NetworkAdapterPolicy::OnlySelected) &&
                         m_SelectedAdapterMatched && m_SelectedIfIndex4 > 0)
                            ? static_cast<uint32_t>(m_SelectedIfIndex4)
                            : m_ProbeInterface;
                    if (plan.useDeterministicLocalPorts)
                    {
                        const uint16_t detBase = natpunch::DeterministicPunchBasePort(m_SessionToken);
                        for (int i = 0; i < plan.extraSockets && static_cast<int>(m_ExtraSocks.size()) < plan.
                             extraSockets; ++i)
                        {
                            SOCKET xs = OpenExtraPunchSocket(boundIf4, static_cast<uint16_t>(detBase + i));
                            if (xs != INVALID_SOCKET) m_ExtraSocks.push_back(xs);
                        }
                    }
                    else
                    {
                        while (static_cast<int>(m_ExtraSocks.size()) < plan.extraSockets)
                        {
                            SOCKET xs = OpenExtraPunchSocket(boundIf4);
                            if (xs == INVALID_SOCKET) break;
                            m_ExtraSocks.push_back(xs);
                        }
                    }
                    OSM_LOG_INFO("NAT punch plan active (attempt=%d mode=%s extraSockets=%zu predictedPorts=%zu "
                                 "sweep=%d/%d)",
                                 attempt, natpunch::PunchModeName(plan.mode), m_ExtraSocks.size(),
                                 plan.peerPorts.size(), plan.sweepPorts ? 1 : 0, sweepBudget);
                }

                punchSocks.clear();
                if (m_Sock4 != INVALID_SOCKET) punchSocks.push_back(m_Sock4);
                punchSocks.insert(punchSocks.end(), m_ExtraSocks.begin(), m_ExtraSocks.end());

                if (plan.mode == natpunch::PunchMode::PortPreservingBoth)
                {
                    if (lastSprayMs == 0 || now - lastSprayMs >= 140ULL)
                    {
                        lastSprayMs = now;
                        const uint16_t detBase = natpunch::DeterministicPunchBasePort(m_SessionToken);
                        for (SOCKET xs : m_ExtraSocks)
                        {
                            sockaddr_in la{};
                            int laLen = sizeof(la);
                            if (getsockname(xs, reinterpret_cast<sockaddr*>(&la), &laLen) == 0 && la.sin_port != 0)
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
                        for (SOCKET xs : punchSocks)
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
                    if (plan.sprayPeerPorts && !sweepCapped && m_Sock4 != INVALID_SOCKET)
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
                        for (SOCKET xs : punchSocks)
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
                            for (SOCKET xs : punchSocks)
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
                            for (SOCKET xs : punchSocks)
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
                        if (canaryPending)
                        {
                            ++canaryMissed;
                        }
                        lastCanaryMs = now;
                        if (canaryMissed < 2)
                        {
                            uint8_t canaryReq[20]{};
                            canaryReq[1] = 0x01;
                            canaryReq[4] = 0x21;
                            canaryReq[5] = 0x12;
                            canaryReq[6] = 0xA4;
                            canaryReq[7] = 0x42;
                            memcpy(canaryReq + 8, "OSMC", 4);
                            ++canarySeq;
                            memcpy(canaryReq + 12, &canarySeq, 4);
                            memcpy(canaryReq + 16, m_NoncePrefix, 4);
                            sockaddr_storage stunSs{};
                            memcpy(&stunSs, &m_StunKeepaliveAddr, sizeof(sockaddr_in));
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
                        OSM_LOG_WARN("Router/ONT NAT pressure detected (canaryMissed=%d txFail=%d sweepSent=%d); "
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
                            for (SOCKET xs : punchSocks)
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
                    OSM_LOG_WARN("Local UDP send backpressure detected (txFail=%d sweepSent=%d); "
                                 "halting sweep expansion and enabling conservative mode for 30m",
                                 sweepTxFailCount, sweepSent);
                }
            }

            pollFds.clear();
            pollFds.push_back(WSAPOLLFD{m_Sock4, POLLRDNORM, 0});
            if (useIPv6)
            {
                for (const auto& bv : m_ExtraV6Socks)
                {
                    if (bv.sock != INVALID_SOCKET) pollFds.push_back(WSAPOLLFD{bv.sock, POLLRDNORM, 0});
                }
                pollFds.push_back(WSAPOLLFD{m_Sock6, POLLRDNORM, 0});
            }
            const size_t ipv6End = pollFds.size();
            for (SOCKET xs : m_ExtraSocks) pollFds.push_back(WSAPOLLFD{xs, POLLRDNORM, 0});
            int sel = WSAPoll(pollFds.data(), static_cast<ULONG>(pollFds.size()), 8);
            if (sel == SOCKET_ERROR)
            {
                int err = WSAGetLastError();
                if (err != WSAEINTR) lastRxErr = err;
            }
            else if (sel > 0)
            {
                for (size_t i = 0; i < pollFds.size(); ++i)
                {
                    const auto& pfd = pollFds[i];
                    SOCKET rs = pfd.fd;
                    // Slot zero is the IPv4 main socket. WSAPoll can signal a
                    // pending asynchronous error without marking the socket readable.
                    if (i > 0 && i < ipv6End && (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)))
                    {
                        ++v6.pollErrorEvents;
                        int error = 0;
                        int errorLength = sizeof(error);
                        if (getsockopt(rs, SOL_SOCKET, SO_ERROR, reinterpret_cast<char*>(&error), &errorLength) != 0)
                            error = WSAGetLastError();
                        if (error != 0) lastRxErr = v6.lastPollError = error;
                    }
                    if ((pfd.revents & POLLRDNORM) == 0) continue;
                    for (int drain = 0; drain < 32; ++drain)
                    {
                        uint8_t buf[2048];
                        sockaddr_storage from{};
                        int fromLen = sizeof(from);
                        int n = recvfrom(rs, reinterpret_cast<char*>(buf), sizeof(buf), 0,
                                         reinterpret_cast<sockaddr*>(&from), &fromLen);
                        if (n >= 0 && from.ss_family == AF_INET6 && v6.firstRawRxMs < 0)
                            v6.ReceivedRaw(NowMillis() - tStart);
                        if (n <= 0)
                        {
                            if (n == SOCKET_ERROR)
                            {
                                int err = WSAGetLastError();
                                if (err != WSAEWOULDBLOCK && err != WSAEINTR) lastRxErr = err;
                            }
                            break;
                        }
                        if (rs == m_Sock4 && n >= 20 && buf[0] == 0x01 && buf[1] == 0x01 &&
                            buf[4] == 0x21 && buf[5] == 0x12 && buf[6] == 0xA4 && buf[7] == 0x42 &&
                            memcmp(buf + 8, "OSMC", 4) == 0)
                        {
                            canaryPending = false;
                            canaryMissed = 0;
                            continue;
                        }
                        if (n < 24 || memcmp(buf, proto::kMagic, 4) != 0 || buf[4] != proto::kVersion)
                        {
                            continue;
                        }

                        const auto type = static_cast<proto::WireMsgType>(buf[5]);
                        const uint64_t rxNow = NowMillis();


                        if ((type == proto::WireMsgType::Punch || type == proto::WireMsgType::PunchAck) &&
                            memcmp(buf + 8, m_SessionToken, 16) == 0 &&
                            buf[6] == expectedPeerRole)
                        {
                            if (IsOnLinkIPv6Peer(from)) continue;
                            int tier = ClassifySockAddrTier(from);
                            for (const auto& c : peerCandidates)
                            {
                                if (IsSameAddr(c.addr, from))
                                {
                                    tier = c.tier;
                                    break;
                                }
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

                            uint64_t candSentAt = 0;
                            for (size_t ci = 0; ci < peerCandidates.size(); ++ci)
                            {
                                if (IsSameAddr(from, peerCandidates[ci].addr))
                                {
                                    candSentAt = candFirstSentMs[ci];
                                    break;
                                }
                            }
                            const uint64_t rttBaseMs = (candSentAt > 0 && rxNow >= candSentAt)
                                ? candSentAt
                                : ((tier > 1 && firstNonLanSendMs > 0 && rxNow >= firstNonLanSendMs)
                                       ? firstNonLanSendMs
                                       : tStart);
                            const uint64_t candEstRttMs = rxNow - rttBaseMs;
                            const bool candPreferred = isPreferredPath(from, tier);

                            if (!receivedPunch ||
                                (!receivedAck && isBetterPath(tier, candEstRttMs, candPreferred,
                                                              bestTier, bestEstRttMs, bestIsPreferred)))
                            {
                                bestTier = tier;
                                bestEstRttMs = candEstRttMs;
                                bestIsPreferred = candPreferred;
                                bestPeer = from;
                                bestPeerLen = fromLen;
                                bestSock = rs;
                                receivedPunch = true;
                            }

                            if (type == proto::WireMsgType::PunchAck)
                            {
                                const bool sameBest = receivedAck && rs == bestSock && IsSameAddr(from, bestPeer);
                                const bool upgraded = receivedAck && !sameBest && !localNominated &&
                                    isBetterPath(tier, candEstRttMs, candPreferred,
                                                 bestTier, bestEstRttMs, bestIsPreferred);
                                if (!receivedAck || upgraded)
                                {
                                    receivedAck = true;
                                    bestTier = tier;
                                    bestEstRttMs = candEstRttMs;
                                    bestIsPreferred = candPreferred;
                                    bestPeer = from;
                                    bestPeerLen = fromLen;
                                    bestSock = rs;
                                }

                                if (isController)
                                {
                                    const uint64_t rxElapsed = rxNow - tStart;
                                    const uint64_t raceBaseMs = (firstNonLanSendMs > 0 && rxNow >= firstNonLanSendMs)
                                        ? firstNonLanSendMs : tStart;
                                    const uint64_t raceElapsed = rxNow - raceBaseMs;
                                    const bool waitForLan = (bestTier > 1) && likelySameLan && rxElapsed < 260ULL;
                                    const bool fastWinner =
                                        (preferSelectedAdapter && bestIsPreferred) ||
                                        (!preferSelectedAdapter && (bestTier == 1 || bestEstRttMs <= 20ULL));
                                    const bool waitForRttRace = !fastWinner && !waitForLan &&
                                        peerCandidates.size() > 1 && raceElapsed < 360ULL;
                                    if (!waitForLan && !waitForRttRace)
                                    {
                                        OSM_LOG_INFO("Direct punch nominating %s (tier=%d, estRtt=%llums, preferred=%d)",
                                                     SockAddrToString(bestPeer).c_str(), bestTier, bestEstRttMs,
                                                     bestIsPreferred ? 1 : 0);
                                        beginNomination(rxNow);
                                    }
                                    else if (upgradeWaitDeadline == 0)
                                    {
                                        upgradeWaitDeadline = waitForLan
                                                                  ? (std::min)(tStart + 300ULL, rxNow + 150ULL)
                                                                  : (std::min)(raceBaseMs + 450ULL, rxNow + 120ULL);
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

        if (m_Closed.load(std::memory_order_acquire)) return false;
        if (hasTier2 && !m_BackgroundProbe)
        {
            const auto peerAlternates = std::count_if(v6Targets.begin(), v6Targets.end(),
                [](const auto& target) { return target.alternate; });
            int sourceMatch = -1;
            DWORD routeError = NO_ERROR;
            if (foregroundIPv6 && v6.firstRawRxMs < 0 && !m_ProbeCancelled.load() &&
                !peerCandidates.empty() && peerCandidates.front().addr.ss_family == AF_INET6)
            {
                SOCKADDR_INET destination{}, source{};
                std::memcpy(&destination.Ipv6, &peerCandidates.front().addr, sizeof(sockaddr_in6));
                MIB_IPFORWARD_ROW2 route{};
                routeError = GetBestRoute2(nullptr, 0, nullptr, &destination, 0, &route, &source);
                if (routeError == NO_ERROR && source.si_family == AF_INET6)
                    sourceMatch = std::any_of(m_AdvertisedV6.begin(), m_AdvertisedV6.end(), [&](const auto& ip)
                    {
                        return std::memcmp(&source.Ipv6.sin6_addr, &ip, sizeof(ip)) == 0;
                    }) ? 1 : 0;
            }
            OSM_LOG_INFO("IPv6 punch (attempt=%d probes=%d txFail=%d txErr=%d setupMs=%d syncHintMs=%d firstTxMs=%d firstRxMs=%d "
                         "firstAckMs=%d firstNominationMs=%d ipv4PlanDelayMs=%d ipv4PlanStarted=%d "
                         "firstRawRxMs=%d txBeforeRx=%d maxTxGapMs=%d lastTxBeforeRxMs=%d "
                         "peerV6Alternates=%d v6PollErrors=%d v6PollErr=%d v6WildcardWon=%d "
                         "v6CrossTx=%d v6RouteMatch=%d v6RouteErr=%lu)",
                         attempt, v6.probes, v6.sendFailures, v6.lastError,
                         static_cast<int>(tStart - enteredAt), syncDelayMs, v6.firstTxMs, v6.firstRxMs,
                         v6.firstAckMs, v6.firstNominationMs, hasPlanWork ? tStartPlan : -1, planSocketsOpened ? 1 : 0,
                         v6.firstRawRxMs, v6.txBeforeRx, v6.maxTxGapMs, v6.lastTxBeforeRxMs,
                         static_cast<int>(peerAlternates), v6.pollErrorEvents, v6.lastPollError,
                         peerNominated && bestSock == m_Sock6 ? 1 : 0, v6.crossTx, sourceMatch, routeError);
        }
        if (!peerNominated || bestSock == INVALID_SOCKET || m_ProbeCancelled.load())
        {
            m_NoPunchReply = !receivedPunch && !receivedAck;
            CloseExtraSockets();
            if (m_ProbeCancelled.load()) return false;
            const std::string peerTypeSummary = SummarizeCandidateTypes(peerCandidates);
            const size_t sweepSockMul = (plan.mode == natpunch::PunchMode::SymToCone_ConeSide)
                                            ? 1U
                                            : (std::max<size_t>)(punchSocks.size(), 1U);
            OSM_LOG_WARN("Direct LAN/IPv6/P2P hole punch did not complete; eligible for cloud relay fallback "
                         "(attempt=%d timeout=%dms local=%s/%s peer=%s mode=%s sameLan=%d peerTypes=%s reply=%d ack=%d "
                         "txFail=%d txErr=%d rxErr=%d sweepProbes=%d)",
                         attempt, punchTimeoutMs,
                         natpunch::NatKindName(m_LocalNat.kind), natpunch::NatFilteringName(m_LocalNat.filtering),
                         natpunch::NatKindName(peerNat), natpunch::PunchModeName(plan.mode),
                         likelySameLan ? 1 : 0, peerTypeSummary.c_str(), receivedPunch, receivedAck, txFailCount, lastTxErr, lastRxErr,
                         sweepSent * static_cast<int>(sweepSockMul));
            return false;
        }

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
            CloseExtraV6Sockets(bestSock);
            if (m_Sock4 != INVALID_SOCKET) closesocket(m_Sock4);
            if (m_Sock6 != INVALID_SOCKET && m_Sock6 != bestSock) closesocket(m_Sock6);
            m_Sock4 = INVALID_SOCKET;
            m_Sock6 = bestSock;
            m_LocalPort6 = wonExtraV6Port;
            OSM_LOG_INFO("IPv6 direct punch won on explicit source-bound socket (local port %u)", m_LocalPort6);
        }
        else if (bestSock != m_Sock4 && bestSock != m_Sock6)
        {
            CloseExtraSockets(bestSock);
            CloseExtraV6Sockets();
            if (m_Sock4 != INVALID_SOCKET) closesocket(m_Sock4);
            if (m_Sock6 != INVALID_SOCKET) closesocket(m_Sock6);
            m_Sock6 = INVALID_SOCKET;
            m_Sock4 = bestSock;
            m_ProbeInterfaceApplied = m_ProbeInterface != 0;
            int rcvBuf = 4 * 1024 * 1024;
            int sndBuf = 512 * 1024;
            setsockopt(bestSock, SOL_SOCKET, SO_RCVBUF, reinterpret_cast<const char*>(&rcvBuf), sizeof(rcvBuf));
            setsockopt(bestSock, SOL_SOCKET, SO_SNDBUF, reinterpret_cast<const char*>(&sndBuf), sizeof(sndBuf));
            sockaddr_in la{};
            int laLen = sizeof(la);
            if (getsockname(bestSock, reinterpret_cast<sockaddr*>(&la), &laLen) == 0)
                m_LocalPort4 = ntohs(la.sin_port);
            OSM_LOG_INFO("Symmetric NAT punch won on an extra socket (local port %u)", m_LocalPort4);
        }
        else
        {
            CloseExtraSockets();
            CloseExtraV6Sockets();
        }

        for (int i = 0; i < 3; ++i)
        {
            if (i > 0) Sleep(2);
            RawSendTo(bestSock, bestPeer, bestPeerLen, punchNomPkt, sizeof(punchNomPkt));
        }

        // Nomination left the winning socket on the verified route. Keep that
        // selection for both unconnected and connected media sends.
        m_ProbeInterface = 0;
        {
            std::lock_guard<std::mutex> lock(m_PeerAddrMutex);
            m_PeerDirectAddr = bestPeer;
            m_PeerDirectAddrLen = bestPeerLen;
        }
        m_ActiveSock.store(bestSock, std::memory_order_release);
        m_ActiveLocalPort.store((bestSock == m_Sock6) ? m_LocalPort6 : m_LocalPort4);
        m_Route.store(RouteFromTier(bestTier));
        m_Connected.store(true);

        if (bestSock == m_Sock4 && m_Sock6 != INVALID_SOCKET)
        {
            closesocket(m_Sock6);
            m_Sock6 = INVALID_SOCKET;
        }
        else if (bestSock == m_Sock6 && m_Sock4 != INVALID_SOCKET)
        {
            closesocket(m_Sock4);
            m_Sock4 = INVALID_SOCKET;
        }

        u_long nonBlocking = 1;
        ioctlsocket(bestSock, FIONBIO, &nonBlocking);


        int tos = 0;
        if (m_PeerDirectAddr.ss_family == AF_INET6)
        {
            setsockopt(bestSock, IPPROTO_IPV6, IPV6_TCLASS, reinterpret_cast<const char*>(&tos), sizeof(tos));
        }
        else
        {
            setsockopt(bestSock, IPPROTO_IP, IP_TOS, reinterpret_cast<const char*>(&tos), sizeof(tos));
        }


        m_UdpConnected.store(false, std::memory_order_release);
        m_LastAuthRxMs.store(NowMillis(), std::memory_order_relaxed);

        outTransportRoute = m_Route.load();
        outActiveEndpoint = SockAddrToString(m_PeerDirectAddr);
        if (m_KcpEnabled.load(std::memory_order_acquire))
        {
            StartKcp();
        }
        const char* routeLabel = outTransportRoute == 1
                                     ? "LAN-IPv4 Direct"
                                     : (outTransportRoute == 2 ? "IPv6 Direct" : "IPv4 P2P Direct");
        OSM_LOG_INFO("%s established with %s (nominated=%d, elapsed=%llums)",
                     routeLabel, outActiveEndpoint.c_str(), peerNominated ? 1 : 0, NowMillis() - tStart);
        return true;
    }

    namespace
    {
        bool DeriveDirectionalSubkey(const uint8_t masterKey[32], const char* label, uint8_t outSubkey[32])
        {
            BCRYPT_ALG_HANDLE hAlg = nullptr;
            BCRYPT_HASH_HANDLE hHash = nullptr;
            bool ok = false;

            if (BCRYPT_SUCCESS(
                BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, nullptr, BCRYPT_ALG_HANDLE_HMAC_FLAG)))
            {
                DWORD objLen = 0, cb = 0;
                if (BCRYPT_SUCCESS(
                        BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PUCHAR>(&objLen), sizeof(objLen),
                            &cb, 0)) &&
                    objLen > 0)
                {
                    std::vector<uint8_t> hashObj(objLen, 0);
                    if (BCRYPT_SUCCESS(BCryptCreateHash(
                        hAlg, &hHash, hashObj.data(), objLen,
                        const_cast<PUCHAR>(masterKey), 32, 0)))
                    {
                        if (BCRYPT_SUCCESS(
                                BCryptHashData(hHash, reinterpret_cast<PUCHAR>(const_cast<char*>(label)), static_cast<
                                    ULONG>(strlen(label)), 0)) &&
                            BCRYPT_SUCCESS(BCryptFinishHash(hHash, outSubkey, 32, 0)))
                        {
                            ok = true;
                        }
                        BCryptDestroyHash(hHash);
                    }
                    SecureZeroMemory(hashObj.data(), hashObj.size());
                }
                BCryptCloseAlgorithmProvider(hAlg, 0);
            }
            return ok;
        }
    }

    bool OsmiumTransport::SetSessionKey(const uint8_t aesKey[32])
    {
        if (!aesKey) return false;
        std::lock_guard<std::mutex> lockSend(m_SendMutex);
        std::lock_guard<std::mutex> lockRecv(m_RecvCryptoMutex);

        if (m_EncKey)
        {
            BCryptDestroyKey(m_EncKey);
            m_EncKey = nullptr;
        }
        if (m_DecKey)
        {
            BCryptDestroyKey(m_DecKey);
            m_DecKey = nullptr;
        }
        if (!m_AesAlg)
        {
            NTSTATUS st = BCryptOpenAlgorithmProvider(&m_AesAlg, BCRYPT_AES_ALGORITHM, nullptr, 0);
            if (!BCRYPT_SUCCESS(st))
            {
                OSM_LOG_ERROR("BCryptOpenAlgorithmProvider failed: 0x%08X", st);
                return false;
            }
            st = BCryptSetProperty(
                m_AesAlg,
                BCRYPT_CHAINING_MODE,
                reinterpret_cast<PUCHAR>(const_cast<wchar_t*>(BCRYPT_CHAIN_MODE_GCM)),
                sizeof(BCRYPT_CHAIN_MODE_GCM),
                0);
            if (!BCRYPT_SUCCESS(st))
            {
                OSM_LOG_ERROR("BCryptSetProperty(GCM) failed: 0x%08X", st);
                return false;
            }
        }

        uint8_t c2hKey[32]{};
        uint8_t h2cKey[32]{};
        if (!DeriveDirectionalSubkey(aesKey, "OSM1-C2H-AES256-GCM", c2hKey) ||
            !DeriveDirectionalSubkey(aesKey, "OSM1-H2C-AES256-GCM", h2cKey))
        {
            SecureZeroMemory(c2hKey, sizeof(c2hKey));
            SecureZeroMemory(h2cKey, sizeof(h2cKey));
            return false;
        }

        const uint8_t* encBytes = (m_LocalRole == proto::PeerRole::Host) ? h2cKey : c2hKey;
        const uint8_t* decBytes = (m_LocalRole == proto::PeerRole::Host) ? c2hKey : h2cKey;
        memcpy(m_MasterKey, aesKey, 32);
        m_HasMasterKey = true;
        m_KeyDerivedRole = m_LocalRole;

        DWORD keyObjLen = 0, cbData = 0;
        NTSTATUS stLen = BCryptGetProperty(
            m_AesAlg,
            BCRYPT_OBJECT_LENGTH,
            reinterpret_cast<PUCHAR>(&keyObjLen),
            sizeof(keyObjLen),
            &cbData,
            0);
        if (!BCRYPT_SUCCESS(stLen) || keyObjLen == 0)
        {
            keyObjLen = 1024;
        }

        m_EncKeyObj.assign(keyObjLen, 0);
        m_DecKeyObj.assign(keyObjLen, 0);

        NTSTATUS st1 = BCryptGenerateSymmetricKey(
            m_AesAlg,
            &m_EncKey,
            m_EncKeyObj.data(),
            static_cast<ULONG>(m_EncKeyObj.size()),
            const_cast<PUCHAR>(encBytes),
            32,
            0);
        NTSTATUS st2 = BCryptGenerateSymmetricKey(
            m_AesAlg,
            &m_DecKey,
            m_DecKeyObj.data(),
            static_cast<ULONG>(m_DecKeyObj.size()),
            const_cast<PUCHAR>(decBytes),
            32,
            0);

        SecureZeroMemory(c2hKey, sizeof(c2hKey));
        SecureZeroMemory(h2cKey, sizeof(h2cKey));

        if (!BCRYPT_SUCCESS(st1) || !BCRYPT_SUCCESS(st2))
        {
            OSM_LOG_ERROR("BCryptGenerateSymmetricKey failed: enc=0x%08X dec=0x%08X", st1, st2);
            return false;
        }

        return true;
    }

    void OsmiumTransport::RefreshSessionKeyForRole()
    {
        uint8_t keyCopy[32]{};
        bool needRebind = false;
        {
            std::lock_guard<std::mutex> lockSend(m_SendMutex);
            std::lock_guard<std::mutex> lockRecv(m_RecvCryptoMutex);
            if (m_HasMasterKey && m_KeyDerivedRole != m_LocalRole)
            {
                memcpy(keyCopy, m_MasterKey, 32);
                needRebind = true;
            }
        }
        if (needRebind)
        {
            SetSessionKey(keyCopy);
            SecureZeroMemory(keyCopy, sizeof(keyCopy));
        }
    }

    bool OsmiumTransport::RawSendTo(SOCKET sock, const sockaddr_storage& target, int addrLen, const void* data,
                                    size_t len)
    {
        if (sock == INVALID_SOCKET || m_Closed.load() || addrLen <= 0) return false;
        // The primary socket also probes LAN, loopback and mesh candidates. During
        // negotiation only, restore system routing for those destinations without
        // changing the bound port. Extra punch sockets are public IPv4 only.
        if (m_ProbeInterface && !m_Connected.load(std::memory_order_acquire) &&
            sock == m_Sock4 && target.ss_family == AF_INET)
        {
            const auto ip = ntohl(reinterpret_cast<const sockaddr_in*>(&target)->sin_addr.s_addr);
            const bool physical = natpunch::ClassifyIPv4(ip) == natpunch::IPv4Class::Public;
            if (physical != m_ProbeInterfaceApplied)
            {
                if (!SetOutboundInterface(sock, physical ? m_ProbeInterface : 0))
                {
                    m_LastTxErr.store(WSAGetLastError(), std::memory_order_relaxed);
                    return false;
                }
                m_ProbeInterfaceApplied = physical;
            }
        }
        const char* ptr = reinterpret_cast<const char*>(data);
        int iLen = static_cast<int>(len);
        int sent = sendto(sock, ptr, iLen, 0, reinterpret_cast<const sockaddr*>(&target), addrLen);
        if (sent == SOCKET_ERROR && WSAGetLastError() == WSAEWOULDBLOCK)
        {
            Sleep(0);
            sent = sendto(sock, ptr, iLen, 0, reinterpret_cast<const sockaddr*>(&target), addrLen);
        }
        if (sent != iLen)
        {
            const int err = (sent == SOCKET_ERROR) ? WSAGetLastError() : 0;
            m_LastTxErr.store(err, std::memory_order_relaxed);
            const uint64_t cnt = m_TxErrCount.fetch_add(1, std::memory_order_relaxed) + 1;
            if (cnt <= 5 || (cnt % 200) == 0)
            {
                OSM_LOG_WARN("OsmiumTransport RawSendTo failed (count=%llu, len=%d, sent=%d, wsa=%d)",
                             cnt, iLen, sent, err);
            }
            return false;
        }
        return true;
    }

    bool OsmiumTransport::EncryptFrameWithEncKey(const uint8_t* plain, size_t plainLen, uint8_t* outWire,
                                                 size_t& outWireLen)
    {
        if (!m_EncKey) return false;

        outWireLen = sizeof(proto::EncryptedFrameHeader) + plainLen;
        auto* hdr = reinterpret_cast<proto::EncryptedFrameHeader*>(outWire);
        memcpy(hdr->magic, proto::kMagic, 4);
        hdr->version = proto::kVersion;
        hdr->msgType = static_cast<uint8_t>(proto::WireMsgType::EncryptedData);

        const uint64_t seq64 = m_SendSequence.fetch_add(1, std::memory_order_relaxed);
        hdr->flags = static_cast<uint16_t>((seq64 >> 32) & 0xFFFFU);
        hdr->sequence = static_cast<uint32_t>(seq64 & 0xFFFFFFFFULL);

        memcpy(hdr->nonce, m_NoncePrefix, 4);
        hdr->nonce[4] = static_cast<uint8_t>(m_LocalRole);
        for (int i = 0; i < 7; ++i)
        {
            hdr->nonce[5 + i] = static_cast<uint8_t>((seq64 >> (i * 8)) & 0xFFU);
        }

        BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO authInfo;
        BCRYPT_INIT_AUTH_MODE_INFO(authInfo);
        authInfo.pbNonce = hdr->nonce;
        authInfo.cbNonce = sizeof(hdr->nonce);
        authInfo.pbAuthData = reinterpret_cast<PUCHAR>(hdr);
        authInfo.cbAuthData = 12;
        authInfo.pbTag = hdr->tag;
        authInfo.cbTag = sizeof(hdr->tag);

        ULONG cbResult = 0;
        NTSTATUS st = BCryptEncrypt(
            m_EncKey,
            const_cast<PUCHAR>(plain),
            static_cast<ULONG>(plainLen),
            &authInfo,
            nullptr,
            0,
            outWire + sizeof(proto::EncryptedFrameHeader),
            static_cast<ULONG>(plainLen),
            &cbResult,
            0);

        return BCRYPT_SUCCESS(st);
    }

    bool OsmiumTransport::FramePlaintext(const uint8_t* plain, size_t plainLen, uint8_t* outWire, size_t& outWireLen)
    {
        outWireLen = sizeof(proto::EncryptedFrameHeader) + plainLen;
        auto* hdr = reinterpret_cast<proto::EncryptedFrameHeader*>(outWire);
        memset(hdr, 0, sizeof(*hdr));
        memcpy(hdr->magic, proto::kMagic, 4);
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
            memcpy(outWire + sizeof(proto::EncryptedFrameHeader), plain, plainLen);
        }
        return true;
    }

    void OsmiumTransport::ResetPathQualityLocked()
    {
        m_WinStartMs = m_WinRecv = m_WinLost = m_PrevWinRecv = m_PrevWinLost = 0;
        m_RecentLossX100.store(0, std::memory_order_relaxed);
        m_RecentReceivedSamples.store(0, std::memory_order_relaxed);
        m_RecentLossSampleMs.store(0, std::memory_order_relaxed);
        m_LastPacketLossMs.store(0, std::memory_order_relaxed);
        m_LastRttMs.store(0, std::memory_order_relaxed);
        m_VideoReassemblyStalled.store(false, std::memory_order_relaxed);
        m_VideoRelayRecoveryRoute.store(0, std::memory_order_release);
        m_P2pQuality.Reset();
        m_MediaPathChangedAtUs = NowMicros();
    }

    void OsmiumTransport::SwitchMediaPath(int32_t route, bool resetPacketTotals, relaypath::FirstDirectPacket* first)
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
        m_PathMigrations.fetch_add(1, std::memory_order_release);
    }

    relaypath::P2pFailure OsmiumTransport::MainlandP2pFailure() const
    {
        const auto route = static_cast<TransportRoute>(GetTransportRoute());
        if ((route != TransportRoute::P2pIPv4 && route != TransportRoute::PublicIPv6) ||
            !m_AutomaticRelayFallback.load(std::memory_order_acquire) || !IsEncryptionEnabled() ||
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) == 0) return relaypath::P2pFailure::None;
        return m_P2pQuality.Failure(NowMillis());
    }

    void OsmiumTransport::RecordVideoPing(uint64_t sentUs, uint32_t completedFrames)
    {
        if (!m_P2pQuality.Enabled()) return;
        std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
        const auto route = static_cast<TransportRoute>(GetTransportRoute());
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

    bool OsmiumTransport::RecordPongRtt(uint64_t sentAtUs, uint64_t receivedAtUs, uint8_t flags, uint16_t progress)
    {
        std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
        if (sentAtUs < m_MediaPathChangedAtUs || receivedAtUs < sentAtUs) return false;
        const auto rtt = static_cast<uint32_t>(std::clamp<uint64_t>((receivedAtUs - sentAtUs) / 1000, 1, 65535));
        RecordRttMs(rtt);
        m_P2pQuality.Pong(sentAtUs, rtt, flags, progress);
        return true;
    }

    bool OsmiumTransport::RecordReceivedSequence(uint64_t seq, bool viaRelay)
    {
        std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
        if (!m_ReplayWindow.Accept(seq))
        {
            m_SeqRejectCount.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        if (m_MaxRecvSeq == 0 && viaRelay != m_RelayMode.load(std::memory_order_relaxed)) return true;

        uint64_t newlyLost = 0;
        if (m_MaxRecvSeq == 0)
        {
            m_FirstRecvSeq = seq;
            m_MaxRecvSeq = seq;
            m_MaxRecvSeqAtomic.store(seq, std::memory_order_relaxed);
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
            m_MaxRecvSeq = seq;
            m_MaxRecvSeqAtomic.store(seq, std::memory_order_relaxed);
            if (newlyLost > 0) m_LostPacketCount.fetch_add(newlyLost, std::memory_order_relaxed);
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
                                     ? static_cast<uint32_t>((std::min<uint64_t>)(
                                         10000ULL, ((m_WinLost + m_PrevWinLost) * 10000ULL) / winTotal))
                                     : 0U;
        m_RecentReceivedSamples.store(m_WinRecv + m_PrevWinRecv, std::memory_order_relaxed);
        m_RecentLossX100.store(pctX100, std::memory_order_relaxed);
        m_RecentLossSampleMs.store(nowMs, std::memory_order_release);
        if (newlyLost) m_LastPacketLossMs.store(nowMs, std::memory_order_release);
        return true;
    }

    bool OsmiumTransport::UnframePlaintext(
        const uint8_t* wire, size_t wireLen, std::vector<uint8_t>& outPlain, bool viaRelay)
    {
        if (wireLen < sizeof(proto::EncryptedFrameHeader)) return false;

        const auto* hdr = reinterpret_cast<const proto::EncryptedFrameHeader*>(wire);
        if (memcmp(hdr->magic, proto::kMagic, 4) != 0 ||
            hdr->version != proto::kVersion ||
            hdr->msgType != static_cast<uint8_t>(proto::WireMsgType::PlainData))
        {
            return false;
        }

        const uint8_t expectedPeerRole = (m_LocalRole == proto::PeerRole::Client)
                                             ? static_cast<uint8_t>(proto::PeerRole::Host)
                                             : static_cast<uint8_t>(proto::PeerRole::Client);
        if (hdr->nonce[4] != expectedPeerRole)
        {
            return false;
        }

        const uint64_t seq = (static_cast<uint64_t>(hdr->flags) << 32) | static_cast<uint64_t>(hdr->sequence);
        if (seq == 0) return false;
        for (int i = 0; i < 6; ++i)
        {
            if (hdr->nonce[5 + i] != static_cast<uint8_t>((seq >> (i * 8)) & 0xFFU))
            {
                return false;
            }
        }

        const bool qualityProbe = wireLen > sizeof(proto::EncryptedFrameHeader) &&
            wire[sizeof(proto::EncryptedFrameHeader)] == static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe);
        if ((qualityProbe && !m_QualityProbe) || !RecordReceivedSequence(seq, viaRelay)) return false;

        size_t bodyLen = wireLen - sizeof(proto::EncryptedFrameHeader);
        outPlain.resize(bodyLen);
        if (bodyLen > 0)
        {
            memcpy(outPlain.data(), wire + sizeof(proto::EncryptedFrameHeader), bodyLen);
        }
        return true;
    }

    bool OsmiumTransport::DecryptFrame(
        const uint8_t* wire, size_t wireLen, std::vector<uint8_t>& outPlain, bool viaRelay)
    {
        if (wireLen < sizeof(proto::EncryptedFrameHeader)) return false;

        const auto* hdr = reinterpret_cast<const proto::EncryptedFrameHeader*>(wire);
        if (memcmp(hdr->magic, proto::kMagic, 4) != 0 ||
            hdr->version != proto::kVersion ||
            hdr->msgType != static_cast<uint8_t>(proto::WireMsgType::EncryptedData))
        {
            m_LastDecryptFailStage.store(1, std::memory_order_relaxed);
            m_DecryptFailCount.fetch_add(1, std::memory_order_relaxed);
            return false;
        }

        const uint8_t expectedPeerRole = (m_LocalRole == proto::PeerRole::Client)
                                             ? static_cast<uint8_t>(proto::PeerRole::Host)
                                             : static_cast<uint8_t>(proto::PeerRole::Client);
        if (hdr->nonce[4] != expectedPeerRole)
        {
            m_LastDecryptFailStage.store(2, std::memory_order_relaxed);
            m_DecryptFailCount.fetch_add(1, std::memory_order_relaxed);
            return false;
        }

        const uint64_t seq = (static_cast<uint64_t>(hdr->flags) << 32) | static_cast<uint64_t>(hdr->sequence);
        if (seq == 0)
        {
            m_LastDecryptFailStage.store(3, std::memory_order_relaxed);
            m_DecryptFailCount.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        for (int i = 0; i < 6; ++i)
        {
            if (hdr->nonce[5 + i] != static_cast<uint8_t>((seq >> (i * 8)) & 0xFFU))
            {
                m_LastDecryptFailStage.store(3, std::memory_order_relaxed);
                m_DecryptFailCount.fetch_add(1, std::memory_order_relaxed);
                return false;
            }
        }

        size_t cipherLen = wireLen - sizeof(proto::EncryptedFrameHeader);
        outPlain.resize(cipherLen);

        {
            std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
            if (!m_DecKey)
            {
                m_LastDecryptFailStage.store(4, std::memory_order_relaxed);
                m_DecryptFailCount.fetch_add(1, std::memory_order_relaxed);
                return false;
            }

            BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO authInfo;
            BCRYPT_INIT_AUTH_MODE_INFO(authInfo);
            authInfo.pbNonce = const_cast<PUCHAR>(hdr->nonce);
            authInfo.cbNonce = sizeof(hdr->nonce);
            authInfo.pbAuthData = const_cast<PUCHAR>(wire);
            authInfo.cbAuthData = 12;
            authInfo.pbTag = const_cast<PUCHAR>(hdr->tag);
            authInfo.cbTag = sizeof(hdr->tag);

            ULONG cbResult = 0;
            NTSTATUS st = BCryptDecrypt(
                m_DecKey,
                const_cast<PUCHAR>(wire + sizeof(proto::EncryptedFrameHeader)),
                static_cast<ULONG>(cipherLen),
                &authInfo,
                nullptr,
                0,
                outPlain.data(),
                static_cast<ULONG>(cipherLen),
                &cbResult,
                0);

            if (!BCRYPT_SUCCESS(st))
            {
                m_LastDecryptFailStage.store(5, std::memory_order_relaxed);
                m_LastDecryptNtStatus.store(static_cast<uint32_t>(st), std::memory_order_relaxed);
                const uint64_t cnt = m_DecryptFailCount.fetch_add(1, std::memory_order_relaxed) + 1;
                if (cnt <= 5 || (cnt % 100) == 0)
                {
                    OSM_LOG_WARN("OsmiumTransport BCryptDecrypt failed (count=%llu, st=0x%08X, wireLen=%zu, seq=%llu)",
                                 cnt, static_cast<uint32_t>(st), wireLen, seq);
                }
                return false;
            }
            outPlain.resize(cbResult);
        }

        if (!m_QualityProbe && !outPlain.empty() &&
            outPlain[0] == static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe)) return false;
        if (!RecordReceivedSequence(seq, viaRelay))
        {
            m_LastDecryptFailStage.store(6, std::memory_order_relaxed);
            return false;
        }
        return true;
    }

    bool OsmiumTransport::EnableRelay(
        const uint8_t sessionToken[16],
        proto::PeerRole localRole,
        RelaySendFunc sendFn,
        const char* endpointLabel)
    {
        if (IsLanPath() || !sessionToken || !sendFn || m_Closed.load()) return false;

        std::unique_lock<std::mutex> upgradeLock(m_UpgradeMutex);
        if (m_Closed.load() || IsLanPath()) return false;
        if (localRole == proto::PeerRole::Client && !m_RelayPreferred &&
            (GetPeerCaps() & proto::kPeerCapAdaptiveRoute) != 0 && !m_RelayMode.load(std::memory_order_acquire))
            m_RelayRetry.OnFallback(NowMillis());
        m_RelayRebinding.store(true, std::memory_order_release);
        if (m_ActiveUpgradeProbe) m_ActiveUpgradeProbe->m_ProbeCancelled.store(true, std::memory_order_release);
        StopKcp();
        memcpy(m_SessionToken, sessionToken, 16);
        m_LocalRole = localRole;
        RefreshSessionKeyForRole();

        SOCKET s4 = m_Sock4;
        SOCKET s6 = m_Sock6;
        m_Sock4 = INVALID_SOCKET;
        m_Sock6 = INVALID_SOCKET;
        m_ActiveSock = INVALID_SOCKET;
        m_UdpConnected.store(false, std::memory_order_release);
        m_PunchAttemptCount = 0;
        CloseExtraSockets();
        CloseExtraV6Sockets();
        if (m_PortMap.mapped)
        {
            portmap::PortMapResult pm = m_PortMap;
            m_PortMap.mapped = false;
            portmap::UnmapUdp(pm);
        }
        if (s4 != INVALID_SOCKET) closesocket(s4);
        if (s6 != INVALID_SOCKET && s6 != s4) closesocket(s6);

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
            m_RelayFreePool.clear();
            m_RelayPendingCount.store(0, std::memory_order_release);
        }
        {
            std::lock_guard<std::mutex> fnl(m_RelaySendMutex);
            m_RelayQueuePressure.store(false, std::memory_order_relaxed);
            m_RelayFrameDrop.store(false, std::memory_order_relaxed);
            m_RelaySendFn = std::move(sendFn);
        }
        {
            std::lock_guard<std::mutex> st(m_StatsMutex);
            m_RelayEndpointStr = (endpointLabel && *endpointLabel) ? endpointLabel : "Cloud Relay (HTTPS)";
        }

        m_ActiveLocalPort.store(0);
        SwitchMediaPath(static_cast<int32_t>(TransportRoute::CloudRelay), true);
        m_RelayRebinding.store(false, std::memory_order_release);
        upgradeLock.unlock();
        m_UpgradeCv.notify_all();
        m_Connected.store(true, std::memory_order_release);
        OSM_LOG_INFO("OsmiumTransport switched to Cloud Relay (HTTPS) mode");
        MaybeStartUpgradeLoop();
        return true;
    }

    bool OsmiumTransport::PushRelayPacket(const uint8_t* data, size_t len)
    {
        if ((!m_RelayMode.load(std::memory_order_acquire) && m_DirectPromotedAt.load(std::memory_order_acquire) == 0) ||
            m_Closed.load() || !data || len < 8 || len > 32768)
        {
            return false;
        }
        {
            std::lock_guard<std::mutex> ql(m_RelayRecvMutex);
            if (m_RelayRecvQueue.size() >= 1024)
            {
                const uint64_t drops = m_RelayQueueDropCount.fetch_add(1, std::memory_order_relaxed) + 1;
                if (drops <= 5 || (drops % 100) == 0)
                {
                    OSM_LOG_WARN("OsmiumTransport relay recv queue overflow (drops=%llu)", drops);
                }
                auto dropped = std::move(m_RelayRecvQueue.front());
                m_RelayRecvQueue.pop_front();
                if (m_RelayFreePool.size() < 128 && dropped.capacity() <= 36864)
                {
                    dropped.clear();
                    m_RelayFreePool.push_back(std::move(dropped));
                }
            }
            std::vector<uint8_t> buf;
            if (!m_RelayFreePool.empty())
            {
                buf = std::move(m_RelayFreePool.back());
                m_RelayFreePool.pop_back();
            }
            buf.assign(data, data + len);
            m_RelayRecvQueue.push_back(std::move(buf));
            m_RelayPendingCount.store(static_cast<uint32_t>(m_RelayRecvQueue.size()), std::memory_order_release);
        }
        m_RelayRecvCv.notify_one();
        return true;
    }

    bool OsmiumTransport::PushRelayBatch(const uint8_t* batchData, size_t batchLen)
    {
        if ((!m_RelayMode.load(std::memory_order_acquire) && m_DirectPromotedAt.load(std::memory_order_acquire) == 0) ||
            m_Closed.load() || !batchData || batchLen < 10)
        {
            return false;
        }

        size_t pushed = 0;
        {
            std::lock_guard<std::mutex> ql(m_RelayRecvMutex);
            size_t pos = 0;
            while (pos + 2 <= batchLen)
            {
                const uint16_t pktLen = static_cast<uint16_t>(batchData[pos]) |
                    (static_cast<uint16_t>(batchData[pos + 1]) << 8);
                pos += 2;
                if (pktLen == 0 || pos + pktLen > batchLen) break;
                if (pktLen < 8 || pktLen > 32768)
                {
                    pos += pktLen;
                    continue;
                }

                if (m_RelayRecvQueue.size() >= 1024)
                {
                    auto dropped = std::move(m_RelayRecvQueue.front());
                    m_RelayRecvQueue.pop_front();
                    if (m_RelayFreePool.size() < 128 && dropped.capacity() <= 36864)
                    {
                        dropped.clear();
                        m_RelayFreePool.push_back(std::move(dropped));
                    }
                }

                std::vector<uint8_t> buf;
                if (!m_RelayFreePool.empty())
                {
                    buf = std::move(m_RelayFreePool.back());
                    m_RelayFreePool.pop_back();
                }
                buf.assign(batchData + pos, batchData + pos + pktLen);
                m_RelayRecvQueue.push_back(std::move(buf));
                pushed++;
                pos += pktLen;
            }
            if (pushed > 0)
            {
                m_RelayPendingCount.store(static_cast<uint32_t>(m_RelayRecvQueue.size()), std::memory_order_release);
            }
        }

        if (pushed > 0)
        {
            m_RelayRecvCv.notify_one();
            return true;
        }
        return false;
    }

    void OsmiumTransport::SetKcpEnabled(bool enabled)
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

    int32_t OsmiumTransport::GetAuxKcpWaitSnd()
    {
        if (!m_KcpActive.load(std::memory_order_acquire)) return 0;
        std::lock_guard<std::mutex> kl(m_KcpMutex);
        return m_KcpAux ? static_cast<int32_t>(m_KcpAux->WaitSnd()) : 0;
    }

    void OsmiumTransport::StartKcp()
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
            const int kcpInterval = std::clamp(GetAdvancedTuning().kcpIntervalMs.load(std::memory_order_relaxed), 5, 40);
            const int kcpMinRto = std::clamp(GetAdvancedTuning().kcpMinRtoMs.load(std::memory_order_relaxed), 10, 100);
            const int kcpWnd = std::clamp(GetAdvancedTuning().kcpWndSize.load(std::memory_order_relaxed), 32, 512);
            if (!m_KcpCtrl)
            {
                m_KcpCtrl = std::make_unique<kcp::KcpSession>(proto::kKcpConvControl);
                m_KcpCtrl->SetMtu(proto::kKcpMtu);
                m_KcpCtrl->SetNoDelay(1, kcpInterval, 2, 1);
                m_KcpCtrl->SetMinRto(kcpMinRto);
                m_KcpCtrl->SetWndSize(kcpWnd, kcpWnd);
            }
            if (!m_KcpAux)
            {
                m_KcpAux = std::make_unique<kcp::KcpSession>(proto::kKcpConvAux);
                m_KcpAux->SetMtu(proto::kKcpMtu);
                m_KcpAux->SetNoDelay(1, kcpInterval, 2, 0);
                m_KcpAux->SetMinRto(kcpMinRto + 10);
                m_KcpAux->SetWndSize(kcpWnd, std::min(1024, kcpWnd * 2));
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
            m_KcpPumpThread = std::thread(&OsmiumTransport::KcpPumpLoop, this);
        }
        m_KcpPumpCv.notify_one();
    }

    void OsmiumTransport::StopKcp()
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

    void OsmiumTransport::SendKcpSegments(const std::vector<std::vector<uint8_t>>& segments)
    {
        if (segments.empty() || m_Closed.load(std::memory_order_acquire) || m_RelayMode.load(std::memory_order_acquire))
        {
            return;
        }
        alignas(8) uint8_t pktBuf[sizeof(proto::AppPacketHeader) + 2048];
        for (const auto& seg : segments)
        {
            if (seg.empty()) continue;
            m_KcpTxSegCount.fetch_add(1, std::memory_order_relaxed);
            if (seg.size() <= 2048)
            {
                memset(pktBuf, 0, sizeof(proto::AppPacketHeader));
                memcpy(pktBuf + sizeof(proto::AppPacketHeader), seg.data(), seg.size());
                SendRawEncrypted(proto::AppPacketType::KcpSegment, pktBuf,
                                 sizeof(proto::AppPacketHeader) + seg.size());
            }
            else
            {
                std::vector<uint8_t> dynBuf(sizeof(proto::AppPacketHeader) + seg.size(), 0);
                memcpy(dynBuf.data() + sizeof(proto::AppPacketHeader), seg.data(), seg.size());
                SendRawEncrypted(proto::AppPacketType::KcpSegment, dynBuf.data(), dynBuf.size());
            }
        }
    }

    void OsmiumTransport::KcpPumpLoop()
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

    bool OsmiumTransport::HandleIncomingKcpSegment(
        const uint8_t* segData,
        size_t segLen,
        std::vector<uint8_t>& outPlaintext)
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
        m_KcpRxSegCount.fetch_add(1, std::memory_order_relaxed);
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
                outPlaintext = std::move(m_KcpDeliveredQueue.front());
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

    bool OsmiumTransport::SendEncrypted(
        proto::AppPacketType pktType,
        const void* payload,
        size_t payloadLen)
    {
        if (!payload || payloadLen < sizeof(proto::AppPacketHeader)) return false;
        const bool isRelay = m_RelayMode.load(std::memory_order_acquire);
        if (!m_Connected.load() || m_Closed.load() || (!isRelay && m_ActiveSock == INVALID_SOCKET)) return false;

        if (!isRelay && m_KcpActive.load(std::memory_order_acquire))
        {
            const uint32_t conv = proto::SelectKcpChannel(pktType, payload, payloadLen);
            if (conv != 0)
            {
                std::vector<uint8_t> appMsg(payloadLen);
                memcpy(appMsg.data(), payload, payloadLen);
                appMsg[0] = static_cast<uint8_t>(pktType);

                std::vector<std::vector<uint8_t>> outSegs;
                bool sent = false;
                {
                    std::lock_guard<std::mutex> kl(m_KcpMutex);
                    kcp::KcpSession* sess = (conv == proto::kKcpConvControl) ? m_KcpCtrl.get() : m_KcpAux.get();
                    if (sess)
                    {
                        const uint32_t nowMs = static_cast<uint32_t>(NowMillis());
                        if (conv == proto::kKcpConvControl &&
                            proto::IsDroppableStalePress(pktType, appMsg.data(), appMsg.size()) &&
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

        return SendRawEncrypted(pktType, payload, payloadLen);
    }

    bool OsmiumTransport::SendRawEncrypted(
        proto::AppPacketType pktType,
        const void* payload,
        size_t payloadLen,
        bool forceRelay)
    {
        if (!payload || payloadLen < sizeof(proto::AppPacketHeader)) return false;
        const bool isRelay = forceRelay || m_RelayMode.load(std::memory_order_acquire);
        const SOCKET activeSock = m_ActiveSock.load(std::memory_order_acquire);
        if (!m_Connected.load(std::memory_order_acquire) || m_Closed.load(std::memory_order_acquire) ||
            (!isRelay && activeSock == INVALID_SOCKET))
        {
            return false;
        }


        int32_t dropGroupId = 0;
        if (isRelay)
        {
            if (pktType == proto::AppPacketType::AudioFrame ||
                pktType == proto::AppPacketType::ClientMicAudioFrame)
            {
                dropGroupId = -1;
            }
            else if (pktType == proto::AppPacketType::VideoChunk && payloadLen >= sizeof(proto::VideoChunkHeader))
            {
                const auto* vhdr = reinterpret_cast<const proto::VideoChunkHeader*>(payload);
                const uint32_t g = vhdr->frameId & 0x3FFFFFFFU;
                if (vhdr->isKeyFrame == 0)
                {
                    dropGroupId = static_cast<int32_t>(g == 0 ? 1U : g);
                }
                else
                {
                    dropGroupId = -static_cast<int32_t>(g + 2U);
                }
            }
        }

        constexpr size_t kFastStackPlainCap = 17408;
        alignas(16) uint8_t stackPlain[kFastStackPlainCap];
        alignas(16) uint8_t stackWire[sizeof(proto::EncryptedFrameHeader) + kFastStackPlainCap];
        std::vector<uint8_t> dynPlain;
        std::vector<uint8_t> dynWire;

        uint8_t* plainPtr = nullptr;
        uint8_t* wireBuf = nullptr;
        if (payloadLen <= kFastStackPlainCap)
        {
            plainPtr = stackPlain;
            wireBuf = stackWire;
        }
        else
        {
            dynPlain.resize(payloadLen);
            dynWire.resize(sizeof(proto::EncryptedFrameHeader) + payloadLen);
            plainPtr = dynPlain.data();
            wireBuf = dynWire.data();
        }

        memcpy(plainPtr, payload, payloadLen);
        reinterpret_cast<proto::AppPacketHeader*>(plainPtr)->type = static_cast<uint8_t>(pktType);

        size_t wireLen = 0;
        bool ok = false;
        {
            std::lock_guard<std::mutex> lock(m_SendMutex);
            const bool useEncryption = m_EncryptionEnabled.load(std::memory_order_acquire);
            if ((useEncryption && !m_EncKey) || (!useEncryption && pktType == proto::AppPacketType::InputLockPin) ||
                m_Closed.load(std::memory_order_acquire))
            {
                if (payloadLen <= 256 || pktType == proto::AppPacketType::AuthRequest)
                {
                    SecureZeroMemory(plainPtr, payloadLen);
                }
                return false;
            }
            ok = useEncryption
                     ? EncryptFrameWithEncKey(plainPtr, payloadLen, wireBuf, wireLen)
                     : FramePlaintext(plainPtr, payloadLen, wireBuf, wireLen);
        }

        if (payloadLen <= 256 || pktType == proto::AppPacketType::AuthRequest)
        {
            SecureZeroMemory(plainPtr, payloadLen);
        }
        if (!ok)
        {
            return false;
        }


        if (forceRelay || m_RelayMode.load(std::memory_order_acquire))
        {
            RelaySendFunc fn;
            {
                std::lock_guard<std::mutex> rl(m_RelaySendMutex);
                fn = m_RelaySendFn;
            }
            if (fn && !m_Closed.load(std::memory_order_acquire))
            {
                const int result = fn(wireBuf, wireLen, dropGroupId);
                constexpr int queuedAfterFrameDrop = 3;
                if (result == queuedAfterFrameDrop) m_RelayFrameDrop.store(true, std::memory_order_relaxed);
                if (result == 2 || result == queuedAfterFrameDrop)
                    m_RelayQueuePressure.store(true, std::memory_order_relaxed);
                return result != 0;
            }
            if (forceRelay || m_RelayMode.load(std::memory_order_acquire)) return false;
        }

        if (pktType == proto::AppPacketType::VideoChunk &&
            payloadLen > sizeof(proto::VideoChunkHeader) + proto::kMaxLanVideoChunkPayload) return false;

        {
            std::lock_guard<std::mutex> sockLock(m_SocketSendMutex);
            const SOCKET sendSock = m_ActiveSock.load(std::memory_order_acquire);
            if (sendSock == INVALID_SOCKET || m_Closed.load(std::memory_order_acquire) ||
                m_RelayMode.load(std::memory_order_acquire))
            {
                return false;
            }

            if (m_UdpConnected.load(std::memory_order_acquire))
            {
                const char* ptr = reinterpret_cast<const char*>(wireBuf);
                const int iLen = static_cast<int>(wireLen);
                int sent = send(sendSock, ptr, iLen, 0);
                if (sent == SOCKET_ERROR && WSAGetLastError() == WSAEWOULDBLOCK)
                {
                    SwitchToThread();
                    sent = send(sendSock, ptr, iLen, 0);
                }
                if (sent != iLen)
                {
                    const int err = (sent == SOCKET_ERROR) ? WSAGetLastError() : 0;
                    m_LastTxErr.store(err, std::memory_order_relaxed);
                    const uint64_t cnt = m_TxErrCount.fetch_add(1, std::memory_order_relaxed) + 1;
                    if (cnt <= 5 || (cnt % 200) == 0)
                    {
                        OSM_LOG_WARN("OsmiumTransport UDP send failed (count=%llu, len=%d, sent=%d, wsa=%d)",
                                     cnt, iLen, sent, err);
                    }
                    return false;
                }
            }
            else
            {
                sockaddr_storage peer{};
                int peerLen = 0;
                {
                    std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
                    peer = m_PeerDirectAddr;
                    peerLen = m_PeerDirectAddrLen;
                }
                if (!RawSendTo(sendSock, peer, peerLen, wireBuf, wireLen)) return false;
            }
        }
        m_UdpTxDatagrams.fetch_add(1, std::memory_order_relaxed);
        m_UdpTxBytes.fetch_add(wireLen, std::memory_order_relaxed);
        m_LastDirectTxMs.store(NowMillis(), std::memory_order_relaxed);
        return true;
    }

    bool OsmiumTransport::SendEncryptedDontFragment(
        proto::AppPacketType pktType,
        const void* payload,
        size_t payloadLen,
        bool* outTooBig)
    {
        if (outTooBig) *outTooBig = false;
        if (!payload || payloadLen < sizeof(proto::AppPacketHeader)) return false;
        if (m_RelayMode.load(std::memory_order_acquire)) return false;
        if (!m_Connected.load(std::memory_order_acquire) || m_Closed.load(std::memory_order_acquire) ||
            m_ActiveSock.load(std::memory_order_acquire) == INVALID_SOCKET)
        {
            return false;
        }

        std::vector<uint8_t> plain(payloadLen);
        std::vector<uint8_t> wire(sizeof(proto::EncryptedFrameHeader) + payloadLen);
        memcpy(plain.data(), payload, payloadLen);
        reinterpret_cast<proto::AppPacketHeader*>(plain.data())->type = static_cast<uint8_t>(pktType);

        size_t wireLen = 0;
        {
            std::lock_guard<std::mutex> lock(m_SendMutex);
            const bool useEncryption = m_EncryptionEnabled.load(std::memory_order_acquire);
            if ((useEncryption && !m_EncKey) || m_Closed.load(std::memory_order_acquire))
                return false;
            const bool ok = useEncryption
                                ? EncryptFrameWithEncKey(plain.data(), payloadLen, wire.data(), wireLen)
                                : FramePlaintext(plain.data(), payloadLen, wire.data(), wireLen);
            if (!ok) return false;
        }

        {
            std::lock_guard<std::mutex> sockLock(m_SocketSendMutex);
            const SOCKET sendSock = m_ActiveSock.load(std::memory_order_acquire);
            if (sendSock == INVALID_SOCKET || m_Closed.load(std::memory_order_acquire) ||
                m_RelayMode.load(std::memory_order_acquire))
            {
                return false;
            }

            sockaddr_storage peer{};
            int peerLen = 0;
            {
                std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
                peer = m_PeerDirectAddr;
                peerLen = m_PeerDirectAddrLen;
            }
            const bool isIpv6 = (peer.ss_family == AF_INET6);
            const bool requiresDf = payloadLen > sizeof(proto::MtuProbeHeader);

            DWORD dfOn = 1;
            DWORD dfOff = 0;
            bool dfToggled = false;
            if (!isIpv6)
            {
                dfToggled = (setsockopt(sendSock, IPPROTO_IP, IP_DONTFRAGMENT,
                                        reinterpret_cast<const char*>(&dfOn), sizeof(dfOn)) == 0);
            }
#ifdef IPV6_DONTFRAG
            else
            {
                dfToggled = (setsockopt(sendSock, IPPROTO_IPV6, IPV6_DONTFRAG,
                                        reinterpret_cast<const char*>(&dfOn), sizeof(dfOn)) == 0);
            }
#endif
            if (requiresDf && !dfToggled)
            {
                return false;
            }

            const char* ptr = reinterpret_cast<const char*>(wire.data());
            const int iLen = static_cast<int>(wireLen);
            int sent = SOCKET_ERROR;
            bool didSend = false;
            if (m_UdpConnected.load(std::memory_order_acquire))
            {
                didSend = true;
                sent = send(sendSock, ptr, iLen, 0);
            }
            else if (peerLen > 0)
            {
                didSend = true;
                sent = sendto(sendSock, ptr, iLen, 0, reinterpret_cast<const sockaddr*>(&peer), peerLen);
            }
            const int err = (didSend && sent == SOCKET_ERROR) ? WSAGetLastError() : 0;

            if (dfToggled)
            {
                if (!isIpv6)
                {
                    setsockopt(sendSock, IPPROTO_IP, IP_DONTFRAGMENT,
                               reinterpret_cast<const char*>(&dfOff), sizeof(dfOff));
                }
#ifdef IPV6_DONTFRAG
                else
                {
                    setsockopt(sendSock, IPPROTO_IPV6, IPV6_DONTFRAG,
                               reinterpret_cast<const char*>(&dfOff), sizeof(dfOff));
                }
#endif
            }

            if (!didSend || sent != iLen)
            {
                if (err == WSAEMSGSIZE && outTooBig) *outTooBig = true;
                return false;
            }
        }

        m_UdpTxDatagrams.fetch_add(1, std::memory_order_relaxed);
        m_UdpTxBytes.fetch_add(wireLen, std::memory_order_relaxed);
        m_LastDirectTxMs.store(NowMillis(), std::memory_order_relaxed);
        return true;
    }

    void OsmiumTransport::OpenPathForMigrationIfSilent(SOCKET sock, uint64_t nowMs)
    {
        constexpr uint64_t kMigrationSilenceMs = 1500;
        if (m_LanOnly || !m_EncryptionEnabled.load(std::memory_order_acquire) ||
            !m_UdpConnected.load(std::memory_order_acquire))
            return;
        const uint64_t lastMs = m_LastAuthRxMs.load(std::memory_order_relaxed);
        if (lastMs == 0 || nowMs < lastMs || nowMs - lastMs < kMigrationSilenceMs) return;


        sockaddr_storage none{};
        int noneLen = 0;
        {
            std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
            none.ss_family = m_PeerDirectAddr.ss_family;
            noneLen = m_PeerDirectAddrLen;
        }
        if (connect(sock, reinterpret_cast<const sockaddr*>(&none), noneLen) != 0) return;
        m_UdpConnected.store(false, std::memory_order_release);
        OSM_LOG_WARN("OsmiumTransport peer silent for %llums; direct path open for migration", nowMs - lastMs);
    }

    void OsmiumTransport::AdoptPeerAddress(SOCKET sock, const sockaddr_storage& from, int fromLen, bool allowChange)
    {
        if (m_LanOnly || fromLen <= 0) return;
        std::string oldEp;
        std::string newEp;
        bool changed = false;
        {
            std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
            if (from.ss_family != m_PeerDirectAddr.ss_family) return;
            if (m_QualityProbe && IsSameAddr(from, m_PeerDirectAddr)) return;
            oldEp = SockAddrToString(m_PeerDirectAddr);
            newEp = SockAddrToString(from);
            changed = (oldEp != newEp);

            if (changed && !allowChange) return;
            if (changed)
            {
                m_PeerDirectAddr = from;
                m_PeerDirectAddrLen = fromLen;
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
        if (connect(sock, reinterpret_cast<const sockaddr*>(&from), fromLen) == 0)
        {
            m_UdpConnected.store(true, std::memory_order_release);
        }
        if (changed)
        {
            {
                std::lock_guard<std::mutex> lock(m_RecvCryptoMutex);
                ResetPathQualityLocked();
            }
            m_PathMigrations.fetch_add(1, std::memory_order_relaxed);
            OSM_LOG_INFO("OsmiumTransport peer path migrated %s -> %s", oldEp.c_str(), newEp.c_str());
        }
        else
        {
            OSM_LOG_INFO("OsmiumTransport peer %s reachable again; direct path re-associated", newEp.c_str());
        }
    }

    int OsmiumTransport::ReceiveEncrypted(std::vector<uint8_t>& outPlaintext, int timeoutMs, OsmiumTransport* handoff)
    {
        if (m_Closed.load()) return -1;
        if (m_RelayRebinding.load(std::memory_order_acquire)) return 0;

        if (m_RelayMode.load(std::memory_order_acquire)) TickDirectPath();

        if (!m_RelayMode.load(std::memory_order_acquire) && m_KcpActive.load(std::memory_order_acquire))
        {
            std::lock_guard<std::mutex> kl(m_KcpMutex);
            if (!m_KcpDeliveredQueue.empty())
            {
                outPlaintext = std::move(m_KcpDeliveredQueue.front());
                m_KcpDeliveredQueue.pop_front();
                return static_cast<int>(outPlaintext.size());
            }
        }

        if (m_RelayMode.load(std::memory_order_acquire) ||
            m_RelayPendingCount.load(std::memory_order_acquire) > 0)
        {
            const bool nonBlocking = (timeoutMs <= 0);
            const auto deadline = nonBlocking
                                      ? std::chrono::steady_clock::time_point{}
                                      : (std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs));
            while (!m_Closed.load())
            {
                std::vector<uint8_t> pkt;
                {
                    std::unique_lock<std::mutex> ql(m_RelayRecvMutex);
                    if (m_RelayRecvQueue.empty())
                    {
                        if (!m_RelayMode.load(std::memory_order_acquire)) break;
                        if (nonBlocking) return 0;
                        if (!m_RelayRecvCv.wait_until(ql, deadline, [this]
                        {
                            return m_Closed.load() || !m_RelayRecvQueue.empty() ||
                                !m_RelayMode.load(std::memory_order_acquire);
                        }))
                        {
                            return 0;
                        }
                        if (m_Closed.load()) return -1;
                        if (m_RelayRecvQueue.empty())
                        {
                            if (!m_RelayMode.load(std::memory_order_acquire)) break;
                            continue;
                        }
                    }
                    pkt = std::move(m_RelayRecvQueue.front());
                    m_RelayRecvQueue.pop_front();
                    m_RelayPendingCount.store(static_cast<uint32_t>(m_RelayRecvQueue.size()),
                                              std::memory_order_release);
                }

                auto recyclePkt = [this](std::vector<uint8_t>& buf)
                {
                    if (buf.capacity() > 0 && buf.capacity() <= 36864)
                    {
                        std::lock_guard<std::mutex> ql(m_RelayRecvMutex);
                        if (m_RelayFreePool.size() < 128)
                        {
                            buf.clear();
                            m_RelayFreePool.push_back(std::move(buf));
                        }
                    }
                };

                if (pkt.size() < 8 || memcmp(pkt.data(), proto::kMagic, 4) != 0)
                {
                    recyclePkt(pkt);
                    continue;
                }
                auto wireType = static_cast<proto::WireMsgType>(pkt[5]);
                if (wireType == proto::WireMsgType::Punch || wireType == proto::WireMsgType::PunchAck)
                {
                    recyclePkt(pkt);
                    continue;
                }

                if (!m_RelayMode.load(std::memory_order_acquire) &&
                    pkt.size() != sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pUpgradeHeader))
                {
                    recyclePkt(pkt);
                    continue;
                }
                bool decoded = false;
                if (m_EncryptionEnabled.load(std::memory_order_acquire))
                {
                    decoded = DecryptFrame(pkt.data(), pkt.size(), outPlaintext, true);
                }
                else
                {
                    decoded = UnframePlaintext(pkt.data(), pkt.size(), outPlaintext, true);
                }
                recyclePkt(pkt);
                if (decoded)
                {
                    if (outPlaintext.size() >= sizeof(proto::P2pUpgradeHeader) &&
                        static_cast<proto::AppPacketType>(outPlaintext[0]) == proto::AppPacketType::P2pUpgradeControl)
                    {
                        HandleUpgradeControl(outPlaintext.data(), outPlaintext.size());
                        continue;
                    }
                    if (m_RelayMode.load(std::memory_order_acquire))
                        return static_cast<int>(outPlaintext.size());
                }
            }
            if (m_Closed.load()) return -1;
        }

        TickDirectPath();
        if (m_RelayMode.load(std::memory_order_acquire)) return 0;

        if (m_FirstDirect.Take(m_RecvCryptoMutex, outPlaintext))
        {
            if (outPlaintext[0] == static_cast<uint8_t>(proto::AppPacketType::KcpSegment))
            {
                auto raw = std::move(outPlaintext);
                if (!HandleIncomingKcpSegment(raw.data() + sizeof(proto::AppPacketHeader),
                        raw.size() - sizeof(proto::AppPacketHeader), outPlaintext)) return 0;
            }
            return static_cast<int>(outPlaintext.size());
        }

        const SOCKET activeSock = m_ActiveSock.load(std::memory_order_acquire);
        if (activeSock == INVALID_SOCKET)
            return m_RelayRebinding.load(std::memory_order_acquire) || m_RelayMode.load() ? 0 : -1;

        const bool nonBlocking = (timeoutMs <= 0);
        uint64_t deadline = 0;
        OpenPathForMigrationIfSilent(activeSock, NowMillis());
        const bool udpConn = m_UdpConnected.load(std::memory_order_acquire);
        while (!m_Closed.load())
        {
            uint8_t buf[4096];
            sockaddr_storage from{};
            int fromLen = sizeof(from);
            int n = udpConn
                        ? recv(activeSock, reinterpret_cast<char*>(buf), sizeof(buf), 0)
                        : recvfrom(activeSock, reinterpret_cast<char*>(buf), sizeof(buf), 0,
                                   reinterpret_cast<sockaddr*>(&from), &fromLen);

            if (n < 0)
            {
                int wsaErr = WSAGetLastError();
                if (wsaErr != WSAEWOULDBLOCK)
                {
                    m_LastRxErr.store(wsaErr, std::memory_order_relaxed);
                    const uint64_t cnt = m_RxErrCount.fetch_add(1, std::memory_order_relaxed) + 1;
                    if (cnt <= 5 || (cnt % 200) == 0)
                    {
                        OSM_LOG_WARN("OsmiumTransport UDP recv error (count=%llu, wsa=%d, closed=%d)",
                                     cnt, wsaErr, m_Closed.load() ? 1 : 0);
                    }
                    return m_Closed.load() ? -1 : 0;
                }
                if (nonBlocking) return 0;

                const uint64_t now = NowMillis();
                if (deadline == 0) deadline = now + static_cast<uint64_t>(timeoutMs);
                if (now >= deadline) return 0;

                uint64_t remMs = deadline - now;
                fd_set rfds;
                FD_ZERO(&rfds);
                FD_SET(activeSock, &rfds);
                timeval tv{};
                tv.tv_sec = static_cast<long>(remMs / 1000);
                tv.tv_usec = static_cast<long>((remMs % 1000) * 1000);

                int sel = select(0, &rfds, nullptr, nullptr, &tv);
                if (sel == 0) return 0;
                if (sel < 0) return m_Closed.load() ? -1 : 0;
                continue;
            }

            if (n == 0)
            {
                if (m_Closed.load()) return -1;
                continue;
            }
            if (!udpConn && IsOnLinkIPv6Peer(from)) continue;
            m_UdpRxDatagrams.fetch_add(1, std::memory_order_relaxed);
            m_UdpRxBytes.fetch_add(static_cast<uint64_t>(n), std::memory_order_relaxed);
            if (n < 8 || memcmp(buf, proto::kMagic, 4) != 0) continue;

            auto wireType = static_cast<proto::WireMsgType>(buf[5]);
            if (m_LanOnly && (wireType == proto::WireMsgType::Punch || wireType == proto::WireMsgType::PunchAck)) continue;
            if (wireType == proto::WireMsgType::Punch)
            {
                if (n >= 24 && memcmp(buf + 8, m_SessionToken, 16) == 0 && buf[6] != static_cast<uint8_t>(m_LocalRole))
                {
                    uint8_t ack[24]{};
                    memcpy(ack, proto::kMagic, 4);
                    ack[4] = proto::kVersion;
                    ack[5] = static_cast<uint8_t>(proto::WireMsgType::PunchAck);
                    ack[6] = static_cast<uint8_t>(m_LocalRole);
                    ack[7] = natpunch::kPunchFlagNominate;
                    memcpy(ack + 8, m_SessionToken, 16);
                    if (udpConn)
                    {
                        send(activeSock, reinterpret_cast<const char*>(ack), sizeof(ack), 0);
                    }
                    else
                    {
                        RawSendTo(activeSock, from, fromLen, ack, sizeof(ack));
                    }
                }
                continue;
            }
            if (wireType == proto::WireMsgType::PunchAck)
            {
                if (n >= 24 && buf[4] == proto::kVersion &&
                    ((buf[7] & natpunch::kPunchFlagNominate) == 0 || m_LocalRole == proto::PeerRole::Host) &&
                    memcmp(buf + 8, m_SessionToken, 16) == 0 && buf[6] != static_cast<uint8_t>(m_LocalRole))
                {
                    uint8_t ack[24]{};
                    memcpy(ack, proto::kMagic, 4);
                    ack[4] = proto::kVersion;
                    ack[5] = static_cast<uint8_t>(proto::WireMsgType::PunchAck);
                    ack[6] = static_cast<uint8_t>(m_LocalRole);
                    ack[7] = natpunch::kPunchFlagNominate;
                    memcpy(ack + 8, m_SessionToken, 16);
                    if (udpConn)
                    {
                        send(activeSock, reinterpret_cast<const char*>(ack), sizeof(ack), 0);
                    }
                    else
                    {
                        RawSendTo(activeSock, from, fromLen, ack, sizeof(ack));
                    }
                }
                continue;
            }

            if (m_RelayMode.load(std::memory_order_acquire) ||
                m_ActiveSock.load(std::memory_order_acquire) != activeSock) return 0;
            // The peer may already be using the session key on this socket.
            // Keep the first authenticated session packet when the peer has no commit echo.
            if (handoff && !m_ProbeFeedback.echo && handoff->m_RelayMode.load())
            {
                // A small session packet can have the same size as a probe.
                if (static_cast<size_t>(n) == sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pStandbyPayload) &&
                    DecryptFrame(buf, static_cast<size_t>(n), outPlaintext, false))
                    return static_cast<int>(outPlaintext.size());
                if ((!udpConn && !IsSameAddr(from, m_PeerDirectAddr)) ||
                    !handoff->DecryptFrame(buf, static_cast<size_t>(n), outPlaintext, false) ||
                    outPlaintext.size() < sizeof(proto::AppPacketHeader) ||
                    outPlaintext[0] == static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl)) return 0;
                m_FirstDirect.bytes = std::move(outPlaintext);
                return 1;
            }
            if (handoff && static_cast<size_t>(n) != sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pStandbyPayload))
            {
                if (static_cast<size_t>(n) == sizeof(proto::EncryptedFrameHeader) + sizeof(proto::P2pUpgradeHeader) &&
                    (udpConn || from.ss_family == m_PeerDirectAddr.ss_family) &&
                    handoff->DecryptFrame(buf, static_cast<size_t>(n), outPlaintext, false) &&
                    relaypath::IsDirectCommit(outPlaintext, m_SessionToken))
                {
                    // Roaming may change the source port between the last echo and the commit.
                    if (!udpConn) AdoptPeerAddress(activeSock, from, fromLen, true);
                    return static_cast<int>(outPlaintext.size());
                }
                return 0;
            }
            bool decoded = false;
            if (m_EncryptionEnabled.load(std::memory_order_acquire))
            {
                decoded = DecryptFrame(buf, static_cast<size_t>(n), outPlaintext, false);
            }
            else
            {
                decoded = UnframePlaintext(buf, static_cast<size_t>(n), outPlaintext, false);
            }
            if (decoded)
            {
                if (m_RelayMode.load(std::memory_order_acquire) ||
                    m_ActiveSock.load(std::memory_order_acquire) != activeSock) return 0;
                m_LastAuthRxMs.store(NowMillis(), std::memory_order_relaxed);
                if (!udpConn && !m_UdpConnected.load(std::memory_order_acquire))
                {
                    AdoptPeerAddress(activeSock, from, fromLen, m_EncryptionEnabled.load(std::memory_order_acquire));
                }
                if (outPlaintext.size() >= sizeof(proto::P2pUpgradeHeader) &&
                    static_cast<proto::AppPacketType>(outPlaintext[0]) == proto::AppPacketType::P2pUpgradeControl)
                {
                    const auto* upgrade = reinterpret_cast<const proto::P2pUpgradeHeader*>(outPlaintext.data());
                    const auto op = static_cast<proto::P2pUpgradeOp>(upgrade->op);
                    if (CanUseDirectControl() &&
                        op != proto::P2pUpgradeOp::RelayKeepalive && op != proto::P2pUpgradeOp::ReturnToRelay)
                        HandleUpgradeControl(outPlaintext.data(), outPlaintext.size());
                    continue;
                }
                if (outPlaintext.size() > sizeof(proto::AppPacketHeader) &&
                    static_cast<proto::AppPacketType>(outPlaintext[0]) == proto::AppPacketType::KcpSegment)
                {
                    std::vector<uint8_t> kcpRaw = std::move(outPlaintext);
                    if (HandleIncomingKcpSegment(
                        kcpRaw.data() + sizeof(proto::AppPacketHeader),
                        kcpRaw.size() - sizeof(proto::AppPacketHeader),
                        outPlaintext))
                    {
                        return static_cast<int>(outPlaintext.size());
                    }
                    continue;
                }
                return static_cast<int>(outPlaintext.size());
            }
        }

        return -1;
    }

    std::string OsmiumTransport::GetActiveEndpointString() const
    {
        if (!m_Connected.load()) return "";
        if (m_RelayMode.load(std::memory_order_acquire))
        {
            std::lock_guard<std::mutex> sl(m_StatsMutex);
            return m_RelayEndpointStr;
        }
        std::lock_guard<std::mutex> lock(m_PeerAddrMutex);
        return SockAddrToString(m_PeerDirectAddr);
    }

    std::string OsmiumTransport::GetLocalEndpointString() const
    {
        std::lock_guard<std::mutex> sl(m_StatsMutex);
        return m_LocalEndpointStr;
    }

    std::string OsmiumTransport::GetRemoteEndpointString() const
    {
        if (m_Connected.load())
        {
            if (m_RelayMode.load(std::memory_order_acquire))
            {
                std::lock_guard<std::mutex> sl(m_StatsMutex);
                return m_RelayEndpointStr;
            }
            std::lock_guard<std::mutex> lock(m_PeerAddrMutex);
            return SockAddrToString(m_PeerDirectAddr);
        }
        std::lock_guard<std::mutex> sl(m_StatsMutex);
        return m_RemotePeerHintStr;
    }

    void OsmiumTransport::GetPacketStats(uint64_t& outReceived, uint64_t& outLost) const
    {
        outReceived = m_RecvPacketCount.load(std::memory_order_relaxed);
        outLost = m_LostPacketCount.load(std::memory_order_relaxed);
    }

    OsmiumTransport::DiagStats OsmiumTransport::GetDiagStats() const
    {
        DiagStats d{};
        d.udpTxDatagrams = m_UdpTxDatagrams.load(std::memory_order_relaxed);
        d.udpTxBytes = m_UdpTxBytes.load(std::memory_order_relaxed);
        d.udpRxDatagrams = m_UdpRxDatagrams.load(std::memory_order_relaxed);
        d.udpRxBytes = m_UdpRxBytes.load(std::memory_order_relaxed);
        d.txErrCount = m_TxErrCount.load(std::memory_order_relaxed);
        d.lastTxErr = m_LastTxErr.load(std::memory_order_relaxed);
        d.rxErrCount = m_RxErrCount.load(std::memory_order_relaxed);
        d.lastRxErr = m_LastRxErr.load(std::memory_order_relaxed);
        d.decryptFailCount = m_DecryptFailCount.load(std::memory_order_relaxed);
        d.lastDecryptFailStage = m_LastDecryptFailStage.load(std::memory_order_relaxed);
        d.lastDecryptNtStatus = m_LastDecryptNtStatus.load(std::memory_order_relaxed);
        d.seqRejectCount = m_SeqRejectCount.load(std::memory_order_relaxed);
        d.relayQueueDropCount = m_RelayQueueDropCount.load(std::memory_order_relaxed);
        d.kcpTxSegs = m_KcpTxSegCount.load(std::memory_order_relaxed);
        d.kcpRxSegs = m_KcpRxSegCount.load(std::memory_order_relaxed);
        d.maxRecvSeq = m_MaxRecvSeqAtomic.load(std::memory_order_relaxed);
        return d;
    }

    void OsmiumTransport::SetPeerCaps(uint8_t caps)
    {
        m_PeerCaps.store(caps, std::memory_order_release);
        MaybeStartUpgradeLoop();
    }

    void OsmiumTransport::ConfigureP2pUpgrade(
        int32_t mode,
        const char* stunHost,
        uint16_t stunPort,
        int32_t initialDelayMs,
        int32_t intervalMs)
    {
        if (m_LanOnly) return;
        const bool enabled = mode != 0;
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            m_StandbyOnly = mode == 2;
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
            m_UpgradeInitialDelayMs = (std::max)(50, initialDelayMs);
            m_UpgradeIntervalMs = (std::max)(100, intervalMs);
        }
        m_UpgradeCv.notify_all();
        if (enabled)
        {
            MaybeStartUpgradeLoop();
        }
    }

    bool OsmiumTransport::UsesPersistentRoutes() const
    {
        return m_EncryptionEnabled.load(std::memory_order_acquire) &&
            (GetPeerCaps() & proto::kPeerCapPersistentRoutes) != 0;
    }

    bool OsmiumTransport::CanUseDirectControl() const
    {
        return !IsLanPath() && m_EncryptionEnabled.load(std::memory_order_acquire) &&
            (GetPeerCaps() & (proto::kPeerCapDirectRecovery | proto::kPeerCapPersistentRoutes)) != 0;
    }

    int32_t OsmiumTransport::SetRelayPreference(bool enabled, bool resumeDirect)
    {
        if (m_Closed.load(std::memory_order_acquire) || !m_Connected.load(std::memory_order_acquire)) return 0;
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            if (enabled && IsLanPath()) return 0;
            m_RelayPreferred = enabled;
            if (resumeDirect)
            {
                // An explicit request to leave the relay overrides earlier automatic declines.
                m_UpgradeDeclined = false;
                m_RelayRetry = {};
                m_ResumeProbeNow = true;
            }
            m_ResumeDirectRequested = !enabled && (resumeDirect || m_ResumeDirectRequested);
            if (enabled && m_RelayMode.load(std::memory_order_acquire) && m_ActiveUpgradeProbe)
                m_ActiveUpgradeProbe->m_ProbeCancelled.store(true, std::memory_order_release);
        }
        m_UpgradeCv.notify_all();
        if (!enabled)
        {
            MaybeStartUpgradeLoop();
            if (resumeDirect && m_RelayMode.load(std::memory_order_acquire) &&
                !m_UpgradeLoopRunning.load(std::memory_order_acquire)) return 0;
            return GetTransportRoute();
        }

        if (TryReturnToRelay(true)) return static_cast<int32_t>(TransportRoute::CloudRelay);
        return m_EncryptionEnabled.load(std::memory_order_acquire) &&
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) != 0 ? 1 : 0;
    }

    void OsmiumTransport::MaybeStartUpgradeLoop()
    {
        if (m_Closed.load(std::memory_order_acquire)) return;
        if (IsLanPath() || !CanStartProbe(m_RelayMode.load(std::memory_order_acquire))) return;
        if (m_LocalRole != proto::PeerRole::Client) return;
        if ((GetPeerCaps() & proto::kPeerCapAdaptiveRoute) == 0) return;

        std::lock_guard<std::mutex> lock(m_UpgradeMutex);
        if (!m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined ||
            ((m_RelayPreferred || m_StandbyOnly) && m_RelayMode.load(std::memory_order_acquire))) return;
        if (m_UpgradeThread.joinable())
        {
            if (m_UpgradeLoopRunning.load(std::memory_order_acquire)) return;
            // The previous loop gave up and no longer touches the mutex.
            m_UpgradeThread.join();
        }
        m_UpgradeLoopRunning.store(true, std::memory_order_release);
        m_UpgradeThread = std::thread(&OsmiumTransport::ClientUpgradeLoop, this);
    }

    void OsmiumTransport::StopUpgradeLoop()
    {
        std::shared_ptr<OsmiumTransport> activeProbe;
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

    bool OsmiumTransport::SendUpgradeControl(
        proto::P2pUpgradeOp op,
        uint16_t roundId,
        const uint8_t probeToken[16],
        const std::string& candidatesJson, bool standby, uint8_t flags)
    {
        if (m_Closed.load(std::memory_order_acquire) ||
            (!standby && !m_RelayMode.load(std::memory_order_acquire) &&
             !CanUseDirectControl())) return false;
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

    bool OsmiumTransport::VerifyProbeDirectEncrypted(OsmiumTransport& probe, bool separateKey)
    {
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
            SecureZeroMemory(probeKey, sizeof(probeKey));
            if (!installed)
            {
                SecureZeroMemory(keyCopy, sizeof(keyCopy));
                return false;
            }
        }
        SecureZeroMemory(keyCopy, sizeof(keyCopy));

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
        OSM_LOG_INFO("Direct media-sized probe: %s", passed ? "passed" : "failed; keeping relay");
        return passed;
    }

    bool OsmiumTransport::ConfirmProbeOnRelay(uint16_t round, const uint8_t token[16])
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

    bool OsmiumTransport::WaitForAlternateDirect(OsmiumTransport& probe, int32_t fromRoute)
    {
        const bool readyToLeaveRelay = fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay);
        if (!CanStartProbe(readyToLeaveRelay)) return false;
        if (UsesPersistentRoutes())
        {
            const bool shouldPromote = relaypath::HoldDirectStandby(
                [] { return NowMillis(); },
                [&](const proto::P2pStandbyPayload& packet)
                {
                    probe.SendRawEncrypted(proto::AppPacketType::P2pPathProbe, &packet, sizeof(packet));
                },
                [&](std::vector<uint8_t>& received, bool switching)
                {
                    return probe.ReceiveEncrypted(received, 40, switching ? this : nullptr);
                },
                [&]
                {
                    if (fromRoute == static_cast<int32_t>(TransportRoute::PublicIPv6) &&
                        m_Ipv4StandbySwitchRequested.load(std::memory_order_relaxed)) return true;
                    const auto since = m_DirectBadSince.load(std::memory_order_acquire);
                    return readyToLeaveRelay || (since != 0 && NowMillis() >= since + 750);
                },
                [&] { return !m_Closed.load(std::memory_order_acquire) &&
                             !probe.m_ProbeCancelled.load() && GetTransportRoute() == fromRoute; },
                [&](uint64_t seen) { m_DirectStandbyRxMs.store(seen, std::memory_order_relaxed); },
                readyToLeaveRelay && !probe.m_ProbeFeedback.echo ? nullptr : probe.m_SessionToken,
                m_StandbyPolicy, readyToLeaveRelay ? probe.m_ProbeFeedback.rttP90 : 0, &probe.m_FirstDirect);
            m_DirectStandbyRxMs.store(0, std::memory_order_relaxed);
            return shouldPromote;
        }

        return relaypath::ConfirmLegacyRelayUpgrade(readyToLeaveRelay, m_LocalRole,
            [] { return NowMillis(); },
            [&](const proto::P2pPathProbePayload& packet)
            {
                probe.SendRawEncrypted(proto::AppPacketType::P2pPathProbe, &packet, sizeof(packet));
            },
            [&](std::vector<uint8_t>& received) { return probe.ReceiveEncrypted(received, 40); },
            [&] { return !m_Closed.load() && GetTransportRoute() == fromRoute; });
    }

    bool OsmiumTransport::FinishUpgrade(OsmiumTransport& probe, int32_t fromRoute, uint16_t round, bool confirmOnCandidate)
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

    void OsmiumTransport::TickDirectPath()
    {
        const uint64_t promotedAt = m_DirectPromotedAt.load(std::memory_order_acquire);
        const uint64_t now = NowMillis();
        const uint64_t changed = m_DirectPathChangedAt.load(std::memory_order_acquire);
        if (!m_RelayMode.load(std::memory_order_acquire) &&
            (changed == 0 || now >= changed + 1500) &&
            CanUseDirectControl())
        {
            const uint64_t since = m_MediaPathHealth.Update(now, m_LastAuthRxMs.load(std::memory_order_relaxed),
                (std::max)(0, GetCongestionFeedbackLossX100()), m_LastRttMs.load(std::memory_order_relaxed));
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
            // The direct receive path consumes this encrypted control frame internally.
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
            !m_AutomaticRelayFallback.load(std::memory_order_acquire) ||
            (m_LocalRole == proto::PeerRole::Host && (GetPeerCaps() & proto::kPeerCapDirectRecovery) != 0) ||
            PeerManagesDirectRecovery() || ManagesDirectRecovery()) return;

        const auto lastDirect = m_LastAuthRxMs.load(std::memory_order_relaxed);
        const bool shouldReturn = m_DirectHealth.ShouldReturn(now, promotedAt, lastDirect, m_LastStandbyRxMs,
            (std::max)(0, GetCongestionFeedbackLossX100()),
            m_VideoReassemblyStalled.load(std::memory_order_relaxed));
        if (!shouldReturn) return;

        const auto alternateRx = m_DirectStandbyRxMs.load(std::memory_order_relaxed);
        const auto badSince = m_DirectBadSince.load(std::memory_order_acquire);
        if (UsesPersistentRoutes() && alternateRx != 0 && now < alternateRx + relaypath::kStandbyFreshMs &&
            badSince != 0 && now < badSince + 3200) return;

        TryReturnToRelay();
    }

    bool OsmiumTransport::IsLanPath() const
    {
        return m_LanOnly || GetTransportRoute() == static_cast<int32_t>(TransportRoute::LanIPv4);
    }

    bool OsmiumTransport::HasSevereDirectLoss(uint64_t now, bool ipv6) const
    {
        const auto lastLoss = m_LastPacketLossMs.load(std::memory_order_acquire);
        return relaypath::SevereDirectLoss(now, lastLoss, GetRecentLossPercentX100(),
            m_RecentReceivedSamples.load(std::memory_order_relaxed), ipv6,
            m_VideoReassemblyStalled.load(std::memory_order_relaxed));
    }

    int32_t OsmiumTransport::GetCongestionFeedbackLossX100() const
    {
        return relaypath::HasFreshLossSample(NowMillis(), m_RecentLossSampleMs.load(std::memory_order_acquire),
            m_RecentReceivedSamples.load(std::memory_order_relaxed)) ? static_cast<int32_t>(GetRecentLossPercentX100()) : -1;
    }

    bool OsmiumTransport::TryReturnToRelay(bool manual)
    {
        if (IsLanPath() || (!manual && !m_AutomaticRelayFallback.load(std::memory_order_acquire))) return false;
        if (m_RelayMode.load(std::memory_order_acquire)) return true;
        if (m_DirectPromotedAt.load(std::memory_order_acquire) == 0) return false;
        const auto standbyRx = m_LastStandbyRxMs.load(std::memory_order_acquire);
        const auto now = NowMillis();
        if (standbyRx == 0 || now < standbyRx || now - standbyRx >= relaypath::kStandbyFreshMs) return false;

        uint8_t sessionToken[16]{};
        uint16_t epoch;
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            if (IsLanPath() || (!manual && !m_AutomaticRelayFallback.load(std::memory_order_acquire))) return false;
            epoch = m_RelayEpoch.load(std::memory_order_relaxed);
            std::memcpy(sessionToken, m_SessionToken, sizeof(sessionToken));
        }
        if (SendUpgradeControl(proto::P2pUpgradeOp::ReturnToRelay, epoch, sessionToken, "", true))
            ReturnToRelay(epoch, false);
        return m_RelayMode.load(std::memory_order_acquire);
    }

    void OsmiumTransport::UpdateVideoRecovery(uint64_t now)
    {
        if (!ManagesDirectRecovery()) return;
        auto& monitor = m_VideoRecovery;
        const auto route = static_cast<TransportRoute>(GetTransportRoute());
        const auto migration = GetPathMigrationCount();
        const bool onIpv6 = route == TransportRoute::PublicIPv6;
        const bool direct = onIpv6 || route == TransportRoute::P2pIPv4;
        const bool eligible = direct && IsConnected() && m_AutomaticRelayFallback.load(std::memory_order_acquire) &&
            m_EncryptionEnabled.load(std::memory_order_acquire) &&
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) != 0;
        if (!eligible || monitor.route != static_cast<int32_t>(route) || monitor.migration != migration ||
            now - monitor.sampledAt > 1500ULL)
        {
            m_VideoRelayRecoveryRoute.store(0, std::memory_order_release);
            monitor = {};
            monitor.route = static_cast<int32_t>(route);
            monitor.migration = migration;
        }
        monitor.sampledAt = now;
        if (!eligible)
        {
            m_Ipv4StandbySwitchRequested.store(false, std::memory_order_relaxed);
            return;
        }

        const auto lastRx = m_LastAuthRxMs.load(std::memory_order_relaxed);
        const bool silent = relaypath::DirectUnreachable(now, lastRx, relaypath::kVideoRecoverySilenceMs);
        if (!HasSevereDirectLoss(now, onIpv6)) monitor.lossSince = 0;
        else if (monitor.lossSince == 0) monitor.lossSince = now;
        const bool sustainedLoss = monitor.lossSince != 0 &&
            now - monitor.lossSince >= relaypath::kVideoRecoveryLossMs;
        const auto qualityFailure = MainlandP2pFailure();
        const bool needRecovery = silent || sustainedLoss || qualityFailure != relaypath::P2pFailure::None;
        if (!needRecovery) monitor.recoverySince = 0;
        else if (monitor.recoverySince == 0)
        {
            monitor.recoverySince = now;
            OSM_LOG_WARN("Direct video recovery confirmed route=%d silent=%d sustainedLoss=%d quality=%u rtt=%ums loss=%.2f%%",
                         static_cast<int>(route), silent, sustainedLoss, static_cast<unsigned>(qualityFailure),
                         GetLastRttMs(), GetRecentLossPercentX100() / 100.0);
        }

        bool waitingForIpv4 = false;
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            const auto standbyRx = m_DirectStandbyRxMs.load(std::memory_order_relaxed);
            waitingForIpv4 = onIpv6 && needRecovery && !m_RelayPreferred && CanStartProbe(false) &&
                (GetPeerCaps() & proto::kPeerCapAdaptiveRoute) != 0 &&
                m_UpgradeEnabled && !m_UpgradeStop && !m_UpgradeDeclined && m_ActiveIpv4ProbeRound != 0 &&
                m_ActiveUpgradeProbe && !m_ActiveUpgradeProbe->m_ProbeCancelled.load() &&
                relaypath::StandbyFresh(now, standbyRx) &&
                now - monitor.recoverySince < relaypath::kVerifiedIpv4StandbyGraceMs;
            m_Ipv4StandbySwitchRequested.store(waitingForIpv4, std::memory_order_relaxed);
            if (m_RelayPreferred)
            {
                m_VideoRelayRecoveryRoute.store(0, std::memory_order_release);
                return;
            }
        }
        if (needRecovery && !waitingForIpv4 && GetTransportRoute() == static_cast<int32_t>(route) &&
            m_AutomaticRelayFallback.load(std::memory_order_acquire))
        {
            if (!TryReturnToRelay())
            {
                const auto cause = silent ? VideoRecoveryCause::Silence :
                    (sustainedLoss ? VideoRecoveryCause::Loss : VideoRecoveryCause::Quality);
                m_VideoRecoveryCause.store(cause, std::memory_order_relaxed);
                m_VideoRelayRecoveryRoute.store(static_cast<int32_t>(route), std::memory_order_release);
                return;
            }
        }
        m_VideoRelayRecoveryRoute.store(0, std::memory_order_release);
    }

    int32_t OsmiumTransport::GetDirectRecoveryState() const
    {
        if (m_Closed.load() || IsLanPath() || m_RelayMode.load() || !m_EncryptionEnabled.load() ||
            (GetPeerCaps() & proto::kPeerCapDirectRecovery) == 0) return 0;
        if (!m_AutomaticRelayFallback.load(std::memory_order_acquire)) return 1;
        const auto now = NowMillis();
        const auto lastRx = m_LastAuthRxMs.load(std::memory_order_relaxed);
        if (ManagesDirectRecovery())
        {
            if (GetTransportRoute() == static_cast<int32_t>(TransportRoute::P2pIPv4) &&
                MainlandP2pFailure() != relaypath::P2pFailure::None) return 2;
            const int32_t requestedRoute = m_VideoRelayRecoveryRoute.load(std::memory_order_acquire);
            if (requestedRoute == 0 || requestedRoute != GetTransportRoute()) return 1;
            const auto cause = m_VideoRecoveryCause.load(std::memory_order_relaxed);
            const bool confirmed = cause == VideoRecoveryCause::Silence
                ? relaypath::DirectUnreachable(now, lastRx, relaypath::kVideoRecoverySilenceMs)
                : cause == VideoRecoveryCause::Loss
                    ? HasSevereDirectLoss(now, requestedRoute == static_cast<int32_t>(TransportRoute::PublicIPv6))
                    : MainlandP2pFailure() != relaypath::P2pFailure::None;
            return confirmed ? 2 : 1;
        }
        return relaypath::DirectUnreachable(now, lastRx) ? 2 : 1;
    }


    void OsmiumTransport::ReturnToRelay(uint16_t epoch, bool stayOnRelay)
    {
        {
            std::lock_guard<std::mutex> lock(m_UpgradeMutex);
            if (IsLanPath() || m_RelayMode.load(std::memory_order_acquire) ||
                m_DirectPromotedAt.load(std::memory_order_acquire) == 0 || epoch != m_RelayEpoch.load(std::memory_order_acquire)) return;
            if (stayOnRelay) m_UpgradeDeclined = true;
            else if (m_LocalRole == proto::PeerRole::Client && !m_RelayPreferred)
                m_RelayRetry.OnFallback(NowMillis());
            if (m_ActiveUpgradeProbe) m_ActiveUpgradeProbe->m_ProbeCancelled.store(true);
            m_DirectPromotedAt.store(0, std::memory_order_release);
            m_DirectStandbyRxMs.store(0, std::memory_order_relaxed);
            SwitchMediaPath(static_cast<int32_t>(TransportRoute::CloudRelay));
            StopKcp();
        }
        m_UpgradeCv.notify_all();
        m_RelayRecvCv.notify_all();
        OSM_LOG_INFO("Active session switched to relay (stay on relay: %d)", stayOnRelay ? 1 : 0);
    }

    SOCKET OsmiumTransport::DetachWinningDirectSocket(
        sockaddr_storage& outPeer,
        int& outPeerLen,
        int32_t& outRoute,
        uint16_t& outLocalPort,
        portmap::PortMapResult& outPortMap)
    {
        StopKcp();
        SOCKET won = m_ActiveSock.exchange(INVALID_SOCKET, std::memory_order_acq_rel);
        if (won == INVALID_SOCKET) return INVALID_SOCKET;
        {
            std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
            outPeer = m_PeerDirectAddr;
            outPeerLen = m_PeerDirectAddrLen;
        }
        outRoute = m_Route.load(std::memory_order_acquire);
        outLocalPort = m_ActiveLocalPort.load(std::memory_order_acquire);
        outPortMap = m_PortMap;
        m_PortMap.mapped = false;
        if (m_Sock4 == won) m_Sock4 = INVALID_SOCKET;
        if (m_Sock6 == won) m_Sock6 = INVALID_SOCKET;
        CloseExtraSockets(won);
        CloseExtraV6Sockets(won);
        m_Connected.store(false, std::memory_order_release);
        return won;
    }

    bool OsmiumTransport::PromoteFromProbeTransport(OsmiumTransport& probe, int32_t fromRoute, uint16_t round)
    {
        std::unique_lock<std::mutex> lock(m_UpgradeMutex);
        if (m_UpgradeDeclined || m_UpgradeStop || m_Closed.load(std::memory_order_acquire) || IsLanPath() ||
            probe.m_ProbeCancelled.load(std::memory_order_acquire) ||
            (m_RelayPreferred && fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay)) ||
            GetTransportRoute() != fromRoute || (!UsesPersistentRoutes() && probe.GetTransportRoute() == fromRoute))
        {
            return false;
        }

        sockaddr_storage peerAddr{};
        int peerLen = 0;
        int32_t wonRoute = 0;
        uint16_t wonLocalPort = 0;
        portmap::PortMapResult wonPortMap;
        SOCKET wonSock = probe.DetachWinningDirectSocket(peerAddr, peerLen, wonRoute, wonLocalPort, wonPortMap);
        if (wonSock == INVALID_SOCKET) return false;

        {
            std::lock_guard<std::mutex> pl(m_PeerAddrMutex);
            m_PeerDirectAddr = peerAddr;
            m_PeerDirectAddrLen = peerLen;
        }
        if (peerAddr.ss_family == AF_INET6)
        {
            if (m_Sock6 != INVALID_SOCKET) closesocket(m_Sock6);
            m_Sock6 = wonSock;
            m_LocalPort6 = wonLocalPort;
        }
        else
        {
            if (m_Sock4 != INVALID_SOCKET) closesocket(m_Sock4);
            m_Sock4 = wonSock;
            m_LocalPort4 = wonLocalPort;
        }
        if (m_PortMap.mapped) portmap::UnmapUdp(m_PortMap);
        m_PortMap = wonPortMap;
        m_ActiveLocalPort.store(wonLocalPort, std::memory_order_release);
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
        OSM_LOG_INFO("P2P path switched: route=%d -> %s (%s)",
                     fromRoute, routeLabel, SockAddrToString(peerAddr).c_str());
        return true;
    }

    void OsmiumTransport::HandleUpgradeControl(const uint8_t* data, size_t len)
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
            OSM_LOG_INFO("Peer declined direct upgrades for this session");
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
            const int32_t fromRoute = GetTransportRoute();
            const bool fromRelay = fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay);
            if (hdr->roundId == 0 || !CanStartProbe(fromRelay)) return;
            std::string stunHost;
            uint16_t stunPort = 0;
            std::thread oldHostTh;
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                if (m_UpgradeStop || m_Closed.load(std::memory_order_acquire) ||
                    GetTransportRoute() != fromRoute)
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
                if (!m_UpgradeEnabled || m_UpgradeDeclined || (fromRelay && (m_RelayPreferred || m_StandbyOnly)) ||
                    (GetPeerCaps() & proto::kPeerCapAdaptiveRoute) == 0)
                {
                    stunPort = 0xFFFF;
                }
                else
                {
                    if (m_HostUpgradeRunning || !relaypath::IsNewProbeRound(hdr->roundId, m_LastHostProbeRound))
                        return;
                    if ((hdr->flags & proto::kP2pUpgradeFlagIpv4Standby) != 0 && UsesPersistentRoutes())
                        m_PeerManagesDirectRecovery.store(true, std::memory_order_release);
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
                GetTransportRoute() != fromRoute)
            {
                m_HostUpgradeRunning = false;
                return;
            }
            m_HostUpgradeThread = std::thread([this, roundId, tok, delayMs, candJson = std::move(candJson),
                                                stunHost, stunPort, fromRoute, fromRelay]()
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

                auto probe = std::make_shared<OsmiumTransport>(m_EnableIPv6Direct);
                probe->m_BackgroundProbe = true;
                probe->m_BypassLocalProxy = m_BypassLocalProxy;
                {
                    std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                    if (m_UpgradeStop || m_Closed.load(std::memory_order_acquire) ||
                        GetTransportRoute() != fromRoute)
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
                if (probe->ConnectPeer(tok, proto::PeerRole::Host, candJson.c_str(), 1800, route, ep,
                                       fromRelay || UsesPersistentRoutes() ? 0 : fromRoute) &&
                    !m_Closed.load(std::memory_order_acquire) &&
                    GetTransportRoute() == fromRoute)
                {
                    const bool confirmOnCandidate = CanUseDirectControl();
                    budget.unlock();
                    const bool verified = VerifyProbeDirectEncrypted(*probe, confirmOnCandidate);
                    if (verified) FinishUpgrade(*probe, fromRoute, roundId, confirmOnCandidate);
                }
                probe->Close();
                clearRunning();
            });
        }
    }

    void OsmiumTransport::ClientUpgradeLoop()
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
            bool ipv4Standby;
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
                        (relay ? !m_RelayPreferred && !m_StandbyOnly : CanStartProbe(false));
                });
                if (!m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined || m_Closed.load(std::memory_order_acquire)) break;
                fromRoute = GetTransportRoute();
                fromRelay = fromRoute == static_cast<int32_t>(TransportRoute::CloudRelay);
                if (persistent && ManagesDirectRecovery() && fromRoute == static_cast<int32_t>(TransportRoute::PublicIPv6))
                    m_Ipv4StandbyActive.store(true, std::memory_order_release);
                ipv4Standby = !fromRelay && m_Ipv4StandbyActive.load(std::memory_order_acquire);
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
                        GetTransportRoute() != fromRoute;
                };
                m_UpgradeCv.wait_for(lock, std::chrono::milliseconds(waitMs), [&]
                {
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
                previousRoute = fromRoute;
                roundId = relaypath::NextProbeRound(roundId);
                if (failures < 4) ++failures;
                stunHost = m_UpgradeStunHost;
                stunPort = m_UpgradeStunPort;
                resumeDirect = m_ResumeDirectRequested;
                m_UpgradeAnswerReady = false;
                m_UpgradeAnswerCandidates.clear();
            }

            auto probe = std::make_shared<OsmiumTransport>(m_EnableIPv6Direct);
            probe->m_BackgroundProbe = true;
            probe->m_BypassLocalProxy = m_BypassLocalProxy;
            {
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                if (!m_UpgradeEnabled || m_UpgradeStop || m_UpgradeDeclined || m_Closed.load(std::memory_order_acquire)) break;
                if (GetTransportRoute() != fromRoute) continue;
                m_ActiveUpgradeProbe = probe;
                m_ActiveIpv4ProbeRound = ipv4Standby ? roundId : 0;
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
            if (!BCRYPT_SUCCESS(BCryptGenRandom(nullptr, probeToken, sizeof(probeToken),
                BCRYPT_USE_SYSTEM_PREFERRED_RNG)))
            {
                probe->Close();
                std::lock_guard<std::mutex> lock(m_UpgradeMutex);
                m_ActiveUpgradeProbe.reset();
                continue;
            }

            OSM_LOG_INFO("Background %s probe round %u", ipv4Standby ? "IPv4 standby" : "P2P", roundId);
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
                        GetTransportRoute() != fromRoute ||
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
                GetTransportRoute() == fromRoute)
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
                if (!hostCands.empty() && probe->ConnectPeer(probeToken, proto::PeerRole::Client, hostCands.c_str(), 1800, route, ep,
                                       fromRelay || UsesPersistentRoutes() ? 0 : fromRoute) &&
                    !m_Closed.load(std::memory_order_acquire) &&
                    GetTransportRoute() == fromRoute)
                {
                    const bool confirmOnCandidate = CanUseDirectControl();
                    budget.unlock();
                    const bool verified = VerifyProbeDirectEncrypted(*probe, confirmOnCandidate);
                    if (verified && ipv4Standby) OSM_LOG_INFO("IPv4 P2P standby verified (round=%u)", roundId);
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
