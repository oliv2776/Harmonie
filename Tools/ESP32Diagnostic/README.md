# Harmonie — diagnostic ESP32 depuis macOS

Cet outil est indépendant d'ESPHome et de Home Assistant. Il compile, flashe et lit les résultats du firmware via USB depuis le Mac.

## Matériel / brochage

Cible initiale : ESP32 DevKit classique (PlatformIO `esp32dev`). Le modèle exact de carte reste à confirmer.

| ESP32 | nRF24L01+ PA/LNA |
|---|---|
| 3V3 externe RUNCCI-YUN | VCC |
| GND commun | GND |
| GPIO 4 | CE |
| GPIO 5 | CSN |
| GPIO 18 | SCK |
| GPIO 19 | MISO |
| GPIO 23 | MOSI |

| ESP32 | Récepteur VS1838B |
|---|---|
| 3V3 ou 5V selon le module récepteur | VCC |
| GND | GND |
| GPIO 27 | OUT |

**Alimentation radio :** le nRF24 PA/LNA est alimenté exclusivement par la sortie régulée 3,3 V du RUNCCI-YUN. Mesurer la sortie au multimètre avant connexion. Relier les masses de l'ESP32, du régulateur et du module. Ajouter 47–100 µF près du module radio. Ne pas relier en parallèle la sortie du régulateur externe et le 3V3 de l'ESP32.

**IR émetteur :** non piloté dans cette première version. Une LED IR de puissance ne doit pas être raccordée directement à un GPIO ; prévoir un étage transistor et une résistance adaptés avant d'ajouter le test d'émission.

## Pré-requis Mac

Installer Python 3, PlatformIO Core et pyserial :

```bash
python3 -m pip install --user platformio pyserial
```

Si `pio` n'est pas trouvé, ajouter le répertoire des exécutables Python au PATH ou utiliser l'installation PlatformIO officielle.

## Lancement

Depuis ce dossier :

```bash
python3 mac/diagnostic.py
```

Si plusieurs ports série sont présents :

```bash
python3 mac/diagnostic.py --port /dev/cu.usbserial-XXXX
```

Pour lire le port sans reflasher :

```bash
python3 mac/diagnostic.py --no-flash --port /dev/cu.usbserial-XXXX
```

Le script compile puis flashe, ouvre le port USB à 115200 bauds et affiche les résultats JSON. Pendant les 30 secondes du test IR, pointer la télécommande vers le VS1838B et appuyer sur une touche.

## Tests réalisés par cette version

- Détection du nRF24 par SPI via `radio.begin()`.
- Fenêtre de 30 secondes pour détecter une trame infrarouge.
- Affichage des résultats et résumé sur le Mac.

## Limites explicites

- Le firmware ne peut pas mesurer la tension d'alimentation : utiliser le multimètre.
- Le test de liaison RF entre deux nRF24 est reporté : il faut un deuxième contrôleur hôte (par exemple un autre ESP32) et un second firmware de test.
- Un test SPI réussi ne démontre pas la compatibilité avec la radio propriétaire Logitech.
- Le firmware ne capture pas les trames RF Logitech et ne modifie pas la télécommande.
- Le brochage est prévu pour un ESP32 DevKit classique ; vérifier le modèle de carte avant alimentation/câblage.
