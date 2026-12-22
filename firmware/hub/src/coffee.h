#pragma once
#include <ArduinoJson.h>
#include <cmath>
#include <string>

// Limits in bytes, keeping UTF-8 characters whole and leaving absent fields alone.
static JsonString trimmedField(const char* text, size_t limit) {
  while (*text && (uint8_t)*text <= 32) ++text;
  size_t n = strlen(text);
  if (n > limit) {
    n = limit;
    while (n && ((uint8_t)text[n] & 0xC0) == 0x80) --n;
  }
  while (n && (uint8_t)text[n - 1] <= 32) --n;
  return JsonString(text, n);
}

// The key only serves to spot repeated entries. The original name is kept.
static std::string coffeeKey(const char* name) {
  JsonString clean = trimmedField(name, 96);
  std::string key;
  bool space = false;
  for (size_t i = 0; i < clean.size(); ++i) {
    uint8_t c = clean.c_str()[i];
    if (c <= 32) { space = true; continue; }
    if (c == 0xCC && i + 1 < clean.size()) { ++i; continue; }  // decomposed accents
    if (space && !key.empty()) key += ' ';
    space = false;
    if (c == 0xC3 && i + 1 < clean.size() && ((uint8_t)clean.c_str()[i + 1] & 0xC0) == 0x80) {
      // Common accented Latin letters, encoded on two bytes.
      uint8_t suffix = (uint8_t)clean.c_str()[i + 1] | 0x20;
      const char* latin = "aaaaaa ceeeeiiii" " nooooo  uuuuy y";
      char base = latin[suffix - 0xA0];
      if (base != ' ') { c = base; i++; }
    }
    key += c >= 'A' && c <= 'Z' ? c + 32 : c;
  }
  return key;
}

static int duplicateBag(JsonArrayConst list, JsonObjectConst in) {
  if ((in["allow_duplicate"] | false) || (in["archived"] | false)) return 0;
  auto name = coffeeKey(in["name"] | "");
  float bag = in["bag"] | 250.0f;
  for (JsonObjectConst existing : list) {
    if ((existing["archived"] | false) || (existing["stock"] | 0.0f) <= 0) continue;
    if (fabsf((existing["bag"] | 250.0f) - bag) < 0.01f && name == coffeeKey(existing["name"] | ""))
      return existing["id"] | 0;
  }
  return 0;
}

static void applyCoffeeInfo(JsonObject c, JsonObjectConst in) {
  struct Text { const char* key; size_t bytes; };
  static const Text texts[] = {
    {"name", 96}, {"origin", 96}, {"roaster", 96}, {"region", 96}, {"variety", 96},
    {"process", 96}, {"altitude", 64}, {"roast", 10}, {"roast_level", 24}, {"aromas", 180},
    {"methods", 100}, {"bean_size", 64}, {"source", 384}, {"notes", 360}
  };
  for (const Text& f : texts) {
    JsonVariantConst value = in[f.key];
    if (value.isUnbound()) continue;
    if (!value.isNull() && !value.is<const char*>()) continue;
    JsonString text = trimmedField(value | "", f.bytes);
    if (text.size()) c[f.key] = text;
    else c.remove(f.key);
  }
  struct Number { const char* key; float maximum; bool integer; };
  static const Number numbers[] = {
    {"price", 10000, false}, {"acidity", 5, true}, {"body", 5, true}, {"sweetness", 5, true},
    {"rest_min", 365, true}, {"rest_max", 365, true}, {"filter_g", 500, false},
    {"filter_ml", 5000, false}, {"filter_s", 3600, false}
  };
  for (const Number& f : numbers) {
    JsonVariantConst field = in[f.key];
    if (field.isUnbound() || (!field.isNull() && !field.is<float>())) continue;
    float value = field | 0.0f;
    value = value < f.maximum ? value : f.maximum;
    if (value <= 0) c.remove(f.key);
    else if (f.integer) c[f.key] = value < 1 ? 1 : (int)roundf(value);
    else c[f.key] = value;
  }
  if (in["estimated"] | false) c["estimated"] = true;
  else if (!in["estimated"].isUnbound() || (in["grind"].is<float>() && in["grind"] != c["grind"]))
    c.remove("estimated");
}

// Bag price, in the currency of config.h. Statistics may add costs up before rounding to the cent.
static float costOfDose(JsonObjectConst c, float dose) {
  float price = c["price"] | 0.0f, bag = c["bag"] | 0.0f;
  return price > 0 && bag > 0 ? roundf(price * dose / bag * 10000) / 10000 : NAN;
}
