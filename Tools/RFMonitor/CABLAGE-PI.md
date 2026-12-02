# Brancher un nRF24 sur le Raspberry Pi 3 A+

Le Pi expose le bus SPI0 sur son connecteur GPIO 40 broches. Le module se câble
directement, sans adaptateur.

## Connexions (numérotation physique du connecteur)

| Broche nRF24 | Broche du Pi | GPIO | Rôle |
|---|---|---|---|
| VCC | **1** (ou 17) | 3V3 | alimentation — **jamais 5 V** |
| GND | **6** (ou 9, 14, 20) | GND | masse |
| CE | **22** | GPIO25 | activation radio |
| CSN | **24** | GPIO8 (CE0) | sélection de puce SPI |
| SCK | **23** | GPIO11 | horloge SPI |
| MOSI | **19** | GPIO10 | données vers le module |
| MISO | **21** | GPIO9 | données depuis le module |
| IRQ | *non connecté* | — | non utilisé |

**Condensateur 47–100 µF entre VCC et GND**, au plus près du module : les
modules PA/LNA tirent des pointes de courant qui font échouer la réception.

## Activer le SPI

```bash
sudo raspi-config          # Interface Options → SPI → Yes
ls /dev/spidev0.0          # doit exister
```

## Installer la bibliothèque

```bash
python3 -m venv ~/rfvenv
~/rfvenv/bin/pip install pyrf24
```

## Vérifier que le module répond

```bash
~/rfvenv/bin/python -c "
from pyrf24 import RF24
r = RF24(22, 0)          # CE=GPIO25, CSN=CE0
print('module présent :', r.begin())
print('détails :', r.is_chip_connected())
r.print_details()
"
```
