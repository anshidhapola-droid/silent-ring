// Shared declarations for the Silent Ring device firmware (design §3.2).
//
// One header for all modules. It's deliberately not called wifi.h, which would
// clash with the framework's <WiFi.h> on Windows' case-insensitive file system.

#pragma once

#include <Arduino.h>

#if __has_include("config.h")
#include "config.h"
#else
#error "firmware/include/config.h is missing. Copy config.example.h to config.h and fill it in."
#endif

// A decoded 433 MHz fixed code. Two codes are the same if value and bits match.
struct RfCode {
  uint32_t value;
  uint8_t bits;
};

// wifi.cpp: connect, reconnect, restart after 5 minutes offline (FR-09)
void wifiBegin();
void wifiTick();
bool wifiConnected();

// led.cpp: status patterns (FR-10)
enum class LedMode { Solid, SlowBlink, FastBlink };
void ledBegin();
void ledTick();
void ledSetMode(LedMode mode);
void ledFlash();  // one "ring sent" flash; safe to call from any task

// learn.cpp: BOOT-button learn mode and learned codes in NVS (FR-04, FR-05)
void learnBegin();
void learnTick();
bool learnActive();
void learnSave(const RfCode &code);  // saves the code and ends learn mode
bool learnMatches(const RfCode &code);

// rf.cpp: decode, match, 10 s cooldown (FR-01..FR-03, FR-06, FR-11)
void rfBegin();
void rfTick();

// notify.cpp: POST /ring over TLS with retries and a queue of 5 (FR-07, FR-08)
void notifyBegin();
void notifyQueue(const RfCode &code);
