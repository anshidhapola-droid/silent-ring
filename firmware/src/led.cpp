// Status LED on LED_PIN (FR-10):
//   solid       Wi-Fi OK
//   slow blink  Wi-Fi down (1 s on, 1 s off)
//   fast blink  learn mode (100 ms on, 100 ms off)
//   one flash   ring sent: the LED goes dark, lights for 300 ms, then goes
//               dark again before returning to the current pattern

#include "silentring.h"

static const uint32_t SLOW_HALF_MS = 1000;
static const uint32_t FAST_HALF_MS = 100;
static const uint32_t FLASH_GAP_MS = 200;
static const uint32_t FLASH_ON_MS = 300;

static LedMode mode = LedMode::SlowBlink;
static volatile bool flashRequested = false;
static uint32_t flashStartedAt = 0;
static bool flashing = false;

void ledBegin() {
  pinMode(LED_PIN, OUTPUT);
  digitalWrite(LED_PIN, LOW);
}

void ledSetMode(LedMode newMode) {
  mode = newMode;
}

void ledFlash() {
  flashRequested = true;  // picked up by ledTick() on the loop task
}

void ledTick() {
  uint32_t now = millis();

  if (flashRequested) {
    flashRequested = false;
    flashing = true;
    flashStartedAt = now;
  }

  if (flashing) {
    uint32_t t = now - flashStartedAt;
    if (t < FLASH_GAP_MS + FLASH_ON_MS + FLASH_GAP_MS) {
      bool on = t >= FLASH_GAP_MS && t < FLASH_GAP_MS + FLASH_ON_MS;
      digitalWrite(LED_PIN, on ? HIGH : LOW);
      return;
    }
    flashing = false;
  }

  bool on;
  switch (mode) {
    case LedMode::Solid:
      on = true;
      break;
    case LedMode::FastBlink:
      on = (now / FAST_HALF_MS) % 2 == 0;
      break;
    case LedMode::SlowBlink:
    default:
      on = (now / SLOW_HALF_MS) % 2 == 0;
      break;
  }
  digitalWrite(LED_PIN, on ? HIGH : LOW);
}
