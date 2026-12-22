# Build guide

No soldering, and nothing to open. You need a computer with Python 3.10 or later, a USB-C data cable, and a 2.4 GHz Wi-Fi network.

## 1. Get the code

```sh
git clone <this repository> vibe-espresso
cd vibe-espresso
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
```

## 2. Describe your setup

```sh
cp firmware/config_local.example.h firmware/config_local.h
```

Open `firmware/config_local.h` and change the machine, the grinder, the plug address, the time zone and the city.
Don't know something yet, or don't have a part? Delete the line, and the default from `config.h` applies. Git ignores this file.

To find the plug's address, open its page in the Shelly app under device information. Give it a fixed address in your router if you can.

## 3. Install the hub

Plug the M5Dial into the computer.

```sh
cd firmware/hub
pio run                 # the first build downloads the tools and takes a few minutes
pio run -t upload
```

If the port isn't found, try another cable (many only charge), then put the M5Dial in download mode as described in
[M5Stack's documentation](https://docs.m5stack.com/en/core/M5Dial) and upload again.

> The first build creates a random password for wireless updates in `~/.config/espresso-hub/`. Keep that folder:
> without it you need USB again. Never share it, nor a compiled `.bin`, which contains it.

Then set up the Wi-Fi: the hub shows the name of a network, **Espresso-Hub**. Join it with your phone and give it your home Wi-Fi.
The page is then at **http://espresso-hub.local**. That setup network has no password, so do this at home and right away.

## 4. Mount the sensor

1. Plug the accelerometer into the red Grove port (port A) of the M5Dial.
2. Tape it outside the machine, on a rigid metal panel, as close to the pump as you can and away from hot parts and steam.
3. Press hard. A loose sensor sees nothing.

## 5. Plug and scale

- Put the smart plug between the wall and the machine, after checking its rating against the machine's label.
- Turn the scale on. The hub finds it within seconds. A scale accepts a single Bluetooth connection: close its own app first.

## 6. Calibrate

```sh
python3 tools/calibrate.py       # from the root of the repository
```

It takes about two minutes, changes nothing, and prints the threshold to use along with the command that sets it.
On the reference machine: 3 mg at rest, up to 39 mg when on, 65 to 80 mg during a shot. The threshold there is 50.

## 7. First coffee

1. Add your bag on the web page or in the app.
2. Turn the knob to match the setting of your grinder.
3. Put the cup on the scale, tare, and pull a shot of at least 12 seconds.
4. Read the verdict on the hub. A press closes it. A long press changes coffee.

## 8. The e-ink screen (optional)

```sh
cd firmware/screen
pio run -t upload
```

Set its Wi-Fi the same way, through **Espresso-Screen**. This replaces the original SenseCraft firmware; Seeed's
[web tool](https://sensecraft-hmi-docs.seeed.cc/en/guides/getting_started/#firmware-update) puts it back.

Buttons: the arrows change coffee, green changes drink, and holding green shows the details of the bag.
When the machine is off, the screen shows the weather, sleeps, and looks at the hub every five minutes.

## Updating without a cable

```sh
pio run -e ota -t upload
```

For the screen, wake it first, then let it sleep again afterwards:

```sh
curl -d '{"screen_awake":true}' http://espresso-hub.local/api/settings
```

## When something is off

| Symptom | Try |
|---|---|
| `espresso-hub.local` doesn't open | Use the address shown on the hub when it has no coffee, or in your router. Set `HUB_FALLBACK_IP` for the screen |
| "No plug" | Check `PLUG_HOST`. Open `http://<plug address>/rpc/Switch.GetStatus?id=0` in a browser: you should see `apower` |
| "No scale" | Close the scale's own app, turn the scale off and on |
| Shots start by themselves | Threshold too low: calibrate again |
| Shots are never detected | Threshold too high, or sensor badly taped |
| Coffees are listed "to review" | The pump ran 12 s but the scale saw less than 5 g. Confirm the shot in the app |
| Hot water is logged as a coffee | It can happen if you draw it onto the scale. Delete it in the app |
