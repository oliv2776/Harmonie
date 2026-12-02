# Protocole d'appairage RF Harmony — état des connaissances

Ce document rassemble ce qui est **déjà établi** par des projets existants et ce
que **notre capture** confirme.

## Projets existants

| Projet | Apport | Limite |
|---|---|---|
| [Harmoino](https://github.com/joakimjalden/Harmoino) (joakimjalden) | paramètres radio complets, protocole d'appairage décrit, requête de l'adresse réseau | ne termine pas l'appairage ; pas testé sur Ultimate One |
| [Harmoino OpenHub](https://github.com/pkscout/Harmoino) (pkscout) | version maintenue, intégration Home Assistant | même protocole d'appairage repris |
| [openharmonie](https://github.com/eengnr/openharmonie) | architecture Raspberry Pi + capture/rejeu IR | pas de RF |
| [Hacking the Harmony RF Remote](https://haukcode.wordpress.com/2015/04/16/hacking-the-harmony-rf-remote/) | premier défrichage du matériel radio | ancien, sans code |

## Paramètres radio (communs à tous)

| Paramètre | Valeur |
|---|---|
| Débit | 2 Mbit/s |
| Payload | dynamique |
| CRC | 16 bits |
| Largeur d'adresse | 40 bits |
| Canaux | `5, 8, 14, 17, 32, 35, 41, 44, 62, 65, 71, 74` |
| Adresse d'appairage | `0xBB0ADCA575` (commune à tous) |

## Déroulement de l'appairage

Décrit par Harmoino, **confirmé par notre capture** :

1. la télécommande envoie une **trame de 22 octets** à l'adresse commune
   `0xBB0ADCA575` ;
2. elle enchaîne plusieurs **trames de 5 octets** ;
3. le hub répond par la **fonction ACK payload** du nRF24L01, avec une trame de
   22 octets ;
4. cette réponse contient **l'adresse réseau 40 bits** à utiliser ensuite ;
5. **c'est donc le hub qui impose l'adresse**, pas la télécommande.

À chaque appairage réel, l'adresse fournie est **incrémentée de un**.

## Nos trames comparées aux constantes d'Harmoino

Trame longue, 22 octets :

```
nôtre    : 0D 5F 01 00 00 00 00 00 28 40 21 04 02 07 04 00 00 00 00 00 FF FA
Harmoino : F2 5F 01 E1 9A 9D DA 53 28 40 1E 04 02 07 0C 00 00 00 00 00 66 64
```

12 octets sur 22 sont **identiques** ; les écarts sont aux positions
`0, 3-7, 10, 14, 20, 21`.

Trame courte, 5 octets :

```
nôtre    : 0D 40 00 08 FA
Harmoino : F2 40 01 E1 EC
```

Même squelette `[id] 40 [2 octets] [somme]`.

L'octet 0 est l'identifiant du burst. Chez Harmoino il vaut `0xF2`, qui est
l'octet de poids faible de l'adresse réseau de ce couple télécommande/hub. Dans
notre capture il **varie** (`0D`, `50`, `93`, `97`…) : notre télécommande,
jamais appairée, propose des valeurs au lieu d'en utiliser une.

Les octets 3 à 7, **nuls chez nous** et renseignés chez Harmoino
(`E1 9A 9D DA 53`), correspondent probablement à l'identité attribuée lors d'un
appairage antérieur.

## Ce qu'il reste à faire pour un appairage complet

Le firmware actuel est en **réception seule**. Pour appairer, il faut :

1. activer `radio.enableAckPayload()` ;
2. se mettre à l'écoute de `0xBB0ADCA575` sur les 12 canaux ;
3. à réception de la trame de 22 octets, répondre par `writeAckPayload()` avec
   une trame de 22 octets contenant l'adresse réseau choisie ;
4. basculer ensuite sur l'adresse attribuée pour recevoir les appuis de touches.

Le point 3 n'est implémenté par aucun des projets cités : Harmoino ne fait que
**lire** l'adresse fournie par un vrai hub. C'est donc la partie à écrire.

## Références

- Harmoino — <https://github.com/joakimjalden/Harmoino>
- Harmoino OpenHub — <https://github.com/pkscout/Harmoino>
- openharmonie — <https://github.com/eengnr/openharmonie>
- Hacking the Harmony RF Remote — <https://haukcode.wordpress.com/2015/04/16/hacking-the-harmony-rf-remote/>
