// Wi-Fi connection management (FR-09).
//
// The core's auto-reconnect handles most drops. As a fallback we call
// WiFi.reconnect() every 30 s while disconnected, and restart the board after
// 5 minutes without a connection.

#include <WiFi.h>
#include <time.h>

#include "silentring.h"

static const uint32_t RECONNECT_EVERY_MS = 30UL * 1000;
static const uint32_t RESTART_AFTER_MS = 5UL * 60 * 1000;

static uint32_t lastConnectedAt = 0;
static uint32_t lastReconnectAt = 0;
static bool wasConnected = false;

void wifiBegin() {
  WiFi.mode(WIFI_STA);
  WiFi.setHostname(DEVICE_ID);
  WiFi.setSleep(false);  // modem sleep adds latency to the first request (NFR-01)
  WiFi.setAutoReconnect(true);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  Serial.printf("wifi: connecting to \"%s\"\n", WIFI_SSID);

  lastConnectedAt = millis();
  lastReconnectAt = millis();
}

void wifiTick() {
  uint32_t now = millis();
  bool connected = WiFi.status() == WL_CONNECTED;

  if (connected) {
    if (!wasConnected) {
      Serial.printf("wifi: connected, ip=%s rssi=%d\n", WiFi.localIP().toString().c_str(),
                    WiFi.RSSI());
      configTime(0, 0, "pool.ntp.org", "time.google.com");  // clock for TLS checks and logs
    }
    lastConnectedAt = now;
    wasConnected = true;
    return;
  }

  if (wasConnected) {
    Serial.println(F("wifi: disconnected"));
    wasConnected = false;
  }

  if (now - lastConnectedAt >= RESTART_AFTER_MS) {
    Serial.println(F("wifi: offline for 5 minutes, restarting"));
    Serial.flush();
    ESP.restart();
  }

  if (now - lastReconnectAt >= RECONNECT_EVERY_MS) {
    lastReconnectAt = now;
    Serial.println(F("wifi: reconnecting"));
    WiFi.reconnect();
  }
}

bool wifiConnected() {
  return WiFi.status() == WL_CONNECTED;
}
