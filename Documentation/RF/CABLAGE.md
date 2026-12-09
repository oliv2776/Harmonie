# Câblage du hub DIY (ESP32 + nRF24L01 + IR)

![Schéma de câblage du hub](../images/hub-cablage.svg)

Les broches sont celles de `esphome/harmonie-hub.yaml` (hub ESPHome) et du contrôleur de banc
`Tools/ESP32Controller` (cible `esp32dev`). L'ancien schéma
[`images/cablage-esp32.png`](images/cablage-esp32.png) est conservé pour mémoire.

## Matériel
- ESP32 DevKit (ESP32-WROOM-32, carte `esp32dev`), alimenté par USB ;
- module nRF24L01+ PA/LNA (antenne externe) + condensateur électrolytique 47–100 µF ;
- LED infrarouge 940 nm, transistor NPN 2N2222 ou BC337, résistances 220 Ω et 33 Ω ;
- facultatif : récepteur IR VS1838B (ou TSOP38238), pour apprendre les codes d'une ancienne
  télécommande. Il sert aussi au banc PlatformIO.

## Tableau des connexions

### nRF24L01+ PA/LNA

| Broche du module | Broche ESP32 | Rôle |
|---|---|---|
| GND | GND | masse commune |
| VCC | **3V3** (régulé) | alimentation — **jamais 5 V** |
| CE | GPIO4 | activation de l'émission/réception |
| CSN | GPIO5 | sélection de puce (SPI) |
| SCK | GPIO18 | horloge SPI |
| MOSI | GPIO23 | données vers le module |
| MISO | GPIO19 | données depuis le module |
| IRQ | *(non connecté)* | non utilisé par le firmware |

### VS1838B (récepteur infrarouge, facultatif)

Il sert à apprendre les codes d'une ancienne télécommande. Dans le panneau Harmonie :
Appareils → Ajouter → « Apprendre un code ». Il faut aussi activer le bloc `apprentissage-ir`
de `esphome/harmonie-hub.yaml` (voir [`esphome/README.md`](../../esphome/README.md)).

| Broche | ESP32 | Remarque |
|---|---|---|
| OUT | GPIO27 | sortie démodulée, au repos à l'état haut |
| GND | GND | |
| VCC | **3V3** | **pas 5 V** : la sortie monterait à 5 V et entrerait dans le GPIO27 |

Brochage :
- **composant seul** (3 pattes, bombé face à soi) : de gauche à droite, **OUT, GND, VCC** ;
- **module sur petite carte** (KY-022 et semblables) : l'ordre varie, suivre le marquage
  (S ou OUT = signal, « - » = GND).

Le récepteur peut rester branché : le hub ne transmet ce qu'il capte que pendant un
apprentissage. Le placer de façon à voir l'ancienne télécommande, et loin de la LED IR du hub.

### Émetteur infrarouge

| Élément | Connexion |
|---|---|
| GPIO26 | résistance 220 Ω → **base** du transistor |
| Collecteur | LED IR → résistance 33 Ω → 3,3 V |
| Émetteur | GND |

Transistor NPN : 2N2222 ou BC337. **Ne jamais brancher une LED IR de puissance
directement sur un GPIO** : il ne peut pas fournir le courant nécessaire.

## Points de vigilance

- **VCC du nRF24 sur 3,3 V régulé uniquement.** Un module PA/LNA tire des
  pointes de courant importantes : ajouter un condensateur de **47 à 100 µF**
  entre VCC et GND, au plus près du module, et ne jamais mettre la sortie d'un
  régulateur externe en parallèle avec le 3V3 de l'ESP32.
- **Vérifier la sérigraphie** de la carte : les numéros de GPIO varient selon
  le modèle d'ESP32 (certaines cartes n'exposent pas les mêmes broches).
- La broche **IRQ** du nRF24 n'est pas utilisée : inutile de la câbler.
- Le récepteur IR est facultatif : sans lui, tout fonctionne sauf l'apprentissage des codes.

## Mise en service

```bash
python3 -m pip install --user platformio pyserial
cd Tools/ESP32Controller
pio run
pio run -t upload --upload-port /dev/cu.usbserial-XXXX
```

Puis vérifier la liaison :

```bash
python3 mac/controller.py --port /dev/cu.usbserial-XXXX --ping
```

Premiers essais utiles :

```bash
# écoute infrarouge : approcher une télécommande et appuyer sur une touche
python3 mac/controller.py --port /dev/cu.usbserial-XXXX --listen-ir

# balayage RF de l'adresse d'appairage commune
python3 mac/controller.py --port /dev/cu.usbserial-XXXX --rf-sniff-pair
```
