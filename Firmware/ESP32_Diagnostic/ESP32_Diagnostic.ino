/*
 * Harmonie - firmware de diagnostic ESP32
 * Dependances Arduino : RF24 by TMRh20 et IRremoteESP8266.
 * Cible : ESP32 classique / DevKit avec VSPI par defaut.
 * Verifier le pinout exact de la carte avant cablage.
 * Aucune operation USB/HID n'est effectuee sur la Logitech.
 */
#include <Arduino.h>
#include <SPI.h>
#include <RF24.h>
#include <IRrecv.h>
#include <IRremoteESP8266.h>

static constexpr uint8_t PIN_NRF_A_CE = 4;
static constexpr uint8_t PIN_NRF_A_CSN = 5;
static constexpr uint8_t PIN_NRF_B_CE = 16;
static constexpr uint8_t PIN_NRF_B_CSN = 17;
static constexpr uint8_t PIN_IR_RX = 27;
static constexpr uint8_t PIN_SPI_SCK = 18;
static constexpr uint8_t PIN_SPI_MISO = 19;
static constexpr uint8_t PIN_SPI_MOSI = 23;

RF24 radioA(PIN_NRF_A_CE, PIN_NRF_A_CSN);
RF24 radioB(PIN_NRF_B_CE, PIN_NRF_B_CSN);
IRrecv irrecv(PIN_IR_RX, 1024, 50, true);
bool radioAReady = false;
bool radioBReady = false;
bool irReady = false;

void printMenu() {
  Serial.println();
  Serial.println(F("===== HARMONIE / ESP32 DIAGNOSTIC ====="));
  Serial.println(F("P : rappel controle alimentation (multimetre)"));
  Serial.println(F("S : test SPI du module nRF24 A"));
  Serial.println(F("D : test radio entre nRF24 A et B"));
  Serial.println(F("I : ecoute infrarouge de la telecommande"));
  Serial.println(F("M : afficher ce menu"));
  Serial.println(F("======================================"));
}

void powerReminder() {
  Serial.println();
  Serial.println(F("[ALIMENTATION]"));
  Serial.println(F("Le RUNCCI-YUN recoit le 5 V sur son entree."));
  Serial.println(F("Sa sortie doit mesurer environ 3,25 a 3,35 V entre OUT et GND."));
  Serial.println(F("Mesurer au multimetre AVANT de brancher le nRF24."));
  Serial.println(F("Ne jamais appliquer 5 V sur VCC du nRF24."));
  Serial.println(F("Commencer avec un seul PA/LNA et une antenne vissee."));
  Serial.println(F("Relier GND alimentation, regulateur, ESP32 et nRF24."));
  Serial.println(F("Ce firmware ne mesure PAS la tension du regulateur."));
}

void initRadioA() {
  Serial.println();
  Serial.println(F("[SPI] Initialisation nRF24 A..."));
  if (!radioA.begin()) {
    radioAReady = false;
    Serial.println(F("ECHEC : radioA.begin() n'a pas initialise le module."));
    return;
  }
  radioA.setPALevel(RF24_PA_MIN);
  radioA.setDataRate(RF24_1MBPS);
  radioA.setChannel(76);
  radioA.setAutoAck(false);
  radioAReady = radioA.isChipConnected();
  Serial.println(radioAReady
    ? F("OK : le nRF24 A repond sur SPI.")
    : F("ECHEC : nRF24 A non detecte sur SPI (verifier VCC/GND/CSN/SCK/MOSI/MISO)."));
  Serial.println(F("Un test SPI reussi ne valide pas la liaison RF Logitech."));
}

void initRadioB() {
  Serial.println();
  Serial.println(F("[SPI] Initialisation nRF24 B..."));
  if (!radioB.begin()) {
    radioBReady = false;
    Serial.println(F("ECHEC : radioB.begin() n'a pas initialise le module."));
    return;
  }
  radioB.setPALevel(RF24_PA_MIN);
  radioB.setDataRate(RF24_1MBPS);
  radioB.setChannel(76);
  radioB.setAutoAck(false);
  radioBReady = radioB.isChipConnected();
  Serial.println(radioBReady
    ? F("OK : le nRF24 B repond sur SPI.")
    : F("ECHEC : nRF24 B non detecte sur SPI."));
}

bool sendAndReceive(RF24 &tx, RF24 &rx, const uint8_t *address,
                    const char *direction) {
  tx.stopListening();
  rx.stopListening();
  tx.setChannel(76);
  rx.setChannel(76);
  tx.setDataRate(RF24_1MBPS);
  rx.setDataRate(RF24_1MBPS);
  tx.setPALevel(RF24_PA_MIN);
  rx.setPALevel(RF24_PA_MIN);
  tx.setAutoAck(false);
  rx.setAutoAck(false);
  tx.openWritingPipe(address);
  rx.openReadingPipe(1, address);
  rx.startListening();

  uint8_t receivedCount = 0;
  for (uint32_t sequence = 1; sequence <= 10; ++sequence) {
    tx.stopListening();
    const uint32_t payload = 0x484D0000UL | sequence;
    const bool txResult = tx.write(&payload, sizeof(payload));
    if (!txResult) {
      Serial.printf("%s paquet %lu : echec emission\n",
                    direction, static_cast<unsigned long>(sequence));
      delay(10);
      continue;
    }

    const uint32_t start = millis();
    bool found = false;
    while (millis() - start < 100) {
      if (rx.available()) {
        uint32_t received = 0;
        rx.read(&received, sizeof(received));
        if (received == payload) {
          found = true;
          ++receivedCount;
        }
        break;
      }
      delay(1);
    }
    Serial.printf("%s paquet %lu : %s\n",
                  direction, static_cast<unsigned long>(sequence),
                  found ? "recu" : "non recu");
    rx.startListening();
    delay(10);
  }
  tx.stopListening();
  rx.stopListening();
  Serial.printf("Bilan %s : %u/10 paquets recus.\n",
                direction, receivedCount);
  return receivedCount == 10;
}

void testDualRadio() {
  Serial.println();
  Serial.println(F("[RF LINK] Test entre les deux nRF24 du banc."));
  Serial.println(F("Ce test ne teste PAS la telecommande Logitech."));
  if (!radioAReady) initRadioA();
  if (!radioBReady) initRadioB();
  if (!radioAReady || !radioBReady) {
    Serial.println(F("Test annule : les deux modules doivent repondre en SPI."));
    return;
  }
  const uint8_t address[6] = "HMTEST";
  const bool bToA = sendAndReceive(radioB, radioA, address, "B -> A");
  const bool aToB = sendAndReceive(radioA, radioB, address, "A -> B");
  Serial.println((bToA && aToB)
    ? F("RESULTAT : liaison bidirectionnelle nRF24 OK.")
    : F("RESULTAT : liaison incomplete. Verifier antennes, alimentation, cablage et canal."));
  Serial.println(F("Une liaison nRF24 reussie ne prouve aucune compatibilite RF Logitech."));
}

void startIrReceiver() {
  if (!irReady) {
    irrecv.enableIRIn();
    irReady = true;
  }
  Serial.println();
  Serial.println(F("[IR] Ecoute infrarouge active sur GPIO 27."));
  Serial.println(F("Pointez la Harmony vers le VS1838B et appuyez sur une touche."));
  Serial.println(F("Les codes decodes apparaitront ci-dessous. Tapez M pour le menu."));
  Serial.println(F("En mode IR direct, c'est le test pertinent de la telecommande."));
}

void printIrValue(uint64_t value) {
  const uint32_t high = static_cast<uint32_t>(value >> 32);
  const uint32_t low = static_cast<uint32_t>(value & 0xFFFFFFFFULL);
  Serial.print(F("0x"));
  if (high) {
    Serial.print(high, HEX);
    Serial.printf("%08lX", static_cast<unsigned long>(low));
  } else {
    Serial.print(low, HEX);
  }
}

void pollIr() {
  if (!irReady) return;
  decode_results results;
  if (irrecv.decode(&results)) {
    Serial.print(F("[IR] type="));
    Serial.print(static_cast<int>(results.decode_type));
    Serial.print(F(" bits="));
    Serial.print(results.bits);
    Serial.print(F(" valeur="));
    printIrValue(results.value);
    Serial.println();
    irrecv.resume();
  }
}

void setup() {
  Serial.begin(115200);
  delay(800);
  Serial.println();
  Serial.println(F("Harmonie ESP32 Diagnostic - demarrage"));
  Serial.println(F("Brochage indicatif ESP32 DevKit ; verifier votre carte."));
  SPI.begin(PIN_SPI_SCK, PIN_SPI_MISO, PIN_SPI_MOSI);
  printMenu();
  powerReminder();
}

void loop() {
  pollIr();
  if (!Serial.available()) return;
  const char command = static_cast<char>(toupper(Serial.read()));
  while (Serial.available()) Serial.read();

  switch (command) {
    case 'P': powerReminder(); break;
    case 'S': initRadioA(); break;
    case 'D': testDualRadio(); break;
    case 'I': startIrReceiver(); break;
    case 'M': printMenu(); break;
    case '\r':
    case '\n': break;
    default:
      Serial.println(F("Commande inconnue. Tapez M pour le menu."));
      break;
  }
}
