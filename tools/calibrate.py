#!/usr/bin/env python3
"""Measures your machine through the hub and suggests settings for it.

    python3 tools/calibrate.py                          # http://espresso-hub.local
    python3 tools/calibrate.py --hub 192.168.x.x

Three short recordings: machine on with the pump off, pump running, then (with a smart plug) steaming.
It only reads the hub and changes nothing: the settings to use are printed at the end.
Needs nothing but Python 3.
"""
import argparse
import csv
import json
import statistics
import time
import urllib.error
import urllib.request
from pathlib import Path


def get(url):
    with urllib.request.urlopen(url, timeout=6) as reply:
        return json.load(reply)


def record(hub, seconds, rows, label):
    """Vibration every 100 ms, power about twice a second."""
    try:
        since = get(f"http://{hub}:8080/vib")["now"]
    except (OSError, ValueError) as error:
        raise SystemExit(f"Can't reach the hub at {hub}: {error}")
    vibration, power, end, failures = [], [], time.monotonic() + seconds, 0
    while time.monotonic() < end:
        try:
            for ms, rms, _ in get(f"http://{hub}:8080/vib?since={since}")["rows"]:
                since = max(since, ms)
                vibration.append(rms)
                rows.append((label, ms, "vibration_mg", rms))
            live = get(f"http://{hub}/api/state")["live"]
            if live.get("power_w") is not None:
                power.append(live["power_w"])
                rows.append((label, since, "power_w", live["power_w"]))
            failures = 0
        except (OSError, ValueError) as error:
            failures += 1
            if failures > 5:
                raise SystemExit(f"Lost the hub: {error}")
        print(f"\r  {max(0, end - time.monotonic()):4.0f} s left", end="", flush=True)
        time.sleep(0.4)
    print("\r  done.       ")
    return vibration, power


def percentile(values, share):
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(share * len(ordered)))]


def threshold(idle, pump):
    """Between the loudest background and the quietest pump. None when the two overlap."""
    loud, quiet = percentile(idle, 0.99), percentile(pump, 0.05)
    if quiet < loud * 1.3:
        return None
    return round((loud * quiet) ** 0.5)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--hub", default="espresso-hub.local", help="address of the hub")
    parser.add_argument("--seconds", type=int, default=20, help="length of each recording")
    parser.add_argument("--save", type=Path, help="also write the raw readings to this CSV file")
    args = parser.parse_args()
    rows = []

    input("1/3  Machine ON and warm, pump OFF. Leave everything still, then press Enter.")
    idle, idle_power = record(args.hub, args.seconds, rows, "idle")
    input("2/3  Put a cup under the group, start the pump with a real puck (or a blind basket),\n"
          "     wait 5 seconds, then press Enter and keep it running.")
    pump, pump_power = record(args.hub, args.seconds, rows, "pump")
    steam_power = []
    if idle_power and input("3/3  Steam wand open and heating at full power? Press Enter, or type n to skip. ").strip().lower() != "n":
        _, steam_power = record(args.hub, args.seconds, rows, "steam")

    print("\nMeasured")
    if idle and pump:
        print(f"  vibration, pump off     {statistics.median(idle):6.0f} mg   (99% below {percentile(idle, 0.99):.0f})")
        print(f"  vibration, pump on      {statistics.median(pump):6.0f} mg   (95% above {percentile(pump, 0.05):.0f})")
    for name, values in (("on, pump off", idle_power), ("pump", pump_power), ("steam", steam_power)):
        if values:
            print(f"  power, {name:16s} {statistics.median(values):6.0f} W    ({min(values):.0f} to {max(values):.0f})")

    print("\nSuggested")
    if not idle or not pump:
        print("  No vibration reading: check that the accelerometer is plugged into port A.")
    else:
        value = threshold(idle, pump)
        if value is None:
            print("  Pump and background look alike: move the sensor closer to the pump, tape it firmly, and try again.")
        else:
            print(f"  #define PUMP_THRESHOLD_MG {value}.0f        (firmware/config_local.h)")
            print(f"  or, without flashing:  curl -d '{{\"threshold\":{value}}}' http://{args.hub}/api/settings")
    if steam_power:
        print(f"  #define POWER_STEAM_W {0.9 * percentile(steam_power, 0.2):.0f}.0f")
        print("  Heating up must stay below that figure most of the time, or every coffee will look like a latte.")

    if args.save:
        with args.save.open("w", newline="") as file:
            csv.writer(file).writerows([("step", "hub_ms", "reading", "value"), *rows])
        print(f"\nRaw readings written to {args.save}")


if __name__ == "__main__":
    main()
