#include <Arduino.h>
#include <SPI.h>
#include <Preferences.h>  // vu par le LDF de PlatformIO (utilisé par les en-têtes du composant)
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

static void stopRf();

// --- Mode appairage : l'ESP32 joue le role du hub -------------------------
// La telecommande emet sa trame de 22 octets vers l'adresse commune, et c'est
// la reponse en ACK payload qui lui attribue son adresse reseau (Harmoino).
bool pairMode = false;
uint64_t pairAddress = 0;
uint8_t pairChannelIndex = 0;
uint32_t pairLastHop = 0;
uint32_t pairFrames = 0;
uint32_t pairShortFrames = 0;
uint8_t pairResponse[22] = {};
// Dernière trame d'appairage reçue : elle sert de modèle pour la réponse, car
// la télécommande attend probablement un écho de son identifiant de burst.
uint8_t pairLastFrame[32] = {};
uint8_t pairLastLength = 0;
bool pairReponsePrete = false;
uint8_t pairVariante = 2;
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
  // le recepteur reste actif : il capte l'emission, ce qui sert de test de bouclage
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
static uint64_t sniffAddress = 0xBB0ADCA575ULL;   // adresse écoutée

static bool startRfSniffPair(char *arguments) {
  uint16_t dwell = 150;
  sniffAddress = PAIR_ADDRESS;
  if (arguments && *arguments) {
    char *end = nullptr;
    const long value = strtol(arguments, &end, 10);
    if (end == arguments || value < 50 || value > 2000) return false;
    dwell = static_cast<uint16_t>(value);
    // adresse facultative après la virgule : RF_SNIFF_PAIR,150,0xA9A9964208
    if (*end == ',') {
      char *fin2 = nullptr;
      const uint64_t a = strtoull(end + 1, &fin2, 0);
      if (a != 0 && a <= 0xFFFFFFFFFFULL) sniffAddress = a;
    }
  }
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return false;
  }
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.openReadingPipe(1, sniffAddress);
  radio.openReadingPipe(2, sniffAddress & 0xFFFFFFFF00ULL);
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
  Serial.print(F("{\"event\":\"RF_SNIFF_PAIR\",\"address\":\"0x"));
  for (int i = 4; i >= 0; --i) {
    const uint8_t o = static_cast<uint8_t>((sniffAddress >> (i * 8)) & 0xFF);
    if (o < 16) Serial.print('0');
    Serial.print(o, HEX);
  }
  Serial.print(F("\",\"dwell_ms\":"));
  Serial.print(dwell);
  Serial.println(F(",\"channels\":[5,8,14,17,32,35,41,44,62,65,71,74]}"));
  return true;
}

/// Compose la trame de 22 octets qui attribue l'adresse a la telecommande.
static void construireReponseAppairage(uint64_t adresse, uint8_t variante) {
  static const uint8_t modele[22] = {
      0xF2, 0x5F, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
      0x28, 0x40, 0x1E, 0x04, 0x02, 0x07, 0x0C,
      0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00};
  memcpy(pairResponse, modele, sizeof(modele));
  // Variante 2 : on part de la trame réellement reçue (écho de l'identifiant).
  if (variante == 2 && pairLastLength == 22) {
    memcpy(pairResponse, pairLastFrame, 22);
  }
  for (int i = 0; i < 5; ++i) {
    pairResponse[3 + i] = static_cast<uint8_t>((adresse >> (32 - i * 8)) & 0xFF);
  }
  if (variante == 1) pairResponse[7] = static_cast<uint8_t>(pairResponse[7] + 1);
  if (variante == 3 && pairLastLength > 0) {
    pairResponse[0] = pairLastFrame[0];          // écho de l'identifiant courant
    pairResponse[1] = pairLastFrame[1];
    pairResponse[2] = pairLastFrame[2];
  } else if (variante != 2) {
    pairResponse[0] = static_cast<uint8_t>(adresse & 0xFF);
  }
  if (variante == 6 && pairLastLength > 0) {
    // RSP1 : le recepteur doit renvoyer en tete l'octet prefixe de la trame
    // courte de l'appareil (verifie par ludevice::pair_radiotransact), puis
    // l'adresse attribuee aux octets 3 a 7.
    static const uint8_t rsp6[22] = {
        0x00, 0x1F, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x14, 0x40, 0x0B, 0x04, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00};
    memcpy(pairResponse, rsp6, sizeof(rsp6));
    pairResponse[0] = pairLastFrame[0];      // préfixe : celui de la trame reçue
    for (int i = 0; i < 5; ++i) {
      pairResponse[3 + i] = static_cast<uint8_t>((adresse >> (32 - i * 8)) & 0xFF);
    }
    uint8_t s6 = 0;
    for (int i = 0; i < 21; ++i) s6 = static_cast<uint8_t>(s6 + pairResponse[i]);
    pairResponse[21] = static_cast<uint8_t>(0x100 - s6);
    return;
  }
  if (variante == 5) {
    // Reponse de recepteur Unifying (RSP1) : l'appareil n'en lit que
    // l'adresse (octets 3 a 7) et le WPID du recepteur (octets 9 et 10).
    static const uint8_t rsp1[22] = {
        0x00, 0x1F, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x14, 0x40, 0x0B, 0x04, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00};
    memcpy(pairResponse, rsp1, sizeof(rsp1));
    for (int i = 0; i < 5; ++i) {
      pairResponse[3 + i] = static_cast<uint8_t>((adresse >> (32 - i * 8)) & 0xFF);
    }
    uint8_t somme5 = 0;
    for (int i = 0; i < 21; ++i) somme5 = static_cast<uint8_t>(somme5 + pairResponse[i]);
    pairResponse[21] = static_cast<uint8_t>(0x100 - somme5);
    return;
  }
  if (variante == 4 && pairLastLength > 0) {
    // La télécommande proposerait l'octet de poids faible de l'adresse dans le
    // premier octet de sa trame ; le hub confirme le reste.
    const uint64_t adresse4 = (adresse & 0xFFFFFFFF00ULL) | pairLastFrame[0];
    for (int i = 0; i < 5; ++i) {
      pairResponse[3 + i] = static_cast<uint8_t>((adresse4 >> (32 - i * 8)) & 0xFF);
    }
    pairResponse[0] = pairLastFrame[0];
  }
  if (variante == 3 || variante == 4) {
    uint8_t somme3 = 0;
    for (int i = 0; i < 21; ++i) somme3 = static_cast<uint8_t>(somme3 + pairResponse[i]);
    pairResponse[21] = static_cast<uint8_t>(0x100 - somme3);
    return;
  }
  uint8_t somme = 0;
  for (int i = 0; i < 21; ++i) somme = static_cast<uint8_t>(somme + pairResponse[i]);
  pairResponse[21] = static_cast<uint8_t>(0x100 - somme);
}

static void armerReponseAppairage() {
  radio.flush_tx();   // ne jamais laisser une reponse perimee en file
  radio.writeAckPayload(1, pairResponse, sizeof(pairResponse));
}

static bool startRfPair(char *arguments) {
  uint64_t adresse = 0xF305984508ULL;
  uint8_t variante = 2;   // par défaut : écho de la trame reçue
  if (arguments && *arguments) {
    char *end = nullptr;
    adresse = strtoull(arguments, &end, 0);
    if (end == arguments || adresse == 0 || adresse > 0xFFFFFFFFFFULL) return false;
    if (*end == ',') variante = static_cast<uint8_t>(strtol(end + 1, nullptr, 10));
  }
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return false;
  }
  stopRf();
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.enableAckPayload();
  radio.openReadingPipe(1, PAIR_ADDRESS);
  pairVariante = variante;
  pairLastLength = 0;
  construireReponseAppairage(adresse, variante);
  armerReponseAppairage();
  pairAddress = adresse;
  pairChannelIndex = 0;
  pairFrames = 0;
  pairShortFrames = 0;
  rfChannel = HUB_CHANNELS[0];
  radio.setChannel(rfChannel);
  radio.startListening();
  rfListening = true;
  pairMode = true;
  pairLastHop = millis();
  Serial.print(F("{\"event\":\"RF_PAIRING\",\"adresse\":\"0x"));
  for (int i = 4; i >= 0; --i) {
    const uint8_t octet = static_cast<uint8_t>((adresse >> (i * 8)) & 0xFF);
    if (octet < 16) Serial.print('0');
    Serial.print(octet, HEX);
  }
  Serial.print(F("\",\"variante\":"));
  Serial.print(variante);
  Serial.print(F(",\"reponse_hex\":\""));
  for (uint8_t i = 0; i < sizeof(pairResponse); ++i) {
    if (pairResponse[i] < 16) Serial.print('0');
    Serial.print(pairResponse[i], HEX);
  }
  Serial.println(F("\"}"));
  return true;
}

static void hopPairing() {
  if (!pairMode || millis() - pairLastHop < 400) return;
  pairLastHop = millis();
  pairChannelIndex = static_cast<uint8_t>((pairChannelIndex + 1) % 12);
  radio.stopListening();
  rfChannel = HUB_CHANNELS[pairChannelIndex];
  radio.setChannel(rfChannel);
  radio.startListening();
  armerReponseAppairage();
}

static void stopPairing() {
  if (pairMode) {
    radio.stopListening();
    pairMode = false;
    rfListening = false;
    Serial.println(F("{\"event\":\"RF_PAIRING_STOPPED\"}"));
  }
}

/// Test décisif : émet une trame vers l'adresse d'appairage et indique si une
/// réponse arrive dans l'ACK. C'est ce qui manquait pour savoir si le mécanisme
/// ACK payload fonctionne, indépendamment du contenu de la trame.
static void testerAckPayload() {
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return;
  }
  stopRf();
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.enableAckPayload();
  radio.setAutoAck(true);
  radio.setChannel(HUB_CHANNELS[0]);
  radio.openWritingPipe(PAIR_ADDRESS);
  uint8_t trame[22];
  for (uint8_t i = 0; i < sizeof(trame); ++i) trame[i] = i;
  Serial.print(F("{\"event\":\"ACK_TEST_DEBUT\",\"canal\":"));
  Serial.print(HUB_CHANNELS[0]);
  Serial.print(F(",\"trame_hex\":\""));
  for (uint8_t i = 0; i < sizeof(trame); ++i) {
    if (trame[i] < 16) Serial.print('0');
    Serial.print(trame[i], HEX);
  }
  Serial.println(F("\"}"));
  for (uint8_t essai = 0; essai < 5; ++essai) {
    const bool ecrit = radio.write(trame, sizeof(trame));
    Serial.print(F("{\"event\":\"ACK_TEST_ESSAI\",\"numero\":"));
    Serial.print(essai + 1);
    Serial.print(F(",\"ecriture\":"));
    Serial.print(ecrit ? F("true") : F("false"));
    Serial.print(F(",\"ack_payload\":"));
    if (radio.isAckPayloadAvailable()) {
      const uint8_t taille = radio.getDynamicPayloadSize();
      uint8_t reponse[32] = {};
      radio.read(reponse, taille);
      Serial.print(F("\""));
      for (uint8_t i = 0; i < taille; ++i) {
        if (reponse[i] < 16) Serial.print('0');
        Serial.print(reponse[i], HEX);
      }
      Serial.print(F("\",\"taille\":"));
      Serial.print(taille);
    } else {
      Serial.print(F("null,\"taille\":0"));
    }
    Serial.println('}');
    delay(400);
  }
  Serial.println(F("{\"event\":\"ACK_TEST_FIN\"}"));
}

/// Balayage automatique des variantes de réponse RSP1.
/// La télécommande ne passe à la phase 2 que si elle accepte notre réponse :
/// on surveille donc l'octet 2 des trames de 22 octets (01 = phase 1, 02 = phase 2)
/// et l'adresse (octets 3 à 7), qui doit quitter l'état nul.
bool pairSweep = false;
uint16_t pairSweepIndex = 0;
uint32_t pairSweepDebut = 0;

static void construireVariante(uint16_t index, uint64_t adresse) {
  // 2 préfixes x 2 types de rapport x 2 keep-alive x 3 WPID = 24 combinaisons
  const uint8_t prefixes[2] = {0x00, 0xE1};
  // 0x1F = reponse du recepteur (LOGITacker) ; 0x5F/0xDF = trames d'appareil
  const uint8_t rapports[3] = {0x1F, 0x5F, 0xDF};
  const uint8_t keepalive[2] = {0x14, 0x28};
  const uint8_t wpids[3][2] = {{0x40, 0x0B}, {0x40, 0x21}, {0x00, 0x04}};
  const uint8_t p = prefixes[index % 2];
  const uint8_t r = rapports[(index / 2) % 3];
  const uint8_t k = keepalive[(index / 4) % 2];
  const uint8_t w = (index / 8) % 3;
  uint8_t t[22] = {};
  t[0] = p;
  t[1] = r;
  t[2] = 0x01;
  for (int i = 0; i < 5; ++i) t[3 + i] = (adresse >> (32 - i * 8)) & 0xFF;
  t[8] = k;
  t[9] = wpids[w][0];
  t[10] = wpids[w][1];
  t[11] = 0x04;
  uint8_t somme = 0;
  for (int i = 0; i < 21; ++i) somme = static_cast<uint8_t>(somme + t[i]);
  t[21] = static_cast<uint8_t>(0x100 - somme);
  memcpy(pairResponse, t, 22);
}

static bool startRfPairSweep(char *arguments) {
  uint64_t adresse = 0xF305984508ULL;
  if (arguments && *arguments) {
    char *end = nullptr;
    adresse = strtoull(arguments, &end, 0);
    if (end == arguments || adresse == 0) return false;
  }
  if (!startRfPair(nullptr)) return false;
  pairAddress = adresse;
  pairVariante = 7;
  pairSweep = true;
  pairSweepIndex = 0;
  pairSweepDebut = millis();
  construireVariante(0, adresse);
  armerReponseAppairage();
  Serial.println(F("{\"event\":\"RF_SWEEP_DEBUT\",\"variantes\":24}"));
  return true;
}

/// Mode hub : écoute une adresse de routine et répond aux keep-alives par un
/// ACK payload, comme le fait un récepteur Unifying. Si la télécommande accepte,
/// elle cesse de chercher son hub et envoie ses appuis de touches.
bool hubMode = false;
uint64_t hubAddress = 0;
uint16_t hubChannelIndex = 0;
uint32_t hubLastHop = 0;
uint32_t hubKeepAlive = 0;
uint8_t hubTrame[10] = {};

static void armerHub(uint8_t sequence) {
  // Réponse de hub observée dans les traces : 00 40 00 <seq> <somme>
  hubTrame[0] = 0x00;
  hubTrame[1] = 0x40;          // type KEEP_ALIVE
  hubTrame[2] = 0x00;
  hubTrame[3] = sequence;
  hubTrame[4] = 0x00;
  uint8_t somme = 0;
  for (int i = 0; i < 4; ++i) somme = static_cast<uint8_t>(somme + hubTrame[i]);
  hubTrame[4] = static_cast<uint8_t>(0x100 - somme);
  radio.writeAckPayload(1, hubTrame, 5);
  radio.writeAckPayload(2, hubTrame, 5);
}

static bool startHub(char *arguments) {
  uint64_t adresse = 0;
  if (arguments && *arguments) {
    char *end = nullptr;
    adresse = strtoull(arguments, &end, 0);
  }
  if (adresse == 0 || adresse > 0xFFFFFFFFFFULL) {
    emitError("RF_HUB; expected 40_bit_address");
    return false;
  }
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return false;
  }
  stopRf();
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.enableAckPayload();
  radio.setAutoAck(true);
  radio.openReadingPipe(1, adresse);
  // La telecommande essaie d'abord l'adresse dont le dernier octet est nul
  // (voir Harmoino) : sans ce second tuyau, on ne recoit rien.
  radio.openReadingPipe(2, adresse & 0xFFFFFFFF00ULL);
  hubAddress = adresse;
  hubKeepAlive = 0;
  hubChannelIndex = 0;
  rfChannel = HUB_CHANNELS[0];
  radio.setChannel(rfChannel);
  radio.startListening();
  armerHub(0);
  rfListening = true;
  hubMode = true;
  hubLastHop = millis();
  Serial.print(F("{\"event\":\"RF_HUB\",\"adresse\":\"0x"));
  for (int i = 4; i >= 0; --i) {
    const uint8_t o = static_cast<uint8_t>((adresse >> (i * 8)) & 0xFF);
    if (o < 16) Serial.print('0');
    Serial.print(o, HEX);
  }
  Serial.println(F("\"}"));
  return true;
}

static void hopHub() {
  if (!hubMode || millis() - hubLastHop < 300) return;
  hubLastHop = millis();
  hubChannelIndex = static_cast<uint8_t>((hubChannelIndex + 1) % 12);
  radio.stopListening();
  rfChannel = HUB_CHANNELS[hubChannelIndex];
  radio.setChannel(rfChannel);
  radio.startListening();
  armerHub(static_cast<uint8_t>(hubKeepAlive));
}

/// Envoie une trame brute à l'adresse d'appairage sur les 11 canaux, et rapporte
/// la réponse reçue dans l'ACK. C'est le moyen d'obtenir les octets exacts que
/// le récepteur renvoie à une trame d'appairage donnée.
static void envoyerTrameBrute(char *arguments) {
  if (!arguments || !*arguments) {
    emitError("RF_RAW; expected hex payload");
    return;
  }
  uint8_t trame[32] = {};
  uint8_t longueur = 0;
  const char *p = arguments;
  while (*p && longueur < sizeof(trame)) {
    while (*p == ' ' || *p == ':') ++p;
    if (!*p) break;
    char duo[3] = {p[0], p[1] ? p[1] : '0', 0};
    trame[longueur++] = static_cast<uint8_t>(strtol(duo, nullptr, 16));
    p += (p[1] ? 2 : 1);
  }
  if (longueur < 5) {
    emitError("RF_RAW; payload too short");
    return;
  }
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return;
  }
  stopRf();
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.enableAckPayload();
  radio.setAutoAck(true);
  radio.openWritingPipe(PAIR_ADDRESS);
  Serial.print(F("{\"event\":\"RF_RAW_DEBUT\",\"longueur\":"));
  Serial.print(longueur);
  Serial.println('}');
  for (uint8_t i = 0; i < 11; ++i) {
    radio.setChannel(HUB_CHANNELS[i]);
    delay(3);
    const bool ecrit = radio.write(trame, longueur);
    Serial.print(F("{\"event\":\"RF_RAW_ESSAI\",\"canal\":"));
    Serial.print(HUB_CHANNELS[i]);
    Serial.print(F(",\"ecriture\":"));
    Serial.print(ecrit ? F("true") : F("false"));
    Serial.print(F(",\"ack_payload\":"));
    if (radio.isAckPayloadAvailable()) {
      const uint8_t taille = radio.getDynamicPayloadSize();
      uint8_t reponse[32] = {};
      radio.read(reponse, taille);
      Serial.print(F("\""));
      for (uint8_t k = 0; k < taille; ++k) {
        if (reponse[k] < 16) Serial.print('0');
        Serial.print(reponse[k], HEX);
      }
      Serial.print(F("\",\"taille\":"));
      Serial.print(taille);
      Serial.println('}');
      Serial.println(F("{\"event\":\"RF_RAW_TROUVE\"}"));
      return;
    }
    Serial.println(F("null,\"taille\":0}"));
    delay(120);
  }
  Serial.println(F("{\"event\":\"RF_RAW_FIN\"}"));
}

/// Observateur pur : écoute sans JAMAIS accuser réception, pour ne pas
/// perturber une conversation entre la télécommande et un vrai récepteur.
bool watchMode = false;
uint8_t watchIndex = 0;
uint32_t watchLastHop = 0;

static bool startWatch(char *arguments) {
  uint64_t adresse = PAIR_ADDRESS;
  uint16_t dwell = 120;
  if (arguments && *arguments) {
    char *end = nullptr;
    const long v = strtol(arguments, &end, 10);
    if (end != arguments && v >= 50 && v <= 2000) dwell = static_cast<uint16_t>(v);
    if (end && *end == ',') {
      char *fin = nullptr;
      const uint64_t a = strtoull(end + 1, &fin, 0);
      if (a != 0 && a <= 0xFFFFFFFFFFULL) adresse = a;
    }
  }
  if (!radio.begin()) {
    emitError("nRF24 not responding on SPI; check 3.3V, GND and pinout");
    return false;
  }
  stopRf();
  radio.setDataRate(RF24_2MBPS);
  radio.setAddressWidth(5);
  radio.enableDynamicPayloads();
  radio.setCRCLength(RF24_CRC_16);
  radio.setAutoAck(false);          // <<< aucune réponse émise
  radio.openReadingPipe(1, adresse);
  radio.openReadingPipe(2, adresse & 0xFFFFFFFF00ULL);
  sniffDwellMs = dwell;
  watchIndex = 0;
  rfChannel = HUB_CHANNELS[0];
  radio.setChannel(rfChannel);
  radio.startListening();
  rfListening = true;
  watchMode = true;
  watchLastHop = millis();
  Serial.print(F("{\"event\":\"RF_WATCH\",\"adresse\":\"0x"));
  for (int i = 4; i >= 0; --i) {
    const uint8_t o = static_cast<uint8_t>((adresse >> (i * 8)) & 0xFF);
    if (o < 16) Serial.print('0');
    Serial.print(o, HEX);
  }
  Serial.println(F("\",\"ack_desactive\":true}"));
  return true;
}

static void hopWatch() {
  if (!watchMode || millis() - watchLastHop < sniffDwellMs) return;
  watchLastHop = millis();
  watchIndex = static_cast<uint8_t>((watchIndex + 1) % 12);
  radio.stopListening();
  rfChannel = HUB_CHANNELS[watchIndex];
  radio.setChannel(rfChannel);
  radio.startListening();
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

// Le protocole (appairage Unifying, couche HOT, getProvisionInfo) vit dans le
// composant ESPHome : une seule source pour le contrôleur et pour ESPHome.
// platformio.ini ajoute esphome/components/harmonie_hub au chemin d'inclusion.
static void harmony_on_ir(const uint16_t *d, uint16_t n, uint16_t khz, uint8_t repeats) {
  for (uint8_t r = 0; r < repeats; ++r) irsend.sendRaw(d, n, khz);
}
static void harmony_on_cmd(const uint8_t *json, size_t n) { (void) json; (void) n; }
static void harmony_on_brut(const uint8_t *d, size_t n) { (void) d; (void) n; }
static void harmony_on_bthid(const uint8_t *d, size_t n, const uint8_t *j, size_t nj) { (void) d; (void) n; (void) j; (void) nj; }
static size_t harmony_bt_adresses(char *out, size_t n) { (void) out; (void) n; return 0; }
static void harmony_on_diag(const char *q, const uint8_t *d, size_t n) { (void) q; (void) d; (void) n; }
static bool harmony_tz_posix(char *out, size_t n) { (void) out; (void) n; return false; }
static void harmony_on_put(const char *nom, const uint8_t *j, size_t n) { (void) nom; (void) j; (void) n; }

#define HARMONIE_CORE_CONTEXT
#include "unifying_core.h"
#include "hot_core.h"

static void stopRf() {
  hubPairMode = false;
  if (rfListening) radio.stopListening();
  rfListening = false;
  rfSniffing = false;
  pairMode = false;
  hubMode = false;
  watchMode = false;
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
  if (hubPairMode) {
    hpRecevoir(pipe, payload, length);
    if (hpPhase >= 4) hotRecevoir(pipe, payload, length);
    aqRemplir();
    return;   // pas de RF_RX par trame : le journal reste lisible
  }
  if (watchMode) {
    Serial.print(F("{\"event\":\"WATCH_RX\",\"channel\":"));
    Serial.print(rfChannel);
    Serial.print(F(",\"length\":"));
    Serial.print(length);
    Serial.print(F(",\"payload_hex\":\""));
    for (uint8_t i = 0; i < length; ++i) {
      if (payload[i] < 16) Serial.print('0');
      Serial.print(payload[i], HEX);
    }
    Serial.println(F("\"}"));
  }
  if (hubMode) {
    ++hubKeepAlive;
    armerHub(static_cast<uint8_t>(hubKeepAlive));
    Serial.print(F("{\"event\":\"HUB_RX\",\"channel\":"));
    Serial.print(rfChannel);
    Serial.print(F(",\"length\":"));
    Serial.print(length);
    Serial.print(F(",\"payload_hex\":\""));
    for (uint8_t i = 0; i < length; ++i) {
      if (payload[i] < 16) Serial.print('0');
      Serial.print(payload[i], HEX);
    }
    Serial.println(F("\"}"));
  }
  if (pairMode) {
    if (length == 22) {
      ++pairFrames;
      // Acceptation = la telecommande passe en phase 2 ou reprend une adresse
      const bool phase2 = (payload[2] == 0x02);
      bool adresseNonNulle = false;
      for (uint8_t i = 3; i < 8; ++i) if (payload[i] != 0) adresseNonNulle = true;
      if (pairSweep && (phase2 || adresseNonNulle)) {
        Serial.print(F("{\"event\":\"RF_SWEEP_ACCEPTE\",\"variante\":"));
        Serial.print(pairSweepIndex);
        Serial.print(F(",\"adresse\":\""));
        for (uint8_t i = 3; i < 8; ++i) { if (payload[i] < 16) Serial.print('0'); Serial.print(payload[i], HEX); }
        Serial.print(F("\",\"phase2\":"));
        Serial.print(phase2 ? F("true") : F("false"));
        Serial.println('}');
        pairSweep = false;
      }
      if (length <= sizeof(pairLastFrame)) {
        memcpy(pairLastFrame, payload, length);
        pairLastLength = length;
        construireReponseAppairage(pairAddress, pairVariante);
      }
    } else if (length == 5) {
      ++pairShortFrames;
    }
    if (pairVariante == 6 && length > 0 && length <= sizeof(pairLastFrame)) {
      pairLastFrame[0] = payload[0];
      pairLastLength = length;
      construireReponseAppairage(pairAddress, pairVariante);
    }
    if ((pairVariante == 3 || pairVariante == 4 || pairVariante == 6) &&
        length <= sizeof(pairLastFrame)) {
      memcpy(pairLastFrame, payload, length);
      pairLastLength = length;
      construireReponseAppairage(pairAddress, pairVariante);
    }
    Serial.print(F("{\"event\":\"RF_PAIR_RX\",\"channel\":"));
    Serial.print(rfChannel);
    Serial.print(F(",\"length\":"));
    Serial.print(length);
    Serial.print(F(",\"payload_hex\":\""));
    for (uint8_t i = 0; i < length; ++i) {
      if (payload[i] < 16) Serial.print('0');
      Serial.print(payload[i], HEX);
    }
    Serial.println(F("\"}"));
    armerReponseAppairage();
  }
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

// --- Chargement des ressources depuis le Mac (equivalent des actions ESPHome) ---------------
// Meme format que custom_components/harmonie/hubpush.py : ressource deja compressee
// (deflate brut, Z_SYNC_FLUSH), envoyee en morceaux base64. Outil : tools/Hub/pousser_serie.py.
//   RES_CLEAR
//   RES_BEGIN,nom,etag,hetag,maxAge,defLen,rawLen,adler
//   RES_CHUNK,nom,offset,base64
//   RES_END,nom
//   RES_LIST
static void resRepondre(const char *op, const char *nom, bool ok) {
  Serial.print(F("{\"event\":\"RES_"));
  Serial.print(ok ? F("OK") : F("ERR"));
  Serial.print(F("\",\"op\":\""));
  Serial.print(op);
  Serial.print(F("\",\"nom\":\""));
  Serial.print(nom ? nom : "");
  Serial.println(F("\"}"));
}

static char *resChamp(char *&p) {
  if (!p) return nullptr;
  char *debut = p;
  char *v = strchr(p, ',');
  if (v) { *v = '\0'; p = v + 1; } else { p = nullptr; }
  return debut;
}

static void resCommande(const char *cmd, char *args) {
  static uint8_t tampon[1600];
  if (strcmp(cmd, "RES_CLEAR") == 0) {
    RES_VERROU();
    const bool ok = !hotOut.actif();
    if (ok) resToutEffacer();
    RES_DEVERROU();
    resRepondre("clear", "", ok);
  } else if (strcmp(cmd, "RES_BEGIN") == 0) {
    char *nom = resChamp(args), *etag = resChamp(args), *hetag = resChamp(args);
    char *age = resChamp(args), *def = resChamp(args), *raw = resChamp(args), *ad = resChamp(args);
    bool ok = nom && etag && hetag && age && def && raw && ad;
    if (ok) {
      RES_VERROU();
      ok = resDebut(nom, etag, hetag, strtoul(age, nullptr, 10), strtoul(def, nullptr, 10),
                    strtoul(raw, nullptr, 10), strtoul(ad, nullptr, 10));
      RES_DEVERROU();
    }
    resRepondre("begin", nom, ok);
  } else if (strcmp(cmd, "RES_CHUNK") == 0) {
    char *nom = resChamp(args), *off = resChamp(args), *b64 = args;
    bool ok = nom && off && b64;
    if (ok) {
      const int n = resBase64(b64, tampon, sizeof(tampon));
      RES_VERROU();
      ok = n > 0 && resMorceau(nom, strtoul(off, nullptr, 10), tampon, static_cast<uint32_t>(n));
      RES_DEVERROU();
    }
    resRepondre("chunk", nom, ok);
  } else if (strcmp(cmd, "RES_END") == 0) {
    RES_VERROU();
    const bool ok = args && resFin(args);
    if (ok) ++hotVersionConfig;   // connect.statedigest annonce une nouvelle version
    RES_DEVERROU();
    resRepondre("end", args, ok);
  } else if (strcmp(cmd, "RES_LIST") == 0) {
    RES_VERROU();
    Serial.print(F("{\"event\":\"RES_LIST\",\"ressources\":["));
    bool premier = true;
    for (auto &e : resTable) {
      if (!e.utilise) continue;
      if (!premier) Serial.print(',');
      premier = false;
      Serial.print(F("{\"nom\":\""));  Serial.print(e.name);
      Serial.print(F("\",\"etag\":\"")); Serial.print(e.etag);
      Serial.print(F("\",\"def\":"));    Serial.print(static_cast<unsigned long>(e.defLen));
      Serial.print(F(",\"brut\":"));     Serial.print(static_cast<unsigned long>(e.rawLen));
      Serial.print(F(",\"pret\":"));     Serial.print(e.pret ? F("true") : F("false"));
      Serial.print('}');
    }
    Serial.print(F("],\"tas_libre\":"));
    Serial.print(static_cast<unsigned long>(ESP.getFreeHeap()));
    Serial.println('}');
    RES_DEVERROU();
  }
}

static void processLine(char *line) {
  char *separator = strchr(line, ',');
  if (separator) *separator++ = '\0';
  if (strncmp(line, "RES_", 4) == 0) {
    resCommande(line, separator);
  } else if (strcmp(line, "HOT_PAUSE") == 0 && separator) {
    HotOutbox::pauseMs = static_cast<uint32_t>(atol(separator));
    Serial.print(F("{\"event\":\"HOT_PAUSE\",\"ms\":"));
    Serial.print(HotOutbox::pauseMs);
    Serial.println('}');
  } else if (strcmp(line, "HOT_VERSION") == 0 && separator) {
    // force la version annoncee par connect.statedigest (la telecommande ne telecharge rien
    // si elle egale celle qu'elle garde)
    hotVersionConfig = static_cast<uint32_t>(atol(separator));
    Serial.print(F("{\"event\":\"HOT_VERSION\",\"version\":"));
    Serial.print(static_cast<unsigned long>(hotVersionConfig));
    Serial.println('}');
  } else if (strcmp(line, "PING") == 0) {
    Serial.println(F("{\"event\":\"PONG\",\"firmware\":\"harmonie-controller-0.1\"}"));
  } else if (strcmp(line, "IR_LISTEN") == 0) {
    startIr();
  } else if (strcmp(line, "IR_STOP") == 0) {
    stopIr();
  } else if (strcmp(line, "IR_SEND_RAW") == 0 && separator) {
    if (!sendRawCommand(separator)) emitError("invalid IR_SEND_RAW; expected khz,duration_us,...");
  } else if (strcmp(line, "RF_SNIFF_PAIR") == 0) {
    if (!startRfSniffPair(separator)) emitError("invalid RF_SNIFF_PAIR; expected optional dwell_ms 50-2000");
  } else if (strcmp(line, "RF_PAIR") == 0) {
    if (!startRfPair(separator)) emitError("invalid RF_PAIR; expected optional 40_bit_address[,variante]");
  } else if (strcmp(line, "RF_PAIR_SWEEP") == 0) {
    if (!startRfPairSweep(separator)) emitError("invalid RF_PAIR_SWEEP; expected optional 40_bit_address");
  } else if (strcmp(line, "RF_WATCH") == 0) {
    if (!startWatch(separator)) emitError("invalid RF_WATCH; expected optional dwell[,address]");
  } else if (strcmp(line, "RF_HUB") == 0) {
    if (!startHub(separator)) emitError("invalid RF_HUB; expected 40_bit_address");
  } else if (strcmp(line, "RF_DUMP") == 0) {
    radio.printPrettyDetails();
  } else if (strcmp(line, "RF_ACKQ") == 0) {
    if (!aqAjouter(separator)) emitError("invalid RF_ACKQ; expected hex frame, queue max 24");
    else aqRemplir();
  } else if (strcmp(line, "RF_ACKQ_CLEAR") == 0) {
    aqVider();
  } else if (strcmp(line, "RF_HUB_LINK") == 0) {
    if (!startHubLink(separator)) emitError("invalid RF_HUB_LINK; expected optional 40_bit_address[,channel]");
  } else if (strcmp(line, "RF_HUB_PAIR") == 0) {
    if (!startHubPair(separator)) emitError("invalid RF_HUB_PAIR; expected optional 40_bit_address[,wpid]");
  } else if (strcmp(line, "RF_HUB_STOP") == 0) {
    hubMode = false; stopRf();
  } else if (strcmp(line, "RF_RAW") == 0) {
    envoyerTrameBrute(separator);
  } else if (strcmp(line, "RF_TEST_ACK") == 0) {
    testerAckPayload();
  } else if (strcmp(line, "RF_PAIR_STOP") == 0) {
    stopPairing();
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
  hotVersionInit();
  Serial.begin(115200);
  delay(800);
  SPI.begin(PIN_SPI_SCK, PIN_SPI_MISO, PIN_SPI_MOSI);
  irsend.begin();
  Serial.println(F("{\"event\":\"BOOT\",\"firmware\":\"harmonie-controller-0.1\",\"chip\":\"ESP32\"}"));
  Serial.println(F("{\"event\":\"READY\",\"commands\":\"PING,IR_LISTEN,IR_STOP,IR_SEND_RAW,RF_LISTEN,RF_SNIFF_PAIR,RF_PAIR,RF_PAIR_STOP,RF_PAIR_SWEEP,RF_TEST_ACK,RF_RAW,RF_WATCH,RF_HUB,RF_HUB_PAIR,RF_HUB_LINK,RF_ACKQ,RF_ACKQ_CLEAR,RF_DUMP,RF_HUB_STOP,RF_STOP,RES_CLEAR,RES_BEGIN,RES_CHUNK,RES_END,RES_LIST\"}"));
  hotReprendreLiaison();   // hub autonome : reprend la telecommande appairee
}

void loop() {
  pollSerial();
  handleIrReceive();
  handleRfReceive();
  hopSniff();
  hopPairing();
  hopHub();
  hopWatch();
  hopHubPair();
  if (pairSweep) {
    // une variante toutes les 4 secondes
    const uint16_t attendu = static_cast<uint16_t>((millis() - pairSweepDebut) / 4000);
    if (attendu != pairSweepIndex && millis() - pairSweepDebut > 4000) {
      pairSweepIndex = attendu % 24;
      construireVariante(pairSweepIndex, pairAddress);
      armerReponseAppairage();
      Serial.print(F("{\"event\":\"RF_SWEEP_VARIANTE\",\"index\":"));
      Serial.print(pairSweepIndex);
      Serial.print(F(",\"reponse_hex\":\""));
      for (uint8_t i = 0; i < 22; ++i) {
        if (pairResponse[i] < 16) Serial.print('0');
        Serial.print(pairResponse[i], HEX);
      }
      Serial.println(F("\"}"));
    }
  }
  delay(1);
}
