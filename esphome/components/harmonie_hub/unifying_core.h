// Mode recepteur Unifying : l'ESP32 joue le role du dongle et appaire la
// telecommande en trois phases (REQ1/RSP1, REQ2/RSP2, REQ3/RSP3).
//
// Regles du protocole, cote recepteur :
//  - l'appareil emet une requete de 22 octets puis des "polls" de 5 octets ;
//    la reponse du recepteur voyage dans l'ACK payload d'un poll ;
//  - l'octet 0 de la reponse doit etre egal a l'octet 0 de la trame courante
//    de l'appareil (identifiant de rafale) ;
//  - la phase 1 se fait sur l'adresse d'appairage BB:0A:DC:A5:75, les phases 2
//    et 3 sur l'adresse attribuee dans RSP1 (octets 3 a 7) ;
//  - somme de controle : dernier octet = -(somme des precedents).
// Sources : RoganDawes/LOGITacker (pairing_parser, processor_pair_device) et
// Tsaukpaetra/esp32-universal-input-device (ludevice::pair).
#pragma once
// ESPHome inclut d'office tous les .h d'un composant dans esphome.h (main.cpp) : ce fichier ne
// compile que dans le contexte de harmonie_hub.cpp (ou du contrôleur), qui définissent ce symbole.
#ifdef HARMONIE_CORE_CONTEXT

bool hubPairMode = false;
static void hotMemoriserLiaison(uint64_t adresse, uint8_t canal);
static uint64_t hpAdresse = 0xF305984508ULL;
static uint8_t hpWpid[2] = {0x88, 0x02};
static uint8_t hpNonce[4] = {};
static uint8_t hpPhase = 1;            // 1, 2, 3 puis 4 = appaire
static int16_t hpPrefixeCharge = -1;   // prefixe pour lequel une reponse est deja chargee
static uint8_t hpChannelIndex = 0;
static uint32_t hpLastHop = 0;
static uint32_t hpLastRx = 0;
static bool hpVerrouille = false;      // canal fixe des qu'on entend la telecommande
static uint8_t hpReq2[22] = {};
static bool hpReq2Recue = false;
static uint8_t hpSerial[4] = {};
static uint8_t hpDeviceWpid[2] = {};
static uint8_t hpCaps = 0;
static uint8_t hpType = 0;
static char hpNom[17] = {};

static void hpSomme(uint8_t *t, uint8_t n) {
  uint8_t s = 0;
  for (uint8_t i = 0; i + 1 < n; ++i) s = static_cast<uint8_t>(s - t[i]);
  t[n - 1] = s;
}

static void hpHex(const uint8_t *t, uint8_t n) {
  for (uint8_t i = 0; i < n; ++i) {
    if (t[i] < 16) Serial.print('0');
    Serial.print(t[i], HEX);
  }
}

static void hpCharger(uint8_t pipe, uint8_t *t, uint8_t n, uint8_t prefixe, const __FlashStringHelper *nom) {
  hpSomme(t, n);
  radio.flush_tx();
  radio.writeAckPayload(pipe, t, n);
  hpPrefixeCharge = prefixe;
  Serial.print(F("{\"event\":\"HUBPAIR_CHARGE\",\"reponse\":\""));
  Serial.print(nom);
  Serial.print(F("\",\"pipe\":"));
  Serial.print(pipe);
  Serial.print(F(",\"hex\":\""));
  hpHex(t, n);
  Serial.println(F("\"}"));
}

static void hpRsp1(uint8_t prefixe, const uint8_t *req1) {
  uint8_t r[22] = {};
  if (req1) memcpy(r, req1, 22);           // echo de REQ1 (type d'appareil, capacites...)
  else { r[8] = 0x28; r[11] = 0x04; }
  r[0] = prefixe;
  r[1] = 0x1F;
  r[2] = 0x01;
  for (int i = 0; i < 5; ++i) r[3 + i] = static_cast<uint8_t>((hpAdresse >> (32 - i * 8)) & 0xFF);
  r[9] = hpWpid[0];
  r[10] = hpWpid[1];
  hpCharger(0, r, 22, prefixe, F("RSP1"));
}

static void hpRsp2(uint8_t prefixe) {
  uint8_t r[22] = {};
  memcpy(r, hpReq2, 22);                   // octets 7.. : copie de REQ2
  r[0] = prefixe;
  r[1] = 0x1F;
  r[2] = 0x02;
  memcpy(&r[3], hpNonce, 4);
  hpCharger(1, r, 22, prefixe, F("RSP2"));
}

static void hpRsp3(uint8_t prefixe) {
  uint8_t r[10] = {prefixe, 0x0F, 0x06, 0x02, 0x03,
                   hpNonce[2], hpNonce[3], hpSerial[0], hpSerial[1], 0};
  hpCharger(1, r, 10, prefixe, F("RSP3"));
}

static void hpTrace(const char *quoi, uint8_t pipe, const uint8_t *p, uint8_t n) {
  Serial.print(F("{\"event\":\"HUBPAIR_RX\",\"phase\":"));
  Serial.print(hpPhase);
  Serial.print(F(",\"type\":\""));
  Serial.print(quoi);
  Serial.print(F("\",\"canal\":"));
  Serial.print(rfChannel);
  Serial.print(F(",\"pipe\":"));
  Serial.print(pipe);
  Serial.print(F(",\"hex\":\""));
  hpHex(p, n);
  Serial.println(F("\"}"));
}

static void hpAppaire() {
  hpPhase = 4;
  radio.flush_tx();
  hotMemoriserLiaison(hpAdresse, rfChannel);
  Serial.print(F("{\"event\":\"HUBPAIR_APPAIRE\",\"adresse\":\"0x"));
  for (int i = 4; i >= 0; --i) {
    const uint8_t o = static_cast<uint8_t>((hpAdresse >> (i * 8)) & 0xFF);
    if (o < 16) Serial.print('0');
    Serial.print(o, HEX);
  }
  Serial.print(F("\",\"canal\":"));
  Serial.print(rfChannel);
  Serial.print(F(",\"wpid_appareil\":\""));
  hpHex(hpDeviceWpid, 2);
  Serial.print(F("\",\"type\":"));
  Serial.print(hpType);
  Serial.print(F(",\"caps\":"));
  Serial.print(hpCaps);
  Serial.print(F(",\"nonce_appareil\":\""));
  hpHex(&hpReq2[3], 4);
  Serial.print(F("\",\"nonce_hub\":\""));
  hpHex(hpNonce, 4);
  Serial.print(F("\",\"serie\":\""));
  hpHex(hpSerial, 4);
  Serial.print(F("\",\"nom\":\""));
  Serial.print(hpNom);
  Serial.println(F("\"}"));
}

/// Appelee pour chaque trame recue en mode RF_HUB_PAIR.
static void hpRecevoir(uint8_t pipe, const uint8_t *p, uint8_t n) {
  hpLastRx = millis();
  if (!hpVerrouille) {
    hpVerrouille = true;
    Serial.print(F("{\"event\":\"HUBPAIR_CANAL_FIXE\",\"canal\":"));
    Serial.print(rfChannel);
    Serial.println('}');
    if (hpPhase >= 4) hotMemoriserLiaison(hpAdresse, rfChannel);
  }
  if (hpPhase >= 4) {
    // Liaison etablie : la couche HOT prend le relais. Une demande d'appairage (REQ1 sur
    // l'adresse commune) n'obtient pas de reponse hors du mode appairage : on la signale,
    // sinon elle passait inapercue (la radio l'accuse quand meme) et la telecommande restait
    // sur « Hub injoignable » sans aucune trace cote hub.
    static uint32_t signalee = 0;
    if (pipe == 0 && n == 22 && (p[1] & 0x1F) == 0x1F && p[2] == 0x01 &&
        (signalee == 0 || millis() - signalee > 5000)) {
      signalee = millis() | 1;
      Serial.println(F("{\"event\":\"HUBPAIR_DEMANDE\",\"info\":\"la telecommande demande un appairage : bouton Mode appairage du hub\"}"));
    }
    return;
  }
  const uint8_t prefixe = p[0];
  const bool longue = (n == 22 && (p[1] & 0x1F) == 0x1F);

  if (longue && p[2] == 0x01) {
    // REQ1 : (re)demarrage de l'appairage
    hpTrace("REQ1", pipe, p, n);
    hpPhase = 1;
    hpReq2Recue = false;
    memcpy(hpDeviceWpid, &p[9], 2);
    hpType = p[13];
    hpCaps = p[14];
    hpRsp1(prefixe, p);
    return;
  }
  if (longue && p[2] == 0x02) {
    hpTrace("REQ2", pipe, p, n);
    hpPhase = 2;
    memcpy(hpReq2, p, 22);
    memcpy(hpSerial, &p[7], 4);
    hpReq2Recue = true;
    hpRsp2(prefixe);
    return;
  }
  if (longue && p[2] == 0x03) {
    hpTrace("REQ3", pipe, p, n);
    hpPhase = 3;
    uint8_t lg = p[4] > 16 ? 16 : p[4];
    if (lg > 16) lg = 16;
    memcpy(hpNom, &p[5], lg);
    hpNom[lg] = '\0';
    hpRsp3(prefixe);
    return;
  }
  // Trame finale : 10 octets chez Unifying, 22 octets chez la Harmony
  // (A6 4F 06 01 00 ...). On l'accepte quelle que soit sa longueur.
  if (n >= 4 && (p[1] & 0x1F) == 0x0F && p[2] == 0x06 && p[3] == 0x01 && hpPhase == 3) {
    hpTrace("FINAL", pipe, p, n);
    hpAppaire();
    return;
  }
  // Poll (5 octets) ou autre trame : on recharge la reponse de la phase en
  // cours seulement si une nouvelle rafale (nouveau prefixe) a commence.
  hpTrace(n == 5 ? "POLL" : "AUTRE", pipe, p, n);
  if (hpPhase >= 4 || prefixe == hpPrefixeCharge) return;
  if (hpPhase == 1 && pipe == 0) hpRsp1(prefixe, nullptr);
  else if (hpPhase == 2 && pipe != 0 && hpReq2Recue) hpRsp2(prefixe);
  else if (hpPhase == 3 && pipe != 0) hpRsp3(prefixe);
}

static bool startHubPair(char *arguments) {
  if (arguments && *arguments) {
    char *end = nullptr;
    const uint64_t a = strtoull(arguments, &end, 0);
    if (end == arguments || a == 0 || a > 0xFFFFFFFFFFULL) return false;
    hpAdresse = a;
    if (*end == ',') {
      const unsigned long w = strtoul(end + 1, nullptr, 0);
      hpWpid[0] = static_cast<uint8_t>((w >> 8) & 0xFF);
      hpWpid[1] = static_cast<uint8_t>(w & 0xFF);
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
  radio.setAutoAck(true);
  radio.enableAckPayload();
  radio.setPALevel(RF24_PA_MAX);
  radio.openReadingPipe(0, PAIR_ADDRESS);                 // phase 1
  radio.openReadingPipe(1, hpAdresse);                    // phases 2-3 + trafic
  radio.openReadingPipe(2, hpAdresse & 0xFFFFFFFF00ULL);  // adresse de base du "dongle"
  radio.flush_tx();
  radio.flush_rx();
  for (int i = 0; i < 4; ++i) hpNonce[i] = static_cast<uint8_t>(esp_random() & 0xFF);
  hpPhase = 1;
  hpPrefixeCharge = -1;
  hpReq2Recue = false;
  hpVerrouille = false;
  hpNom[0] = '\0';
  hpChannelIndex = 0;
  rfChannel = HUB_CHANNELS[0];
  radio.setChannel(rfChannel);
  radio.startListening();
  rfListening = true;
  hubPairMode = true;
  hpLastHop = millis();
  Serial.print(F("{\"event\":\"HUBPAIR_PRET\",\"adresse\":\"0x"));
  for (int i = 4; i >= 0; --i) {
    const uint8_t o = static_cast<uint8_t>((hpAdresse >> (i * 8)) & 0xFF);
    if (o < 16) Serial.print('0');
    Serial.print(o, HEX);
  }
  Serial.print(F("\",\"wpid_hub\":\""));
  hpHex(hpWpid, 2);
  Serial.println(F("\",\"info\":\"mettre la telecommande en mode appairage\"}"));
  return true;
}

/// Balaye les canaux tant que rien n'est entendu ; se fixe ensuite. Si la
/// telecommande se tait 4 s avant la fin de l'appairage, on reprend le balayage.
static void hopHubPair() {
  if (!hubPairMode) return;
  if (hpVerrouille) {
    if (hpPhase < 4 && millis() - hpLastRx > 4000) {
      hpVerrouille = false;
      Serial.println(F("{\"event\":\"HUBPAIR_SILENCE\",\"info\":\"reprise du balayage\"}"));
    }
    return;
  }
  if (millis() - hpLastHop < 250) return;
  hpLastHop = millis();
  hpChannelIndex = static_cast<uint8_t>((hpChannelIndex + 1) % 12);
  radio.stopListening();
  rfChannel = HUB_CHANNELS[hpChannelIndex];
  radio.setChannel(rfChannel);
  radio.startListening();
}

/// Reprend une liaison deja appairee : RF_HUB_LINK[,adresse[,canal]].
/// Ecoute l'adresse attribuee sur un canal fixe (65 par defaut), ACK vides.
/// `memoriser` faux : le canal n'est pas encore connu (rien en memoire), il ne sera enregistre
/// qu'une fois la telecommande entendue (hpRecevoir) ; sinon le canal 65 par defaut etait
/// enregistre d'office et, au redemarrage suivant, le hub y restait sans plus balayer.
static bool startHubLink(char *arguments, bool memoriser = true) {
  uint8_t canal = 65;
  if (arguments && *arguments) {
    char *end = nullptr;
    const uint64_t a = strtoull(arguments, &end, 0);
    if (end == arguments || a == 0 || a > 0xFFFFFFFFFFULL) return false;
    hpAdresse = a;
    if (*end == ',') {
      const long c = strtol(end + 1, nullptr, 10);
      if (c >= 0 && c <= 125) canal = static_cast<uint8_t>(c);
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
  radio.setAutoAck(true);
  radio.enableAckPayload();
  radio.openReadingPipe(0, PAIR_ADDRESS);
  radio.openReadingPipe(1, hpAdresse);
  radio.openReadingPipe(2, hpAdresse & 0xFFFFFFFF00ULL);
  radio.flush_tx();
  radio.flush_rx();
  hpPhase = 4;                 // deja appaire : aucune reponse d'appairage
  if (memoriser) hotMemoriserLiaison(hpAdresse, canal);
  hpVerrouille = memoriser;    // sans canal connu : balayage jusqu'a entendre la telecommande
  hpLastRx = millis();
  rfChannel = canal;
  radio.setChannel(rfChannel);
  radio.startListening();
  rfListening = true;
  hubPairMode = true;
  Serial.print(F("{\"event\":\"HUBLINK_PRET\",\"canal\":"));
  Serial.print(rfChannel);
  Serial.println('}');
  return true;
}

// --- File de reponses pilotee par le Mac -----------------------------------
// RF_ACKQ,<hex> ajoute une trame (1 a 32 octets) a envoyer en ACK payload sur
// le pipe 1 ; elles partent dans l'ordre, une par trame recue de la
// telecommande. RF_ACKQ_CLEAR vide la file.
static constexpr uint8_t AQ_MAX = 24;
static uint8_t aqTrames[AQ_MAX][32];
static uint8_t aqLong[AQ_MAX];
static uint8_t aqTete = 0, aqNb = 0;

static bool aqAjouter(char *hex) {
  if (!hex || aqNb >= AQ_MAX) return false;
  const uint8_t i = static_cast<uint8_t>((aqTete + aqNb) % AQ_MAX);
  uint8_t n = 0;
  while (hex[0] && hex[1] && n < 32) {
    char o[3] = {hex[0], hex[1], 0};
    aqTrames[i][n++] = static_cast<uint8_t>(strtoul(o, nullptr, 16));
    hex += 2;
  }
  if (n == 0) return false;
  aqLong[i] = n;
  ++aqNb;
  return true;
}

/// Remplit la FIFO TX du nRF24 (3 places) depuis la file.
static void aqPomper();     // defini dans hot_core.h : approvisionne la file depuis la sortie HOT en cours
static void aqRemplir() {
  aqPomper();
  while (aqNb > 0) {
    if (!radio.writeAckPayload(1, aqTrames[aqTete], aqLong[aqTete])) break;
    Serial.print(F("{\"event\":\"ACKQ_CHARGE\",\"hex\":\""));
    hpHex(aqTrames[aqTete], aqLong[aqTete]);
    Serial.println(F("\"}"));
    aqTete = static_cast<uint8_t>((aqTete + 1) % AQ_MAX);
    --aqNb;
  }
}

static void aqVider() {
  aqTete = aqNb = 0;
  radio.flush_tx();
  Serial.println(F("{\"event\":\"ACKQ_VIDE\"}"));
}
#endif  // HARMONIE_CORE_CONTEXT
