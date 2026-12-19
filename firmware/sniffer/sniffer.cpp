// Silent Ring RF sniffer (task T1.2).
//
// Default build (env "sniffer"): decodes 433 MHz fixed codes with rc-switch and
// prints one line per decoded frame:
//   value=5592405 hex=0x555555 bits=24 protocol=1 pulse=350us bin=0101...
//
// Raw build (env "sniffer_raw", -DRAW_CAPTURE): records the time between signal
// edges and prints each frame that follows a long sync gap, for doorbells
// rc-switch can't decode (design §2.4).
//
// The LED on LED_PIN blinks 3 times at boot (task T1.5 check) and flashes on
// every decoded or captured frame.

#include <Arduino.h>

#ifndef RF_PIN
#define RF_PIN 27
#endif
#ifndef LED_PIN
#define LED_PIN 2
#endif

static const uint32_t LED_FLASH_MS = 40;
static uint32_t ledOffAt = 0;

static void flashLed() {
  digitalWrite(LED_PIN, HIGH);
  ledOffAt = millis() + LED_FLASH_MS;
}

static void tickLed() {
  if (ledOffAt != 0 && (int32_t)(millis() - ledOffAt) >= 0) {
    digitalWrite(LED_PIN, LOW);
    ledOffAt = 0;
  }
}

static void bootBlink() {
  for (int i = 0; i < 3; i++) {
    digitalWrite(LED_PIN, HIGH);
    delay(150);
    digitalWrite(LED_PIN, LOW);
    delay(150);
  }
}

#ifndef RAW_CAPTURE
// ---------------------------------------------------------------------------
// Decode mode (rc-switch)
// ---------------------------------------------------------------------------
#include <RCSwitch.h>

static RCSwitch rf;
static uint32_t frameCount = 0;

static void printBinary(unsigned long value, unsigned int bits) {
  for (int i = bits - 1; i >= 0; i--) {
    Serial.print((value >> i) & 1UL ? '1' : '0');
  }
}

void setup() {
  Serial.begin(115200);
  pinMode(LED_PIN, OUTPUT);
  bootBlink();

  rf.enableReceive(digitalPinToInterrupt(RF_PIN));

  Serial.println();
  Serial.println(F("Silent Ring sniffer (rc-switch decode mode)"));
  Serial.printf("Listening on GPIO %d. Press the doorbell.\n", RF_PIN);
}

void loop() {
  tickLed();

  if (!rf.available()) {
    return;
  }

  unsigned long value = rf.getReceivedValue();
  unsigned int bits = rf.getReceivedBitlength();
  unsigned int protocol = rf.getReceivedProtocol();
  unsigned int pulse = rf.getReceivedDelay();
  rf.resetAvailable();

  if (value == 0) {
    Serial.println(F("unknown encoding (value 0)"));
    return;
  }

  frameCount++;
  flashLed();
  Serial.printf("#%lu ms=%lu value=%lu hex=0x%lX bits=%u protocol=%u pulse=%uus bin=",
                (unsigned long)frameCount, (unsigned long)millis(), value, value,
                bits, protocol, pulse);
  printBinary(value, bits);
  Serial.println();
}

#else
// ---------------------------------------------------------------------------
// Raw capture mode
// ---------------------------------------------------------------------------
// The superheterodyne receiver outputs constant noise when nothing is
// transmitting, but noise rarely contains long quiet gaps. A real frame is a
// burst of edges between two long sync gaps, so a frame is kept only if it has
// at least MIN_EDGES edges and ends with a gap of at least SYNC_GAP_US.

static const uint32_t SYNC_GAP_US = 4000;
static const uint16_t MIN_EDGES = 40;
static const uint16_t MAX_EDGES = 300;

static volatile uint16_t durations[MAX_EDGES];
static volatile uint16_t edgeCount = 0;
static volatile uint32_t lastEdgeUs = 0;
static volatile uint32_t leadingGapUs = 0;
static volatile uint32_t trailingGapUs = 0;
static volatile bool frameReady = false;

static void IRAM_ATTR onEdge() {
  uint32_t now = micros();
  uint32_t duration = now - lastEdgeUs;
  lastEdgeUs = now;

  if (frameReady) {
    return;  // loop() hasn't printed the last frame yet
  }

  if (duration >= SYNC_GAP_US) {
    if (edgeCount >= MIN_EDGES) {
      trailingGapUs = duration;
      frameReady = true;
    } else {
      leadingGapUs = duration;
      edgeCount = 0;
    }
    return;
  }

  if (edgeCount >= MAX_EDGES) {
    edgeCount = 0;  // too long without a gap: noise
    return;
  }
  durations[edgeCount++] = (uint16_t)duration;
}

static uint32_t frameCount = 0;

void setup() {
  Serial.begin(115200);
  pinMode(LED_PIN, OUTPUT);
  bootBlink();

  pinMode(RF_PIN, INPUT);
  attachInterrupt(digitalPinToInterrupt(RF_PIN), onEdge, CHANGE);

  Serial.println();
  Serial.println(F("Silent Ring sniffer (raw capture mode)"));
  Serial.printf("Listening on GPIO %d. Frames need >= %u edges between gaps >= %lu us.\n",
                RF_PIN, MIN_EDGES, (unsigned long)SYNC_GAP_US);
  Serial.println(F("Each line: leading gap, then alternating HIGH/LOW durations in us, then trailing gap."));
}

void loop() {
  tickLed();

  if (!frameReady) {
    return;
  }

  // Copy the frame so the ISR can start on the next one.
  static uint16_t copy[MAX_EDGES];
  noInterrupts();
  uint16_t count = edgeCount;
  uint32_t lead = leadingGapUs;
  uint32_t trail = trailingGapUs;
  for (uint16_t i = 0; i < count; i++) {
    copy[i] = durations[i];
  }
  edgeCount = 0;
  leadingGapUs = trail;  // this frame's trailing gap leads the next frame
  frameReady = false;
  interrupts();

  frameCount++;
  flashLed();
  Serial.printf("#%lu ms=%lu edges=%u lead=%lu |", (unsigned long)frameCount,
                (unsigned long)millis(), count, (unsigned long)lead);
  for (uint16_t i = 0; i < count; i++) {
    Serial.printf(" %u", copy[i]);
  }
  Serial.printf(" | trail=%lu\n", (unsigned long)trail);
}
#endif
