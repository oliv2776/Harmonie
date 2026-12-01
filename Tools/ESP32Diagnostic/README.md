# Harmonie — diagnostic ESP depuis macOS

Outil autonome (sans ESPHome ni Home Assistant). Il détecte la famille de puce ESP32 via son bootloader USB/série, sélectionne la cible PlatformIO, compile, flashe et lit les résultats.

## Cartes prises en charge automatiquement

- ESP32 classique (cible `esp32dev`)
- ESP32-S2 (`esp32-s2-saola-1`)
- ESP32-S3 (`esp32-s3-devkitc-1`)
- ESP32-C3 (`esp32-c3-devkitm-1`)
- ESP32-C6 (`esp32-c6-devkitc-1`)

La détection porte sur la **famille de la puce**, pas sur la référence exacte de la carte. Les cartes ESP8266, ESP32-H2, P4 et les variantes non listées ne sont pas encore prises en charge. Pour une nouvelle famille, il faut ajouter une cible PlatformIO et valider un brochage.

## Matériel / brochage

La carte annoncée par l'utilisateur est une Diymore ESP32 NodeMCU USB-C avec convertisseur CH340. La détection automatique identifiera la puce derrière le CH340 ; elle ne peut pas déduire le modèle exact du circuit imprimé.

Brochages par défaut du firmware (à vérifier sur la sérigraphie de la carte avant tout câblage) :

| Famille | CE | CSN | SCK | MISO | MOSI | IR OUT |
|---|---:|---:|---:|---:|---:|---:|
| ESP32 | 4 | 5 | 18 | 19 | 23 | 27 |
| ESP32-S2 / S3 | 7 | 10 | 12 | 13 | 11 | 6 |
| ESP32-C3 / C6 | 7 | 10 | 4 | 5 | 6 | 3 |

Ces broches sont des valeurs par défaut génériques, **pas une garantie pour toutes les cartes**. Certaines cartes réservent des GPIO au flash, à l'USB natif, au PSRAM ou à d'autres fonctions. Vérifier la documentation de la carte et adapter le brochage avant de connecter les modules. Le programme ne peut pas reconnaître automatiquement le routage des broches du circuit imprimé.

### Alimentation radio

Le nRF24L01+ PA/LNA doit être alimenté exclusivement en 3,3 V régulé. Mesurer la sortie au multimètre avant connexion, relier les masses et ajouter 47–100 µF près du module. Ne jamais connecter VCC du nRF24 au 5 V. Ne pas mettre en parallèle le 3V3 externe et la sortie 3V3 de la carte.

Le récepteur IR VS1838B se raccorde selon le brochage de son module : VCC, GND et OUT sur le GPIO indiqué. Vérifier l'ordre des broches du composant reçu.

## Installation Mac

Installer Python 3, PlatformIO Core, pyserial et esptool :

```bash
python3 -m pip install --user platformio pyserial esptool
```

Si `pio` n'est pas trouvé, ajouter le répertoire des exécutables Python au PATH ou utiliser l'installation officielle de PlatformIO.

## Utilisation

Depuis ce dossier :

```bash
python3 mac/diagnostic.py
```

Si plusieurs ports USB/série sont présents, le script demande lequel utiliser. On peut aussi imposer le port :

```bash
python3 mac/diagnostic.py --port /dev/cu.usbserial-XXXX
```

Pour identifier la puce et lire les journaux sans reflasher :

```bash
python3 mac/diagnostic.py --no-flash
```

Le script interroge le bootloader ROM pour identifier la famille ESP, puis choisit automatiquement l'environnement PlatformIO correspondant. Après le flash, il ouvre le port série ; si le message de démarrage n'arrive pas, il demande d'appuyer sur EN/RESET. Pendant les 30 secondes du test IR, pointer la télécommande vers le récepteur et appuyer sur une touche.

## Tests et limites

- Test de réponse SPI du nRF24 et réception IR pendant 30 secondes.
- Le test SPI n'est pas une capture RF Logitech et ne prouve pas la compatibilité avec le protocole propriétaire.
- Le test de liaison entre deux nRF24 est reporté : il faut un deuxième contrôleur.
- La tension n'est pas mesurée par le firmware : utiliser le multimètre.
- Aucun code n'est envoyé à la télécommande et aucun appairage/synchronisation n'est effectué.
