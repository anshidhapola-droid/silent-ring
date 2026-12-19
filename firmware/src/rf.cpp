// 433 MHz decoding with rc-switch (FR-01, FR-02, FR-03, FR-06, FR-11).
//
// One button press sends 10–20 identical frames. The first frame that matches a
// learned code queues a ring, and further matches within 10 s are ignored.
//
// Learn mode only accepts a code once it has been seen in 2 frames within 1 s.
// The superheterodyne receiver outputs noise when idle, and rc-switch now and
// then decodes a random value from it; a real press repeats the same frame.

#include <RCSwitch.h>

#include "silentring.h"

static const uint32_t COOLDOWN_MS = 10UL * 1000;
static const uint32_t CONFIRM_WINDOW_MS = 1000;

static RCSwitch rf;
static uint32_t lastRingAt = 0;
static bool cooldownActive = false;

static RfCode candidate = {0, 0};
static uint32_t candidateAt = 0;

static void startCooldown(uint32_t now) {
  lastRingAt = now;
  cooldownActive = true;
}

static bool inCooldown(uint32_t now) {
  if (cooldownActive && now - lastRingAt >= COOLDOWN_MS) {
    cooldownActive = false;
  }
  return cooldownActive;
}

static void handleLearn(const RfCode &code, uint32_t now) {
  bool sameAsCandidate = candidate.value == code.value && candidate.bits == code.bits;
  if (sameAsCandidate && now - candidateAt <= CONFIRM_WINDOW_MS) {
    learnSave(code);
    candidate = {0, 0};
    // The rest of this press's frames must not ring right after learn mode ends.
    startCooldown(now);
    return;
  }
  candidate = code;
  candidateAt = now;
}

void rfBegin() {
  rf.enableReceive(digitalPinToInterrupt(RF_PIN));
  Serial.printf("rf: listening on GPIO %d\n", RF_PIN);
}

void rfTick() {
  if (!rf.available()) {
    return;
  }

  RfCode code = {(uint32_t)rf.getReceivedValue(), (uint8_t)rf.getReceivedBitlength()};
  unsigned int protocol = rf.getReceivedProtocol();
  unsigned int pulse = rf.getReceivedDelay();
  rf.resetAvailable();

  if (code.value == 0) {
    return;  // unknown encoding
  }

  uint32_t now = millis();
  bool matched = learnMatches(code);
  Serial.printf("rf: value=%lu bits=%u protocol=%u pulse=%uus %s\n", (unsigned long)code.value,
                code.bits, protocol, pulse, matched ? "MATCH" : "ignored");

  if (learnActive()) {
    handleLearn(code, now);
    return;
  }

  if (!matched) {
    return;
  }

  if (inCooldown(now)) {
    return;  // a repeat frame of the same press
  }

  startCooldown(now);
  Serial.println(F("rf: RING"));
  notifyQueue(code);
}
