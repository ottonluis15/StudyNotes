#pragma once
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <mutex>

namespace study_pen {
using Clock = std::chrono::steady_clock;
struct Sample { double x, y; uint32_t axes; Clock::time_point time; };
static std::array<Sample, 128> history{};
static size_t cursor = 0;
static std::mutex guard;

inline int limited(int value, int min, int max) {
  return value < min ? min : (value > max ? max : value);
}
// A pressão desconhecida usa 1024. Os ângulos dos eixos são graus entre -90 e 90.
inline void record(double x, double y, int pressure, int tilt_x, int tilt_y, bool eraser) {
  uint32_t axes = static_cast<uint32_t>(limited(pressure, 0, 1024))
      | (static_cast<uint32_t>(limited(tilt_x, -90, 90) + 90) << 11)
      | (static_cast<uint32_t>(limited(tilt_y, -90, 90) + 90) << 19)
      | (eraser ? (1u << 27) : 0);
  std::lock_guard<std::mutex> lock(guard);
  history[cursor++ % history.size()] = {x,y,axes,Clock::now()};
}
}  // namespace study_pen

#ifdef _WIN32
#define STUDY_EXPORT __declspec(dllexport)
#else
#define STUDY_EXPORT __attribute__((visibility("default"), used))
#endif
extern "C" STUDY_EXPORT int32_t study_pen_axes(double x, double y) {
  using namespace study_pen;
  std::lock_guard<std::mutex> lock(guard);
  const auto now = Clock::now();
  for (size_t n = 0; n < history.size(); ++n) {
    const auto& s = history[(cursor - 1 - n) % history.size()];
    if (now - s.time > std::chrono::milliseconds(200)) break;
    if (std::abs(x - s.x) <= 1.5 && std::abs(y - s.y) <= 1.5)
      return static_cast<int32_t>(s.axes);
  }
  return -1;
}
