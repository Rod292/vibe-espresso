# Adapting it to your setup

Everything goes in `firmware/config_local.h`, which overrides [`firmware/config.h`](../firmware/config.h). The e-ink screen, the web page and
the app ask the hub for these settings, so flashing the hub is enough for a grinder or a machine. The city and the time zone also concern the screen.

## Your grinder

```c
#define GRINDER_NAME "My grinder"
#define GRINDER_MIN 0.0f       // espresso range, in the grinder's own marks
#define GRINDER_MAX 30.0f
#define GRINDER_STEP 0.5f      // one notch of the hub's knob
#define GRINDER_NUDGE 0.5f     // smallest change that visibly moves the time
#define GRINDER_START 15.0f    // a setting that roughly works
#define GRINDER_DECIMALS 1     // 0 for clicks
#define GRINDER_LOWER_IS_FINER 1
```

`GRINDER_NUDGE` matters most: the advice is made of 1, 2, 4, 6 or 8 nudges. To find it, pull two shots with the same dose and yield, one
small step apart. It should move the time by about 3 seconds. If you see 1 second, double it.

Set it before you start logging: the hub keeps old shots in the marks they were recorded with.

## Your machine

1. Run `python3 tools/calibrate.py` for the vibration threshold and the steam power.
2. Set `MACHINE_NAME` and `MACHINE_DETAILS`. The assistant uses them, so say what matters: boiler type, PID, pump, basket.
3. Dual boiler, heat exchanger or separate milk frother: `#define STEAM_DETECTION 0`, and pick the drink with the hub's screen or the app.

What the plug sees on the reference machine, to compare with yours:

| State | Power |
|---|---|
| Ready, idle | 2 W, with pulses of 30 to 120 W every 3 to 4 s |
| Pump alone | 45 to 62 W |
| Pump and heating | bursts of 300 to 1,020 W |
| Steaming | 950 to 1,010 W, flat, for more than a minute |

If your machine stays below 20 W when idle for more than a minute, raise `POWER_OFF_AFTER_MS`, or it will look switched off.

## Without some of the parts

| Missing | Setting | What changes |
|---|---|---|
| Smart plug | `PLUG_DRIVER PLUG_NONE` | "In use" for 30 min after the pump or the knob moved. No heating status, no milk detection |
| Scale | `SCALE_DRIVER SCALE_NONE` | Pump time only. You confirm each shot in the app, with no grind advice |
| Vibration sensor | nothing to set | A rising weight starts the timer. Needs the scale, and is less precise |
| E-ink screen | nothing to set | Use the web page or the app |

## Another scale

Look at [`firmware/hub/src/scale.h`](../firmware/hub/src/scale.h). A scale is four things: the start of its Bluetooth name, a service, a
characteristic that notifies, and a function that turns a packet into grams.

1. Write `decodeMyScale()`. Leave `flow` alone if the scale doesn't send it: the hub works it out.
2. Add `#elif SCALE_DRIVER == SCALE_MINE` with its description.
3. Add `#define SCALE_MINE 2` at the top of `config.h`.
4. Add a real packet to `drivers()` in [`tests/detection.py`](../firmware/hub/tests/detection.py).

This covers scales with 16-bit identifiers that send the weight by themselves. Some need a command first, or a regular "keep alive": add it after
`subscribe()` in `bleTask()`.

## Another plug

Same idea in [`firmware/hub/src/plug.h`](../firmware/hub/src/plug.h): a path to read, and where the watts are in the JSON reply. The plug must
answer over plain HTTP on the local network.

## Another language

Texts are written side by side, `L("French", "English")`, in the firmware and in the app. Switch between the two in the app settings, or set `DEFAULT_LANG`.
To add a language, replace one of the two.

## Check your changes

```sh
cd firmware/hub && pio run && python3 tests/detection.py
```

The test runs the real detection code on your computer with simulated sensors, for three kinds of grinder.

Got it working with other gear? A pull request with your settings and what `calibrate.py` printed helps the next person.
