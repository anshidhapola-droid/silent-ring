// Silent Ring device firmware (env "doorbell").
//
// State machine (design §3.4):
//   BOOT → CONNECTING_WIFI → READY ⇄ (code matched) → SENDING → READY
//                             READY → (BOOT held 3 s) → LEARNING → READY
//
// loop() only calls each module's tick function and never blocks. Sending runs
// in its own FreeRTOS task (notify.cpp), so the LED, the BOOT button and the
// receiver keep working during a slow TLS request.

#include "silentring.h"

void setup() {
  Serial.begin(115200);
  Serial.println();
  Serial.printf("Silent Ring device %s starting\n", DEVICE_ID);

  ledBegin();
  learnBegin();
  rfBegin();
  wifiBegin();
  notifyBegin();
}

void loop() {
  wifiTick();
  learnTick();
  rfTick();

  if (learnActive()) {
    ledSetMode(LedMode::FastBlink);
  } else if (wifiConnected()) {
    ledSetMode(LedMode::Solid);
  } else {
    ledSetMode(LedMode::SlowBlink);
  }
  ledTick();

  delay(1);  // yield to the idle task so the watchdog stays fed
}
