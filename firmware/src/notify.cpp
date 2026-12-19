// Ring delivery: POST {API_BASE_URL}/ring over TLS (FR-07, FR-08, NFR-01, design §3.3).
//
// A TLS handshake to API Gateway takes 1-3 s on the ESP32, so this task keeps one HTTPS
// connection open (HTTP keep-alive) and sends every ring on it. It's the only task that touches
// the connection, because mbedTLS isn't thread-safe. Between rings it wakes every second and:
//   - reopens the connection as soon as it drops, by sending a ping,
//   - sends a ping, POST /ring {"ping": true}, after 60 s without traffic. The ping keeps the
//     connection, the API Gateway authorizer cache and the ring Lambda warm.
//
// Rings wait in a FreeRTOS queue of 5. For each ring the task:
//   1. waits for Wi-Fi,
//   2. sends it on the open connection. If that fails, the connection may have died silently,
//      so it resends at once on a new one. The server dedupes rings within 10 s, so sending
//      twice is harmless,
//   3. then retries 3 times after 1 s, 2 s and 4 s,
//   4. if all of that fails, waits 30 s and starts again at step 1.
// A 4xx response other than 429 (bad key, bad URL, bad body) won't succeed on a retry, so that
// ring is dropped and logged. If the queue is full, the oldest waiting ring is dropped to make
// room. The queue lives in RAM, so the restart after 5 minutes offline (wifi.cpp) clears it.

#include <ArduinoJson.h>
#include <HTTPClient.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>

#include "silentring.h"

static const uint8_t QUEUE_SIZE = 5;
static const uint32_t BACKOFF_MS[] = {1000, 2000, 4000};
static const uint8_t RETRIES = sizeof(BACKOFF_MS) / sizeof(BACKOFF_MS[0]);
static const uint32_t RETRY_LATER_MS = 30UL * 1000;
static const uint32_t TICK_MS = 1000;
static const uint32_t PING_EVERY_MS = 60UL * 1000;
static const uint32_t RECONNECT_RETRY_MS = 15UL * 1000;  // after a failed reconnect
static const uint32_t CONNECT_TIMEOUT_MS = 5000;
static const uint16_t RESPONSE_TIMEOUT_MS = 8000;
// A ring on the kept-open connection normally answers in well under a second. Waiting longer
// usually means the connection died without the ESP32 noticing, and resending is faster.
static const uint16_t REUSED_RESPONSE_TIMEOUT_MS = 3000;
static const uint32_t TASK_STACK_BYTES = 12 * 1024;  // the TLS handshake runs on this stack

struct RingEvent {
  RfCode code;
  uint32_t detectedAt;  // millis()
};

enum class SendResult { Sent, Retry, Rejected };

struct Reply {
  int status;   // HTTP status, or a negative HTTPClient error
  bool reused;  // sent on the kept-open connection
};

static QueueHandle_t queue = nullptr;

// Owned by notifyTask only.
static WiFiClientSecure client;
static HTTPClient http;
static uint32_t openedAt = 0;       // millis() when the open connection was made, 0 = closed
static uint32_t lastTrafficAt = 0;  // millis() of the last request on it
static bool waitToReconnect = false;
static uint32_t reconnectFailedAt = 0;

static SendResult classify(int status) {
  if (status >= 200 && status < 300) {
    return SendResult::Sent;
  }
  if (status > 0 && status < 500 && status != 429) {
    if (status == 401 || status == 403) {
      Serial.println(F("notify: rejected. Check DEVICE_KEY in config.h"));
    }
    return SendResult::Rejected;
  }
  return SendResult::Retry;  // network error, timeout, 429 or 5xx
}

// One POST /ring, on the open connection if there is one, otherwise on a new one.
static Reply post(const String &body, uint16_t reusedTimeoutMs) {
  Reply reply = {0, client.connected()};
  if (!http.begin(client, API_BASE_URL "/ring")) {
    Serial.println(F("notify: bad API_BASE_URL in config.h"));
    reply.status = HTTP_CODE_BAD_REQUEST;  // a config error, so classify() drops the ring
    return reply;
  }
  http.setConnectTimeout(CONNECT_TIMEOUT_MS);
  http.setTimeout(reply.reused ? reusedTimeoutMs : RESPONSE_TIMEOUT_MS);
  http.addHeader("Content-Type", "application/json");
  http.addHeader("x-api-key", DEVICE_KEY);

  uint32_t startedAt = millis();
  reply.status = http.POST(body);
  String response = reply.status > 0 ? http.getString() : http.errorToString(reply.status);
  http.end();  // keeps the connection open unless the server asked to close it
  lastTrafficAt = millis();

  if (reply.status <= 0) {
    client.stop();  // don't reuse a connection in an unknown state
    openedAt = 0;
  } else if (!reply.reused) {
    openedAt = millis();
    Serial.printf("notify: connected in %lu ms, free heap %u bytes\n",
                  (unsigned long)(millis() - startedAt), ESP.getFreeHeap());
  }
  if (reply.status <= 0 || classify(reply.status) != SendResult::Sent) {
    Serial.printf("notify: status=%d in %lu ms %s\n", reply.status,
                  (unsigned long)(millis() - startedAt), response.c_str());
  }
  return reply;
}

static SendResult sendRing(const RingEvent &ev) {
  JsonDocument doc;
  doc["deviceId"] = DEVICE_ID;
  doc["code"] = String(ev.code.value);
  doc["wifiRssi"] = WiFi.RSSI();
  doc["uptime"] = millis() / 1000;  // seconds since boot
  String body;
  serializeJson(doc, body);

  Reply reply = post(body, REUSED_RESPONSE_TIMEOUT_MS);
  if (reply.reused && classify(reply.status) == SendResult::Retry) {
    Serial.println(F("notify: open connection failed, resending on a new one"));
    reply = post(body, REUSED_RESPONSE_TIMEOUT_MS);
  }
  Serial.printf("notify: ring status=%d, %lu ms after the press, %s connection\n", reply.status,
                (unsigned long)(millis() - ev.detectedAt), reply.reused ? "kept-open" : "new");
  return classify(reply.status);
}

static void ping() {
  JsonDocument doc;
  doc["deviceId"] = DEVICE_ID;
  doc["ping"] = true;
  String body;
  serializeJson(doc, body);

  Reply reply = post(body, RESPONSE_TIMEOUT_MS);
  waitToReconnect = classify(reply.status) != SendResult::Sent;
  if (waitToReconnect) {
    reconnectFailedAt = millis();
  }
}

// Runs once a second between rings: keeps the connection open and warm.
static void keepWarm() {
  uint32_t now = millis();
  bool open = client.connected();
  if (!open && openedAt != 0) {
    // Logged so the ping interval can be checked against how long the server keeps it open.
    Serial.printf("notify: connection closed after %lu s\n", (unsigned long)(now - openedAt) / 1000);
    client.stop();
    openedAt = 0;
  }
  if (!wifiConnected()) {
    return;
  }
  if (open) {
    if (now - lastTrafficAt >= PING_EVERY_MS) {
      ping();
    }
  } else if (!waitToReconnect || now - reconnectFailedAt >= RECONNECT_RETRY_MS) {
    ping();
  }
}

static void deliver(const RingEvent &ev) {
  for (;;) {
    while (!wifiConnected()) {
      vTaskDelay(pdMS_TO_TICKS(500));
    }

    for (uint8_t attempt = 0; attempt <= RETRIES; attempt++) {
      SendResult result = sendRing(ev);
      if (result == SendResult::Sent) {
        ledFlash();
        return;
      }
      if (result == SendResult::Rejected) {
        Serial.println(F("notify: ring dropped"));
        return;
      }
      if (attempt < RETRIES) {
        Serial.printf("notify: retry %u in %lu ms\n", attempt + 1,
                      (unsigned long)BACKOFF_MS[attempt]);
        vTaskDelay(pdMS_TO_TICKS(BACKOFF_MS[attempt]));
      }
    }

    Serial.println(F("notify: all attempts failed, trying again in 30 s"));
    vTaskDelay(pdMS_TO_TICKS(RETRY_LATER_MS));
  }
}

static void notifyTask(void *) {
  client.setCACert(ROOT_CA);
  http.setReuse(true);

  RingEvent ev;
  for (;;) {
    if (xQueueReceive(queue, &ev, pdMS_TO_TICKS(TICK_MS)) == pdTRUE) {
      deliver(ev);
    } else {
      keepWarm();
    }
  }
}

void notifyBegin() {
  queue = xQueueCreate(QUEUE_SIZE, sizeof(RingEvent));
  xTaskCreatePinnedToCore(notifyTask, "notify", TASK_STACK_BYTES, nullptr, 1, nullptr,
                          ARDUINO_RUNNING_CORE);
}

void notifyQueue(const RfCode &code) {
  RingEvent ev = {code, millis()};
  if (xQueueSend(queue, &ev, 0) == pdTRUE) {
    return;
  }
  RingEvent dropped;
  xQueueReceive(queue, &dropped, 0);
  Serial.println(F("notify: queue full, dropped the oldest ring"));
  xQueueSend(queue, &ev, 0);
}
