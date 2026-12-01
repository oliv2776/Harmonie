#include <Arduino.h>
#include <SPI.h>
#include <RF24.h>
#include <IRrecv.h>
#include <IRsend.h>
#include <IRutils.h>
#include <IRremoteESP8266.h>
#include <stdlib.h>
#include <string.h>

#ifndef HARMONIE_NRF_CE
#define HARMONIE_NRF_CE 4
#endif
#ifndef HARMONIE_NRF_CSN
#define HARMONIE_NRF_CSN 5
#endif
#ifndef HARMONIE_IR_RX
#define HARMONIE_IR_RX 27
#endif
#ifndef HARMONIE_IR_TX
#define HARMONIE_IR_TX 26
#endif

static constexpr uint8_t PIN_SPI_SCK = 18;
static constexpr uint8_t PIN_SPI_MISO = 19;
static constexpr uint8_t PIN_SPI_MOSI = 23;
static constexpr size_t SERIAL_LINE_MAX = 2200;
static constexpr size_t IR_RAW_MAX = 240;

RF24 radio(HARMONIE_NRF_CE, HARMONIE_NRF_CSN);
IRrecv irrecv(HARMONIE_IR_RX, 1024, 50, true);
IRsend irsend(HARMONIE_IR_TX);
decode_results irResults;
bool irListening = false;
bool rfListening = false;

// Paramètres radio publiés par Harmoino (voir README) : le hub écoute l'un de
// ces 12 canaux et l'appairage se fait sur une adresse commune.
static constexpr uint8_t HUB_CHANNELS[12] = {5, 8, 14, 17, 32, 35, 41, 44, 62, 65, 71, 74};
static constexpr uint64_t PAIR_ADDRESS = 0xBB0ADCA575ULL;
bool rfSniffing = false;       // balayage de l'adresse d'appairage en cours
uint8_t rfChannel = 0;         // canal actuellement écouté
uint8_t sniffIndex = 0;
uint16_t sniffDwellMs = 150;
uint32_t sniffLastHop = 0;
uint32_t sniffSweeps = 0;
uint32_t sniffPackets = 0;
char serialLine[SERIAL_LINE_MAX];
size_t serialLength = 0;

static void emitError(const char *message) {
  Serial.print(F("{\"event\":\"ERROR\",\"message\":\""));
  Serial.print(message);
  Serial.println(F("\"}"));
}

static void startIr() {
  if (!irListening) {
    irrecv.enableIRIn();
    irListening = true;
  }
  Serial.println(F("{\"event\":\"IR_LISTENING\"}"));
}

static void stopIr() {
  if (irListening) {
    irrecv.disableIRIn();
    irListening = false;
  }
  Serial.println(F("{\"event\":\"IR_STOPPED\"}"));
}

static void handleIrReceive() {
  if (!irListening || !irrecv.decode(&irResults)) return;
  Serial.print(F("{\"event\":\"IR_RX\",\"protocol\":\""));
  Serial.print(typeToString(irResults.decode_type));
  Serial.print(F("\",\"value\":\""));
  Serial.print(uint64ToString(irResults.value, 16));
  Serial.print(F("\",\"bits\":"));
  Serial.print(irResults.bits);
  Serial.print(F(",\"raw_us\":["));
  const uint16_t count = irResults.rawlen < IR_RAW_MAX ? irResults.rawlen : IR_RAW_MAX;
  for (uint16_t i = 1; i < count; ++i) {
    if (i > 1) Serial.print(',');
    Serial.print(static_cast<uint32_t>(irResults.rawbuf[i]) * 2U);
  }
  Serial.println(F("]}"));
  irrecv.resume();
}

static bool sendRawCommand(char *arguments) {
  char *save = nullptr;
  char *frequencyText = strtok_r(arguments, ",", &save);
  if (!frequencyText) return false;
  const long frequency = strtol(frequencyText, nullptr, 10);
  if (frequency < 20 || frequency > 60) return false;
  uint16_t durations[IR_RAW_MAX];
  size_t count = 0;
  while (char *token = strtok_r(nullptr, ",", &save)) {
    if (count >= IR_RAW_MAX) return false;
    char *end = nullptr;
    const unsigned long value = strtoul(token, &end, 10);
    if (end == token || *end != '\0' || value == 0 || value > 65535UL) return false;
    durations[count++] = static_cast<uint16_t>(value);
  }
  if (count < 2) return false;
  if (irListening) stopIr();
  irsend.sendRaw(durations, static_cast<uint16_t>(count), static_cast<uint16_t>(frequency));
  Serial.print(F("{\"event\":\"IR_TX_OK\",\"frequency_khz\":"));
  Serial.print(frequency);
  Serial.print(F(",\"durations\":"));
  Serial.print(count);
  Serial.println('}');
  return true;
}

static bool startRf(char *arguments) {
  char *save = nullptr;
  char *channelText = strtok_r(arguments, ",", &save);
  char *addressText = strtok_r(nullptr, ",", &save);
  if (!channelText || !addressText) return false;
  const long channel = strtol(channelText, nullptr, 10);
  char *end = nullptr;
  const uint64_t address = strtoull(addressText, &end, 0);
  if (channel < 0 || channel > 125 || end == addressText || *end != '\0' ||
      address == 0 || address > 0xFFFFFFFFFFULL) return false;
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return false;
  }
  rfChannel = static_cast<uint8_t>(channel);
  radio.setChannel(rfChannel);
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.openReadingPipe(1, address & 0xFFFFFFFF00ULL);
  radio.openReadingPipe(2, address);
  radio.startListening();
  rfListening = true;
  Serial.print(F("{\"event\":\"RF_LISTENING\",\"channel\":"));
  Serial.print(channel);
  Serial.print(F(",\"address\":\"0x"));
  Serial.print(static_cast<uint32_t>(address >> 32), HEX);
  Serial.print(static_cast<uint32_t>(address), HEX);
  Serial.println(F("\"}"));
  return true;
}

/// Les paquets Harmony d'origine se terminent par un octet qui rend la somme de
/// tous les octets égale à 0 modulo 256 (vérifié sur les messages d'Harmoino).
/// C'est un bon filtre pour séparer de vrais paquets Harmony du bruit.
static bool checksumOk(const uint8_t *payload, uint8_t length) {
  uint16_t sum = 0;
  for (uint8_t i = 0; i < length; ++i) sum += payload[i];
  return (sum & 0xFF) == 0;
}

/// Balayage de l'adresse d'appairage commune sur les 12 canaux.
/// Mettre la télécommande en mode appairage, puis lancer cette commande :
/// si un paquet de 22 octets arrive, la télécommande parle le même langage
/// radio que celui décrit par Harmoino. Rien d'autre n'est émis que les
/// acquittements automatiques du nRF24 (sans données) : l'acquittement
/// automatique est obligatoire pour recevoir des longueurs dynamiques.
static bool startRfSniffPair(char *arguments) {
  uint16_t dwell = 150;
  if (arguments && *arguments) {
    char *end = nullptr;
    const long value = strtol(arguments, &end, 10);
    if (end == arguments || *end != '\0' || value < 50 || value > 2000) return false;
    dwell = static_cast<uint16_t>(value);
  }
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return false;
  }
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.openReadingPipe(1, PAIR_ADDRESS);
  sniffDwellMs = dwell;
  sniffIndex = 0;
  sniffSweeps = 0;
  sniffPackets = 0;
  rfChannel = HUB_CHANNELS[0];
  radio.setChannel(rfChannel);
  radio.startListening();
  rfListening = true;
  rfSniffing = true;
  sniffLastHop = millis();
  Serial.print(F("{\"event\":\"RF_SNIFF_PAIR\",\"address\":\"0xBB0ADCA575\",\"dwell_ms\":"));
  Serial.print(dwell);
  Serial.println(F(",\"channels\":[5,8,14,17,32,35,41,44,62,65,71,74]}"));
  return true;
}

static void hopSniff() {
  if (!rfSniffing || millis() - sniffLastHop < sniffDwellMs) return;
  sniffLastHop = millis();
  sniffIndex = (sniffIndex + 1) % 12;
  radio.stopListening();
  rfChannel = HUB_CHANNELS[sniffIndex];
  radio.setChannel(rfChannel);
  radio.startListening();
  if (sniffIndex == 0) {
    ++sniffSweeps;
    Serial.print(F("{\"event\":\"RF_SNIFF_SWEEP\",\"sweeps\":"));
    Serial.print(sniffSweeps);
    Serial.print(F(",\"packets\":"));
    Serial.print(sniffPackets);
    Serial.println('}');
  }
}

static void stopRf() {
  if (rfListening) radio.stopListening();
  rfListening = false;
  rfSniffing = false;
  Serial.println(F("{\"event\":\"RF_STOPPED\"}"));
}

static void handleRfReceive() {
  if (!rfListening) return;
  uint8_t pipe = 0;
  if (!radio.available(&pipe)) return;
  const uint8_t length = radio.getDynamicPayloadSize();
  if (length == 0 || length > 32) {
    radio.flush_rx();
    emitError("invalid nRF24 dynamic payload length");
    return;
  }
  uint8_t payload[32] = {};
  radio.read(payload, length);
  ++sniffPackets;
  Serial.print(F("{\"event\":\"RF_RX\",\"channel\":"));
  Serial.print(rfChannel);
  Serial.print(F(",\"checksum_ok\":"));
  Serial.print(checksumOk(payload, length) ? F("true") : F("false"));
  Serial.print(F(",\"pipe\":"));
  Serial.print(pipe);
  Serial.print(F(",\"length\":"));
  Serial.print(length);
  Serial.print(F(",\"payload_hex\":\""));
  for (uint8_t i = 0; i < length; ++i) {
    if (payload[i] < 16) Serial.print('0');
    Serial.print(payload[i], HEX);
  }
  Serial.println(F("\"}"));
}

static void processLine(char *line) {
  char *separator = strchr(line, ',');
  if (separator) *separator++ = '\0';
  if (strcmp(line, "PING") == 0) {
    Serial.println(F("{\"event\":\"PONG\",\"firmware\":\"harmonie-controller-0.1\"}"));
  } else if (strcmp(line, "IR_LISTEN") == 0) {
    startIr();
  } else if (strcmp(line, "IR_STOP") == 0) {
    stopIr();
  } else if (strcmp(line, "IR_SEND_RAW") == 0 && separator) {
    if (!sendRawCommand(separator)) emitError("invalid IR_SEND_RAW; expected khz,duration_us,...");
  } else if (strcmp(line, "RF_SNIFF_PAIR") == 0) {
    if (!startRfSniffPair(separator)) emitError("invalid RF_SNIFF_PAIR; expected optional dwell_ms 50-2000");
  } else if (strcmp(line, "RF_STOP") == 0) {
    stopRf();
  } else if (strcmp(line, "RF_LISTEN") == 0 && separator) {
    if (!startRf(separator)) emitError("invalid RF_LISTEN; expected channel,40_bit_address");
  } else {
    emitError("unknown command");
  }
}

static void pollSerial() {
  while (Serial.available()) {
    const char c = static_cast<char>(Serial.read());
    if (c == '\r') continue;
    if (c == '\n') {
      serialLine[serialLength] = '\0';
      if (serialLength) processLine(serialLine);
      serialLength = 0;
    } else if (serialLength < SERIAL_LINE_MAX - 1) {
      serialLine[serialLength++] = c;
    } else {
      serialLength = 0;
      emitError("serial command too long");
    }
  }
}

void setup() {
  Serial.begin(115200);
  delay(800);
  SPI.begin(PIN_SPI_SCK, PIN_SPI_MISO, PIN_SPI_MOSI);
  irsend.begin();
  Serial.println(F("{\"event\":\"BOOT\",\"firmware\":\"harmonie-controller-0.1\",\"chip\":\"ESP32\"}"));
  Serial.println(F("{\"event\":\"READY\",\"commands\":\"PING,IR_LISTEN,IR_STOP,IR_SEND_RAW,RF_LISTEN,RF_SNIFF_PAIR,RF_STOP\"}"));
}

void loop() {
  pollSerial();
  handleIrReceive();
  handleRfReceive();
  hopSniff();
  delay(1);
}
