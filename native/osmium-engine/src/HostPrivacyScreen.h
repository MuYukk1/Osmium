#pragma once

#include <atomic>
#include <string>
#include <thread>

namespace osmium
{
    class HostInputInjector;

    class HostPrivacyScreen
    {
    public:
        explicit HostPrivacyScreen(HostInputInjector& injector) : m_Injector(injector) {}
        ~HostPrivacyScreen();

        static bool IsSupported();
        bool Show(std::wstring wallpaperPath, const std::atomic<bool>* sessionEnded = nullptr);
        void Hide();
        bool IsActive() const { return m_Active.load(); }
        const std::atomic<bool>& ActiveFlag() const { return m_Active; }

    private:
        HostInputInjector& m_Injector;
        std::thread m_Thread;
        unsigned long m_ThreadId = 0;
        std::atomic<bool> m_Active{false};
    };
}
