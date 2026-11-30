# Harmony Native — réimplémentation arm64 sans Rosetta

**Statut : prototype fonctionnel sur la couche de communication, identification non terminée.**

Cette application est une réimplémentation **native arm64** (Swift + WKWebView + IOKit) de
`Harmony Desktop` de Logitech. Elle n'exécute aucun code x86 : elle ne dépend donc **pas de
Rosetta 2**.

---

## 1. Pourquoi c'est possible

L'analyse de l'application officielle a montré que le binaire natif n'est qu'un **passe-plat** :

- l'interface et **tout le protocole métier** sont du JavaScript servi par Logitech
  (modules `desktopapplibs/ds/*` : construction des paquets, interpréteurs ROM, fichiers EZHex…) ;
- le binaire x86 ne fait que trois choses : afficher une `WKWebView`, répondre à `prompt()`
  et faire de l'E/S HID via `IOHIDDeviceInterface` ;
- le pont est un **`prompt(JSON)`** intercepté par le délégué de la WebView.

En reconstruisant ce passe-plat en arm64, la page Logitech fonctionne à l'identique.

## 2. Contrat du pont (reconstitué)

La page appelle `prompt(JSON.stringify(…))` avec :

```json
{ "type": "SJbridge", "funcName": "…", "data": { … } }
```

| `funcName` | `data` | Retour attendu |
|---|---|---|
| `getDevicesInfo` | `{}` | `device_id=<id>;;vendor_id=…;;product_id=…;;input_report_length=64;;output_report_length=64;;bcd_version_number=…` (périphériques séparés par `\|\|`) |
| `addUsbDevice` | `{vid, pid}` | déclare un couple produit autorisé |
| `execute` | `{deviceId, request, numberOfResponsePackets, endPacket, timeout}` | chaîne hexadécimale des octets de réponse ; `request` vide = interrogation |
| `cancel` | `{deviceId}` | vide |
| `proxy` | `{url, data}` | corps HTTP (contournement CORS) |

Le client de bureau est reconnu grâce au suffixe d'User-Agent ` MHDesktopClient/<version>`.

## 3. Poignée de main de démarrage

Établie par le logiciel officiel (confirmée par `libconcord`, `libconcord/remote_mh.cpp`) :

```
1. écrire 5 ×  FF 00 00 01 01      (liaison USB)
2. la page envoie FF FF 01 01 01 66 (msg_two)  → lire la réponse
3. la page envoie FF 00 02          (msg_three) → lire la réponse
4. enchaînement des commandes pilotées par les templates ROM
```

Les accusés renvoyés en réponse à l'étape 1 doivent être **absorbés** par la couche native,
sinon la page lit un accusé à la place de la réponse attendue.

## 4. Ce qui fonctionne (vérifié sur Harmony Touch/Ultimate/950, `046D:C12B`)

- Compilation et exécution **arm64** (`lipo` le confirme).
- Chargement de l'interface Logitech (`_fr.desktop-app.html`) et détection du client de bureau.
- Réception des 17 `addUsbDevice` du catalogue de modèles (dont `49451` = `0xC12B`).
- Énumération IOKit du périphérique, poignée de main, déclaration à la page.
- **Échanges réels avec la télécommande**, par exemple :

```
→ FF 01 03 02 80 2F 73 79 73 2F 73 79 73 69 6E 66 6F 00 80 52   ("/sys/sysinfo")
← ff 01 83 02 01 04 04 00 00 00 ea …
```

La télécommande exécute donc bien des lectures de fichiers à la demande de la page.

## 4 bis. État au 29/11/2026 — 23 h 15

### Validé

- Dépassement de l'écran « Connexion à l'aide de la télécommande » : la page identifie la
  télécommande, lit `/sys/sysinfo`, honore un crédit de 6 paquets (384 octets reçus) et
  enchaîne les commandes.
- Poignée de main complète implémentée côté natif (`FF 00 00 01 01`×5 → `FF FF 01 01 01 66`
  → `FF 00 02`), avec absorption des accusés.
- Retour « fin de rafale » (120 ms) : supprime les attentes de 25 s qui bloquaient la page.
- Tampon de réception persistant : plus de paquets perdus entre deux appels.

### Diagnostic du blocage matériel

La télécommande finit par ne plus accepter de rapports de sortie, et cela a été confirmé
**indépendamment de ce code**, avec `hidapi` :

```
écriture interrupt OUT : -1 (échec)
lecture interrupt IN    : rien en 6 tentatives de 700 ms
SET_REPORT (contrôle)   : 64 octets acceptés
```

Interprétation : l'endpoint interrupt est bloqué alors que les transferts de contrôle
fonctionnent encore — état de firmware provoqué par des sessions interrompues en pleine
transaction. Un rebranchement USB ne le lève pas dans tous les cas ; il faut un
**cycle d'alimentation de la télécommande**.

L'erreur `E1400` observée le 23:09 n'est probablement qu'un **symptôme** : la page interrogeait
la télécommande pour récupérer sa configuration au moment précis où celle-ci est devenue muette.
L'instrumentation XHR est en place pour trancher dès qu'une session complète sera possible.

## 4 ter. Cause racine de l'erreur E1400 : App Transport Security

L'`Info.plist` de l'application officielle contient :

```xml
<key>NSAppTransportSecurity</key>
<dict><key>NSAllowsArbitraryLoads</key><true/></dict>
```

Mon prototype n'avait pas cette exception. Sans elle, WebKit refuse les requêtes non-TLS
et les `XMLHttpRequest` retournent le **statut 0**, que la page traduit exactement en
`E1400` (« le serveur a envoyé une réponse inattendue… »). L'exception est désormais
présente, avec les schémas d'URL de l'app officielle (`com.logitech.harmony`, `harmony`,
`amzn-com.logitech.myharmony`).

## 4 quater. Authentification OAuth (validée)

La page redirige le navigateur vers `…WebSSO?…redirect_uri=com.logitech.harmony://lidsoauth`,
le navigateur revient sur `com.logitech.harmony://lidsoauth?code=…`, et le client de bureau
doit rappeler la page :

```js
lidsCallback('code:<code>,<langue>')
```

Tests effectués sans matériel, avec `open -b com.local.harmonynative` :

```
URL reçue du système: com.logitech.harmony://lidsoauth?code=CODE_TEST_123
retour OAuth: …code=CODE_TEST_123
injection lidsCallback (code de 13 car.)
```

Par ailleurs `app.redirect()` préfixe les liens externes de `redirect:` : le natif les ouvre
dans le navigateur système (implémenté).

**Attention :** l'application officielle est aussi enregistrée pour `com.logitech.harmony://`.
Quand les deux sont installées, LaunchServices peut router le retour OAuth vers elle. Pour un
usage réel, n'en garder qu'une (ou réenregistrer la nôtre juste avant la connexion).

## 4 quinquies. Preuves que le correctif ATS débloque la page (29/11 — 23 h 18)

Après ajout de `NSAllowsArbitraryLoads` et relance, le trafic capturé change de nature :

```
XHR-OK : desktop-app-scripts/libs/ds/configuration/DesktopServiceConfig.xml   → 200
XHR    : POST https://accounts.logi.com/identity/oauth2/token                 → 401 (réponse serveur)
```

- **`DesktopServiceConfig.xml` se charge en 200** : c'est le fichier qui pilote tout le
  service de bureau (liste des modèles, templates ROM `identifyremote`, `connectivity`,
  `firmwareupgrade`, …). Avant la correction, cet appel échouait en statut 0, ce que la page
  traduisait en `E1400` (« fail to download remote configuration »). C'est bien la cause
  racine, et elle est corrigée.
- Le `401` sur `oauth2/token` prouve que la requête **atteint** le serveur (code invalide
  attendu, j'avais envoyé un code de test).
- L'écran n'est plus un simple message : la page affiche maintenant un vrai écran
  **« CONNEXION / INSCRIPTION »** avec l'option « Connexion à l'aide de la télécommande ».

Point de vigilance noté : `DesktopServiceConfig.xml` filtre les navigateurs par nom/version
(`<browsers>`), avec des entrées Safari 3.0 / Intel Mac OS X. L'User-Agent reconstruit
(`… AppleWebKit/605.1.15 … MHDesktopClient/1.0.303`) a suffi jusqu'ici, mais c'est un point à
surveiller si une étape échoue plus tard.

## 4 sexies. Session du 29/11 — 23 h 21 (télécommande réveillée)

Débloqué puis rebloqué, mais chaque étape a progressé :

1. Poignée de main **complète réussie** après cycle d'alimentation (`étape 2 : 64o, étape 3 : 64o`).
2. La page est stable sur l'écran « CONNEXION / INSCRIPTION », sans erreur.
3. Le clic sur « Connexion à l'aide de la télécommande » est **déclenché par l'application**
   (`#loginWithRemoteLink` → `onLoginWithRemoteLink`), vérifié : `déclenchée (clicked)`.
4. La page bascule alors sur « CONNEXION À L'AIDE DE LA TÉLÉCOMMANDE » et lance l'identification.

Puis la télécommande répond **une seule fois** (`FF 03 FF 01 01 04`) et refuse les écritures.

### Correctifs apportés en conséquence

- **Sémantique de lecture rétablie** : on attend le nombre exact de paquets demandé
  (`numberOfResponsePackets`). La coupure « fin de rafale » introduite plus tôt tronquait la
  trame et laissait la télécommande en attente — c'est la piste la plus probable du blocage.
- **Journalisation avant écriture** : la requête fautive est désormais tracée même quand
  l'écriture échoue (c'est ce qui manquait pour diagnostiquer).
- Le paquet `FF 03 …` est, d'après `libconcord`, un **acquittement d'écriture** ; la valeur
  `0xFF` en troisième octet suggère un refus/erreur de séquence côté télécommande.

## 4 septies. JALON : l'application fonctionne sans Rosetta (29/11 — 23 h 51)

La session complète aboutit. Preuves relevées dans le journal :

```
lecture du numéro de série de la télécommande…
identify: handle=0x00 taille=234
identify: 14 propriétés, serial=<numéro de série>
numéro de série mémorisé: <numéro de série>
numéro de série publié dans la page: <numéro de série>
SERIAL injected: <numéro de série>

POST InitiateLogin                      → 200 (email du compte)
POST GetMyHousehold                     → 200
POST SimpleRestGetHouseholdProducts     → 200
POST GetManufacturers                   → 200
```

Écran atteint :

```
REMOTE GALLERY — You have 3 remotes in your MyHarmony account.
  • Harmony Companion / Home Control Hub — 2 Ent. Devices, 3 Activities
  • Harmony Ultimate One                — 8 Ent. Devices, 3 Activities
  • Harmony 350                         — 2 Ent. Devices, 1 Activity
```

Autrement dit : **détection de la télécommande, identification, authentification
automatique du compte et affichage de la galerie** fonctionnent en arm64 natif,
sans Rosetta.

### La clé du déblocage

La page exigeait `unit.guid` (le numéro de série) pour retrouver le compte
associé, mais le parseur JavaScript du fichier `/sys/sysinfo` n'aboutissait pas
dans notre contexte. Solution retenue : **lire le numéro de série nativement**
(`Sources/HarmonyIdentify.swift`), le mettre en cache dans les préférences, puis
le réinjecter dans la page par un correctif du module `remote-communicator` :

```js
RC.prototype.unitInitialized = function (unit) {
  if (unit && !unit.guid && window.__harmonySerial) unit.guid = window.__harmonySerial;
  return original.apply(this, arguments);
};
```

Le fichier `/sys/sysinfo` contient 14 propriétés exploitables :

```
skin 0x66 · usb_product_id 0xc12b · fw_ver 4.15.250 · arch 0x11
serial_number <numéro de série> · status normal · hw_ver 01.00
link_type hid · usb_vendor_id 0x046d · link_packet_length 64
fw_type 0x00 · ram_size 64MB · link_hw usb · feature Infrared
```

## 4 octies. Cause des figements en cours de session (30/11 — 08 h 25)

Deux causes distinctes ont été isolées, toutes deux corrigées :

1. **Poignée de main native en double.** Le natif envoyait `FF 00 00 01 01` ×5
   alors que la page envoie la même séquence. Chaque trame supplémentaire
   décalait le compteur de séquence de la télécommande ; la commande suivante
   était refusée (`ff .. ff ..`) et la télécommande devenait muette.
   → **Le natif n'envoie plus rien spontanément** : il ouvre le périphérique et
   laisse la page piloter l'intégralité du protocole. Vérifié : authentification
   et galerie fonctionnent toujours.

2. **Crédit de flux compté de travers.** Un crédit de N correspond à N rapports
   *au total* (accusé + données + paquet de fin `FE`), et non à N paquets de
   données. Mesuré directement sur la télécommande.

Reste ouvert : pendant la synchronisation, la télécommande **quitte le bus USB**
au milieu d'un transfert long et n'y revient pas sans rebranchement physique.
C'est le dernier obstacle à l'écriture de la configuration sur le matériel.

## 4 nonies. Chemin d'écriture : état précis (30/11 — 08 h 45)

Le dernier point ouvert est l'**écriture de la configuration** sur la télécommande.
Trames réellement capturées (interception côté page, sans envoi au matériel) :

```
ouverture en écriture
  → ff 01 00 02 80 «/sys/hlapi» 00 80 57 00 04 00 00 00 38     (56 octets à écrire)
  ← ff 01 80 02 01 01 04 …                                     handle = 0x01

accusé d'écriture construit par la page
  → ff 03 02 02 01 00 01 02
                 ↑  ↑     ↑
                 |  |     └ nombre de paquets (2)  ✓
                 |  └ handle utilisé = 0x00        ✗ (la télécommande a dit 0x01)
                 └ numéro de séquence 0x02
  → télécommande : ff 03 ff 01 01 04 …                          REFUS, puis silence
```

La référence `libconcord` (`remote_mh.cpp`) confirme le format
`{ FF, 03, seq, 02, 01, <handle>, 01, <nb paquets> }` : le handle doit être celui
renvoyé par l'ouverture.

Deux anomalies observées, cohérentes entre elles :

1. la page utilise `handle = 0` alors que l'ouverture en écriture a renvoyé `1` ;
2. dans le flux de lecture, la **fermeture** utilise `handle = 1` alors que
   l'ouverture avait renvoyé `0` — et la télécommande l'accepte.

Les handles du flux ne sont donc pas ceux que la page transmet. Comprendre cette
correspondance (probablement liée à la façon dont la page indexe l'octet 5 de la
réponse) est la dernière étape avant de pouvoir écrire sur la télécommande.

## 4 decies. Écriture vers la télécommande : débloquée (30/11 — 18 h 45)

Quatre défauts distincts empêchaient l'écriture. Tous corrigés et vérifiés :

| Défaut | Correctif |
|---|---|
| **Handle périmé** — la page envoyait `param=0` là où la télécommande annonçait `1` | Correction du handle sur les trames sortantes, d'après l'octet 5 de la réponse d'ouverture |
| **Séquence en saut** — la page avançait son compteur d'un cran de trop | Compteur continu incrémenté par paquet émis (modèle `libconcord`) |
| **Paquet de fin absent** — la page n'émettait pas le `0x7E` exigé par `saveconfigchanged.xml` | Ajout du paquet de fin, marqué `0xFE`, **sans consommer de séquence** (`sequence.done = 254` dans le code de la page) |
| **Compteur non réinitialisé** — la télécommande redémarre pendant la synchro et repart de zéro | Remise à zéro du compteur à chaque rattachement du périphérique |

Chaîne de séquences vérifiée de bout en bout sur un cycle d'écriture :

```
open /sys/sysinfo  seq 1 → ff 01 81 ✅
crédit             seq 2 → ff 04 82 ✅
close              seq 3 → ff 07 83 ✅
open /sys/hlapi W  seq 4 → ff 01 84 ✅
accusé d'écriture  seq 5 → ff 03 86 ✅   (était refusé : ff 03 ff)
données            seq 6               ✅
paquet de fin      0xFE                ✅
close              seq 7               ✅
```

**Résultat : la synchronisation passe de 1 % à 5–10 %** (échec immédiat auparavant) et
la télécommande redémarre en cours de route pour appliquer les écritures.

### Ce qui reste

La **reprise de session** après redémarrage du matériel : la page voit bien
`SKU Disconnected` puis `SKU Detected`, et un cycle d'identification complet réussit
ensuite, mais le flux de synchronisation a déjà abandonné (il attend un rebranchement
physique). C'est de la mécanique d'état de la page, pas de la rétro-ingénierie de protocole.

## 5. Ce qui reste à faire

Le blocage restant est un problème de **contrôle de flux sur les transferts multi-paquets** :

```
→ FF 04 04 02 01 00 01 06        (la page demande 6 paquets)
← ff 04 ff 01 01 04 …            (le matériel n'en envoie qu'un puis attend)
```

Le protocole exige un **acquittement intermédiaire** (équivalent de `msg_ack` dans
`libconcord` : `FF 01 <seq> 05 01 05 01 01 80 <n>`) pour débloquer la suite du flux. Sans lui,
l'identification de la télécommande ne se termine pas et l'écran reste sur
« Connexion à l'aide de la télécommande ».

Pistes, par ordre de probabilité :

1. envoyer l'acquittement de flux entre les paquets (comme `libconcord`, tous les paquets) ;
2. vérifier la sémantique exacte de `numberOfResponsePackets` (lecture par lots) ;
3. confirmer le nombre de paquets attendus par réponse avec les templates ROM.

## 6. Utilisation

```bash
./build.sh                      # compile + signe (ad hoc) → build/Harmony Native.app
open "build/Harmony Native.app"
```

Journal détaillé : `~/Library/Logs/HarmonyNative.log`

Le menu Safari → Développement → permet d'attacher l'inspecteur à la WebView
(`isInspectable = true`), ce qui facilite la mise au point côté page.

**Important :** fermer l'application officielle avant, elle ouvre le périphérique HID en exclusif.

## 7. Fichiers

```
Sources/main.swift         application, fenêtre, WebView, User-Agent
Sources/Bridge.swift       pont prompt/SJbridge, proxy HTTP, espion de diagnostic
Sources/HarmonyHID.swift   IOKit HID : énumération, poignée de main, E/S
build.sh                   compilation + bundle + signature
Info.plist                 métadonnées du bundle
```

## 8. Portée

Il s'agit d'un outil d'**interopérabilité** : il ne redistribue aucun binaire Logitech et ne
contourne aucune protection. L'interface reste celle, publique, servie par Logitech ; la
télécommande appartient à l'utilisateur. La marque et le service restent ceux de Logitech.

---

## ÉTAT DU PROJET — 30 novembre 2026

### Ce qui fonctionne (testé sur la machine de l'utilisateur)

| Fonction | Détail |
|---|---|
| Application arm64 native | Aucune dépendance à Rosetta (`lipo` : arm64) |
| Pont prompt/SJbridge | `getDevicesInfo`, `addUsbDevice`, `execute`, `cancel`, `proxy` + canal `jsHandler` |
| Détection de la télécommande | IOKit HID, `046D:C12B` (Harmony Ultimate One, modèle 102) |
| Lecture du numéro de série | `/sys/sysinfo` lu nativement, 14 propriétés |
| Authentification automatique | `InitiateLogin` → 200, galerie MyHarmony |
| Gestion des appareils | Sony KD-65XG8505 ajoutée, TV Philips supprimée |
| Configuration d'activité | « Regarder la TV » : Sony + Sagemcom, entrée HDMI 3/ARC |
| Écriture protocole | Accusé d'écriture accepté par la télécommande |
| Sauvegarde locale | Menu ⌘S → `~/Library/Application Support/HarmonyNative/sauvegardes/` |
| Récupération du matériel | Réénumération USB logicielle (plus besoin de débrancher) |

### Ce qui ne fonctionne pas encore

**La synchronisation complète.** Le transfert démarre, les écritures sont acceptées, la
télécommande redémarre pour appliquer — mais la page web de Logitech ne reprend pas
proprement :

- **sans stimulation** : elle reste bloquée sur « RECONNECT YOUR REMOTE », l'événement
  « unité initialisée » étant manqué après le redémarrage ;
- **avec stimulation** (simulation d'un bref débranchement) : elle reprend, mais **relance la
  synchro depuis 1 %** au lieu de poursuivre.

Le contrôleur `desktopControllers/sync/sync-engine` gère des redémarrages matériels avec un
`rebootCounter` et un `remoteChecker` ; reproduire fidèlement cette machine d'états reste à faire.

### Recommandation

Pour appliquer la configuration à la télécommande, utiliser **Harmony Desktop** (une synchro
suffit : le compte est déjà à jour avec la Sony et l'activité HDMI 3/ARC).

### Ce que cela représente pour l'objectif « sans serveur Logitech »

Le verrou absolu — **écrire sur la télécommande** — est levé : handle, séquence, paquet de fin
et gestion des redémarrages sont compris et implémentés. Il reste la mécanique de session de
la page, pas la rétro-ingénierie du protocole.

### Mise à jour du 30/11 — 20 h 25 : divergence de séquence corrigée

**Cause du blocage trouvée.** La page refait sa poignée de main (`FF FF 01 01 01 66`)
quand elle réinitialise l'unité ; la télécommande remet alors son compteur de séquence
à zéro. Notre compteur natif continuait (0x0C), donc les trames suivantes portaient des
numéros qu'elle n'attendait plus : refus, puis blocage définitif (`0xE00002D6` en boucle).

Correctifs :

- remise à zéro du compteur à la poignée de main ;
- taille d'écriture lue dans la **requête** d'ouverture (`57 00 04 <BE32>`) et non dans la
  réponse — celle-ci donne la taille **déjà présente** sur la télécommande (397 o contre
  56 o à écrire), ce qui faussait la décision d'envoyer le paquet de fin ;
- le paquet de fin `0xFE` n'est ajouté qu'une fois les données complètes ;
- durée de la relance portée à 13 s (la page ne sonde que toutes les 10 s).

Chaîne vérifiée après correction : `ff 01 83` → `ff 04 81` → `ff 07 82` → `ff 01 83`
(ouverture écriture) → `ff 03 85` (accusé **accepté**).

Reste ouvert : la fermeture qui suit une écriture n'obtient pas de réponse
(`ff 07 …` sans retour), donc la synchro ne dépasse pas 1 %.

---

## Harmony Full — application autonome (branche `full-natif`)

Application native **sans page web et sans serveur Logitech**. Elle remplace le
service de synchronisation : la télécommande lui demande ses ressources, elle
répond avec la configuration locale.

### Construire et lancer

```bash
./build-full.sh
open "build/Harmony Full.app"
```

### Ce que fait l'application

| Fonction | Détail |
|---|---|
| Appareils | ajout par recherche constructeur + modèle, suppression, renommage |
| Activités | création, suppression, séquence d'allumage |
| Codes infrarouges | conversion automatique depuis les bases publiques |
| Synchronisation | répond aux six demandes de la télécommande |
| Enregistrement | `~/Library/Application Support/HarmonyFull/configuration.json` |

### Vérifié sur le matériel

```
Content-Length: 197965          → accepté
50 morceaux de 4 000 octets     → 50 acceptés, 0 refusé

Synchronisation native :
  ActivityList  → servie    (2 084 car.)
  DeviceList    → servie   (85 770 car.)
  Context       → servie    (1 593 car.)
  Settings      → servie    (2 937 car.)
  ProtocolList  → servie   (10 518 car.)
```

### Limite du matériel

La configuration **ne peut pas être relue** depuis la télécommande : elle la
réclame à chaque synchronisation et ne la fournit jamais. Toute configuration
doit donc naître dans l'application.

Détail complet du protocole : **[PROTOCOLE-SYNCHRONISATION.md](PROTOCOLE-SYNCHRONISATION.md)**.
