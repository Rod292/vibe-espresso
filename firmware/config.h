// Every setting that depends on your machine, grinder, accessories or kitchen lives here.
//
// Don't edit this file: copy config_local.example.h to config_local.h and override what you need.
// config_local.h is ignored by git, so your addresses never end up in a commit.
#pragma once

// Accessory drivers. See docs/ADAPTING.md to add one.
#define SCALE_NONE 0
#define SCALE_BOOKOO 1         // Bookoo Themis / Themis Mini. Tested.
#define PLUG_NONE 0
#define PLUG_SHELLY_GEN2 1     // Tested on a Plug S Gen3. Should suit Shelly Plus, Gen2 and Gen4 plugs.
#define PLUG_SHELLY_GEN1 2     // First-generation Shelly Plug / Plug S. Untested.
#define PLUG_TASMOTA 3         // Any plug running Tasmota with energy monitoring. Untested.

#if !defined(IGNORE_LOCAL_CONFIG) && __has_include("config_local.h")
#include "config_local.h"
#endif

// ---------- Names ----------

#ifndef HUB_HOSTNAME
#define HUB_HOSTNAME "espresso-hub"            // the page is then http://espresso-hub.local
#endif
#ifndef SCREEN_HOSTNAME
#define SCREEN_HOSTNAME "espresso-screen"
#endif
#ifndef HUB_SETUP_WIFI
#define HUB_SETUP_WIFI "Espresso-Hub"          // Wi-Fi network opened for the first setup
#endif
#ifndef SCREEN_SETUP_WIFI
#define SCREEN_SETUP_WIFI "Espresso-Screen"
#endif
#ifndef DEFAULT_LANG
#define DEFAULT_LANG "en"                      // "en" or "fr", can be changed later in the app
#endif
#ifndef CURRENCY
#define CURRENCY "€"                           // shown after bag prices
#endif

// ---------- Your place ----------

#ifndef TIMEZONE                               // POSIX format, for example "EST5EDT,M3.2.0,M11.1.0"
#define TIMEZONE "GMT0BST,M3.5.0/1,M10.5.0"
#endif
// Weather on the e-ink standby screen (Open-Meteo, no account needed). Set all three together.
#if defined(WEATHER_CITY) != defined(WEATHER_LATITUDE) || defined(WEATHER_CITY) != defined(WEATHER_LONGITUDE)
#error "Set WEATHER_CITY, WEATHER_LATITUDE and WEATHER_LONGITUDE together in config_local.h"
#endif
#ifndef WEATHER_CITY
#define WEATHER_CITY "LONDON"
#define WEATHER_LATITUDE "51.51"
#define WEATHER_LONGITUDE "-0.13"
#endif

// ---------- Espresso machine ----------

#ifndef MACHINE_NAME
#define MACHINE_NAME "Espresso machine"
#endif
#ifndef MACHINE_DETAILS                        // given to the assistant, so that its advice fits your machine
#define MACHINE_DETAILS "single boiler, vibration pump, steam wand"
#endif
#ifndef PUMP_THRESHOLD_MG                      // starting value only: calibrate it, then set it from the API
#define PUMP_THRESHOLD_MG 30.0f
#endif
#ifndef POWER_ON_W                             // above this the machine is on
#define POWER_ON_W 20.0f
#endif
#ifndef POWER_OFF_AFTER_MS                     // no such pulse for this long: the machine is off
#define POWER_OFF_AFTER_MS 60000UL
#endif
#ifndef POWER_HEATING_W                        // above this for HEATING_AFTER_S: warming up
#define POWER_HEATING_W 300.0f
#endif
#ifndef HEATING_AFTER_S
#define HEATING_AFTER_S 15
#endif
#ifndef STEAM_DETECTION                        // 0 on a dual boiler, a heat exchanger or a separate frother
#define STEAM_DETECTION 1
#endif
#ifndef POWER_STEAM_W                          // above this for STEAM_AFTER_S after a shot: a milk drink
#define POWER_STEAM_W 850.0f
#endif
#ifndef STEAM_AFTER_S
#define STEAM_AFTER_S 45
#endif
#ifndef NO_PLUG_AWAKE_MS                       // without a plug: "on" for this long after the pump or the knob moved
#define NO_PLUG_AWAKE_MS 1800000UL
#endif

// ---------- Grinder ----------

#ifndef GRINDER_NAME
#define GRINDER_NAME "Grinder"
#endif
#ifndef GRINDER_MIN                            // espresso range of your dial, in the grinder's own marks or clicks
#define GRINDER_MIN 0.0f
#endif
#ifndef GRINDER_MAX
#define GRINDER_MAX 30.0f
#endif
#ifndef GRINDER_STEP                           // one notch of the hub's knob
#define GRINDER_STEP 0.5f
#endif
#ifndef GRINDER_NUDGE                          // smallest change that visibly moves the shot time (about 3 s)
#define GRINDER_NUDGE GRINDER_STEP
#endif
#ifndef GRINDER_START                          // suggested setting for a first bag
#define GRINDER_START 15.0f
#endif
#ifndef GRINDER_DECIMALS
#define GRINDER_DECIMALS 1
#endif
#ifndef GRINDER_LOWER_IS_FINER                 // 0 when a higher number grinds finer
#define GRINDER_LOWER_IS_FINER 1
#endif

// ---------- Target recipe ----------
// Default when a bag has no target of its own. The ratio is always 1:2 unless the bag says otherwise.

#ifndef TARGET_MIN_SECONDS
#define TARGET_MIN_SECONDS 25.0f
#endif
#ifndef TARGET_MAX_SECONDS
#define TARGET_MAX_SECONDS 30.0f
#endif

// ---------- Accessories ----------

#ifndef SCALE_DRIVER
#define SCALE_DRIVER SCALE_BOOKOO
#endif
#ifndef PLUG_DRIVER
#define PLUG_DRIVER PLUG_SHELLY_GEN2
#endif
#ifndef PLUG_HOST                              // IP address, or mDNS name without ".local". Empty: no plug
#define PLUG_HOST ""
#endif
#ifndef HUB_FALLBACK_IP                        // for the e-ink screen, when your router blocks mDNS
#define HUB_FALLBACK_IP ""
#endif
