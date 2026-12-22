// E-ink screen (Seeed reTerminal E1001, 800×480, black and white).
// Shows what the hub says (http://espresso-hub.local/api/state): standby, curve of the last shot,
// list of coffees while choosing, latte screen. Only redraws when the hub announces a change.
// Without a known Wi-Fi it opens its own network, SCREEN_SETUP_WIFI, so that you can give it yours.

#include <Arduino.h>
#include <ArduinoJson.h>
#include <ArduinoOTA.h>
#include "ota_local.h"
#include <ESPmDNS.h>
#include <GxEPD2_BW.h>
#include <HTTPClient.h>
#include <SPI.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <WiFiManager.h>
#include <Wire.h>
#include <qrcode.h>
#include <driver/rtc_io.h>
#include <esp_sleep.h>

#include "../../config.h"
#include "../../shared/fonts.h"

static constexpr int EPD_SCK = 7, EPD_MOSI = 9, EPD_CS = 10, EPD_DC = 11, EPD_RST = 12, EPD_BUSY = 13;
static constexpr int BATTERY_ADC = 1, BATTERY_ENABLE = 21, LED = 6;
static constexpr int KEY_GREEN = 3, KEY_RIGHT = 4, KEY_LEFT = 5;  // on top: left arrow, right arrow, green
static constexpr int W = 800, H = 480, M = 28;  // M: margin
static constexpr uint16_t K = GxEPD_BLACK, P = GxEPD_WHITE;
static const char* FIRMWARE = "1.0.0";

static SPIClass hspi(HSPI);
static GxEPD2_BW<GxEPD2_750_GDEY075T7, GxEPD2_750_GDEY075T7::HEIGHT> display(
    GxEPD2_750_GDEY075T7(EPD_CS, EPD_DC, EPD_RST, EPD_BUSY));
static WiFiManager wifi;
static JsonDocument state;

// ---------- Battery mode ----------
// Machine off: the screen sleeps and its picture stays without using any power. It wakes every 5 min
// to see whether the machine was switched on, and at once on the green button or the right arrow.
static constexpr uint64_t SLEEP_US = 5ULL * 60 * 1000000;
static constexpr uint32_t WEATHER_EVERY_WAKES = 6;   // weather refreshed every 30 min
RTC_DATA_ATTR static uint32_t rtcWakes = 0, rtcHubV = 0, rtcDial = 0, rtcFails = 0;
RTC_DATA_ATTR static int8_t rtcEn = -1;              // language kept while asleep: 0 French, 1 English, -1 not known yet
static bool en = false;                              // screen language, given by the hub (state["lang"])
#define L(fr, e) String(en ? (e) : (fr))
RTC_DATA_ATTR static uint8_t rtcMode = 0;            // screen shown before sleeping: 1 weather, 2 weather without the hub
// Deliberate glance only. Changes announced by the hub don't extend it.
static uint32_t coffeeUntil = 0;
static bool pendingUntil(uint32_t deadline) { return deadline && int32_t(deadline - millis()) > 0; }
RTC_DATA_ATTR static char cachedWeather[3072] = {};  // keeps the last forecast during deep sleep
static bool staleWeather = false;
static uint32_t awakeUntil = 0;                      // no sleep before this (after power-up)

static void deepSleep() {
  rtcWakes++;
  rtc_gpio_pullup_en(GPIO_NUM_3); rtc_gpio_pulldown_dis(GPIO_NUM_3);
  rtc_gpio_pullup_en(GPIO_NUM_4); rtc_gpio_pulldown_dis(GPIO_NUM_4);
  esp_sleep_enable_ext0_wakeup(GPIO_NUM_3, 0);                           // green button
  esp_sleep_enable_ext1_wakeup(1ULL << 4, ESP_EXT1_WAKEUP_ANY_LOW);      // right arrow
  esp_sleep_enable_timer_wakeup(SLEEP_US);
  Serial.println("sleep");
  Serial.flush();
  esp_deep_sleep_start();
}
static JsonDocument weather;   // last reply from Open-Meteo
static uint32_t weatherRev = 0;

// Weather, shown when the machine is off or the hub is away. Open-Meteo: free, no account.
static const char* WEATHER_URL =
    "https://api.open-meteo.com/v1/forecast?latitude=" WEATHER_LATITUDE "&longitude=" WEATHER_LONGITUDE
    "&current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m,is_day"
    "&hourly=temperature_2m,precipitation_probability,weather_code&forecast_hours=13"
    "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max&forecast_days=4"
    "&timezone=auto";
static int battery = 100;

// ---------- Text ----------

static String latin1(const String& utf8) {  // the fonts cover Latin-1; anything else becomes "?"
  String out;
  for (size_t i = 0; i < utf8.length(); i++) {
    uint8_t c = utf8[i];
    if (c < 0x80) out += (char)c;
    else if ((c == 0xC2 || c == 0xC3) && i + 1 < utf8.length()) out += (char)((c == 0xC3 ? 0x40 : 0) + (uint8_t)utf8[++i]);
    else { out += '?'; while (i + 1 < utf8.length() && ((uint8_t)utf8[i + 1] & 0xC0) == 0x80) i++; }
  }
  return out;
}

static int widthOf(const GFXfont* font, const String& s) {
  int16_t x, y; uint16_t w, h;
  display.setFont(font);
  display.getTextBounds(latin1(s), 0, 0, &x, &y, &w, &h);
  return x + w;
}

enum Align { Left, Center, Right };

// Writes s with its baseline at y; returns the x where it ends.
static int put(int x, int y, const GFXfont* font, const String& s, uint16_t color = K, Align align = Left) {
  int w = widthOf(font, s);
  if (align == Center) x -= w / 2;
  if (align == Right) x -= w;
  display.setFont(font);
  display.setTextColor(color);
  display.setCursor(x, y);
  display.print(latin1(s));
  return x + w;
}

// Limit in pixels, keeping UTF-8 characters whole.
static String fit(const GFXfont* font, String s, int pixels) {
  if (widthOf(font, s) <= pixels) return s;
  do {
    int i = s.length() - 1;
    while (i > 0 && (uint8_t(s[i]) & 0xC0) == 0x80) --i;
    s.remove(i);
  } while (s.length() && widthOf(font, s + "...") > pixels);
  return s + "...";
}

static String comma(float v, int decimals = 1) {
  String s(v, decimals);
  if (!en) s.replace(".", ",");
  return s;
}

static String marks(float value) { return comma(value, state["grinder"]["decimals"] | 1); }  // grinder setting

static String upper(String s) {
  s.toUpperCase();
  s.replace("é", "É"); s.replace("è", "È"); s.replace("ê", "Ê"); s.replace("à", "À"); s.replace("ç", "Ç");
  s.replace("ô", "Ô"); s.replace("î", "Î"); s.replace("ù", "Ù"); s.replace("û", "Û");
  return s;
}

// ---------- Shared elements ----------

static void batteryIcon(int x, int y, uint16_t color) {
  display.drawRect(x, y, 34, 16, color);
  display.drawRect(x + 1, y + 1, 32, 14, color);
  display.fillRect(x + 35, y + 4, 3, 8, color);
  int full = (battery + 10) / 20;
  for (int i = 0; i < full; i++) display.fillRect(x + 4 + i * 5, y + 4, 4, 8, color);
}

static String localDate() {
  time_t now = time(nullptr);
  if (now < 1700000000) return "";
  static const char* days[2][7] = {{"DIM", "LUN", "MAR", "MER", "JEU", "VEN", "SAM"}, {"SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"}};
  static const char* months[2][12] = {{"JANV", "FÉVR", "MARS", "AVR", "MAI", "JUIN", "JUIL", "AOÛT", "SEPT", "OCT", "NOV", "DÉC"},
                                      {"JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"}};
  struct tm t;
  localtime_r(&now, &t);
  char buf[24];
  snprintf(buf, sizeof buf, "%s %d %s", days[en][t.tm_wday], t.tm_mday, months[en][t.tm_mon]);
  return buf;
}

static void topBar(const String& pill, const String& middle, bool inverted = false) {
  uint16_t ink = inverted ? P : K, bg = inverted ? K : P;
  if (inverted) display.fillRect(0, 0, W, 44, K);
  int w = widthOf(&MonoBold13, pill) + 20;
  display.fillRect(M, 10, w, 24, ink);
  put(M + 10, 27, &MonoBold13, pill, bg);
  put(M + w + 16, 27, &Mono13, fit(&Mono13, middle, 555 - w), ink);
  batteryIcon(W - M - 38, 14, ink);
  String date = localDate();
  put(W - M - 54, 27, &Mono13, date.length() ? date : String(state["date"] | ""), ink, Right);
  display.fillRect(0, 42, W, 2, K);
}

static void stockBar(int x, int y, int w, int h, float fraction, uint16_t color) {
  int full = roundf(10 * constrain(fraction, 0.0f, 1.0f));
  int gap = 4, seg = (w - 9 * gap) / 10;
  for (int i = 0; i < 10; i++) {
    int sx = x + i * (seg + gap);
    if (i < full) display.fillRect(sx, y, seg, h, color);
    else { display.drawRect(sx, y, seg, h, color); display.drawRect(sx + 1, y + 1, seg - 2, h - 2, color); }
  }
}

static void hatch(int x, int y, int w, int h) {  // 45° hatching, two pixels out of six
  for (int j = 0; j < h; j++)
    for (int i = 0; i < w; i++)
      if ((i + j) % 6 < 2) display.drawPixel(x + i, y + j, K);
}

static String signedStep(JsonObject s) {  // "-3", "+1": from the grind of the shot to the suggested one
  JsonObject grinder = state["grinder"];
  float least = (s["v"] | 0) * (grinder["nudge"] | 1.0f) * ((grinder["lower_is_finer"] | true) ? 1 : -1);
  float step = s["g"].is<float>() && s["ng"].is<float>() ? s["ng"].as<float>() - s["g"].as<float>() : least;
  if (step * least <= 0) step = least;
  return (step > 0 ? "+" : "") + String(step, step == roundf(step) ? 0 : (int)(grinder["decimals"] | 1));
}

static String verdictText(int v) { return v > 0 ? L("trop lent", "too slow") : v < 0 ? L("trop rapide", "too fast") : L("dans la cible", "on target"); }

static String origin(JsonObject c) {
  String s = c["origin"] | "";
  int days = c["roast_days"] | -1;
  if (days >= 0) s += String(s.length() ? " · " : "") + (en ? "roasted " + String(days) + (days == 1 ? " day ago" : " days ago") : "torréfié il y a " + String(days) + (days > 1 ? " jours" : " jour"));
  return s;
}

// ---------- Standby screen ----------

static String goalTime(JsonObject c) {
  return c["target_s"].is<float>() ? comma(c["target_s"], 0) + " s" : String("25-30 s");
}

static String joined(String a, String b) {
  if (!a.length()) return b;
  return b.length() ? a + " · " + b : a;
}

static String profileList(const char* raw, bool methods, int count = 3) {
  // Bags keep their aromas as free text and their methods in English.
  String result, word;
  for (const char* p = raw; ; ++p) {
    if (*p && *p != ',') { word += *p; continue; }
    word.trim();
    if (word.length()) {
      if (methods && !en) {
        if (word == "Filter") word = "Filtre";
        else if (word == "French Press") word = "Piston";
      }
      result = joined(result, word);
      word = "";
      if (--count == 0) break;
    }
    if (!*p) break;
  }
  return result;
}

static String grindStatus(JsonObject c) {
  float dose = c["dose"] | 18.0f;
  float goal = c["target_y"] | (2 * dose), time = c["target_s"] | 0.0f;
  float seconds = c["good_s"] | 0.0f;
  bool comparable = c["good_g"].is<float>() && fabsf(c["good_g"].as<float>() - (c["grind"] | 0.0f)) < 0.5f * (state["grinder"]["nudge"] | 0.5f) &&
                    fabsf((c["good_d"] | dose) - dose) < 0.1f &&
                    fabsf((c["good_y"] | 0.0f) - goal) <= goal * 0.1f &&
                    (time > 0 ? fabsf(seconds - time) <= 2 : seconds >= 23 && seconds <= 32);
  if (c["estimated"] | false) return L("ESTIMATION INITIALE", "INITIAL ESTIMATE");
  if (comparable) return L("RÉGLAGE VALIDÉ", "PROVEN SETTING");
  return L("RÉGLAGE À TESTER", "TEST THIS SETTING");
}

static String suggestedMethods(JsonObject c) {
  String listed = profileList(c["methods"] | "", true);
  if (listed.length()) return listed;
  String level = c["roast_level"] | "";
  if (level == "light" || level == "medium-light") return L("Filtre · Americano", "Filter · Americano");
  if (level == "dark" || level == "medium-dark") return "Espresso · Cappuccino";
  return "Espresso · Latte";
}

static String restLabel(JsonObject c) {
  String level = c["roast_level"] | "";
  bool light = level == "light" || level == "medium-light";
  bool dark = level == "dark" || level == "medium-dark";
  int age = c["roast_days"] | -1;
  int low = c["rest_min"] | (light ? 10 : dark ? 3 : 7);
  int high = c["rest_max"] | (light ? 42 : dark ? 21 : 30);
  if (age < 0) return "";
  if (age < low) return L("Repos conseillé encore ", "Rest for another ") + String(low - age) + L(" j", " d");
  if (low && high >= low && age <= high) return L("Maturité conseillée", "In the brew window");
  return L("Torréfaction J+", "Roast day +") + String(age);
}

static String grams(float value) {
  return comma(value, value == roundf(value) ? 0 : 1) + " g";
}

static void recipeColumn(int x, const String& label, const String& value) {
  put(x, 336, &Mono13, label);
  const GFXfont* f = widthOf(&GroteskBold46, value) <= 154 ? &GroteskBold46 : &GroteskBold30;
  put(x - 1, 389, f, fit(f, value, 154));
}

static bool chooseMilk() {
  return state["milk_candidates"].as<JsonArray>().size() > 1;
}

// Steam alone doesn't tell which cup. The choice stays with the user.
static void milkChoice(int y) {
  display.fillRect(0, y, W, H - y, K);
  put(M, y + 27, &GroteskBold21, L("Quelle tasse a reçu le lait ?", "Which cup got the milk?"), P);
  put(M, y + 50, &Mono13, L("CHOISIS LE CAFÉ DANS L'APP AVANT D'AJOUTER LA PHOTO", "CHOOSE THE SHOT IN THE APP BEFORE ADDING A PHOTO"), P);
}

static void drawIdle() {
  String m = state["machine"] | "unknown";
  String pill = m == "ready" ? L("PRÊTE", "READY") : m == "heating" ? L("CHAUFFE", "HEATING") : m == "off" ? L("ÉTEINTE", "OFF") : L("PRISE ABSENTE", "NO PLUG");
  String controls = L("< > CAFÉ    VERT / BOISSON    MAINTENIR / FICHE", "< > COFFEE    GREEN / DRINK    HOLD / PROFILE");
  topBar(pill, controls, m == "heating");

  JsonObject c = state["coffee"];
  if (c.isNull()) {
    put(M, 150, &GroteskBold46, L("Quel café aujourd'hui ?", "What's brewing today?"));
    put(M, 203, &GroteskBold21, L("Ajoute un sachet dans l'onglet Cafés de l'app.", "Add a bag in the Coffees tab of the app."));
    put(M, 244, &Grotesk17, L("Ou ouvre cette page sur ton téléphone", "Or open this page on your phone"));
    put(M, 276, &MonoBold18, "http://" + String(state["ip"] | HUB_HOSTNAME ".local"));
    return;
  }

  const int panel = 530, span = panel - 2 * M;
  String roaster = c["roaster"] | "", place = joined(c["origin"] | "", c["region"] | "");
  String name = c["name"] | "";
  String aromas = profileList(c["aromas"] | "", false);
  String methods = suggestedMethods(c);
  String detail = joined(c["variety"] | "", c["process"] | "");
  if (!detail.length()) detail = c["altitude"] | "";

  put(M, 78, &MonoBold13, fit(&MonoBold13, upper(roaster.length() ? roaster : L("CAFÉ EN COURS", "CURRENT COFFEE")), span - 150));
  put(panel - M, 78, &Mono13, upper(state["drink"] | "Espresso"), K, Right);
  const GFXfont* title = widthOf(&GroteskBold60, name) <= span ? &GroteskBold60 : &GroteskBold46;
  put(M - 2, 144, title, fit(title, name, span));
  String provenance = joined(place, detail);
  String withRest = joined(provenance, restLabel(c));
  put(M, 178, &Grotesk17, fit(&Grotesk17, widthOf(&Grotesk17, withRest) <= span ? withRest : provenance, span));
  // No aromas filled in: show the suggested methods.
  String feature = aromas.length() ? aromas : methods;

  const GFXfont* notesFont = widthOf(&GroteskBold30, feature) <= span ? &GroteskBold30 : &GroteskBold21;
  put(M, 229, notesFont, fit(notesFont, feature, span));
  String context = aromas.length() ? L("À essayer   ", "Try   ") + methods : L("Méthodes suggérées", "Suggested methods");
  if (m == "heating") {
    context = L("Pèse les grains et prépare ta tasse pendant la chauffe.", "While heating, weigh your beans and prepare the cup.");
  } else if (m == "ready") {
    context = L("Répartis, tasse à plat et fixe le porte-filtre.", "Distribute, tamp and lock in the portafilter.");
  }
  put(M, 263, &GroteskBold17, fit(&GroteskBold17, context, span));

  float dose = c["dose"] | 18.0f;
  display.fillRect(M, 292, span, 2, K);
  recipeColumn(M, "DOSE", grams(dose));
  recipeColumn(192, L("EN TASSE", "IN CUP"), grams(c["target_y"] | (2 * dose)));
  recipeColumn(356, L("TEMPS VISÉ", "BREW TIME"), goalTime(c));

  // Black panel. The grind and the next action stay readable from a distance.
  const int left = panel + 24, rail = W - M - left;
  display.fillRect(panel, 44, W - panel, 372, K);
  put(left, 78, &MonoBold13, L("MOUTURE  /  ", "GRIND  /  ") + upper(state["grinder"]["name"] | ""), P);
  String grind = marks(c["grind"] | 0.0f);
  const GFXfont* dialFont = widthOf(&Doto104, grind) <= rail ? &Doto104 : &Doto84;
  put(left - 4, 176, dialFont, grind, P);
  put(left, 205, &MonoBold13, grindStatus(c), P);
  display.drawFastHLine(left, 228, rail, P);
  bool scale = state["sensors"]["scale"] | false;
  float stock = c["stock"] | 0.0f, bag = c["bag"] | 250.0f;
  int cups = int(stock / max(1.0f, dose));
  put(left, 260, &Mono13, scale ? L("BALANCE CONNECTÉE", "SCALE CONNECTED") : L("BALANCE ABSENTE", "SCALE OFFLINE"), P);
  String next = !cups ? L("Vérifie ton stock.", "Check your stock.") :
      !scale ? L("Allume la balance.", "Turn on the scale.") :
      m == "heating" ? L("Attends la fin de chauffe.", "Wait for heat-up.") :
      L("Pose la tasse et tare.", "Place the cup and tare.");
  put(left, 294, &GroteskBold17, fit(&GroteskBold17, next, rail), P);
  display.drawFastHLine(left, 325, rail, P);
  put(left, 360, &GroteskBold17, grams(roundf(stock)), P);
  put(W - M, 360, &Mono13, String(cups) + (cups == 1 ? L(" CAFÉ", " CUP") : L(" CAFÉS", " CUPS")), P, Right);
  stockBar(left, 376, rail, 16, bag > 0 ? stock / bag : 0, P);

  if (chooseMilk()) { milkChoice(416); return; }
  display.fillRect(0, 416, W, 2, K);
  JsonObject last = state["last"];
  if (!last.isNull() && last["c"] == c["id"]) {
    int x = put(M, 454, &MonoBold13, L("DERNIER SHOT", "LAST SHOT")) + 16;
    bool partial = (last["partial"] | false) || (last["manual"] | false) || !last["y"].is<float>();
    String line = last["y"].is<float>() ? grams(last["y"]) + L(" en ", " in ") : String();
    line += comma(last["s"] | 0.0f) + " s · " + (partial ? L("à vérifier", "check weight") : verdictText(last["v"] | 0));
    int v = last["v"] | 0;
    if (!partial && v && last["ng"].is<float>() && last["g"] == c["grind"]) {
      line += String(v > 0 ? L(" · plus gros ", " · coarser ") : L(" · plus fin ", " · finer ")) + marks(last["ng"]);
    }
    put(x, 455, &GroteskBold17, fit(&GroteskBold17, line, 616 - x));
  } else {
    put(M, 454, &Mono13, fit(&Mono13, L("À ESSAYER   ", "TRY   ") + upper(methods), 568));
  }
  put(W - M, 454, &Mono13, String(state["today"] | 0) + L(" AUJOURD'HUI", " TODAY"), K, Right);
}

// The profile opens locally. A long press sends no selection to the hub.
static String roastLevel(String level) {
  if (level == "light") return L("Claire", "Light");
  if (level == "medium-light") return L("Moyenne claire", "Medium light");
  if (level == "medium") return L("Moyenne", "Medium");
  if (level == "medium-dark") return L("Moyenne foncée", "Medium dark");
  if (level == "dark") return L("Foncée", "Dark");
  return "";
}

static void profileRow(int y, const String& title, const String& value) {
  put(M, y, &Mono13, title);
  put(164, y, &GroteskBold17, fit(&GroteskBold17, value, 295));
}

static void drawProfile() {
  JsonObject c = state["coffee"];
  topBar(L("FICHE CAFÉ", "COFFEE PROFILE"), upper(c["roaster"] | ""));
  const int panel = 480, left = panel + M, span = W - M - left;
  put(M, 112, &GroteskBold46, fit(&GroteskBold46, c["name"] | "", panel - 2 * M));
  put(M, 150, &Grotesk17, fit(&Grotesk17, joined(c["origin"] | "", c["region"] | ""), panel - 2 * M));
  display.drawFastHLine(M, 176, panel - 2 * M, K);
  int y = 216;
  auto row = [&](const String& label, const String& value) {
    if (value.length() && y < 406) { profileRow(y, label, value); y += 37; }
  };
  row(L("VARIÉTÉ", "VARIETY"), c["variety"] | "");
  row(L("PROCÉDÉ", "PROCESS"), c["process"] | "");
  row("ALTITUDE", c["altitude"] | "");
  row(L("TORRÉFACTION", "ROAST"), joined(roastLevel(c["roast_level"] | ""), c["roast"] | ""));
  row(L("REPOS", "REST"), restLabel(c));
  row(L("CALIBRE", "BEAN SIZE"), c["bean_size"] | "");
  if (y < 330) {
    float dose = c["dose"] | 18.0f;
    row(L("RECETTE", "RECIPE"), grams(dose) + " > " + grams(c["target_y"] | (2 * dose)) + " · " + goalTime(c));
    row(upper(state["grinder"]["name"] | "Grind"), marks(c["grind"] | 0.0f) + " · " + grindStatus(c));
  }

  display.fillRect(panel, 44, W - panel, 384, K);
  put(left, 82, &MonoBold13, L("ARÔMES", "FLAVOURS"), P);
  String aromas = profileList(c["aromas"] | "", false);
  if (!aromas.length()) aromas = L("À noter dans l'app", "Add notes in the app");
  int split = aromas.length();
  if (widthOf(&GroteskBold21, aromas) > span) {
    for (int i = aromas.length() - 1; i > 0; --i) {
      if (aromas[i] == ' ' && widthOf(&GroteskBold21, aromas.substring(0, i)) <= span) { split = i; break; }
    }
  }
  put(left, 119, &GroteskBold21, fit(&GroteskBold21, aromas.substring(0, split), span), P);
  if (split < (int)aromas.length())
    put(left, 146, &GroteskBold21, fit(&GroteskBold21, aromas.substring(split + 1), span), P);

  const char* keys[] = {"acidity", "body", "sweetness"};
  const String labels[] = {L("Acidité", "Acidity"), L("Corps", "Body"), L("Sucrosité", "Sweetness")};
  int sy = 185;
  for (int i = 0; i < 3; i++) {
    int score = c[keys[i]] | 0;
    if (score < 1 || score > 5) continue;
    put(left, sy, &Grotesk17, labels[i], P);
    for (int j = 0; j < 5; j++) {
      int x = W - M - 126 + j * 26;
      if (j < score) display.fillRect(x, sy - 12, 22, 12, P);
      else display.drawRect(x, sy - 12, 22, 12, P);
    }
    sy += 30;
  }
  display.drawFastHLine(left, 270, span, P);
  String methods = suggestedMethods(c);
  put(left, 302, &Mono13, L("À ESSAYER", "TRY"), P);
  put(left, 330, &GroteskBold17, fit(&GroteskBold17, methods, span), P);
  if (c["filter_g"].is<float>() && c["filter_ml"].is<float>()) {
    put(left, 365, &Mono13, L("FILTRE", "FILTER"), P);
    String recipe = grams(c["filter_g"]) + " / " + comma(c["filter_ml"], 0) + " ml";
    int sec = c["filter_s"] | 0;
    if (sec > 0) recipe += " · " + String(sec / 60) + (sec % 60 < 10 ? ":0" : ":") + String(sec % 60);
    put(left, 394, &GroteskBold17, fit(&GroteskBold17, recipe, span), P);
  }
  display.fillRect(0, 426, W, 2, K);
  put(M, 460, &MonoBold13, L("APPUIE POUR REVENIR", "PRESS TO RETURN"));
  put(W - M, 460, &Mono13, L("RETOUR AUTOMATIQUE APRÈS 45 S", "AUTO RETURN AFTER 45 S"), K, Right);
}

// Show a steady estimate to the nearest gram. The hub has the live value, without e-ink lag.
static int stopGuide() {
  if (!(state["sensors"]["scale"] | false) || (state["live"]["dripping"] | false)) return 0;
  float goal = state["coffee"]["target_y"] | (2.0f * (state["coffee"]["dose"] | 18.0f));
  float stop = state["live"]["stop_g"] | 0.0f;
  if (stop <= 0 || stop < goal - 4.1f || roundf(stop) >= goal || (state["live"]["yield_g"] | 0.0f) < 3) return 0;
  return (int)roundf(stop);
}

static void drawRunning() {
  JsonObject c = state["coffee"];
  bool dripping = state["live"]["dripping"] | false;
  topBar(dripping ? L("FIN DE PESÉE", "FINAL WEIGHT") : L("EXTRACTION", "BREWING"),
         joined(upper(c["name"] | ""), upper(state["drink"] | "Espresso")));
  float dose = c["dose"] | 18.0f, goal = c["target_y"] | (dose * 2);
  bool scale = state["sensors"]["scale"] | false;
  int stop = stopGuide();
  bool measured = dripping && scale && state["live"]["yield_g"].is<float>();
  String label = dripping ? (measured ? L("DERNIÈRE MESURE", "LATEST READING") : L("PESÉE EN COURS", "WEIGHING")) :
                 stop ? L("ARRÊT CONSEILLÉ VERS", "SUGGESTED STOP NEAR") : L("OBJECTIF EN TASSE", "TARGET IN CUP");
  put(M, 113, &MonoBold18, label);
  if (dripping && !measured) {
    put(M, 226, &GroteskBold60, L("Patiente...", "Please wait..."));
  } else {
    String value = measured ? comma(state["live"]["yield_g"].as<float>()) : stop ? String(stop) : comma(goal);
    const GFXfont* f = widthOf(&Doto128, value) <= 412 ? &Doto128 : &Doto104;
    int x = put(M - 4, 247, f, value);
    put(x + 10, 247, &GroteskBold30, "g");
  }
  String hint = dripping ? L("Attends quelques secondes.", "Wait a few seconds.") :
                !scale ? L("Balance déconnectée", "Scale disconnected") :
                stop ? L("Objectif en tasse  ", "In-cup target  ") + grams(goal) :
                L("Suis le chrono sur le Dial.", "Watch the timer on the Dial.");
  put(M, 329, &GroteskBold30, fit(&GroteskBold30, hint, 463));
  display.fillRect(518, 82, 2, 267, K);
  put(554, 115, &Mono13, L("TEMPS VISÉ", "BREW TIME"));
  put(552, 174, &GroteskBold46, goalTime(c));
  put(554, 244, &Mono13, "DOSE");
  put(552, 303, &GroteskBold46, grams(dose));
  display.fillRect(0, 390, W, 90, K);
  String action = !scale ? L("Vérifie la connexion de la balance.", "Check the scale connection.") :
                  dripping ? L("Laisse la tasse sur la balance pour les dernières gouttes.", "Leave the cup on the scale for the final drops.") :
                  stop ? L("Surveille le poids sur le Dial et coupe la pompe à la main.", "Watch the weight on the Dial and stop the pump manually.") :
                  L("Surveille le poids et arrête la pompe à la main.", "Watch the weight and stop the pump manually.");
  String detail = !scale ? L("SANS GAIN MESURÉ, AUCUNE DOSE DÉCOMPTÉE", "NO DOSE IS DEDUCTED WITHOUT MEASURED GAIN") :
                  dripping ? L("RÉSULTAT 4 S APRÈS LA FIN DE LA POMPE", "RESULT 4 S AFTER THE PUMP STOPS") :
                  stop ? L("LE REPÈRE TIENT COMPTE DU DÉBIT ET DES DERNIÈRES GOUTTES", "THE ESTIMATE ALLOWS FOR FLOW AND THE FINAL DROPS") :
                  L("LE POIDS EN DIRECT SE LIT SUR LE DIAL", "READ THE LIVE WEIGHT ON THE DIAL");
  put(M, 428, &GroteskBold21, action, P);
  put(M, 457, &Mono13, detail, P);
}

// ---------- After the shot: the curve ----------

static void thickLine(int x0, int y0, int x1, int y1) {
  for (int d = -2; d <= 2; d++) { display.drawLine(x0, y0 + d, x1, y1 + d, K); display.drawLine(x0 + d, y0, x1 + d, y1, K); }
}

static void drawShot() {
  JsonObject last = state["last"];
  String head = upper(last["n"] | (en ? "NO COFFEE" : "SANS CAFÉ"));
  if (last["g"].is<float>()) head += L(" · MOUTURE ", " · GRIND ") + marks(last["g"]);
  head += " · " + comma(last["d"] | 18.0f, 0) + " G";
  topBar(L("SHOT TERMINÉ", "SHOT DONE"), head);

  float seconds = last["s"] | 0.0f, yield = last["y"] | 0.0f;
  JsonArray w = last["w"];
  const int gx = 68, gy = 84, gw = 450, gh = 220;
  if (w.size() > 1) {
    float low = 25, high = 30;
    if (last["target_s"].is<float>()) {
      low = max(0.0f, last["target_s"].as<float>() - 2);
      high = last["target_s"].as<float>() + 2;
    }
    float tMax = max(max(45.0f, high + 1), ceilf((seconds + 4) / 5) * 5);
    float wMax = max(40.0f, ceilf((yield + 1) / 10) * 10);
    auto px = [&](float t) { return gx + int(gw * t / tMax); };
    auto py = [&](float g) { return gy + gh - int(gh * constrain(g / wMax, 0.0f, 1.0f)); };

    // Legend
    display.fillRect(gx, 60, 26, 5, K);
    int lx = put(gx + 34, 68, &Mono13, L("POIDS (G)", "WEIGHT (G)")) + 22;
    for (int i = 0; i < 26; i += 7) display.fillRect(lx + i, 61, 3, 3, K);
    lx = put(lx + 34, 68, &Mono13, L("GOUTTES", "DRIPS")) + 22;
    hatch(lx, 56, 26, 13);
    put(lx + 34, 68, &Mono13, L("CIBLE ", "TARGET ") + goalTime(last));

    hatch(px(low), gy, px(high) - px(low), gh);

    // Axes and ticks
    display.fillRect(gx, gy, 2, gh, K);
    display.fillRect(gx, gy + gh, gw, 2, K);
    for (int x = gx; x < gx + gw; x += 8) display.drawPixel(x, py(wMax / 2), K);
    put(gx - 8, py(0) + 4, &Mono11, "0", K, Right);
    put(gx - 8, py(wMax / 2) + 4, &Mono11, String((int)(wMax / 2)), K, Right);
    put(gx - 8, py(wMax) + 8, &Mono11, String((int)wMax), K, Right);
    for (int t = 0; t <= tMax; t += 10) put(px(t), gy + gh + 20, &Mono11, t + 10 > tMax ? String(t) + " s" : String(t), K, Center);

    // The first sample is taken after 1 s of pump. The dot marks
    // the interpolated stop; the dashes after it are only the last drops.
    int previousX = gx, previousY = py(0);
    for (size_t i = 0; i < w.size() && i + 1 <= tMax; ++i) {
      int x = px(i + 1), y = py(w[i].as<int>() / 10.0f);
      if (i + 1 <= seconds) thickLine(previousX, previousY, x, y);
      else {
        if (i <= seconds) {
          int endX = px(seconds), endY = previousY + int((seconds - i) * (y - previousY));
          thickLine(previousX, previousY, endX, endY);
          display.fillCircle(endX, endY, 8, P);
          display.fillCircle(endX, endY, 6, K);
        }
        display.fillCircle(x, y, 2, K);
      }
      previousX = x;
      previousY = y;
    }
  } else {
    put(gx, 190, &GroteskBold30, L("Pas de courbe", "No curve"));
    put(gx, 222, &Grotesk17, L("La balance était éteinte pendant ce shot.", "The scale was off during this shot."));
  }

  // Figures
  const int rx = 550;
  display.fillRect(rx, 44, 2, chooseMilk() ? 300 : 360, K);
  put(rx + 18, 80, &Mono13, L("TEMPS DE POMPE", "PUMP TIME"));
  int nx = put(rx + 12, 162, seconds >= 100 ? &Doto46 : &Doto64, comma(seconds));
  put(nx + 6, 162, &MonoBold18, "s");
  if (last["y"].is<float>()) {
    put(rx + 18, 204, &Mono13, L("EN TASSE", "IN THE CUP"));
    nx = put(rx + 14, 266, &Doto64, comma(yield));
    put(nx + 6, 266, &MonoBold18, "g");
    float dose = last["d"] | 18.0f;
    put(rx + 18, 304, &MonoBold13, "RATIO 1:" + comma(yield / max(dose, 1.0f)));
    if (last["fm"].is<float>()) put(rx + 18, 326, &Mono13, L("DÉBIT MAX ", "MAX FLOW ") + comma(last["fm"], 2) + " G/S");
  }

  if (chooseMilk()) {
    display.fillRect(0, 344, W, 2, K);
    put(M, 381, &GroteskBold21, L("Quelle tasse a reçu le lait ?", "Which cup got the milk?"));
    put(W - M, 380, &MonoBold13, L("CHOISIS LE CAFÉ DANS L'APP", "CHOOSE THE SHOT IN THE APP"), K, Right);
  } else {
    String drink = last["b"] | "";
    bool americano = drink == "Americano";
    put(M, 373, &GroteskBold17, americano ? L("Ajoute ton eau chaude, puis goûte.", "Add hot water, then taste.") :
      L("Mélange, goûte et note ton impression dans l'app.", "Stir, taste and leave a note in the app."));
    if (last["learned"] | false)
      put(W - M, 373, &MonoBold13, L("CONSEIL PERSONNALISÉ", "PERSONALIZED TIP"), K, Right);

  }

  // Advice
  int v = last["v"] | 0;
  display.fillRect(0, 404, W, 76, K);
  if ((last["partial"] | false) || (last["manual"] | false) || !last["y"].is<float>()) {
    put(M, 438, &GroteskBold21, L("Vérifie le poids en tasse", "Check the weight in your cup"), P);
    put(M, 462, &MonoBold13, L("GARDE LA MOUTURE EN ATTENDANT UNE PESÉE FIABLE", "KEEP YOUR GRIND UNTIL THE NEXT RELIABLE READING"), P);
    return;
  }
  int tx = v ? put(M, 462, &Doto64, signedStep(last), P) + 20 : M;
  put(tx, 438, &GroteskBold21, v > 0 ? L("Trop lent : mouds plus gros", "Too slow: grind coarser") : v < 0 ? L("Trop rapide : mouds plus fin", "Too fast: grind finer") : L("Dans la cible : garde ce réglage", "On target: keep this setting"), P);
  if (v && last["g"].is<float>() && last["ng"].is<float>())
    put(tx, 462, &MonoBold13, L("RÈGLE LE MOULIN DE ", "CHANGE THE GRIND FROM ") + marks(last["g"]) + L(" À ", " TO ") + marks(last["ng"]), P);
  else if (!v) put(tx, 462, &MonoBold13, L("CE RÉGLAGE DEVIENT LA RÉFÉRENCE DE CE CAFÉ", "SAVED AS THE REFERENCE FOR THIS COFFEE"), P);
  put(W - M, 462, &Mono13, L("APPUIE SUR LE DIAL", "PRESS THE DIAL"), P, Right);
}

// ---------- Choosing a coffee ----------

static void drawCafes() {
  JsonArray list = state["cafes"];
  int count = list.size(), sel = state["sel"] | 0;
  topBar(L("MES CAFÉS", "MY COFFEES"), String(count) + (count > 1 ? L(" SACHETS", " BAGS") : L(" SACHET", " BAG")));
  const int c1 = M, c2 = 330, c3 = 452, c4 = W - M;
  put(c1, 64, &Mono11, L("CAFÉ", "COFFEE")); put(c2, 64, &Mono11, L("MOUTURE", "GRIND")); put(c3, 64, &Mono11, "STOCK"); put(c4, 64, &Mono11, L("RESTE", "LEFT"), K, Right);
  display.drawFastHLine(0, 74, W, K);

  const int rows = 4, rowH = 87;
  int first = constrain(sel - 1, 0, max(0, count - rows));
  for (int r = 0; r < rows && first + r < count; r++) {
    JsonObject c = list[first + r];
    int y = 75 + r * rowH;
    bool on = first + r == sel;
    uint16_t ink = on ? P : K;
    if (on) display.fillRect(0, y, W, rowH, K);
    else display.drawFastHLine(0, y + rowH - 1, W, K);
    put(c1, y + 40, &GroteskBold30, fit(&GroteskBold30, c["name"] | "", c2 - c1 - 20), ink);
    String aromas = profileList(c["aromas"] | "", false, 2);
    put(c1, y + 66, &Grotesk15, fit(&Grotesk15, aromas.length() ? aromas : origin(c), c2 - c1 - 20), ink);
    put(c2 - 4, y + 62, &Doto46, marks(c["grind"] | 0.0f), ink);
    float stock = c["stock"] | 0.0f, bag = c["bag"] | 250.0f, dose = c["dose"] | 18.0f;
    stockBar(c3, y + 34, 200, 18, bag > 0 ? stock / bag : 0, ink);
    bool low = stock < 3 * dose;
    put(c4, y + (low ? 42 : 52), &MonoBold18, String((int)roundf(stock)) + " g", ink, Right);
    if (low) put(c4, y + 64, &Mono11, L("À RACHETER", "REORDER"), ink, Right);
  }
  display.fillRect(0, 424, W, 2, K);
  put(M, 458, &Grotesk17, L("Tourne le Dial et appuie pour choisir. Nouveau sachet : http://", "Turn the Dial and press to choose. New bag: http://") + String(state["ip"] | HUB_HOSTNAME ".local"));
}

// ---------- Latte ----------

static void drawQr(int x, int y, const String& text, int scale) {
  QRCode qr;
  uint8_t buffer[qrcode_getBufferSize(4)];
  qrcode_initText(&qr, buffer, 4, ECC_HIGH, text.c_str());
  for (int j = 0; j < qr.size; j++)
    for (int i = 0; i < qr.size; i++)
      if (qrcode_getModule(&qr, i, j)) display.fillRect(x + i * scale, y + j * scale, scale, scale, K);
}

static void drawLatte() {
  JsonObject last = state["last"];
  String head = upper(last["n"] | "");
  if (last["y"].is<float>()) head += String(head.length() ? " · " : "") + comma(last["y"]) + L(" G EN ", " G IN ") + comma(last["s"] | 0.0f, 0) + " S";
  String drink = last["b"] | "";
  bool cappuccino = drink == "Cappuccino";
  topBar(cappuccino ? "CAPPUCCINO" : "LATTE", head);

  // QR version 4, 33 modules. Keep at least four white modules around the code.
  display.fillRect(332, 44, 2, 380, K);
  drawQr(51, 79, "cafe://latte?t=" + String(last["t"].as<uint32_t>()), 7);
  put(166, 363, &GroteskBold21, L("Garde ton latte art", "Save your latte art"), K, Center);
  put(166, 391, &Grotesk15, L("Scanne avec ton iPhone", "Scan with your iPhone"), K, Center);

  const String steps[] = {L("Émulsionne", "Aerate"), L("Fais tourner", "Swirl"), L("Dessine", "Draw")};
  const String hints[] = {
    cappuccino ? L("Aère un peu plus pour une mousse dense.", "Add a little more air for a fuller foam.") :
                 L("Introduis peu d'air pour une texture fine.", "Add a little air for silky milk."),
    L("Crée un tourbillon pour lisser le lait.", "Keep the milk spinning until glossy."),
    L("Verse de haut, puis rapproche le bec.", "Pour from high, then bring the spout close.")
  };
  for (int i = 0; i < 3; i++) {
    int y = 110 + 114 * i;
    put(358, y - 4, &MonoBold18, "0" + String(i + 1));
    put(406, y, &GroteskBold30, steps[i]);
    put(406, y + 33, &Grotesk17, fit(&Grotesk17, hints[i], W - M - 406));
    if (i < 2) display.drawFastHLine(358, y + 59, W - M - 358, K);
  }
  display.fillRect(0, 424, W, 56, K);
  put(M, 458, &Grotesk17, L("Goûte et ajoute ta photo ou ta note dans l'historique.", "Taste and add a photo or note in the app history."), P);
  put(W - M, 458, &Mono13, L("DIAL POUR FERMER", "PRESS DIAL TO CLOSE"), P, Right);
}

// ---------- Weather (machine off) ----------

static const char* weatherText(int code) {
  switch (code) {
    case 0: return en ? "Clear sky" : "Ciel dégagé";
    case 1: return en ? "Mostly clear" : "Peu nuageux";
    case 2: return en ? "Partly cloudy" : "Éclaircies";
    case 3: return en ? "Overcast" : "Couvert";
    case 45: case 48: return en ? "Fog" : "Brouillard";
    case 51: case 53: case 55: case 56: case 57: return en ? "Drizzle" : "Bruine";
    case 61: return en ? "Light rain" : "Pluie faible";
    case 63: return en ? "Rain" : "Pluie";
    case 65: return en ? "Heavy rain" : "Pluie forte";
    case 66: case 67: return en ? "Freezing rain" : "Pluie verglaçante";
    case 71: case 73: case 75: case 77: return en ? "Snow" : "Neige";
    case 80: case 81: case 82: return en ? "Showers" : "Averses";
    case 85: case 86: return en ? "Snow showers" : "Averses de neige";
    case 95: case 96: case 99: return en ? "Thunderstorm" : "Orage";
    default: return "";
  }
}

static void cloud(int cx, int cy, int s) {  // solid cloud, s wide
  display.fillCircle(cx - s / 4, cy, s / 5, K);
  display.fillCircle(cx + s / 5, cy + s / 20, s / 6, K);
  display.fillCircle(cx, cy - s / 8, s / 4, K);
  display.fillRect(cx - s / 4, cy, s / 2, s / 5 + 1, K);
}

static void drawWeatherIcon(int code, bool day, int cx, int cy, int s) {
  auto sun = [&](int x, int y, int r) {
    if (day) {
      display.fillCircle(x, y, r, K);
      for (int a = 0; a < 360; a += 45) {
        float c = cosf(a * DEG_TO_RAD), n = sinf(a * DEG_TO_RAD);
        for (int d = -1; d <= 1; d++)
          display.drawLine(x + c * (r + 6) + d, y + n * (r + 6), x + c * (r + 16) + d, y + n * (r + 16), K),
          display.drawLine(x + c * (r + 6), y + n * (r + 6) + d, x + c * (r + 16), y + n * (r + 16) + d, K);
      }
    } else {  // moon: a black disc bitten by a white one
      display.fillCircle(x, y, r, K);
      display.fillCircle(x + r / 2, y - r / 3, r, P);
    }
  };
  if (code == 0) { sun(cx, cy, s / 4); return; }
  if (code == 1 || code == 2) { sun(cx - s / 5, cy - s / 5, s / 6); cloud(cx + s / 10, cy + s / 10, s * 4 / 5); return; }
  if (code == 45 || code == 48) {
    for (int i = 0; i < 4; i++) display.fillRect(cx - s / 2 + (i % 2) * 12, cy - s / 4 + i * s / 6, s - 12, 6, K);
    return;
  }
  cloud(cx, cy - s / 8, s);
  int base = cy + s / 8 + 10;
  if (code >= 95) {  // lightning
    for (int d = -2; d <= 2; d++) {
      display.drawLine(cx + 8 + d, base, cx - 8 + d, base + 20, K);
      display.drawLine(cx - 8 + d, base + 20, cx + 8 + d, base + 20, K);
      display.drawLine(cx + 8 + d, base + 20, cx - 6 + d, base + 42, K);
    }
  } else if ((code >= 71 && code <= 77) || code == 85 || code == 86) {  // snowflakes
    for (int i = -1; i <= 1; i++) { display.fillCircle(cx + i * s / 4, base + 8, 5, K); display.fillCircle(cx + i * s / 4 + s / 8, base + 30, 5, K); }
  } else if (code >= 51) {  // drops
    for (int i = -1; i <= 1; i++)
      for (int d = -2; d <= 2; d++) display.drawLine(cx + i * s / 4 + 8 + d, base, cx + i * s / 4 - 6 + d, base + 30, K);
  }
}

static void drawHome(bool dialOnline) {
  JsonObject now = weather["current"];
  String at = String(now["time"] | "").substring(11);
  topBar(WEATHER_CITY, staleWeather ? L("DERNIER RELEVÉ ", "LAST UPDATE ") + String(now["time"] | "") : L("MÉTÉO DE ", "WEATHER AT ") + at);

  drawWeatherIcon(now["weather_code"] | 3, (now["is_day"] | 1) == 1, M + 76, 150, 150);
  int x = put(196, 204, &Doto128, String((int)roundf(now["temperature_2m"] | 0.0f)));
  put(x + 6, 132, &MonoBold18, "°C");
  put(M, 270, &GroteskBold30, weatherText(now["weather_code"] | -1));
  put(M, 300, &Grotesk17, L("ressenti ", "feels like ") + String((int)roundf(now["apparent_temperature"] | 0.0f)) + L("° · vent ", "° · wind ") +
                              String((int)roundf(now["wind_speed_10m"] | 0.0f)) + " km/h");

  // The coffee stays visible, smaller.
  JsonObject c = state["coffee"];
  put(M, 360, &Mono13, dialOnline ? L("CAFÉ", "COFFEE") : L("DIAL HORS LIGNE", "DIAL OFFLINE"));
  if (dialOnline && !c.isNull())
    put(M, 388, &GroteskBold17, fit(&GroteskBold17, c["name"] | "", 180) + " · " + String((int)roundf(c["stock"] | 0.0f)) + L(" g · mouture ", " g · grind ") +
                                    marks(c["grind"] | 0.0f) + " · " + String(state["drink"] | "Espresso"));
  else if (!dialOnline) put(M, 388, &Grotesk17, L("Les boutons et le café reviennent quand il est branché.", "Buttons and coffee come back once it is plugged in."));

  // Next hours
  const int px = 568;
  display.fillRect(px, 44, W - px, 372, K);
  put(px + 24, 84, &Mono13, L("HEURE   TEMP.   PLUIE", "HOUR    TEMP.   RAIN"), P);
  JsonArray times = weather["hourly"]["time"], temps = weather["hourly"]["temperature_2m"], rain = weather["hourly"]["precipitation_probability"];
  int row = 0;
  for (size_t i = 2; i < times.size() && row < 5; i += 2, row++) {
    int y = 136 + row * 58;
    put(px + 24, y, &MonoBold18, String(times[i] | "").substring(11, 13) + L(" h", ":00"), P);
    put(px + 128, y, &GroteskBold21, String((int)roundf(temps[i] | 0.0f)) + "°", P, Right);
    put(W - M, y, &Mono13, String(rain[i] | 0) + " %", P, Right);
    if (row < 4) display.drawFastHLine(px + 24, y + 20, W - px - 48, P);
  }

  // Next days
  display.fillRect(0, 416, W, 2, K);
  static const char* days[2][7] = {{"DIM", "LUN", "MAR", "MER", "JEU", "VEN", "SAM"}, {"SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"}};
  JsonArray dates = weather["daily"]["time"], lows = weather["daily"]["temperature_2m_min"], highs = weather["daily"]["temperature_2m_max"],
            codes = weather["daily"]["weather_code"], chance = weather["daily"]["precipitation_probability_max"];
  for (size_t i = 1; i < dates.size() && i <= 3; i++) {
    struct tm t = {};
    sscanf(dates[i] | "", "%d-%d-%d", &t.tm_year, &t.tm_mon, &t.tm_mday);
    t.tm_year -= 1900; t.tm_mon -= 1; t.tm_hour = 12;
    mktime(&t);
    int dx = M + (i - 1) * 252;
    int nx = put(dx, 455, &MonoBold13, days[en][t.tm_wday]) + 10;
    nx = put(nx, 455, &GroteskBold17, String((int)roundf(lows[i] | 0.0f)) + "° / " + String((int)roundf(highs[i] | 0.0f)) + "°") + 10;
    String text = weatherText(codes[i] | -1);
    text.toLowerCase();
    put(nx, 455, &Mono11, text.length() > 9 ? L("pluie ", "rain ") + String(chance[i] | 0) + " %" : text);
  }
}

static bool refreshWeather() {  // every 30 min at most; retry after 2 min on failure
  static uint32_t next = 0;
  if (WiFi.status() == WL_CONNECTED && pendingUntil(next)) return weatherRev > 0;
  if (!weatherRev && cachedWeather[0]) {
    if (!deserializeJson(weather, (const char*)cachedWeather) && weather["current"]["temperature_2m"].is<float>())
      weatherRev = 1;
  }
  if (WiFi.status() != WL_CONNECTED) {
    if (!staleWeather && weatherRev) weatherRev++;
    staleWeather = true;
    next = 0;
    return weatherRev > 0;
  }
  WiFiClientSecure client;
  client.setInsecure();  // public data: no certificate to check
  HTTPClient https;
  https.setConnectTimeout(5000);
  https.setTimeout(8000);
  JsonDocument doc;
  bool ok = https.begin(client, WEATHER_URL) && https.GET() == 200 && !deserializeJson(doc, https.getString()) &&
            doc["current"]["temperature_2m"].is<float>() && doc["current"]["time"].is<const char*>();
  https.end();
  next = millis() + (ok ? 30 * 60000 : 2 * 60000);
  if (ok) {
    weather = std::move(doc);
    if (measureJson(weather) < sizeof cachedWeather) serializeJson(weather, cachedWeather, sizeof cachedWeather);
    weatherRev++;
  } else if (weatherRev && !staleWeather) weatherRev++;
  staleWeather = !ok;
  return weatherRev > 0;
}

static void drawMessage(const String& title, const String& detail) {
  put(M, 220, &GroteskBold46, title);
  put(M, 262, &Grotesk17, detail);
  batteryIcon(W - M - 38, 14, K);
}

// ---------- Drawing ----------

static void render(const String& mode, bool full) {
  if (full) display.setFullWindow();
  else display.setPartialWindow(0, 0, W, H);
  display.firstPage();
  do {
    display.fillScreen(P);
    if (mode == "shot") drawShot();
    else if (mode == "running") drawRunning();
    else if (mode == "profile") drawProfile();
    else if (mode == "cafes") drawCafes();
    else if (mode == "latte") drawLatte();
    else if (mode == "weather") drawHome(true);
    else if (mode == "weather-offline") drawHome(false);
    else if (mode == "portal") drawMessage(L("Wi-Fi à configurer", "Wi-Fi setup"), L("Connecte ton téléphone au réseau « " SCREEN_SETUP_WIFI " ».", "Connect your phone to the \"" SCREEN_SETUP_WIFI "\" network."));
    else if (mode == "standby") drawMessage(L("Météo indisponible", "Weather unavailable"), L("Nouvel essai au prochain réveil.", "Retrying at the next wake-up."));
    else if (mode == "offline") drawMessage(L("Dial introuvable", "Dial not found"), L("Vérifie que le Dial est branché et sur le Wi-Fi.", "Check that the Dial is plugged in and on Wi-Fi."));
    else drawIdle();
  } while (display.nextPage());
  display.hibernate();
}

// Internal temperature (the reTerminal's SHT4x sensor): to check that the screen doesn't get too hot on the machine.
static float readTemperature() {
  Wire.beginTransmission(0x44);
  Wire.write(0xFD);  // high-precision reading
  if (Wire.endTransmission() != 0) return NAN;
  delay(10);
  if (Wire.requestFrom(0x44, 6) != 6) return NAN;
  uint8_t b[6];
  for (auto& x : b) x = Wire.read();
  return -45.0f + 175.0f * ((b[0] << 8) | b[1]) / 65535.0f;
}

static int readBattery() {
  digitalWrite(BATTERY_ENABLE, HIGH);
  delay(10);
  float v = analogReadMilliVolts(BATTERY_ADC) / 1000.0f * 2;  // divided by 2 on the board
  digitalWrite(BATTERY_ENABLE, LOW);
  return constrain(int((v - 3.3f) / (4.15f - 3.3f) * 100), 0, 100);
}

// The hub's address: its .local name first, then the optional fixed address.
static IPAddress findHub() {
  MDNS.begin(SCREEN_HOSTNAME);
  IPAddress ip = MDNS.queryHost(HUB_HOSTNAME, 2000);
  if (ip == IPAddress()) ip.fromString(HUB_FALLBACK_IP);
  return ip;
}

void setup() {
  en = rtcEn < 0 ? strcmp(DEFAULT_LANG, "en") == 0 : rtcEn;  // the language from before sleeping, until the hub answers
  Serial.begin(115200);
  esp_sleep_wakeup_cause_t cause = esp_sleep_get_wakeup_cause();
  bool woke = cause == ESP_SLEEP_WAKEUP_TIMER || cause == ESP_SLEEP_WAKEUP_EXT0 || cause == ESP_SLEEP_WAKEUP_EXT1;
  rtc_gpio_deinit(GPIO_NUM_3);
  rtc_gpio_deinit(GPIO_NUM_4);
  pinMode(BATTERY_ENABLE, OUTPUT);
  pinMode(LED, OUTPUT);
  digitalWrite(LED, HIGH);  // inverted logic: off
  for (int pin : {KEY_GREEN, KEY_RIGHT, KEY_LEFT}) pinMode(pin, INPUT_PULLUP);

  hspi.begin(EPD_SCK, -1, EPD_MOSI, -1);
  display.epd2.selectSPI(hspi, SPISettings(4000000, MSBFIRST, SPI_MODE0));
  display.init(0, !woke, 2, false);  // on wake-up, the previous picture is still on the screen
  display.setRotation(0);
  display.setTextWrap(false);
  Wire.begin(19, 20);

  WiFi.mode(WIFI_STA);
  if (cause == ESP_SLEEP_WAKEUP_TIMER) {
    // Periodic wake-up: a glance at the hub, and back to sleep if nothing changed.
    WiFi.begin();
    for (uint32_t t0 = millis(); WiFi.status() != WL_CONNECTED && millis() - t0 < 8000;) delay(50);
    if (WiFi.status() != WL_CONNECTED) deepSleep();
    bool weatherDue = rtcWakes % WEATHER_EVERY_WAKES == 0;
    HTTPClient http;
    http.setConnectTimeout(1500);
    http.setTimeout(2500);
    JsonDocument doc;
    IPAddress ip = rtcDial ? IPAddress(rtcDial) : findHub();
    String current = rtcMode == 1 ? "weather" : rtcMode == 2 ? "weather-offline" : "standby";
    bool ok = http.begin("http://" + ip.toString() + "/api/state?screen_fw=" + String(FIRMWARE) + "&screen_mode=" + current) &&
              http.GET() == 200 && !deserializeJson(doc, http.getString());
    http.end();
    if (!ok) {
      rtcFails++;
      if ((rtcMode == 2 && !weatherDue) || (rtcMode == 1 && rtcFails < 3)) deepSleep();
    } else {
      rtcFails = 0;
      bool same = rtcMode == 1 && String(doc["machine"] | "") == "off" &&
                  (doc["v"] | 0u) == rtcHubV && !(doc["screen_awake"] | false);
      if (same && !weatherDue) deepSleep();
    }
  } else if (woke) {
    coffeeUntil = millis() + 60000;  // woken by a button: the coffee screen, for one minute
  } else {
    awakeUntil = millis() + 180000;  // power-up: three minutes awake, long enough for an update
  }
  wifi.setConfigPortalBlocking(false);
  wifi.autoConnect(SCREEN_SETUP_WIFI);
}

void loop() {
  static uint32_t nextPoll = 0, shownRev = 0;
  static String shownMode;
  static IPAddress dial;
  static bool online = false;
  static int failures = 0, partials = 0;

  wifi.process();
  if (online) ArduinoOTA.handle();

  // Buttons (active low): arrows to change coffee, green to change drink.
  static bool wasDown[3] = {};
  static const int keys[3] = {KEY_LEFT, KEY_RIGHT, KEY_GREEN};
  static const char* requests[3] = {"coffee=prev", "coffee=next", "drink=next"};
  static const char* pending = nullptr;
  static uint32_t unknownSince = 0, qrUntil = 0, qrShot = 0;
  static bool wasOn = false;
  static uint32_t greenSince = 0, profileUntil = 0, lastGreen = 0;
  for (int k = 0; k < 3; k++) {
    bool down = digitalRead(keys[k]) == LOW;
    if (down && !wasDown[k] && (keys[k] != KEY_GREEN || !lastGreen || millis() - lastGreen > 80)) {
      if (keys[k] == KEY_GREEN) lastGreen = millis();
      if (shownMode == "profile") {
        profileUntil = 0;
      } else {
        // From the weather screen, the first press wakes it without changing the selection.
        if (shownMode == "idle" && keys[k] == KEY_GREEN && !state["coffee"].isNull()) greenSince = millis();
        else if (shownMode == "idle" || shownMode == "cafes") pending = requests[k];
        if (shownMode != "running" && shownMode != "latte" && shownMode != "shot")
          coffeeUntil = millis() + 60000;
      }
      nextPoll = 0;
    }
    if (keys[k] == KEY_GREEN && greenSince) {
      if (shownMode != "idle") greenSince = 0;
      else if (millis() - greenSince >= 750) {
        profileUntil = millis() + 45000;
        coffeeUntil = millis() + 60000;
        greenSince = nextPoll = 0;
      } else if (!down) {
        pending = requests[k];
        greenSince = nextPoll = 0;
      }
    }
    wasDown[k] = down;
  }
  // Don't block on the network between pressing and releasing the green button.
  if (greenSince || pendingUntil(nextPoll)) { delay(10); return; }
  nextPoll = millis() + 1500;
  battery = readBattery();

  String mode;
  uint32_t rev = shownRev;
  if (WiFi.status() != WL_CONNECTED) {
    pending = nullptr;
    if (wifi.getConfigPortalActive()) mode = "portal";
    else if (++failures < 6) return;
    else mode = "offline";
  } else {
    if (!online) {
      online = true;
      ArduinoOTA.setHostname(SCREEN_HOSTNAME);  // also starts mDNS
      ArduinoOTA.setPassword(OTA_KEY);
      ArduinoOTA.begin();
      configTzTime(TIMEZONE, "pool.ntp.org", "time.google.com");
      dial = rtcDial ? IPAddress(rtcDial) : findHub();  // on wake-up, the address already known
    }
    HTTPClient http;
    http.setConnectTimeout(1500);
    http.setTimeout(2500);
    JsonDocument doc;
    bool ok;
    if (pending) {  // a button was pressed: the hub applies the choice and returns the new state
      ok = http.begin("http://" + dial.toString() + "/api/select?" + pending) && http.POST("") == 200 && !deserializeJson(doc, http.getString());
      pending = nullptr;
    } else {
      float celsius = readTemperature();  // sent to the hub, which keeps the maximum
      String query = "?screen_fw=" + String(FIRMWARE) + "&screen_mode=" + (shownMode.length() ? shownMode : String("boot"));
      if (!isnan(celsius)) query += "&screen_c=" + String(celsius, 1);
      ok = http.begin("http://" + dial.toString() + "/api/state" + query) && http.GET() == 200 && !deserializeJson(doc, http.getString());
    }
    http.end();
    if (ok && doc["machine"].is<const char*>() && doc["mode"].is<const char*>()) {
      failures = 0;
      state = std::move(doc);
      en = strcmp(state["lang"] | DEFAULT_LANG, "en") == 0;
      rtcEn = en;
      rev = state["v"] | 0;
      mode = state["mode"] | "idle";
      String machine = state["machine"] | "unknown";
      // Between the pump and the final weight, the hub may already announce the previous mode.
      // Keep the final-weight screen for a weighed cup, without bringing the old QR code back.
      if ((state["live"]["dripping"] | false) && machine != "off" &&
          (state["live"]["yield_g"] | 0.0f) >= 5.0f) mode = "running";
      if (machine == "unknown") {
        if (!unknownSince) unknownSince = millis();
      } else {
        unknownSince = 0;
        if (machine == "off" && wasOn) coffeeUntil = qrUntil = 0;
        wasOn = machine != "off";
      }
      uint32_t stamp = state["last"]["t"] | 0u;
      if (mode == "latte" && stamp && machine != "off") {
        // The duration comes from the hub: it doesn't restart at each request.
        if (stamp != qrShot || state["qr_remaining_s"].is<uint32_t>())
          qrUntil = millis() + min(720u, (unsigned)(state["qr_remaining_s"] | 720u)) * 1000;
        qrShot = stamp;
      } else if (mode == "running" && stamp == qrShot && pendingUntil(qrUntil) &&
                 (state["live"]["yield_g"] | 0.0f) < 5.0f) {
        // Water or steam while serving: don't hide the QR code before the next real coffee.
        mode = "latte";
      } else {
        if (mode == "latte") mode = "idle";  // no link without an identifier
        if (mode != "running") qrShot = qrUntil = 0;
      }
      if (mode == "latte") rev = (stamp << 1) | en;  // the timer and purges don't make the QR code flash
      if (mode == "idle" || mode == "shot") rev = (rev << 1) | chooseMilk();
      if (mode == "idle" || mode == "running")
        rev = (rev << 1) | (state["sensors"]["scale"] | false);
      static int shownStop = 0;
      if (mode == "running") {
        // Avoid 1 g flicker on e-ink. The hint disappears when nothing flows.
        int stop = stopGuide();
        if (!stop || !shownStop || abs(stop - shownStop) >= 2) shownStop = stop;
        rev = (rev << 9) | ((state["live"]["dripping"] | false) ? 256u : (unsigned)shownStop);
      } else shownStop = 0;
    } else if (++failures >= 6) {
      mode = "offline";
      if (failures % 20 == 0 || dial == IPAddress()) { IPAddress ip = findHub(); if (ip != IPAddress()) dial = ip; }
    } else {
      return;  // a single failure: keep the screen as it is
    }
  }

  // Machine off wins over the selection, the curve and the QR code. Only a deliberate press
  // can bring the coffee screen back for a minute, never a change announced by the hub.
  bool dialOnline = mode != "offline" && mode != "portal";
  if (mode == "offline" && shownMode == "latte" && pendingUntil(qrUntil)) return;
  bool off = dialOnline && String(state["machine"] | "") == "off";
  bool lostPlug = unknownSince && millis() - unknownSince >= 90000 && mode != "running" && mode != "latte";
  bool resting = mode == "offline" || off || lostPlug;
  if (resting && mode != "portal") {
    if (dialOnline && pendingUntil(coffeeUntil)) {
      mode = "idle";
    } else {
      if (refreshWeather()) mode = dialOnline ? "weather" : "weather-offline";
      else mode = "standby";
      rev = weatherRev * 65537u + (dialOnline ? (uint32_t)(state["v"] | 0) : 0);
    }
  }

  if (mode != "idle" || state["coffee"].isNull()) profileUntil = 0;
  if (pendingUntil(profileUntil)) mode = "profile";

  Serial.printf("alive,%lus,mode=%s,rev=%lu,battery=%d\n", millis() / 1000, mode.c_str(), (unsigned long)rev, battery);
  // A change shows at once with a partial refresh (fast, but the old picture leaves a ghost).
  // Once the screen has been stable for a few seconds, a full refresh cleans it.
  static uint32_t lastDraw = 0;
  bool changed = mode != shownMode || rev != shownRev;
  bool settle = mode != "running" && !changed && partials > 0 && millis() - lastDraw > 6000;
  if (!changed && !settle) {
    // Weather screen shown and clean, nothing left to do: sleep.
    bool home = mode == "weather" || mode == "weather-offline" || mode == "standby";
    if (home && partials == 0 && !pendingUntil(awakeUntil) && !(dialOnline && (state["screen_awake"] | false))) {
      rtcMode = mode == "standby" || staleWeather ? 0 : dialOnline ? 1 : 2;
      rtcHubV = state["v"] | 0;
      rtcDial = dialOnline ? (uint32_t)dial : 0;
      rtcFails = 0;
      deepSleep();
    }
    return;
  }
  bool full = settle || mode != shownMode || (partials >= 8 && mode != "running");
  partials = full ? 0 : partials + 1;
  render(mode, full);
  lastDraw = millis();
  shownMode = mode;
  shownRev = rev;
}
