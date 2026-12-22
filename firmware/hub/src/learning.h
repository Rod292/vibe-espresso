#pragma once
#include <ArduinoJson.h>
#include "grinder.h"
#include <algorithm>
#include <cmath>

// Statistics derived from the log, rebuilt at startup or after a correction.
// A change of recipe or a week without a shot starts a new series.
struct GrindModel {
  uint32_t last = 0;
  float dose = 0, target = 0, duration = 0, grind = 0, seconds = 0, weight = 0;
  float slopes[6] = {};
  int count = 0;
  bool matches(float d, float y, float s) const {
    return fabsf(dose - d) < 0.05f && fabsf(target - y) < 0.05f && fabsf(duration - s) < 0.05f;
  }
  bool recent(uint32_t now) const {
    return last > 1700000000U && now >= last && now - last <= 7 * 86400U;
  }
  void observe(JsonObjectConst r) {
    if (!r["k"].isNull() || (r["manual"] | false) || (r["partial"] | false)) return;
    uint32_t t = r["t"] | 0U;
    float d = r["d"] | 0.f, y = r["y"] | 0.f, goal = r["target_y"] | (2 * d);
    float s = r["s"] | 0.f, g = r["g"].is<float>() ? grindToUnits(r["g"]) : -1.f, targetS = r["target_s"] | 0.f;
    if (t <= 1700000000U || g < 0 || g > GRIND_UNITS_MAX + 0.01f || d <= 0 || goal < 5 ||
        s < 12 || s > 60 || fabsf(y - goal) > goal * 0.1f) return;
    if (!recent(t) || !matches(d, goal, targetS)) count = 0;
    else if (t == last) return;
    else if (fabsf(g - grind) >= 0.5f && fabsf(g - grind) <= 3.f &&
             fabsf(y - weight) <= 1.5f && t - last <= 48 * 3600U) {
      // Coarser => shorter time. An opposite or absurd slope must
      // suspend the learned advice rather than keep an old confidence.
      float slope = (seconds - s) / (g - grind);
      if (slope >= 1 && slope <= 12) {
        if (count == 6) {
          for (int i = 1; i < count; ++i) slopes[i-1] = slopes[i];
          count--;
        }
        slopes[count++] = slope;
      } else count = 0;
    }
    dose = d; target = goal; duration = targetS;
    last = t; grind = g; weight = y; seconds = s;
  }
  float sensitivity() const {
    if (count < 3) return 0;
    float sample[6];
    std::copy(slopes, slopes + count, sample);
    std::sort(sample, sample + count);
    float median = (sample[count / 2] + sample[(count - 1) / 2]) * 0.5f;
    int consistent = 0;
    for (int i = 0; i < count; i++) if (fabsf(sample[i] - median) <= median * 0.35f) consistent++;
    return consistent * 4 >= 3 * count ? median : 0;
  }
};
