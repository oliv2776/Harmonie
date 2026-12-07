# Protocole HOT : l'ESP32 remplace le hub Harmony

Depuis le 3 décembre 2026, l'ESP32 + nRF24L01+ joue le rôle du hub Harmony
pour la Harmony Ultimate One : appairage, puis réponses à toutes les commandes
de la télécommande. Les activités se lancent et restent actives (volume,
chaînes…). Code : `esphome/components/harmonie_hub/unifying_core.h` (appairage) et
`esphome/components/harmonie_hub/hot_core.h` (couche HOT).

Le protocole a été retrouvé dans le firmware officiel de la télécommande
(4.15.330, skin 102) : binaire `/usr/bin/hal` (`src/libhal/rf/hot.c`), firmware
de la puce radio `/lib/firmware/cc2544.bin` (8051) et scripts Lua.

## Couche radio

Liaison Unifying après appairage (adresse attribuée par le hub, ici
`F3:05:98:45:08`, canal 65). La télécommande émet, le hub ne répond **que dans
l'ACK payload** des trames qu'il reçoit.

| Sens | Trame (32 octets) |
|---|---|
| télécommande → hub | `00 D2 01 <hdr> <27 octets> <somme>` |
| hub → télécommande | `00 12 <dernier octet de l'adresse> <hdr> <27 octets> <somme>` |

Filtres de la puce CC2544 de la télécommande (`cc2544.bin`, routine `0x0F3D`) :

- bit `0x40` de l'octet 1 à zéro (sinon trame ignorée) ;
- somme de contrôle valide (dernier octet = −somme des précédents) ;
- type `0x10`–`0x12` : l'octet 2 doit valoir le dernier octet de l'adresse
  radio (`xdata[0x8F]`), la puce le remplace ensuite par `01` pour l'hôte.

## Paquets HOT (octet `hdr`)

| `hdr & 0xE0` | Sens |
|---|---|
| `0x20` | début d'objet ; bits bas = numéro de message |
| `0x60` | suite d'objet ; bits bas = index du fragment |
| `0x40` | MessageHeader (non utilisé ici) |
| bit `0x10` | dernier paquet de l'objet |

Numéro de message : `hot_verify_msg_seq` (`hal` `0x1ee48`) accepte toujours 0.
Un numéro différent de celui attendu fait recaler la télécommande sans
incrément, et tous les messages suivants sont rejetés : le hub envoie donc 0.

## En-tête d'objet

Varints LEB128, suivis du flux zlib :

| Champ | Valeur |
|---|---|
| ack | numéro du dernier objet reçu de l'autre côté (`hot_set_ack_seq`) |
| longueur | taille du flux zlib |
| version | 513 (HOT version 1 ; 512 ou 513 acceptés) |
| CRC | CRC-32/BZIP2 du flux zlib |
| type | 9 = commande hbus ; **réponse = type + 0x80** |
| compteur | numéro de requête ; **la réponse reprend celui de la requête** |

Correspondance vérifiée dans `hot_send_data_wait_reply` (`hal` `0x1f208`) :
réponse attendue = `(compteur << 8) | (type + 0x80)`. Sans elle, la
télécommande attend 5 s après `sys.led` et l'activité ne se termine jamais.

## Messages

Contenu zlib : JSON, parfois suivi de données binaires (code IR).

```
{"id":311,"cmd":"sys.led","data":{"action":"fire_command"}}
{"id":312,"cmd":"/ir/ir_send","data":{"enable":true,"ports":1}} + code IR binaire
{"id":313,"cmd":"/ir/ir_send","data":{"enable":false}}
{"id":3,"cmd":"sys.info"}   {"id":4,"cmd":"sys.ping"}   {"id":true,"cmd":"rf.skinid",...}
```

Réponse du hub : `{"id":<id>,"code":200,"msg":"OK","data":{}}` (`hal` vérifie
`code == 200` et lit `data`). Le moteur d'activités tourne sur la télécommande
(`harmony.activityengine?runactivity`) : il enchaîne `sys.led` →
`ir_send` (début) → `ir_send` (fin) pour chaque appareil, puis diffuse
`startActivityFinished`.

## Synchronisation de la configuration par radio (étude)

En mode hub, la télécommande synchronise sa configuration par HOT, avec les
mêmes ressources JSON que par USB (`harmonywebservices/proxy/sync.lua`,
identique sur la télécommande et sur le hub 4.15.600) :

| Commande (télécommande → hub) | Rôle |
|---|---|
| `hot.1.proxy.resource?get` | demander une ressource (`ActivityList`, `DeviceList`, `MapList`, `ProtocolList`, `Settings`, `Context`…) |
| `hot.1.proxy.resource?put` | renvoyer au hub une ressource modifiée sur la télécommande |
| `hot.1.data.resource` | transfert de données de ressource |

La réponse attendue porte `statusCode` (200, 304 inchangé, 404…), `etag` et
`resource` ; sans `statusCode` ni `etag`, la télécommande abandonne la
synchronisation (« Insufficient parameters in the Response »). Le hub signale
un changement de configuration par `connect.stateDigest?notify`, ce qui
déclenche la demande des ressources.

Pour que l'ESP32 serve la configuration :

1. capturer une vraie requête `proxy.resource?get` (synchronisation lancée
   depuis le menu de la télécommande, hors USB) ;
2. envoyer des objets HOT plus longs que 27 octets à grande échelle :
   `DeviceList` fait ~66 Ko, soit ~2 500 paquets en ACK payload, à alimenter
   en continu (la file actuelle tient 24 trames) ;
3. stocker les ressources sur l'ESP32 (LittleFS) ou les relayer depuis le Mac ;
4. émettre des objets à l'initiative du hub (`connect.stateDigest?notify`),
   alors que l'ESP32 ne fait aujourd'hui que répondre.

## Reste à faire

- Émission IR : implémentée (`hotEmettreIR`, format dans `FIRMWARE-NOTES.md`)
  et relue par le récepteur de test, mais aucun appareil n'a encore réagi ;
  la LED reste invisible à la caméra (montage à vérifier).
- `sys.info` : réponse minimale, à enrichir si la télécommande en a besoin.

## Mode hub : `setup.account?getProvisionInfo`

Après l'appairage, la télécommande (posée sur son chargeur) appelle
`hot.1.setup.account?getProvisionInfo` (`autoProvisionFromHub`, firmware 4.15.330,
attente jusqu'à 180 s). Elle exige `data.errorCode == "200"` et `data.mode == 3` ;
sinon elle refuse (« Pimento is not in hub mode »). Elle recopie alors `accountId`,
`activeRemoteId`, `email`, `susChannel`, `language`, `discoveryServer`, force `mode = 4`
(« surface ») et passe ses requêtes en HOT.

`hot_core.h` répond désormais à cette commande (`provision_core.h`, valeurs réglables par
`-DHARMONIE_*`). Test hôte : `esphome/tests/test_provision.cpp`.

**Non vérifié sur le matériel** : nom exact de la commande sur le fil (le code cherche la
sous-chaîne `getProvisionInfo`), forme de la réponse attendue par `hbus`, et effet de
`cleanDataFolder` (peut effacer la configuration locale si l'identité change).
