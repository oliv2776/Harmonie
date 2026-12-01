# Harmonie — contrôleur ESP32 IR / RF expérimental

Ce contrôleur complète le diagnostic existant. Il donne au Mac une interface série simple pour apprendre des commandes infrarouges, rejouer des timings IR bruts et écouter passivement des paquets nRF24 compatibles avec les paramètres publiés par Harmoino.

## Ce qui est intégré

- **IR réception** : VS1838B + IRremoteESP8266, protocole/valeur décodés et tableau des durées brutes en microsecondes.
- **IR émission** : LED IR pilotée par IRsend, via IR_SEND_RAW à partir de timings capturés ou préparés.
- **RF réception expérimentale** : paramètres de réception publiés dans [Harmoino](https://github.com/joakimjalden/Harmoino) (2 Mbit/s, payloads dynamiques, CRC 16 bits, adresse 40 bits et canal fourni par l'utilisateur).
- **Mac autonome** : le script Python parle directement au port série USB. Aucun Home Assistant, openHAB, MQTT ou ESPHome n'est requis.

Le firmware n'est pas un clone du code des dépôts sources : il s'agit d'une implémentation indépendante de l'interface série et des fonctions utiles, avec références documentaires ci-dessous.

## Limites importantes

- Cette cible PlatformIO initiale est esp32dev (ESP32 classique). Le diagnostic générique multi-familles reste dans Tools/ESP32Diagnostic.
- Le pinout par défaut vise un ESP32 DevKit courant : nRF CE=GPIO4, CSN=GPIO5, SPI=18/19/23, IR RX=GPIO27, IR TX=GPIO26. **Vérifier la sérigraphie et le modèle exact avant câblage.**
- Le nRF24 n'est pas un SDR et cette fonction n'écoute que des trames décodables par le contrôleur nRF24, pas l'ensemble du spectre 2,4 GHz.
- La réception RF Harmoino nécessite une adresse 40 bits et un canal corrects. Le dépôt Harmoino documente l'obtention de l'adresse à partir d'un Harmony Hub appairé. Cette procédure n'est pas incluse ici : elle transmet une séquence de demande d'appairage au Hub et n'est pas utilisable avec le matériel actuel sans Hub.
- Harmoino indique ne pas avoir testé la Harmony Ultimate All-in-One à écran tactile. La compatibilité RF de la Ultimate One n'est donc pas établie.
- Le mode RF de ce firmware est **réception seule côté logiciel** : il ne modifie pas la télécommande, ne l'appaire pas et n'envoie aucune donnée. Attention cependant : le nRF24 renvoie automatiquement, par le matériel, des **acquittements vides** aux paquets qu'il reçoit. Ils sont indispensables à la réception de longueurs dynamiques (le registre DYNPD exige l'acquittement automatique), donc on ne peut pas les désactiver ici.
- La sortie série IR_RX peut contenir des timings longs. L'outil Mac affiche les lignes JSON sans les transformer en commandes d'activité.

## Brochage IR

Récepteur VS1838B : VCC selon la carte reçue (vérifier le marquage), GND commun, OUT vers GPIO27.

Émetteur IR : ne pas brancher directement une LED IR de puissance sur un GPIO. Utiliser un transistor NPN (2N2222/BC337), une résistance de base et une résistance série de LED calculée selon la LED et l'alimentation. Le GPIO26 pilote la base via la résistance. Vérifier le brochage réel du transistor.

## Alimentation nRF24 PA/LNA

VCC du nRF24 = **3,3 V régulé uniquement**, jamais 5 V. Pour le RUNCCI-YUN : mesurer d'abord sa sortie à vide au multimètre (environ 3,25–3,35 V), relier les masses, ajouter 47–100 µF près du module et ne jamais mettre en parallèle la sortie du régulateur externe avec le 3V3 de l'ESP32. Garder l'antenne vissée pendant les essais d'émission éventuels d'autres firmwares.

## Installation

    python3 -m pip install --user platformio pyserial
    cd Tools/ESP32Controller
    pio run
    pio run -t upload --upload-port /dev/cu.usbserial-XXXX

## Interface série

115200 bauds, une commande par ligne :

| Commande | Fonction |
|---|---|
| PING | Vérifie que le firmware répond |
| IR_LISTEN | Active la réception IR |
| IR_STOP | Arrête la réception IR |
| IR_SEND_RAW,38,9000,4500,... | Émet une séquence de durées en µs à 38 kHz |
| RF_LISTEN,5,0x123456789A | Écoute le canal 5 avec une adresse 40 bits connue |
| RF_SNIFF_PAIR[,dwell_ms] | Balaye l'adresse d'appairage commune sur les 12 canaux (150 ms par canal par défaut) |
| RF_STOP | Arrête l'écoute RF |

Exemples macOS :

    python3 mac/controller.py --port /dev/cu.usbserial-XXXX --listen-ir
    python3 mac/controller.py --port /dev/cu.usbserial-XXXX --send-raw codes/POWER.txt --khz 38
    python3 mac/controller.py --port /dev/cu.usbserial-XXXX --rf-listen 5 0x123456789A
    python3 mac/controller.py --port /dev/cu.usbserial-XXXX --rf-sniff-pair

Un fichier --send-raw contient uniquement les durées mark/space en microsecondes, séparées par espaces, virgules ou retours à la ligne. Les durées doivent être comprises entre 1 et 65535 µs (240 entrées maximum).

## Format des événements

- IR_RX : protocole, valeur hexadécimale, nombre de bits et raw_us.
- IR_TX_OK : confirme que la séquence a été remise au pilote IR (pas que l'appareil cible l'a reçue).
- RF_RX : canal, validité de la somme de contrôle (`checksum_ok`), pipe, taille et payload hexadécimal.
- ERROR : commande ou matériel invalide.

## Sources et attribution technique

- [Harmoino — README et paramètres radio](https://github.com/joakimjalden/Harmoino) : paramètres nRF24, canaux, adresse 40 bits et limite de l'adresse unique issue du Hub.
- [openHARMONIE](https://github.com/eengnr/openharmonie) : approche de capture/rejeu IR, apprentissage des timings bruts et séparation entre télécommande physique et moteur d'activités. Son architecture Raspberry Pi/openHAB/MQTT n'est pas reprise.
- [IRremoteESP8266](https://github.com/crankyoldgit/IRremoteESP8266) et [RF24](https://github.com/nRF24/RF24) : bibliothèques utilisées.

Aucune source firmware des deux dépôts n'a été copiée ; les idées et paramètres documentés sont référencés ici.
