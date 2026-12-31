#include "HostInputInjector.h"
#include "HostMouseInput.h"
#include "KeyboardHidReport.h"
#include "KeyboardInput.h"
#include "HostSystemAgent.h"
#include "DriverSetupHelper.h"
#include "UsbIpVirtualDevices.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace osmium
{
    namespace
    {
        bool RequiresAtomicClickSupport(const uint8_t* data, size_t len)
        {
            const auto type = static_cast<proto::AppPacketType>(data[0]);
            if (type == proto::AppPacketType::InputMouseClick) return true;
            if (type != proto::AppPacketType::InputTouch ||
                len != proto::kInputTouchHeaderSize + sizeof(proto::InputTouchContact)) return false;

            const auto* touch = reinterpret_cast<const proto::InputTouchPayload*>(data);
            return touch->count == 1 && touch->contacts[0].phase == static_cast<uint8_t>(proto::TouchPhase::Tap);
        }
    }

    HostInputInjector::HostInputInjector(bool allowAgentForwarding)
        : m_AllowAgentForwarding(allowAgentForwarding)
    {
    }

    HostInputInjector::~HostInputInjector()
    {
        {
            std::lock_guard<std::mutex> lock(m_AgentMutex);
            CloseAgentPipeLocked();
        }
        if (m_LastInputDesk)
        {
            CloseDesktop(m_LastInputDesk);
            m_LastInputDesk = nullptr;
        }
    }

    void HostInputInjector::SetTargetDisplayRect(RECT rect)
    {
        {
            std::lock_guard<std::mutex> lock(m_RectMutex);
            m_DisplayRect = rect;
            if (m_Touch) m_Touch->SetTargetDisplayRect(rect);
        }
        m_AgentRectDirty.store(true);
    }

    void HostInputInjector::SetSuppressTouchFeedback(bool suppress)
    {
        std::lock_guard agentLock(m_AgentMutex);
        {
            std::lock_guard rectLock(m_RectMutex);
            if (m_SuppressTouchFeedback == suppress) return;
            m_SuppressTouchFeedback = suppress;
            if (m_Touch) m_Touch->SetSuppressFeedback(suppress);
        }
        if (m_AgentPipe != INVALID_HANDLE_VALUE) SyncAgentTouchFeedbackLocked();
    }

    RECT HostInputInjector::GetTargetDisplayRect()
    {
        std::lock_guard<std::mutex> lock(m_RectMutex);
        return m_DisplayRect;
    }

    int32_t HostInputInjector::HidMaestro(HidMaestroOp op, int32_t first, int32_t second)
    {
        auto callback = m_HidMaestro.load();
        return callback ? callback(this, static_cast<int32_t>(op), first, second) : -1;
    }

    void HostInputInjector::SetInputBackend(proto::InputBackend backend)
    {
        const auto previous = m_InputBackend.exchange(backend);
        if (previous == proto::InputBackend::HidMaestro && previous != backend)
            HidMaestro(HidMaestroOp::Stop);
    }

    HeldInputRoute HostInputInjector::VirtualMouseRoute() const
    {
        const auto backend = m_InputBackend.load();
        if (backend == proto::InputBackend::HidMaestro) return HeldInputRoute::HidMaestro;
        if (backend == proto::InputBackend::VirtualHid && m_VirtualDevices && m_VirtualDevices->HasActiveHidConsumer())
            return HeldInputRoute::VirtualHid;
        return HeldInputRoute::None;
    }

    bool HostInputInjector::WillUseVirtualMouse(const uint8_t* data, size_t len) const
    {
        if (VirtualMouseRoute() == HeldInputRoute::None || !data || len < sizeof(proto::AppPacketHeader))
        {
            return false;
        }

        const auto* hdr = reinterpret_cast<const proto::AppPacketHeader*>(data);
        switch (static_cast<proto::AppPacketType>(hdr->type))
        {
        case proto::AppPacketType::InputMouseMove:
            if (len >= sizeof(proto::InputMouseMovePayload))
            {
                const auto* pkt = reinterpret_cast<const proto::InputMouseMovePayload*>(data);
                return !pkt->isAbsolute;
            }
            return false;
        case proto::AppPacketType::InputMouseButton:
            return len >= sizeof(proto::InputMouseButtonPayload);
        case proto::AppPacketType::InputMouseWheel:
            return len >= sizeof(proto::InputMouseWheelPayload);
        default:
            return false;
        }
    }

    void HostInputInjector::CloseAgentPipeLocked()
    {
        if (m_AgentPipe != INVALID_HANDLE_VALUE)
        {
            CloseHandle(m_AgentPipe);
            m_AgentPipe = INVALID_HANDLE_VALUE;
        }
        m_AgentProtocol = AgentInputProtocol::Unavailable;
        m_LegacyTouchCancel.count = 0;
    }

    bool HostInputInjector::EnsureAgentConnectedLocked()
    {
        if (!m_AllowAgentForwarding)
        {
            return false;
        }

        static const bool s_RunningAsSystem = DriverSetupHelper::IsRunningAsSystem();
        if (s_RunningAsSystem)
        {
            return false;
        }

        if (m_AgentPipe != INVALID_HANDLE_VALUE)
        {
            return true;
        }

        const uint64_t nowMs = NowMillis();
        if (m_LastAgentProbeMs != 0 && (nowMs - m_LastAgentProbeMs) < 1500)
        {
            return false;
        }
        m_LastAgentProbeMs = nowMs;

        DWORD mySid = 0;
        if (!ProcessIdToSessionId(GetCurrentProcessId(), &mySid))
        {
            return false;
        }

        std::wstring pipeName = HostSystemAgent::GetInputAgentPipeName(mySid);
        auto tryOpenPipe = [&]() -> HANDLE
        {
            HANDLE h = CreateFileW(
                pipeName.c_str(),
                GENERIC_READ | GENERIC_WRITE,
                0,
                nullptr,
                OPEN_EXISTING,
                FILE_FLAG_OVERLAPPED,
                nullptr);
            if (h == INVALID_HANDLE_VALUE && GetLastError() == ERROR_PIPE_BUSY)
            {
                if (WaitNamedPipeW(pipeName.c_str(), 150))
                {
                    h = CreateFileW(
                        pipeName.c_str(),
                        GENERIC_READ | GENERIC_WRITE,
                        0,
                        nullptr,
                        OPEN_EXISTING,
                        FILE_FLAG_OVERLAPPED,
                        nullptr);
                }
            }
            return h;
        };

        HANDLE h = tryOpenPipe();
        if (h == INVALID_HANDLE_VALUE)
        {
            if (HostSystemAgent::RequestServiceEnsureInputAgent(1500))
            {
                h = tryOpenPipe();
            }
        }

        if (h == INVALID_HANDLE_VALUE)
        {
            return false;
        }

        DWORD mode = PIPE_READMODE_MESSAGE;
        const auto protocol = SetNamedPipeHandleState(h, &mode, nullptr, nullptr)
            ? HostSystemAgent::ProbeInputAgent(h)
            : AgentInputProtocol::Unavailable;
        if (protocol == AgentInputProtocol::Unavailable)
        {
            CloseHandle(h);
            if (!m_LoggedAgentErr)
            {
                m_LoggedAgentErr = true;
                OSM_LOG_WARN("SYSTEM input agent did not confirm the pipe connection, using local input");
            }
            return false;
        }

        m_AgentPipe = h;
        m_AgentProtocol = protocol;
        if (m_SuppressTouchFeedback && !SyncAgentTouchFeedbackLocked()) return false;
        m_AgentRectDirty.store(true);
        m_LoggedAgentErr = false;
        OSM_LOG_INFO("HostInputInjector connected to SYSTEM input agent (session=%lu)", mySid);
        return true;
    }

    bool HostInputInjector::SendAgentMessageLocked(AgentInputOp op, const void* payload, size_t payloadLen)
    {
        if (m_AgentPipe == INVALID_HANDLE_VALUE || payloadLen > 65536)
        {
            return false;
        }

        const size_t totalLen = sizeof(AgentInputMsgHeader) + payloadLen;
        AgentInputMsgHeader hdr{};
        hdr.magic = kAgentInputMagic;
        hdr.op = static_cast<uint8_t>(op);
        hdr.payloadLen = static_cast<uint32_t>(payloadLen);

        uint8_t stackBuf[512];
        std::vector<uint8_t> heapBuf;
        uint8_t* buf = stackBuf;
        if (totalLen > sizeof(stackBuf))
        {
            heapBuf.resize(totalLen);
            buf = heapBuf.data();
        }

        memcpy(buf, &hdr, sizeof(hdr));
        if (payloadLen > 0 && payload)
        {
            memcpy(buf + sizeof(hdr), payload, payloadLen);
        }

        if (!HostSystemAgent::WriteInputAgentPipe(m_AgentPipe, buf, static_cast<DWORD>(totalLen)))
        {
            DWORD err = GetLastError();
            CloseAgentPipeLocked();
            if (!m_LoggedAgentErr)
            {
                m_LoggedAgentErr = true;
                OSM_LOG_WARN("HostInputInjector write to SYSTEM input agent failed (err=%lu), falling back locally",
                             err);
            }
            const uint64_t nowMs = NowMillis();
            m_LastAgentProbeMs = (nowMs > 1200) ? (nowMs - 1200) : 0;
            return false;
        }
        return true;
    }

    bool HostInputInjector::SyncAgentTouchFeedbackLocked()
    {
        if (m_AgentProtocol == AgentInputProtocol::AtomicClicksWithTouchFeedback)
        {
            const uint8_t suppress = m_SuppressTouchFeedback ? 1 : 0;
            return SendAgentMessageLocked(AgentInputOp::SetTouchFeedback, &suppress, sizeof(suppress));
        }
        if (!m_SuppressTouchFeedback || !m_LegacyTouchCancel.count) return true;
        const size_t length = proto::kInputTouchHeaderSize +
            m_LegacyTouchCancel.count * sizeof(proto::InputTouchContact);
        const bool sent = SendAgentMessageLocked(AgentInputOp::InjectPacket, &m_LegacyTouchCancel, length);
        m_LegacyTouchCancel.count = 0;
        return sent;
    }

    void HostInputInjector::RememberLegacyTouchesLocked(const uint8_t* data, size_t len)
    {
        if (len < proto::kInputTouchHeaderSize) return;
        const auto* touch = reinterpret_cast<const proto::InputTouchPayload*>(data);
        if (touch->count > proto::kMaxTouchContacts ||
            len < proto::kInputTouchHeaderSize + touch->count * sizeof(proto::InputTouchContact)) return;

        m_LegacyTouchCancel.hdr.type = static_cast<uint8_t>(proto::AppPacketType::InputTouch);
        m_LegacyTouchCancel.seq = static_cast<uint16_t>(touch->seq + 1);
        m_LegacyTouchCancel.count = 0;
        for (uint8_t i = 0; i < touch->count; ++i)
        {
            const auto& contact = touch->contacts[i];
            const auto phase = static_cast<proto::TouchPhase>(contact.phase);
            if (phase != proto::TouchPhase::Down && phase != proto::TouchPhase::Move) continue;
            auto& cancel = m_LegacyTouchCancel.contacts[m_LegacyTouchCancel.count++];
            cancel.id = contact.id;
            cancel.phase = static_cast<uint8_t>(proto::TouchPhase::Cancel);
        }
    }

    bool HostInputInjector::TryForwardPacketToAgent(const uint8_t* data, size_t len)
    {
        std::lock_guard<std::mutex> lock(m_AgentMutex);
        if (!EnsureAgentConnectedLocked())
        {
            return false;
        }
        const auto type = static_cast<proto::AppPacketType>(data[0]);
        const bool legacyTouch = type == proto::AppPacketType::InputTouch &&
            m_AgentProtocol != AgentInputProtocol::AtomicClicksWithTouchFeedback;
        if ((legacyTouch && m_SuppressTouchFeedback) ||
            (m_AgentProtocol == AgentInputProtocol::Legacy && RequiresAtomicClickSupport(data, len)))
        {
            return false;
        }

        if (m_AgentRectDirty.exchange(false))
        {
            RECT rect{};
            {
                std::lock_guard<std::mutex> rlock(m_RectMutex);
                rect = m_DisplayRect;
            }
            if (!SendAgentMessageLocked(AgentInputOp::SetDisplayRect, &rect, sizeof(rect)))
            {
                m_AgentRectDirty.store(true);
                return false;
            }
        }

        if (!SendAgentMessageLocked(AgentInputOp::InjectPacket, data, len)) return false;

        if (legacyTouch) RememberLegacyTouchesLocked(data, len);
        if (type == proto::AppPacketType::InputMouseButton &&
            len >= sizeof(proto::InputMouseButtonPayload))
        {
            const auto* button = reinterpret_cast<const proto::InputMouseButtonPayload*>(data);
            if (m_SecureMouseButtonsForwarded < 8 && HostSystemAgent::IsInputDesktopSecure())
            {
                ++m_SecureMouseButtonsForwarded;
                OSM_LOG_INFO("Forwarded secure desktop mouse button %u (down=%d, seq=%u) to SYSTEM input agent",
                             button->button, button->isDown != 0, button->hdr.reserved);
            }
        }
        else if (type == proto::AppPacketType::InputTouch && !m_LoggedSecureTouch &&
                 HostSystemAgent::IsInputDesktopSecure())
        {
            m_LoggedSecureTouch = true;
            OSM_LOG_INFO("Forwarded native touch on secure desktop to SYSTEM input agent for mouse fallback");
        }
        return true;
    }

    bool HostInputInjector::TryForwardReleaseAllToAgent()
    {
        std::lock_guard<std::mutex> lock(m_AgentMutex);
        m_LegacyTouchCancel.count = 0;
        m_SecureMouseButtonsForwarded = 0;
        m_LoggedSecureTouch = false;
        if (!EnsureAgentConnectedLocked())
        {
            return false;
        }
        return SendAgentMessageLocked(AgentInputOp::ReleaseAllInputs, nullptr, 0);
    }

    void HostInputInjector::InjectPacket(const uint8_t* data, size_t len)
    {
        if (!m_Enabled.load() || !data || len < sizeof(proto::AppPacketHeader)) return;

        const auto* hdr = reinterpret_cast<const proto::AppPacketHeader*>(data);
        const auto pktType = static_cast<proto::AppPacketType>(hdr->type);
        const bool isInputPkt =
            pktType == proto::AppPacketType::InputKey ||
            pktType == proto::AppPacketType::InputKeyboardKey ||
            pktType == proto::AppPacketType::InputMouseMove ||
            pktType == proto::AppPacketType::InputMouseButton ||
            pktType == proto::AppPacketType::InputMouseClick ||
            pktType == proto::AppPacketType::InputMouseWheel ||
            pktType == proto::AppPacketType::InputUnicodeText ||
            pktType == proto::AppPacketType::InputTouch ||
            pktType == proto::AppPacketType::InputGamepad;

        if (!isInputPkt) return;

        // Continuous gamepad state reports do not indicate desktop activity.
        if (pktType != proto::AppPacketType::InputGamepad)
            m_LastDesktopInputMs.store(NowMillis(), std::memory_order_relaxed);

        if (pktType == proto::AppPacketType::InputGamepad && len >= sizeof(proto::InputGamepadPayload))
        {
            HandleGamepad(*reinterpret_cast<const proto::InputGamepadPayload*>(data));
            return;
        }

        if (pktType == proto::AppPacketType::InputKey && len >= sizeof(proto::InputKeyPayload))
        {
            InjectKey(*reinterpret_cast<const proto::InputKeyPayload*>(data));
            return;
        }
        if (pktType == proto::AppPacketType::InputKeyboardKey && len == sizeof(proto::InputKeyboardKeyPayload))
        {
            InjectKeyboardKey(*reinterpret_cast<const proto::InputKeyboardKeyPayload*>(data));
            return;
        }
        if (pktType == proto::AppPacketType::InputMouseButton && len >= sizeof(proto::InputMouseButtonPayload))
        {
            InjectMouseButton(*reinterpret_cast<const proto::InputMouseButtonPayload*>(data));
            return;
        }
        if (pktType == proto::AppPacketType::InputMouseClick)
        {
            if (len == sizeof(proto::InputMouseClickPayload))
                InjectMouseClick(*reinterpret_cast<const proto::InputMouseClickPayload*>(data));
            return;
        }

        if (m_AllowAgentForwarding && !WillUseVirtualMouse(data, len))
        {
            if (TryForwardPacketToAgent(data, len))
            {
                return;
            }
        }

        switch (pktType)
        {
        case proto::AppPacketType::InputMouseMove:
            if (len >= sizeof(proto::InputMouseMovePayload))
            {
                HandleMouseMove(*reinterpret_cast<const proto::InputMouseMovePayload*>(data));
            }
            break;
        case proto::AppPacketType::InputMouseWheel:
            if (len >= sizeof(proto::InputMouseWheelPayload))
            {
                HandleMouseWheel(*reinterpret_cast<const proto::InputMouseWheelPayload*>(data));
            }
            break;
        case proto::AppPacketType::InputUnicodeText:
            HandleUnicodeText(data, len);
            break;
        case proto::AppPacketType::InputTouch:
            HandleTouch(data, len);
            break;
        default:
            break;
        }
    }

    namespace
    {
        uint8_t HidButtonBit(uint8_t button)
        {
            switch (button)
            {
            case 1: return 0x01;
            case 3: return 0x02;
            case 2: return 0x04;
            case 4: return 0x08;
            case 5: return 0x10;
            default: return 0;
            }
        }
    }

    HeldInputRoute HostInputInjector::RouteMouseButton(const proto::InputMouseButtonPayload& pkt,
                                                       HeldInputRoute forced)
    {
        const uint8_t hidBit = HidButtonBit(pkt.button);
        const auto route = forced == HeldInputRoute::None ? VirtualMouseRoute() : forced;
        if (route == HeldInputRoute::HidMaestro && hidBit)
        {
            if (HidMaestro(HidMaestroOp::Button, hidBit, pkt.isDown) > 0 || forced == HeldInputRoute::HidMaestro)
                return HeldInputRoute::HidMaestro;
        }
        if (route == HeldInputRoute::VirtualHid && hidBit && m_VirtualDevices)
        {
            m_VirtualDevices->PushMouseButton(hidBit, pkt.isDown != 0);
            return HeldInputRoute::VirtualHid;
        }
        if (forced != HeldInputRoute::Local && m_AllowAgentForwarding &&
            TryForwardPacketToAgent(reinterpret_cast<const uint8_t*>(&pkt), sizeof(pkt)))
        {
            return HeldInputRoute::Agent;
        }
        HandleMouseButtonLocal(pkt);
        return HeldInputRoute::Local;
    }

    HeldInputRoute HostInputInjector::RouteKey(const proto::InputKeyPayload& pkt, HeldInputRoute forced)
    {
        const auto scan = static_cast<uint16_t>(pkt.scanCode | (pkt.isExtended ? 0xE000 : 0));
        if (forced == HeldInputRoute::VirtualHid || forced == HeldInputRoute::HidMaestro)
        {
            if (!pkt.isDown) ReleaseVirtualKey(forced, scan);
            return forced;
        }
        if (forced == HeldInputRoute::None && pkt.isDown && pkt.vkCode > 0 && pkt.vkCode < 255 &&
            proto::IsVirtualKeyboardMouse(m_InputBackend.load()))
        {
            const auto route = TryPressVirtualKey(scan);
            if (route != HeldInputRoute::None) return route;
        }
        if (forced != HeldInputRoute::Local && m_AllowAgentForwarding &&
            TryForwardPacketToAgent(reinterpret_cast<const uint8_t*>(&pkt), sizeof(pkt)))
        {
            return HeldInputRoute::Agent;
        }
        HandleKey(pkt);
        return HeldInputRoute::Local;
    }

    void HostInputInjector::InjectMouseButton(const proto::InputMouseButtonPayload& pkt)
    {
        if (pkt.button == 0 || pkt.button > proto::kMouseButtonCount) return;

        std::lock_guard<std::mutex> lock(m_HeldMutex);
        auto& held = m_HeldButtons[pkt.button - 1];
        if (pkt.pressId != 0 && pkt.pressId != held.pressId)
        {
            if (held.pressId != 0 && static_cast<int16_t>(pkt.pressId - held.pressId) <= 0) return;
            ReleaseMouseButton(pkt.button, held);
            held = {};
            held.pressId = pkt.pressId;
        }

        if (!pkt.isDown)
        {
            held.sawRelease = true;
            if (held.route == HeldInputRoute::None) return;
            RouteMouseButton(pkt, held.route);
            held.route = HeldInputRoute::None;
            return;
        }

        if (held.route != HeldInputRoute::None || (pkt.pressId != 0 && held.sawPress)) return;
        held.sawPress = true;
        held.route = RouteMouseButton(pkt, HeldInputRoute::None);
        if (pkt.pressId != 0 && held.sawRelease) ReleaseMouseButton(pkt.button, held);
    }

    void HostInputInjector::InjectMouseClick(const proto::InputMouseClickPayload& pkt)
    {
        const uint8_t hidBit = HidButtonBit(pkt.button);
        if (!hidBit || pkt.hasPosition > 1 ||
            (pkt.hasPosition && (!std::isfinite(pkt.x) || !std::isfinite(pkt.y)))) return;

        std::lock_guard<std::mutex> lock(m_HeldMutex);
        if (m_HeldButtons[pkt.button - 1].route != HeldInputRoute::None) return;

        if (!pkt.hasPosition)
        {
            const auto route = VirtualMouseRoute();
            if (route == HeldInputRoute::HidMaestro)
            {
                if (HidMaestro(HidMaestroOp::Button, hidBit, 1) > 0)
                {
                    HidMaestro(HidMaestroOp::Button, hidBit, 0);
                    return;
                }
            }
            else if (route == HeldInputRoute::VirtualHid)
            {
                m_VirtualDevices->PushMouseButton(hidBit, true);
                m_VirtualDevices->PushMouseButton(hidBit, false);
                return;
            }
        }

        if (m_AllowAgentForwarding &&
            TryForwardPacketToAgent(reinterpret_cast<const uint8_t*>(&pkt), sizeof(pkt))) return;
        if (!SyncInputDesktop()) return;

        INPUT position{};
        if (pkt.hasPosition)
        {
            POINT target{};
            position = MakeAbsoluteMouseInput(GetTargetDisplayRect(), pkt.x, pkt.y, target);
        }
        if (!SendMouseClickInput(pkt.button, pkt.hasPosition ? &position : nullptr) && !m_LoggedSendErr)
        {
            m_LoggedSendErr = true;
            OSM_LOG_WARN("Host mouse click failed (button=%u, err=%lu)", pkt.button, GetLastError());
        }
    }

    void HostInputInjector::ReleaseMouseButton(uint8_t button, HeldMouseButton& held)
    {
        if (held.route == HeldInputRoute::None) return;
        proto::InputMouseButtonPayload up{};
        up.hdr.type = static_cast<uint8_t>(proto::AppPacketType::InputMouseButton);
        up.button = button;
        up.pressId = held.pressId;
        RouteMouseButton(up, held.route);
        held.route = HeldInputRoute::None;
        held.sawRelease = true;
    }

    void HostInputInjector::InjectKey(const proto::InputKeyPayload& pkt)
    {
        if (pkt.vkCode >= 256)
        {
            RouteKey(pkt, HeldInputRoute::None);
            return;
        }
        std::lock_guard<std::mutex> lock(m_HeldMutex);
        auto& held = m_HeldKeys[pkt.vkCode];
        if (held.route == HeldInputRoute::None)
        {
            if (pkt.isDown)
                held = {RouteKey(pkt, HeldInputRoute::None), pkt.isExtended, pkt.scanCode};
            return;
        }
        auto key = pkt;
        key.scanCode = held.scanCode;
        key.isExtended = held.isExtended;
        RouteKey(key, held.route);
        if (!pkt.isDown) held = {};
    }

    void HostInputInjector::ReleaseVirtualKey(HeldInputRoute route, uint16_t scan)
    {
        const auto usage = keyboard::HidUsageForScan(scan);
        if (route == HeldInputRoute::HidMaestro) HidMaestro(HidMaestroOp::Key, usage, 0);
        else if (m_VirtualDevices) m_VirtualDevices->PushKeyboardKey(usage, false);
    }

    HeldInputRoute HostInputInjector::TryPressVirtualKey(uint16_t scan)
    {
        const auto backend = m_InputBackend.load();
        if (backend == proto::InputBackend::UserMode) return HeldInputRoute::None;
        const uint8_t usage = keyboard::HidUsageForScan(scan);
        DWORD sessionId = 0;
        if (!usage || !ProcessIdToSessionId(GetCurrentProcessId(), &sessionId) ||
            sessionId != WTSGetActiveConsoleSessionId()) return HeldInputRoute::None;
        wchar_t name[32]{};
        DWORD required = 0;
        const HDESK desktop = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
        if (!desktop) return HeldInputRoute::None;
        const bool interactive = GetUserObjectInformationW(desktop, UOI_NAME, name, sizeof(name), &required) &&
            _wcsicmp(name, L"Default") == 0;
        CloseDesktop(desktop);
        if (!interactive || backend != m_InputBackend.load()) return HeldInputRoute::None;
        if (backend == proto::InputBackend::HidMaestro)
            return HidMaestro(HidMaestroOp::Key, usage, 1) > 0 ? HeldInputRoute::HidMaestro : HeldInputRoute::None;
        return m_VirtualDevices && m_VirtualDevices->PushKeyboardKey(usage, true)
            ? HeldInputRoute::VirtualHid : HeldInputRoute::None;
    }

    HeldInputRoute HostInputInjector::RouteKeyboardKey(const proto::InputKeyboardKeyPayload& pkt, HeldInputRoute route)
    {
        if (route == HeldInputRoute::VirtualHid || route == HeldInputRoute::HidMaestro)
        {
            if (pkt.edge == proto::KeyboardEdge::Up) ReleaseVirtualKey(route, pkt.scanCode);
            return route;
        }

        if (route == HeldInputRoute::None && m_InputBackend.load() != proto::InputBackend::UserMode &&
            pkt.mapping == proto::KeyboardMapping::Physical)
        {
            const auto selected = TryPressVirtualKey(pkt.scanCode);
            if (selected != HeldInputRoute::None) return selected;
        }

        if ((route == HeldInputRoute::None || route == HeldInputRoute::Agent) && m_AllowAgentForwarding)
        {
            if (TryForwardPacketToAgent(reinterpret_cast<const uint8_t*>(&pkt), sizeof(pkt))) return HeldInputRoute::Agent;
            if (route == HeldInputRoute::Agent) return HeldInputRoute::None;
        }
        return HandleKeyboardKey(pkt) ? HeldInputRoute::Local : HeldInputRoute::None;
    }

    void HostInputInjector::AlignNumLock(const proto::InputKeyboardKeyPayload& key)
    {
        const bool desired = (key.hdr.flags & proto::kKeyboardFlagNumLockOn) != 0;
        const auto state = GetKeyState(VK_NUMLOCK);
        const bool actual = (state & 1) != 0;
        const uint64_t now = GetTickCount64();
        if (m_PendingNumLock == actual || now >= m_NumLockDeadline) m_PendingNumLock.reset();
        if (m_PendingNumLock.value_or(actual) == desired || state < 0) return;

        proto::InputKeyboardKeyPayload toggle = key;
        toggle.hdr.flags = 0;
        toggle.scanCode = 0xe045;
        toggle.virtualKey = VK_NUMLOCK;
        toggle.mapping = proto::KeyboardMapping::Physical;
        toggle.edge = proto::KeyboardEdge::Down;
        const auto route = RouteKeyboardKey(toggle, HeldInputRoute::None);
        if (route == HeldInputRoute::None) return;
        toggle.edge = proto::KeyboardEdge::Up;
        RouteKeyboardKey(toggle, route);
        m_PendingNumLock = desired;
        m_NumLockDeadline = now + 350;
    }

    void HostInputInjector::InjectKeyboardKey(const proto::InputKeyboardKeyPayload& pkt)
    {
        if (!keyboard::IsValid(pkt)) return;
        const uint16_t id = keyboard::KeyIndex(pkt.scanCode, pkt.virtualKey);
        const bool syncNumLock = pkt.edge == proto::KeyboardEdge::Down &&
            (pkt.hdr.flags & proto::kKeyboardFlagHasNumLock) &&
            (pkt.virtualKey == VK_NUMLOCK || keyboard::IsNumericKeypadScan(pkt.scanCode));
        if (syncNumLock)
        {
            MSG msg{};
            PeekMessageW(&msg, nullptr, WM_KEYFIRST, WM_KEYLAST, PM_NOREMOVE | PM_NOYIELD);
        }
        std::lock_guard<std::mutex> lock(m_HeldMutex);
        auto held = m_KeyboardKeys.find(id);
        if (pkt.edge == proto::KeyboardEdge::Down)
        {
            if (held != m_KeyboardKeys.end()) return;
            auto key = pkt;
            if (syncNumLock)
            {
                AlignNumLock(pkt);
                if (pkt.virtualKey == VK_NUMLOCK) return;
                key.hdr.flags &= static_cast<uint8_t>(~(proto::kKeyboardFlagHasNumLock | proto::kKeyboardFlagNumLockOn));
            }
            const HeldInputRoute route = RouteKeyboardKey(key, HeldInputRoute::None);
            if (route != HeldInputRoute::None) m_KeyboardKeys.emplace(id, HeldKeyboardKey{key, route});
            return;
        }
        if (held == m_KeyboardKeys.end()) return;

        auto key = held->second.key;
        key.edge = pkt.edge;
        RouteKeyboardKey(key, held->second.route);
        if (pkt.edge == proto::KeyboardEdge::Up) m_KeyboardKeys.erase(held);
    }

    void HostInputInjector::ReconcileKeyboard(const uint8_t* heldKeys)
    {
        std::lock_guard<std::mutex> lock(m_HeldMutex);
        for (auto it = m_KeyboardKeys.begin(); it != m_KeyboardKeys.end();)
        {
            if (keyboard::IsHeld(heldKeys, it->first))
            {
                ++it;
                continue;
            }
            auto key = it->second.key;
            key.edge = proto::KeyboardEdge::Up;
            RouteKeyboardKey(key, it->second.route);
            it = m_KeyboardKeys.erase(it);
        }
    }

    void HostInputInjector::ReleaseKeyboard()
    {
        ReconcileKeyboard(nullptr);
    }

    void HostInputInjector::ReconcileHeldInput(uint8_t heldButtons, const uint8_t* heldKeys32)
    {
        HeldKey keys[256]{};
        bool hasStaleKeys = false;
        {
            std::lock_guard<std::mutex> lock(m_HeldMutex);
            for (uint8_t i = 0; i < proto::kMouseButtonCount; ++i)
            {
                auto& held = m_HeldButtons[i];
                if (held.route == HeldInputRoute::None || (heldButtons & (1U << i)) != 0) continue;
                const auto route = held.route;
                ReleaseMouseButton(static_cast<uint8_t>(i + 1), held);
                OSM_LOG_INFO("HostInputInjector released stale mouse button %d (route=%d)", i + 1,
                             static_cast<int>(route));
            }
            for (int vk = 0; vk < 256; ++vk)
            {
                const bool clientHeld = heldKeys32 && (heldKeys32[vk >> 3] & (1U << (vk & 7))) != 0;
                if (m_HeldKeys[vk].route != HeldInputRoute::None && !clientHeld)
                {
                    keys[vk] = m_HeldKeys[vk];
                    m_HeldKeys[vk] = {};
                    hasStaleKeys = true;
                }
            }
        }
        if (!hasStaleKeys) return;
        for (int vk = 0; vk < 256; ++vk)
        {
            if (keys[vk].route == HeldInputRoute::None) continue;
            proto::InputKeyPayload up{};
            up.hdr.type = static_cast<uint8_t>(proto::AppPacketType::InputKey);
            up.vkCode = static_cast<uint16_t>(vk);
            up.scanCode = keys[vk].scanCode;
            up.isExtended = keys[vk].isExtended;
            up.isDown = 0;
            RouteKey(up, keys[vk].route);
            OSM_LOG_INFO("HostInputInjector released stale key vk=0x%02X (route=%d)", vk,
                         static_cast<int>(keys[vk].route));
        }
    }

    void HostInputInjector::ReleaseHeldInput()
    {
        ReconcileHeldInput(0, nullptr);
    }

    bool HostInputInjector::HasHeldInput() const
    {
        std::lock_guard<std::mutex> lock(m_HeldMutex);
        for (const auto& held : m_HeldButtons)
        {
            if (held.route != HeldInputRoute::None) return true;
        }
        for (const auto& key : m_HeldKeys)
        {
            if (key.route != HeldInputRoute::None) return true;
        }
        return false;
    }

    void HostInputInjector::ReleaseAllInputs()
    {
        ReleaseHeldInput();
        ReleaseKeyboard();
        m_SecureMouseButtonsLogged = 0;
        m_SecureTouchDown.reset();
        m_LastSecureTouchEdge.reset();
        if (m_VirtualDevices)
        {
            m_VirtualDevices->ResetAllVirtualGamepads();
        }
        {
            std::lock_guard<std::mutex> lock(m_RectMutex);
            if (m_Touch) m_Touch->ReleaseAll();
        }

        if (m_AllowAgentForwarding) TryForwardReleaseAllToAgent();
    }

    bool HostInputInjector::SyncInputDesktop()
    {
        // SendInput requires playback access on the thread's desktop handle.
        if (HostSystemAgent::SyncThreadDesktopToInput(&m_LastInputDesk, DESKTOP_JOURNALPLAYBACK))
        {
            m_LoggedDesktopSyncError = false;
            return true;
        }
        const DWORD error = GetLastError();
        if (!m_LoggedDesktopSyncError)
        {
            m_LoggedDesktopSyncError = true;
            OSM_LOG_WARN("Host input could not attach to the active desktop (err=%lu)", error);
        }
        SetLastError(error);
        return false;
    }

    UINT HostInputInjector::SendInputWithDesktopRetry(INPUT& input)
    {
        SetLastError(ERROR_SUCCESS);
        const UINT sent = SendInput(1, &input, sizeof(INPUT));
        if (sent != 0 || !SyncInputDesktop()) return sent;
        SetLastError(ERROR_SUCCESS);
        return SendInput(1, &input, sizeof(INPUT));
    }

    void HostInputInjector::HandleKey(const proto::InputKeyPayload& pkt)
    {
        if (!SyncInputDesktop()) return;

        INPUT input{};
        input.type = INPUT_KEYBOARD;
        input.ki.wVk = pkt.vkCode;
        input.ki.wScan = pkt.scanCode;
        if (pkt.scanCode == 0 && pkt.vkCode != 0)
        {
            input.ki.wScan = static_cast<WORD>(MapVirtualKeyW(pkt.vkCode, MAPVK_VK_TO_VSC));
        }
        DWORD flags = 0;
        if (!pkt.isDown) flags |= KEYEVENTF_KEYUP;
        if (pkt.isExtended) flags |= KEYEVENTF_EXTENDEDKEY;
        input.ki.dwFlags = flags;
        if (SendInputWithDesktopRetry(input) == 0 && !m_LoggedSendErr)
        {
            m_LoggedSendErr = true;
            OSM_LOG_WARN("Host SendInput(keyboard) failed (err=%lu)", GetLastError());
        }
    }

    bool HostInputInjector::HandleKeyboardKey(const proto::InputKeyboardKeyPayload& pkt)
    {
        if (!SyncInputDesktop()) return false;
        INPUT input{};
        input.type = INPUT_KEYBOARD;
        input.ki.dwFlags = pkt.edge == proto::KeyboardEdge::Up ? KEYEVENTF_KEYUP : 0;

        const auto prefix = pkt.scanCode >> 8;
        const auto code = pkt.scanCode & 0xff;
        if (pkt.virtualKey == VK_NUMLOCK)
        {
            input.ki.wVk = VK_NUMLOCK;
            input.ki.wScan = 0x45;
            input.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
        }
        else if (pkt.mapping == proto::KeyboardMapping::Physical && code && prefix != 0xe1 && pkt.virtualKey != VK_PAUSE)
        {
            input.ki.wScan = static_cast<WORD>(code);
            input.ki.dwFlags |= KEYEVENTF_SCANCODE;
            if (prefix == 0xe0) input.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
        }
        else
        {
            input.ki.wVk = pkt.virtualKey;
            const HWND foreground = GetForegroundWindow();
            const DWORD thread = foreground ? GetWindowThreadProcessId(foreground, nullptr) : 0;
            const auto mapped = MapVirtualKeyExW(pkt.virtualKey, MAPVK_VK_TO_VSC_EX, GetKeyboardLayout(thread));
            input.ki.wScan = static_cast<WORD>(mapped & 0xff);
            if ((mapped >> 8) == 0xe0 || (pkt.virtualKey == VK_RETURN && prefix == 0xe0))
                input.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
        }

        if (SendInputWithDesktopRetry(input) == 1) return true;
        if (!m_LoggedSendErr)
        {
            m_LoggedSendErr = true;
            OSM_LOG_WARN("Host keyboard input failed (err=%lu)", GetLastError());
        }
        return false;
    }

    void HostInputInjector::HandleMouseMove(const proto::InputMouseMovePayload& pkt)
    {
        const auto route = pkt.isAbsolute ? HeldInputRoute::None : VirtualMouseRoute();
        if (route != HeldInputRoute::None)
        {
            const auto dx = static_cast<int16_t>(std::clamp(std::lround(pkt.xOrDeltaX), -32767L, 32767L));
            const auto dy = static_cast<int16_t>(std::clamp(std::lround(pkt.yOrDeltaY), -32767L, 32767L));
            if (!dx && !dy) return;
            if (route == HeldInputRoute::HidMaestro)
            {
                if (HidMaestro(HidMaestroOp::Move, dx, dy) > 0) return;
            }
            else
            {
                m_VirtualDevices->PushMouseDelta(dx, dy);
                return;
            }
        }

        if (!SyncInputDesktop()) return;

        INPUT input{};
        input.type = INPUT_MOUSE;
        POINT target{};

        if (pkt.isAbsolute)
        {
            RECT disp{};
            {
                std::lock_guard<std::mutex> lock(m_RectMutex);
                disp = m_DisplayRect;
            }
            input = MakeAbsoluteMouseInput(disp, pkt.xOrDeltaX, pkt.yOrDeltaY, target);
        }
        else
        {
            input.mi.dx = static_cast<LONG>(std::lround(pkt.xOrDeltaX));
            input.mi.dy = static_cast<LONG>(std::lround(pkt.yOrDeltaY));
            input.mi.dwFlags = MOUSEEVENTF_MOVE;
        }

        UINT sent = SendInputWithDesktopRetry(input);
        if (sent == 0)
        {
            DWORD err = GetLastError();
            if (!m_LoggedSendErr)
            {
                m_LoggedSendErr = true;
                OSM_LOG_WARN("Host SendInput(mouse move) failed (err=%lu, abs=%d)", err, pkt.isAbsolute ? 1 : 0);
            }
            if (pkt.isAbsolute)
            {
                SetCursorPos(target.x, target.y);
            }
        }
        else if (!m_LoggedFirstMove)
        {
            m_LoggedFirstMove = true;
            OSM_LOG_INFO("Host mouse input active (abs=%d)", pkt.isAbsolute ? 1 : 0);
        }
    }

    namespace
    {
        void LogSecureMouseButton(const proto::InputMouseButtonPayload& pkt,
                                  bool attached, UINT sent, DWORD error)
        {
            wchar_t desktop[64] = L"unknown";
            DWORD bytes = 0;
            GetUserObjectInformationW(GetThreadDesktop(GetCurrentThreadId()), UOI_NAME,
                                      desktop, sizeof(desktop), &bytes);
            wchar_t message[240]{};
            _snwprintf_s(message, _countof(message), _TRUNCATE,
                        L"Secure desktop mouse: button=%d down=%d seq=%d desktop=%ls attached=%d sent=%u error=%lu",
                        pkt.button, pkt.isDown != 0, pkt.hdr.reserved, desktop, attached, sent, error);
            if (HANDLE log = RegisterEventSourceW(nullptr, L"Osmium"))
            {
                const wchar_t* entries[] = {message};
                ReportEventW(log, sent ? EVENTLOG_INFORMATION_TYPE : EVENTLOG_WARNING_TYPE,
                             0, 1001, nullptr, 1, 0, entries, nullptr);
                DeregisterEventSource(log);
            }
        }
    }

    void HostInputInjector::HandleMouseButtonLocal(const proto::InputMouseButtonPayload& pkt)
    {
        const bool logSecure = !m_AllowAgentForwarding && m_SecureMouseButtonsLogged < 8 &&
            HostSystemAgent::IsInputDesktopSecure();
        if (!SyncInputDesktop())
        {
            if (logSecure)
            {
                const DWORD error = GetLastError();
                ++m_SecureMouseButtonsLogged;
                LogSecureMouseButton(pkt, false, 0, error);
            }
            return;
        }

        INPUT input = MakeMouseButtonInput(pkt.button, pkt.isDown != 0);
        if (input.mi.dwFlags == 0) return;

        const UINT sent = SendInputWithDesktopRetry(input);
        const DWORD error = sent == 0 ? GetLastError() : ERROR_SUCCESS;
        if (logSecure)
        {
            ++m_SecureMouseButtonsLogged;
            LogSecureMouseButton(pkt, true, sent, error);
        }
        if (sent == 0 && !m_LoggedSendErr)
        {
            m_LoggedSendErr = true;
            OSM_LOG_WARN("Host SendInput(mouse button %u) failed (err=%lu)", pkt.button, error);
        }
    }

    void HostInputInjector::HandleMouseWheel(const proto::InputMouseWheelPayload& pkt)
    {
        const auto route = VirtualMouseRoute();
        if (route != HeldInputRoute::None)
        {
            m_WheelAccumY += static_cast<int32_t>(pkt.deltaY);
            int32_t stepsY = m_WheelAccumY / WHEEL_DELTA;
            m_WheelAccumY -= stepsY * WHEEL_DELTA;

            m_WheelAccumX += static_cast<int32_t>(pkt.deltaX);
            int32_t stepsX = m_WheelAccumX / WHEEL_DELTA;
            m_WheelAccumX -= stepsX * WHEEL_DELTA;

            if (!stepsY && !stepsX) return;
            if (route == HeldInputRoute::HidMaestro)
            {
                if (HidMaestro(HidMaestroOp::Wheel, stepsY, stepsX) > 0) return;
            }
            else
            {
                m_VirtualDevices->PushMouseWheel(
                    static_cast<int8_t>(std::clamp<int32_t>(stepsY, -127, 127)),
                    static_cast<int8_t>(std::clamp<int32_t>(stepsX, -127, 127)));
                return;
            }
        }

        if (!SyncInputDesktop()) return;

        if (pkt.deltaY != 0)
        {
            INPUT input{};
            input.type = INPUT_MOUSE;
            input.mi.dwFlags = MOUSEEVENTF_WHEEL;
            input.mi.mouseData = static_cast<DWORD>(static_cast<int32_t>(pkt.deltaY));
            SendInputWithDesktopRetry(input);
        }
        if (pkt.deltaX != 0)
        {
            INPUT input{};
            input.type = INPUT_MOUSE;
            input.mi.dwFlags = MOUSEEVENTF_HWHEEL;
            input.mi.mouseData = static_cast<DWORD>(static_cast<int32_t>(pkt.deltaX));
            SendInputWithDesktopRetry(input);
        }
    }

    void HostInputInjector::HandleUnicodeText(const uint8_t* data, size_t len)
    {
        if (len <= sizeof(proto::AppPacketHeader) || len - sizeof(proto::AppPacketHeader) > proto::kMaxKeyboardTextBytes) return;
        if (!SyncInputDesktop()) return;

        const char* utf8 = reinterpret_cast<const char*>(data + sizeof(proto::AppPacketHeader));
        int utf8Len = static_cast<int>(len - sizeof(proto::AppPacketHeader));

        int wlen = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, utf8Len, nullptr, 0);
        if (wlen <= 0) return;
        std::wstring wide(static_cast<size_t>(wlen), L'\0');
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, utf8Len, wide.data(), wlen);


        const bool secureDesktop = HostSystemAgent::IsInputDesktopSecure();
        const HWND foreground = secureDesktop ? GetForegroundWindow() : nullptr;
        const DWORD foregroundThread = foreground ? GetWindowThreadProcessId(foreground, nullptr) : 0;
        const HKL layout = GetKeyboardLayout(foregroundThread);
        std::vector<INPUT> inputs;
        inputs.reserve(wide.size() * 4);
        auto pushKey = [&](WORD vk, bool up)
        {
            INPUT in{};
            in.type = INPUT_KEYBOARD;
            in.ki.wVk = vk;
            in.ki.wScan = static_cast<WORD>(MapVirtualKeyExW(vk, MAPVK_VK_TO_VSC, layout));
            in.ki.dwFlags = up ? KEYEVENTF_KEYUP : 0;
            inputs.push_back(in);
        };

        for (wchar_t ch : wide)
        {
            const SHORT mapped = (secureDesktop && ch >= 0x20 && ch < 0x7F) ? VkKeyScanExW(ch, layout) : -1;

            if (mapped != -1 && (HIBYTE(mapped) & ~1) == 0)
            {
                const WORD vk = LOBYTE(mapped);
                const bool shift = (HIBYTE(mapped) & 1) != 0;
                if (shift) pushKey(VK_LSHIFT, false);
                pushKey(vk, false);
                pushKey(vk, true);
                if (shift) pushKey(VK_LSHIFT, true);
                continue;
            }

            INPUT down{};
            down.type = INPUT_KEYBOARD;
            down.ki.wScan = ch;
            down.ki.dwFlags = KEYEVENTF_UNICODE;
            inputs.push_back(down);

            INPUT up = down;
            up.ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
            inputs.push_back(up);
        }

        if (!inputs.empty())
        {
            const UINT count = static_cast<UINT>(inputs.size());
            if (SendInput(count, inputs.data(), sizeof(INPUT)) != count && !m_LoggedSendErr)
            {
                m_LoggedSendErr = true;
                OSM_LOG_WARN("Host SendInput(text) failed (err=%lu)", GetLastError());
            }
        }
    }

    void HostInputInjector::HandleTouch(const uint8_t* data, size_t len)
    {
        if (HostSystemAgent::IsInputDesktopSecure())
        {
            HandleSecureTouch(data, len);
            return;
        }
        m_SecureTouchDown.reset();
        m_LastSecureTouchEdge.reset();
        HostTouchInjector* touch = nullptr;
        {
            std::lock_guard<std::mutex> lock(m_RectMutex);
            if (!m_Touch)
            {
                if (!HostTouchInjector::IsSupported()) return;
                m_Touch = std::make_unique<HostTouchInjector>();
                m_Touch->SetTargetDisplayRect(m_DisplayRect);
                m_Touch->SetSuppressFeedback(m_SuppressTouchFeedback);
            }
            touch = m_Touch.get();
        }
        touch->Submit(data, len);
    }

    void HostInputInjector::HandleSecureTouch(const uint8_t* data, size_t len)
    {
        const auto* pkt = reinterpret_cast<const proto::InputTouchPayload*>(data);
        if (len < proto::kInputTouchHeaderSize + sizeof(proto::InputTouchContact) ||
            pkt->count != 1)
        {
            m_SecureTouchDown.reset();
            return;
        }

        const auto& contact = pkt->contacts[0];
        if (!std::isfinite(contact.x) || !std::isfinite(contact.y))
        {
            m_SecureTouchDown.reset();
            return;
        }

        // A client can send native touch before it learns the desktop changed.
        // Click only for a complete single-finger tap on this desktop.
        const auto phase = static_cast<proto::TouchPhase>(contact.phase);
        if (phase == proto::TouchPhase::Tap) return;
        if (m_LastSecureTouchEdge &&
            static_cast<int16_t>(pkt->seq - *m_LastSecureTouchEdge) <= 0)
        {
            return;
        }
        if (phase != proto::TouchPhase::Move) m_LastSecureTouchEdge = pkt->seq;
        if (phase == proto::TouchPhase::Down)
        {
            m_SecureTouchDown = contact;
            return;
        }
        if (!m_SecureTouchDown || contact.id != m_SecureTouchDown->id)
        {
            return;
        }
        if (phase == proto::TouchPhase::Cancel ||
            std::abs(contact.x - m_SecureTouchDown->x) > 0.02f ||
            std::abs(contact.y - m_SecureTouchDown->y) > 0.02f)
        {
            m_SecureTouchDown.reset();
            return;
        }
        if (phase != proto::TouchPhase::Up) return;

        const auto down = *m_SecureTouchDown;
        m_SecureTouchDown.reset();
        if (!SyncInputDesktop() || !HostSystemAgent::IsInputDesktopSecure()) return;

        RECT display{};
        {
            std::lock_guard<std::mutex> lock(m_RectMutex);
            display = m_DisplayRect;
        }
        POINT target{};
        INPUT click[2]{MakeAbsoluteMouseInput(display, down.x, down.y, target), {}};
        click[0].mi.dwFlags |= MOUSEEVENTF_LEFTDOWN;
        click[1].type = INPUT_MOUSE;
        click[1].mi.dwFlags = MOUSEEVENTF_LEFTUP;
        const UINT sent = SendInput(2, click, sizeof(INPUT));
        if (sent == 1) SendInputWithDesktopRetry(click[1]);
        if (sent != 2 && !m_LoggedSendErr)
        {
            m_LoggedSendErr = true;
            OSM_LOG_WARN("Secure desktop touch-to-click injection sent %u of 2 events", sent);
        }
    }

    void HostInputInjector::HandleGamepad(const proto::InputGamepadPayload& pkt)
    {
        if (!m_VirtualDevices) return;
        VirtualGamepadReport rpt{};
        rpt.buttonsMask = pkt.buttonsMask;
        rpt.leftTrigger = pkt.leftTrigger;
        rpt.rightTrigger = pkt.rightTrigger;
        rpt.leftThumbX = pkt.leftThumbX;
        rpt.leftThumbY = pkt.leftThumbY;
        rpt.rightThumbX = pkt.rightThumbX;
        rpt.rightThumbY = pkt.rightThumbY;
        m_VirtualDevices->SubmitGamepadState(pkt.controllerIndex, pkt.connected != 0, rpt);
    }
}
