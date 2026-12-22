#pragma once
#include "../../config.h"
#include <cmath>
#include <cstddef>
#include <cstdint>

// A Bluetooth scale: how to recognise it, which characteristic notifies the weight, how to read a packet.
// To support another scale, add a decoder and an entry below, then a SCALE_xxx number in config.h.
struct ScaleReading { float grams = NAN, flow = NAN; };  // flow in g/s, NAN when the scale doesn't send it

struct ScaleDriver {
  const char* namePrefix;        // start of the advertised Bluetooth name
  uint16_t service, notify;      // 16-bit UUIDs
  bool (*decode)(const uint8_t* data, size_t length, ScaleReading& out);
};

// 20 bytes: 03 0B, timer (3), unit, sign, weight × 100 (3), sign, flow × 100 (2), battery…, XOR checksum.
// https://github.com/BooKooCode/OpenSource/blob/main/bookoo_mini_scale/protocols.md
static inline bool decodeBookoo(const uint8_t* d, size_t length, ScaleReading& out) {
  if (length != 20 || d[0] != 0x03 || d[1] != 0x0B) return false;
  uint8_t checksum = 0;
  for (size_t i = 0; i < length - 1; i++) checksum ^= d[i];
  if (checksum != d[length - 1]) return false;
  float grams = ((d[7] << 16) | (d[8] << 8) | d[9]) / 100.0f;
  float flow = ((d[11] << 8) | d[12]) / 100.0f;
  out.grams = d[6] == '-' ? -grams : grams;
  out.flow = d[10] == '-' ? -flow : flow;
  return true;
}

#if SCALE_DRIVER == SCALE_BOOKOO
static const ScaleDriver SCALE = {"BOOKOO", 0x0FFE, 0xFF11, decodeBookoo};
#elif SCALE_DRIVER != SCALE_NONE
#error "Unknown SCALE_DRIVER, see config.h"
#endif

// Flow for scales that only send a weight: slope over about half a second, lightly smoothed.
struct FlowEstimate {
  float weight = NAN, flow = 0;
  uint32_t at = 0;
  float update(float grams, uint32_t now) {
    if (std::isnan(weight) || now - at > 3000) { weight = grams; at = now; flow = 0; return NAN; }
    if (now - at >= 500) {
      float slope = (grams - weight) * 1000.0f / (now - at);
      // A jump is a cup or a tare, not coffee.
      flow = std::fabs(slope) > 15 ? 0 : 0.5f * flow + 0.5f * slope;
      weight = grams;
      at = now;
    }
    return flow;
  }
};
