# Appairage réussi : la télécommande accepte l'ESP32 comme hub

Le 2 décembre 2026, la Harmony Ultimate One a affiché **« Couplage réussi »**
avec un ESP32 + nRF24L01+ PA/LNA comme hub, grâce à la commande
`RF_HUB_PAIR` (`esphome/components/harmonie_hub/unifying_core.h`).

## Ce qui bloquait avant

1. **Réponse en retard** : `RF_PAIR` empilait les ACK payloads sans vider la
   FIFO TX ; la télécommande recevait une réponse périmée dont l'octet 0 ne
   correspondait pas à sa rafale courante, la rejetait et redemandait une
   adresse.
2. **Phases 2 et 3 jamais servies** : elles se déroulent sur l'adresse
   attribuée dans RSP1, que `RF_PAIR` n'écoutait pas.
3. **Changement de canal en plein échange** (toutes les 400 ms).
4. La télécommande restait liée à un ancien hub : il a fallu la remettre en
   vrai mode appairage pour qu'elle émette sur `BB0ADCA575`.

## Fonctionnement de `RF_HUB_PAIR`

- pipe 0 = adresse d'appairage `BB0ADCA575`, pipe 1 = adresse attribuée,
  pipe 2 = adresse de base (octet de poids faible `00`) ;
- balayage des 12 canaux jusqu'au premier contact, puis canal fixe ;
- une réponse est chargée (après `flush_tx`) dès qu'une nouvelle rafale
  commence, avec l'octet 0 de la trame reçue ; elle part dans l'ACK du poll
  suivant ;
- RSP1 = écho de REQ1 avec type `1F`, adresse en 3..7, WPID du hub en 9..10 ;
  RSP2 = écho de REQ2 avec type `1F` et nonce du hub en 3..6 ;
  RSP3 = `P 0F 06 02 03 nonce[2] nonce[3] série[0] série[1] somme` (10 octets).

## Échange capturé (canal 65)

```
REQ1  A65F01A9A996420B284021040207040000000000FF2C     (pipe 0)
RSP1  A61F01F305984508288802040207040000000000FF9B
POLL  A640000812
REQ2  A65F02A61E864B258BAFAD0A0000000F00000000003F     (pipe 1, nouvelle adresse)
RSP2  A61F02C886B0E5258BAFAD0A0000000F000000000031
REQ3  A65F0301074A756E6970657200000000000000000013     (nom : « Juniper »)
RSP3  A60F060203B0E5258BFB
FINAL A64F0601000000000000000000000000000000000004     (22 octets, pas 10)
```

Adresse attribuée `F3:05:98:45:08`, octet de capacités `0x04` (pas de
chiffrement de lien).

## Après l'appairage : messages JSON compressés

La télécommande envoie des trames `00 D2 01 xx …` qui, réassemblées
(octet 3 : `2x` = début, `6x` = suite, `7x` = fin) et décompressées en zlib
à partir de `78 9C`, donnent :

```
{"id":true,"cmd":"rf.skinid","data":{"skinid":"102","RFID":629911469}}
{"id":4,"cmd":"sys.ping"}
{"id":3,"cmd":"sys.info"}
```

Elle les répète toutes les 2 s : elle attend des réponses du hub. **Prochaine
étape** : répondre à ces commandes (probablement par ACK payload, même
format), puis recevoir les touches et activités par ce canal.
