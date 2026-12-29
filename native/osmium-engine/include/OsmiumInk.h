#pragma once

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

namespace osmium::ink {
constexpr size_t Header = 16;
constexpr size_t MaxLines = 64;
constexpr size_t MaxPoints = 192;
constexpr std::array<uint32_t, 8> Palette = {
    0xff465b, 0xff922b, 0xffda45, 0x23cc85, 0x30c9f3, 0x4385ff, 0xa578ff, 0xffffff
};

inline bool Envelope(const uint8_t* p, size_t n) {
    return p && n >= 4 && p[0] == 0xf7 && p[1] == 'I' && p[2] == 'N' && p[3] == 1;
}
inline uint16_t Word(const uint8_t* p) {
    return static_cast<uint16_t>(p[0] | (p[1] << 8));
}
inline uint32_t Revision(const uint8_t* p) {
    return Word(p + 4) | (static_cast<uint32_t>(Word(p + 6)) << 16);
}
inline bool Valid(const uint8_t* p, size_t n) {
    if (!Envelope(p, n) || n < Header || n > Header + 4 * MaxPoints || n % 4 ||
        !Revision(p) || p[13] || p[14] || p[15]) return false;
    if (!p[8]) return n == Header && !p[9] && !p[10] && !p[11] && !p[12];
    return p[8] <= MaxLines && p[9] < p[8] && p[10] >= 1 && p[10] <= 6 &&
           p[11] < Palette.size() && p[12] >= 1 && p[12] <= 16 &&
           n > Header && (p[10] <= 3 || n == Header + 8);
}

struct Point { float x, y; };
struct Stroke {
    uint8_t tool, color, width;
    std::vector<Point> points;
};
struct Frame {
    std::array<std::shared_ptr<const Stroke>, MaxLines> lines{};
    size_t count = 0;
};

class Canvas {
    using Clock = std::chrono::steady_clock;
    std::mutex mutex;
    Frame current;
    Clock::time_point received{}, bucket{};
    unsigned packets = 0;
    uint32_t last = 0;
    bool changed = false;

public:
    bool Put(const uint8_t* p, size_t n, Clock::time_point now = Clock::now()) {
        if (!Valid(p, n)) return false;
        const auto revision = Revision(p);
        std::lock_guard lock(mutex);
        if (last && (static_cast<int32_t>(revision - last) < 0 ||
            (revision == last && current.count != p[8]))) return false;
        if (now - bucket >= std::chrono::seconds(1)) {
            bucket = now;
            packets = 0;
        }
        if (packets >= 128 && p[8]) return false;
        if (packets < 128) ++packets;
        if (current.count != p[8]) changed = true;
        if (current.count > p[8]) {
            for (size_t i = p[8]; i < current.count; ++i) current.lines[i].reset();
        }
        current.count = p[8];
        received = now;
        last = revision;
        if (current.count) {
            auto& previous = current.lines[p[9]];
            const size_t size = (n - Header) / 4;
            if (previous && previous->tool == p[10] && previous->color == p[11] && previous->width == p[12] &&
                previous->points.size() == size) {
                bool same = true;
                for (size_t i = 0; i < size; ++i) {
                    const auto* a = p + Header + i * 4;
                    if (previous->points[i].x != Word(a) || previous->points[i].y != Word(a + 2)) {
                        same = false;
                        break;
                    }
                }
                if (same && !changed) return true;
            }
            auto stroke = std::make_shared<Stroke>();
            stroke->tool = p[10];
            stroke->color = p[11];
            stroke->width = p[12];
            stroke->points.reserve(size);
            for (size_t i = Header; i < n; i += 4)
                stroke->points.push_back({static_cast<float>(Word(p + i)), static_cast<float>(Word(p + i + 2))});
            previous = std::move(stroke);
        }
        changed = true;
        return true;
    }

    bool Read(Frame& next, Clock::time_point now = Clock::now()) {
        std::lock_guard lock(mutex);
        if (current.count && now - received >= std::chrono::seconds(8)) {
            current = {};
            changed = true;
        }
        if (!changed) return false;
        next = current;
        changed = false;
        return true;
    }

    void Clear() {
        std::lock_guard lock(mutex);
        if (current.count) {
            current = {};
            changed = true;
        }
    }
};

template<class Draw>
void Paint(const Frame& frame, float width, float height, Draw draw) {
    const float scale = std::max(0.4f, std::min(width, height) / 900.f);
    std::vector<Point> path;
    path.reserve(MaxPoints + 1);
    for (size_t i = 0; i < frame.count; ++i) {
        if (!frame.lines[i]) continue;
        const auto& stroke = *frame.lines[i];
        const auto color = Palette[stroke.color];
        const float size = stroke.width * scale;
        path.clear();
        for (const auto& p : stroke.points)
            path.push_back({p.x * width / 65535.f, p.y * height / 65535.f});
        const auto a = path.front(), b = path.back();
        if (path.size() == 1 || (a.x == b.x && a.y == b.y && path.size() == 2))
            path.push_back({b.x + .1f, b.y + .1f});
        if (stroke.tool == 4) {
            const float angle = std::atan2(b.y - a.y, b.x - a.x);
            const float tip = std::min(std::hypot(b.x - a.x, b.y - a.y) * .55f, size * 3 + 10 * scale);
            for (float sign : {-1.f, 1.f}) {
                const float theta = angle + sign * .58f;
                path.push_back({b.x - tip * std::cos(theta), b.y - tip * std::sin(theta)});
                path.push_back(b);
            }
        } else if (stroke.tool == 5) {
            path = {a, {b.x, a.y}, b, {a.x, b.y}, a};
        } else if (stroke.tool == 6) {
            path.clear();
            for (int k = 0; k <= 64; ++k) {
                float angle = k * .09817477f;
                path.push_back({(a.x + b.x + (b.x - a.x) * std::cos(angle)) / 2.f,
                                (a.y + b.y + (b.y - a.y) * std::sin(angle)) / 2.f});
            }
        }
        if (stroke.tool == 2) {
            draw(path, color, 96, size * 3.6f);
            draw(path, color, 54, size * 2.1f);
        } else if (stroke.tool == 3) {
            draw(path, color, 145, size * 1.7f);
            for (size_t k = 0; k < path.size(); ++k) {
                path[k].x += size * (static_cast<int>((17*k+3)%11)-5) / 8.f;
                path[k].y += size * (static_cast<int>((13*k+7)%9)-4) / 8.f;
            }
            draw(path, color, 175, std::max(.8f, size * .57f));
        } else draw(path, color, 255, size);
    }
}
}
