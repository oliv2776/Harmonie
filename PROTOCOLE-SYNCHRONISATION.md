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

**C'est la découverte centrale : pendant une synchronisation, la télécommande
DEMANDE sa configuration, elle ne la fournit pas.** Elle en garde pourtant une
copie locale (ressources JSON + `index.json` d'`etag`), et une partie est
relisible par l'API de la télécommande : voir §10.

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
(`apps/full/Sources/RechercheIR.swift`) reproduit exactement ces trois valeurs.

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
| Relire les activités | ✅ | `harmony.engine?getallactivities` (§10) |
| Relire l'état et la version de la configuration | ✅ | `connect.statedigest?get`, `harmony.engine?getconfighash` (§10) |
| Relire la configuration complète (appareils, codes) | ❌ | `harmony.engine?config` répond 500 ; `proxy.resource?get` interroge le « serveur », pas le stockage local |


---

## 9. Comment Logitech sait ce que contient la télécommande

Réponse mesurée : **il ne la lit pas non plus.** Le mécanisme est plus simple,
et il repose entièrement sur l'`etag`.

### Les etags coïncident exactement

Chaque ressource porte un `etag`. En comparant ceux servis par Logitech avec
ceux que la télécommande réclame, on trouve **des valeurs identiques** :

| Ressource | `etag` servi par Logitech | `etag` réclamé par la télécommande |
|---|---|---|
| `ActivityList` | `72e343ec-729c-41eb-f8ba-21135d85550b` | identique |
| `DeviceList` | `da65f27c-80e8-a0eb-9ccb-a872bb11b369` | identique |
| `MapList` | `216bf429-15f7-82-cb51-3af75a1541ed` | identique |
| `Context` | `69b2283-a47a-e58c-310d-6b3376b5f2b` | identique |
| `Settings` | `41855b10-b0ce-7824-2fac-e100e910aa13` | identique |
| `ProtocolList` | `9fc7906a-bd54-f0bd-cc0b-eaaaa7d2f98` | identique |

### Le mécanisme

1. Logitech **crée** la configuration : c'est la source de vérité, dans sa base
   de données.
2. Chaque version porte un `etag` calculé par le service.
3. La télécommande **mémorise** l'`etag` de la dernière version qu'elle a
   appliquée, et le **renvoie** à chaque synchronisation :
   « je détiens la version `72e343ec…` de ActivityList ».
4. Le serveur compare cette valeur à celle de sa base :
   - **identique** → rien à transmettre ;
   - **différente** → il renvoie la ressource avec un nouvel `etag`.

Logitech sait donc ce qu'il y a dans la télécommande **parce qu'il l'a écrit**,
et il sait *quelle version* y est grâce à la valeur renvoyée. Il n'a jamais
besoin d'extraire le contenu — et il ne le fait pas, puisque le matériel ne le
permet pas.

### Conséquences pour cette application

Le même mécanisme suffit à être autonome :

| Besoin | Moyen |
|---|---|
| Savoir ce que la télécommande détient | conserver la trace des `etag` servis |
| Forcer une mise à jour | servir un `etag` **différent** |
| Éviter un transfert inutile | servir le même `etag` |
| Savoir de quelle télécommande il s'agit | `serial_number` de `/sys/sysinfo` |

C'est exactement ce que fait le répondeur de `apps/full/Sources/Repondeur.swift` : il
reprend l'`etag` demandé et renvoie la ressource correspondante.

---

## 10. L'API de la télécommande sur `/sys/hlapi` (relevé du 3 décembre 2026)

La liste des commandes vient de `opt/luaworks/tasks/apilistener.lua` dans le
firmware 4.15.330. Une commande `domaine.objet?verbe` s'écrit
`vnd.logitech.<domaine>/vnd.logitech.<domaine>.<objet>?<verbe>` pour
`harmony.*`, et `vnd.logitech.<domaine>/vnd.logitech.<objet>?<verbe>` pour
`setup.*`, `proxy.*` et `connect.*` (forme des traces officielles). Les
paramètres suivent en `&nom=valeur`, valeur encodée en URL. La réponse se lit
ensuite dans `/sys/hlapi`, préfixée de `Response,`.

### Essais en lecture seule sur le matériel

| Commande | Résultat |
|---|---|
| `vnd.logitech.harmony/vnd.logitech.harmony.engine?getallactivities` | ✅ 200 : activités avec `Id-`, `Name`, `Type`, `ImageKey`, `BaseImageUri`, `enterActions` |
| `vnd.logitech.harmony/vnd.logitech.harmony.engine?getconfighash` | ✅ 200 : concaténation des `etag` des ressources |
| `vnd.logitech.connect/vnd.logitech.statedigest?get` | ✅ 200 : `configVersion`, `activityId`, `syncStatus`, fuseau horaire, compte |
| `vnd.logitech.setup/vnd.logitech.account?isprovisioned` | ✅ 200 : statut de provisionnement (et adresse du compte) |
| `vnd.logitech.harmony/vnd.logitech.harmony.engine?getcurrentactivity` | ✅ réponse vide hors activité |
| `vnd.logitech.harmony/vnd.logitech.harmony.engine?config` | ❌ 500 `Server Error` (échec de chargement du compte dans `config.lua`) |
| `vnd.logitech.proxy/vnd.logitech.resource?get&requests=<JSON>` | 200 sans résultat : déclenche une récupération auprès du « serveur » (mécanisme proxy), ne lit pas le stockage local. Sans `requests` : 504 `Insufficient arguments` |

### Autres commandes déclarées (non testées)

- **configuration** : `proxy.resource?get`, `proxy.resource?put`,
  `setup.sync?begin`, `setup.sync?end`, `setup.sync?deleteresources`,
  `setup.sync?contentchanged`, `setup.syncremotechanges`, `setup.configchanged`,
  `connect.jsonfiletransfer?get`, `connect.jsonfiletransfer?put` ;
- **moteur** : `harmony.engine?startactivity`, `?changechannel`,
  `?setcommand`, `?helpdiscretes`, `?allpoweron`, `?gettime`,
  `harmony.activityengine?runactivity` ;
- **touches** : `control.button?press`, `?release`, `?hold`, `?fire` ;
- **système** : `connect.sysinfo?get`, `connect.deviceinfo?get`,
  `connect.rf?info`, `connect.rf?pair`, `harmony.system?systeminfo`,
  `harmony.log?*`, `harmony.firmware?*`, `harmony.manualsync?*`.

### Stockage local

`harmonywebservices/core/resourcemanager.lua` enregistre chaque ressource
synchronisée (`ActivityList.json`, `DeviceList.json`, `MapList.json`,
`ProtocolList`, `Settings`, `Context`, `Favorites`, `AutomationConfig`…) dans
un dossier `resources/`, avec un `index.json` qui associe à chacune son type
MIME et son `etag`. Des exemples complets figurent dans le firmware
(`opt/luadraws/appscommon/test/data/`). Aucune signature n'a été trouvée : seul
l'`etag` identifie une version.

### Icônes d'activité

Une activité porte `BaseImageUri` + `ImageKey` (ex.
`https://rcbu-prod-ssl-amr.myharmony.com/` + `Activity/<GUID>.png`). Si
l'icône n'est pas une des 114 icônes intégrées
(`appscommon/asset/juniperactivity/`), la télécommande réclame l'image et sa
variante `_small.png` à l'hôte pendant la synchronisation, comme le fond
d'écran (`Documentation/FOND-ECRAN.md`). Une icône personnalisée devrait donc
pouvoir être servie par l'application elle-même (à vérifier sur le matériel).

---

*Relevé le 30 novembre 2026. Documents liés : `PROTOCOL.md` (trames),
`FORMAT-CONFIGURATION.md` (format des données).*
