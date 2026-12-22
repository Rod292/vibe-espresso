#pragma once
#include "../../config.h"
#include <ArduinoJson.h>
#include <cmath>

// A smart plug that measures power. The hub only ever reads it: it never switches your machine.
// To support another plug, add its path and where to find the watts, then a PLUG_xxx number in config.h.
struct PlugDriver {
  const char* path;                          // HTTP GET on the plug
  float (*watts)(JsonDocument& reply);       // NAN when the reply isn't usable
};

static inline float shellyGen2Watts(JsonDocument& r) { return r["apower"] | NAN; }
static inline float shellyGen1Watts(JsonDocument& r) { return r["power"] | NAN; }
static inline float tasmotaWatts(JsonDocument& r) { return r["StatusSNS"]["ENERGY"]["Power"] | NAN; }

static const PlugDriver PLUG_SHELLY2 = {"/rpc/Switch.GetStatus?id=0", shellyGen2Watts};
static const PlugDriver PLUG_SHELLY1 = {"/meter/0", shellyGen1Watts};
static const PlugDriver PLUG_TASMOTA8 = {"/cm?cmnd=Status%208", tasmotaWatts};

#if PLUG_DRIVER == PLUG_SHELLY_GEN1
static const PlugDriver& PLUG = PLUG_SHELLY1;
#elif PLUG_DRIVER == PLUG_TASMOTA
static const PlugDriver& PLUG = PLUG_TASMOTA8;
#elif PLUG_DRIVER == PLUG_SHELLY_GEN2 || PLUG_DRIVER == PLUG_NONE
static const PlugDriver& PLUG = PLUG_SHELLY2;
#else
#error "Unknown PLUG_DRIVER, see config.h"
#endif

// With no plug, the hub guesses from the pump and the knob whether you are making coffee.
static constexpr bool HAS_PLUG = PLUG_DRIVER != PLUG_NONE && sizeof(PLUG_HOST) > 1;
