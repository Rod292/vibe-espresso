# Parts

Prices are what the reference build cost in October 2026, before shipping. They were paid in euros; dollars are converted at the December 2026 rate. Check them before you order.

## Reference build (tested)

| Part | Price | Why this one |
|---|---|---|
| M5Stack **M5Dial v1.1** | $42 (€39.39) | Round screen, knob, button, Wi-Fi, Bluetooth and Grove ports in one finished object |
| M5Stack **IMU Unit** MPU6886 (U095) | $9 (€8.49) | Plugs in with one cable and is small enough to tape near the pump |
| **Bookoo Themis Mini** | $139 (€129.99) | Published Bluetooth protocol, fits under a cup |
| **Shelly Plug S Gen3** | $22 (€20.99) | Measures power, answers locally, no cloud account needed |
| **Seeed reTerminal E1001** | $98 (€91.39) | 7.5" e-ink with battery, buttons and case |
| 50 cm Grove cables, two | $2 (€2.20) | The one in the box is short |
| 3M VHB double-sided tape | about $5 | The sensor must be held rigidly. Foam tape absorbs the vibration |

## Where to start

- **Cheapest useful version, about $51 (€48):** M5Dial and vibration sensor. It times the pump, but without a scale it logs no coffee by itself: you confirm each one in the app.
- **Core version, about $190 (€178):** add the scale. Automatic log, curves, stock and grind advice.
- **Full version, about $310 (€290):** add the plug and the e-ink screen.

## Alternatives

**Scale.** Only Bookoo is supported today. Any scale can be added if its Bluetooth protocol is known.
[Beanconqueror](https://beanconqueror.gitbook.io/beanconqueror/devices/compatible-devices), an open-source coffee app, already talks to
Acaia, Felicita, Decent, Eureka Precisa and others, and its code is a good reference. A scale without Bluetooth can't work.

**Plug.** It must *measure power* and answer on the local network.
- Shelly Plus, Gen2, other Gen3 or Gen4 plugs should use the same local API, but only the Plug S Gen3 is tested. Pick the model for your country's sockets.
- First-generation Shelly, or any plug running Tasmota: drivers included, untested.
- Plugs that only switch on and off, such as Philips Hue, can't be used.

**Vibration sensor.** The code expects the MPU6886. Other accelerometers need a few lines in `findImu()` and `setupImu()`.

**Screen.** Optional: the web page and the app show the same things. The firmware is drawn for the E1001 (800×480, black and white).
Any spare phone or tablet showing `http://espresso-hub.local` does the job for free.

**Hub.** The firmware is written for the M5Dial: another ESP32 board would need a new display and input layer.

## Your machine and grinder

| You have | Expect |
|---|---|
| Single boiler, vibration pump (Lelit Anna, Gaggia Classic, Rancilio Silvia and similar) | The best case, closest to the tested one |
| Thermoblock with a vibration pump | Shots should work. The "heating" status may flicker: raise `HEATING_AFTER_S` |
| Dual boiler or heat exchanger | Shots should work. Milk can't be guessed from power: set `STEAM_DETECTION 0` |
| Rotary pump | Much quieter: tape the sensor on the pump side and calibrate. May not be enough |
| Lever machine without a pump | Not supported: nothing vibrates |
| Any grinder with numbers or clicks | Works. Describe it in the settings file |
| A grinder without marks | Add your own scale, for example a printed ring |
