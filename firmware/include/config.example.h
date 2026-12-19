// Silent Ring device configuration.
//
// Copy this file to config.h (same folder) and fill in the values.
// config.h is in .gitignore and must never be committed: it holds the Wi-Fi
// password and the device key.

#pragma once

// Wi-Fi (2.4 GHz only; the ESP32 can't join 5 GHz networks)
#define WIFI_SSID "your-wifi-name"
#define WIFI_PASS "your-wifi-password"

// API Gateway invoke URL of the $default stage, without a trailing slash,
// e.g. "https://abc123defg.execute-api.ap-southeast-2.amazonaws.com"
#define API_BASE_URL "https://REPLACE_ME.execute-api.ap-southeast-2.amazonaws.com"

// Value of the SSM SecureString /silent-ring/device-key
#define DEVICE_KEY "REPLACE_ME"

// Sent as "deviceId" in POST /ring
#define DEVICE_ID "esp32-front-door"

// Doorbell button code from the RF capture (docs/rf-capture.md). It always rings, with no
// learn mode needed. Codes learned with the BOOT button are accepted as well.
// Set DOORBELL_CODE to 0 to accept learned codes only.
#define DOORBELL_CODE 10509090UL
#define DOORBELL_BITS 24

// Pins (design §2.3). platformio.ini also passes these as build flags.
#ifndef RF_PIN
#define RF_PIN 27
#endif
#ifndef LED_PIN
#define LED_PIN 2
#endif

// Amazon Root CA 1, which signs the API Gateway certificate. Valid until 2038-01-17.
// SHA-256 fingerprint 8E:CD:E6:88:4F:3D:87:B1:12:5B:A3:1A:C3:FC:B1:3D:70:16:DE:7F:57:CC:90:4F:E1:CB:97:C6:AE:98:19:6E
// Source: https://www.amazontrust.com/repository/AmazonRootCA1.pem
static const char ROOT_CA[] = R"PEM(
-----BEGIN CERTIFICATE-----
MIIDQTCCAimgAwIBAgITBmyfz5m/jAo54vB4ikPmljZbyjANBgkqhkiG9w0BAQsF
ADA5MQswCQYDVQQGEwJVUzEPMA0GA1UEChMGQW1hem9uMRkwFwYDVQQDExBBbWF6
b24gUm9vdCBDQSAxMB4XDTE1MDUyNjAwMDAwMFoXDTM4MDExNzAwMDAwMFowOTEL
MAkGA1UEBhMCVVMxDzANBgNVBAoTBkFtYXpvbjEZMBcGA1UEAxMQQW1hem9uIFJv
b3QgQ0EgMTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBALJ4gHHKeNXj
ca9HgFB0fW7Y14h29Jlo91ghYPl0hAEvrAIthtOgQ3pOsqTQNroBvo3bSMgHFzZM
9O6II8c+6zf1tRn4SWiw3te5djgdYZ6k/oI2peVKVuRF4fn9tBb6dNqcmzU5L/qw
IFAGbHrQgLKm+a/sRxmPUDgH3KKHOVj4utWp+UhnMJbulHheb4mjUcAwhmahRWa6
VOujw5H5SNz/0egwLX0tdHA114gk957EWW67c4cX8jJGKLhD+rcdqsq08p8kDi1L
93FcXmn/6pUCyziKrlA4b9v7LWIbxcceVOF34GfID5yHI9Y/QCB/IIDEgEw+OyQm
jgSubJrIqg0CAwEAAaNCMEAwDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMC
AYYwHQYDVR0OBBYEFIQYzIU07LwMlJQuCFmcx7IQTgoIMA0GCSqGSIb3DQEBCwUA
A4IBAQCY8jdaQZChGsV2USggNiMOruYou6r4lK5IpDB/G/wkjUu0yKGX9rbxenDI
U5PMCCjjmCXPI6T53iHTfIUJrU6adTrCC2qJeHZERxhlbI1Bjjt/msv0tadQ1wUs
N+gDS63pYaACbvXy8MWy7Vu33PqUXHeeE6V/Uq2V8viTO96LXFvKWlJbYK8U90vv
o/ufQJVtMVT8QtPHRh8jrdkPSHCa2XV4cdFyQzR1bldZwgJcJmApzyMZFo6IQ6XU
5MsI+yMRQ+hDKXJioaldXgjUkK642M4UwtBV8ob2xJNDd2ZhwLnoQdeXeGADbkpy
rqXRfboQnoZsG4q5WTP468SQvvG5
-----END CERTIFICATE-----
)PEM";
