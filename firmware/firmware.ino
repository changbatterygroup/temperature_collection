#include <ESP8266WiFi.h>
#include <ArduinoOTA.h>
#include <ESP8266HTTPClient.h>
#include <WiFiClient.h>
#include <ArduinoJson.h>
#include <SimpleSyslog.h>
#include <Adafruit_BME280.h>
#include <Adafruit_Sensor.h>
#include <Wire.h>
#include <math.h>

#ifndef WIFI_SSID
  #error "WIFI_SSID is not defined."
#endif
#ifndef WIFI_PASS
  #error "WIFI_PASS is not defined."
#endif
#ifndef OTA_HOSTNAME
  #error "OTA_HOSTNAME is not defined."
#endif
#ifndef OTA_PASSWORD
  #error "OTA_PASSWORD is not defined."
#endif
#ifndef SERVER_IP
  #error "SERVER_IP is not defined."
#endif
#ifndef API_KEY
  #error "API_KEY is not defined."
#endif
#ifndef TOPIC
  #error "TOPIC is not defined."
#endif


const char* ssid = WIFI_SSID;
const char* password = WIFI_PASS;
const char* ota_hostname = OTA_HOSTNAME;
const char* ota_password = OTA_PASSWORD;

Adafruit_BME280 bme;
bool bme_status = false; // Track if BME init failed

IPAddress server_ip;
SimpleSyslog syslog(ota_hostname, ota_hostname, SERVER_IP);

unsigned long previousMillis = 0;
const long INTERVAL = 30000; // 30 secs

const unsigned long WIFI_CONNECT_TIMEOUT = 30000; // 30 secs

int failedRequests = 0;
const int MAX_FAILED_REQUESTS = 5;

// Logging levels:
//   logMessage  -> serial + syslog (INFO):  boot and OTA events, rare
//   logError    -> serial + syslog (ERROR): anything that went wrong
//   logSerial   -> serial only:             routine successes. A reading that
//                  reached the server already shows in PublishDataServer.log,
//                  so sending it to syslog too only fills the disk.
// Standard syslog severity for errors (RFC 5424); PRI_INFO comes from SimpleSyslog.
const uint8_t SYSLOG_SEVERITY_ERROR = 3;

static void vlog(bool remote, uint8_t priority, const char *format, va_list args) {
  char buf[256];
  vsnprintf(buf, sizeof(buf), format, args);
  Serial.print(buf);
  if (remote) {
    syslog.printf(FAC_USER, priority, (char *)"%s", buf);
  }
}

void logMessage(const char *format, ...) {
  va_list args;
  va_start(args, format);
  vlog(true, PRI_INFO, format, args);
  va_end(args);
}

void logError(const char *format, ...) {
  va_list args;
  va_start(args, format);
  vlog(true, SYSLOG_SEVERITY_ERROR, format, args);
  va_end(args);
}

void logSerial(const char *format, ...) {
  va_list args;
  va_start(args, format);
  vlog(false, PRI_INFO, format, args);
  va_end(args);
}

void sendDataToServer() {
  if (WiFi.status() != WL_CONNECTED) {
    logError("WiFi Disconnected. Cannot send data.\n");
    WiFi.reconnect();
    return;
  }

  // Check if sensor was found during setup
  if (!bme_status) {
    logError("BME sensor missing. Cannot read.\n");
    failedRequests++;
    return;
  }

  // --- CHANGE 1: WAKE UP SENSOR ---
  // Command the sensor to take one reading now.
  bme.takeForcedMeasurement(); 

  WiFiClient client;
  HTTPClient http;

  String serverUrl = "http://" + server_ip.toString() + ":5000/log";

  if (http.begin(client, serverUrl)) {
    http.addHeader("Content-Type", "application/json");
    http.setTimeout(5000);
    http.addHeader("X-API-Key", API_KEY);

    StaticJsonDocument<256> doc;

    float tempC = bme.readTemperature();
    float pressurePa = bme.readPressure();
    float humidity = bme.readHumidity();

    float tempF = tempC * 1.8 + 32.0F;
    float pressureHpa = pressurePa / 100.0F;
    
    doc["topic"] = TOPIC;
    doc["celcius"] = roundf(tempC * 100.0) / 100.0;
    doc["fahrenheit"] = roundf(tempF * 100.0) / 100.0;
    doc["pressure"] = roundf(pressureHpa * 100.0) / 100.0;
    doc["humidity"] = roundf(humidity * 100.0) / 100.0;

    String output;
    serializeJson(doc, output);

    int httpCode = http.POST(output);
    
    if (httpCode > 0) {
        logSerial("Payload sent. C:%.2f, F:%.2f, hPa:%.2f, H:%.2f\n", 
                   (float)doc["celcius"], 
                   (float)doc["fahrenheit"], 
                   (float)doc["pressure"], 
                   (float)doc["humidity"]);
    }

    String payload = http.getString();
    payload.trim();
    payload.replace("\n", "");
    payload.replace("\r", "");

    if (httpCode >= 200 && httpCode < 300) {
      logSerial("[HTTP] Code=%d  Response: %s\n", httpCode, payload.c_str());
    } else {
      // e.g. 401 bad API key, 503 server buffering because the broker is down,
      // or a negative code when the server couldn't be reached at all.
      logError("[HTTP] Code=%d  Response: %s\n", httpCode, payload.c_str());
    }

    if(httpCode > 0) {
      failedRequests = 0;
    } else {
      failedRequests++;
    }
    
    http.end();
  } else {
    logError("[HTTP] Unable to connect\n");
    failedRequests++;
  }

  if(failedRequests >= MAX_FAILED_REQUESTS) {
    logError("Max failed requests reached. Restarting...\n");
    delay(1000);
    ESP.restart();
  }
}

void setup() {
  Serial.begin(115200);
  while (!Serial) { delay(10); }
  logMessage("\nBooting...");

  if (!server_ip.fromString(SERVER_IP)) {
      logError("FATAL: Could not parse SERVER_IP address. Halting.\n");
      while (true) { delay(1000); }
  }

  Wire.begin();

  // --- CHANGE 2: INITIALIZE BME HERE ---
  // We do this once in setup rather than in the loop
  bme_status = bme.begin(); // Try 0x76 first, change to 0x77 if needed
  if (!bme_status) {
      logError("BME280 sensor not found!\n");
  } else {
      logMessage("BME280 Found. Configuring Forced Mode.");
      
      // --- CHANGE 3: CONFIGURE FORCED MODE ---
      bme.setSampling(Adafruit_BME280::MODE_FORCED,
                    Adafruit_BME280::SAMPLING_X1, // Temp
                    Adafruit_BME280::SAMPLING_X1, // Pressure
                    Adafruit_BME280::SAMPLING_X1, // Humidity
                    Adafruit_BME280::FILTER_OFF   );
  }

  WiFi.mode(WIFI_STA);
  WiFi.begin(ssid, password);
  WiFi.setAutoReconnect(true);
  WiFi.persistent(true);

  logMessage("Connecting to WiFi SSID: %s\n", ssid);
  unsigned long wifiStart = millis();
  while (WiFi.status() != WL_CONNECTED) {
      if (millis() - wifiStart >= WIFI_CONNECT_TIMEOUT) {
          // Wrong SSID/password or no AP in range: say so and retry from scratch
          // instead of hanging forever. scripts/add_module.sh watches for this line.
          logError("\nWiFi FAILED: could not connect to %s. Restarting...\n", ssid);
          delay(1000);
          ESP.restart();
      }
      delay(500);
      Serial.print(".");
  }

  logMessage("\nWiFi connected!\n");
  logMessage("Local IP Address: %s\n", WiFi.localIP().toString().c_str());
  logMessage("Server IP Address: %s\n", server_ip.toString().c_str());
  logMessage("------------------------------------\n");

  ArduinoOTA.setHostname(ota_hostname);
  ArduinoOTA.setPassword(ota_password);
  ArduinoOTA.onStart([]() { logMessage("OTA Update: Start"); });
  ArduinoOTA.onEnd([]() { logMessage("\nOTA Update: End"); });
  ArduinoOTA.onProgress([](unsigned int p, unsigned int t) { logSerial("OTA Progress: %u%%\r", (p / (t / 100))); });
  ArduinoOTA.onError([](ota_error_t error) { logError("OTA Error[%u]\n", error); });
  ArduinoOTA.begin();
  logMessage("OTA Ready. Hostname: %s\n", ota_hostname);
  logMessage("------------------------------------");
}

void loop() {
  ArduinoOTA.handle();
  unsigned long currentMillis = millis();

  if (currentMillis - previousMillis >= INTERVAL) {
      previousMillis = currentMillis;
      // Serial only (not syslog): lets scripts/add_module.sh find the IP
      // even if it opened the port after the boot messages went by.
      Serial.printf("Local IP Address: %s\n", WiFi.localIP().toString().c_str());
      sendDataToServer();
  }
}