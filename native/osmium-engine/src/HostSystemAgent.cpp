#include "HostSystemAgent.h"
#include "HostInputInjector.h"
#include "DriverSetupHelper.h"
#include "OsmiumProtocol.h"

#include <ole2.h>
#include <UIAutomation.h>
#include <wrl/client.h>
#include <wtsapi32.h>
#include <userenv.h>
#include <shellapi.h>
#include <sddl.h>
#include <shlwapi.h>
#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <vector>

#pragma comment(lib, "wtsapi32.lib")
#pragma comment(lib, "userenv.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "shlwapi.lib")

namespace osmium
{
    namespace
    {
        constexpr wchar_t kSasPolicySubkey[] = L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\System";
        constexpr wchar_t kSasPolicyValue[] = L"SoftwareSASGeneration";
        constexpr wchar_t kServiceName[] = L"OsmiumSvc";
        constexpr wchar_t kServiceDisplayName[] = L"Osmium System Agent";
        constexpr wchar_t kServiceDescription[] =
            L"Provides elevated input injection and secure-desktop support for Osmium Remote Desktop.";
        constexpr wchar_t kOneShotSvcName[] = L"OsmiumSasOnceSvc";
        constexpr wchar_t kSysPipeName[] = L"\\\\.\\pipe\\OsmiumSystemAgentPipe";

        constexpr DWORD kInputAgentIoTimeoutMs = 250;
        constexpr uint8_t kInputAgentClickProbe = 1;
        constexpr uint8_t kInputAgentTouchFeedbackProbe = 1;
        constexpr char kInputAgentLegacyReply[] = "OK";
        constexpr char kInputAgentClickReply[] = "OK:clicks";
        constexpr char kInputAgentTouchFeedbackReply[] = "OK:clicks:touch-feedback";

        using PfnSendSAS = VOID(WINAPI*)(BOOL AsUser);

        PfnSendSAS ResolveSendSas()
        {
            static HMODULE s_SasMod = LoadLibraryW(L"sas.dll");
            if (!s_SasMod) return nullptr;
            return reinterpret_cast<PfnSendSAS>(GetProcAddress(s_SasMod, "SendSAS"));
        }

        std::wstring NormalizeWin32Path(std::wstring path)
        {
            if (path.rfind(L"\\\\?\\", 0) == 0)
            {
                path.erase(0, 4);
            }
            return path;
        }

        std::wstring GetCurrentExePath()
        {
            std::vector<wchar_t> buf(MAX_PATH, L'\0');
            for (;;)
            {
                DWORD len = GetModuleFileNameW(nullptr, buf.data(), static_cast<DWORD>(buf.size()));
                if (len == 0) return {};
                if (len < buf.size() - 1)
                {
                    return NormalizeWin32Path(std::wstring(buf.data(), len));
                }
                if (buf.size() >= 32768) return {};
                buf.resize(buf.size() * 2, L'\0');
            }
        }

        std::wstring GetParentDir(const std::wstring& path)
        {
            size_t pos = path.find_last_of(L"\\/");
            return (pos == std::wstring::npos) ? std::wstring() : path.substr(0, pos);
        }

        bool AreSameFile(const std::wstring& pathA, const std::wstring& pathB)
        {
            if (pathA.empty() || pathB.empty()) return false;
            if (_wcsicmp(pathA.c_str(), pathB.c_str()) == 0) return true;

            auto getFileId = [](const std::wstring& p, BY_HANDLE_FILE_INFORMATION& outInfo) -> bool
            {
                HANDLE h = CreateFileW(
                    p.c_str(),
                    0,
                    FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                    nullptr,
                    OPEN_EXISTING,
                    FILE_ATTRIBUTE_NORMAL,
                    nullptr);
                if (h == INVALID_HANDLE_VALUE) return false;
                BOOL ok = GetFileInformationByHandle(h, &outInfo);
                CloseHandle(h);
                return ok != FALSE;
            };

            BY_HANDLE_FILE_INFORMATION infoA{}, infoB{};
            if (!getFileId(pathA, infoA) || !getFileId(pathB, infoB)) return false;
            return infoA.dwVolumeSerialNumber == infoB.dwVolumeSerialNumber &&
                infoA.nFileIndexHigh == infoB.nFileIndexHigh &&
                infoA.nFileIndexLow == infoB.nFileIndexLow;
        }

        std::wstring ExtractExePathFromServiceBinPath(const wchar_t* binPath)
        {
            if (!binPath || !*binPath) return {};
            const wchar_t* p = binPath;
            while (*p == L' ' || *p == L'\t') ++p;
            if (*p == L'"')
            {
                ++p;
                const wchar_t* end = wcschr(p, L'"');
                if (end && end > p)
                {
                    return NormalizeWin32Path(std::wstring(p, end));
                }
                return NormalizeWin32Path(std::wstring(p));
            }
            const wchar_t* end = p;
            while (*end && *end != L' ' && *end != L'\t') ++end;
            return NormalizeWin32Path(std::wstring(p, end));
        }

        bool IsOsmiumPipePeer(HANDLE pipe, bool server, DWORD* outClientSessionId, DWORD* outClientPid)
        {
            ULONG clientPid = 0;
            const BOOL found = server ? GetNamedPipeServerProcessId(pipe, &clientPid)
                                      : GetNamedPipeClientProcessId(pipe, &clientPid);
            if (!found || clientPid == 0)
            {
                return false;
            }

            DWORD clientSid = 0;
            if (!ProcessIdToSessionId(clientPid, &clientSid))
            {
                return false;
            }
            if (outClientSessionId) *outClientSessionId = clientSid;
            if (outClientPid) *outClientPid = clientPid;

            HANDLE hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, clientPid);
            if (!hProc)
            {
                return false;
            }

            std::vector<wchar_t> clientPath(1024, L'\0');
            DWORD len = static_cast<DWORD>(clientPath.size());
            BOOL ok = QueryFullProcessImageNameW(hProc, 0, clientPath.data(), &len);
            if (!ok && GetLastError() == ERROR_INSUFFICIENT_BUFFER)
            {
                clientPath.resize(32768, L'\0');
                len = static_cast<DWORD>(clientPath.size());
                ok = QueryFullProcessImageNameW(hProc, 0, clientPath.data(), &len);
            }
            CloseHandle(hProc);
            if (!ok || len == 0)
            {
                return false;
            }

            std::wstring normalizedClient = NormalizeWin32Path(std::wstring(clientPath.data(), len));
            std::wstring selfPath = GetCurrentExePath();
            return AreSameFile(normalizedClient, selfPath);
        }

        bool IsAuthorizedPipeClient(HANDLE pipe, DWORD* session, DWORD* pid)
        {
            return IsOsmiumPipePeer(pipe, false, session, pid);
        }

        std::wstring GetInputAgentStopEventName(DWORD sessionId)
        {
            return L"Global\\OsmiumInputAgentStop_" + std::to_wstring(sessionId);
        }

        PSECURITY_DESCRIPTOR CreatePipeSecurityDescriptor()
        {
            PSECURITY_DESCRIPTOR pSd = nullptr;
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                L"D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGW;;;AU)",
                SDDL_REVISION_1,
                &pSd,
                nullptr);
            return pSd;
        }

        PSECURITY_DESCRIPTOR CreateSystemOnlySecurityDescriptor()
        {
            PSECURITY_DESCRIPTOR pSd = nullptr;
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                L"D:(A;;GA;;;SY)(A;;GA;;;BA)",
                SDDL_REVISION_1,
                &pSd,
                nullptr);
            return pSd;
        }

        void EnableProcessPrivilege(const wchar_t* privName)
        {
            HANDLE token = nullptr;
            if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token))
            {
                return;
            }
            LUID luid{};
            if (LookupPrivilegeValueW(nullptr, privName, &luid))
            {
                TOKEN_PRIVILEGES tp{};
                tp.PrivilegeCount = 1;
                tp.Privileges[0].Luid = luid;
                tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
                AdjustTokenPrivileges(token, FALSE, &tp, sizeof(tp), nullptr, nullptr);
            }
            CloseHandle(token);
        }

        void EnsureSoftwareSasPolicyForService()
        {
            HKEY hKey = nullptr;
            if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, kSasPolicySubkey, 0, nullptr, 0, KEY_READ | KEY_WRITE, nullptr,
                                &hKey, nullptr) != ERROR_SUCCESS)
            {
                return;
            }
            DWORD val = 0;
            DWORD sz = sizeof(val);
            DWORD type = 0;
            if (RegQueryValueExW(hKey, kSasPolicyValue, nullptr, &type, reinterpret_cast<LPBYTE>(&val), &sz) !=
                ERROR_SUCCESS || type != REG_DWORD)
            {
                val = 0;
            }
            DWORD desired = val | 3;
            RegSetValueExW(hKey, kSasPolicyValue, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&desired),
                           sizeof(desired));
            RegCloseKey(hKey);
        }

        bool WaitConnectNamedPipe(HANDLE pipe, HANDLE stopEvent)
        {
            HANDLE ev = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            if (!ev) return false;

            OVERLAPPED ov{};
            ov.hEvent = ev;
            BOOL ok = ConnectNamedPipe(pipe, &ov);
            if (ok)
            {
                CloseHandle(ev);
                return true;
            }

            DWORD err = GetLastError();
            if (err == ERROR_PIPE_CONNECTED)
            {
                CloseHandle(ev);
                return true;
            }

            if (err != ERROR_IO_PENDING)
            {
                CloseHandle(ev);
                return false;
            }

            HANDLE handles[2] = {stopEvent, ev};
            DWORD waitRes = WaitForMultipleObjects(stopEvent ? 2 : 1, stopEvent ? handles : &ev, FALSE, INFINITE);
            bool connected = false;
            if ((stopEvent && waitRes == WAIT_OBJECT_0 + 1) || (!stopEvent && waitRes == WAIT_OBJECT_0))
            {
                DWORD dummy = 0;
                connected = GetOverlappedResult(pipe, &ov, &dummy, FALSE) != FALSE;
            }
            else
            {
                CancelIo(pipe);
                WaitForSingleObject(ev, 500);
            }

            CloseHandle(ev);
            return connected;
        }

        bool ReadPipeWithStop(HANDLE pipe, void* buf, DWORD bufSize, DWORD* outRead, HANDLE stopEvent,
                              DWORD timeoutMs = INFINITE)
        {
            if (outRead) *outRead = 0;
            HANDLE ev = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            if (!ev) return false;

            OVERLAPPED ov{};
            ov.hEvent = ev;
            DWORD bytesRead = 0;
            BOOL ok = ReadFile(pipe, buf, bufSize, &bytesRead, &ov);
            if (ok)
            {
                if (outRead) *outRead = bytesRead;
                CloseHandle(ev);
                return true;
            }

            DWORD err = GetLastError();
            if (err != ERROR_IO_PENDING)
            {
                CloseHandle(ev);
                return false;
            }

            HANDLE handles[2] = {stopEvent, ev};
            DWORD waitRes = WaitForMultipleObjects(stopEvent ? 2 : 1, stopEvent ? handles : &ev, FALSE, timeoutMs);
            bool success = false;
            if ((stopEvent && waitRes == WAIT_OBJECT_0 + 1) || (!stopEvent && waitRes == WAIT_OBJECT_0))
            {
                if (GetOverlappedResult(pipe, &ov, &bytesRead, FALSE))
                {
                    if (outRead) *outRead = bytesRead;
                    success = true;
                }
            }
            else
            {
                CancelIo(pipe);
                WaitForSingleObject(ev, 500);
            }

            CloseHandle(ev);
            return success;
        }

        bool CompletePipeIo(HANDLE pipe, OVERLAPPED& operation, DWORD& transferred, DWORD timeoutMs)
        {
            if (GetOverlappedResultEx(pipe, &operation, &transferred, timeoutMs, FALSE)) return true;
            if (GetLastError() != WAIT_TIMEOUT) return false;

            CancelIoEx(pipe, &operation);
            if (GetOverlappedResult(pipe, &operation, &transferred, TRUE)) return true;
            SetLastError(ERROR_SEM_TIMEOUT);
            return false;
        }

        bool WritePipeWithTimeout(HANDLE pipe, const void* buf, DWORD len, DWORD timeoutMs = 2000)
        {
            HANDLE ev = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            if (!ev) return false;

            OVERLAPPED ov{};
            ov.hEvent = ev;
            DWORD written = 0;
            bool ok = WriteFile(pipe, buf, len, &written, &ov) != FALSE;
            if (!ok && GetLastError() == ERROR_IO_PENDING)
            {
                ok = CompletePipeIo(pipe, ov, written, timeoutMs);
            }

            const DWORD error = ok ? (written == len ? ERROR_SUCCESS : ERROR_WRITE_FAULT) : GetLastError();
            CloseHandle(ev);
            SetLastError(error);
            return error == ERROR_SUCCESS;
        }

        bool ReadPipeWithTimeout(HANDLE pipe, void* buf, DWORD maxLen, DWORD* outRead, DWORD timeoutMs = 1000)
        {
            if (outRead) *outRead = 0;
            HANDLE ev = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            if (!ev) return false;

            OVERLAPPED ov{};
            ov.hEvent = ev;
            DWORD rd = 0;
            BOOL ok = ReadFile(pipe, buf, maxLen, &rd, &ov);
            if (ok)
            {
                if (outRead) *outRead = rd;
                CloseHandle(ev);
                return true;
            }

            const DWORD err = GetLastError();
            if (err == ERROR_MORE_DATA)
            {
                GetOverlappedResult(pipe, &ov, &rd, FALSE);
                if (outRead) *outRead = rd;
                CloseHandle(ev);
                return true;
            }
            if (err != ERROR_IO_PENDING)
            {
                CloseHandle(ev);
                return false;
            }

            bool success = false;
            if (WaitForSingleObject(ev, timeoutMs) == WAIT_OBJECT_0)
            {
                const BOOL ovOk = GetOverlappedResult(pipe, &ov, &rd, FALSE);
                if (ovOk || GetLastError() == ERROR_MORE_DATA)
                {
                    if (outRead) *outRead = rd;
                    success = true;
                }
            }
            else
            {
                CancelIo(pipe);
                WaitForSingleObject(ev, 500);
            }

            CloseHandle(ev);
            return success;
        }

        bool SendOneShotInputAgentCommand(AgentInputOp op, bool ensureIfUnavailable, DWORD timeoutMs = 1000,
                                          const void* payload = nullptr, size_t payloadLen = 0)
        {
            if (payloadLen > 65536 || (payloadLen > 0 && !payload)) return false;

            DWORD sid = 0;
            if (!ProcessIdToSessionId(GetCurrentProcessId(), &sid)) return false;

            const std::wstring name = HostSystemAgent::GetInputAgentPipeName(sid);
            auto open = [&]
            {
                return CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
                                   FILE_FLAG_OVERLAPPED, nullptr);
            };
            HANDLE hPipe = open();
            if (hPipe == INVALID_HANDLE_VALUE && GetLastError() == ERROR_PIPE_BUSY &&
                WaitNamedPipeW(name.c_str(), 150))
            {
                hPipe = open();
            }
            if (hPipe == INVALID_HANDLE_VALUE && ensureIfUnavailable &&
                HostSystemAgent::RequestServiceEnsureInputAgent(1500))
            {
                hPipe = open();
            }
            if (hPipe == INVALID_HANDLE_VALUE) return false;

            if (op == AgentInputOp::PrepareLockPin || op == AgentInputOp::FillLockPin)
            {
                DWORD agentSession = 0;
                if (!IsOsmiumPipePeer(hPipe, true, &agentSession, nullptr) || agentSession != sid)
                {
                    CloseHandle(hPipe);
                    return false;
                }
            }

            bool ok = false;
            DWORD mode = PIPE_READMODE_MESSAGE;
            if (SetNamedPipeHandleState(hPipe, &mode, nullptr, nullptr))
            {
                std::vector<uint8_t> packet(sizeof(AgentInputMsgHeader) + payloadLen);
                auto* msg = reinterpret_cast<AgentInputMsgHeader*>(packet.data());
                msg->magic = kAgentInputMagic;
                msg->op = static_cast<uint8_t>(op);
                msg->payloadLen = static_cast<uint32_t>(payloadLen);
                if (payloadLen > 0)
                {
                    memcpy(packet.data() + sizeof(AgentInputMsgHeader), payload, payloadLen);
                }
                char reply[8]{};
                DWORD rd = 0;
                if (WritePipeWithTimeout(hPipe, packet.data(), static_cast<DWORD>(packet.size()), timeoutMs) &&
                    ReadPipeWithTimeout(hPipe, reply, sizeof(reply) - 1, &rd, timeoutMs) &&
                    rd >= 2 && strncmp(reply, "OK", 2) == 0)
                {
                    ok = true;
                }
                if (op == AgentInputOp::FillLockPin) SecureZeroMemory(packet.data(), packet.size());
            }
            CloseHandle(hPipe);
            return ok;
        }

        bool IsWindowCloaked(HWND hwnd)
        {
            using PfnDwmGetWindowAttribute = HRESULT(WINAPI*)(HWND, DWORD, PVOID, DWORD);
            static PfnDwmGetWindowAttribute s_DwmGetAttr = []() -> PfnDwmGetWindowAttribute
            {
                HMODULE mod = LoadLibraryW(L"dwmapi.dll");
                return mod ? reinterpret_cast<PfnDwmGetWindowAttribute>(
                                 GetProcAddress(mod, "DwmGetWindowAttribute"))
                           : nullptr;
            }();
            if (!s_DwmGetAttr) return false;
            constexpr DWORD kDwmwaCloaked = 14;
            DWORD cloaked = 0;
            return SUCCEEDED(s_DwmGetAttr(hwnd, kDwmwaCloaked, &cloaked, sizeof(cloaked))) && cloaked != 0;
        }

        bool IsTrackableTopLevelWindow(HWND hwnd)
        {
            if (!hwnd || !IsWindow(hwnd)) return false;
            if (hwnd == GetShellWindow() || hwnd == GetDesktopWindow()) return false;
            if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return false;
            if (GetAncestor(hwnd, GA_ROOT) != hwnd) return false;
            const LONG_PTR exStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
            if ((exStyle & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) != 0) return false;

            wchar_t cls[64]{};
            if (GetClassNameW(hwnd, cls, ARRAYSIZE(cls)) > 0)
            {
                if (_wcsicmp(cls, L"Shell_TrayWnd") == 0 ||
                    _wcsicmp(cls, L"Shell_SecondaryTrayWnd") == 0 ||
                    _wcsicmp(cls, L"Progman") == 0 ||
                    _wcsicmp(cls, L"WorkerW") == 0 ||
                    _wcsicmp(cls, L"NotifyIconOverflowWindow") == 0)
                {
                    return false;
                }
            }
            if (IsWindowCloaked(hwnd)) return false;
            return true;
        }

        std::vector<HWND> CollectBackgroundTopLevelWindows(HWND foreground)
        {
            std::vector<HWND> result;
            if (!foreground) return result;
            result.reserve(16);
            for (HWND cur = GetWindow(foreground, GW_HWNDNEXT); cur && result.size() < 16;
                 cur = GetWindow(cur, GW_HWNDNEXT))
            {
                if (IsTrackableTopLevelWindow(cur))
                {
                    result.push_back(cur);
                }
            }
            return result;
        }

        bool ForceForegroundWindowLocal(HWND target, HWND expectedForeground)
        {
            if (!IsTrackableTopLevelWindow(target) || !IsWindowEnabled(target)) return false;

            HWND curFg = GetForegroundWindow();
            if (curFg == target) return true;
            if (expectedForeground && curFg != expectedForeground) return false;

            SetForegroundWindow(target);
            if (GetForegroundWindow() == target) return true;

            const DWORD curTid = GetCurrentThreadId();
            const DWORD fgTid = curFg ? GetWindowThreadProcessId(curFg, nullptr) : 0;
            const DWORD targetTid = GetWindowThreadProcessId(target, nullptr);

            const bool attachedFg = (fgTid != 0 && fgTid != curTid) &&
                AttachThreadInput(curTid, fgTid, TRUE) != FALSE;
            const bool attachedTarget = (targetTid != 0 && targetTid != curTid && targetTid != fgTid) &&
                AttachThreadInput(curTid, targetTid, TRUE) != FALSE;

            BringWindowToTop(target);
            SetWindowPos(target, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
            SetForegroundWindow(target);

            if (attachedTarget) AttachThreadInput(curTid, targetTid, FALSE);
            if (attachedFg) AttachThreadInput(curTid, fgTid, FALSE);

            if (GetForegroundWindow() == target) return true;

            SwitchToThisWindow(target, TRUE);
            return GetForegroundWindow() == target;
        }

        void SetPerMonitorV2DpiAwareness()
        {
            using PfnSetDpiCtx = BOOL(WINAPI*)(DPI_AWARENESS_CONTEXT);
            HMODULE hUser32 = GetModuleHandleW(L"user32.dll");
            if (!hUser32) return;
            auto fn = reinterpret_cast<PfnSetDpiCtx>(GetProcAddress(hUser32, "SetProcessDpiAwarenessContext"));
            if (fn)
            {
                fn(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
            }
        }

        bool RunElevatedSelfArg(const wchar_t* arg, DWORD waitMs = 30000)
        {
            std::wstring exePath = GetCurrentExePath();
            if (exePath.empty()) return false;

            SHELLEXECUTEINFOW sei{};
            sei.cbSize = sizeof(sei);
            sei.fMask = SEE_MASK_NOCLOSEPROCESS;
            sei.lpVerb = L"runas";
            sei.lpFile = exePath.c_str();
            sei.lpParameters = arg;
            sei.nShow = SW_HIDE;

            if (!ShellExecuteExW(&sei) || !sei.hProcess)
            {
                return false;
            }

            DWORD waitRes = WaitForSingleObject(sei.hProcess, waitMs);
            DWORD exitCode = 1;
            if (waitRes == WAIT_OBJECT_0)
            {
                GetExitCodeProcess(sei.hProcess, &exitCode);
            }
            CloseHandle(sei.hProcess);
            return waitRes == WAIT_OBJECT_0 && exitCode == 0;
        }

        void SendKeyVk(WORD vk, bool down, bool extended = false)
        {
            INPUT in{};
            in.type = INPUT_KEYBOARD;
            in.ki.wVk = vk;
            in.ki.wScan = static_cast<WORD>(MapVirtualKeyW(vk, MAPVK_VK_TO_VSC));
            in.ki.dwFlags = (down ? 0 : KEYEVENTF_KEYUP) | (extended ? KEYEVENTF_EXTENDEDKEY : 0);
            SendInput(1, &in, sizeof(INPUT));
        }

        bool PulseDisplayWakeLocal()
        {
            SetThreadExecutionState(ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED);
            INPUT inputs[2]{};
            inputs[0].type = INPUT_MOUSE;
            inputs[0].mi.dx = 1;
            inputs[0].mi.dy = 0;
            inputs[0].mi.dwFlags = MOUSEEVENTF_MOVE;
            inputs[1].type = INPUT_MOUSE;
            inputs[1].mi.dx = -1;
            inputs[1].mi.dy = 0;
            inputs[1].mi.dwFlags = MOUSEEVENTF_MOVE;
            return SendInput(2, inputs, sizeof(INPUT)) == 2;
        }

        constexpr GUID kGuidConsoleDisplayState = {
            0x6fe69556, 0x704a, 0x47a0, {0x8f, 0x24, 0xc2, 0x8d, 0x93, 0x6f, 0xda, 0x47}
        };

        LRESULT CALLBACK DisplayStateProbeWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
        {
            if (msg == WM_POWERBROADCAST && wParam == PBT_POWERSETTINGCHANGE)
            {
                auto* statePtr = reinterpret_cast<int*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
                const auto* pbs = reinterpret_cast<const POWERBROADCAST_SETTING*>(lParam);
                if (statePtr && pbs &&
                    memcmp(&pbs->PowerSetting, &kGuidConsoleDisplayState, sizeof(GUID)) == 0 &&
                    pbs->DataLength >= sizeof(DWORD))
                {
                    *statePtr = static_cast<int>(*reinterpret_cast<const DWORD*>(pbs->Data));
                    return TRUE;
                }
            }
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        }

        // Probes the current console display power state (0=Off, 1=On, 2=Dimmed, -1=Unknown)
        // on a throwaway message-only worker thread so the caller never acquires an HWND.
        int QueryConsoleDisplayState()
        {
            int result = -1;
            std::thread probe([&result]()
            {
                static constexpr wchar_t kProbeClassName[] = L"OsmiumDisplayStateProbeClass";
                static std::once_flag s_ClassOnce;
                HINSTANCE hInst = GetModuleHandleW(nullptr);
                std::call_once(s_ClassOnce, [hInst]()
                {
                    WNDCLASSEXW wc{};
                    wc.cbSize = sizeof(wc);
                    wc.lpfnWndProc = DisplayStateProbeWndProc;
                    wc.hInstance = hInst;
                    wc.lpszClassName = kProbeClassName;
                    RegisterClassExW(&wc);
                });

                HWND hwnd = CreateWindowExW(0, kProbeClassName, L"", WS_OVERLAPPED,
                                            0, 0, 0, 0, nullptr, nullptr, hInst, nullptr);
                if (!hwnd) return;

                int state = -1;
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&state));
                HPOWERNOTIFY notify = RegisterPowerSettingNotification(
                    hwnd, &kGuidConsoleDisplayState, DEVICE_NOTIFY_WINDOW_HANDLE);
                if (notify)
                {
                    const uint64_t deadline = NowMillis() + 100;
                    while (state == -1)
                    {
                        const uint64_t now = NowMillis();
                        if (now >= deadline) break;
                        MSG msg{};
                        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE))
                        {
                            TranslateMessage(&msg);
                            DispatchMessageW(&msg);
                        }
                        if (state != -1) break;
                        const DWORD rem = static_cast<DWORD>(deadline - now);
                        MsgWaitForMultipleObjects(0, nullptr, FALSE, rem, QS_ALLINPUT);
                    }
                    UnregisterPowerSettingNotification(notify);
                }
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
                DestroyWindow(hwnd);
                result = state;
            });
            probe.join();
            return result;
        }


        bool QueryDesktopNameOfHandle(HDESK hDesk, wchar_t* outName, size_t nameChars)
        {
            if (!hDesk || !outName || nameChars < 2) return false;
            outName[0] = L'\0';
            DWORD needed = 0;
            return GetUserObjectInformationW(hDesk, UOI_NAME, outName,
                                             static_cast<DWORD>(nameChars * sizeof(wchar_t)), &needed) != FALSE;
        }

        // The desktop that is currently receiving user input, i.e. what the user actually sees.
        bool QueryInputDesktopName(wchar_t* outName, size_t nameChars, DWORD* outError = nullptr)
        {
            if (outError) *outError = 0;
            HDESK hDesk = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
            if (!hDesk)
            {
                if (outError) *outError = GetLastError();
                return false;
            }
            const bool ok = QueryDesktopNameOfHandle(hDesk, outName, nameChars);
            const DWORD error = ok ? 0 : GetLastError();
            CloseDesktop(hDesk);
            if (outError) *outError = error;
            return ok;
        }

        bool QueryThreadDesktopName(wchar_t* outName, size_t nameChars, DWORD* outError = nullptr)
        {
            if (outError) *outError = 0;
            HDESK hDesk = GetThreadDesktop(GetCurrentThreadId());
            if (!hDesk)
            {
                if (outError) *outError = GetLastError();
                return false;
            }
            const bool ok = QueryDesktopNameOfHandle(hDesk, outName, nameChars);
            if (outError) *outError = ok ? 0 : GetLastError();
            return ok;
        }

        // Captures one frame of whichever desktop currently owns the user's input.
        //
        // This runs inside the SYSTEM input agent because the host process (running as the
        // interactive user) cannot open the Winlogon desktop at all, and DWM does not composite
        // the secure desktop, so DXGI Desktop Duplication is not an option there either.
        //
        // Two things used to break this path:
        //  * It required the input desktop to be named exactly "Winlogon". Windows hands input
        //    to differently named desktops while the session transitions between the lock
        //    screen, the logon UI and the desktop, so the capture was rejected mid-transition
        //    and stayed rejected until the host gave up (see issue #39).
        //  * Nothing was reported when a step failed, so the only symptom in the log was
        //    "secure desktop has no frame".
        // Both are fixed here: the video is read from the real input desktop and every failing
        // step reports the stage plus the Win32 error.
        bool CaptureSecureDesktopGdi(const RECT& src, bool drawCursor, uint8_t* dst, HDESK* desk)
        {
            static std::atomic<uint64_t> s_LastFailureLogMs{0};
            static std::atomic<uint32_t> s_LastFailureStage{0};

            auto fail = [](uint32_t stage, const char* stageName, DWORD error, const RECT& rect) -> bool
            {
                const uint64_t now = NowMillis();
                const uint64_t last = s_LastFailureLogMs.load(std::memory_order_relaxed);
                if (last == 0 || now - last >= 2000 ||
                    s_LastFailureStage.load(std::memory_order_relaxed) != stage)
                {
                    s_LastFailureLogMs.store(now, std::memory_order_relaxed);
                    s_LastFailureStage.store(stage, std::memory_order_relaxed);
                    OSM_LOG_WARN("Secure desktop capture failed at %s (err=%lu, rect=%ld,%ld,%ld,%ld)",
                                 stageName, error, rect.left, rect.top, rect.right, rect.bottom);
                }
                return false;
            };

            const int w = src.right - src.left;
            const int h = src.bottom - src.top;
            if (w <= 0 || h <= 0)
            {
                return fail(1, "request-rect", ERROR_INVALID_PARAMETER, src);
            }

            // 1. Resolve the visible desktop before touching the thread's desktop.
            wchar_t inputName[128]{};
            DWORD nameError = 0;
            if (!QueryInputDesktopName(inputName, ARRAYSIZE(inputName), &nameError) || inputName[0] == L'\0')
            {
                return fail(2, "open-input-desktop", nameError, src);
            }

            // 2. Attach this thread to that desktop. BitBlt/GetDC only ever see the desktop the
            //    calling thread is attached to.
            if (!HostSystemAgent::SyncThreadDesktopToInput(desk))
            {
                return fail(3, "switch-to-input-desktop", GetLastError(), src);
            }

            wchar_t threadName[128]{};
            DWORD threadNameError = 0;
            if (!QueryThreadDesktopName(threadName, ARRAYSIZE(threadName), &threadNameError))
            {
                return fail(4, "query-thread-desktop", threadNameError, src);
            }
            if (_wcsicmp(threadName, inputName) != 0)
            {
                // The desktop changed between the two queries; try again on the next frame
                // instead of capturing a desktop the user cannot see.
                return fail(5, "desktop-changed", 0, src);
            }

            const bool secure = _wcsicmp(threadName, L"Winlogon") == 0;

            // 3. Capture. The secure desktop does not necessarily use the same resolution as the
            //    user's desktop, so fall back to a stretched copy when the requested rectangle
            //    does not fit the desktop we attached to.
            HDC screen = GetDC(nullptr);
            if (!screen)
            {
                return fail(6, "get-screen-dc", GetLastError(), src);
            }
            HDC mem = CreateCompatibleDC(screen);
            if (!mem)
            {
                const DWORD error = GetLastError();
                ReleaseDC(nullptr, screen);
                return fail(7, "create-mem-dc", error, src);
            }

            BITMAPINFO bmi{};
            bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
            bmi.bmiHeader.biWidth = w;
            bmi.bmiHeader.biHeight = -h;
            bmi.bmiHeader.biPlanes = 1;
            bmi.bmiHeader.biBitCount = 32;
            bmi.bmiHeader.biCompression = BI_RGB;
            void* bits = nullptr;
            HBITMAP bmp = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
            if (!bmp || !bits)
            {
                const DWORD error = GetLastError();
                if (bmp) DeleteObject(bmp);
                DeleteDC(mem);
                ReleaseDC(nullptr, screen);
                return fail(8, "create-dib", error, src);
            }

            const int virtX = GetSystemMetrics(SM_XVIRTUALSCREEN);
            const int virtY = GetSystemMetrics(SM_YVIRTUALSCREEN);
            const int virtW = GetSystemMetrics(SM_CXVIRTUALSCREEN);
            const int virtH = GetSystemMetrics(SM_CYVIRTUALSCREEN);
            const bool rectFits = virtW > 0 && virtH > 0 &&
                src.left >= virtX && src.top >= virtY &&
                src.right <= virtX + virtW && src.bottom <= virtY + virtH;

            HGDIOBJ old = SelectObject(mem, bmp);
            bool copied = false;
            DWORD copyError = 0;
            if (rectFits)
            {
                copied = BitBlt(mem, 0, 0, w, h, screen, src.left, src.top, SRCCOPY | CAPTUREBLT) != FALSE;
                if (!copied) copyError = GetLastError();
            }
            else
            {
                // Different resolution (or a layout change on the secure desktop): scale the whole
                // input desktop into the requested frame so the controller still sees the screen.
                SetStretchBltMode(mem, HALFTONE);
                SetBrushOrgEx(mem, 0, 0, nullptr);
                copied = StretchBlt(mem, 0, 0, w, h, screen, 0, 0, std::max(virtW, 1), std::max(virtH, 1),
                                    SRCCOPY) != FALSE;
                if (!copied) copyError = GetLastError();
                static std::atomic<uint64_t> s_LastStretchLogMs{0};
                const uint64_t nowMs = NowMillis();
                const uint64_t lastMs = s_LastStretchLogMs.load(std::memory_order_relaxed);
                if (lastMs == 0 || nowMs - lastMs >= 5000)
                {
                    s_LastStretchLogMs.store(nowMs, std::memory_order_relaxed);
                    OSM_LOG_INFO("Secure desktop size %dx%d differs from requested rect %ld,%ld,%ld,%ld; scaling",
                                 virtW, virtH, src.left, src.top, src.right, src.bottom);
                }
            }

            if (copied && drawCursor && rectFits)
            {
                CURSORINFO ci{};
                ci.cbSize = sizeof(ci);
                if (GetCursorInfo(&ci) && (ci.flags & CURSOR_SHOWING) && !(ci.flags & CURSOR_SUPPRESSED) && ci.hCursor)
                {
                    ICONINFO ii{};
                    if (GetIconInfo(ci.hCursor, &ii))
                    {
                        DrawIconEx(mem, ci.ptScreenPos.x - src.left - static_cast<int>(ii.xHotspot),
                                   ci.ptScreenPos.y - src.top - static_cast<int>(ii.yHotspot), ci.hCursor, 0, 0, 0,
                                   nullptr, DI_NORMAL);
                        if (ii.hbmMask) DeleteObject(ii.hbmMask);
                        if (ii.hbmColor) DeleteObject(ii.hbmColor);
                    }
                }
            }

            if (copied)
            {
                GdiFlush();
                memcpy(dst, bits, static_cast<size_t>(w) * static_cast<size_t>(h) * 4);
                static std::atomic<uint32_t> s_LoggedDesktop{0xFFFFFFFFu};
                const uint32_t desktopTag = secure ? 1u : 0u;
                if (s_LoggedDesktop.load(std::memory_order_relaxed) != desktopTag)
                {
                    s_LoggedDesktop.store(desktopTag, std::memory_order_relaxed);
                    OSM_LOG_INFO("Secure desktop capture attached to desktop '%ls' (secure=%d)",
                                 threadName, secure ? 1 : 0);
                }
            }

            SelectObject(mem, old);
            DeleteObject(bmp);
            DeleteDC(mem);
            ReleaseDC(nullptr, screen);

            if (!copied)
            {
                return fail(9, "blit", copyError, src);
            }
            return true;
        }

        // SetThreadDesktop fails permanently once the calling thread owns windows, so a thread that
        // somehow lost the ability to attach to the input desktop can never capture the logon UI.
        // Give such a request one more chance from a freshly created thread (which has no windows).
        bool CaptureSecureDesktopOnHelperThread(const RECT& src, bool drawCursor, uint8_t* dst, HDESK* desk)
        {
            struct HelperContext
            {
                const RECT* src;
                bool drawCursor;
                uint8_t* dst;
                HDESK* desk;
                bool ok;
            };

            HelperContext ctx{&src, drawCursor, dst, desk, false};
            std::thread helper([&ctx]()
            {
                ctx.ok = CaptureSecureDesktopGdi(*ctx.src, ctx.drawCursor, ctx.dst, ctx.desk);
            });
            helper.join();
            return ctx.ok;
        }
    }

    HostSystemAgent::~HostSystemAgent()
    {
        ResetOnDisconnect();
    }

    bool HostSystemAgent::SyncThreadDesktopToInput(HDESK* inOutLastDesk, ACCESS_MASK additionalAccess)
    {
        HDESK curThreadDesk = GetThreadDesktop(GetCurrentThreadId());
        wchar_t curName[128]{};
        DWORD curNeeded = 0;
        BOOL haveCur = curThreadDesk &&
            GetUserObjectInformationW(curThreadDesk, UOI_NAME, curName, sizeof(curName), &curNeeded);

        HDESK hRead = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
        if (!hRead) return false;
        wchar_t inName[128]{};
        DWORD inNeeded = 0;
        BOOL haveIn = GetUserObjectInformationW(hRead, UOI_NAME, inName, sizeof(inName), &inNeeded);
        CloseDesktop(hRead);

        if (haveCur && haveIn && _wcsicmp(curName, inName) == 0)
        {
            return true;
        }

        constexpr ACCESS_MASK objectAccess = DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS;
        // SetThreadDesktop needs a desktop handle the thread can actually work with. The SYSTEM
        // input agent holds SeTcbPrivilege, so MAXIMUM_ALLOWED gives it everything the Winlogon
        // desktop DACL grants instead of the narrow read/write pair that used to be requested.
        HDESK hDesk = OpenInputDesktop(0, FALSE, MAXIMUM_ALLOWED);
        if (!hDesk)
        {
            DWORD lastError = GetLastError();
            const ACCESS_MASK ladder[] = {
                objectAccess | additionalAccess,
                objectAccess,
                DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS | DESKTOP_SWITCHDESKTOP | DESKTOP_CREATEMENU |
                DESKTOP_CREATEWINDOW | DESKTOP_ENUMERATE | DESKTOP_HOOKCONTROL
            };
            for (ACCESS_MASK mask : ladder)
            {
                if (mask == 0) continue;
                hDesk = OpenInputDesktop(0, FALSE, mask);
                if (hDesk) break;
                lastError = GetLastError();
            }
            if (!hDesk)
            {
                SetLastError(lastError);
                return false;
            }
        }
        if (!SetThreadDesktop(hDesk))
        {
            const DWORD error = GetLastError();
            CloseDesktop(hDesk);
            SetLastError(error);
            return false;
        }

        if (inOutLastDesk)
        {
            if (*inOutLastDesk) CloseDesktop(*inOutLastDesk);
            *inOutLastDesk = hDesk;
        }
        else
        {
            CloseDesktop(hDesk);
        }
        return true;
    }

    bool HostSystemAgent::IsSessionLocked()
    {
        DWORD sessionId = 0;
        if (!ProcessIdToSessionId(GetCurrentProcessId(), &sessionId)) return false;

        LPWSTR buf = nullptr;
        DWORD bytes = 0;
        if (!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, sessionId, WTSSessionInfoEx, &buf, &bytes))
            return false;

        bool locked = false;
        if (buf && bytes >= sizeof(WTSINFOEXW))
        {
            const auto* info = reinterpret_cast<const WTSINFOEXW*>(buf);
            locked = info->Level == 1 && info->Data.WTSInfoExLevel1.SessionFlags == WTS_SESSIONSTATE_LOCK;
        }
        WTSFreeMemory(buf);
        return locked;
    }

    bool HostSystemAgent::IsInputDesktopSecure()
    {
        HDESK hDesk = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);

        if (!hDesk) return GetLastError() == ERROR_ACCESS_DENIED;
        wchar_t name[128]{};
        DWORD needed = 0;
        BOOL ok = GetUserObjectInformationW(hDesk, UOI_NAME, name, sizeof(name), &needed);
        CloseDesktop(hDesk);
        return ok && _wcsicmp(name, L"Winlogon") == 0;
    }

    void HostSystemAgent::UpdateDesktopForeground(bool locked, bool secureDesktop)
    {
        auto& state = m_DesktopForeground;
        if (locked)
        {
            state = {};
            return;
        }
        if (secureDesktop)
        {
            state.wasSecure = true;
            state.returnDeadlineMs = 0;
            return;
        }

        wchar_t inputDesktopName[128]{};
        if (!QueryInputDesktopName(inputDesktopName, ARRAYSIZE(inputDesktopName)) ||
            _wcsicmp(inputDesktopName, L"Default") != 0)
        {
            return;
        }

        auto runOnDefaultDesktop = [](auto&& fn) -> bool
        {
            wchar_t threadDesktopName[128]{};
            if (QueryThreadDesktopName(threadDesktopName, ARRAYSIZE(threadDesktopName)) &&
                _wcsicmp(threadDesktopName, L"Default") == 0)
            {
                fn();
                return true;
            }
            // In LocalSystem service mode the capture thread stays attached to Winlogon during
            // HostCapture's 1800ms normal-desktop confirmation hysteresis. Query/restore on a
            // short-lived helper thread attached to Default so we neither miss the UAC return
            // window nor yank the capture thread's desktop out from under it.
            bool ran = false;
            std::thread helper([&fn, &ran]()
            {
                if (!HostSystemAgent::SyncThreadDesktopToInput(nullptr, DESKTOP_WRITEOBJECTS))
                    return;
                wchar_t helperDesktop[128]{};
                if (!QueryThreadDesktopName(helperDesktop, ARRAYSIZE(helperDesktop)) ||
                    _wcsicmp(helperDesktop, L"Default") != 0)
                    return;
                fn();
                ran = true;
            });
            helper.join();
            return ran;
        };

        const uint64_t nowMs = NowMillis();
        if (state.wasSecure)
        {
            if (state.returnDeadlineMs == 0)
            {
                state.returnDeadlineMs = nowMs + 3000ULL;
            }

            HWND foreground = nullptr;
            bool fgTrackable = false;
            std::vector<HWND> nextBackground;
            bool restored = false;
            bool shouldWait = false;
            const bool ran = runOnDefaultDesktop([&]()
            {
                foreground = GetForegroundWindow();
                const bool targetStillValid = state.current && IsTrackableTopLevelWindow(state.current) &&
                    IsWindowEnabled(state.current);
                if (!targetStillValid)
                {
                    fgTrackable = IsTrackableTopLevelWindow(foreground);
                    if (fgTrackable) nextBackground = CollectBackgroundTopLevelWindows(foreground);
                    return;
                }

                if (!foreground)
                {
                    shouldWait = true;
                    return;
                }
                if (foreground == state.current) return;

                const bool isPreUacBackground = (foreground == state.previous) ||
                    std::find(state.backgroundCandidates.begin(), state.backgroundCandidates.end(),
                              foreground) != state.backgroundCandidates.end();
                if (!isPreUacBackground)
                {
                    fgTrackable = IsTrackableTopLevelWindow(foreground);
                    if (fgTrackable) nextBackground = CollectBackgroundTopLevelWindows(foreground);
                    return;
                }

                const bool userActivelySwitching =
                    ((GetAsyncKeyState(VK_MENU) & 0x8000) != 0 && (GetAsyncKeyState(VK_TAB) & 0x8000) != 0) ||
                    (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0 ||
                    (GetAsyncKeyState(VK_RBUTTON) & 0x8000) != 0;
                if (userActivelySwitching)
                {
                    fgTrackable = IsTrackableTopLevelWindow(foreground);
                    if (fgTrackable) nextBackground = CollectBackgroundTopLevelWindows(foreground);
                    return;
                }

                restored = ForceForegroundWindowLocal(state.current, foreground);
                if (!restored && !DriverSetupHelper::IsRunningAsSystem())
                {
                    AgentRestoreForegroundRequest req{
                        reinterpret_cast<uint64_t>(state.current),
                        reinterpret_cast<uint64_t>(foreground)
                    };
                    restored = SendOneShotInputAgentCommand(
                        AgentInputOp::RestoreForeground, false, 500, &req, sizeof(req));
                }
                if (restored)
                {
                    foreground = state.current;
                    OSM_LOG_INFO("Restored pre-UAC foreground window after secure desktop return");
                }
                else
                {
                    fgTrackable = IsTrackableTopLevelWindow(foreground);
                    if (fgTrackable) nextBackground = CollectBackgroundTopLevelWindows(foreground);
                }
            });

            if ((!ran || shouldWait) && nowMs < state.returnDeadlineMs)
            {
                return;
            }

            state.wasSecure = false;
            state.returnDeadlineMs = 0;

            if (restored)
            {
                return;
            }
            if (foreground && foreground != state.current && fgTrackable)
            {
                state.previous = state.current;
                state.current = foreground;
                state.backgroundCandidates = std::move(nextBackground);
            }
            return;
        }

        runOnDefaultDesktop([&]()
        {
            HWND foreground = GetForegroundWindow();
            if (!IsTrackableTopLevelWindow(foreground)) return;
            if (foreground != state.current)
            {
                state.previous = state.current;
                state.current = foreground;
            }
            state.backgroundCandidates = CollectBackgroundTopLevelWindows(state.current);
        });
    }

    bool HostSystemAgent::EnsureSoftwareSasPolicyEnabled()
    {
        HKEY hKey = nullptr;
        if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, kSasPolicySubkey, 0, nullptr, 0, KEY_READ | KEY_WRITE, nullptr, &hKey,
                            nullptr) != ERROR_SUCCESS)
        {
            return false;
        }

        DWORD val = 0;
        DWORD sz = sizeof(val);
        DWORD type = 0;
        if (RegQueryValueExW(hKey, kSasPolicyValue, nullptr, &type, reinterpret_cast<LPBYTE>(&val), &sz) ==
            ERROR_SUCCESS &&
            type == REG_DWORD)
        {
            if (!m_ModifiedSasReg)
            {
                m_HadOrigSasVal = true;
                m_OrigSasVal = val;
            }
        }
        else
        {
            if (!m_ModifiedSasReg)
            {
                m_HadOrigSasVal = false;
                m_OrigSasVal = 0;
            }
        }

        DWORD desired = val | 3;
        LSTATUS st = RegSetValueExW(hKey, kSasPolicyValue, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&desired),
                                    sizeof(desired));
        RegCloseKey(hKey);
        if (st == ERROR_SUCCESS)
        {
            m_ModifiedSasReg = true;
            return true;
        }
        return false;
    }

    void HostSystemAgent::RestoreSoftwareSasPolicy()
    {
        if (!m_ModifiedSasReg) return;
        HKEY hKey = nullptr;
        if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, kSasPolicySubkey, 0, KEY_WRITE, &hKey) == ERROR_SUCCESS)
        {
            if (m_HadOrigSasVal)
            {
                RegSetValueExW(hKey, kSasPolicyValue, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&m_OrigSasVal),
                               sizeof(m_OrigSasVal));
            }
            else
            {
                RegDeleteValueW(hKey, kSasPolicyValue);
            }
            RegCloseKey(hKey);
        }
        m_ModifiedSasReg = false;
    }

    bool HostSystemAgent::InvokeSasViaLocalSystemHelper()
    {
        HANDLE hPipe = CreateFileW(kSysPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
        if (hPipe != INVALID_HANDLE_VALUE)
        {
            const char cmd[] = "SAS";
            DWORD written = 0;
            BOOL ok = WriteFile(hPipe, cmd, 3, &written, nullptr);
            char reply[32]{};
            DWORD rd = 0;
            if (ok) ReadFile(hPipe, reply, sizeof(reply) - 1, &rd, nullptr);
            CloseHandle(hPipe);
            return ok && strncmp(reply, "OK", 2) == 0;
        }

        if (!DriverSetupHelper::IsProcessElevated()) return false;

        wchar_t exePath[MAX_PATH]{};
        GetModuleFileNameW(nullptr, exePath, MAX_PATH);
        std::wstring binCmd = std::wstring(L"\"") + exePath + L"\" --sas-once";

        SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CREATE_SERVICE);
        if (!scm) return false;

        SC_HANDLE svc = OpenServiceW(scm, kOneShotSvcName, SERVICE_ALL_ACCESS);
        if (!svc)
        {
            svc = CreateServiceW(
                scm, kOneShotSvcName, L"Osmium One-Shot SAS Helper",
                SERVICE_ALL_ACCESS, SERVICE_WIN32_OWN_PROCESS, SERVICE_DEMAND_START,
                SERVICE_ERROR_IGNORE, binCmd.c_str(), nullptr, nullptr, nullptr, nullptr, nullptr);
        }
        bool started = false;
        if (svc)
        {
            if (StartServiceW(svc, 0, nullptr) || GetLastError() == ERROR_SERVICE_ALREADY_RUNNING)
            {
                started = true;
                Sleep(450);
            }
            DeleteService(svc);
            CloseServiceHandle(svc);
        }
        CloseServiceHandle(scm);
        return started;
    }

    bool HostSystemAgent::SendCtrlAltDel()
    {
        EnsureSoftwareSasPolicyEnabled();

        if (DriverSetupHelper::IsRunningAsSystem())
        {
            auto fn = ResolveSendSas();
            if (fn)
            {
                fn(FALSE);
                OSM_LOG_INFO("Sent SAS (Ctrl+Alt+Del) natively via LocalSystem");
                return true;
            }
        }

        if (InvokeSasViaLocalSystemHelper())
        {
            OSM_LOG_INFO("Sent SAS (Ctrl+Alt+Del) via LocalSystem helper");
            return true;
        }

        if (auto fn = ResolveSendSas())
        {
            fn(TRUE);
            OSM_LOG_INFO("Triggered SendSAS(TRUE) fallback");
            return true;
        }
        return false;
    }

    bool HostSystemAgent::OpenTaskManager()
    {
        wchar_t sysDir[MAX_PATH]{};
        GetSystemDirectoryW(sysDir, MAX_PATH);
        std::wstring taskMgrPath = std::wstring(sysDir) + L"\\taskmgr.exe";

        if (DriverSetupHelper::IsRunningAsSystem())
        {
            DWORD sid = WTSGetActiveConsoleSessionId();
            HANDLE userToken = nullptr;
            if (WTSQueryUserToken(sid, &userToken))
            {
                LPVOID env = nullptr;
                CreateEnvironmentBlock(&env, userToken, FALSE);

                STARTUPINFOW si{};
                si.cb = sizeof(si);
                wchar_t desk[] = L"winsta0\\default";
                si.lpDesktop = desk;
                PROCESS_INFORMATION pi{};
                BOOL ok = CreateProcessAsUserW(
                    userToken, taskMgrPath.c_str(), nullptr, nullptr, nullptr, FALSE,
                    CREATE_UNICODE_ENVIRONMENT, env, sysDir, &si, &pi);
                if (ok)
                {
                    CloseHandle(pi.hThread);
                    CloseHandle(pi.hProcess);
                }
                if (env) DestroyEnvironmentBlock(env);
                CloseHandle(userToken);
                if (ok) return true;
            }
        }

        SHELLEXECUTEINFOW sei{};
        sei.cbSize = sizeof(sei);
        sei.lpVerb = L"open";
        sei.lpFile = taskMgrPath.c_str();
        sei.nShow = SW_SHOWNORMAL;
        if (ShellExecuteExW(&sei))
        {
            return true;
        }

        SyncThreadDesktopToInput();
        SendKeyVk(VK_LCONTROL, true);
        SendKeyVk(VK_LSHIFT, true);
        SendKeyVk(VK_ESCAPE, true);
        SendKeyVk(VK_ESCAPE, false);
        SendKeyVk(VK_LSHIFT, false);
        SendKeyVk(VK_LCONTROL, false);
        return true;
    }

    void HostSystemAgent::ResetOnDisconnect()
    {
        m_DesktopForeground = {};
        RestoreSoftwareSasPolicy();
    }

    namespace
    {
        SERVICE_STATUS_HANDLE g_SvcStatusHandle = nullptr;
        HANDLE g_SvcStopEvent = nullptr;
        HANDLE g_SvcSessionKickEvent = nullptr;

        void ReportSvcStatus(DWORD state, DWORD exitCode = NO_ERROR, DWORD waitHint = 0,
                             bool acceptSessionChange = false)
        {
            if (!g_SvcStatusHandle) return;
            SERVICE_STATUS st{};
            st.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
            st.dwCurrentState = state;
            st.dwWin32ExitCode = exitCode;
            st.dwWaitHint = waitHint;
            st.dwControlsAccepted = (state == SERVICE_RUNNING)
                                        ? (SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN |
                                            (acceptSessionChange ? SERVICE_ACCEPT_SESSIONCHANGE : 0))
                                        : 0;
            SetServiceStatus(g_SvcStatusHandle, &st);
        }

        bool IsInnoInstalling()
        {
            const std::wstring directory = GetParentDir(GetCurrentExePath());
            if (directory.empty()) return false;
            const std::wstring guard = directory + L"\\.osmium-inno.lock";
            HANDLE file = CreateFileW(guard.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                      nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
            if (file == INVALID_HANDLE_VALUE)
            {
                const DWORD error = GetLastError();
                return error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION;
            }
            CloseHandle(file);
            return false;
        }

        class SessionAgentSupervisor
        {
        public:
            SessionAgentSupervisor()
            {
                m_Job = CreateJobObjectW(nullptr, nullptr);
                if (m_Job)
                {
                    JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli{};
                    jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
                    SetInformationJobObject(m_Job, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli));
                }
            }

            ~SessionAgentSupervisor()
            {
                StopAll();
                if (m_Job)
                {
                    CloseHandle(m_Job);
                    m_Job = nullptr;
                }
            }

            bool EnsureAgentForSession(DWORD sessionId)
            {
                if (sessionId == 0 || sessionId == 0xFFFFFFFF || IsInnoInstalling())
                {
                    return false;
                }

                std::lock_guard<std::mutex> lock(m_Mutex);
                auto it = m_Agents.find(sessionId);
                if (it != m_Agents.end())
                {
                    if (it->second.hProcess && WaitForSingleObject(it->second.hProcess, 0) == WAIT_TIMEOUT)
                    {
                        return true;
                    }
                    if (it->second.hProcess) CloseHandle(it->second.hProcess);
                    if (it->second.hStopEvent) CloseHandle(it->second.hStopEvent);
                    m_Agents.erase(it);
                }

                std::wstring stopName = GetInputAgentStopEventName(sessionId);
                PSECURITY_DESCRIPTOR pSd = CreateSystemOnlySecurityDescriptor();
                SECURITY_ATTRIBUTES sa{};
                sa.nLength = sizeof(sa);
                sa.lpSecurityDescriptor = pSd;
                HANDLE hStop = CreateEventW(pSd ? &sa : nullptr, TRUE, FALSE, stopName.c_str());
                if (pSd) LocalFree(pSd);
                if (hStop)
                {
                    ResetEvent(hStop);
                }

                EnableProcessPrivilege(SE_TCB_NAME);
                EnableProcessPrivilege(SE_ASSIGNPRIMARYTOKEN_NAME);
                EnableProcessPrivilege(SE_INCREASE_QUOTA_NAME);

                HANDLE selfToken = nullptr;
                if (!OpenProcessToken(
                    GetCurrentProcess(),
                    TOKEN_DUPLICATE | TOKEN_ASSIGN_PRIMARY | TOKEN_QUERY | TOKEN_ADJUST_DEFAULT |
                    TOKEN_ADJUST_SESSIONID,
                    &selfToken))
                {
                    OSM_LOG_ERROR("OsmiumSvc OpenProcessToken failed (err=%lu)", GetLastError());
                    if (hStop) CloseHandle(hStop);
                    return false;
                }

                HANDLE dupToken = nullptr;
                BOOL dupOk = DuplicateTokenEx(
                    selfToken,
                    MAXIMUM_ALLOWED,
                    nullptr,
                    SecurityIdentification,
                    TokenPrimary,
                    &dupToken);
                CloseHandle(selfToken);
                if (!dupOk || !dupToken)
                {
                    OSM_LOG_ERROR("OsmiumSvc DuplicateTokenEx failed (err=%lu)", GetLastError());
                    if (hStop) CloseHandle(hStop);
                    return false;
                }

                if (!SetTokenInformation(dupToken, TokenSessionId, &sessionId, sizeof(sessionId)))
                {
                    OSM_LOG_ERROR("OsmiumSvc SetTokenInformation(Session=%lu) failed (err=%lu)",
                                  sessionId, GetLastError());
                    CloseHandle(dupToken);
                    if (hStop) CloseHandle(hStop);
                    return false;
                }

                std::wstring exePath = GetCurrentExePath();
                std::wstring exeDir = GetParentDir(exePath);
                std::wstring cmdLine = L"\"" + exePath + L"\" --input-agent";
                std::vector<wchar_t> cmdBuf(cmdLine.begin(), cmdLine.end());
                cmdBuf.push_back(L'\0');

                STARTUPINFOW si{};
                si.cb = sizeof(si);
                wchar_t desktop[] = L"winsta0\\default";
                si.lpDesktop = desktop;

                PROCESS_INFORMATION pi{};
                BOOL created = CreateProcessAsUserW(
                    dupToken,
                    exePath.c_str(),
                    cmdBuf.data(),
                    nullptr,
                    nullptr,
                    FALSE,
                    CREATE_NO_WINDOW | NORMAL_PRIORITY_CLASS,
                    nullptr,
                    exeDir.empty() ? nullptr : exeDir.c_str(),
                    &si,
                    &pi);
                DWORD createErr = created ? 0 : GetLastError();
                CloseHandle(dupToken);

                if (!created)
                {
                    OSM_LOG_WARN("OsmiumSvc CreateProcessAsUserW(--input-agent, session=%lu) failed (err=%lu)",
                                 sessionId, createErr);
                    if (hStop) CloseHandle(hStop);
                    return false;
                }

                if (m_Job)
                {
                    AssignProcessToJobObject(m_Job, pi.hProcess);
                }
                CloseHandle(pi.hThread);

                AgentEntry entry{};
                entry.hProcess = pi.hProcess;
                entry.hStopEvent = hStop;
                m_Agents[sessionId] = entry;

                OSM_LOG_INFO("OsmiumSvc launched SYSTEM input agent pid=%lu in session=%lu",
                             pi.dwProcessId, sessionId);
                return true;
            }

            bool WaitPipeReady(DWORD sessionId, DWORD timeoutMs)
            {
                std::wstring pipeName = HostSystemAgent::GetInputAgentPipeName(sessionId);
                const uint64_t deadline = NowMillis() + timeoutMs;
                while (NowMillis() <= deadline)
                {
                    if (WaitNamedPipeW(pipeName.c_str(), 100))
                    {
                        return true;
                    }
                    DWORD err = GetLastError();
                    if (err == ERROR_SEM_TIMEOUT)
                    {
                        return true;
                    }
                    Sleep(50);
                }
                return false;
            }

            void StopAll()
            {
                std::vector<HANDLE> procs;
                {
                    std::lock_guard<std::mutex> lock(m_Mutex);
                    for (auto& kv : m_Agents)
                    {
                        if (kv.second.hStopEvent) SetEvent(kv.second.hStopEvent);
                        if (kv.second.hProcess) procs.push_back(kv.second.hProcess);
                    }
                }

                if (!procs.empty())
                {
                    DWORD count = static_cast<DWORD>(std::min<size_t>(procs.size(), MAXIMUM_WAIT_OBJECTS));
                    WaitForMultipleObjects(count, procs.data(), TRUE, 2000);
                }

                std::lock_guard<std::mutex> lock(m_Mutex);
                for (auto& kv : m_Agents)
                {
                    if (kv.second.hProcess)
                    {
                        if (WaitForSingleObject(kv.second.hProcess, 0) == WAIT_TIMEOUT)
                        {
                            TerminateProcess(kv.second.hProcess, 0);
                        }
                        CloseHandle(kv.second.hProcess);
                    }
                    if (kv.second.hStopEvent)
                    {
                        CloseHandle(kv.second.hStopEvent);
                    }
                }
                m_Agents.clear();
            }

        private:
            struct AgentEntry
            {
                HANDLE hProcess = nullptr;
                HANDLE hStopEvent = nullptr;
            };

            HANDLE m_Job = nullptr;
            std::mutex m_Mutex;
            std::unordered_map<DWORD, AgentEntry> m_Agents;
        };

        VOID WINAPI OneShotSasCtrlHandler(DWORD ctrl)
        {
            if (ctrl == SERVICE_CONTROL_STOP || ctrl == SERVICE_CONTROL_SHUTDOWN)
            {
                ReportSvcStatus(SERVICE_STOPPED);
            }
        }

        VOID WINAPI OneShotSasServiceMain(DWORD, LPWSTR*)
        {
            g_SvcStatusHandle = RegisterServiceCtrlHandlerW(kOneShotSvcName, OneShotSasCtrlHandler);
            ReportSvcStatus(SERVICE_RUNNING);

            EnsureSoftwareSasPolicyForService();
            if (auto fn = ResolveSendSas())
            {
                fn(FALSE);
            }

            ReportSvcStatus(SERVICE_STOPPED);
        }

        DWORD WINAPI SystemSvcCtrlHandlerEx(DWORD ctrl, DWORD eventType, LPVOID, LPVOID)
        {
            if (ctrl == SERVICE_CONTROL_STOP || ctrl == SERVICE_CONTROL_SHUTDOWN)
            {
                ReportSvcStatus(SERVICE_STOP_PENDING, NO_ERROR, 3000);
                if (g_SvcStopEvent) SetEvent(g_SvcStopEvent);
                return NO_ERROR;
            }
            if (ctrl == SERVICE_CONTROL_SESSIONCHANGE)
            {
                if (eventType == WTS_CONSOLE_CONNECT ||
                    eventType == WTS_REMOTE_CONNECT ||
                    eventType == WTS_SESSION_LOGON ||
                    eventType == WTS_SESSION_UNLOCK)
                {
                    if (g_SvcSessionKickEvent) SetEvent(g_SvcSessionKickEvent);
                }
                return NO_ERROR;
            }
            if (ctrl == SERVICE_CONTROL_INTERROGATE)
            {
                return NO_ERROR;
            }
            return ERROR_CALL_NOT_IMPLEMENTED;
        }

        VOID WINAPI SystemSvcMain(DWORD, LPWSTR*)
        {
            g_SvcStatusHandle = RegisterServiceCtrlHandlerExW(kServiceName, SystemSvcCtrlHandlerEx, nullptr);
            if (IsInnoInstalling())
            {
                ReportSvcStatus(SERVICE_STOPPED);
                return;
            }
            g_SvcStopEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            g_SvcSessionKickEvent = CreateEventW(nullptr, FALSE, TRUE, nullptr);
            ReportSvcStatus(SERVICE_RUNNING, NO_ERROR, 0, true);

            SessionAgentSupervisor supervisor;
            std::thread monitorThread([&]()
            {
                HANDLE waitHandles[2] = {g_SvcStopEvent, g_SvcSessionKickEvent};
                while (WaitForSingleObject(g_SvcStopEvent, 0) == WAIT_TIMEOUT)
                {
                    if (IsInnoInstalling())
                    {
                        SetEvent(g_SvcStopEvent);
                        break;
                    }
                    DWORD activeSid = WTSGetActiveConsoleSessionId();
                    if (activeSid != 0 && activeSid != 0xFFFFFFFF)
                    {
                        supervisor.EnsureAgentForSession(activeSid);
                    }
                    DWORD w = WaitForMultipleObjects(2, waitHandles, FALSE, 1500);
                    if (w == WAIT_OBJECT_0)
                    {
                        break;
                    }
                }
            });

            PSECURITY_DESCRIPTOR pSd = CreatePipeSecurityDescriptor();
            SECURITY_ATTRIBUTES sa{};
            sa.nLength = sizeof(sa);
            sa.lpSecurityDescriptor = pSd;

            while (WaitForSingleObject(g_SvcStopEvent, 0) == WAIT_TIMEOUT)
            {
                HANDLE pipe = CreateNamedPipeW(
                    kSysPipeName,
                    PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
                    PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT,
                    8, 1024, 1024, 0, pSd ? &sa : nullptr);
                if (pipe == INVALID_HANDLE_VALUE)
                {
                    if (WaitForSingleObject(g_SvcStopEvent, 250) == WAIT_OBJECT_0) break;
                    continue;
                }

                if (!WaitConnectNamedPipe(pipe, g_SvcStopEvent))
                {
                    CloseHandle(pipe);
                    if (WaitForSingleObject(g_SvcStopEvent, 0) == WAIT_OBJECT_0) break;
                    continue;
                }

                DWORD clientSid = 0;
                DWORD clientPid = 0;
                if (!IsAuthorizedPipeClient(pipe, &clientSid, &clientPid))
                {
                    OSM_LOG_WARN("OsmiumSvc rejected unauthorized client on control pipe (pid=%lu)", clientPid);
                    DisconnectNamedPipe(pipe);
                    CloseHandle(pipe);
                    continue;
                }

                char buf[512]{};
                DWORD rd = 0;
                if (ReadPipeWithStop(pipe, buf, sizeof(buf) - 1, &rd, g_SvcStopEvent, 2000) && rd > 0)
                {
                    std::string cmd(buf, rd);
                    bool ok = false;
                    if (cmd == "PING")
                    {
                        ok = true;
                    }
                    else if (cmd == "SAS")
                    {
                        EnsureSoftwareSasPolicyForService();
                        if (auto fn = ResolveSendSas())
                        {
                            fn(FALSE);
                            ok = true;
                        }
                    }
                    else if (cmd == "ENSURE_INPUT_AGENT")
                    {
                        DWORD targetSid = (clientSid != 0) ? clientSid : WTSGetActiveConsoleSessionId();
                        if (targetSid != 0 && targetSid != 0xFFFFFFFF && supervisor.EnsureAgentForSession(targetSid))
                        {
                            ok = supervisor.WaitPipeReady(targetSid, 2000);
                        }
                    }
                    SecureZeroMemory(cmd.data(), cmd.size());
                    const char* rep = ok ? "OK" : "ERR";
                    WritePipeWithTimeout(pipe, rep, static_cast<DWORD>(strlen(rep)), 2000);
                }

                DisconnectNamedPipe(pipe);
                CloseHandle(pipe);
            }

            if (monitorThread.joinable())
            {
                monitorThread.join();
            }
            supervisor.StopAll();

            if (pSd) LocalFree(pSd);
            if (g_SvcSessionKickEvent)
            {
                CloseHandle(g_SvcSessionKickEvent);
                g_SvcSessionKickEvent = nullptr;
            }
            if (g_SvcStopEvent)
            {
                CloseHandle(g_SvcStopEvent);
                g_SvcStopEvent = nullptr;
            }
            ReportSvcStatus(SERVICE_STOPPED);
        }

        struct InputAgentWorker
        {
            std::thread th;
            std::atomic<bool> done{false};
        };

        bool OnLockedDesktop(bool requireLogin = true)
        {
            wchar_t active[128]{}, current[128]{};
            return HostSystemAgent::IsSessionLocked() &&
                QueryInputDesktopName(active, ARRAYSIZE(active)) && QueryThreadDesktopName(current, ARRAYSIZE(current)) &&
                _wcsicmp(current, active) == 0 && (!requireLogin || _wcsicmp(active, L"Winlogon") == 0);
        }

        bool IsLoginWindow(HWND hwnd, bool lockScreen)
        {
            DWORD pid = 0;
            if (!hwnd || !GetWindowThreadProcessId(hwnd, &pid)) return false;
            HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
            if (!process) return false;
            wchar_t path[MAX_PATH]{}, base[MAX_PATH]{};
            DWORD length = ARRAYSIZE(path);
            const BOOL ok = QueryFullProcessImageNameW(process, 0, path, &length);
            CloseHandle(process);
            const UINT baseLength = lockScreen ? GetWindowsDirectoryW(base, ARRAYSIZE(base))
                                               : GetSystemDirectoryW(base, ARRAYSIZE(base));
            if (!ok || !baseLength || baseLength >= ARRAYSIZE(base)) return false;
            const auto expected = std::wstring(base) + (lockScreen
                ? L"\\SystemApps\\Microsoft.LockApp_cw5n1h2txyewy\\LockApp.exe"
                : L"\\LogonUI.exe");
            return _wcsicmp(path, expected.c_str()) == 0;
        }

        bool HasPinLabel(const wchar_t* label)
        {
            if (!label) return false;
            const auto letter = [](wchar_t c) { return (c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z'); };
            for (auto p = StrStrIW(label, L"PIN"); p; p = StrStrIW(p + 3, L"PIN"))
                if ((p == label || !letter(p[-1])) && !letter(p[3])) return true;
            return false;
        }

        bool IsPinFocused(IUIAutomation* automation, HWND login)
        {
            if (!IsLoginWindow(login, false)) return false;
            DWORD pid = 0;
            GetWindowThreadProcessId(login, &pid);
            Microsoft::WRL::ComPtr<IUIAutomationElement> field;
            int owner = 0;
            BOOL secret = FALSE, focused = FALSE, enabled = FALSE;
            if (FAILED(automation->GetFocusedElement(&field)) || !field ||
                FAILED(field->get_CurrentProcessId(&owner)) || static_cast<DWORD>(owner) != pid ||
                FAILED(field->get_CurrentHasKeyboardFocus(&focused)) || !focused ||
                FAILED(field->get_CurrentIsEnabled(&enabled)) || !enabled ||
                FAILED(field->get_CurrentIsPassword(&secret)) || !secret) return false;
            BSTR name = nullptr, id = nullptr;
            field->get_CurrentName(&name);
            field->get_CurrentAutomationId(&id);
            const bool pin = HasPinLabel(name) || HasPinLabel(id);
            SysFreeString(name);
            SysFreeString(id);
            return pin && OnLockedDesktop() && GetForegroundWindow() == login;
        }

        bool HandleLockPin(HDESK& desktop, IUIAutomation* automation, const uint8_t* digits, size_t length)
        {
            if (digits)
            {
                if (length > proto::kMaxLockPinDigits || !proto::ValidLockPin(digits, static_cast<int>(length)) ||
                    !IsPinFocused(automation, GetForegroundWindow())) return false;
                for (int key : {VK_SHIFT, VK_CONTROL, VK_MENU, VK_LWIN, VK_RWIN})
                    if (GetAsyncKeyState(key) & 0x8000) return false;
                INPUT input[proto::kMaxLockPinDigits * 2]{};
                for (size_t i = 0; i < length; ++i)
                {
                    auto& down = input[i * 2];
                    down.type = INPUT_KEYBOARD;
                    down.ki.wVk = digits[i];
                    input[i * 2 + 1] = down;
                    input[i * 2 + 1].ki.dwFlags = KEYEVENTF_KEYUP;
                }
                const auto count = static_cast<UINT>(length * 2);
                const bool sent = SendInput(count, input, sizeof(INPUT)) == count;
                SecureZeroMemory(input, sizeof(input));
                return sent;
            }

            const auto start = NowMillis();
            bool dismissed = false;
            while (NowMillis() - start < 2200 && HostSystemAgent::IsSessionLocked())
            {
                if (!OnLockedDesktop(false) &&
                    !HostSystemAgent::SyncThreadDesktopToInput(&desktop, DESKTOP_JOURNALPLAYBACK)) return false;
                HWND window = GetForegroundWindow();
                if (IsPinFocused(automation, window)) return true;
                if (!dismissed && IsLoginWindow(window, true) && OnLockedDesktop(false) && window == GetForegroundWindow())
                {
                    INPUT space[2]{};
                    space[0].type = space[1].type = INPUT_KEYBOARD;
                    space[0].ki.wVk = space[1].ki.wVk = VK_SPACE;
                    space[1].ki.dwFlags = KEYEVENTF_KEYUP;
                    if (SendInput(2, space, sizeof(INPUT)) != 2) return false;
                    dismissed = true;
                }
                Sleep(100);
            }
            return false;
        }

        bool RunLockPinCommand(HDESK& desktop, const uint8_t* digits, size_t length)
        {
            if (!HostSystemAgent::SyncThreadDesktopToInput(&desktop, DESKTOP_JOURNALPLAYBACK) ||
                !OnLockedDesktop(digits != nullptr)) return false;
            const HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            if (FAILED(hr)) return false;
            Microsoft::WRL::ComPtr<IUIAutomation2> automation;
            bool ok = false;
            if (SUCCEEDED(CoCreateInstance(__uuidof(CUIAutomation8), nullptr, CLSCTX_INPROC_SERVER,
                                           IID_PPV_ARGS(&automation))))
            {
                automation->put_ConnectionTimeout(300);
                automation->put_TransactionTimeout(300);
                ok = HandleLockPin(desktop, automation.Get(), digits, length);
            }
            automation.Reset();
            CoUninitialize();
            return ok;
        }

        void ServeInputAgentClient(HANDLE pipe, HANDLE stopEvent, std::atomic<bool>* doneFlag)
        {
            HostInputInjector injector(/*allowAgentForwarding=*/false);
            std::vector<uint8_t> msgBuf(sizeof(AgentInputMsgHeader) + 65536);
            std::vector<uint8_t> frameBuf;
            HDESK captureDesk = nullptr;
            bool clientAlive = true;
            uint64_t lastHelperRetryMs = 0;

            // Throttle the helper-thread retry so a broken capture path cannot spawn threads at
            // frame rate.
            auto helperRetryAllowed = [&lastHelperRetryMs]() -> bool
            {
                const uint64_t now = NowMillis();
                if (lastHelperRetryMs != 0 && now - lastHelperRetryMs < 1000) return false;
                lastHelperRetryMs = now;
                return true;
            };

            while (clientAlive && WaitForSingleObject(stopEvent, 0) == WAIT_TIMEOUT)
            {
                DWORD bytesRead = 0;
                if (!ReadPipeWithStop(pipe, msgBuf.data(), static_cast<DWORD>(msgBuf.size()), &bytesRead, stopEvent))
                {
                    break;
                }
                if (bytesRead < sizeof(AgentInputMsgHeader))
                {
                    continue;
                }

                const auto* hdr = reinterpret_cast<const AgentInputMsgHeader*>(msgBuf.data());
                if (hdr->magic != kAgentInputMagic ||
                    hdr->payloadLen > 65536 ||
                    bytesRead != sizeof(AgentInputMsgHeader) + hdr->payloadLen)
                {
                    continue;
                }

                const uint8_t* payload = msgBuf.data() + sizeof(AgentInputMsgHeader);
                switch (static_cast<AgentInputOp>(hdr->op))
                {
                case AgentInputOp::Ping:
                    if (hdr->reserved[0] == kInputAgentClickProbe && hdr->reserved[1] == kInputAgentTouchFeedbackProbe)
                    {
                        clientAlive = WritePipeWithTimeout(pipe, kInputAgentTouchFeedbackReply,
                                                           sizeof(kInputAgentTouchFeedbackReply) - 1, 1000);
                    }
                    else if (hdr->reserved[0] == kInputAgentClickProbe)
                    {
                        clientAlive = WritePipeWithTimeout(pipe, kInputAgentClickReply,
                                                           sizeof(kInputAgentClickReply) - 1, 1000);
                    }
                    else
                    {
                        clientAlive = WritePipeWithTimeout(pipe, kInputAgentLegacyReply,
                                                           sizeof(kInputAgentLegacyReply) - 1, 1000);
                    }
                    break;
                case AgentInputOp::SetDisplayRect:
                    if (hdr->payloadLen == sizeof(RECT))
                    {
                        RECT rect{};
                        memcpy(&rect, payload, sizeof(RECT));
                        injector.SetTargetDisplayRect(rect);
                    }
                    break;
                case AgentInputOp::SetTouchFeedback:
                    if (hdr->payloadLen == 1 && payload[0] <= 1)
                        injector.SetSuppressTouchFeedback(payload[0] != 0);
                    break;
                case AgentInputOp::InjectPacket:
                    if (hdr->payloadLen >= sizeof(proto::AppPacketHeader))
                    {
                        injector.InjectPacket(payload, hdr->payloadLen);
                    }
                    break;
                case AgentInputOp::ReleaseAllInputs:
                    injector.ReleaseAllInputs();
                    break;
                case AgentInputOp::CaptureSecureDesktop:
                    if (hdr->payloadLen == sizeof(AgentCaptureRequest))
                    {
                        AgentCaptureRequest req{};
                        memcpy(&req, payload, sizeof(req));
                        const LONG w = req.src.right - req.src.left;
                        const LONG h = req.src.bottom - req.src.top;
                        AgentCaptureReply reply{kAgentInputMagic, 0, 0, 0};
                        DWORD replyLen = sizeof(reply);
                        if (w > 0 && h > 0 && w <= 16384 && h <= 16384)
                        {
                            const size_t bytes = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
                            frameBuf.resize(sizeof(reply) + bytes);
                            bool captured = CaptureSecureDesktopGdi(req.src, req.drawCursor != 0,
                                                                   frameBuf.data() + sizeof(reply), &captureDesk);
                            if (!captured && helperRetryAllowed())
                            {
                                // Retry once from a pristine thread; a thread that already owns
                                // windows can never be attached to another desktop.
                                captured = CaptureSecureDesktopOnHelperThread(
                                    req.src, req.drawCursor != 0, frameBuf.data() + sizeof(reply), &captureDesk);
                            }
                            if (captured)
                            {
                                reply.width = w;
                                reply.height = h;
                                reply.bytes = static_cast<uint32_t>(bytes);
                                replyLen += reply.bytes;
                            }
                        }
                        else
                        {
                            frameBuf.resize(sizeof(reply));
                        }
                        memcpy(frameBuf.data(), &reply, sizeof(reply));
                        clientAlive = WritePipeWithTimeout(pipe, frameBuf.data(), replyLen, 3000);
                    }
                    break;
                case AgentInputOp::PrepareLockPin:
                case AgentInputOp::FillLockPin:
                {
                    const bool fill = static_cast<AgentInputOp>(hdr->op) == AgentInputOp::FillLockPin;
                    const bool ok = (fill || !hdr->payloadLen) &&
                        RunLockPinCommand(captureDesk, fill ? payload : nullptr, hdr->payloadLen);
                    SecureZeroMemory(msgBuf.data(), bytesRead);
                    clientAlive = WritePipeWithTimeout(pipe, ok ? "OK" : "NO", 2, 500);
                    break;
                }
                case AgentInputOp::WakeDisplay:
                    HostSystemAgent::SyncThreadDesktopToInput(&captureDesk, DESKTOP_WRITEOBJECTS);
                    PulseDisplayWakeLocal();
                    clientAlive = WritePipeWithTimeout(pipe, "OK", 2, 1000);
                    break;
                case AgentInputOp::RestoreForeground:
                    if (hdr->payloadLen == sizeof(AgentRestoreForegroundRequest))
                    {
                        AgentRestoreForegroundRequest req{};
                        memcpy(&req, payload, sizeof(req));
                        bool restored = false;
                        if (HostSystemAgent::SyncThreadDesktopToInput(&captureDesk, DESKTOP_WRITEOBJECTS))
                        {
                            wchar_t deskName[128]{};
                            if (QueryThreadDesktopName(deskName, ARRAYSIZE(deskName)) &&
                                _wcsicmp(deskName, L"Default") == 0)
                            {
                                restored = ForceForegroundWindowLocal(
                                    reinterpret_cast<HWND>(req.targetHwnd),
                                    reinterpret_cast<HWND>(req.expectedForegroundHwnd));
                            }
                        }
                        const char* rep = restored ? "OK" : "ERR";
                        clientAlive = WritePipeWithTimeout(pipe, rep, static_cast<DWORD>(strlen(rep)), 1000);
                    }
                    else
                    {
                        clientAlive = WritePipeWithTimeout(pipe, "ERR", 3, 1000);
                    }
                    break;
                default:
                    break;
                }
            }

            if (captureDesk) CloseDesktop(captureDesk);
            injector.ReleaseAllInputs();
            DisconnectNamedPipe(pipe);
            CloseHandle(pipe);
            if (doneFlag) doneFlag->store(true);
        }
    }

    std::wstring HostSystemAgent::GetInputAgentPipeName(DWORD sessionId)
    {
        return L"\\\\.\\pipe\\OsmiumInputAgentPipe_" + std::to_wstring(sessionId);
    }

    AgentInputProtocol HostSystemAgent::ProbeInputAgent(HANDLE pipe)
    {
        HANDLE event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        if (!event) return AgentInputProtocol::Unavailable;

        AgentInputMsgHeader request{};
        request.magic = kAgentInputMagic;
        request.op = static_cast<uint8_t>(AgentInputOp::Ping);
        request.reserved[0] = kInputAgentClickProbe;
        request.reserved[1] = kInputAgentTouchFeedbackProbe;

        char reply[sizeof(kInputAgentTouchFeedbackReply)]{};
        DWORD bytesRead = 0;
        OVERLAPPED operation{};
        operation.hEvent = event;
        bool ok = TransactNamedPipe(pipe, &request, sizeof(request), reply, sizeof(reply),
                                    &bytesRead, &operation) != FALSE;
        if (!ok && GetLastError() == ERROR_IO_PENDING)
        {
            ok = CompletePipeIo(pipe, operation, bytesRead, kInputAgentIoTimeoutMs);
        }
        CloseHandle(event);
        if (!ok) return AgentInputProtocol::Unavailable;

        if (bytesRead == sizeof(kInputAgentTouchFeedbackReply) - 1 &&
            memcmp(reply, kInputAgentTouchFeedbackReply, bytesRead) == 0)
        {
            return AgentInputProtocol::AtomicClicksWithTouchFeedback;
        }
        if (bytesRead == sizeof(kInputAgentClickReply) - 1 &&
            memcmp(reply, kInputAgentClickReply, bytesRead) == 0)
        {
            return AgentInputProtocol::AtomicClicks;
        }
        if (bytesRead == sizeof(kInputAgentLegacyReply) - 1 &&
            memcmp(reply, kInputAgentLegacyReply, bytesRead) == 0)
        {
            return AgentInputProtocol::Legacy;
        }
        return AgentInputProtocol::Unavailable;
    }

    bool HostSystemAgent::WriteInputAgentPipe(HANDLE pipe, const void* data, DWORD size)
    {
        return WritePipeWithTimeout(pipe, data, size, kInputAgentIoTimeoutMs);
    }

    bool HostSystemAgent::RequestServiceEnsureInputAgent(DWORD timeoutMs)
    {
        HANDLE hPipe = CreateFileW(kSysPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
        if (hPipe == INVALID_HANDLE_VALUE && GetLastError() == ERROR_PIPE_BUSY)
        {
            if (WaitNamedPipeW(kSysPipeName, timeoutMs))
            {
                hPipe = CreateFileW(kSysPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
            }
        }
        if (hPipe == INVALID_HANDLE_VALUE)
        {
            return false;
        }

        DWORD mode = PIPE_READMODE_MESSAGE;
        SetNamedPipeHandleState(hPipe, &mode, nullptr, nullptr);

        static constexpr char kCmd[] = "ENSURE_INPUT_AGENT";
        DWORD written = 0;
        BOOL ok = WriteFile(hPipe, kCmd, static_cast<DWORD>(sizeof(kCmd) - 1), &written, nullptr);
        char reply[32]{};
        DWORD rd = 0;
        if (ok)
        {
            ok = ReadFile(hPipe, reply, sizeof(reply) - 1, &rd, nullptr);
        }
        CloseHandle(hPipe);
        return ok && rd >= 2 && strncmp(reply, "OK", 2) == 0;
    }

    bool HostSystemAgent::PrepareLockPin()
    {
        return IsSessionLocked() && SendOneShotInputAgentCommand(AgentInputOp::PrepareLockPin, false, 3000);
    }

    bool HostSystemAgent::FillLockPin(const uint8_t* digits, size_t length)
    {
        return IsSessionLocked() && SendOneShotInputAgentCommand(AgentInputOp::FillLockPin, false, 1000, digits, length);
    }

    bool HostSystemAgent::WakeDisplay(bool forcePulse)
    {
        const int displayState = forcePulse ? -1 : QueryConsoleDisplayState();
        if (!forcePulse && displayState == 1)
        {
            OSM_LOG_INFO("Host WakeDisplay skipped input pulse (displayState=On)");
            return true;
        }

        const bool localOk = PulseDisplayWakeLocal();
        const bool locked = IsSessionLocked();
        const bool secure = IsInputDesktopSecure();
        const bool agentOk = SendOneShotInputAgentCommand(AgentInputOp::WakeDisplay, locked || secure, 1000);

        OSM_LOG_INFO("Host WakeDisplay requested (displayState=%d, force=%d, local=%d, agent=%d, locked=%d, secure=%d)",
                     displayState, forcePulse ? 1 : 0, localOk ? 1 : 0, agentOk ? 1 : 0, locked ? 1 : 0,
                     secure ? 1 : 0);
        return localOk || agentOk;
    }

    void AgentSecureDesktopCapture::LogCaptureFailure()
    {
        ++m_FailureCount;
        const uint64_t nowMs = NowMillis();
        if (m_LastFailureLogMs != 0 && nowMs - m_LastFailureLogMs < 2000) return;
        m_LastFailureLogMs = nowMs;
        OSM_LOG_WARN("SYSTEM input agent returned no secure desktop frame (%llu failures so far)",
                     static_cast<unsigned long long>(m_FailureCount));
    }

    AgentSecureDesktopCapture::~AgentSecureDesktopCapture()
    {
        Close();
        if (m_Event) CloseHandle(m_Event);
    }

    void AgentSecureDesktopCapture::Close()
    {
        if (m_Pipe != INVALID_HANDLE_VALUE)
        {
            CloseHandle(m_Pipe);
            m_Pipe = INVALID_HANDLE_VALUE;
        }
    }

    bool AgentSecureDesktopCapture::Connect()
    {
        if (m_Pipe != INVALID_HANDLE_VALUE) return true;
        const uint64_t nowMs = NowMillis();
        // Reconnect quickly: the secure desktop is only up for a few seconds when the session is
        // locked, and the old 3s backoff could burn the whole window.
        if (m_LastConnectMs != 0 && nowMs - m_LastConnectMs < 400) return false;
        m_LastConnectMs = nowMs;

        DWORD sid = 0;
        if (!ProcessIdToSessionId(GetCurrentProcessId(), &sid)) return false;
        const std::wstring name = HostSystemAgent::GetInputAgentPipeName(sid);
        auto open = [&]
        {
            return CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
                               FILE_FLAG_OVERLAPPED, nullptr);
        };
        HANDLE h = open();
        if (h == INVALID_HANDLE_VALUE && GetLastError() == ERROR_PIPE_BUSY && WaitNamedPipeW(name.c_str(), 150))
        {
            h = open();
        }
        if (h == INVALID_HANDLE_VALUE && HostSystemAgent::RequestServiceEnsureInputAgent(1500))
        {
            h = open();
        }
        if (h == INVALID_HANDLE_VALUE) return false;

        DWORD mode = PIPE_READMODE_MESSAGE;
        if (!SetNamedPipeHandleState(h, &mode, nullptr, nullptr))
        {
            CloseHandle(h);
            return false;
        }
        if (!m_Event) m_Event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        if (!m_Event)
        {
            CloseHandle(h);
            return false;
        }
        m_Pipe = h;
        OSM_LOG_INFO("Secure desktop capture connected to SYSTEM input agent (session=%lu)", sid);
        return true;
    }

    bool AgentSecureDesktopCapture::Transfer(void* buf, DWORD len, bool write, DWORD* outDone, bool* outMore)
    {
        *outDone = 0;
        *outMore = false;
        OVERLAPPED ov{};
        ov.hEvent = m_Event;
        ResetEvent(m_Event);
        DWORD done = 0;
        BOOL ok = write ? WriteFile(m_Pipe, buf, len, &done, &ov) : ReadFile(m_Pipe, buf, len, &done, &ov);
        if (!ok)
        {
            DWORD err = GetLastError();
            if (err == ERROR_IO_PENDING && WaitForSingleObject(m_Event, 2000) != WAIT_OBJECT_0)
            {
                CancelIo(m_Pipe);
                GetOverlappedResult(m_Pipe, &ov, &done, TRUE);
                return false;
            }
            if (err != ERROR_IO_PENDING && err != ERROR_MORE_DATA) return false;
            ok = GetOverlappedResult(m_Pipe, &ov, &done, FALSE);
            if (!ok && GetLastError() != ERROR_MORE_DATA) return false;
            *outMore = !ok;
        }
        *outDone = done;
        return true;
    }

    bool AgentSecureDesktopCapture::Capture(RECT src, bool drawCursor, std::vector<uint8_t>& outPixels)
    {
        if (!Connect()) return false;

        struct
        {
            AgentInputMsgHeader hdr;
            AgentCaptureRequest req;
        } msg{};
        msg.hdr.magic = kAgentInputMagic;
        msg.hdr.op = static_cast<uint8_t>(AgentInputOp::CaptureSecureDesktop);
        msg.hdr.payloadLen = sizeof(msg.req);
        msg.req.src = src;
        msg.req.drawCursor = drawCursor ? 1 : 0;

        DWORD done = 0;
        bool more = false;
        AgentCaptureReply reply{};
        if (!Transfer(&msg, sizeof(msg), true, &done, &more) || done != sizeof(msg) ||
            !Transfer(&reply, sizeof(reply), false, &done, &more) || done != sizeof(reply) ||
            reply.magic != kAgentInputMagic)
        {
            // Broken pipe / stale agent: drop the connection and allow an immediate retry.
            Close();
            m_LastConnectMs = 0;
            return false;
        }
        if (!more)
        {
            // The agent answered with an empty frame (it could not capture this time). The pipe is
            // still in sync, so keep it: reconnecting costs a service round trip and, before the
            // retry delay was shortened, froze the picture for several seconds.
            LogCaptureFailure();
            return false;
        }

        const uint64_t expected = static_cast<uint64_t>(src.right - src.left) *
            static_cast<uint64_t>(src.bottom - src.top) * 4;
        if (reply.width != src.right - src.left || reply.height != src.bottom - src.top || reply.bytes != expected)
        {
            Close();
            m_LastConnectMs = 0;
            return false;
        }
        outPixels.resize(reply.bytes);
        DWORD total = 0;
        while (more)
        {
            if (total >= reply.bytes ||
                !Transfer(outPixels.data() + total, reply.bytes - total, false, &done, &more))
            {
                Close();
                return false;
            }
            total += done;
        }
        return total == reply.bytes;
    }

    int HostSystemAgent::RunInputAgentMain()
    {
        SetPerMonitorV2DpiAwareness();

        DWORD mySid = 0;
        if (!ProcessIdToSessionId(GetCurrentProcessId(), &mySid))
        {
            return static_cast<int>(GetLastError());
        }

        PSECURITY_DESCRIPTOR pStopSd = CreateSystemOnlySecurityDescriptor();
        SECURITY_ATTRIBUTES stopSa{};
        stopSa.nLength = sizeof(stopSa);
        stopSa.lpSecurityDescriptor = pStopSd;
        std::wstring stopName = GetInputAgentStopEventName(mySid);
        HANDLE stopEvent = CreateEventW(pStopSd ? &stopSa : nullptr, TRUE, FALSE, stopName.c_str());
        if (pStopSd) LocalFree(pStopSd);
        if (!stopEvent)
        {
            return static_cast<int>(GetLastError());
        }

        PSECURITY_DESCRIPTOR pPipeSd = CreatePipeSecurityDescriptor();
        SECURITY_ATTRIBUTES pipeSa{};
        pipeSa.nLength = sizeof(pipeSa);
        pipeSa.lpSecurityDescriptor = pPipeSd;

        std::wstring pipeName = GetInputAgentPipeName(mySid);
        std::vector<std::unique_ptr<InputAgentWorker>> workers;

        auto pruneFinishedWorkers = [&]()
        {
            for (auto it = workers.begin(); it != workers.end();)
            {
                if ((*it)->done.load())
                {
                    if ((*it)->th.joinable()) (*it)->th.join();
                    it = workers.erase(it);
                }
                else
                {
                    ++it;
                }
            }
        };

        OSM_LOG_INFO("Osmium SYSTEM input agent listening on session=%lu", mySid);

        while (WaitForSingleObject(stopEvent, 0) == WAIT_TIMEOUT)
        {
            pruneFinishedWorkers();

            HANDLE pipe = CreateNamedPipeW(
                pipeName.c_str(),
                PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
                PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT,
                PIPE_UNLIMITED_INSTANCES,
                65536,
                65536,
                0,
                pPipeSd ? &pipeSa : nullptr);
            if (pipe == INVALID_HANDLE_VALUE)
            {
                if (WaitForSingleObject(stopEvent, 250) == WAIT_OBJECT_0) break;
                continue;
            }

            if (!WaitConnectNamedPipe(pipe, stopEvent))
            {
                CloseHandle(pipe);
                if (WaitForSingleObject(stopEvent, 0) == WAIT_OBJECT_0) break;
                continue;
            }

            DWORD clientSid = 0;
            DWORD clientPid = 0;
            if (!IsAuthorizedPipeClient(pipe, &clientSid, &clientPid) || clientSid != mySid)
            {
                OSM_LOG_WARN("Input agent rejected unauthorized client (pid=%lu, clientSid=%lu, mySid=%lu)",
                             clientPid, clientSid, mySid);
                DisconnectNamedPipe(pipe);
                CloseHandle(pipe);
                continue;
            }

            auto worker = std::make_unique<InputAgentWorker>();
            auto* donePtr = &worker->done;
            worker->th = std::thread([pipe, stopEvent, donePtr]()
            {
                ServeInputAgentClient(pipe, stopEvent, donePtr);
            });
            workers.push_back(std::move(worker));
        }

        for (auto& w : workers)
        {
            if (w->th.joinable()) w->th.join();
        }
        workers.clear();

        if (pPipeSd) LocalFree(pPipeSd);
        CloseHandle(stopEvent);
        return 0;
    }

    bool HostSystemAgent::InstallSystemService()
    {
        if (!DriverSetupHelper::IsProcessElevated())
        {
            return RunElevatedSelfArg(L"--install-service", 30000);
        }

        std::wstring exePath = GetCurrentExePath();
        if (exePath.empty()) return false;
        std::wstring binCmd = L"\"" + exePath + L"\" --service";

        SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_ALL_ACCESS);
        if (!scm)
        {
            OSM_LOG_ERROR("InstallSystemService OpenSCManagerW failed (err=%lu)", GetLastError());
            return false;
        }

        SC_HANDLE svc = OpenServiceW(scm, kServiceName, SERVICE_ALL_ACCESS);
        if (svc)
        {
            SERVICE_STATUS st{};
            if (QueryServiceStatus(svc, &st) && st.dwCurrentState != SERVICE_STOPPED)
            {
                ControlService(svc, SERVICE_CONTROL_STOP, &st);
                const uint64_t deadline = NowMillis() + 8000;
                while (NowMillis() < deadline)
                {
                    if (!QueryServiceStatus(svc, &st) || st.dwCurrentState == SERVICE_STOPPED) break;
                    Sleep(150);
                }
            }

            if (!ChangeServiceConfigW(
                svc,
                SERVICE_WIN32_OWN_PROCESS,
                SERVICE_AUTO_START,
                SERVICE_ERROR_NORMAL,
                binCmd.c_str(),
                nullptr,
                nullptr,
                nullptr,
                L"LocalSystem",
                nullptr,
                kServiceDisplayName))
            {
                OSM_LOG_ERROR("InstallSystemService ChangeServiceConfigW failed (err=%lu)", GetLastError());
                CloseServiceHandle(svc);
                CloseServiceHandle(scm);
                return false;
            }
        }
        else
        {
            svc = CreateServiceW(
                scm,
                kServiceName,
                kServiceDisplayName,
                SERVICE_ALL_ACCESS,
                SERVICE_WIN32_OWN_PROCESS,
                SERVICE_AUTO_START,
                SERVICE_ERROR_NORMAL,
                binCmd.c_str(),
                nullptr,
                nullptr,
                nullptr,
                nullptr,
                nullptr);
            if (!svc)
            {
                OSM_LOG_ERROR("InstallSystemService CreateServiceW failed (err=%lu)", GetLastError());
                CloseServiceHandle(scm);
                return false;
            }
        }

        SERVICE_DESCRIPTIONW desc{};
        desc.lpDescription = const_cast<LPWSTR>(kServiceDescription);
        ChangeServiceConfig2W(svc, SERVICE_CONFIG_DESCRIPTION, &desc);

        SC_ACTION actions[3] = {
            {SC_ACTION_RESTART, 2000},
            {SC_ACTION_RESTART, 2000},
            {SC_ACTION_RESTART, 5000}
        };
        SERVICE_FAILURE_ACTIONSW fa{};
        fa.dwResetPeriod = 60;
        fa.cActions = 3;
        fa.lpsaActions = actions;
        ChangeServiceConfig2W(svc, SERVICE_CONFIG_FAILURE_ACTIONS, &fa);

        bool started = StartServiceW(svc, 0, nullptr) != FALSE || GetLastError() == ERROR_SERVICE_ALREADY_RUNNING;
        bool running = false;
        if (started)
        {
            const uint64_t deadline = NowMillis() + 10000;
            while (NowMillis() < deadline)
            {
                SERVICE_STATUS st{};
                if (QueryServiceStatus(svc, &st))
                {
                    if (st.dwCurrentState == SERVICE_RUNNING)
                    {
                        running = true;
                        break;
                    }
                    if (st.dwCurrentState == SERVICE_STOPPED)
                    {
                        break;
                    }
                }
                Sleep(150);
            }
        }
        else
        {
            OSM_LOG_ERROR("InstallSystemService StartServiceW failed (err=%lu)", GetLastError());
        }

        CloseServiceHandle(svc);
        CloseServiceHandle(scm);
        return running;
    }

    bool HostSystemAgent::UninstallSystemService()
    {
        if (!DriverSetupHelper::IsProcessElevated())
        {
            return RunElevatedSelfArg(L"--uninstall-service", 30000);
        }

        SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
        if (!scm) return false;

        SC_HANDLE svc = OpenServiceW(scm, kServiceName, SERVICE_STOP | SERVICE_QUERY_STATUS | DELETE);
        if (!svc)
        {
            DWORD err = GetLastError();
            CloseServiceHandle(scm);
            return err == ERROR_SERVICE_DOES_NOT_EXIST;
        }

        SERVICE_STATUS st{};
        if (QueryServiceStatus(svc, &st) && st.dwCurrentState != SERVICE_STOPPED)
        {
            ControlService(svc, SERVICE_CONTROL_STOP, &st);
            const uint64_t deadline = NowMillis() + 8000;
            while (NowMillis() < deadline)
            {
                if (!QueryServiceStatus(svc, &st) || st.dwCurrentState == SERVICE_STOPPED) break;
                Sleep(150);
            }
        }

        BOOL delOk = DeleteService(svc);
        DWORD delErr = delOk ? 0 : GetLastError();
        CloseServiceHandle(svc);
        CloseServiceHandle(scm);
        return delOk != FALSE || delErr == ERROR_SERVICE_MARKED_FOR_DELETE;
    }

    bool HostSystemAgent::IsSystemServiceRunning()
    {
        SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
        if (!scm) return false;

        bool canQueryConfig = true;
        SC_HANDLE svc = OpenServiceW(scm, kServiceName, SERVICE_QUERY_STATUS | SERVICE_QUERY_CONFIG);
        if (!svc)
        {
            canQueryConfig = false;
            svc = OpenServiceW(scm, kServiceName, SERVICE_QUERY_STATUS);
        }
        if (!svc)
        {
            CloseServiceHandle(scm);
            return false;
        }

        SERVICE_STATUS st{};
        bool running = QueryServiceStatus(svc, &st) && st.dwCurrentState == SERVICE_RUNNING;
        if (running && canQueryConfig)
        {
            DWORD needed = 0;
            QueryServiceConfigW(svc, nullptr, 0, &needed);
            if (needed > 0)
            {
                std::vector<uint8_t> buf(needed);
                auto* cfg = reinterpret_cast<QUERY_SERVICE_CONFIGW*>(buf.data());
                if (QueryServiceConfigW(svc, cfg, needed, &needed) && cfg->lpBinaryPathName)
                {
                    std::wstring svcExe = ExtractExePathFromServiceBinPath(cfg->lpBinaryPathName);
                    std::wstring myExe = GetCurrentExePath();
                    const auto name = myExe.find_last_of(L"\\/");
                    if (name != std::wstring::npos && _wcsicmp(myExe.c_str() + name + 1, L"Osmium-cli.exe") == 0)
                        myExe.replace(name + 1, std::wstring::npos, L"Osmium.exe");
                    if (!svcExe.empty() && !myExe.empty() && !AreSameFile(svcExe, myExe))
                    {
                        running = false;
                    }
                }
            }
        }

        CloseServiceHandle(svc);
        CloseServiceHandle(scm);
        return running;
    }

    int HostSystemAgent::RunOneShotSasServiceMain()
    {
        SERVICE_TABLE_ENTRYW tbl[] = {
            {const_cast<LPWSTR>(kOneShotSvcName), OneShotSasServiceMain},
            {nullptr, nullptr}
        };
        return StartServiceCtrlDispatcherW(tbl) ? 0 : static_cast<int>(GetLastError());
    }

    int HostSystemAgent::RunSystemServiceMain()
    {
        SERVICE_TABLE_ENTRYW tbl[] = {
            {const_cast<LPWSTR>(kServiceName), SystemSvcMain},
            {nullptr, nullptr}
        };
        return StartServiceCtrlDispatcherW(tbl) ? 0 : static_cast<int>(GetLastError());
    }
}
