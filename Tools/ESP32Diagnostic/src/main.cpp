#include <Arduino.h>
#include <SPI.h>
#include <RF24.h>
#include <IRrecv.h>
#include <IRutils.h>

// ESP32 DevKit (VSPI) defaults. Confirm your board before wiring.
static constexpr uint8_t NRF_CE = 4;
static constexpr uint8_t NRF_CSN = 5;
static constexpr uint8_t IR_RX_PIN = 27;

RF24 radio(NRF_CE, NRF_CSN);
IRrecv irrecv(IR_RX_PIN, 1024, 50, true);
decode_results irResults;

static void result(const char *test, const char *status, const String &detail = "") {
  Serial.print("{\"test\":\""); Serial.print(test);
  Serial.print("\",\"status\":\""); Serial.print(status);
  Serial.print("\",\"detail\":\""); Serial.print(detail);
  Serial.println("\"}");
}

static void testNrfSpi() {
  Serial.println("{\"event\":\"TEST_START\",\"test\":\"NRF24_SPI\"}");
  if (!radio.begin()) {
    result("NRF24_SPI", "FAIL", "radio.begin() failed; check 3.3V, GND, CE, CSN and SPI wiring");
    return;
  }
  radio.powerDown();
  result("NRF24_SPI", "PASS", "nRF24 responds over SPI");
}

static void testIrListen() {
  Serial.println("{\"event\":\"TEST_START\",\"test\":\"IR_RECEIVE\",\"duration_s\":30}");
  irrecv.enableIRIn();
  const uint32_t started = millis();
  bool seen = false;
  while (millis() - started < 30000) {
    if (irrecv.decode(&irResults)) {
      String decoded = typeToString(irResults.decode_type);
      String value = uint64ToString(irResults.value, 16);
      result("IR_RECEIVE", "PASS", "protocol=" + decoded + " value=0x" + value);
      irrecv.resume();
      seen = true;
      break;
    }
    delay(5);
  }
  if (!seen) result("IR_RECEIVE", "NO_SIGNAL", "No IR frame in 30s; point the remote at the VS1838B and press a key");
  irrecv.disableIRIn();
}

void setup() {
  Serial.begin(115200);
  delay(1200);
  Serial.println("{\"event\":\"HARMONIE_DIAG_BOOT\",\"version\":\"0.1.0\",\"board\":\"esp32dev\"}");
  Serial.println("{\"event\":\"PINMAP\",\"nrf_ce\":4,\"nrf_csn\":5,\"nrf_sck\":18,\"nrf_miso\":19,\"nrf_mosi\":23,\"ir_rx\":27}");
  testNrfSpi();
  Serial.println("{\"event\":\"INFO\",\"detail\":\"RF link test skipped: a second nRF24 plus a second MCU is required\"}");
  testIrListen();
  Serial.println("{\"event\":\"DIAGNOSTICS_DONE\"}");
}

void loop() {
  delay(1000);
}
