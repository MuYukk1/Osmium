#pragma once

#include "MobileCrypto.h"
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
#include "MobileLanRoute.h"
#endif
#include "OsmiumKcp.h"
#include "OsmiumNatPunch.h"
#include "OsmiumPortMapper.h"
#include "OsmiumProtocol.h"
#include "PacketReplayWindow.h"
#include "RelayPathPolicy.h"
#include "P2pPathQuality.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <netinet/in.h>
#include <string>
#include <sys/socket.h>
#include <thread>
#include <vector>

namespace osmium::mobile
{
    enum class TransportRoute : int32_t
    {
        Unknown = 0,
        LanIPv4 = 1,
        PublicIPv6 = 2,
        P2pIPv4 = 3,
        CloudRelay = 4
    };

    struct CandidateEndpoint
    {
        sockaddr_storage addr{};
        socklen_t addrLen = 0;
        std::string type;
        int tier = 3;
    };

    struct RelayOutgoingPacket
    {
        std::vector<uint8_t> data;
        bool isDroppable = false;
    };

    class MobileTransport
    {
    public:
        explicit MobileTransport(bool enableIPv6Direct = false);
        ~MobileTransport();

        MobileTransport(const MobileTransport&) = delete;
        MobileTransport& operator=(const MobileTransport&) = delete;

        bool InitializeLan(uint32_t localAddress, uint16_t& port);
        bool ConnectLanPeer(uint32_t peerAddress, uint16_t port, const uint8_t key[32]);

        bool InitializeAndProbeStun(
            const char* stunHost,
            uint16_t stunPort,
            std::string& outCandidatesJson,
            bool probeStun = true,
            bool ipv4Only = false);

        bool ConnectPeerP2P(
            const uint8_t sessionToken[16],
            const char* peerCandidatesJson,
            int32_t punchTimeoutMs,
            int32_t& outTransportRoute,
            std::string& outActiveEndpoint);

        // Read by the same worker immediately after the synchronous punch call.
        const std::string& LastPunchTiming() const { return m_LastPunchTiming; }

        bool EnableRelay(
            const uint8_t sessionToken[16],
            const char* label);

        void PushRelayBatch(const uint8_t* batch, size_t len);
        int32_t PollRelayOutgoing(uint8_t* outBuf, int32_t bufCap, int32_t* outIsDroppable);

        bool SetSessionKey(const uint8_t aesKey[32]);
        void SetEncryptionEnabled(bool enabled) { m_EncryptionEnabled.store(enabled, std::memory_order_release); }
        bool IsEncryptionEnabled() const { return m_EncryptionEnabled.load(std::memory_order_acquire); }
        void SetHostRole() { m_LocalRole = proto::PeerRole::Host; }
        void CancelHost() { m_HostCancelled.store(true); }
        bool IsHostCancelled() const { return m_HostCancelled.load(); }
        void SetKcpEnabled(bool enabled);
        bool IsKcpActive() const { return m_KcpActive.load(std::memory_order_acquire); }
        int32_t GetAuxKcpWaitSnd();
        void SetPeerCaps(uint8_t caps);
        void SetVideoReassemblyStalled(bool stalled)
        {
            m_VideoReassemblyStalled.store(stalled, std::memory_order_relaxed);
        }
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        bool IsVideoReassemblyStalled() const
        {
            const auto changedAt = m_DirectPathChangedAt.load(std::memory_order_acquire);
            return m_VideoReassemblyStalled.load(std::memory_order_relaxed) &&
                (changedAt == 0 || NowMillis() >= changedAt + 1500ULL);
        }
        void SetReceivingVideo(bool enabled) { m_ReceivingVideo.store(enabled, std::memory_order_relaxed); }
        void EnableIpv4Standby() { m_Ipv4StandbyEnabled.store(true, std::memory_order_release); }
        void RequestIpv4StandbySwitch(bool enabled);
        int32_t GetDirectStandbyStatus();
        bool IsAutomaticRelayFallbackEnabled() const { return m_AutomaticRelayFallback.load(std::memory_order_acquire); }
        void SetAutomaticRelayFallback(bool enabled) { m_AutomaticRelayFallback.store(enabled, std::memory_order_release); }
        bool ManagesDirectRecovery() const { return m_Ipv4StandbyActive.load(std::memory_order_acquire); }
#endif
        uint8_t GetPeerCaps() const { return m_PeerCaps.load(std::memory_order_acquire); }
        int32_t SetRelayPreference(bool enabled, bool automaticFallback = false, bool resumeDirect = false);
        void ConfigureP2pUpgrade(
            bool enabled,
            const char* stunHost,
            uint16_t stunPort,
            int32_t initialDelayMs = 38000,
            int32_t intervalMs = 45000);

        bool SendEncrypted(proto::AppPacketType type, const void* appPayload, size_t len);
        // KCP messages have no individual wire sequence and report zero.
        int ReceiveEncrypted(std::vector<uint8_t>& outPlain, int timeoutMs, uint64_t* wireSequence = nullptr,
                             MobileTransport* handoff = nullptr);

        int32_t AuthenticateClient(
            const uint8_t authTag[32],
            int32_t desiredWidth,
            int32_t desiredHeight,
            int32_t desiredFps,
            int32_t desiredBitrateKbps,
            int32_t codecPreference,
            int32_t enableHdr,
            int32_t timeoutMs,
            std::string& outError);

        void Close();
        bool IsConnected() const
        {
            return m_Connected.load(std::memory_order_acquire) && !m_Closed.load(std::memory_order_acquire);
        }

        int32_t GetRoute() const { return m_Route.load(std::memory_order_relaxed); }
        void SetPunchHint(int32_t punchDelayMs, bool samePublicNetwork)
        {
            m_PunchDelayMs.store(punchDelayMs > 0 ? (punchDelayMs > 300 ? 300 : punchDelayMs) : 0,
                                 std::memory_order_release);
            m_ServerSamePublicNet.store(samePublicNetwork, std::memory_order_release);
        }
        void RecordRttMs(uint32_t rttMs)
        {
            m_RttMs.store(rttMs, std::memory_order_relaxed);
            m_RttSampleSeq.fetch_add(1, std::memory_order_release);
        }
        bool RecordPongRtt(uint64_t sentAtUs, uint64_t receivedAtUs, uint8_t flags, uint16_t progress);
        void ConfigureMainlandP2p(int hint) { m_P2pQuality.Configure(hint); }
        void RecordVideoPing(uint64_t sentUs, uint32_t completedFrames);
        relaypath::P2pFailure MainlandP2pFailure() const;
        uint32_t GetLastRttMs() const { return m_RttMs.load(std::memory_order_relaxed); }
        uint64_t GetRttSampleSeq() const { return m_RttSampleSeq.load(std::memory_order_acquire); }
        uint32_t GetPacketLossPercentX100() const;
        int32_t GetCongestionFeedbackLossX100() const;

        static uint64_t NowMillis();
        static uint64_t NowMicros();

    private:
        struct BoundV6Socket
        {
            int sock = -1;
            uint16_t port = 0;
        };

        proto::PeerRole RemoteRole() const
        {
            return m_LocalRole == proto::PeerRole::Host ? proto::PeerRole::Client : proto::PeerRole::Host;
        }
        void CloseExtraSockets(int keep = -1);
        void CloseBoundSockets(int keep = -1);
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
        struct LanCandidate
        {
            LanRoute route;
            int sock;
            uint16_t port;
        };
        std::vector<LanCandidate> m_LanCandidates;
        LanRoute m_ActiveLanRoute;
        uint16_t LanCandidatePort(uint32_t address);
#endif
        bool RawSendTo(int sock, const sockaddr_storage& target, socklen_t addrLen, const void* data, size_t len);
        // Path migration: after a silent spell the socket is disassociated so a Wi-Fi <-> cellular
        // switch picks a new source address, and the peer is re-adopted from its next packet.
        void OpenPathForMigrationIfSilent(int sock, uint64_t nowMs);
        void AdoptPeerAddress(int sock, const sockaddr_storage& from, socklen_t fromLen, bool allowChange);
        bool EncryptFrame(const uint8_t* plain, size_t plainLen, uint8_t* outWire, size_t& outWireLen);
        bool FramePlaintext(const uint8_t* plain, size_t plainLen, uint8_t* outWire, size_t& outWireLen);
        bool DecryptFrame(const uint8_t* wire, size_t wireLen, std::vector<uint8_t>& outPlain, bool viaRelay);
        bool UnframePlaintext(const uint8_t* wire, size_t wireLen, std::vector<uint8_t>& outPlain, bool viaRelay);
        bool RecordReceivedSequence(uint64_t seq, bool viaRelay);
        void ResetPathQualityLocked();
        void SwitchMediaPath(int32_t route, bool resetPacketTotals = false,
                             relaypath::FirstDirectPacket* first = nullptr);
        bool SendRawEncrypted(proto::AppPacketType type, const void* appPayload, size_t len, bool forceRelay = false);
        void SendKcpSegments(const std::vector<std::vector<uint8_t>>& segments);
        bool HandleIncomingKcpSegment(const uint8_t* segData, size_t segLen, std::vector<uint8_t>& outPlain);
        void StartKcp();
        void StopKcp();
        void KcpPumpLoop();
        void MaybeStartUpgradeLoop();
        void StopUpgradeLoop();
        void ClientUpgradeLoop();
        void HandleUpgradeControl(const uint8_t* data, size_t len);
        bool SendUpgradeControl(
            proto::P2pUpgradeOp op,
            uint16_t roundId,
            const uint8_t probeToken[16],
            const std::string& candidatesJson, bool standby = false, uint8_t flags = 0);
        bool VerifyProbeDirectEncrypted(MobileTransport& probe, bool separateKey);
        bool UsesPersistentRoutes() const;
        bool CanStartProbe(bool fromRelay) const
        {
            return m_StandbyPolicy.CanProbe(fromRelay, m_EncryptionEnabled.load(std::memory_order_acquire), GetPeerCaps());
        }
        bool IsLanPath() const;
        bool WaitForAlternateDirect(MobileTransport& probe, int32_t fromRoute);
        bool FinishUpgrade(MobileTransport& probe, int32_t fromRoute, uint16_t round, bool confirmOnCandidate);
        bool ConfirmProbeOnRelay(uint16_t round, const uint8_t token[16]);
        void TickDirectPath();
        void ReturnToRelay(uint16_t epoch, bool stayOnRelay);
        int DetachWinningDirectSocket(
            sockaddr_storage& outPeer,
            socklen_t& outPeerLen,
            int32_t& outRoute,
            uint16_t& outLocalPort,
            portmap::PortMapResult& outPortMap);
        bool PromoteFromProbeTransport(MobileTransport& probe, int32_t fromRoute, uint16_t round);

        static std::string BuildCandidatesJson(const std::vector<CandidateEndpoint>& list);
        static std::vector<CandidateEndpoint> ParseCandidatesJson(const char* jsonStr);
        static std::string SockAddrToString(const sockaddr_storage& ss);
        bool IsOnLinkIPv6Peer(const sockaddr_storage& addr) const;

        int m_Sock4 = -1;
        const bool m_EnableIPv6Direct;
        bool m_LanOnly = false;
        int m_Sock6 = -1;
        std::atomic<int> m_ActiveSock{-1};
        std::atomic<bool> m_UdpConnected{false};
        uint16_t m_LocalPort4 = 0;
        uint16_t m_LocalPort6 = 0;
        sockaddr_in m_StunKeepaliveAddr{};
        bool m_HasStunKeepaliveAddr = false;
        int32_t m_PunchAttemptCount = 0;
        std::string m_LastPunchTiming;
        int m_StunMs = -1;
        int m_StunReplies = 0;
        natpunch::NatInfo m_LocalNat;
        bool m_HasPublicV6 = false;
        std::vector<uint32_t> m_LocalLanIps;
        std::vector<uint32_t> m_LocalPublicIps;
        std::vector<in6_addr> m_AdvertisedV6; // one address per public endpoint, including fallback ports
        std::vector<natpunch::IPv6OnLinkNetwork> m_IPv6OnLinkNetworks;
        std::vector<int> m_ExtraSocks; // symmetric-NAT punch sockets, kept across attempts
        std::vector<BoundV6Socket> m_ExtraV6Socks; // per-IPv6 explicit source-bound punch sockets
        portmap::PortMapResult m_PortMap;          // active UPnP IGD / NAT-PMP UDP mapping
        std::unique_ptr<natpunch::PortSweep> m_PortSweep;
        uint32_t m_SweepHintIp = 0;
        uint16_t m_SweepHintPort1 = 0;
        uint16_t m_SweepHintPort2 = 0;
        sockaddr_storage m_PeerAddr{};
        socklen_t m_PeerAddrLen = 0;
        std::mutex m_PeerAddrMutex; // guards m_PeerAddr against migration while unconnected
        std::atomic<uint64_t> m_LastAuthRxMs{0};

        uint8_t m_SessionToken[16]{};
        uint8_t m_NoncePrefix[4]{};
        proto::PeerRole m_LocalRole = proto::PeerRole::Client;

        std::atomic<bool> m_Closed{false};
        std::atomic<bool> m_HostCancelled{false};
        std::atomic<bool> m_Connected{false};
        std::atomic<bool> m_RelayRebinding{false};
        std::atomic<bool> m_RelayMode{false};
        std::atomic<uint64_t> m_DirectPromotedAt{0};
        uint64_t m_LastStandbyTxMs = 0;
        std::atomic<uint64_t> m_LastDirectTxMs{0};
        uint64_t m_LastDirectKeepaliveAttemptMs = 0;
        std::atomic<uint64_t> m_LastStandbyRxMs{0};
        relaypath::DirectHealth m_DirectHealth;
        relaypath::MediaPathHealth m_MediaPathHealth;
        std::atomic<uint64_t> m_DirectBadSince{0};
        std::atomic<uint64_t> m_DirectPathChangedAt{0};
        std::atomic<uint64_t> m_DirectStandbyRxMs{0};
        std::atomic<uint16_t> m_RelayEpoch{0};
        bool m_QualityProbe = false;
        bool m_BackgroundProbe = false;
        bool m_NoPunchReply = false;
        relaypath::ProbeFeedback m_ProbeFeedback;
        std::atomic<bool> m_ProbeCancelled{false};
        std::atomic<bool> m_AutomaticRelayFallback{true};
        std::atomic<bool> m_VideoReassemblyStalled{false};
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        std::atomic<bool> m_ReceivingVideo{false};
        std::atomic<bool> m_Ipv4StandbyEnabled{false};
        std::atomic<bool> m_Ipv4StandbyActive{false};
        std::atomic<bool> m_Ipv4StandbySwitchRequested{false};
        bool m_Ipv4StandbyProbeUrgent = false;
        uint16_t m_ActiveIpv4ProbeRound = 0;
#endif
        std::atomic<bool> m_EncryptionEnabled{true};
        std::atomic<int32_t> m_Route{0};
        std::atomic<int32_t> m_PunchDelayMs{0};
        std::atomic<bool> m_ServerSamePublicNet{false};
        std::atomic<uint32_t> m_RttMs{0};
        std::atomic<uint64_t> m_RttSampleSeq{0};

        std::mutex m_SendMutex;
        std::mutex m_RecvCryptoMutex;
        relaypath::FirstDirectPacket m_FirstDirect;
        Aes256GcmContext m_EncCtx;
        Aes256GcmContext m_DecCtx;
        uint8_t m_MasterKey[32]{};
        bool m_HasMasterKey = false;
        std::atomic<uint64_t> m_SendSequence{1};

        uint64_t m_FirstRecvSeq = 0;
        uint64_t m_MaxRecvSeq = 0;
        uint64_t m_RecvWindowMask = 0;
        PacketReplayWindow m_ReplayWindow;
        uint64_t m_MediaPathChangedAtUs = 0;
        relaypath::P2pPathQuality m_P2pQuality;
        uint64_t m_WinStartMs = 0;
        uint64_t m_WinRecv = 0;
        uint64_t m_WinLost = 0;
        uint64_t m_PrevWinRecv = 0;
        uint64_t m_PrevWinLost = 0;
        std::atomic<uint32_t> m_RecentLossX100{0};
        std::atomic<uint64_t> m_RecentReceivedSamples{0};
        std::atomic<uint64_t> m_RecentLossSampleMs{0};
        std::atomic<uint64_t> m_LastPacketLossMs{0};
        std::atomic<uint64_t> m_RecvPacketCount{0};
        std::atomic<uint64_t> m_LostPacketCount{0};

        std::mutex m_RelayRecvMutex;
        std::condition_variable m_RelayRecvCv;
        std::deque<std::vector<uint8_t>> m_RelayRecvQueue;

        std::mutex m_RelaySendMutex;
        std::deque<RelayOutgoingPacket> m_RelayHighSendQueue;
        std::vector<uint8_t> m_RelayKeepalivePacket;
        std::deque<RelayOutgoingPacket> m_RelayAudioSendQueue;
        std::deque<RelayOutgoingPacket> m_RelayDropSendQueue;

        std::atomic<bool> m_KcpEnabled{false};
        std::atomic<bool> m_KcpActive{false};
        std::mutex m_KcpMutex;
        std::condition_variable m_KcpPumpCv;
        bool m_KcpStop = false;
        std::unique_ptr<kcp::KcpSession> m_KcpCtrl;
        std::unique_ptr<kcp::KcpSession> m_KcpAux;
        proto::AuxChunkRoute m_AuxChunkRoute;
        std::deque<std::vector<uint8_t>> m_KcpDeliveredQueue;
        std::thread m_KcpPumpThread;

        std::mutex m_UpgradeMutex;
        std::condition_variable m_UpgradeCv;
        relaypath::StandbyPolicy m_StandbyPolicy;
        bool m_UpgradeEnabled = false;
        bool m_RelayPreferred = false;
        bool m_AutomaticRelayRequested = false;
        bool m_UpgradeStop = false;
        bool m_UpgradeDeclined = false;
        bool m_ResumeDirectRequested = false;
        bool m_ResumeProbeNow = false;
        std::atomic<bool> m_UpgradeLoopRunning{false};
        relaypath::RelayRetry m_RelayRetry;
        uint16_t m_LastHostProbeRound = 0;
        bool m_HostUpgradeRunning = false;
        std::string m_UpgradeStunHost;
        uint16_t m_UpgradeStunPort = 0;
        int32_t m_UpgradeInitialDelayMs = 38000;
        int32_t m_UpgradeIntervalMs = 45000;
        bool m_UpgradeAnswerReady = false;
        uint16_t m_PeerProbeReadyRound = 0;
        uint8_t m_PeerProbeReadyToken[16]{};
        uint16_t m_UpgradeAnswerRound = 0;
        uint8_t m_UpgradeAnswerToken[16]{};
        std::string m_UpgradeAnswerCandidates;
        std::shared_ptr<MobileTransport> m_ActiveUpgradeProbe;
        std::thread m_UpgradeThread;
        std::thread m_HostUpgradeThread;
        std::atomic<uint8_t> m_PeerCaps{0};
    };
}
