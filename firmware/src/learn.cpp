// Learn mode and learned-code storage (FR-04, FR-05).
//
// The doorbell code from config.h (DOORBELL_CODE / DOORBELL_BITS) always matches, so the
// captured doorbell works without learning. Learn mode adds up to 4 more codes.
//
// Hold BOOT (GPIO 0) for 3 s to open a 30 s learn window. rf.cpp passes the next
// confirmed code to learnSave(). Up to 4 codes are kept in NVS (Preferences,
// namespace "silentring"). When all 4 slots are used, the oldest code is replaced.
//
// GPIO 0 is a strapping pin, but reading it after boot is safe. Holding it while
// pressing RST/EN enters the bootloader instead, so the user must press BOOT only
// once the board is running.

#include <Preferences.h>

#include "silentring.h"

// Older config.h files don't define the built-in code: accept learned codes only.
#ifndef DOORBELL_CODE
#define DOORBELL_CODE 0
#endif
#ifndef DOORBELL_BITS
#define DOORBELL_BITS 0
#endif
static const RfCode BUILT_IN = {(uint32_t)DOORBELL_CODE, (uint8_t)DOORBELL_BITS};
static const bool HAS_BUILT_IN = DOORBELL_CODE != 0;

static const uint8_t BOOT_PIN = 0;
static const uint32_t HOLD_MS = 3000;
static const uint32_t WINDOW_MS = 30UL * 1000;
static const uint8_t MAX_CODES = 4;
static const char *NVS_NAMESPACE = "silentring";

static RfCode codes[MAX_CODES];
static uint8_t codeCount = 0;
static uint8_t nextSlot = 0;  // slot overwritten when all 4 are used

static bool learning = false;
static uint32_t learnStartedAt = 0;
static uint32_t pressedSince = 0;
static bool holdHandled = false;

static void printCodes() {
  if (HAS_BUILT_IN) {
    Serial.printf("learn: built-in code value=%lu bits=%u (config.h)\n",
                  (unsigned long)BUILT_IN.value, BUILT_IN.bits);
  }
  Serial.printf("learn: %u learned code(s)\n", codeCount);
  for (uint8_t i = 0; i < codeCount; i++) {
    Serial.printf("learn:   [%u] value=%lu bits=%u\n", i, (unsigned long)codes[i].value,
                  codes[i].bits);
  }
}

static void loadCodes() {
  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, true);
  codeCount = prefs.getUChar("count", 0);
  nextSlot = prefs.getUChar("next", 0);
  if (codeCount > MAX_CODES || nextSlot >= MAX_CODES ||
      prefs.getBytes("codes", codes, sizeof(codes)) != sizeof(codes)) {
    codeCount = 0;
    nextSlot = 0;
  }
  prefs.end();
}

static void storeCodes() {
  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  prefs.putBytes("codes", codes, sizeof(codes));
  prefs.putUChar("count", codeCount);
  prefs.putUChar("next", nextSlot);
  prefs.end();
}

void learnBegin() {
  pinMode(BOOT_PIN, INPUT_PULLUP);
  memset(codes, 0, sizeof(codes));
  loadCodes();
  printCodes();
  if (codeCount == 0 && !HAS_BUILT_IN) {
    Serial.println(F("learn: no codes yet. Hold BOOT for 3 s, then press the doorbell."));
  }
}

void learnTick() {
  uint32_t now = millis();

  if (digitalRead(BOOT_PIN) == LOW) {
    if (pressedSince == 0) {
      pressedSince = now;
    } else if (!holdHandled && now - pressedSince >= HOLD_MS) {
      holdHandled = true;
      learning = true;
      learnStartedAt = now;
      Serial.println(F("learn: learn mode for 30 s. Press the doorbell button."));
    }
  } else {
    pressedSince = 0;
    holdHandled = false;
  }

  if (learning && now - learnStartedAt >= WINDOW_MS) {
    learning = false;
    Serial.println(F("learn: timed out, nothing saved"));
  }
}

bool learnActive() {
  return learning;
}

void learnSave(const RfCode &code) {
  learning = false;

  if (learnMatches(code)) {
    Serial.printf("learn: value=%lu bits=%u is already learned\n", (unsigned long)code.value,
                  code.bits);
    return;
  }

  if (codeCount < MAX_CODES) {
    codes[codeCount++] = code;
  } else {
    Serial.printf("learn: all %u slots used, replacing slot %u\n", MAX_CODES, nextSlot);
    codes[nextSlot] = code;
    nextSlot = (nextSlot + 1) % MAX_CODES;
  }
  storeCodes();

  Serial.printf("learn: saved value=%lu bits=%u\n", (unsigned long)code.value, code.bits);
  printCodes();
}

bool learnMatches(const RfCode &code) {
  if (HAS_BUILT_IN && code.value == BUILT_IN.value && code.bits == BUILT_IN.bits) {
    return true;
  }
  for (uint8_t i = 0; i < codeCount; i++) {
    if (codes[i].value == code.value && codes[i].bits == code.bits) {
      return true;
    }
  }
  return false;
}
