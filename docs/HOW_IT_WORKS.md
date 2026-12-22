# How it works

## Detecting a shot

The accelerometer is read 1,000 times a second. Every 100 ms the hub computes how strongly it shakes, without gravity.

| Event | Rule |
|---|---|
| Start | One second of pump. The timer is backdated to the first vibration |
| End | 1.5 s of silence, then the drips are counted for up to 4 s |
| A coffee | At least 12 s of pump **and** 5 g in the cup |
| Shorter | A purge or a rinse: kept for calibration, no beans deducted |
| Long, but not weighed | Listed "to review". Nothing is deducted until you confirm |
| Machine off, says the plug | The pump can't be running: someone bumped the sensor |

The yield is the sum of small changes in weight. A jump of 1.5 g or more between two readings is a cup or a tare, and is ignored, so you can tare whenever you like.

Measured on the reference machine:

| Situation | Vibration |
|---|---|
| Off | 3 mg |
| On, pump off | up to 39 mg |
| Pulling a shot | 65 to 80 mg |
| Plain hot water | 100 to 137 mg |

The pump shakes *more* with plain water than through coffee. The hub records it but doesn't use it yet to tell the two apart.

## When to stop

Coffee keeps flowing after the pump stops. The hub aims below the target by 1.5 s of the current flow, 4 g at most, and turns red.
It is a hint: the hub never drives the pump.

## Grind advice

The target is 25 to 30 s for twice the dose, unless the bag has its own. Within 2 s of it, keep the setting. Beyond:

| Gap beyond the tolerance | Change | On a DF64 |
|---|---|---|
| up to 3 s | 1 nudge | 0.5 |
| up to 6 s | 2 | 1 |
| up to 9 s | 4 | 2 |
| up to 12 s | 6 | 3 |
| more | 8 | 4 |

- No advice when the yield is more than 20% off, or when the weight was interrupted: the time means nothing then.
- If this setting already gave a good shot, the change is limited to 1 nudge, or 2 for a large gap.
- After three consistent pairs of shots, the hub knows how much *this bag* reacts, and can make the step smaller. Never larger.

These steps are a starting point, not a science. Your taste wins.

## Milk

On a single boiler, steaming means full power for a long time. More than 850 W for 45 s, within 6 minutes of a shot: the hub calls it a latte and shows a
QR code that opens the app to photograph it. If several cups are waiting, it asks which one. You can correct any drink in the history.

## API

Local network, JSON, no password. A browser may only send changes from the hub's own page.

| Request | Purpose |
|---|---|
| `GET /api/state` | Everything live: machine, sensors, current bag, bags, last shot, grinder settings |
| `GET /api/shots`, `?all=1` | The log, one object per shot. `w` is the weight every second, in tenths of a gram |
| `GET /api/shot?i=0` | One shot, most recent first |
| `POST /api/cafes` | Create a bag, or edit it with an `id` |
| `POST /api/cafes/delete?id=` | Delete a bag |
| `POST /api/select?coffee=next&drink=next` | Change coffee (`next`, `prev`) or drink |
| `POST /api/settings` | `threshold` (mg), `lang`, `drink`, `rotation` (0 to 3), `screen_awake` |
| `POST /api/shots/drink?t=&drink=` | Correct the drink of a shot |
| `POST /api/shots/confirm?t=` | Count a cycle that wasn't weighed |
| `POST /api/shots/delete?t=` | Remove a shot and give the dose back |
| `GET :8080/vib?since=` | Raw vibration, one row per 100 ms |

Log lines with `"k":"skip"` are cycles that didn't count, with the reason: `too_short`, `no_scale` or `low_weight`. `"k":"milk"` marks shot `ref` as a milk drink.

## Backups

The app keeps a backup of the last seven days it was used, and exports it. `tools/restore_hub.py` turns one into a data image for a new hub.
