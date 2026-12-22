#pragma once
#include "../../config.h"
#include <algorithm>
#include <cmath>

// The advice and the learned sensitivity work in "units": half a unit is the smallest useful change,
// and a higher unit is always coarser. These helpers translate to and from the marks of your grinder.
static_assert(GRINDER_MAX > GRINDER_MIN, "GRINDER_MAX must be above GRINDER_MIN");
static_assert(GRINDER_STEP > 0 && GRINDER_NUDGE > 0, "GRINDER_STEP and GRINDER_NUDGE must be positive");
static_assert(GRINDER_START >= GRINDER_MIN && GRINDER_START <= GRINDER_MAX, "GRINDER_START must be within the range");

static constexpr float GRIND_UNITS_PER_MARK = 0.5f / GRINDER_NUDGE;
static constexpr float GRIND_UNITS_MAX = (GRINDER_MAX - GRINDER_MIN) * GRIND_UNITS_PER_MARK;

static inline float grindToUnits(float marks) {
  return (GRINDER_LOWER_IS_FINER ? marks - GRINDER_MIN : GRINDER_MAX - marks) * GRIND_UNITS_PER_MARK;
}
static inline float grindFromUnits(float units) {
  float marks = units / GRIND_UNITS_PER_MARK;
  return GRINDER_LOWER_IS_FINER ? GRINDER_MIN + marks : GRINDER_MAX - marks;
}
static inline float grindClamp(float marks) { return std::min(GRINDER_MAX, std::max(GRINDER_MIN, marks)); }

// Signed change in marks for "one nudge coarser" (verdict 1) or "one nudge finer" (verdict -1).
static inline float grindNudge(int verdict) { return verdict * (GRINDER_LOWER_IS_FINER ? GRINDER_NUDGE : -GRINDER_NUDGE); }
