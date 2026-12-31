#pragma once

#include "OsmiumCommon.h"
#include "OsmiumProtocol.h"
#include <map>
#include "HostSystemAgent.h"
#include "HostTouchInjector.h"
#include <atomic>
#include <memory>
#include <mutex>
#include <optional>

namespace osmium
{
    class UsbIpVirtualDevices;


    enum class HeldInputRoute : uint8_t
    {
        None = 0,
        Local = 1,
        Agent = 2,
        VirtualHid = 3,
        HidMaestro = 4
    };

    enum class HidMaestroOp : int32_t
    {
        Start = 0, Status = 1, Stop = 2, Key = 3, Button = 4, Move = 5, Wheel = 6
    };

    enum class HidMaestroState : int32_t { Detached = -2, Failed = -1, Preparing = 0, Ready = 1 };

    class HostInputInjector
    {
    public:
        explicit HostInputInjector(bool allowAgentForwarding = true);
        ~HostInputInjector();

        HostInputInjector(const HostInputInjector&) = delete;
        HostInputInjector& operator=(const HostInputInjector&) = delete;

        void SetTargetDisplayRect(RECT rect);
        void SetSuppressTouchFeedback(bool suppress);
        RECT GetTargetDisplayRect();
        void SetEnabled(bool enabled) { m_Enabled = enabled; }
        void SetVirtualDevices(UsbIpVirtualDevices* virtualDevices) { m_VirtualDevices = virtualDevices; }
        void SetInputBackend(proto::InputBackend backend);
        void SetHidMaestroCallback(OsmiumHidMaestroCallback callback) { m_HidMaestro.store(callback); }
        bool HasHidMaestro() const { return m_HidMaestro.load() != nullptr; }
        int32_t HidMaestro(HidMaestroOp op, int32_t first = 0, int32_t second = 0);

        void InjectPacket(const uint8_t* data, size_t len);
        uint64_t LastDesktopInputMs() const { return m_LastDesktopInputMs.load(std::memory_order_relaxed); }
        void ReleaseAllInputs();


        void ReconcileHeldInput(uint8_t heldButtons, const uint8_t* heldKeys32);
        void ReconcileKeyboard(const uint8_t* heldKeys);
        void ReleaseKeyboard();
        void ReleaseHeldInput();
        bool HasHeldInput() const;

    private:
        struct HeldMouseButton
        {
            HeldInputRoute route = HeldInputRoute::None;
            uint16_t pressId = 0;
            bool sawPress = false;
            bool sawRelease = false;
        };

        bool WillUseVirtualMouse(const uint8_t* data, size_t len) const;
        HeldInputRoute VirtualMouseRoute() const;
        HeldInputRoute TryPressVirtualKey(uint16_t scan);
        void ReleaseVirtualKey(HeldInputRoute route, uint16_t scan);
        bool EnsureAgentConnectedLocked();
        void CloseAgentPipeLocked();
        bool SendAgentMessageLocked(AgentInputOp op, const void* payload, size_t payloadLen);
        bool SyncAgentTouchFeedbackLocked();
        void RememberLegacyTouchesLocked(const uint8_t* data, size_t len);
        bool TryForwardPacketToAgent(const uint8_t* data, size_t len);
        bool TryForwardReleaseAllToAgent();

        void InjectKey(const proto::InputKeyPayload& pkt);
        void AlignNumLock(const proto::InputKeyboardKeyPayload& key);
        void InjectKeyboardKey(const proto::InputKeyboardKeyPayload& pkt);
        void InjectMouseButton(const proto::InputMouseButtonPayload& pkt);
        void InjectMouseClick(const proto::InputMouseClickPayload& pkt);
        void ReleaseMouseButton(uint8_t button, HeldMouseButton& held);
        HeldInputRoute RouteKey(const proto::InputKeyPayload& pkt, HeldInputRoute forced);
        HeldInputRoute RouteKeyboardKey(const proto::InputKeyboardKeyPayload& pkt, HeldInputRoute route);
        HeldInputRoute RouteMouseButton(const proto::InputMouseButtonPayload& pkt, HeldInputRoute forced);

        bool SyncInputDesktop();
        UINT SendInputWithDesktopRetry(INPUT& input);
        void HandleKey(const proto::InputKeyPayload& pkt);
        bool HandleKeyboardKey(const proto::InputKeyboardKeyPayload& pkt);
        void HandleMouseMove(const proto::InputMouseMovePayload& pkt);
        void HandleMouseButtonLocal(const proto::InputMouseButtonPayload& pkt);
        void HandleMouseWheel(const proto::InputMouseWheelPayload& pkt);
        void HandleUnicodeText(const uint8_t* data, size_t len);
        void HandleTouch(const uint8_t* data, size_t len);
        void HandleSecureTouch(const uint8_t* data, size_t len);
        void HandleGamepad(const proto::InputGamepadPayload& pkt);

        RECT m_DisplayRect{0, 0, 1920, 1080};
        bool m_SuppressTouchFeedback = false;
        std::unique_ptr<HostTouchInjector> m_Touch;
        std::optional<proto::InputTouchContact> m_SecureTouchDown;
        std::optional<uint16_t> m_LastSecureTouchEdge;
        std::mutex m_RectMutex;
        std::atomic<bool> m_Enabled{true};
        std::atomic<uint64_t> m_LastDesktopInputMs{0};
        std::atomic<proto::InputBackend> m_InputBackend{proto::InputBackend::UserMode};
        std::atomic<OsmiumHidMaestroCallback> m_HidMaestro{nullptr};
        UsbIpVirtualDevices* m_VirtualDevices = nullptr;
        HDESK m_LastInputDesk = nullptr;
        int32_t m_WheelAccumX = 0;
        int32_t m_WheelAccumY = 0;
        bool m_LoggedFirstMove = false;
        bool m_LoggedSendErr = false;
        bool m_LoggedDesktopSyncError = false;
        unsigned m_SecureMouseButtonsForwarded = 0;
        unsigned m_SecureMouseButtonsLogged = 0;
        bool m_LoggedSecureTouch = false;

        bool m_AllowAgentForwarding = true;
        std::mutex m_AgentMutex;
        HANDLE m_AgentPipe = INVALID_HANDLE_VALUE;
        AgentInputProtocol m_AgentProtocol = AgentInputProtocol::Unavailable;
        proto::InputTouchPayload m_LegacyTouchCancel{};
        uint64_t m_LastAgentProbeMs = 0;
        std::atomic<bool> m_AgentRectDirty{true};
        bool m_LoggedAgentErr = false;

        struct HeldKey
        {
            HeldInputRoute route = HeldInputRoute::None;
            uint8_t isExtended = 0;
            uint16_t scanCode = 0;
        };

        struct HeldKeyboardKey
        {
            proto::InputKeyboardKeyPayload key;
            HeldInputRoute route;
        };
        std::optional<bool> m_PendingNumLock;
        uint64_t m_NumLockDeadline = 0;

        mutable std::mutex m_HeldMutex;
        HeldMouseButton m_HeldButtons[proto::kMouseButtonCount]{};
        HeldKey m_HeldKeys[256]{};
        std::map<uint16_t, HeldKeyboardKey> m_KeyboardKeys;
    };
}
