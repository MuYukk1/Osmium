#include "HostTouchInjector.h"
#include "HostMouseInput.h"
#include "HostSystemAgent.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <utility>

namespace osmium
{
    namespace
    {
        constexpr uint64_t kRefreshMs = 50;
        constexpr uint64_t kLegacyRetryMs = 1000;
        constexpr uint64_t kMinTapDurationUs = 24000;


        constexpr uint64_t kClientTimeoutMs = 1500;


        constexpr uint64_t kSeqResetMs = 1000;
        constexpr size_t kMaxQueuedFrames = 128;
        constexpr int kPointerFeedbackDefault = 1;
        constexpr int kPointerFeedbackNone = 3;

        constexpr POINTER_FLAGS kFlagsDown = POINTER_FLAG_DOWN | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT;
        constexpr POINTER_FLAGS kFlagsUpdate = POINTER_FLAG_UPDATE | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT;
        constexpr POINTER_FLAGS kFlagsUp = POINTER_FLAG_UP;
        constexpr POINTER_FLAGS kFlagsCancel = POINTER_FLAG_UP | POINTER_FLAG_CANCELED;

        using CreateSyntheticPointerDeviceFn = HANDLE(WINAPI*)(POINTER_INPUT_TYPE, ULONG, int);
        using InjectSyntheticPointerInputFn = BOOL(WINAPI*)(HANDLE, const POINTER_TYPE_INFO*, UINT32);
        using DestroySyntheticPointerDeviceFn = void(WINAPI*)(HANDLE);
        using InitializeTouchInjectionFn = BOOL(WINAPI*)(UINT32, DWORD);
        using InjectTouchInputFn = BOOL(WINAPI*)(UINT32, const POINTER_TOUCH_INFO*);
        using SetThreadDpiAwarenessContextFn = DPI_AWARENESS_CONTEXT(WINAPI*)(DPI_AWARENESS_CONTEXT);


        struct TouchApi
        {
            CreateSyntheticPointerDeviceFn create = nullptr;
            InjectSyntheticPointerInputFn inject = nullptr;
            DestroySyntheticPointerDeviceFn destroy = nullptr;
            InitializeTouchInjectionFn legacyInit = nullptr;
            InjectTouchInputFn legacyInject = nullptr;
            SetThreadDpiAwarenessContextFn setThreadDpi = nullptr;

            bool HasSynthetic() const { return create && inject && destroy; }
            bool HasLegacy() const { return legacyInit && legacyInject; }
        };

        template <typename T>
        T Resolve(HMODULE module, const char* name)
        {
            return reinterpret_cast<T>(reinterpret_cast<void*>(GetProcAddress(module, name)));
        }

        const TouchApi& Api()
        {
            static const TouchApi api = []()
            {
                TouchApi a;
                HMODULE user32 = GetModuleHandleW(L"user32.dll");
                if (!user32) user32 = LoadLibraryW(L"user32.dll");
                if (!user32) return a;
                a.create = Resolve<CreateSyntheticPointerDeviceFn>(user32, "CreateSyntheticPointerDevice");
                a.inject = Resolve<InjectSyntheticPointerInputFn>(user32, "InjectSyntheticPointerInput");
                a.destroy = Resolve<DestroySyntheticPointerDeviceFn>(user32, "DestroySyntheticPointerDevice");
                a.legacyInit = Resolve<InitializeTouchInjectionFn>(user32, "InitializeTouchInjection");
                a.legacyInject = Resolve<InjectTouchInputFn>(user32, "InjectTouchInput");
                a.setThreadDpi = Resolve<SetThreadDpiAwarenessContextFn>(user32, "SetThreadDpiAwarenessContext");
                return a;
            }();
            return api;
        }

        bool SamePoint(POINT a, POINT b)
        {
            return a.x == b.x && a.y == b.y;
        }
    }

    HostTouchInjector::HostTouchInjector() = default;

    HostTouchInjector::~HostTouchInjector()
    {
        {
            std::lock_guard<std::mutex> lock(m_Mutex);
            m_Stop = true;
        }
        m_Cv.notify_one();
        if (m_Thread.joinable())
        {
            m_Thread.join();
        }
    }

    bool HostTouchInjector::IsSupported()
    {
        return Api().HasSynthetic() || Api().HasLegacy();
    }

    void HostTouchInjector::SetTargetDisplayRect(RECT rect)
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        m_DisplayRect = rect;
    }

    void HostTouchInjector::SetSuppressFeedback(bool suppress)
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (m_SuppressFeedback == suppress) return;
        m_SuppressFeedback = suppress;
        if (!m_Thread.joinable()) return;
        m_Queue.clear();
        m_ReleaseRequested = true;
        m_Cv.notify_one();
    }

    void HostTouchInjector::Submit(const uint8_t* data, size_t len)
    {
        if (!data || len < proto::kInputTouchHeaderSize) return;

        Frame frame;
        uint16_t seq = 0;
        frame.count = std::min(data[offsetof(proto::InputTouchPayload, count)], proto::kMaxTouchContacts);
        memcpy(&seq, data + offsetof(proto::InputTouchPayload, seq), sizeof(seq));
        const size_t contactBytes = frame.count * sizeof(proto::InputTouchContact);
        if (len < proto::kInputTouchHeaderSize + contactBytes) return;
        memcpy(frame.contacts, data + proto::kInputTouchHeaderSize, contactBytes);

        std::lock_guard<std::mutex> lock(m_Mutex);
        const uint64_t nowMs = NowMillis();
        const bool fresh = m_LastClientFrameMs == 0 || nowMs - m_LastClientFrameMs > kSeqResetMs;
        if (!fresh && static_cast<int16_t>(seq - m_LastSeq) <= 0) return;
        m_LastSeq = seq;
        m_LastClientFrameMs = nowMs;

        if (m_Queue.size() >= kMaxQueuedFrames) m_Queue.pop_front();
        m_Queue.push_back(frame);
        if (!m_Thread.joinable())
        {
            m_Thread = std::thread(&HostTouchInjector::Run, this);
        }
        m_Cv.notify_one();
    }

    void HostTouchInjector::ReleaseAll()
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (!m_Thread.joinable()) return;
        m_Queue.clear();
        m_ReleaseRequested = true;
        m_LastClientFrameMs = 0;
        m_Cv.notify_one();
    }

    void HostTouchInjector::Run()
    {
        if (Api().setThreadDpi)
        {
            Api().setThreadDpi(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        }

        std::unique_lock<std::mutex> lock(m_Mutex);
        while (!m_Stop)
        {
            auto ready = [&]() { return m_Stop || m_ReleaseRequested || !m_Queue.empty(); };
            if (m_Contacts.empty())
            {
                if (!m_ActiveSuppressFeedback && m_LegacyFeedback == TOUCH_FEEDBACK_NONE)
                    m_Cv.wait_for(lock, std::chrono::milliseconds(kLegacyRetryMs), ready);
                else
                    m_Cv.wait(lock, ready);
            }
            else
            {
                m_Cv.wait_for(lock, std::chrono::milliseconds(kRefreshMs), ready);
            }
            if (m_Stop) break;

            Frame frame;
            const bool hasFrame = !m_Queue.empty();
            if (hasFrame)
            {
                frame = m_Queue.front();
                m_Queue.pop_front();
            }
            const bool release = std::exchange(m_ReleaseRequested, false);
            const bool suppressFeedback = m_SuppressFeedback;
            const uint64_t lastClientMs = m_LastClientFrameMs;
            m_Rect = m_DisplayRect;
            lock.unlock();

            if (release || m_ActiveSuppressFeedback != suppressFeedback)
            {
                CancelAll();
                DestroyDevice();
                m_SyntheticFailed = false;
                m_LegacyRetryAtMs = 0;
                m_ActiveSuppressFeedback = suppressFeedback;
            }
            if (m_Contacts.empty() && !m_ActiveSuppressFeedback && m_LegacyFeedback == TOUCH_FEEDBACK_NONE)
                ConfigureLegacyFeedback(TOUCH_FEEDBACK_DEFAULT);
            if (hasFrame) Apply(frame, true);
            if (!m_Contacts.empty())
            {
                const uint64_t nowMs = NowMillis();
                if (nowMs - lastClientMs > kClientTimeoutMs)
                {
                    OSM_LOG_WARN("Host touch: no frame from client for %llu ms, cancelling %zu contact(s)",
                                 nowMs - lastClientMs, m_Contacts.size());
                    CancelAll();
                }
                else if (nowMs - m_LastInjectUs / 1000 >= kRefreshMs)
                {
                    Refresh();
                }
            }

            lock.lock();
        }
        lock.unlock();

        CancelAll();
        DestroyDevice();
        if (m_LegacyFeedback == TOUCH_FEEDBACK_NONE)
        {
            m_LegacyRetryAtMs = 0;
            ConfigureLegacyFeedback(TOUCH_FEEDBACK_DEFAULT);
        }
        if (m_Desk)
        {
            CloseDesktop(m_Desk);
            m_Desk = nullptr;
        }
    }

    void HostTouchInjector::Apply(const Frame& frame, bool allowRetry)
    {
        if (frame.count == 1 && frame.contacts[0].phase == static_cast<uint8_t>(proto::TouchPhase::Tap))
        {
            InjectTap(frame.contacts[0]);
            return;
        }
        if (!EnsureDevice()) return;

        auto find = [&](uint8_t id) -> const proto::InputTouchContact*
        {
            for (uint8_t i = 0; i < frame.count; ++i)
            {
                if (frame.contacts[i].id == id) return &frame.contacts[i];
            }
            return nullptr;
        };
        auto phaseOf = [](const proto::InputTouchContact& e)
        {
            return static_cast<proto::TouchPhase>(e.phase);
        };


        bool needsPreparation = false;
        uint64_t earliestReleaseUs = 0;
        for (const auto& c : m_Contacts)
        {
            const auto* e = find(c.clientId);
            if (!e) continue;
            const auto phase = phaseOf(*e);
            if (phase == proto::TouchPhase::Down)
            {
                needsPreparation = true;
            }
            else if (phase == proto::TouchPhase::Up)
            {
                const bool samePoint = SamePoint(c.pt, MapToScreen(e->x, e->y));
                needsPreparation |= !c.hasUpdate || !samePoint;
                if (!c.hasUpdate && samePoint)
                {
                    earliestReleaseUs = std::max(earliestReleaseUs, c.downAtUs + kMinTapDurationUs);
                }
            }
        }
        if (needsPreparation)
        {
            std::vector<POINTER_TOUCH_INFO> preparation;
            std::vector<Contact> preparedContacts;
            preparation.reserve(m_Contacts.size());
            preparedContacts.reserve(m_Contacts.size());
            for (auto c : m_Contacts)
            {
                const auto* e = find(c.clientId);
                if (e && phaseOf(*e) == proto::TouchPhase::Down)
                {
                    preparation.push_back(MakeInfo(c, kFlagsCancel));
                    continue;
                }
                if (e && phaseOf(*e) == proto::TouchPhase::Up)
                {
                    c.pt = MapToScreen(e->x, e->y);
                }
                c.hasUpdate = true;
                preparation.push_back(MakeInfo(c, kFlagsUpdate));
                preparedContacts.push_back(c);
            }
            if (Inject(preparation)) m_Contacts = std::move(preparedContacts);
        }
        const uint64_t nowUs = NowMicros();
        if (nowUs < earliestReleaseUs)
        {
            std::this_thread::sleep_for(std::chrono::microseconds(earliestReleaseUs - nowUs));
        }

        std::vector<POINTER_TOUCH_INFO> infos;
        std::vector<Contact> next;
        uint32_t usedIds = 0;
        for (const auto& c : m_Contacts)
        {
            usedIds |= 1u << c.pointerId;
            const auto* e = find(c.clientId);
            const auto phase = e ? phaseOf(*e) : proto::TouchPhase::Up;
            if (phase == proto::TouchPhase::Up)
            {
                infos.push_back(MakeInfo(c, kFlagsUp));
            }
            else if (phase == proto::TouchPhase::Cancel)
            {
                infos.push_back(MakeInfo(c, kFlagsCancel));
            }
            else
            {
                Contact moved = c;
                moved.pt = MapToScreen(e->x, e->y);
                moved.hasUpdate = true;
                infos.push_back(MakeInfo(moved, kFlagsUpdate));
                next.push_back(moved);
            }
        }

        for (uint8_t i = 0; i < frame.count; ++i)
        {
            const auto& e = frame.contacts[i];
            const auto phase = phaseOf(e);
            if (phase != proto::TouchPhase::Down && phase != proto::TouchPhase::Move) continue;
            auto sameId = [&](const Contact& c) { return c.clientId == e.id; };
            if (std::any_of(m_Contacts.begin(), m_Contacts.end(), sameId) ||
                std::any_of(next.begin(), next.end(), sameId))
            {
                continue;
            }


            uint32_t pointerId = 0;
            while (pointerId < proto::kMaxTouchContacts && (usedIds & (1u << pointerId))) ++pointerId;
            if (pointerId >= proto::kMaxTouchContacts) continue;
            usedIds |= 1u << pointerId;

            Contact c{e.id, pointerId, MapToScreen(e.x, e.y)};
            infos.push_back(MakeInfo(c, kFlagsDown));
            next.push_back(c);
        }

        if (!infos.empty() && !Inject(infos))
        {
            const bool hadContacts = !m_Contacts.empty();
            CancelAll();
            DestroyDevice();
            if (allowRetry && hadContacts)
            {
                Apply(frame, false);
            }
            return;
        }
        for (auto& c : next)
        {
            if (c.downAtUs == 0) c.downAtUs = m_LastInjectUs;
        }
        m_Contacts = std::move(next);
    }

    void HostTouchInjector::InjectTap(const proto::InputTouchContact& contact)
    {
        if (!std::isfinite(contact.x) || !std::isfinite(contact.y)) return;
        CancelAll();
        if (!HostSystemAgent::SyncThreadDesktopToInput(&m_Desk, DESKTOP_JOURNALPLAYBACK) ||
            HostSystemAgent::IsInputDesktopSecure()) return;

        POINT target{};
        const INPUT position = MakeAbsoluteMouseInput(m_Rect, contact.x, contact.y, target);
        if (SendMouseClickInput(1, &position))
        {
            m_LoggedFail = false;
        }
        else if (!m_LoggedFail)
        {
            m_LoggedFail = true;
            OSM_LOG_WARN("Host touch click injection failed (err=%lu)", GetLastError());
        }
    }

    void HostTouchInjector::Refresh()
    {
        std::vector<POINTER_TOUCH_INFO> infos;
        infos.reserve(m_Contacts.size());
        for (const auto& c : m_Contacts)
        {
            infos.push_back(MakeInfo(c, kFlagsUpdate));
        }
        if (Inject(infos))
        {
            for (auto& c : m_Contacts) c.hasUpdate = true;
        }
        else
        {
            m_Contacts.clear();
        }
    }

    void HostTouchInjector::CancelAll()
    {
        if (m_Contacts.empty()) return;
        std::vector<POINTER_TOUCH_INFO> infos;
        infos.reserve(m_Contacts.size());
        for (const auto& c : m_Contacts)
        {
            infos.push_back(MakeInfo(c, kFlagsCancel));
        }
        Inject(infos);
        m_Contacts.clear();
    }

    bool HostTouchInjector::EnsureDevice()
    {
        const auto& api = Api();
        if (m_Device) return true;
        if (api.HasSynthetic() && !m_SyntheticFailed)
        {
            const int feedbackMode = m_ActiveSuppressFeedback ? kPointerFeedbackNone : kPointerFeedbackDefault;
            m_Device = api.create(PT_TOUCH, proto::kMaxTouchContacts, feedbackMode);
            if (m_Device)
            {
                OSM_LOG_INFO("Host touch input active (synthetic pointer device, feedback=%s)",
                             m_ActiveSuppressFeedback ? "none" : "default");
                return true;
            }
            m_SyntheticFailed = true;
            OSM_LOG_WARN("CreateSyntheticPointerDevice failed (err=%lu), using InjectTouchInput", GetLastError());
        }
        if (!api.HasLegacy()) return false;
        const DWORD mode = m_ActiveSuppressFeedback ? TOUCH_FEEDBACK_NONE : TOUCH_FEEDBACK_DEFAULT;
        if (m_LegacyFeedback == mode) return true;
        if (m_Contacts.empty() && ConfigureLegacyFeedback(mode)) return true;
        return !m_ActiveSuppressFeedback && m_LegacyFeedback == TOUCH_FEEDBACK_NONE;
    }

    bool HostTouchInjector::ConfigureLegacyFeedback(DWORD mode)
    {
        const auto now = NowMillis();
        if (now < m_LegacyRetryAtMs) return false;
        if (!Api().legacyInit(proto::kMaxTouchContacts, mode))
        {
            if (m_LegacyRetryAtMs == 0)
                OSM_LOG_WARN("InitializeTouchInjection failed (mode=%lu, previous=%lu, err=%lu)",
                             mode, m_LegacyFeedback, GetLastError());
            m_LegacyRetryAtMs = now + kLegacyRetryMs;
            return false;
        }
        m_LegacyFeedback = mode;
        m_LegacyRetryAtMs = 0;
        OSM_LOG_INFO("Host touch input active (InjectTouchInput, feedback=%s)",
                     mode == TOUCH_FEEDBACK_NONE ? "none" : "default");
        return true;
    }

    void HostTouchInjector::DestroyDevice()
    {
        if (m_Device)
        {
            Api().destroy(m_Device);
            m_Device = nullptr;
        }
    }

    bool HostTouchInjector::Inject(const std::vector<POINTER_TOUCH_INFO>& infos)
    {
        if (infos.empty()) return true;
        const auto& api = Api();

        auto attempt = [&]() -> bool
        {
            if (m_Device)
            {
                const LONG vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
                const LONG vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
                std::vector<POINTER_TYPE_INFO> typed(infos.size());
                for (size_t i = 0; i < infos.size(); ++i)
                {
                    typed[i].type = PT_TOUCH;
                    typed[i].touchInfo = infos[i];
                    auto& t = typed[i].touchInfo;
                    t.pointerInfo.ptPixelLocation.x -= vx;
                    t.pointerInfo.ptPixelLocation.y -= vy;
                    if (t.touchMask & TOUCH_MASK_CONTACTAREA)
                    {
                        OffsetRect(&t.rcContact, -vx, -vy);
                    }
                }
                return api.inject(m_Device, typed.data(), static_cast<UINT32>(typed.size())) != FALSE;
            }
            return api.legacyInject(static_cast<UINT32>(infos.size()), infos.data()) != FALSE;
        };

        HostSystemAgent::SyncThreadDesktopToInput(&m_Desk);
        bool resynced = false;
        DWORD error = ERROR_SUCCESS;
        for (int i = 0; i < 4; ++i)
        {
            if (attempt())
            {
                m_LastInjectUs = NowMicros();
                m_LoggedFail = false;
                return true;
            }
            error = GetLastError();
            if (error == ERROR_NOT_READY)
            {
                Sleep(1);
                continue;
            }
            if (!resynced)
            {
                resynced = true;
                if (m_Desk)
                {
                    CloseDesktop(m_Desk);
                    m_Desk = nullptr;
                }
                HostSystemAgent::SyncThreadDesktopToInput(&m_Desk);
                continue;
            }
            break;
        }
        if (!m_LoggedFail)
        {
            m_LoggedFail = true;
            OSM_LOG_WARN("Host touch injection failed (err=%lu, contacts=%zu)", error, infos.size());
        }
        return false;
    }

    POINT HostTouchInjector::MapToScreen(float nx, float ny) const
    {
        const LONG w = std::max(1L, m_Rect.right - m_Rect.left);
        const LONG h = std::max(1L, m_Rect.bottom - m_Rect.top);
        const double x = std::clamp(static_cast<double>(nx), 0.0, 1.0);
        const double y = std::clamp(static_cast<double>(ny), 0.0, 1.0);
        POINT pt;
        pt.x = m_Rect.left + static_cast<LONG>(std::lround(x * static_cast<double>(w - 1)));
        pt.y = m_Rect.top + static_cast<LONG>(std::lround(y * static_cast<double>(h - 1)));
        return pt;
    }

    POINTER_TOUCH_INFO HostTouchInjector::MakeInfo(const Contact& c, POINTER_FLAGS flags) const
    {
        POINTER_TOUCH_INFO info{};
        info.pointerInfo.pointerType = PT_TOUCH;
        info.pointerInfo.pointerId = c.pointerId;
        info.pointerInfo.pointerFlags = flags;
        info.pointerInfo.ptPixelLocation = c.pt;
        info.touchFlags = TOUCH_FLAG_NONE;
        if (flags & POINTER_FLAG_INCONTACT)
        {
            info.touchMask = TOUCH_MASK_CONTACTAREA | TOUCH_MASK_PRESSURE;
            info.rcContact.left = std::max(c.pt.x - 2, m_Rect.left);
            info.rcContact.top = std::max(c.pt.y - 2, m_Rect.top);
            info.rcContact.right = std::min(c.pt.x + 2, m_Rect.right - 1);
            info.rcContact.bottom = std::min(c.pt.y + 2, m_Rect.bottom - 1);
            info.pressure = 512;
        }
        return info;
    }
}
