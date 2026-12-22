// The hub, on an M5Dial. Everything runs here, no computer needed.
// - MPU6886 accelerometer (Grove port A): vibration of the pump, at 1 kHz.
// - Bluetooth scale (scale.h) and Wi-Fi smart plug (plug.h). Both are optional and only ever read.
// - Detects shots, stores them (LittleFS) with their curve, advises on the grind, counts the stock down.
// - Knob: grind setting of the current coffee; long press: change coffee.
// - http://espresso-hub.local: the coffee page and the API (/api/state, /api/cafes, /api/shots) read by the e-ink screen.
// Without a known Wi-Fi it opens its own network, HUB_SETUP_WIFI, so that you can give it yours.

#include <M5Dial.h>
#include <ArduinoJson.h>
#include <ArduinoOTA.h>
#include "ota_local.h"
#include <ESPmDNS.h>
#include <HTTPClient.h>
#include <LittleFS.h>
#include <NimBLEDevice.h>
#include <WebServer.h>
#include <WiFi.h>
#include <WiFiManager.h>
#include <time.h>

using lgfx::GFXfont;
using lgfx::GFXglyph;
#include "../../config.h"
#include "../../shared/fonts.h"
#include "page.h"
#include "coffee.h"
#include "grinder.h"
#include "learning.h"
#include "plug.h"
#include "scale.h"
#include <map>
#include <atomic>

// ---------- Settings ----------

static constexpr float TARGET_MIN_S = TARGET_MIN_SECONDS, TARGET_MAX_S = TARGET_MAX_SECONDS, TARGET_SLACK_S = 2;
static constexpr uint32_t START_MS = 1000;        // pump running this long before the timer starts (rules out knocks)
static constexpr uint32_t PUMP_GRACE_MS = 1500;   // pump silent this long before the shot is over
static constexpr uint32_t SHOT_MIN_MS = 12000;    // shorter: a purge or a rinse, not a shot
static constexpr float SHOT_MIN_YIELD_G = 5;      // smallest gain measured in the cup
static constexpr uint32_t DRIP_MS = 4000;         // drips counted after the pump stops
static constexpr uint32_t FRESH_MS = 3000;        // beyond this a sensor is considered absent
static constexpr uint32_t ADVICE_MS = 20000;      // how long the advice stays on the hub
static constexpr uint32_t RESULT_MS = 180000;     // how long the curve stays on the e-ink screen
static constexpr uint32_t MILK_WINDOW_MS = 360000;  // steam within 6 min of a shot: a milk drink
static constexpr uint32_t QR_MS = 12 * 60 * 1000;
static constexpr uint32_t MILK_STEAM_S = STEAM_AFTER_S;      // seconds of continuous full power that reveal steaming

// Drinks on offer: displayed name, with milk or not.
struct Drink { const char* name; bool milk; };
static const Drink DRINKS[] = {{"Espresso", false}, {"Latte", true}, {"Cappuccino", true}, {"Americano", false}, {"Auto", false}};
static constexpr int DRINK_COUNT = sizeof DRINKS / sizeof DRINKS[0];

static constexpr int AUTO_DRINK = DRINK_COUNT - 1;


// 8-bit sprite (RGB332): only some greys stay neutral, the others turn green.
static constexpr uint32_t C_BLACK = 0x000000u, C_WHITE = 0xFFFFFFu, C_RED = 0xE5402Au, C_GREY = 0xB6B6AAu, C_DIM = 0x494955u;

// ---------- Live readings ----------

// Producers publish under the same lock. Only the main loop
// uses `live`, which doesn't change between two snapshots.
struct Live {
  float vib = 0;
  float weight = NAN, flow = NAN;
  uint32_t weightAt = 0;
  float power = NAN;
  uint32_t powerAt = 0;
};
static Live published, live;
static std::atomic<bool> wifiPortal{false};
static portMUX_TYPE sensorLock = portMUX_INITIALIZER_UNLOCKED;

static void snapshotSensors() {
  portENTER_CRITICAL(&sensorLock);
  live = published;
  portEXIT_CRITICAL(&sensorLock);
}

static void publishWeight(float grams, float flow, uint32_t at) {
  portENTER_CRITICAL(&sensorLock);
  published.weight = grams;
  published.flow = flow;
  published.weightAt = at;
  portEXIT_CRITICAL(&sensorLock);
}

static void publishPower(float watts, uint32_t at) {
  portENTER_CRITICAL(&sensorLock);
  published.power = watts;
  published.powerAt = at;
  portEXIT_CRITICAL(&sensorLock);
}

static bool fresh(uint32_t at) { return at && millis() - at < FRESH_MS; }

// ---------- Accelerometer ----------

static constexpr uint8_t MPU = 0x68, WHO_AM_I_MPU6886 = 0x19;
static constexpr uint32_t I2C_HZ = 400000;
static constexpr float LSB_PER_G = 8192.0f;  // ±4 g range
static bool imuFound = false;

struct Window { uint32_t ms; float rms, peak; };
static constexpr int HISTORY = 64;  // about 6 s, for tools/calibrate.py
static Window history[HISTORY];
static int historyNext = 0;
static portMUX_TYPE historyLock = portMUX_INITIALIZER_UNLOCKED;

static bool findImu() {
  static const int pins[][2] = {{13, 15}, {2, 1}, {1, 2}};  // port A, then port B both ways round
  for (auto& p : pins) {
    M5.Ex_I2C.release();
    M5.Ex_I2C.begin(I2C_NUM_0, p[0], p[1]);
    uint8_t who = 0;
    if (M5.Ex_I2C.readRegister(MPU, 0x75, &who, 1, I2C_HZ) && who == WHO_AM_I_MPU6886) return true;
  }
  return false;
}

static void setupImu() {
  auto reg = [](uint8_t r, uint8_t v) { M5.Ex_I2C.writeRegister8(MPU, r, v, I2C_HZ); };
  reg(0x6B, 0x80); delay(50);  // reset
  reg(0x6B, 0x01); delay(10);  // automatic clock, wake up
  reg(0x6C, 0x07);             // gyroscope off
  reg(0x19, 0x00);             // 1 kHz
  reg(0x1A, 0x01);
  reg(0x1C, 0x08);             // ±4 g
  reg(0x1D, 0x01);             // low-pass at about 218 Hz: keeps the 50/100 Hz of the pump
}

// 1 sample per millisecond; every 100 ms, the energy of the vibration (variance per axis, so without gravity).
static void samplerTask(void*) {
  TickType_t wake = xTaskGetTickCount();
  uint32_t windowStart = millis(), n = 0;
  double sum[3] = {}, sumSq[3] = {};
  int16_t prev[3] = {};
  float peak = 0;
  for (;;) {
    vTaskDelayUntil(&wake, 1);
    uint8_t b[6];
    if (M5.Ex_I2C.readRegister(MPU, 0x3B, b, 6, I2C_HZ)) {
      int16_t a[3];
      for (int i = 0; i < 3; i++) {
        a[i] = int16_t((b[2 * i] << 8) | b[2 * i + 1]);
        sum[i] += a[i];
        sumSq[i] += double(a[i]) * a[i];
      }
      if (n) {
        float dx = a[0] - prev[0], dy = a[1] - prev[1], dz = a[2] - prev[2];
        peak = max(peak, sqrtf(dx * dx + dy * dy + dz * dz) / LSB_PER_G * 1000.0f);
      }
      memcpy(prev, a, sizeof prev);
      n++;
    }
    uint32_t now = millis();
    if (now - windowStart < 100 || n == 0) continue;
    double var = 0;
    for (int i = 0; i < 3; i++) { double m = sum[i] / n; var += sumSq[i] / n - m * m; }
    float rms = sqrt(max(var, 0.0)) / LSB_PER_G * 1000.0f;
    portENTER_CRITICAL(&sensorLock);
    published.vib = rms;
    portEXIT_CRITICAL(&sensorLock);
    portENTER_CRITICAL(&historyLock);
    history[historyNext] = {now, rms, peak};
    historyNext = (historyNext + 1) % HISTORY;
    portEXIT_CRITICAL(&historyLock);
    n = 0; peak = 0;
    memset(sum, 0, sizeof sum); memset(sumSq, 0, sizeof sumSq);
    windowStart = now;
  }
}

// ---------- Scale (Bluetooth) ----------

#if SCALE_DRIVER != SCALE_NONE
static void onWeight(NimBLERemoteCharacteristic*, uint8_t* data, size_t length, bool) {
  static FlowEstimate estimate;
  ScaleReading reading;
  if (!SCALE.decode(data, length, reading) || !isfinite(reading.grams)) return;
  uint32_t now = millis();
  float flow = isfinite(reading.flow) ? reading.flow : estimate.update(reading.grams, now);
  publishWeight(reading.grams, flow, now);
}

static void bleTask(void*) {
  // During Wi-Fi setup, Bluetooth would disturb the setup network: wait.
  while (wifiPortal) vTaskDelay(pdMS_TO_TICKS(500));
  NimBLEDevice::init("");
  for (;;) {
    NimBLEScan* scan = NimBLEDevice::getScan();
    scan->setActiveScan(true);
    NimBLEScanResults res = scan->start(5, false);
    NimBLEAddress addr;
    bool found = false;
    for (int i = 0; i < res.getCount() && !found; i++) {
      NimBLEAdvertisedDevice dev = res.getDevice(i);
      if (String(dev.getName().c_str()).startsWith(SCALE.namePrefix)) { addr = dev.getAddress(); found = true; }
    }
    scan->clearResults();
    if (!found) { vTaskDelay(pdMS_TO_TICKS(3000)); continue; }
    NimBLEClient* client = NimBLEDevice::createClient();
    if (client->connect(addr)) {
      NimBLERemoteService* svc = client->getService(NimBLEUUID(SCALE.service));
      NimBLERemoteCharacteristic* chr = svc ? svc->getCharacteristic(NimBLEUUID(SCALE.notify)) : nullptr;
      if (chr && chr->canNotify() && chr->subscribe(true, onWeight)) {
        while (client->isConnected()) vTaskDelay(pdMS_TO_TICKS(500));
      }
      client->disconnect();
    }
    NimBLEDevice::deleteClient(client);
    publishWeight(NAN, NAN, 0);
    vTaskDelay(pdMS_TO_TICKS(2000));
  }
}
#endif

// ---------- Plug (Wi-Fi) ----------

static bool findPlug(IPAddress& ip) {  // PLUG_HOST: an address, or a name to look up
  IPAddress found;
  if (!found.fromString(PLUG_HOST)) found = MDNS.queryHost(PLUG_HOST, 2000);
  if (found == IPAddress()) return false;
  ip = found;
  return true;
}

static void plugTask(void*) {
  while (WiFi.status() != WL_CONNECTED) vTaskDelay(pdMS_TO_TICKS(500));
  vTaskDelay(pdMS_TO_TICKS(2000));  // let mDNS start
  IPAddress ip;
  while (!findPlug(ip)) vTaskDelay(pdMS_TO_TICKS(10000));
  int failures = 0;
  for (;;) {
    HTTPClient http;
    http.setConnectTimeout(800);
    http.setTimeout(800);
    JsonDocument doc;
    float watts = NAN;
    if (http.begin("http://" + ip.toString() + PLUG.path) && http.GET() == 200 &&
        !deserializeJson(doc, http.getString())) watts = PLUG.watts(doc);
    http.end();
    if (isfinite(watts)) {
      publishPower(watts, millis());
      failures = 0;
    } else if (++failures % 30 == 0) findPlug(ip);  // the address may have changed
    vTaskDelay(pdMS_TO_TICKS(1000));
  }
}

// ---------- Bags (LittleFS: /store.json) ----------

// Screen language: "fr" or "en", set from the app (store["lang"]).
#define L(fr, en) String(english() ? (en) : (fr))
static bool english();
static JsonDocument store;
static uint32_t storeDirtyAt = 0;
static uint32_t rev = 1;  // changes as soon as the e-ink screen has to redraw

static void touch(bool save = true) {
  rev++;
  if (save && !storeDirtyAt) storeDirtyAt = millis();
}

static bool storageError = false;
static bool storeLoaded = false;
static void archiveFinished();
static void loadStore() {
  File f = LittleFS.open("/store.json", "r");
  if (f) {
    if (deserializeJson(store, f)) { storageError = true; return; }
    f.close();
  } else if (LittleFS.exists("/store.json")) { storageError = true; return; }
  storeLoaded = true;
  if (!store["cafes"].is<JsonArray>()) store["cafes"].to<JsonArray>();
  if (!store["next"].is<int>()) store["next"] = 1;
  if (!store["threshold"].is<float>()) store["threshold"] = PUMP_THRESHOLD_MG;
  archiveFinished();
}

// LittleFS replaces the destination file atomically. An incomplete write
// must never erase the existing settings or log.
static bool replaceChecked(File& out, size_t expected, const char* tmp, const char* path) {
  out.close();
  File check = LittleFS.open(tmp, "r");
  bool ok = check && check.size() == expected;
  check.close();
  if (ok && LittleFS.rename(tmp, path)) return true;
  LittleFS.remove(tmp);
  return false;
}

struct StoreRetry {
  uint32_t failedAt = 0, waitMs = 0;
  bool blocked(uint32_t now) const { return waitMs && now - failedAt < waitMs; }
  void failed(uint32_t now) {
    failedAt = now;
    waitMs = waitMs ? min(waitMs * 2U, 300000U) : 5000U;
  }
};
static StoreRetry storeRetry;

static bool saveStore() {
  if (storeRetry.blocked(millis())) return false;
  if (storeLoaded && !store.overflowed()) {
    File out = LittleFS.open("/store.tmp", "w");
    size_t expected = measureJson(store);
    if (out && serializeJson(store, out) == expected &&
        replaceChecked(out, expected, "/store.tmp", "/store.json")) {
      if (storeRetry.waitMs) rev++;
      storeRetry = StoreRetry{};
      storeDirtyAt = 0;
      return true;
    }
  }
  if (!storeRetry.waitMs) rev++;
  storeRetry.failed(millis());
  storeDirtyAt = storeRetry.failedAt ? storeRetry.failedAt : 1;
  return false;
}

static JsonArray cafes() { return store["cafes"].as<JsonArray>(); }

static JsonObject coffeeById(int id) {
  for (JsonObject c : cafes()) if (c["id"] == id) return c;
  return JsonObject();
}

static JsonObject activeCoffee() { return coffeeById(store["active"] | 0); }

static bool english() { return strcmp(store["lang"] | DEFAULT_LANG, "en") == 0; }
static const Drink& drink() { return DRINKS[constrain(store["drink"] | 0, 0, DRINK_COUNT - 1)]; }

// A finished bag is archived: kept with its settings, but gone from the hub, the e-ink screen and the lists.
static bool archived(JsonObject c) { return c["archived"] | false; }
static bool finished(JsonObject c) { return (c["stock"] | 0.0f) < (c["dose"] | 18.0f); }  // not enough left for one coffee

static int visibleCount() {
  int n = 0;
  for (JsonObject c : cafes()) if (!archived(c)) n++;
  return n;
}

static JsonObject visibleAt(int i) {  // the i-th bag that isn't archived
  for (JsonObject c : cafes()) if (!archived(c) && i-- == 0) return c;
  return JsonObject();
}

static int activeIndex() {  // rank of the current coffee among the visible bags
  int i = 0;
  for (JsonObject c : cafes()) {
    if (archived(c)) continue;
    if (c["id"] == (store["active"] | 0)) return i;
    i++;
  }
  return -1;
}

// Archives empty bags that are no longer in use. The current one stays, even at 0 g: the stock is a count, not a weight.
static void archiveFinished() {
  for (JsonObject c : cafes())
    if (!archived(c) && finished(c) && (c["id"] | 0) != (store["active"] | 0)) c["archived"] = true;
}

static void unarchive(JsonObject c) {  // a bag taken up again: if it was empty, you bought it again
  if (!archived(c)) return;
  c.remove("archived");
  float bag = c["bag"] | 250.0f;
  if (finished(c)) c["stock"] = bag;
}

static void setActive(int id) {
  JsonObject c = coffeeById(id);
  if (c.isNull()) return;
  unarchive(c);
  store["active"] = id;
  archiveFinished();
}

// ---------- Time ----------

static bool timeValid() { return time(nullptr) > 1700000000; }

// Two local noons, rounded to the day: the age changes at midnight,
// even across a daylight saving change.
static int daysSince(const char* date) {
  time_t now = time(nullptr);
  if (!date || now <= 1700000000 || strlen(date) != 10) return -1;
  int year, month, day;
  if (sscanf(date, "%4d-%2d-%2d", &year, &month, &day) != 3 ||
      year < 1970 || month < 1 || month > 12 || day < 1 || day > 31) return -1;
  struct tm roast = {}, today = {};
  localtime_r(&now, &today);
  roast.tm_year = year - 1900; roast.tm_mon = month - 1; roast.tm_mday = day;
  today.tm_hour = roast.tm_hour = 12;
  today.tm_min = today.tm_sec = 0;
  today.tm_isdst = roast.tm_isdst = -1;
  time_t origin = mktime(&roast);
  if (origin == -1 || roast.tm_mday != day) return -1;
  return max(0L, lround(difftime(mktime(&today), origin) / 86400.0));
}

static String dateLabel() {
  if (!timeValid()) return "";
  static const char* days[2][7] = {{"DIM", "LUN", "MAR", "MER", "JEU", "VEN", "SAM"}, {"SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"}};
  static const char* months[2][12] = {{"JANV", "FÉVR", "MARS", "AVR", "MAI", "JUIN", "JUIL", "AOÛT", "SEPT", "OCT", "NOV", "DÉC"},
                                      {"JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"}};
  time_t now = time(nullptr);
  struct tm t;
  localtime_r(&now, &t);
  char buf[24];
  snprintf(buf, sizeof buf, "%s %d %s", days[english()][t.tm_wday], t.tm_mday, months[english()][t.tm_mon]);
  return buf;
}

static time_t midnight() {
  time_t now = time(nullptr);
  struct tm t;
  localtime_r(&now, &t);
  t.tm_hour = t.tm_min = t.tm_sec = 0;
  t.tm_isdst = -1;
  return mktime(&t);
}

// ---------- State of the machine (from the plug) ----------

enum class Machine { Unknown, Off, Heating, Ready };
static Machine machine = Machine::Unknown;
static time_t onSince = 0;
static uint32_t steamSeconds = 0;  // consecutive seconds at full power
static uint32_t lastActivity = 0;  // last touch of the knob or the button
static uint32_t lastPumpAt = 0;    // last vibration that looked like the pump

static const char* machineName() {
  switch (machine) {
    case Machine::Off: return "off";
    case Machine::Heating: return "heating";
    case Machine::Ready: return "ready";
    default: return "unknown";
  }
}

static void tickMachine() {  // once a second
  static uint32_t lastPulse = 0, hot = 0, cool = 0;
  Machine next = machine;
  if (!HAS_PLUG) {
    // No plug: "on" for a while after the pump ran or someone touched the hub.
    uint32_t now = millis();
    bool used = (lastPumpAt && now - lastPumpAt < NO_PLUG_AWAKE_MS) || (lastActivity && now - lastActivity < NO_PLUG_AWAKE_MS);
    next = used ? Machine::Ready : Machine::Off;
  }
  else if (!fresh(live.powerAt) || !isfinite(live.power)) {
    steamSeconds = hot = cool = 0;
    next = Machine::Unknown;
  }
  else {
    float p = live.power;
    if (p > POWER_ON_W) lastPulse = millis();
    if (p > POWER_HEATING_W) { hot++; cool = 0; } else { cool++; if (cool > 10) hot = 0; }
    steamSeconds = STEAM_DETECTION && p > POWER_STEAM_W ? steamSeconds + 1 : 0;
    bool on = lastPulse && millis() - lastPulse < POWER_OFF_AFTER_MS;
    if (!on) next = Machine::Off;
    else if (hot >= HEATING_AFTER_S) next = Machine::Heating;  // long heating: warming up
    else if (machine != Machine::Heating || cool > 10) next = Machine::Ready;
  }
  if (next == machine) return;
  if ((machine == Machine::Off || machine == Machine::Unknown) && (next == Machine::Heating || next == Machine::Ready))
    onSince = time(nullptr);
  machine = next;
  touch(false);
}

// ---------- Shots (LittleFS: /shots.jsonl, one line per shot) ----------

enum class Phase { Ready, Running, Done };
static constexpr int CURVE = 900;  // 90 s at 10 points per second

struct Shot {
  Phase phase = Phase::Ready;
  uint32_t start = 0, lastPump = 0, end = 0, pumpSince = 0;
  float w0 = 0, yield = NAN, flowMax = 0;
  float prevW = NAN, poured = 0, wEnd = NAN;  // previous weight, coffee poured so far, last raw weight
  bool scale = false, logged = false, lostScale = false;
  int coffeeID = 0;
  String coffeeName;
  Drink beverage = DRINKS[0];
  float dose = 18, grind = NAN, targetY = 36, targetS = 0, cost = NAN;
  int n = 0;
  float weight[CURVE];
  float vibMax = 0;            // for calibration: strongest vibration, and its maximum every second
  uint8_t vibSeconds = 0;
  uint16_t vib[90];
} shot;

static float vibIdleMax = 0;   // strongest vibration with the machine on and the pump off: the real background noise

static JsonDocument lastShot;      // the last recorded shot, as written in the file
static uint32_t resultUntil = 0;   // the curve stays on the e-ink screen until then
static uint32_t adviceUntil = 0;   // the advice stays on the hub until then
static uint32_t lastShotAt = 0;    // millis() at the end of the last shot
static uint32_t milkUntil = 0;
static bool milkDismissed = false;
static std::map<int, GrindModel> models;

// Keep the list as it was at the last cup. Steaming can start long after
// the second shot and doesn't tell which of the two got the milk.
struct MilkSession {
  struct Cup { uint32_t stamp, at; bool automatic; };
  Cup cups[24] = {};
  int count = 0;
  uint32_t ambiguousUntil = 0;
  bool handled = false;
  void add(uint32_t stamp, uint32_t at, bool automatic) {
    int retained = 0;
    for (int i = 0; i < count; i++)
      if (at - cups[i].at < MILK_WINDOW_MS && retained < 23) cups[retained++] = cups[i];
    count = retained;
    cups[count++] = {stamp, at, automatic};
    ambiguousUntil = 0;
    handled = steamSeconds >= MILK_STEAM_S;
  }
  bool ambiguous() const {
    if (count < 2) return false;
    for (int i = 0; i < count; i++) if (cups[i].automatic) return true;
    return false;
  }
  bool contains(uint32_t stamp) const {
    for (int i = 0; i < count; i++) if (cups[i].stamp == stamp) return true;
    return false;
  }
} milkSession;

static bool pendingUntil(uint32_t until) {
  return until && int32_t(until - millis()) > 0;
}
static int today = -1;             // shots today, -1 while the time is unknown
static time_t todayFrom = 0;

static bool pumpRunning() {
  // Machine off according to the plug: the pump can't be running, someone moved the sensor.
  if (fresh(live.powerAt) && machine == Machine::Off) return false;
  if (imuFound && live.vib >= (store["threshold"] | PUMP_THRESHOLD_MG)) { lastPumpAt = millis(); return true; }
  // Only without an accelerometer: the weight goes up while the machine is on.
  // (With an accelerometer, taking a cup off the scale must not start anything.)
  if (imuFound) return false;
  return fresh(live.weightAt) && live.flow > 0.5f && machine != Machine::Off && machine != Machine::Unknown;
}

static float shotSeconds() {
  uint32_t until = shot.phase == Phase::Running ? millis() : shot.end;
  return shot.start ? (until - shot.start) / 1000.0f : 0;
}

static bool finishingShot() { return shot.phase == Phase::Done && !shot.logged; }

static bool busyBrewing() {
  return shot.phase == Phase::Running || finishingShot() || shot.pumpSince || pumpRunning();
}

static float stopWeight() {
  float flow = live.flow;
  if (shot.phase != Phase::Running || !shot.scale || shot.lostScale || !fresh(live.weightAt) ||
      !isfinite(flow) || flow <= 0 || flow > 6) return NAN;
  // Hint for stopping by hand. The hub never drives the pump.
  return roundf(10 * (shot.targetY - min(4.0f, 1.5f * flow))) / 10;
}

static float minTime() { return shot.targetS > 0 ? shot.targetS : TARGET_MIN_S; }
static float maxTime() { return shot.targetS > 0 ? shot.targetS : TARGET_MAX_S; }

static int verdictFor(float seconds) {
  if (seconds > maxTime() + TARGET_SLACK_S) return 1;   // too slow: coarser
  if (seconds < minTime() - TARGET_SLACK_S) return -1;  // too fast: finer
  return 0;
}

// In grind units (see grinder.h). Measure the gap beyond the tolerance, without rounding
// a small error up to several marks. A comparable good shot holds large steps back.
static float modelFor(int id, float dose, float target, float seconds) {
  auto it = models.find(id);
  if (it == models.end() || !it->second.matches(dose, target, seconds) ||
      !it->second.recent((uint32_t)time(nullptr))) return 0;
  return it->second.sensitivity();
}

static float adviceStep(float seconds, JsonObject c, bool& learned) {
  int verdict = verdictFor(seconds);
  if (!verdict) return 0;
  float gap = (verdict < 0 ? minTime() - seconds : seconds - maxTime()) - TARGET_SLACK_S;
  float step = gap <= 3 ? 0.5f : gap <= 6 ? 1.0f : gap <= 9 ? 2.0f : gap <= 12 ? 3.0f : 4.0f;
  bool proven = c["good_g"].is<float>() && fabsf(grindToUnits(c["good_g"]) - grindToUnits(shot.grind)) < 0.25f &&
                verdictFor(c["good_s"] | 0.0f) == 0 &&
                fabsf((c["good_y"] | 0.0f) - shot.targetY) <= shot.targetY * 0.1f &&
                fabsf((c["good_d"] | shot.dose) - shot.dose) < 0.1f;
  if (proven) step = min(step, gap <= 6 ? 0.5f : 1.0f);
  // The learned sensitivity can only reduce the step given by the ladder.
  float sensitivity = modelFor(shot.coffeeID, shot.dose, shot.targetY, shot.targetS);
  if (sensitivity > 0 && fabsf(shot.yield - shot.targetY) <= shot.targetY * 0.1f) {
    const GrindModel& prior = models.at(shot.coffeeID);
    float delta = grindToUnits(shot.grind) - prior.grind;
    if (fabsf(delta) >= 0.5f && fabsf(delta) <= 3.f &&
        fabsf(shot.yield - prior.weight) <= 1.5f &&
        fabsf((prior.seconds - seconds) / delta - sensitivity) > sensitivity * 0.35f)
      return verdict * step;  // the new pair contradicts the series
    float limit = max(0.5f, floorf(2 * gap / sensitivity) / 2);
    learned = limit < step;
    step = min(step, limit);
  }
  return verdict * step;
}

static String signedStep(JsonDocument& s) {  // "-3", "+1": from the grind of the shot to the suggested one
  float least = grindNudge(s["v"] | 0);
  float step = s["g"].is<float>() && s["ng"].is<float>() ? s["ng"].as<float>() - s["g"].as<float>() : least;
  if (step * least <= 0) step = least;  // end of the dial or an old shot: at least show the direction
  return (step > 0 ? "+" : "") + String(step, step == roundf(step) ? 0 : GRINDER_DECIMALS);
}

static void countToday() {
  if (!timeValid()) return;
  todayFrom = midnight();
  today = 0;
  File f = LittleFS.open("/shots.jsonl", "r");
  while (f && f.available()) {
    String line = f.readStringUntil('\n');
    JsonDocument record;
    if (!deserializeJson(record, line) && record["k"].isNull() &&
        (record["t"] | 0U) >= todayFrom) today++;
  }
  if (f) f.close();
}

static void loadLastShot() {
  File f = LittleFS.open("/shots.jsonl", "r");
  if (f) models.clear();
  String last;
  uint32_t milkRef = 0;
  while (f && f.available()) {
    String line = f.readStringUntil('\n');
    JsonDocument record;
    if (deserializeJson(record, line)) continue;
    if (record["k"].isNull() && record["t"].is<uint32_t>()) {
      int id = record["c"] | 0;
      if (id && !coffeeById(id).isNull()) models[id].observe(record.as<JsonObjectConst>());
      last = line;
    }
    else if (record["k"] == "milk") milkRef = record["ref"] | 0U;
  }
  if (f) f.close();
  if (last.length()) deserializeJson(lastShot, last);
  if (milkRef && (lastShot["t"] | 0U) == milkRef) {
    lastShot["milk"] = true;
    if (lastShot["inferred"] | false) lastShot["b"] = "Latte";
  }
}

static bool appendLine(JsonDocument& doc) {
  File f = LittleFS.open("/shots.jsonl", "a");
  if (f && !doc.overflowed()) {
    size_t before = f.size(), n = measureJson(doc);
    bool wrote = serializeJson(doc, f) == n && f.print('\n') == 1;
    f.close();
    File check = LittleFS.open("/shots.jsonl", "r");
    if (wrote && check && check.size() == before + n + 1) return true;
  }
  storageError = true;
  rev++;
  return false;
}

static void logShot() {
  float seconds = shotSeconds();
  JsonObject c = coffeeById(shot.coffeeID);
  float grind = shot.grind, dose = shot.dose;
  bool partial = shot.lostScale || fabsf(shot.yield - shot.targetY) > 0.2f * shot.targetY;
  int verdict = partial ? 0 : verdictFor(seconds);
  JsonDocument entry;
  entry["t"] = (uint32_t)time(nullptr);
  if (shot.coffeeID) { entry["c"] = shot.coffeeID; entry["n"] = shot.coffeeName; }
  entry["target_y"] = shot.targetY;
  if (shot.targetS > 0) entry["target_s"] = shot.targetS;
  if (partial) entry["partial"] = true;
  if (!c.isNull()) entry["debit"] = min(dose, c["stock"] | 0.0f);
  if (!isnan(grind)) entry["g"] = grind;
  entry["d"] = dose;
  if (isfinite(shot.cost)) entry["cost"] = shot.cost;
  bool automatic = strcmp(shot.beverage.name, "Auto") == 0;
  entry["b"] = automatic ? "Americano" : shot.beverage.name;
  if (automatic) entry["inferred"] = true;
  if (shot.beverage.milk) entry["milk"] = true;
  entry["s"] = roundf(seconds * 10) / 10;
  if (shot.scale) {
    entry["y"] = roundf(shot.yield * 10) / 10;
    entry["fm"] = roundf(shot.flowMax * 100) / 100;
    JsonArray w = entry["w"].to<JsonArray>();  // weight every second, in tenths of a gram
    for (int i = 0; i < shot.n; i += 10) w.add(isnan(shot.weight[i]) ? 0 : int(roundf(max(0.0f, shot.weight[i]) * 10)));
  }
  JsonArray vb = entry["vb"].to<JsonArray>();  // strongest vibration every second, in mg
  for (int i = 0; i < shot.vibSeconds; i++) vb.add(shot.vib[i]);
  entry["v"] = verdict;
  if (!partial && !isnan(grind)) {
    bool learned = false;
    float step = adviceStep(seconds, c, learned);
    entry["ng"] = grindClamp(grindFromUnits(grindToUnits(grind) + step));
    if (learned) entry["learned"] = true;
  }
  if (!appendLine(entry)) return;
  lastShot = std::move(entry);

  if (!c.isNull()) {
    models[shot.coffeeID].observe(lastShot.as<JsonObjectConst>());
    c["stock"] = max(0.0f, (c["stock"] | 0.0f) - dose);
    if (!partial && fabsf((c["grind"] | NAN) - grind) < 0.01f) c.remove("estimated");
    if (verdict == 0 && !partial) {  // on target: this setting becomes the reference for this coffee
      c["good_d"] = dose; c["good_s"] = lastShot["s"]; c["good_y"] = lastShot["y"]; c["good_g"] = grind; c["good_t"] = lastShot["t"];
    }
  }
  if (today >= 0) today++;
  lastShotAt = millis();
  milkSession.add(lastShot["t"] | 0U, lastShotAt, automatic);
  resultUntil = millis() + RESULT_MS;
  adviceUntil = (store["active"] | 0) == shot.coffeeID ? millis() + ADVICE_MS : 0;
  // An explicit choice is for this cup only. Keep a new choice
  // made during the shot for the next one.
  if (!automatic && !strcmp(drink().name, shot.beverage.name)) store["drink"] = AUTO_DRINK;
  milkDismissed = !automatic && !shot.beverage.milk && !milkSession.ambiguous();
  milkUntil = shot.beverage.milk ? millis() + QR_MS : 0;
  touch();
  saveStore();
  M5Dial.Speaker.tone(1760, 120);
  Serial.printf("shot,%.1f s,%.1f g,verdict %d\n", seconds, shot.yield, verdict);
}

// What ran the pump without counting as a shot (purge, hot water): kept for calibration.
static void logSkipped(const char* why) {
  JsonDocument line;
  line["t"] = (uint32_t)time(nullptr);
  line["k"] = "skip";
  line["why"] = why;
  if (shot.coffeeID) { line["c"] = shot.coffeeID; line["n"] = shot.coffeeName; }
  line["d"] = shot.dose;
  if (isfinite(shot.cost)) line["cost"] = shot.cost;
  line["target_y"] = shot.targetY;
  if (shot.targetS > 0) line["target_s"] = shot.targetS;
  line["b"] = !strcmp(shot.beverage.name, "Auto") ? "Americano" : shot.beverage.name;
  if (isfinite(shot.grind)) line["g"] = shot.grind;
  line["s"] = roundf((shot.end - shot.start) / 100.0f) / 10;
  line["vm"] = roundf(shot.vibMax);
  if (shot.scale && !isnan(shot.yield)) {
    line["y"] = roundf(shot.yield * 10) / 10;
    line["wa"] = roundf(shot.w0 * 10) / 10;  // raw weight at the start and at the end, to understand a 0 g
    line["wb"] = roundf(shot.wEnd * 10) / 10;
  }
  JsonArray vb = line["vb"].to<JsonArray>();  // vibration every second: to learn how to tell hot water from coffee
  for (int i = 0; i < shot.vibSeconds; i++) vb.add(shot.vib[i]);
  appendLine(line);
}

static void tickShot() {  // 10 times a second
  uint32_t now = millis();
  bool pump = pumpRunning(), scale = fresh(live.weightAt) && isfinite(live.weight);
  // A purge or a second shot can start before the drips are over.
  // Record the previous shot before its state is reset.
  if (shot.phase == Phase::Done && !shot.logged && (pump || now - shot.end >= DRIP_MS)) {
    shot.logged = true;
    if (shot.scale && shot.yield >= SHOT_MIN_YIELD_G) {
      logShot();
    } else {
      logSkipped(shot.scale ? "low_weight" : "no_scale");
      shot.phase = Phase::Ready;
      shot.start = 0;
      rev++;
    }
  }
  if (machine == Machine::Off || machine == Machine::Unknown) vibIdleMax = 0;
  else if (shot.phase != Phase::Running && now - shot.end > 3000 && live.vib < (store["threshold"] | PUMP_THRESHOLD_MG))
    vibIdleMax = max(vibIdleMax, (float)live.vib);

  if (shot.phase != Phase::Running) {
    if (!pump) shot.pumpSince = 0;
    else if (!shot.pumpSince) shot.pumpSince = now;
    else if (now - shot.pumpSince >= START_MS) {
      JsonObject c = activeCoffee();
      shot.coffeeID = c["id"] | 0;
      shot.coffeeName = c["name"] | "";
      shot.grind = c["grind"] | NAN;
      shot.dose = c["dose"] | 18.0f;
      shot.cost = costOfDose(c, shot.dose);
      shot.targetY = c["target_y"] | (shot.dose * 2);
      shot.targetS = c["target_s"] | 0.0f;
      shot.beverage = drink();
      shot.lostScale = false;
      shot.phase = Phase::Running;
      shot.start = shot.pumpSince;  // timer backdated to the first instant of the pump
      shot.lastPump = now;
      shot.scale = scale;
      shot.w0 = scale ? live.weight : 0;
      shot.prevW = scale ? (float)live.weight : NAN;
      shot.poured = 0;
      shot.yield = scale ? 0 : NAN;
      shot.flowMax = 0;
      shot.n = 0;
      shot.logged = false;
      shot.vibMax = 0;
      shot.vibSeconds = 0;
      memset(shot.vib, 0, sizeof shot.vib);
      rev++;
    }
  }

  if (shot.phase == Phase::Running) {
    size_t second = (now - shot.start) / 1000;
    if (second < 90) {
      shot.vib[second] = max(shot.vib[second], (uint16_t)min(60000.0f, (float)live.vib));
      shot.vibSeconds = second + 1;
    }
    shot.vibMax = max(shot.vibMax, (float)live.vib);
    if (pump) shot.lastPump = now;
    if (now - shot.lastPump > PUMP_GRACE_MS) {
      shot.end = shot.lastPump;
      shot.pumpSince = 0;
      bool real = shot.end - shot.start >= SHOT_MIN_MS;
      shot.phase = real ? Phase::Done : Phase::Ready;
      if (!real) { logSkipped("too_short"); shot.start = 0; rev++; }
    }
  }

  bool dripping = shot.phase == Phase::Done && !shot.logged && now - shot.end < DRIP_MS;
  // Scale connected while the pump runs: the first weight is the reference, never a gain.
  if (shot.phase == Phase::Running && pump && !shot.scale && scale && isfinite(live.weight)) {
    shot.scale = true;
    shot.lostScale = true;
    shot.w0 = shot.prevW = live.weight;
    // Keep the time origin of the curve despite the first seconds without a reading.
    while (shot.n < CURVE && shot.n < (now - shot.start - START_MS) / 100) shot.weight[shot.n++] = NAN;
  }
  if ((shot.phase == Phase::Running || dripping) && shot.scale && !scale) {
    shot.lostScale = true;
    shot.prevW = NAN;
  }
  if ((shot.phase == Phase::Running || dripping) && shot.scale && scale) {
    // Add the small changes up (coffee flowing). A sudden jump is a tare, or a cup
    // put down or taken away: ignore it, so that the reading holds whenever you tare.
    float w = live.weight;
    if (!isnan(shot.prevW) && fabsf(w - shot.prevW) < 1.5f) shot.poured += w - shot.prevW;
    shot.prevW = w;
    shot.wEnd = w;
    shot.yield = max(0.0f, shot.poured);
    if (shot.phase == Phase::Running) shot.flowMax = max(shot.flowMax, (float)live.flow);
    if (shot.n < CURVE) shot.weight[shot.n++] = shot.poured;
  }
  if (steamSeconds == 0) milkSession.handled = false;
  if (milkSession.ambiguousUntil && !pendingUntil(milkSession.ambiguousUntil)) {
    milkSession.ambiguousUntil = 0;
    rev++;
  }
  // Handle each steaming episode once. An explicit choice wins.
  if (lastShotAt && !milkDismissed && shot.phase != Phase::Running && !finishingShot() &&
      millis() - lastShotAt < MILK_WINDOW_MS && steamSeconds >= MILK_STEAM_S &&
      !lastShot.isNull()) {
    if (!(lastShot["milk"] | false)) {
      if (milkSession.handled) return;
      milkSession.handled = true;
      if (milkSession.ambiguous()) {
        milkSession.ambiguousUntil = now + QR_MS;
        rev++;
        return;
      }
      if (!(lastShot["inferred"] | false)) return;
      JsonDocument line;
      line["t"] = (uint32_t)time(nullptr);
      line["k"] = "milk";
      line["ref"] = lastShot["t"];
      if (!appendLine(line)) { milkDismissed = true; return; }
      lastShot["milk"] = true;
      lastShot["b"] = "Latte";
      rev++;
    }
    milkUntil = now + QR_MS;  // restart from the last second of steam
  }
}

// ---------- Hub display (240×240, round) ----------

static M5Canvas cv(&M5Dial.Display);
enum class View { Grind, Chooser };
static View view = View::Grind;
static int chooserIndex = 0;
static int32_t lastEncoder = 0, encoderRest = 0;
static constexpr uint32_t SCREEN_SLEEP_MS = 120000;  // machine off and nobody touching it: the display turns off

static void text(const String& s, int y, const GFXfont* font, uint32_t color, int x = 120) {
  cv.setFont(font);
  cv.setTextColor(color);
  cv.drawString(s, x, y);
}

static String upper(String s) {
  s.toUpperCase();  // ASCII only: common accents are handled by hand
  s.replace("é", "É"); s.replace("è", "È"); s.replace("ê", "Ê"); s.replace("à", "À"); s.replace("ç", "Ç");
  s.replace("ô", "Ô"); s.replace("î", "Î"); s.replace("ù", "Ù"); s.replace("û", "Û");
  return s;
}

// Long names stay whole in the log. Only cut between two characters here.
static String fitName(String name, const GFXfont* font, int width) {
  cv.setFont(font);
  if (cv.textWidth(name) <= width) return name;
  do {
    size_t i = name.length() - 1;
    while (i && (name[i] & 0xC0) == 0x80) --i;
    name.remove(i);
  } while (name.length() && cv.textWidth(name + "...") > width);
  return name + "...";
}

static String marks(float g) { return String(g, GRINDER_DECIMALS); }
static String grams(float g) { return String(g, 1); }

static void ring(float fraction, uint32_t color) {  // 270° gauge, open at the bottom
  for (int a = 135; a < 405; a += 9) cv.fillArc(120, 120, 103, 113, a, a + 2, C_DIM);
  if (fraction > 0.001f) cv.fillArc(120, 120, 103, 113, 135, 135 + 270 * constrain(fraction, 0.0f, 1.0f), color);
}

static void drawGrind() {
  JsonObject c = activeCoffee();
  if (wifiPortal) {
    text("WI-FI", 70, &MonoBold13, C_RED);
    cv.setFont(&GroteskBold30);
    const GFXfont* font = cv.textWidth(HUB_SETUP_WIFI) > 205 ? &GroteskBold21 : &GroteskBold30;
    text(fitName(HUB_SETUP_WIFI, font, 215), 112, font, C_WHITE);
    text(L("CONNECTE-TOI", "CONNECT TO"), 156, &Mono11, C_GREY);
    text(L("À CE RÉSEAU", "THIS NETWORK"), 172, &Mono11, C_GREY);
    return;
  }
  if (c.isNull()) {
    ring(0, C_RED);
    text(L("AUCUN CAFÉ", "NO COFFEE"), 74, &MonoBold13, C_RED);
    text(L("Ajoute-le", "Add one"), 112, &GroteskBold30, C_WHITE);
    text(WiFi.localIP().toString(), 158, &MonoBold13, C_GREY);
    return;
  }
  float grind = c["grind"] | 0.0f;
  ring((grind - GRINDER_MIN) / (GRINDER_MAX - GRINDER_MIN), C_RED);
  text(fitName(upper(c["name"] | ""), &MonoBold13, 158), 58, &MonoBold13, C_RED);
  text(marks(grind), 114, &Doto64, C_WHITE);
  text((c["estimated"] | false) ? L("ESSAI INITIAL", "FIRST TRY") : L("MOUTURE", "GRIND"), 162, &MonoBold13, C_GREY);
  text(upper(drink().name), 185, &MonoBold13, C_WHITE);
  String status = machine == Machine::Ready ? (HAS_PLUG ? L("PRÊTE", "READY") : L("EN SERVICE", "IN USE")) :
                  machine == Machine::Heating ? L("CHAUFFE", "HEATING") :
                  machine == Machine::Off ? L("ÉTEINTE", "OFF") : L("PRISE ABSENTE", "NO PLUG");
  text(status, 207, &Mono11, machine == Machine::Heating ? C_RED : C_GREY);
}

static void drawShot() {
  float s = shotSeconds();
  bool weighed = shot.scale && !shot.lostScale && fresh(live.weightAt) && shot.targetY > 0;
  if (!weighed) {
    ring(s / max(40.0f, maxTime() + 10), C_WHITE);
    text(L("SANS BALANCE", "NO SCALE"), 56, &MonoBold13, C_RED);
    text(String(s, 1), 110, &Doto64, C_WHITE);
    text(L("SECONDES", "SECONDS"), 162, &MonoBold13, C_GREY);
    text(L("À VÉRIFIER", "CHECK SHOT"), 190, &MonoBold13, C_WHITE);
    return;
  }
  float stop = stopWeight();
  bool reached = shot.phase == Phase::Running && shot.yield >= (isfinite(stop) ? stop : shot.targetY)
                 && millis() - shot.lastPump < 300;
  if (reached) cv.fillScreen(C_RED);
  uint32_t ink = reached ? C_BLACK : C_WHITE;
  ring(shot.yield / shot.targetY, ink);
  text(finishingShot() ? L("FIN DE PESÉE", "FINAL WEIGHT") :
       reached ? L("COUPE LA POMPE", "STOP PUMP") : L("EN TASSE", "IN CUP"), 54, &MonoBold13, ink);
  String value = grams(shot.yield);
  text(value, 107, value.length() > 4 ? &Doto34 : &Doto64, ink);
  text(L("SUR ", "OF ") + grams(shot.targetY) + " g", 156, &MonoBold13, reached ? C_BLACK : C_GREY);
  text(String(s, 1) + " s", 191, &MonoBold18, ink);
}

static void drawAdvice() {
  int verdict = lastShot["v"] | 0;
  float s = lastShot["s"] | 0.0f;
  if (lastShot["partial"] | false) {
    text(L("VÉRIFIE LE POIDS", "CHECK WEIGHT"), 58, &MonoBold13, C_RED);
    text(grams(lastShot["y"] | 0.0f), 114, &Doto64, C_WHITE);
    text(L("CIBLE ", "TARGET ") + grams(lastShot["target_y"] | 36.0f) + " g", 174, &MonoBold13, C_GREY);
    return;
  }
  cv.fillScreen(verdict ? C_RED : C_WHITE);
  text(verdict > 0 ? L("TROP LENT", "TOO SLOW") : verdict < 0 ? L("TROP RAPIDE", "TOO FAST") : L("DANS LA CIBLE", "ON TARGET"), 52, &MonoBold13, C_BLACK);
  String value = verdict ? signedStep(lastShot) : String(s, 0);
  text(value, 112, value.length() > 3 ? &Doto64 : &Doto104, C_BLACK);
  text(verdict > 0 ? L("mouds plus gros", "grind coarser") : verdict < 0 ? L("mouds plus fin", "grind finer") : L("garde ce réglage", "keep this setting"), 172, &GroteskBold17, C_BLACK);
  String line = String(s, 0) + " s";
  if (lastShot["y"].is<float>()) line += " · " + grams(lastShot["y"]) + " g";
  text(line, 198, &MonoBold13, C_BLACK);
}

static void drawChooser() {
  int count = visibleCount();
  if (!count) { view = View::Grind; return; }
  chooserIndex = constrain(chooserIndex, 0, count - 1);
  JsonObject c = visibleAt(chooserIndex);
  text(L("CAFÉ ", "COFFEE ") + String(chooserIndex + 1) + L(" SUR ", " OF ") + String(count), 46, &Mono11, C_GREY);
  String name = c["name"] | "";
  cv.setFont(&GroteskBold46);
  const GFXfont* font = cv.textWidth(name) > 190 ? &GroteskBold30 : &GroteskBold46;
  text(fitName(name, font, 212), 98, font, C_WHITE);
  String stock = String((int)roundf(c["stock"] | 0.0f));
  cv.setFont(&Doto34);
  int w = cv.textWidth(stock);
  text(stock, 148, &Doto34, C_RED, 120 - 10);
  text("g", 150, &MonoBold18, C_RED, 120 - 10 + w / 2 + 12);
  int x0 = 120 - (count - 1) * 9;
  for (int i = 0; i < count && count <= 12; i++) cv.fillCircle(x0 + i * 18, 195, 5, i == chooserIndex ? C_WHITE : C_DIM);
}

static void draw() {
  cv.fillScreen(C_BLACK);
  cv.setTextDatum(middle_center);
  if (shot.phase == Phase::Running || finishingShot()) drawShot();
  else if (pendingUntil(adviceUntil) && (store["active"] | 0) == (lastShot["c"] | 0) && !lastShot.isNull()) drawAdvice();
  else if (view == View::Chooser) drawChooser();
  else drawGrind();
  cv.pushSprite(0, 0);
}

static void handleInput() {
  M5Dial.update();
  int32_t enc = M5Dial.Encoder.read();
  int32_t moved = enc - lastEncoder + encoderRest;
  lastEncoder = enc;
  int steps = moved / 4;  // 4 pulses per notch
  encoderRest = moved - steps * 4;
  bool idle = shot.phase != Phase::Running;
  if (steps || M5Dial.BtnA.isPressed()) lastActivity = millis();
  if (view == View::Chooser && (!idle || millis() - lastActivity >= 30000)) {
    view = View::Grind;
    rev++;
  }

  if (steps && idle) {
    adviceUntil = 0;
    if (view == View::Chooser) {
      int count = visibleCount();
      if (count) { chooserIndex = ((chooserIndex + steps) % count + count) % count; rev++; }
    } else {
      JsonObject c = activeCoffee();
      if (!c.isNull()) {
        c.remove("estimated");
        c["grind"] = grindClamp((c["grind"] | GRINDER_START) + steps * GRINDER_STEP);
        touch();
      }
    }
  }
  if (M5Dial.BtnA.wasHold() && idle && visibleCount()) {  // long press: change coffee
    view = View::Chooser;
    chooserIndex = max(0, activeIndex());
    adviceUntil = 0;
    rev++;
  } else if (M5Dial.BtnA.wasClicked() && idle) {
    if (view != View::Chooser && (pendingUntil(adviceUntil) || pendingUntil(resultUntil) || pendingUntil(milkUntil))) {
      milkDismissed = true;
      milkSession.ambiguousUntil = 0;
      adviceUntil = resultUntil = milkUntil = 0;  // a press closes the result
      rev++;
    } else if (view == View::Chooser) {
      setActive(visibleAt(chooserIndex)["id"] | 0);
      view = View::Grind;
      touch();
    }
  }
}

// ---------- Web: coffee page and API ----------

static WiFiManager wifi;
static WebServer web(80), legacy(8080);

static const char* screenMode() {
  if (machine == Machine::Off) return "idle";
  if (shot.phase == Phase::Running || finishingShot()) return "running";
  if (view == View::Chooser) return "cafes";
  if (pendingUntil(milkUntil)) return "latte";
  if (pendingUntil(resultUntil)) return "shot";
  return "idle";
}

static void coffeeJson(JsonObject out, JsonObject c, bool screen) {
  if (screen) {
    for (JsonPair kv : c) {
      const char* key = kv.key().c_str();
      if (!strcmp(key, "notes") || !strcmp(key, "source") || !strcmp(key, "creation_id")) continue;
      out[key] = kv.value();
    }
  } else out.set(c);
  int id = c["id"] | 0;
  float dose = c["dose"] | 18.0f;
  float sensitivity = modelFor(id, dose, c["target_y"] | (dose * 2), c["target_s"] | 0.0f);
  if (sensitivity > 0) {
    out["sensitivity"] = roundf(sensitivity * GRIND_UNITS_PER_MARK * 100) / 100;  // seconds per mark
    out["sensitivity_n"] = models.at(id).count;
  }
  out["roast_days"] = daysSince(c["roast"] | (const char*)nullptr);
  if (c["good_t"].is<uint32_t>() && timeValid())
    out["good_days"] = max(0L, long((time(nullptr) - (time_t)c["good_t"].as<uint32_t>()) / 86400));
}

static void sendJson(JsonDocument& doc) {
  String body;
  if (doc.overflowed() || serializeJson(doc, body) != measureJson(doc)) {
    web.send(503, "text/plain", "Out of memory");
    return;
  }
  web.send(200, "application/json", body);
}

static float screenC = NAN, screenMaxC = NAN;  // internal temperature of the e-ink screen, which it sends us

static void handleState() {
  static String screenIP, screenFw, screenModeSeen;
  if (web.hasArg("screen_c") || web.hasArg("screen_fw")) screenIP = web.client().remoteIP().toString();
  if (web.hasArg("screen_fw")) screenFw = web.arg("screen_fw").substring(0, 20);
  if (web.hasArg("screen_mode")) screenModeSeen = web.arg("screen_mode").substring(0, 20);
  if (web.hasArg("screen_c")) {
    screenC = web.arg("screen_c").toFloat();
    if (isnan(screenMaxC) || screenC > screenMaxC) screenMaxC = screenC;
  }
  JsonDocument doc;
  doc["v"] = rev;
  doc["firmware"] = "hub-1.0.0";
  doc["machine_name"] = MACHINE_NAME;
  doc["machine_details"] = MACHINE_DETAILS;
  doc["currency"] = CURRENCY;
  JsonObject grinder = doc["grinder"].to<JsonObject>();
  grinder["name"] = GRINDER_NAME;
  grinder["min"] = GRINDER_MIN;
  grinder["max"] = GRINDER_MAX;
  grinder["step"] = GRINDER_STEP;
  grinder["nudge"] = GRINDER_NUDGE;
  grinder["start"] = GRINDER_START;
  grinder["decimals"] = GRINDER_DECIMALS;
  grinder["lower_is_finer"] = GRINDER_LOWER_IS_FINER != 0;
  if (screenIP.length()) doc["screen_ip"] = screenIP;
  if (screenFw.length()) doc["screen_fw"] = screenFw;
  if (screenModeSeen.length()) doc["screen_mode"] = screenModeSeen;
  if (storageError || storeRetry.waitMs) doc["storage_error"] = true;
  if (pendingUntil(milkUntil)) doc["qr_remaining_s"] = (milkUntil - millis() + 999) / 1000;
  if (pendingUntil(milkSession.ambiguousUntil)) {
    JsonArray candidates = doc["milk_candidates"].to<JsonArray>();
    for (int i = milkSession.count - 1; i >= 0; --i) candidates.add(milkSession.cups[i].stamp);
  }
  doc["mode"] = screenMode();
  doc["machine"] = machineName();
  if (onSince && machine != Machine::Off) {
    struct tm t;
    localtime_r(&onSince, &t);
    char buf[8];
    snprintf(buf, sizeof buf, "%02d:%02d", t.tm_hour, t.tm_min);
    doc["on_since"] = buf;
  }
  doc["date"] = dateLabel();
  doc["drink"] = drink().name;
  doc["lang"] = english() ? "en" : "fr";
  doc["today"] = max(0, today);
  doc["ip"] = WiFi.localIP().toString();
  JsonObject sensors = doc["sensors"].to<JsonObject>();
  sensors["imu"] = imuFound;
  sensors["scale"] = fresh(live.weightAt);
  sensors["plug"] = fresh(live.powerAt);
  sensors["has_plug"] = HAS_PLUG;
  JsonObject now = doc["live"].to<JsonObject>();
  now["vib_mg"] = roundf(live.vib * 10) / 10;
  if (fresh(live.weightAt)) { now["weight_g"] = live.weight; now["flow_gs"] = live.flow; }
  if (fresh(live.powerAt)) now["power_w"] = live.power;
  now["shot_s"] = shotSeconds();
  bool dripping = finishingShot();
  now["dripping"] = dripping;
  now["steam_s"] = steamSeconds;
  if ((shot.phase == Phase::Running || dripping) && shot.scale) now["yield_g"] = shot.yield;
  float stop = stopWeight();
  if (isfinite(stop)) now["stop_g"] = stop;
  JsonObject a = activeCoffee();
  bool screen = web.hasArg("screen_fw") || web.hasArg("screen_c");
  if (!a.isNull()) coffeeJson(doc["coffee"].to<JsonObject>(), a, screen);
  JsonArray list = doc["cafes"].to<JsonArray>();
  JsonArray old = doc["archived"].to<JsonArray>();  // finished bags: for the app and the web page only
  for (JsonObject c : cafes()) {
    if (screen && archived(c)) continue;
    coffeeJson((archived(c) ? old : list).add<JsonObject>(), c, screen);
  }
  doc["sel"] = view == View::Chooser ? chooserIndex : activeIndex();
  if (!lastShot.isNull()) doc["last"] = lastShot;
  doc["threshold"] = store["threshold"];
  if (store["screen_awake"] | false) doc["screen_awake"] = true;
  doc["vib_idle_max"] = roundf(vibIdleMax * 10) / 10;
  if (!isnan(screenC)) { doc["screen_c"] = screenC; doc["screen_max_c"] = screenMaxC; }
  sendJson(doc);
}

static void commitState() {
  if (saveStore()) handleState();
  else web.send(507, "text/plain", "Storage unavailable");
}

static void handleCoffeeSave() {  // creates (without id) or edits a bag
  JsonDocument in;
  if (deserializeJson(in, web.arg("plain"))) { web.send(400, "text/plain", "JSON expected"); return; }
  JsonObject c = coffeeById(in["id"] | 0);
  if (c.isNull()) {
    if ((in["id"] | 0) != 0) { web.send(404, "text/plain", "Unknown bag"); return; }
    String key = in["creation_id"] | "";
    if (key.length() > 64) { web.send(400, "text/plain", "creation_id is too long"); return; }
    if (key.length()) {
      for (JsonObject existing : cafes()) {
        if (key == (existing["creation_id"] | "")) { commitState(); return; }
      }
    }
    if (!trimmedField(in["name"] | "", 96).size()) { web.send(400, "text/plain", "Name expected"); return; }
    int duplicate = duplicateBag(cafes(), in.as<JsonObjectConst>());
    if (duplicate) {
      web.send(409, "application/json", "{\"error\":\"duplicate\",\"id\":" + String(duplicate) + "}");
      return;
    }
    c = cafes().add<JsonObject>();
    if (key.length()) c["creation_id"] = key;
    c["id"] = store["next"].as<int>();
    store["next"] = store["next"].as<int>() + 1;
    c["grind"] = GRINDER_START;
    c["dose"] = 18.0f;
    c["bag"] = constrain(in["bag"] | 250.0f, 0.0f, 5000.0f);
    c["stock"] = c["bag"];
    if (activeCoffee().isNull()) store["active"] = c["id"];
  } else if (!in["name"].isUnbound() && !trimmedField(in["name"] | "", 96).size()) {
    web.send(400, "text/plain", "Name expected"); return;
  }
  applyCoffeeInfo(c, in.as<JsonObjectConst>());
  for (const char* key : {"bag", "stock"})
    if (in[key].is<float>()) c[key] = constrain(in[key].as<float>(), 0.0f, 5000.0f);
  if (in["dose"].is<float>()) c["dose"] = constrain(in["dose"].as<float>(), 5.0f, 30.0f);
  if (in["grind"].is<float>()) c["grind"] = grindClamp(in["grind"].as<float>());
  if (in["target_y"].is<float>()) c["target_y"] = constrain(in["target_y"].as<float>(), 5.0f, 150.0f);
  if (in["target_s"].is<float>()) c["target_s"] = constrain(in["target_s"].as<float>(), 12.0f, 90.0f);
  for (const char* key : {"target_y", "target_s"})
    if (in[key].is<float>() && in[key].as<float>() == 0) c.remove(key);
  if (in["archived"].is<bool>()) {
    if (in["archived"].as<bool>()) {
      c["archived"] = true;
      if (c["id"] == (store["active"] | 0)) store["active"] = visibleCount() ? visibleAt(0)["id"].as<int>() : 0;
      chooserIndex = 0;
    } else {
      unarchive(c);
      if (activeCoffee().isNull()) store["active"] = c["id"];
    }
  }
  if (in["active"] | false) { setActive(c["id"] | 0); view = View::Grind; }
  touch();
  commitState();
}

static void handleCoffeeDelete() {
  int id = web.arg("id").toInt();
  JsonArray list = cafes();
  for (size_t i = 0; i < list.size(); i++) if (list[i]["id"] == id) { list.remove(i); break; }
  if ((store["active"] | 0) == id) store["active"] = visibleCount() ? visibleAt(0)["id"].as<int>() : 0;
  chooserIndex = 0;
  touch();
  commitState();
}

static void handleSelect() {  // e-ink buttons: ?coffee=next|prev, ?drink=next
  int count = visibleCount();
  String coffee = web.arg("coffee");
  if (count && coffee.length()) {
    int i = max(0, activeIndex()) + (coffee == "prev" ? -1 : 1);
    setActive(visibleAt((i % count + count) % count)["id"] | 0);
    view = View::Grind;
  }
  String requested = web.arg("drink");
  if (requested == "next") store["drink"] = ((store["drink"] | 0) + 1) % DRINK_COUNT;
  for (int i = 0; i < DRINK_COUNT; i++) if (requested == DRINKS[i].name) store["drink"] = i;
  touch();
  commitState();
}

// The display is round: the hub can be mounted rotated (cables to the side or the top) and the picture straightened here.
static uint8_t baseRotation = 0;
static void applyRotation() { M5Dial.Display.setRotation((baseRotation + (store["rotation"] | 0)) % 4); }

static void handleSettings() {
  JsonDocument in;
  if (deserializeJson(in, web.arg("plain"))) { web.send(400, "text/plain", "JSON expected"); return; }
  if (in["threshold"].is<float>()) store["threshold"] = constrain(in["threshold"].as<float>(), 2.0f, 2000.0f);
  if (in["drink"].is<const char*>()) {
    for (int i = 0; i < DRINK_COUNT; i++) if (in["drink"] == DRINKS[i].name) store["drink"] = i;
  }
  if (in["lang"].is<const char*>()) store["lang"] = strcmp(in["lang"] | "fr", "en") == 0 ? "en" : "fr";
  if (in["screen_awake"].is<bool>()) store["screen_awake"] = in["screen_awake"].as<bool>();  // keeps the e-ink screen awake, to update it
  if (in["rotation"].is<int>()) { store["rotation"] = ((in["rotation"].as<int>() % 4) + 4) % 4; applyRotation(); }  // quarter turns
  touch();
  commitState();
}

// Long LittleFS operations come after the 10 Hz measurement.
// The client keeps its local history and can retry after the drips.
static bool deferJournal() {
  if (!busyBrewing()) return false;
  web.sendHeader("Retry-After", "5");
  web.send(503, "application/json", "{\"error\":\"brewing\"}");
  return true;
}

static void handleShots() {  // the most recent lines of the log, in a JSON array
  if (deferJournal()) return;
  File f = LittleFS.open("/shots.jsonl", "r");
  if (!f && (!storeLoaded || LittleFS.exists("/shots.jsonl"))) {
    web.send(503, "text/plain", "Shot log unavailable");
    return;
  }
  web.setContentLength(CONTENT_LENGTH_UNKNOWN);
  web.send(200, "application/json", "[");
  if (f) {
    const size_t windowBytes = 48000;
    if (web.arg("all") != "1" && f.size() > windowBytes) { f.seek(f.size() - windowBytes); f.readStringUntil('\n'); }
    bool first = true;
    while (f.available()) {
      // If the pump starts during the transfer, never complete a truncated array.
      snapshotSensors();
      if (pumpRunning()) { f.close(); web.client().stop(); return; }
      String line = f.readStringUntil('\n');
      if (line.length() < 5) continue;
      web.sendContent(first ? line : "," + line);
      first = false;
    }
    f.close();
  }
  web.sendContent("]");
  web.sendContent("");
}

static void handleShot() {  // ?i=0: the most recent, 1: the one before… to browse on the e-ink screen
  if (deferJournal()) return;
  int wanted = web.arg("i").toInt(), count = 0;
  File f = LittleFS.open("/shots.jsonl", "r");
  while (f && f.available()) {
    String line = f.readStringUntil('\n');
    if (line.length() > 10 && line.indexOf("\"k\":") < 0) count++;
  }
  String found;
  if (f && wanted >= 0 && wanted < count) {
    f.seek(0);
    int index = 0;
    while (f.available()) {
      String line = f.readStringUntil('\n');
      if (line.length() <= 10 || line.indexOf("\"k\":") >= 0) continue;
      if (index++ == count - 1 - wanted) { found = line; break; }
    }
  }
  if (f) f.close();
  web.send(200, "application/json", "{\"count\":" + String(count) + ",\"i\":" + String(wanted) + (found.length() ? ",\"shot\":" + found : "") + "}");
}

// A confirmation replaces the skipped cycle in place. A request repeated after
// a network loss therefore can't count the same dose twice.
static void editShot(bool confirm, const Drink* correction = nullptr) {
  if (deferJournal()) return;
  String t = web.arg("t");
  if (!t.length() || t != String(strtoul(t.c_str(), nullptr, 10))) {
    web.send(400, "text/plain", "Timestamp expected"); return;
  }
  uint32_t stamp = strtoul(t.c_str(), nullptr, 10);
  File in = LittleFS.open("/shots.jsonl", "r");
  File out = LittleFS.open("/shots.tmp", "w");
  bool ok = in && out, changed = false, duplicate = false;
  size_t expected = 0, inputSize = in ? in.size() : 0;
  JsonDocument item;
  JsonObject c;
  float adjustment = 0;
  while (ok && in.available()) {
    size_t before = in.position();
    String line = in.readStringUntil('\n');
    if (line.length() < 5 || before + line.length() + 1 != in.position()) { ok = false; break; }
    if (deserializeJson(item, line) || !item["t"].is<uint32_t>()) { ok = false; break; }
    if (!confirm && item["k"] == "milk" && item["ref"] == stamp) continue;
    if (item["t"] == stamp) {
      bool real = item["k"].isNull();
      if (confirm && real) { duplicate = true; break; }
      if ((confirm && item["k"] == "skip" && (item["s"] | 0.0f) >= 12) || (!confirm && real)) {
        if (changed) { ok = false; break; }
        if (correction) {
          // Leave the stock and the measurements alone. The steam marker,
          // if any, is removed by the filter on ref above.
          changed = true;
          item["b"] = correction->name;
          item.remove("inferred");
          if (correction->milk) item["milk"] = true;
          else item.remove("milk");
        } else {
          c = coffeeById(item["c"] | 0);
          if (confirm && (c.isNull() || !item["d"].is<float>())) continue;
          changed = true;
          if (!confirm) {
            adjustment = item["debit"] | (item["d"] | 0.0f);
            continue;
          }
          adjustment = -min(c["stock"] | 0.0f, item["d"].as<float>());
          item.remove("k");
          item.remove("why");
          item["manual"] = true;
          item["partial"] = true;
          item["debit"] = -adjustment;
          if (item["b"] == "Latte" || item["b"] == "Cappuccino") item["milk"] = true;
        }
        if (item.overflowed()) { ok = false; break; }
        line = "";
        if (serializeJson(item, line) != measureJson(item)) { ok = false; break; }
      }
    }
    expected += line.length() + 1;
    ok = out.print(line) == line.length() && out.print('\n') == 1;
  }
  ok = ok && (duplicate || in.position() == inputSize);
  in.close();
  if (!ok || duplicate || !changed) {
    out.close();
    LittleFS.remove("/shots.tmp");
    if (!ok) web.send(507, "text/plain", "Shot log unavailable");
    else if (!duplicate && (confirm || correction)) web.send(404, "text/plain", "Unknown cycle or bag");
    else commitState();
    return;
  }
  if (!replaceChecked(out, expected, "/shots.tmp", "/shots.jsonl")) {
    web.send(507, "text/plain", "Could not update the shot log");
    return;
  }
  if (!c.isNull()) {
    c["stock"] = (c["stock"] | 0.0f) + adjustment;
    if (!confirm && (c["good_t"] | 0U) == stamp) {
      for (const char* key : {"good_d", "good_t", "good_s", "good_y", "good_g"}) c.remove(key);
    }
  }
  uint32_t previous = lastShot["t"] | 0U;
  lastShot.clear();
  loadLastShot();
  countToday();
  if (!confirm && milkSession.contains(stamp)) {
    milkSession.ambiguousUntil = 0;
    milkDismissed = true;
    milkSession.handled = true;
  }
  if (correction && previous == stamp) {
    milkDismissed = !correction->milk;
    if (milkDismissed) milkUntil = 0;
    else if (lastShotAt && machine != Machine::Off && millis() - lastShotAt < QR_MS)
      milkUntil = lastShotAt + QR_MS;
  }
  if (previous != (lastShot["t"] | 0U)) {
    lastShotAt = adviceUntil = resultUntil = milkUntil = 0;
    milkDismissed = true;
  }
  touch();
  commitState();
}

static void handleVib() {  // separate entry point, for tools/calibrate.py
  uint32_t since = legacy.hasArg("since") ? strtoul(legacy.arg("since").c_str(), nullptr, 10) : 0;
  String body = "{\"now\":" + String(millis()) + ",\"threshold\":" + String(store["threshold"] | PUMP_THRESHOLD_MG, 1) + ",\"rows\":[";
  Window copy[HISTORY];
  portENTER_CRITICAL(&historyLock);
  int next = historyNext;
  memcpy(copy, history, sizeof copy);
  portEXIT_CRITICAL(&historyLock);
  bool first = true;
  for (int k = 0; k < HISTORY; k++) {
    const Window& w = copy[(next + k) % HISTORY];
    if (w.ms == 0 || w.ms <= since) continue;
    body += (first ? "[" : ",[") + String(w.ms) + "," + String(w.rms, 1) + "," + String(w.peak, 1) + "]";
    first = false;
  }
  legacy.send(200, "application/json", body + "]}");
}

static void startNetwork() {  // once Wi-Fi is up
  ArduinoOTA.setHostname(HUB_HOSTNAME);  // also starts mDNS
  ArduinoOTA.setPassword(OTA_KEY);
  ArduinoOTA.begin();
  MDNS.addService("http", "tcp", 80);
  configTzTime(TIMEZONE, "pool.ntp.org", "time.google.com");
  web.begin();
  legacy.begin();
  Serial.printf("ok,wifi %s\n", WiFi.localIP().toString().c_str());
}

// ---------- Startup and loop ----------

// Native clients leave Origin out. A web page must come from the hub itself.
static void postRoute(const char* path, void (*handler)()) {
  web.on(path, HTTP_POST, [handler] {
    String origin = web.header("Origin");
    if (origin.length()) {
      String host = web.hostHeader();
      if (host.endsWith(":80")) host.remove(host.length() - 3);
      if (!host.length() || !origin.equalsIgnoreCase("http://" + host)) {
        web.send(403, "text/plain", "Origin refused");
        return;
      }
    }
    handler();
  });
}

void setup() {
  auto cfg = M5.config();
  M5Dial.begin(cfg, true, false);
  Serial.begin(115200);
  M5Dial.Display.setBrightness(120);
  M5Dial.Speaker.setVolume(120);
  cv.setColorDepth(8);
  cv.createSprite(240, 240);

  if (LittleFS.begin(false)) {
    loadStore();
    loadLastShot();
  } else storageError = true;
  baseRotation = M5Dial.Display.getRotation();
  applyRotation();

  imuFound = findImu();
  if (imuFound) {
    setupImu();
    xTaskCreatePinnedToCore(samplerTask, "imu", 4096, nullptr, 3, nullptr, 1);
  }

  WiFi.mode(WIFI_STA);
  wifi.setConfigPortalBlocking(false);
  wifiPortal = !wifi.autoConnect(HUB_SETUP_WIFI);

  static const char* headers[] = {"Origin"};
  web.collectHeaders(headers, 1);
  web.on("/", HTTP_GET, []() { web.send_P(200, "text/html; charset=utf-8", PAGE); });
  web.on("/api/state", HTTP_GET, handleState);
  postRoute("/api/cafes", handleCoffeeSave);
  postRoute("/api/cafes/delete", handleCoffeeDelete);
  postRoute("/api/settings", handleSettings);
  postRoute("/api/select", handleSelect);
  web.on("/api/shots", HTTP_GET, handleShots);
  web.on("/api/shot", HTTP_GET, handleShot);
  postRoute("/api/shots/drink", [] {
    String name = web.arg("drink");
    for (const auto& option : DRINKS) {
      if (name != "Auto" && name == option.name) { editShot(false, &option); return; }
    }
    web.send(400, "text/plain", "Unknown drink");
  });
  postRoute("/api/shots/delete", [] { editShot(false); });
  postRoute("/api/shots/confirm", [] { editShot(true); });
  legacy.on("/vib", handleVib);

  lastEncoder = M5Dial.Encoder.read();
#if SCALE_DRIVER != SCALE_NONE
  xTaskCreatePinnedToCore(bleTask, "ble", 6144, nullptr, 2, nullptr, 0);
#endif
  if (HAS_PLUG) xTaskCreatePinnedToCore(plugTask, "plug", 6144, nullptr, 1, nullptr, 0);
}

void loop() {
  snapshotSensors();
  static uint32_t nextTick = 0, nextSecond = 0, nextBeat = 0;
  static bool online = false;
  static String shownDate;

  wifi.process();
  if (WiFi.status() == WL_CONNECTED) {
    wifiPortal = false;
    // The setup portal uses port 80: wait for it to close before opening the coffee page.
    if (!online && !wifi.getConfigPortalActive()) { online = true; startNetwork(); }
    if (online) {
      ArduinoOTA.handle();
      web.handleClient();
      legacy.handleClient();
    }
  }
  handleInput();

  uint32_t now = millis();
  if (int32_t(now - nextTick) >= 0) {
    nextTick = now + 100;
    snapshotSensors();  // an HTTP request may have taken time
    tickShot();
    // The display only stays on when the machine is, or when someone just touched the hub.
    static bool screenOn = true;
    bool wanted = machine != Machine::Off || wifiPortal || now - lastActivity < SCREEN_SLEEP_MS || now < 30000;
    if (wanted != screenOn) {
      screenOn = wanted;
      M5Dial.Display.setBrightness(wanted ? 120 : 0);
      if (!wanted) M5Dial.Display.fillScreen(TFT_BLACK);
    }
    if (screenOn) draw();
  }
  if (int32_t(now - nextSecond) >= 0) {
    nextSecond = now + 1000;
    Machine previous = machine;
    tickMachine();
    if (machine == Machine::Off && previous != machine) {
      view = View::Grind;
      lastShotAt = milkUntil = resultUntil = adviceUntil = 0;
      milkSession = MilkSession{};
      milkDismissed = true;
    }
    if (lastShotAt && millis() - lastShotAt > QR_MS + MILK_WINDOW_MS)
      lastShotAt = milkUntil = resultUntil = adviceUntil = 0;
    if (!busyBrewing() && timeValid() && (today < 0 || midnight() != todayFrom)) countToday();
    String date = dateLabel();
    if (date != shownDate) { shownDate = date; rev++; }
    static const char* shownMode = "";
    const char* mode = screenMode();  // a delay running out (result, latte) changes the screen too
    if (mode != shownMode) { shownMode = mode; rev++; }
  }
  if (storeDirtyAt && millis() - storeDirtyAt > 2000 && !storeRetry.blocked(millis()) && !busyBrewing()) saveStore();
  if (int32_t(now - nextBeat) >= 0) {
    nextBeat = now + 5000;
    Serial.printf("alive,%lus,wifi=%d,imu=%d,vib=%.1f,scale=%d,plug=%d,machine=%s,bags=%d,heap=%u\n", now / 1000,
                  (int)(WiFi.status() == WL_CONNECTED), imuFound, (float)live.vib, fresh(live.weightAt),
                  fresh(live.powerAt), machineName(), (int)cafes().size(), (unsigned)ESP.getFreeHeap());
  }
  delay(2);
}
