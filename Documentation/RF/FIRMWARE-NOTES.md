# Notes sur les firmwares officiels (télécommande et hub)

## Obtention et extraction

| Firmware | Skin | Version | Fichier |
|---|---|---|---|
| Harmony Ultimate One (télécommande) | 102 | 4.15.330 | `102/4.15.330.8596752.hfw2` |
| Harmony Hub | 97 | 4.15.600 | `97/4.15.600.440906.hfw2` |

Téléchargés depuis le service de mise à jour Logitech (méthode de
`tools/harmony_firmware.py` du projet
[harmony-ng](https://github.com/iranl/harmony-ng)). Les firmwares ne sont
**pas** versionnés ici : ce sont des binaires Logitech.

Extraction (aucun outil externe nécessaire) :

1. `.hfw2` = ZIP → `Description.xml` + `ota-update.EzHex`
2. `ota-update.EzHex` = ZIP → `uImage.bin`, `harmony-image.squashfs`, `update`,
   `digest`, `sdigest`
3. `harmony-image.squashfs` = squashfs 4.0 ; gzip pour la télécommande (lu avec
   le module Python `PySquashfsImage`), **lzma** pour le hub (non lu par ce
   module : utiliser `unsquashfs`/7-Zip).

## Télécommande : fichiers utiles

| Chemin | Contenu |
|---|---|
| `/usr/bin/hal` | ARM, couche radio HOT (`src/libhal/rf/hot.c`), code partagé hub/télécommande |
| `/lib/firmware/cc2544.bin` | firmware 8051 de la puce radio CC2544 (image brute à 0x0000) |
| `/lib/modules/.../cc2544.ko` | pilote SPI `/dev/rfspi` |
| `/opt/luadraws/` | interface en **Lua texte clair** (`appscommon/harmony.lua`…) |
| `/opt/luaworks/tasks/harmonyengine/` | moteur d'activités, bytecode Lua 5.1 |

Adresses clés dans `hal` (désassemblé avec `llvm-objdump`, chaînes résolues
par rapport à la GOT `0x37634`) :

| Adresse | Fonction |
|---|---|
| `0x1df14` | `hot_recv_parse_packet` (aiguillage sur `hdr & 0xE0`) |
| `0x1e830` | `hot_set_ack_seq` |
| `0x1ee48` | `hot_verify_msg_seq` (le numéro 0 est toujours accepté) |
| `0x1f208` | `hot_send_data_wait_reply` (réponse = type+0x80, même compteur) |
| `0x1d840` | `hot_send_message_and_data` (construction des paquets) |
| `0x1be00`… | `libhal_rf_hot_hbus_without_lock` (lit `code` == 200 puis `data`) |

Dans `cc2544.bin`, la routine `0x0F3D` filtre les trames reçues du hub (voir
`PROTOCOLE-HOT.md`).

## Format des codes IR (`/ir/ir_send`)

Données binaires après le JSON (construites par `irmanager.lua`) :

| Octets | Sens |
|---|---|
| `[2..4]` | période de la porteuse en ns, big-endian (25 000 = 40 kHz, 26 316 = 38 kHz) |
| `[8]` | nombre d'émissions (3 pour Sony) |
| `[16..17]` | nombre de durées |
| `[18..]` | durées 16 bits : bit 15 = impulsion, sinon silence, en µs |

Exemples observés : Sony 12 bits appareil 1 (téléviseur Sony), Sony 15 bits,
NEC 38 kHz. Implémenté dans `hot_core.h` (`hotEmettreIR`).

### État des essais (3 décembre 2026)

- L'ESP32 émet les codes reçus ; un récepteur VS1838B sur GPIO27 relit
  exactement le code Sony « Power On » (commande `0x2E`, appareil 1).
- Le téléviseur Sony ne réagit pas, et la LED reste invisible à la caméra du
  téléphone : problème matériel probable (composant ou câblage), à vérifier
  avec la LED seule (3,3 V → 100 Ω → LED → GND).
- `IR_SEND_RAW` laisse désormais le récepteur actif pour servir de test de
  bouclage.

## Icônes d'activité

Mécanisme lu dans `opt/luadraws/appscommon/harmony.lua` :

- chaque activité de `ActivityList` a `ImageKey` et `BaseImageUri` ;
- `ImageKey` d'une icône intégrée → fichier de
  `appscommon/asset/juniperactivity/` (114 icônes, chacune en `<GUID>.png` et
  `<GUID>_small.png`) ;
- sinon la télécommande télécharge `BaseImageUri + ImageKey` (et la variante
  `_small.png`) et la met en cache : c'est le mécanisme des images
  personnalisées de MyHarmony.

Ajouter des icônes sans modifier le firmware semble donc possible : pointer
`ImageKey`/`BaseImageUri` vers une adresse servie par le hub ESP32, qui répond
avec les PNG. Reste à faire : modifier la configuration des activités sur la
télécommande et décoder la requête d'image transmise au hub. Modifier le
squashfs (lecture seule) et reflasher est déconseillé.
