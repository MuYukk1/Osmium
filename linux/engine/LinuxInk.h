#pragma once
#include "OsmiumInk.h"
#include "LinuxDesktop.h"

namespace osmium::linux_desktop {
class LinuxInk {
    struct View;
    std::shared_ptr<View> surface;
public:
    LinuxInk();
    ~LinuxInk();
    void Receive(const uint8_t* bytes, size_t n, const DisplayInfo& screen);
};
}
