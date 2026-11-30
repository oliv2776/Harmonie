# Protocole et contrat du pont

Ce document rassemble ce qui a été reconstitué sur le fonctionnement de
`Harmony Desktop` (Logitech) et sur le protocole de la télécommande. Il sert de
référence pour la réimplémentation.

---

## 1. Architecture de l'application officielle

Le binaire natif n'est qu'un **passe-plat** ; l'essentiel est du JavaScript servi
par Logitech :

```
┌──────────────────────────────────────────┐
│  WKWebView → https://sl.dhg.myharmony.com│
│  _desktop-app.html (RequireJS)           │
│  modules desktopapplibs/ds/*             │
│  (construction des paquets, interpréteurs│
│   ROM, fichiers EZHex, opérations)       │
└───────────────┬──────────────────────────┘
                │ prompt(JSON)  ← pont
┌───────────────▼──────────────────────────┐
│  Harmony Desktop.app  (141 Ko, x86_64)   │
│  ─ WKUIDelegate runJavaScriptTextInput…  │
│  ─ UsbDeviceFramework : IOKit HID        │
│  ─ SdeFramework : moteur « desktopservice » │
└───────────────┬──────────────────────────┘
                │ interrupt HID (64 octets)
┌───────────────▼──────────────────────────┐
│  Télécommande Harmony (046D:C12B)        │
└──────────────────────────────────────────┘
```

Confirmations :

- classe `FrameworkWrapper` et sélecteurs `addDevice:withPid:`, `getDevice:`,
  `execute:withRequest:withResponseNumber:withEndPacket:withTimeout:`, `cancel:` ;
- chaînes `funcName`, `jsHandler`, `numberOfResponsePackets`, `request`,
  `endPacket`, `deviceId` ;
- `MHDesktopClient/%@ ` ajouté à l'User-Agent ;
- `MHEnableDeveloperTool = true` dans l'`Info.plist`.

## 2. Contrat du pont (JS → natif)

La page appelle `prompt(JSON.stringify(…))` avec une enveloppe :

```json
{ "type": "SJbridge", "funcName": "…", "data": { … } }
```

| `funcName` | `data` | Retour attendu |
|---|---|---|
| `getDevicesInfo` | `{}` | chaîne descriptive des périphériques |
| `addUsbDevice` | `{vid, pid}` | déclare un modèle autorisé |
| `execute` | `{deviceId, request, numberOfResponsePackets, endPacket, timeout}` | hexadécimal des octets reçus |
| `cancel` | `{deviceId}` | vide |
| `proxy` | `{url, data}` | corps de la réponse HTTP |

### Format de la liste de périphériques

`clé=valeur` séparés par `;;`, périphériques séparés par `||` :

```
device_id=dev0;;token=…;;vendor_id=1133;;product_id=49451;;
input_report_length=64;;output_report_length=64;;bcd_version_number=4354
```

Les clés sont celles de `desktopapplibs/ds/dsconstants` :
`ConstantKeyDeviceId="device_id"`, `ConstantKeyToken="token"`,
`ConstantKeyVendorId="vendor_id"`, `ConstantKeyProductId="product_id"`,
`ConstantKeyInputReportLength="input_report_length"`,
`ConstantKeyOutputReportLength="output_report_length"`,
`ConstantKeyBcdVersionNumber="bcd_version_number"`,
`ConstantDeviceInfoAttributeSeparator=";;"`,
`ConstantDeviceInfoKeyValueSeparator="="`,
`ConstantDeviceSeparator="||"`.

### Réponses d'erreur

Si la chaîne renvoyée commence par `{{`, elle est interprétée comme
`{{<code>|<message>…`.

## 3. Canal `jsHandler`

`WKScriptMessageHandler` de nom `jsHandler`, utilisé pour les commandes
d'interface : `command://show_browser`, `exit://…`, redirections.

## 4. Authentification OAuth

1. La page appelle `app.redirect(url)` qui préfixe de `redirect:` ;
   le natif doit ouvrir ce lien dans le navigateur système.
2. Le navigateur revient sur `com.logitech.harmony://lidsoauth?code=…`.
3. Le natif injecte : `lidsCallback('code:<code>,<langue>')`
   (la fonction fait `split(",")[0].split(":")[1]`, donc `code:` doit être
   suivi du code).

## 5. Protocole série (HID, rapports de 64 octets)

### Séquence de liaison

```
FF 00 00 01 01     × 5      ← établit la liaison
FF FF 01 01 01 66           ← msg_two   (envoyée par la page)
FF 00 02                    ← msg_three (envoyée par la page)
```

**Important :** ne pas envoyer `msg_two`/`msg_three` côté natif : leurs accusés
restent dans le tampon et sont ensuite servis comme réponses aux commandes
suivantes, ce qui désynchronise la session.

### Trames observées

| Sens | Trame | Rôle |
|---|---|---|
| → | `FF 01 03 02 80 2F 73 79 73 2F 73 79 73 69 6E 66 6F 00 80 52` | lecture `/sys/sysinfo` |
| ← | `FF 01 83 02 01 04 04 00 00 00 EA` | réponse + longueur (0xEA = 234 octets) |
| → | `FF 04 04 02 01 00 01 06` | crédit de flux : 6 paquets autorisés |
| ← | `FF 04 84 02 01 00 01 05` | accusé (0x84 = accepté) |
| ← | `FF 04 FF 01 01 04` | refus (0xFF) — session désynchronisée |

D'après `libconcord` (`remote_mh.cpp`), `FF 04 …` est un `msg_ack` de flux :
`{ FF, 04, seq, 02, 01, 00, 01, <nombre de paquets> }`.

### Numéros de séquence — cause des figements

Chaque paquet porte un numéro de séquence (octet 2). La télécommande **refuse**
une commande dont la séquence ne correspond pas à celle attendue :

```
→ FF 07 06 01 01        (séquence 0x06)
← ff 07 ff 01 01 04     byte 2 = 0xFF → refus
   ... puis plus aucune réponse : il faut débrancher / réénumérer
```

Conséquence pratique : **le natif ne doit rien envoyer de sa propre initiative.**
La page envoie elle-même la séquence de liaison (`FF 00 00 01 01` ×5, commande
« Ping » du template `identifyremote`) et gère les numéros de séquence. Toute
trame native supplémentaire décale le compteur côté matériel et provoque un
refus suivi d'un silence.

Mesuré sur la télécommande (Harmony Ultimate One, modèle 102) :

```
crédit de 6 → exactement 6 rapports :
  0: ff 04 80 02 01 00 01 05      accusé
  1: 81 be "skin 0x66 …"          données (62 octets utiles)
  2: 82 be …
  3: 83 be …
  4: 84 b0 …
  5: fe 00 …                      paquet de fin
```

Un crédit de N vaut donc **N rapports au total**, accusé et paquet de fin inclus.

### Pièges identifiés

1. **Battements de cœur** : la télécommande émet spontanément `FF FF 81 …`.
   Il faut ignorer les rapports reçus hors requête, sinon le paquet est servi
   comme réponse à la commande suivante.
2. **Compteur de séquence persistant** : il survit d'une session à l'autre.
   Sans réénumération USB au démarrage, la session suivante reçoit un refus
   (`FF 04 FF…`) au lieu d'un accusé (`FF 04 84…`).
3. **Lecture complète** : il faut attendre le nombre exact de paquets demandés
   (`numberOfResponsePackets`). Une coupure prématurée laisse la trame
   incomplète et la télécommande refuse les écritures ensuite.
4. **Arrêt en pleine transaction** : laisse l'endpoint interrupt bloqué.
   Remède : `USBDeviceReEnumerate` (voir `Sources/usbreset.c`).

## 6. Réseau

L'`Info.plist` officiel contient :

```xml
<key>NSAppTransportSecurity</key>
<dict><key>NSAllowsArbitraryLoads</key><true/></dict>
```

Sans cette exception, `WKWebView` renvoie le statut 0 sur les requêtes
bloquées et la page affiche `E1400`. Le fichier
`desktop-app-scripts/libs/ds/configuration/DesktopServiceConfig.xml` doit se
charger en 200 : il pilote les modèles supportés et les templates ROM
(`identifyremote`, `connectivity`, `firmwareupgrade`, `syncremote`, …).

## 7. État connu

- Tous les templates ROM se chargent (200).
- Identification de la télécommande : `/sys/sysinfo` lu, crédit de 6 paquets
  honoré (384 octets).
- Blocage restant : `POST svcs.myharmony.com/…/InitiateLogin` renvoie 400
  (`FromBase64_Decode`), donc une étape d'authentification — vraisemblablement
  liée à un jeton de compte absent ou invalide côté télécommande.
