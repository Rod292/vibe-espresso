# Vibe Espresso

**Turn an ordinary espresso machine into a connected one, without opening it.**

![A shot being timed, weighed and judged](docs/media/hero.gif)

A small round hub sits next to the machine and listens. It feels the pump, reads the scale, watches the smart plug, and then:

- **times and weighs every shot** on its own, and keeps the full curve;
- **tells you when to stop** the pump, a little early, because coffee keeps dripping;
- **tells you how to change the grind**, in the marks of your own grinder;
- **remembers each bag**: grind, recipe, what's left, cost per cup;
- **guesses when you steamed milk**, from the power the machine draws;
- shows it all on an **e-ink screen**, a **web page** and an **iPhone app**.

It never controls the machine. You still grind, tamp and stop the pump yourself.

| The hub | The e-ink screen | The app |
|---|---|---|
| ![Hub](docs/media/hub.jpg) | ![E-ink screen](docs/media/screen.jpg) | ![App](docs/media/app.png) |

*Real screens and real measurements. The hub picture and the orange curve are 3D renders.*

## How it fits together

```
vibration sensor (taped on the machine) ──┐
Bluetooth scale (under the cup) ──────────┼──► hub: M5Dial ──► web page, e-ink screen, iPhone app
smart plug (measures power) ──────────────┘    stores everything, no computer or cloud needed
```

## What you need

This is what the reference build uses, with the prices paid in October 2026, before shipping.

| Part | Price | Needed? |
|---|---|---|
| M5Stack M5Dial v1.1 (the hub) | $42 (€39.39) | **Yes** |
| M5Stack IMU Unit, MPU6886, U095 (vibration) | $9 (€8.49) | **Yes** |
| Bookoo Themis Mini (Bluetooth scale) | $139 (€129.99) | For weight, stock and grind advice |
| Shelly Plug S Gen3 (power) | $22 (€20.99) | For heating, on/off and milk detection |
| Seeed reTerminal E1001 (7.5" e-ink) | $98 (€91.39) | Optional, purely for comfort |

All five: about $310 (€290.25). The first three are enough for the core: about $190 (€177.87). I paid in euros in October 2026, before shipping; dollars are converted at the December 2026 rate, so check your local price. Add a 50 cm Grove cable and strong double-sided tape.
Alternatives and advice: [docs/PARTS.md](docs/PARTS.md).

## Will it work with my machine?

Probably, if it has a pump you can hear. Everything specific to a machine, a grinder or an accessory is in one file,
[`firmware/config.h`](firmware/config.h), and [`tools/calibrate.py`](tools/calibrate.py) measures your machine and suggests the values.

What has really been tested is one setup: **Lelit Anna PL41TEM, DF64 Gen 2, Bookoo Themis Mini, Shelly Plug S Gen3**.
Everything else is designed for but untested. See [docs/ADAPTING.md](docs/ADAPTING.md).

> **Status.** The original has been running on a real coffee corner since November 2026. This repository is its generalised
> version: it compiles, and the detection and advice are tested in simulation, but this exact version has not
> been flashed to a real hub yet. Please report what you find.

## Get started

1. [Build it](docs/BUILD.md): parts, flashing, mounting, first coffee. No soldering.
2. [Adapt it](docs/ADAPTING.md): your machine, grinder, scale and plug.
3. [How it works](docs/HOW_IT_WORKS.md): detection rules, grind advice, API.
4. [The iPhone app](app/README.md): optional, you build it yourself with Xcode.

## Safety and privacy

- **Never open the machine for this.** Nothing here needs it: sensor taped outside, plug between the wall and the machine.
- **Check the plug's rating** against the label of your machine. Many machines draw more than small plugs allow. When in doubt, build without the plug.
- Keep the electronics away from steam, splashes and hot surfaces.
- **Don't expose the hub to the Internet.** On your home network anyone can use its API: there is no password.
- Your coffee data stays on the hub and on your phone. The e-ink screen asks Open-Meteo for the weather of the city you set, and the hub's web page loads its fonts from Google.
- The app's assistant is off until you add your own Claude API key. It then sends your question, your bags and recent shots, and any photo you attach, to Anthropic.

## Licence

[GPL-3.0](LICENSE). Use it, change it, share it; if you distribute a modified version, share its source too.
The e-ink firmware has to be GPL-3.0, because it uses [GxEPD2](https://github.com/ZinggJM/GxEPD2). The rest follows for simplicity. The fonts are under the [SIL Open Font License](tools/fonts/OFL.txt).

Not affiliated with Lelit, DF64, Bookoo, Shelly, M5Stack, Seeed or Anthropic. Their names only say what was used.
