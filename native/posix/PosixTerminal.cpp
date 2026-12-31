#ifdef __APPLE__
#include <util.h>
#else
#include <pty.h>
#endif

#include "../osmium-engine/include/LocalConsent.h"
#include <algorithm>
#include <cerrno>
#include <csignal>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <limits>
#include <new>
#include <sys/ioctl.h>
#ifndef __APPLE__
#include <sys/syscall.h>
#endif
#include <sys/wait.h>
#include <thread>
#include <unistd.h>
#include <vector>

extern char** environ;

namespace {
struct Terminal {
    int master = -1;
    pid_t child = -1;
};

void StopTerminal(Terminal* terminal) {
    close(terminal->master);
    const pid_t child = terminal->child;
    delete terminal;
    kill(-child, SIGHUP);
    kill(-child, SIGKILL);
    kill(child, SIGKILL);
    try {
        std::thread([child] {
            while (waitpid(child, nullptr, 0) == -1 && errno == EINTR) { }
        }).detach();
    } catch (...) {
        waitpid(child, nullptr, WNOHANG);
    }
}
}

extern "C" __attribute__((visibility("default"))) void OsmiumPosix_LocalConsent(int32_t begin) {
    if (begin) osmium::LocalConsent::Enter();
    else osmium::LocalConsent::Leave();
}

static void* OpenTerminal(bool git, bool administrator = false) {
    if (getuid() == 0 || getuid() != geteuid() || getgid() != getegid()) return nullptr;
    auto* terminal = new (std::nothrow) Terminal();
    if (!terminal) return nullptr;

    const char* shell = administrator ? "/usr/bin/sudo" : git ? "/bin/bash" : std::getenv("SHELL");
    if (!shell || shell[0] != '/') shell = "/bin/sh";
    const char* directory = std::getenv("HOME");
    char interactive[] = "-i";
    char fallback[] = "/bin/sh";
    char term[] = "TERM=xterm-256color";
    char gitPath[] = "PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin";
    char requirePassword[] = "-k";
    char* args[]{const_cast<char*>(shell), interactive, nullptr};
    char* adminArgs[]{const_cast<char*>(shell), requirePassword, interactive, nullptr};
    char* fallbackArgs[]{fallback, interactive, nullptr};
    std::vector<char*> environment;
    try {
        for (char** entry = environ; entry && *entry; ++entry) {
            if (git && std::strncmp(*entry, "PATH=", 5) == 0) continue;
            if (std::strncmp(*entry, "TERM=", 5) != 0) environment.push_back(*entry);
        }
        if (git) environment.push_back(gitPath);
        environment.push_back(term);
        environment.push_back(nullptr);
    } catch (...) {
        delete terminal;
        return nullptr;
    }

    winsize size{};
    size.ws_col = 80;
    size.ws_row = 24;
    const long descriptorLimit = sysconf(_SC_OPEN_MAX);
    terminal->child = forkpty(&terminal->master, nullptr, nullptr, &size);
    if (terminal->child == 0) {
        bool closed = false;
#if defined(SYS_close_range)
        closed = syscall(SYS_close_range, 3U, ~0U, 0U) == 0;
#endif
        if (!closed) {
            const auto limit = descriptorLimit > 0
                ? std::min(descriptorLimit, static_cast<long>(std::numeric_limits<int>::max())) : 65536L;
            for (int fd = 3; fd < limit; ++fd) close(fd);
        }
        if ((!directory || !*directory || chdir(directory) != 0) && chdir("/") != 0) _exit(126);
        if (administrator) {
            execve(shell, adminArgs, environment.data());
            _exit(127);
        }
        execve(shell, args, environment.data());
        execve(fallback, fallbackArgs, environment.data());
        _exit(127);
    }
    if (terminal->child < 0) {
        delete terminal;
        return nullptr;
    }
    if (fcntl(terminal->master, F_SETFD, FD_CLOEXEC) == -1 ||
        fcntl(terminal->master, F_SETFL, O_NONBLOCK) == -1) {
        StopTerminal(terminal);
        return nullptr;
    }
    return terminal;
}

extern "C" __attribute__((visibility("default"))) void* OsmiumPosix_OpenTerminal() {
    return OpenTerminal(false);
}

extern "C" __attribute__((visibility("default"))) void* OsmiumPosix_OpenAdminTerminal() {
    return access("/usr/bin/sudo", X_OK) == 0 ? OpenTerminal(false, true) : nullptr;
}

extern "C" __attribute__((visibility("default"))) int32_t OsmiumPosix_GitAvailable() {
    return access("/bin/bash", X_OK) == 0 && (access("/usr/bin/git", X_OK) == 0 ||
        access("/opt/homebrew/bin/git", X_OK) == 0 || access("/usr/local/bin/git", X_OK) == 0);
}

extern "C" __attribute__((visibility("default"))) void* OsmiumPosix_OpenGitTerminal() {
    return OsmiumPosix_GitAvailable() ? OpenTerminal(true) : nullptr;
}

extern "C" __attribute__((visibility("default"))) int32_t OsmiumPosix_ReadTerminal(void* opaque, uint8_t* data, int32_t capacity) {
    if (!opaque || !data || capacity <= 0) return -1;
    const auto count = read(static_cast<Terminal*>(opaque)->master, data, static_cast<size_t>(capacity));
    if (count > 0) return static_cast<int32_t>(count);
    return count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) ? 0 : -1;
}

extern "C" __attribute__((visibility("default"))) int32_t OsmiumPosix_WriteTerminal(void* opaque, const uint8_t* data, int32_t length) {
    if (!opaque || !data || length <= 0) return -1;
    const auto count = write(static_cast<Terminal*>(opaque)->master, data, static_cast<size_t>(length));
    if (count >= 0) return static_cast<int32_t>(count);
    return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR ? 0 : -1;
}

extern "C" __attribute__((visibility("default"))) void OsmiumPosix_ResizeTerminal(void* opaque, int32_t columns, int32_t rows) {
    if (!opaque) return;
    winsize size{};
    size.ws_col = static_cast<unsigned short>(std::clamp(columns, 2, 1000));
    size.ws_row = static_cast<unsigned short>(std::clamp(rows, 2, 600));
    ioctl(static_cast<Terminal*>(opaque)->master, TIOCSWINSZ, &size);
}

extern "C" __attribute__((visibility("default"))) void OsmiumPosix_CloseTerminal(void* opaque) {
    if (opaque) StopTerminal(static_cast<Terminal*>(opaque));
}
