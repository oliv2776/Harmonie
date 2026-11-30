# Protocole de synchronisation Harmony — relevé sur le matériel

Document de référence établi par mesure directe sur une **Harmony Ultimate One**
(`046D:C12B`, firmware 4.15.330, skin 0x66), sans serveur Logitech.

Toutes les valeurs de ce document ont été vérifiées sur l'appareil. Les
séquences marquées ✅ ont été acceptées par la télécommande ; celles marquées
❌ ont été refusées lors des essais.

---

## 1. Accès USB

La télécommande expose une interface HID constructeur (`usage page 0xFF00`).
Chaque rapport fait **64 octets**. Une trame est découpée en rapports de
64 octets, complétés par des zéros.

### Poignée de main (obligatoire avant toute opération)

```
5 ×  FF 00 00 01 01
     FF FF 01 01 01 66        remise à zéro du compteur de séquence
     FF 00 02
```

Sans cette poignée de main, l'ouverture est refusée. ✅

---

## 2. Trames de base

| Opération | Trame | Remarque |
|---|---|---|
| Ouverture lecture | `FF 01 <seq> 02 80 "<chemin>" 00 80 52 00` | `52` = `R` |
| Ouverture écriture | `FF 01 <seq> 02 80 "<chemin>" 00 80 57 00 04 <BE32 taille>` | `57` = `W` |
| Accusé d'écriture | `FF 03 <seq> 02 02 01 <handle> 01 <BE16 total>` | **total = accusé + données** |
| Paquet de données | `<seq> <longueur> <données>` | 62 octets utiles par paquet |
| Crédit de lecture | `FF 04 <seq> 02 01 <handle> 04 00 84 21` | **33 825 paquets, 3 octets** |
| Fermeture | `FF 07 <seq> 01 01 <handle>` | **6 octets significatifs** |
| Fin de flux | paquet dont le **premier octet** vaut `FE` | |
| Remise à zéro séquence | `FF 03 FF` | accusé, **pas** un échec |

### Deux pièges qui ont coûté plusieurs heures

1. **Le compte de paquets de l'accusé inclut l'accusé lui-même** et s'encode
   sur **deux octets** au-delà de 255. La référence officielle utilise
   `0D AD` = 3 501 paquets pour l'envoi du firmware.
2. **Le crédit de lecture porte sur TROIS octets** (`00 84 21` = 33 825), pas
   sur un. Avec un crédit trop court, la réponse est tronquée.

---

## 3. Lire `/sys/sysinfo`

Seul fichier lisible de l'appareil. 234 octets.

```
ouverture  FF 01 03 02 80 "/sys/sysinfo" 00 80 52 00
réponse    FF 01 83 02 01 00 04 00 00 00 EA      taille 0xEA = 234
crédit     FF 04 00 02 01 <handle> 01 05
données    paquets …  jusqu'au paquet FE
fermeture  FF 07 05 01 01 <handle>
```

Contenu observé :

```
skin 0x66
usb_product_id 0xc12b
fw_ver 4.15.330
arch 0x11
serial_number <numéro de série>
```

### Chemins refusés ❌

`/sys/unit`, `/sys/config`, `/sys/settings`, `/sys/db`, `/sys/database`,
`/sys/profiles`, `/sys/activities`, `/sys/devices`, `/sys/info`, `/sys/version`
— testés avec cinq séquences chacun, tous refusés.

**Conclusion : la configuration n'est pas exposée en fichiers dans la
télécommande.**

---

## 4. Le dialogue `proxy` sur `/sys/hlapi`

`/sys/hlapi` est une **boîte aux lettres** : sa taille annoncée varie
(119 à 234 octets) et elle contient le **message courant**, pas la
configuration.

### Demander une ressource à la télécommande

```
écrire  vnd.logitech.proxy/vnd.logitech.request?read&sessionId=<uuid>
lire    /sys/hlapi
```

Réponse :

```json
{"errorMessage":"OK","mime":"…request?read",
 "result":"{\"requests\":[{\"verb\":\"get\",\"uri\":\"…\",\"etag\":\"…\"}]}","errorCode":"200"}
```

### Les six ressources demandées par la télécommande

Lors d'une synchronisation, elle réclame **toujours** ces six ressources :

```
harmony://Account/<compte>/ActivityList
harmony://Account/<compte>/DeviceList
harmony://Account/<compte>/MapList?excludeFunctionMaps=true
harmony://Account/<compte>/ProtocolList
harmony://Account/<compte>/Remote/<id>/Settings
harmony://Remote/<id>/Context
```

**C'est la découverte centrale : la télécommande DEMANDE sa configuration,
elle ne la fournit pas.** Elle ne contient donc pas de copie interrogeable, et
il est impossible de la relire — pour quelque logiciel que ce soit.

### Répondre à une demande

```
écrire  vnd.logitech.proxy/vnd.logitech.response?write&sessionId=<uuid>
        &responses=<JSON encodé en URL>
```

Le JSON attendu associe l'URI, l'`etag` demandé et la ressource :

```json
[{"uri":"harmony://Account/<compte>/ActivityList",
  "etag":"72e343ec-…",
  "resource":{…}}]
```

✅ Vérifié : les six ressources ont été servies et acceptées.

### Déclencher une synchronisation

```
écrire  vnd.logitech.setup/vnd.logitech.sync
```

Réponses observées : `errorCode 200` (acceptée) puis `202` (`sync in progress`).

---

## 5. Limites d'écriture mesurées

| Taille d'un envoi | Résultat |
|---|---|
| 200 octets | ✅ accepté |
| 1 000 octets | ✅ accepté |
| 4 000 octets | ✅ accepté |
| 16 000 octets | ❌ refusé |
| 30 000 octets | ❌ refusé |
| 198 069 octets (bloc unique) | ❌ refusé |
| **4 000 octets × 50 morceaux** | ✅ **50/50 acceptés** |

Une configuration complète (197 965 octets encodés) a été transmise en
**50 morceaux de 4 000 octets, tous acceptés, aucun refus**.

Le délai d'attente de l'accusé doit dépasser **30 s** pour les gros paquets
(porté à 90 s dans l'implémentation).

---

## 6. Codes infrarouges

Format d'une commande dans la configuration :

```
G:<Protocole>:()(0x<code hexadécimal>)():<répétitions>
```

### Encodage : bits inversés

Découverte décisive, vérifiée sur trois commandes Sony de la configuration
réelle :

| Commande | Code Harmony | Code SIRC | Vérification |
|---|---|---|---|
| PowerToggle | `0xA90` | `0x095` | inversé 12 bits = `(device 1 << 7) \| commande 21` ✅ |
| PowerOn | `0x750` | `0x0AE` | commande 46 ✅ |
| PowerOff | `0xF50` | `0x0AF` | commande 47 ✅ |

**Harmony stocke le code SIRC inversé bit à bit.** L'implémentation
(`SourcesFull/RechercheIR.swift`) reproduit exactement ces trois valeurs.

Protocoles pris en charge : Sony 12/15/20 Bit, NEC1/NEC2.

---

## 7. Bases de codes publiques

| Base | Volume | Organisation | Usage |
|---|---|---|---|
| [irdb](https://github.com/probonopd/irdb) | 3 206 appareils | constructeur / type / jeu (`Sony/TV/1,-1.csv`) | protocoles et codes, convertibles |
| [Flipper-IRDB](https://github.com/Lucaslhm/Flipper-IRDB) | 8 901 fichiers | type / marque / **modèle** (`TVs/Sony/Sony_Bravia_KD-55XF80IJ.ir`) | recherche par modèle |
| LIRC | variable | par télécommande | — |

`irdb` ne contient pas les numéros de modèle ; `Flipper-IRDB` oui mais ses
fichiers contiennent des timings bruts, non convertibles sans table de
protocoles.

---

## 8. Récapitulatif : ce qui est possible

| Capacité | État | Preuve |
|---|---|---|
| Lire l'état de la télécommande | ✅ | `/sys/sysinfo`, 234 octets |
| Déclencher une synchronisation | ✅ | `errorCode 200` |
| Lire ses demandes | ✅ | six `verb: get` avec `etag` |
| **Répondre avec nos ressources** | ✅ | six ressources servies |
| Écrire une configuration | ✅ | 50 morceaux sur 50 |
| Lire la configuration depuis la télécommande | ❌ **impossible** | elle la demande, ne la fournit pas |

---

*Relevé le 30 novembre 2026. Documents liés : `PROTOCOL.md` (trames),
`FORMAT-CONFIGURATION.md` (format des données).*
