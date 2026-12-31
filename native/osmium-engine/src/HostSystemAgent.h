#pragma once

#include "OsmiumCommon.h"
#include <cstdint>
#include <string>
#include <vector>

namespace osmium
{
    constexpr uint32_t kAgentInputMagic = 0x494D534Fu;

    enum class AgentInputOp : uint8_t
    {
        Ping = 1,
        SetDisplayRect = 2,
        InjectPacket = 3,
        ReleaseAllInputs = 4,
        CaptureSecureDesktop = 5,
        WakeDisplay = 6,
        RestoreForeground = 7,
        PrepareLockPin = 8,
        FillLockPin = 9,
        SetTouchFeedback = 10
    };

    enum class AgentInputProtocol : uint8_t
    {
        Unavailable,
        Legacy,
        AtomicClicks,
        AtomicClicksWithTouchFeedback
    };

#pragma pack(push, 1)
    struct AgentInputMsgHeader
    {
        uint32_t magic;
        uint8_t op;
        uint8_t reserved[3];
        uint32_t payloadLen;
    };

    struct AgentCaptureRequest
    {
        RECT src;
        uint8_t drawCursor;
    };


    struct AgentCaptureReply
    {
        uint32_t magic;
        int32_t width;
        int32_t height;
        uint32_t bytes;
    };

    struct AgentRestoreForegroundRequest
    {
        uint64_t targetHwnd;
        uint64_t expectedForegroundHwnd;
    };
#pragma pack(pop)


    class AgentSecureDesktopCapture
    {
    public:
        AgentSecureDesktopCapture() = default;
        ~AgentSecureDesktopCapture();
        AgentSecureDesktopCapture(const AgentSecureDesktopCapture&) = delete;
        AgentSecureDesktopCapture& operator=(const AgentSecureDesktopCapture&) = delete;

        bool Capture(RECT src, bool drawCursor, std::vector<uint8_t>& outPixels);

    private:
        bool Connect();
        void Close();
        void LogCaptureFailure();
        bool Transfer(void* buf, DWORD len, bool write, DWORD* outDone, bool* outMore);

        HANDLE m_Pipe = INVALID_HANDLE_VALUE;
        HANDLE m_Event = nullptr;
        uint64_t m_LastConnectMs = 0;
        uint64_t m_LastFailureLogMs = 0;
        uint64_t m_FailureCount = 0;
    };

    class HostSystemAgent
    {
    public:
        HostSystemAgent() = default;
        ~HostSystemAgent();

        static bool SyncThreadDesktopToInput(HDESK* inOutLastDesk = nullptr, ACCESS_MASK additionalAccess = 0);
        static bool IsSessionLocked();
        static bool IsInputDesktopSecure();
        static bool PrepareLockPin();
        static bool FillLockPin(const uint8_t* digits, size_t length);
        void UpdateDesktopForeground(bool locked, bool secureDesktop);

        bool SendCtrlAltDel();
        bool OpenTaskManager();

        void ResetOnDisconnect();

        static int RunSystemServiceMain();
        static int RunOneShotSasServiceMain();
        static int RunInputAgentMain();

        static bool InstallSystemService();
        static bool UninstallSystemService();
        static bool IsSystemServiceRunning();

        static std::wstring GetInputAgentPipeName(DWORD sessionId);
        static AgentInputProtocol ProbeInputAgent(HANDLE pipe);
        static bool WriteInputAgentPipe(HANDLE pipe, const void* data, DWORD size);
        static bool RequestServiceEnsureInputAgent(DWORD timeoutMs = 2000);
        static bool WakeDisplay(bool forcePulse = false);

    private:
        bool EnsureSoftwareSasPolicyEnabled();
        void RestoreSoftwareSasPolicy();
        bool InvokeSasViaLocalSystemHelper();

        struct DesktopForeground
        {
            HWND current = nullptr;
            HWND previous = nullptr;
            std::vector<HWND> backgroundCandidates;
            bool wasSecure = false;
            uint64_t returnDeadlineMs = 0;
        };

        DesktopForeground m_DesktopForeground;
        bool m_ModifiedSasReg = false;
        bool m_HadOrigSasVal = false;
        DWORD m_OrigSasVal = 0;
    };
}
