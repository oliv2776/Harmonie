#include <Arduino.h>
#include <SPI.h>
#include <RF24.h>
#include <IRrecv.h>
#include <IRutils.h>

// Defaults are per chip family, not per physical board. Verify pin availability
// and override these values for unusual DevKit layouts before wiring peripherals.
#if CONFIG_IDF_TARGET_ESP32
static constexpr uint8_t NRF_CE = 4, NRF_CSN = 5, SPI_SCK = 18, SPI_MISO = 19, SPI_MOSI = 23, IR_RX_PIN = 27;
static constexpr const char *CHIP_FAMILY = "ESP32";
#elif CONFIG_IDF_TARGET_ESP32S2
static constexpr uint8_t NRF_CE = 7, NRF_CSN = 10, SPI_SCK = 12, SPI_MISO = 13, SPI_MOSI = 11, IR_RX_PIN = 6;
static constexpr const char *CHIP_FAMILY = "ESP32-S2";
#elif CONFIG_IDF_TARGET_ESP32S3
static constexpr uint8_t NRF_CE = 7, NRF_CSN = 10, SPI_SCK = 12, SPI_MISO = 13, SPI_MOSI = 11, IR_RX_PIN = 6;
static constexpr const char *CHIP_FAMILY = "ESP32-S3";
#elif CONFIG_IDF_TARGET_ESP32C3
static constexpr uint8_t NRF_CE = 7, NRF_CSN = 10, SPI_SCK = 4, SPI_MISO = 5, SPI_MOSI = 6, IR_RX_PIN = 3;
static constexpr const char *CHIP_FAMILY = "ESP32-C3";
#elif CONFIG_IDF_TARGET_ESP32C6
static constexpr uint8_t NRF_CE = 7, NRF_CSN = 10, SPI_SCK = 4, SPI_MISO = 5, SPI_MOSI = 6, IR_RX_PIN = 3;
static constexpr const char *CHIP_FAMILY = "ESP32-C6";
#else
#error "Unsupported ESP32 target: add a verified pin map before building."
#endif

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
  SPI.begin(SPI_SCK, SPI_MISO, SPI_MOSI, NRF_CSN);
  if (!radio.begin(&SPI)) {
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
  if (!seen) result("IR_RECEIVE", "NO_SIGNAL", "No IR frame in 30s; point the remote at the IR receiver and press a key");
  irrecv.disableIRIn();
}

void setup() {
  Serial.begin(115200);
  delay(1200);
  Serial.print("{\"event\":\"HARMONIE_DIAG_BOOT\",\"version\":\"0.2.0\",\"chip\":\"");
  Serial.print(CHIP_FAMILY);
  Serial.println("\"}");
  Serial.print("{\"event\":\"PINMAP\",\"nrf_ce\":"); Serial.print(NRF_CE);
  Serial.print(",\"nrf_csn\":"); Serial.print(NRF_CSN);
  Serial.print(",\"nrf_sck\":"); Serial.print(SPI_SCK);
  Serial.print(",\"nrf_miso\":"); Serial.print(SPI_MISO);
  Serial.print(",\"nrf_mosi\":"); Serial.print(SPI_MOSI);
  Serial.print(",\"ir_rx\":"); Serial.print(IR_RX_PIN);
  Serial.println("}");
  testNrfSpi();
  Serial.println("{\"event\":\"INFO\",\"detail\":\"RF link test skipped: a second nRF24 plus a second MCU is required\"}");
  testIrListen();
  Serial.println("{\"event\":\"DIAGNOSTICS_DONE\"}");
}

void loop() { delay(1000); }
