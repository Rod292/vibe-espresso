// Copy this file to config_local.h, keep the lines you need and delete the others.
// Every available setting is listed in config.h.
#pragma once

// The reference build: Lelit Anna PL41TEM, DF64 Gen 2, Bookoo Themis Mini, Shelly Plug S Gen3.
#define MACHINE_NAME "Lelit Anna"
#define MACHINE_DETAILS "Lelit Anna PL41TEM, single boiler, PID, vibration pump, steam wand"
#define GRINDER_NAME "DF64"
#define GRINDER_MIN 0.0f
#define GRINDER_MAX 30.0f
#define GRINDER_STEP 0.5f
#define GRINDER_START 15.0f

// Only if you have a smart plug: remove the "//" and put its name or IP address.
// #define PLUG_DRIVER PLUG_SHELLY_GEN2
// #define PLUG_HOST "shellyplugsg3-xxxxxxxxxxxx"

#define TIMEZONE "GMT0BST,M3.5.0/1,M10.5.0"
#define WEATHER_CITY "LONDON"
#define WEATHER_LATITUDE "51.51"
#define WEATHER_LONGITUDE "-0.13"

// Another grinder? Two examples of how to describe one:
//
// A hand grinder counted in clicks, used between 60 and 130 for espresso:
//   #define GRINDER_NAME "Hand grinder"
//   #define GRINDER_MIN 60.0f
//   #define GRINDER_MAX 130.0f
//   #define GRINDER_STEP 1.0f
//   #define GRINDER_NUDGE 2.0f
//   #define GRINDER_START 95.0f
//   #define GRINDER_DECIMALS 0
//
// A grinder whose numbers go up as the grind gets finer:
//   #define GRINDER_LOWER_IS_FINER 0
