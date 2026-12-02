# La télécommande est un périphérique Logitech Unifying

Découverte majeure : l'adresse d'appairage `BB 0A DC A5 75` n'est pas propre à
Harmony. C'est **l'adresse d'appairage commune du protocole Logitech Unifying**,
documentée publiquement par la recherche MouseJack (DEF CON 24).

La télécommande Harmony se fait donc passer pour un **clavier sans fil Logitech
Unifying**. C'est ce qui explique la remarque de `hakanl` : sa télécommande
s'appaire à un simple récepteur Unifying et se présente comme un clavier USB.

## Notre trame d'appairage, décodée

Trame émise par la télécommande (22 octets) :

```
D9 5F 01 00 00 00 00 00 28 40 21 04 02 07 04 00 00 00 00 00 FF 09
```

| Octet | Champ | Notre valeur | Interprétation |
|---|---|---|---|
| 0 | préfixe / compteur | varie (`D9`, `0E`, `41`…) | change à chaque burst |
| 1 | type de rapport | `5F` | `0x1F (PAIRING)` + `0x40 (KEEP_ALIVE)` |
| 2 | étape d'appairage | `01` | phase 1 |
| 3–7 | adresse RF | `00 00 00 00 00` | **nulle : la télécommande en demande une** |
| 8 | keep-alive | `28` | |
| 9–10 | WPID | `40 21` | identifiant produit sans fil |
| 11 | protocole | `04` | **Unifying** |
| 13 | type d'appareil | `07` | **télécommande** |
| 14 | capacités | `04` | compatible Unifying |

Comparaison avec une vraie trace de clavier K270 :

```
télécommande : D9 5F 01 00 00 00 00 00 28 40 21 04 02 07 04 ...
clavier K270 : 05 5F 01 49 16 90 09 F2 14 40 03 04 00 01 0D ...
```

Même structure, mêmes constantes aux octets 1, 9 et 11. Le clavier a une
adresse (`49 16 90 09 F2`), la télécommande non.

## Le protocole d'appairage Unifying

Trois phases, chacune composée d'une trame de 22 octets et d'une trame de
5 octets :

| Phase | Trame | Contenu utile |
|---|---|---|
| 1 | REQ1 → RSP1 | adresse RF proposée ; le récepteur répond par l'adresse retenue (octets **3 à 7**) et son WPID (octets **9-10**) |
| 2 | REQ2 → RSP2 | nonce de l'appareil (octets 3-6) et numéro de série (7-10) ; le récepteur répond par son nonce (octets **3-6**) |
| 3 | REQ3 → RSP3 | nom de l'appareil (longueur en octet 4, texte à partir de l'octet 5) |

Après l'appairage, le trafic est **chiffré en AES** avec une clé dérivée de :
adresse + WPID + nonce appareil + nonce récepteur.

### Règle du préfixe

Vérifiée dans le code de référence : la réponse du récepteur doit commencer par
**le même octet** que la trame courte envoyée par l'appareil :

```cpp
if (response[0] != packet_bis[0]) printf("Wrong prefix");
```

## Canaux

| Usage | Canaux |
|---|---|
| Appairage | `62, 8, 35, 65, 14, 41, 71, 17, 44, 74, 5` |
| Trafic normal | 25 canaux de `5` à `77` |

## Sources

- [Tsaukpaetra/esp32-universal-input-device](https://github.com/Tsaukpaetra/esp32-universal-input-device)
  — implémentation complète du protocole sur ESP + nRF24, avec les décalages de
  champs (`ludevice.h`) et les traces réelles (`notes.md`)
- [BastilleResearch/nrf-research-firmware](https://github.com/BastilleResearch/nrf-research-firmware)
  — recherche MouseJack
- [RoganDawes/LOGITacker](https://github.com/RoganDawes/LOGITacker) — outil
  complet d'analyse et d'usurpation Unifying

## État de notre implémentation

Le firmware sait (`RF_PAIR`) écouter l'adresse d'appairage et répondre par ACK
payload. Six variantes de réponse ont été essayées ; **aucune n'est acceptée**
par la télécommande, qui continue de redemander une adresse.

L'hypothèse la plus probable est que notre **ACK payload n'est jamais transmis**
(la télécommande émettrait ses trames d'appairage sans demander d'acquittement).
Le prochain diagnostic demande un **second module nRF24** pour écouter ce que
notre propre module émet réellement.
