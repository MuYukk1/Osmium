#pragma once
#include "OsmiumInk.h"
#include "OsmiumCommon.h"
#include <thread>

namespace osmium::ink {
class HostInk {
    Canvas canvas;
    std::mutex gate;
    RECT placement{};
    std::thread worker;
    HANDLE signal{};
    bool stop = false;

    void Loop();

public:
    ~HostInk();
    void Receive(const uint8_t* bytes, size_t length, RECT rect);
    void Clear();
};
}
