# Firmware de diagnostic ESP32 — Harmonie

Ce firmware est un banc de diagnostic indépendant de l'application macOS. Il ne modifie pas la télécommande et n'effectue aucune synchronisation, réinitialisation ou écriture USB/HID.

## Dépendances Arduino

Installer dans le gestionnaire de bibliothèques Arduino :
- RF24 de TMRh20.
- IRremoteESP8266.

Ouvrir ESP32_Diagnostic.ino, sélectionner une carte ESP32 classique adaptée à la carte réellement utilisée, téléverser et ouvrir le moniteur série à 115200 bauds.

## Alimentation — impératif

Le nRF24L01+ PA/LNA ne doit JAMAIS recevoir 5 V sur VCC.

1. Relier le 5 V à l'entrée du RUNCCI-YUN en identifiant les broches par leurs marquages réels (IN/VIN, GND, OUT/3.3V). Ne pas supposer l'ordre des broches.
2. Sans nRF24 connecté, mesurer au multimètre en tension continue entre la sortie 3,3 V (rouge) et GND (noir). Attendre environ 3,25 à 3,35 V. Si la mesure est hors plage ou instable, ne pas poursuivre.
3. Relier la sortie 3,3 V du régulateur au VCC du nRF24.
4. Relier ensemble le GND de l'alimentation 5 V, du régulateur, du nRF24 et de l'ESP32.
5. Placer 47 à 100 µF entre VCC et GND près du nRF24 (respecter la polarité), idéalement avec 100 nF en parallèle.
6. Commencer avec un seul module PA/LNA. Ne pas relier la sortie 3,3 V du régulateur à la broche 3V3 de l'ESP32. Ne pas alimenter les deux PA/LNA simultanément avant validation de la capacité réelle de l'alimentation.

Le firmware rappelle les contrôles d'alimentation mais ne mesure pas lui-même la tension : cette mesure est faite au multimètre.

## Brochage indicatif — ESP32 DevKit courant

### nRF24 A

| nRF24 | ESP32 |
|---|---|
| GND | GND commun |
| VCC | 3,3 V régulé et vérifié |
| CE | GPIO 4 |
| CSN | GPIO 5 |
| SCK | GPIO 18 |
| MOSI | GPIO 23 |
| MISO | GPIO 19 |
| IRQ | Non connecté |

### nRF24 B (pour le test entre deux radios)

Les lignes SPI sont partagées : SCK GPIO 18, MOSI GPIO 23, MISO GPIO 19. Utiliser CE GPIO 16 et CSN GPIO 17 pour le deuxième module. Les deux modules ont besoin d'une alimentation 3,3 V stable. Ne brancher le deuxième module qu'après validation du premier et de la capacité de l'alimentation.

### Récepteur IR VS1838B

| VS1838B | ESP32 |
|---|---|
| OUT / Signal | GPIO 27 |
| GND | GND |
| VCC | 3,3 V |

L'ordre des pattes du VS1838B varie selon le boîtier et le fabricant. Identifier VCC, GND et OUT sur la fiche du composant ou le marquage du kit avant alimentation. Ne pas se fier à un dessin générique.

## Utilisation du moniteur série

Taper une lettre puis Entrée :

- P : rappelle les vérifications d'alimentation.
- S : initialise et vérifie le nRF24 A sur SPI.
- D : teste les échanges radio entre les deux nRF24 (10 paquets dans chaque sens).
- I : active l'écoute infrarouge du VS1838B ; pointer la Harmony vers le récepteur et appuyer sur les touches.
- M : réaffiche le menu.

Le code IR affiche le type décodé, le nombre de bits et la valeur. Certains protocoles ou trames répétées peuvent demander une analyse complémentaire.

## Ce que ces tests prouvent — et ne prouvent pas

- S valide la communication SPI avec un nRF24, pas la réception RF.
- D valide la liaison entre les deux modules nRF24 du banc, pas le protocole Logitech.
- I peut décoder les commandes infrarouges émises par la Harmony lorsqu'elle fonctionne en mode IR direct et qu'elle est orientée vers le VS1838B.
- Le nRF24 n'est pas un analyseur RF universel. Ce firmware ne peut pas identifier ni décoder de façon générale la liaison propriétaire 2,4 GHz Logitech. Il ne tente aucun appairage avec la télécommande.

## Limites de validation

Le code est fourni pour Arduino-ESP32 avec les bibliothèques indiquées. Il n'a pas encore été compilé sur la carte physique de l'utilisateur ni testé avec ses modules réels. Le modèle exact de carte ESP32 et le pinout du récepteur doivent être confirmés avant le câblage.
