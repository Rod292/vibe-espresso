"""Runs the real detection code of main.cpp on this computer, with simulated sensors.

Build the firmware once (pio run), then: python3 tests/detection.py
"""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "src/main.cpp").read_text()


def section(start, end):
    i = src.index(start)
    return src[i:src.index(end, i)]


# ArduinoJson is the same version as on the hub. The clock, the accelerometer,
# the scale, the LittleFS output and the speaker are simulated.
code = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <string>
#include <cstdint>
#include <ctime>
#include <ArduinoJson.h>
#include "coffee.h"
#include "grinder.h"
#include "learning.h"
#include "plug.h"
#include "scale.h"
#include <map>
#include <atomic>
#include <mutex>
#define portMUX_TYPE std::mutex
#define portMUX_INITIALIZER_UNLOCKED {}
#define portENTER_CRITICAL(m) ((m)->lock())
#define portEXIT_CRITICAL(m) ((m)->unlock())
using namespace std;
using String = string;
uint32_t t, rev;
#define time(ptr) (1800000000U + t / 1000)
uint32_t millis() { return t; }
JsonDocument store;
struct { void tone(int,int) {} } speaker;
struct { decltype(speaker) Speaker; } M5Dial;
struct { void printf(const char*,...) {} } Serial;
bool storageOK = true;
int counted, skipped, marked;
void touch() { rev++; }
bool saveStore() { return true; }
bool appendLine(JsonDocument& e) {
  if (!storageOK) return false;
  if (e["k"] == "skip") skipped++;
  else if (e["k"] == "milk") marked++;
  else counted++;
  return true;
}
bool imuFound = true;
template<class T> T constrain(T v, T a, T b) { return clamp(v,a,b); }
""" + "".join([
    section("static constexpr float TARGET_MIN_S", "// 8-bit sprite"),
    section("struct Live", "// ---------- Accelerometer"),
    section("struct StoreRetry", "static bool saveStore"),
    section("static int daysSince", "static String dateLabel"),
    section("static JsonArray cafes()", "// ---------- Time"),
    section("enum class Machine", "static const char* machineName"),
    section("enum class Phase", "static String signedStep"),
    section("static void logShot()", "// ---------- Hub display"),
    section("enum class View", "static int32_t lastEncoder"),
    section("static const char* screenMode()", "static void coffeeJson"),
    r"""
    struct {
      int status;
      String body;
      String arg(const char*) const { return body; }
      void send(int code, const char*, String) { status = code; }
    } web;
    void commitState() { web.status = 200; }
    """,
    section("static void handleCoffeeSave()", "static void handleCoffeeDelete()")
      .replace("String(duplicate)", "to_string(duplicate)"),
]) + r"""
bool mode(const char* m) { return strcmp(screenMode(), m) == 0; }
bool near(float a, float b) { return fabsf(a - b) < 0.01f; }
// Real packets and replies, without any hardware.
void drivers() {
  uint8_t p[20] = {0x03, 0x0B, 0, 0, 0, 1, '+', 0, 0x0E, 0x10, '+', 0, 0xD7};  // 36.00 g, 2.15 g/s
  auto seal = [&] { p[19] = 0; for (int i = 0; i < 19; i++) p[19] ^= p[i]; };
  ScaleReading r;
  seal(); assert(decodeBookoo(p, 20, r) && near(r.grams, 36) && near(r.flow, 2.15f));
  p[6] = '-'; seal(); assert(decodeBookoo(p, 20, r) && near(r.grams, -36));
  p[19] ^= 1; assert(!decodeBookoo(p, 20, r)); assert(!decodeBookoo(p, 19, r));
  FlowEstimate f; float flow = 0;
  assert(isnan(f.update(0, 1000)));
  for (int i = 1; i <= 80; i++) flow = f.update(0.2f * i, 1000 + 100 * i);
  assert(fabsf(flow - 2) < 0.05f);                                  // 2 g/s from weights alone
  assert(near(f.update(200, 9600), 0));                             // a cup is not coffee
  auto watts = [](const PlugDriver& d, const char* body) { JsonDocument doc; deserializeJson(doc, body); return d.watts(doc); };
  assert(near(watts(PLUG_SHELLY2, R"({"id":0,"output":true,"apower":951.4,"voltage":231.2})"), 951.4f));
  assert(near(watts(PLUG_SHELLY1, R"({"power":48.2,"is_valid":true})"), 48.2f));
  assert(near(watts(PLUG_TASMOTA8, R"({"StatusSNS":{"ENERGY":{"Power":302,"Voltage":230}}})"), 302));
  assert(isnan(watts(PLUG_SHELLY2, R"({"error":"x"})")) && isnan(watts(PLUG_TASMOTA8, "{}")));
}
void otherGrinder();
void reset() {
  shot = Shot{};
  models.clear();
  milkSession = MilkSession{};
  t = 5000;
  counted = skipped = marked = 0;
  lastShotAt = resultUntil = milkUntil = steamSeconds = 0;
  lastShot.clear();
  machine = Machine::Ready;
  live.weightAt = live.powerAt = 0;
  storageOK = true;
  view = View::Grind;
  deserializeJson(store, R"({"active":1,"drink":1,"cafes":[{"id":1,"name":"Costa Rica","stock":100,"dose":18,"grind":15},{"id":2,"name":"Colombia","stock":80}]})");
}
void cycle(int ms, float grams, int scaleAt=0, int rest=5000, bool change=false) {
  for (int dt=0; dt<=ms+rest; dt+=100,t+=100) {
    live.vib = dt <= ms ? 100 : 0;
    if (scaleAt>=0 && dt>=scaleAt) {
      live.weightAt=t;
      live.weight=grams*clamp((dt-4000)/8000.f,0.f,1.f);
      live.flow=0;
    }
    if (change && dt==5000) store["active"]=2;
    tickShot();
  }
}
int post(String data) {
  web.status = 0;
  web.body = data;
  handleCoffeeSave();
  return web.status;
}
int main() {
  drivers();
  if (!REFERENCE_GRINDER) { otherGrinder(); return 0; }
  setenv("TZ","CET-1CEST,M3.5.0,M10.5.0/3",1); tzset();
  t=0;
  assert(daysSince("2027-01-15")==0 && daysSince("2027-01-14")==1);
  assert(daysSince("2026-02-29")==-1);
  StoreRetry retry;
  assert(!retry.blocked(0));
  retry.failed(UINT32_MAX-499); assert(retry.blocked(4499) && !retry.blocked(4500));
  for (int i=0; i<10; i++) retry.failed(1000);
  assert(retry.waitMs==300000 && !retry.blocked(301000));
  publishWeight(2, 1, 200); publishPower(42, 300); snapshotSensors();
  publishWeight(10, 4, 500); publishPower(100, 600);
  assert(live.weight==2 && live.weightAt==200 && live.flow==1 && live.power==42 && live.powerAt==300);
  snapshotSensors(); assert(live.weight==10 && live.flow==4 && live.weightAt==500 && live.powerAt==600);
  publishWeight(NAN, NAN, 0); snapshotSensors(); assert(!live.weightAt && isnan(live.flow));
  reset(); assert(!busyBrewing()); live.vib=40; assert(busyBrewing()); live.vib=0;
  reset();
  store["next"] = 3;
  const char* bag = R"({"name":" Éthiopie Guji ","bag":250,"price":12.35,"creation_id":"test","aromas":"Cacao, thé","methods":"Espresso,Filter","filter_g":16.5,"filter_ml":250,"filter_s":150,"acidity":4,"target_y":36,"estimated":true,"active":true})";
  assert(post(bag)==200 && cafes().size()==3 && activeCoffee()["id"]==3);
  assert(post(bag)==200 && cafes().size()==3);
  assert(post(R"({"name":"ETHIOPIE   guji","bag":250,"creation_id":"other"})")==409 && cafes().size()==3);
  assert(post(R"({"name":"E\u0301thiopie Guji","bag":250})")==409);
  assert(post(R"({"name":"Éthiopie Guji","bag":500})")==200 && cafes().size()==4);
  assert(post(R"({"name":"Éthiopie Guji","bag":250,"allow_duplicate":true})")==200 && cafes().size()==5);
  assert(post(R"({"name":"   "})")==400);
  assert(post(R"({"id":3,"notes":"Délicieux"})")==200 && activeCoffee()["estimated"]==true);
  assert(activeCoffee()["name"]=="Éthiopie Guji" && activeCoffee()["acidity"]==4);
  assert(activeCoffee()["aromas"]=="Cacao, thé" && activeCoffee()["filter_g"]==16.5);
  assert(post(String(R"({"id":3,"aromas":")")+String(179,'a')+R"(é"})")==200);
  assert(activeCoffee()["aromas"].as<JsonString>().size()==179);
  cycle(25000,18); assert(activeCoffee()["estimated"]==true && lastShot["partial"]==true);
  cycle(25000,36); assert(activeCoffee()["estimated"].isNull() && lastShot["target_y"]==36);
  assert(fabs(lastShot["cost"].as<float>() - 0.8892f)<0.00001f);
  assert(post(R"({"id":3,"price":0,"acidity":null,"notes":"","archived":true})")==200);
  assert(archived(coffeeById(3)) && coffeeById(3)["price"].isNull() && coffeeById(3)["notes"].isNull());
  assert(coffeeById(3)["acidity"].isNull() && coffeeById(3)["filter_ml"]==250);
  assert(post(R"({"id":3,"archived":false,"active":true,"estimated":true})")==200);
  assert(activeCoffee()["id"]==3 && activeCoffee()["stock"]==214 && activeCoffee()["estimated"]==true);
  assert(post(R"({"id":3,"grind":14.5})")==200 && activeCoffee()["estimated"].isNull());
  cycle(25000,36); assert(lastShot["cost"].isNull());
  reset(); activeCoffee()["stock"]=0;
  assert(post(R"({"name":"Costa Rica","bag":250})")==200);
  reset(); activeCoffee()["archived"]=true;
  assert(post(R"({"name":"Costa Rica","bag":250})")==200);
  reset(); cycle(21000,0,-1); assert(!counted && skipped==1 && activeCoffee()["stock"]==100);
  reset(); cycle(21000,0); assert(!counted && skipped==1);
  reset(); cycle(21000,4.9); assert(!counted && skipped==1);
  reset(); cycle(11900,36); assert(!counted && skipped==1);
  reset(); cycle(12000,5); assert(counted==1 && lastShot["partial"]==true);
  reset(); cycle(25000,36,2000); assert(counted==1 && lastShot["partial"]==true);
  reset(); cycle(25000,36,15000); assert(!counted && skipped==1);
  reset(); cycle(25000,36,0,2000); cycle(5000,0);
  assert(counted==1 && skipped==1 && activeCoffee()["stock"]==82);
  reset(); cycle(25000,36,0,2000); cycle(26000,36);
  assert(counted==2 && activeCoffee()["stock"]==64);
  reset(); cycle(25000,36,0,5000,true);
  assert(counted==1 && activeCoffee()["stock"]==80 && coffeeById(1)["stock"]==82);
  reset(); storageOK=false; cycle(25000,36); assert(activeCoffee()["stock"]==100 && lastShot.isNull());
  reset(); cycle(25000,36); assert(mode("latte") && lastShot["milk"]==true);
  t=lastShotAt+719999; assert(mode("latte")); t++; assert(mode("idle"));
  reset(); cycle(25000,36); assert(lastShot["b"]=="Latte" && store["drink"]==AUTO_DRINK);
  cycle(26000,36); assert(lastShot["b"]=="Americano" && lastShot["inferred"]==true);
  reset(); store["drink"]=0; cycle(25000,36); steamSeconds=45; tickShot();
  assert(lastShot["b"]=="Espresso" && !marked && mode("shot"));
  reset(); store["drink"]=AUTO_DRINK; cycle(25000,36); assert(mode("shot"));
  cycle(25000,36); assert(counted==2 && !marked);
  steamSeconds=45; tickShot();
  assert(mode("shot") && !marked && lastShot["b"]=="Americano");
  assert(milkSession.count == 2 && milkSession.cups[0].stamp != milkSession.cups[1].stamp);
  assert(pendingUntil(milkSession.ambiguousUntil));
  t+=400000; tickShot(); assert(!marked && pendingUntil(milkSession.ambiguousUntil));
  t+=321000; tickShot(); assert(!marked && !milkSession.ambiguousUntil);
  reset(); store["drink"]=AUTO_DRINK; cycle(25000,36); store["drink"]=0; cycle(25000,36);
  steamSeconds=45; tickShot(); assert(!marked && milkSession.ambiguousUntil && lastShot["b"]=="Espresso");
  reset(); store["drink"]=AUTO_DRINK; cycle(25000,36); store["drink"]=2; cycle(25000,36);
  steamSeconds=45; tickShot(); assert(mode("latte") && !marked && !milkSession.ambiguousUntil);
  reset(); store["drink"]=AUTO_DRINK; cycle(25000,36); t+=360000; cycle(25000,36);
  steamSeconds=45; tickShot(); assert(mode("latte") && marked==1 && lastShot["b"]=="Latte");
  t+=60000; tickShot(); assert(milkUntil==t+720000 && marked==1);
  view=View::Chooser; machine=Machine::Off; assert(mode("idle"));
  reset(); activeCoffee()["target_s"]=35; cycle(25000,36); assert(lastShot["v"]==-1);
  // Tolerance limits included, half marks, large gaps, setting already proven.
  for (auto [ms, next] : {pair{23000,15.f}, {32000,15.f}, {22900,14.5f}, {20000,14.5f},
                           {22300,14.5f}, {20300,14.5f}, {19700,14.f}, {17000,14.f},
                           {16000,13.f}, {13000,12.f}, {32100,15.5f}, {40000,17.f}, {48000,19.f}}) {
    reset(); cycle(ms,36); assert(lastShot["ng"]==next);
  }
  reset(); cycle(28200,36); cycle(19700,37); assert(lastShot["ng"]==14.5f);
  reset(); cycle(25000,36); cycle(13000,36); assert(lastShot["ng"]==14);
  reset(); cycle(25000,36); activeCoffee()["dose"]=16; cycle(13000,32); assert(lastShot["ng"]==12);
  reset(); activeCoffee()["target_s"]=35; cycle(32900,36); assert(lastShot["ng"]==14.5f);
  reset(); activeCoffee()["target_s"]=35; cycle(18000,36); assert(lastShot["ng"]==11);
  reset(); cycle(14000,18); assert(lastShot["partial"]==true && lastShot["ng"].isNull());
  // Learning per bag. Same recipe and three consistent pairs.
  reset(); cycle(40000,36);
  activeCoffee()["grind"]=16; cycle(34000,36);
  activeCoffee()["grind"]=17; cycle(28000,36);
  assert(!modelFor(1,18,36,0));
  activeCoffee()["grind"]=18; cycle(22000,36);
  assert(modelFor(1,18,36,0)==6 && models.at(1).count==3);
  assert(!modelFor(2,18,36,0) && !modelFor(1,17,36,0) && !modelFor(1,18,36,28));
  activeCoffee()["grind"]=19; cycle(16000,36);
  assert(lastShot["learned"]==true && lastShot["ng"]==18);
  cycle(15000,12); assert(!lastShot["learned"] && models.at(1).count==4);
  activeCoffee()["grind"]=20; cycle(20000,36);
  assert(!modelFor(1,18,36,0));  // opposite direction
  reset(); cycle(40000,36); activeCoffee()["grind"]=16; cycle(34000,36);
  activeCoffee()["grind"]=17; cycle(28000,36); activeCoffee()["grind"]=18; cycle(22000,36);
  t+=8*86400000UL; assert(!modelFor(1,18,36,0));
  reset(); cycle(25000,36,0,2000);
  assert(finishingShot() && busyBrewing() && mode("running") && isnan(stopWeight()));
  reset(); cycle(25000,36,0,0);
  live.flow=2; assert(stopWeight()==33);
  live.flow=4; assert(stopWeight()==32);
  live.flow=NAN; assert(isnan(stopWeight()));
  live.flow=2; shot.lostScale=true; assert(isnan(stopWeight()));
  reset(); machine=Machine::Off; live.powerAt=t; live.vib=500; assert(!pumpRunning());
}
// The same shots on another grinder must give the same advice, in its own marks and direction.
void otherGrinder() {
  const float dir = GRINDER_LOWER_IS_FINER ? 1 : -1;
  for (auto [ms, units] : {pair{25000, 0.f}, {22900, -0.5f}, {19700, -1.f}, {16000, -2.f}, {13000, -3.f}, {32100, 0.5f}, {40000, 2.f}}) {
    reset(); activeCoffee()["grind"] = GRINDER_START; cycle(ms, 36);
    assert(near(lastShot["ng"], GRINDER_START + dir * units * 2 * GRINDER_NUDGE));
  }
  // Never outside the dial, whichever way is finer.
  float finest = GRINDER_LOWER_IS_FINER ? GRINDER_MIN : GRINDER_MAX;
  reset(); activeCoffee()["grind"] = finest; cycle(13000, 36);
  assert(near(lastShot["ng"], finest) && grindNudge(lastShot["v"]) * dir < 0);
  // Learning: 6 s per unit, whatever the scale printed on the grinder.
  reset();
  for (int i = 0; i < 4; i++) {
    activeCoffee()["grind"] = grindFromUnits(grindToUnits(GRINDER_START) + i); cycle(40000 - 6000 * i, 36);
  }
  assert(near(modelFor(1, 18, 36, 0), 6));
  assert(post(R"({"name":"New bag"})") == 200 && near(coffeeById(cafes()[2]["id"])["grind"], GRINDER_START));
  assert(post(R"({"id":1,"grind":9999})") == 200 && near(coffeeById(1)["grind"], GRINDER_MAX));
}
"""

# The default settings run every scenario; other grinders run the advice, limits and learning.
VARIANTS = {
    "reference grinder": [],
    "click grinder": ["GRINDER_MIN=60.0f", "GRINDER_MAX=130.0f", "GRINDER_STEP=1.0f", "GRINDER_NUDGE=2.0f",
                      "GRINDER_START=95.0f", "GRINDER_DECIMALS=0"],
    "higher is finer": ["GRINDER_LOWER_IS_FINER=0", "GRINDER_MIN=1.0f", "GRINDER_MAX=40.0f", "GRINDER_STEP=1.0f",
                        "GRINDER_START=20.0f"],
}
headers = next((root / ".pio/libdeps").glob("*/ArduinoJson/src"), None)
if headers is None:
    sys.exit("Build the firmware once first (pio run): the test uses the same ArduinoJson.")
with tempfile.TemporaryDirectory() as temp:
    for number, (name, settings) in enumerate(VARIANTS.items()):
        exe = Path(temp) / f"detection-{number}"
        flags = ["-DIGNORE_LOCAL_CONFIG", f"-DREFERENCE_GRINDER={int(not settings)}"] + [f"-D{s}" for s in settings]
        subprocess.run(["c++", "-std=c++17", *flags, "-I", headers, "-I", root / "src", "-x", "c++", "-", "-o", exe],
                       input=code, text=True, check=True)
        subprocess.run([exe], check=True)
        print(f"OK, {name}")
