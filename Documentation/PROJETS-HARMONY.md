# Projets de sauvetage Harmony — analyse

Contexte : Logitech a fermé le service Harmony en 2025. Plusieurs projets tentent de
prendre le relais. Voici ce que chacun apporte, et ce que nous en avons retiré.

## Tableau

| Projet | Rôle | Ce qu'il apporte | Limite |
|---|---|---|---|
| [Melodious](https://github.com/schlambos/harmony-hub-control) | Contrôle d'un Hub rooté | Bloque le cloud, fonctionne hors ligne, Home Assistant | Exige un Hub rooté |
| [Afterglow](https://github.com/harmonic-afterglow/afterglow) | Reconfiguration par USB | **Lit et écrit la configuration** en flash, sans cloud | Arch 11 à 15 uniquement |
| [RE-HARMONY](https://github.com/Unkn0wn-dx/RE-HARMONY) | Reconfiguration par USB | Catalogue Logitech, apprentissage IR | Harmony One seulement |
| [Concordance](https://github.com/jaymzh/concordance) | Outil historique | Sauvegarde / restauration | Plus de modification |
| [Archive IR](https://github.com/pickysysadmin/logitech-harmony-ir-archive) | Base de codes | 278 220 appareils, keycodes natifs | Aucune |
| [Harmony Hub Root](https://github.com/Ripthulhu/harmony-hub-root) | Root du Hub | Ouvre SSH | Hub uniquement |
| [harmonyhub-py](https://github.com/jenreh/harmonyhub-py) | Contrôle local | WebSocket, sans cloud | Contrôle seul |

## Découverte : il existe un protocole de flash

Afterglow et Concordance n'utilisent **pas** le protocole `FF …` décrit dans
`PROTOCOLE-SYNCHRONISATION.md`. Ils parlent au matériel par un second jeu de commandes,
lui aussi en HID, défini dans `libconcord/protocol.h` :

```
Octet 0 = COMMANDE (4 bits de poids fort) | LONGUEUR (4 bits de poids faible)
```

| Commande | Code | Réponse |
|---|---|---|
| GET_VERSION | `0x10` | `0x20` |
| WRITE_FLASH | `0x30` | |
| WRITE_FLASH_DATA | `0x40` | |
| **READ_FLASH** | `0x50` | `0x60` |
| ERASE_FLASH | `0xD3` | |
| RESET | `0xE1` | |
| DONE | `0xF1` | `0xF0` |

Types de mémoire (`byte 2`) : `0x01` flash du MCU, `0x02` EEPROM, `0x03` identifiant MCU,
`0x04` **flash externe**.

Détail d'implémentation (`libhidapi.cpp`) : la trame écrite fait **65 octets**, le premier
étant l'identifiant de rapport `0x00` :

```c
newdata[0] = 0x00;
hid_write(h_dev, newdata, USB_PACKET_LENGTH + 1);
```

C'est ce protocole qui permet de **lire la configuration** d'une télécommande.

## Ce que supporte Afterglow

| Modèle | arch | skin | statut |
|---|---|---|---|
| Harmony 900 | 15 | 61 | vérifié |
| Harmony One | 12 | 54 | vérifié |
| Harmony 600/650/665 | 14 | 72 | expérimental |
| Harmony 1100 | 11 | 63 | expérimental |

## Notre cas : Harmony Ultimate One

```
skin 0x66 (102)   arch 0x11 (17)   firmware 4.15.330   PID 0x046D:0xC12B
```

**Architecture 17**, plus récente que toutes celles supportées (maximum 15 chez Afterglow).

## Essai réalisé

`GET_VERSION` (`0x10`), avec et sans identifiant de rapport, longueurs 0 et 1, envoyé à
la télécommande branchée : **aucune réponse**. Elle n'implémente donc pas ce protocole
sous cette forme.

## Conséquence

| Élément | État |
|---|---|
| Lecture par le protocole `FF …` (hlapi/sysinfo) | impossible — la télécommande *demande* sa configuration |
| Lecture par le protocole de flash (`0x10`/`0x50`) | **piste réelle**, mais muette sur arch 17 |
| Écriture | ✅ validée (`proxy://Finished`) |
| Base de codes | ✅ archive Logitech intégrée |

La lecture reste ouverte, mais elle a désormais un chemin identifié : le protocole de
flash. Il faudrait découvrir les codes propres à l'arch 17, ou capturer un dialogue
Concordance avec une télécommande compatible pour comprendre les variantes.
