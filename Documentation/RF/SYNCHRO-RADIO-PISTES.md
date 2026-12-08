# Synchro radio : pistes testées (blocage à 48 %)

Journal des hypothèses déjà vérifiées, pour ne pas les refaire. Mis à jour le 2026-12-04.

## Symptôme

La synchro sans fil (hub ESP32 + nRF24) reste bloquée à 48 %, ou finit en
`config_failure` (« unable to restart harmony engine »), dès que la télécommande
télécharge un gros fichier par `hot.1.data.resource` (en pratique la DeviceList).

## Constat principal (2026-12-04)

**Le blocage dépend de la DURÉE de l'envoi radio d'un objet HOT, pas de sa taille.**

| Essai | Trames | Durée d'envoi | Résultat |
|---|---|---|---|
| ActivityList gonflée, 4251 o compressés | 161 | 1,54 s | OK |
| ActivityList gonflée, 4736 o compressés | 178–181 | 1,71 s | échec |
| ActivityList 36 Ko bruts / 858 o compressés | 35 | ~0,4 s | OK |
| DeviceList réelle, 4859 o compressés | 186 | 1,72 s | échec |
| ActivityList réelle (724 o), pauses de 0,8 s entre fenêtres | 30 | 2,7 s | **échec** |

Le dernier essai est décisif : un petit fichier qui passe d'habitude échoue dès
qu'on étire son envoi au-delà de ~1,6 s.

## Pistes ÉCARTÉES

- Taille brute (décompressée) du fichier : 36 Ko passent.
- `null` dans le JSON, encodage UTF-8, ASCII.
- malloc côté télécommande : `hot_recv_init` alloue la longueur annoncée, sans plafond.
- `hbus_decompress` (hal 0x13b04) : agrandit par `realloc` de 1 Ko, pas de limite.
- Délai de réception HOT de la télécommande (`hot_recv_timeout`, 4999 ms) : trop long pour expliquer le seuil.
- Délai d'attente de la réponse hbus côté hal : 5000 ms par défaut (`data.resource` n'est
  pas dans la table des délais par commande, hal 0x3710c) ; pas de délai côté Lua (`hbus.lua`).
- Bug de découpage côté ESP : testé sur l'ordinateur (`t_fen2.cpp`, faux récepteur fidèle au hal).
- « Ressources non compressées » (avis d'une autre IA) : faux, la charge est en deflate
  (`r->def`) ; seul le court préfixe JSON est en bloc stocké.
- Journal ESPHome en DEBUG qui ralentit la boucle : corrigé (INFO), ce n'était pas la seule cause.

## Ce qui a été compris du protocole (hal de la télécommande et du hub d'origine)

- Trames de 32 octets `00 12 <adr> <h> <27 octets> <somme>` ; les trames du hub partent
  dans les ACK nRF24 des sondages de la télécommande (~9,6 ms par trame : c'est elle qui fixe le rythme).
- `h` : `0x20|seq` début d'objet (varints ack, len, 513, CRC-32/BZIP2, type|0x80, compteur),
  `0x40|seq` en-tête de fenêtre (varint ack, varint pos = position dans la charge zlib),
  `0x60|idx` suite, bit `0x10` = « accuse-moi ».
- Hub d'origine (`hot_send_message_and_data`, 0x42c3c8) : fenêtres de 8 paquets, bit 0x10 sur
  le 8e (0x42c54c) ET sur le dernier de l'objet, attente de l'accusé avant la fenêtre suivante,
  seq de fenêtre 1..15.
- Télécommande : tout paquet avec 0x10 déclenche `PacketAck` → elle renvoie un accusé
  `00 D2 01 5X`. Sur un 0x40 elle adopte la position annoncée (`hot_set_pos_idx` ne fait que
  journaliser « unexpected pos »). Un seq 0 est toujours accepté par `hot_verify_msg_seq`.
- Objet complet seulement si octets reçus == longueur (`hot_recv_object_done`), puis CRC.

## Essais de découpage

- Sans fenêtres (objet d'un seul tenant, index 4 bits qui reboucle) : au-delà de ~1,6 s,
  la télécommande accuse la fin mais n'accepte pas la réponse (relance ~5 s après), puis `config_failure`.
- Fenêtres de 8 SANS bit 0x10 en fin de fenêtre : télécommande figée après l'objet.
- Fenêtres de 8 AVEC bit 0x10 + attente d'accusé + renvoi après 300 ms (`HOT_FENETRE 8`,
  état actuel) : accusé à chaque fenêtre, aucun renvoi ; les objets courts passent,
  au-delà de ~1,6 s la télécommande se fige (plus aucune requête, redémarrage nécessaire).

## Pièges

- Le statedigest doit répondre `errorCode "304"` (`HOT_DIGEST_CODE`), sinon conflit de compte
  immédiat. Après un conflit : redémarrer la télécommande (Off maintenu ~15 s).
- Le hub doit être en `RF_HUB_PAIR` pour un appairage.
- Ne pas lancer `git reset --hard` dans ce dépôt pendant un essai (perte des modifs du 2026-12-04).

## Hypothèse en test (2026-12-04 ~01h10)

Délai Lua de la requête `data.resource` : 180 s (sync.lua) ; la télécommande n'abandonne donc
pas, elle JETTE l'objet (trame perdue → état RecvDrop) et attend indéfiniment. En RecvDrop elle
accuse quand même chaque fin de fenêtre, mais son accusé porte le numéro de la dernière fenêtre
VALIDÉE ([0xa8]). Avec des fenêtres toutes numérotées 0, le hub ne voyait jamais la perte.
Correctif : fenêtres numérotées comme le hub d'origine (0 pour l'en-tete d'objet, puis 1..15),
renvoi de la fenêtre si l'accusé ne porte pas son numéro (événement `HOT_FENETRE_REFUSEE`).

### Résultat (01:03, lot-dl, vraie config)

- **Transfert radio réglé** : DeviceList (186 trames, 41 Ko) reçue sans aucun renvoi, la télécommande
  enchaîne MapList, Context, Settings, AutomationConfig, ProtocolList, InstallerInfo, CapabilityList.
- Nouveau blocage APRÈS les ressources : ni `sys.led config_success` ni `config_failure`
  (dans la synchro réussie du 2026-12-03, config_success arrivait 1 s après CapabilityList).
  La télécommande reste vivante (statedigest 0402 et 05 toutes les ~10-20 s), l'écran reste à 48 %.
- Le 48 % est un palier de l'interface (luadraws/hops/resync.lua : la barre s'arrête à 48-50 %
  jusqu'au statut "200" de la synchro luaworks). luaworks/sync.lua attend la fin de ses 9 tâches
  parallèles SANS délai (boucle yield), puis `config_new` vers le moteur. Une tâche ou le
  redémarrage du moteur ne rend jamais la main.
- DeviceList : 3 appareils IR (Transport 1, pas de BT/IP), format identique à l'export USB.

### Contre-essai (01:15, lot-lent : seule l'ActivityList change, DeviceList en 304)

- Synchro RÉUSSIE avec l'envoi par fenêtres numérotées (config_success 1 s après CapabilityList).
  Le découpage n'est donc pas en cause ; le blocage n'arrive que quand la DeviceList change.
- 01:11 : vraies pertes radio observées (5 fenêtres refusées), toutes réparées par renvoi.
- Piège : si la version du statedigest (`hotVersionConfig`, 100 + nombre de ressources chargées)
  égale celle que garde la télécommande, elle ne télécharge RIEN et affiche « réussi ».
  Recharger le lot change la version.

### Essais de départage (01:18-01:20, DeviceList en 304, version forcée par `HOT_VERSION`)

| Essai | Trames | Durée | Résultat |
|---|---|---|---|
| ActivityList 36 Ko décompressés (858 o compressés) | 35 | ~0,4 s | RÉUSSI |
| ActivityList + 4300 o aléatoires (5170 o compressés) | 197 | ~3 s | RÉUSSI (3 renvois) |

=> Ni la taille décompressée ni la durée d'envoi ne sont en cause (avec les fenêtres numérotées).
Le blocage à 48 % vient du CHANGEMENT DE DEVICELIST (contenu ou traitement côté télécommande).

### CAUSE TROUVÉE (01:29) : le retrait des `null`

| Essai (DeviceList seule modifiée sauf mention) | Résultat |
|---|---|
| DeviceList sans null (comme avant), UTF-8 ou ASCII | bloqué à 48 %, plus aucune requête après la DeviceList |
| ActivityList 41 Ko décompressés, DeviceList en 304 | RÉUSSI |
| **DeviceList AVEC ses 627 null (comme l'USB)** | **RÉUSSI** (198 trames, config_success) |

`hubpush.preparer` retirait les membres `null` (`_sans_null`, commit 0828654, ajouté quand le
transfert radio était encore cassé). Sans eux, une tâche de synchro de la télécommande meurt
sans le signaler et sync.lua l'attend indéfiniment (boucle sans délai) → 48 % figé.
Correctif : les ressources partent telles quelles, `null` compris.

### Validation finale (01:30)

Synchro radio complète de la vraie config (ActivityList + DeviceList modifiées, null gardés) :
config_success ; activités et touches confirmées par l'utilisateur.

### Faux appareil + fausse activité (01:33-01:37)

| Essai | Taille décompressée | Résultat |
|---|---|---|
| ActivityList + DeviceList (60 Ko) + MapList (72 351 o, carte du faux appareil) | MapList > 64 Ko | `config_failure` |
| Même chose, MapList d'origine (63 557 o, 304) | < 64 Ko | RÉUSSI |

Suspect : une ressource de plus de 65 536 octets décompressés fait échouer le chargement
(longueur 16 bits quelque part ?). À confirmer, puis contourner (ex. MapList sans null, ou limite).

### Activités et fond d'écran (2026-12-04)

- Mode hub : la télécommande transmet `harmony.activityengine?runactivity` (rule start/end) au hub
  et lit `activityId`/`activityStatus` (0 aucune, 1 démarrage, 2 en cours, 3 extinction) dans le
  statedigest : implémenté dans hot_core.h, vérifié (démarrage / arrêt affichés). Pas encore d'IR.
- Fond d'écran : Settings `BackgroundImage` + `UserImages`, puis la télécommande demande
  `UserImages/100/<nom>.png` et `_small.png`. Par radio elle enregistre les OCTETS QUI SUIVENT le
  JSON de la réponse à proxy.resource?get (sync.lua, getResourceFromHub) — ni data.resource, ni
  base64 (décodé seulement par la voie USB, champ body-type). Envoyer le PNG en base64 ou dans le
  JSON donne un fond noir. Corrigé : resource_core.h sert les `.png` en JSON + PNG brut ; hubpush
  transmet le PNG décodé. Vérifié : fond de test affiché.

### Appareil réduit dans la DeviceList (2026-12-04, 10 h)

Synchro depuis Home Assistant figée à 48 % : l'intégration ajoutait l'appareil HA « Salon » à la
DeviceList avec 4 champs seulement. Même effet que les null : la télécommande abandonne la
DeviceList sans rien dire. Correctif (intégration 0.4.1) : les appareils HA ne vont plus sur la
télécommande ; un nouvel appareil IR est une copie complète d'un appareil du lot.
Autre piège : le hub ESPHome garde les ressources en RAM — après un flash ou un redémarrage,
relancer « Synchroniser » dans le panneau avant de synchroniser la télécommande.

## Pistes restantes

- Trouver le délai d'environ 1,5 s côté télécommande (thread radio, pilote RF, détection
  `LinkLoss`, sondage) ; comparer l'octet 1 des trames du hub d'origine (`0x12`) et de la
  télécommande (`0xD2`) : drapeaux possibles qui accélèrent le sondage.
- Reproduire exactement le numéro de seq de fenêtre du hub d'origine (1..15) et le champ ack.
- Outil de diagnostic : commande série `HOT_PAUSE,<ms>` (pause après chaque accusé de fenêtre).

### Fin d'activité acquittée sur la télécommande (2026-12-04, midi)

Symptôme : écran figé (sablier) après le démarrage ou l'arrêt d'une activité, « Off » qui
tourne dans le vide, aucun nom d'appareil pendant le démarrage.

- Le hub d'origine envoie, pour chaque activité, `harmony.engine?startActivity`
  (`result = deviceId=<id>:done=<n>:total=<t>`, un par appareil : noms affichés dans la
  fenêtre de démarrage) puis `harmony.engine?startActivityFinished`
  (`result = activityId=<id>:errorCode=200:errorString=OK`, aussi à l'arrêt avec -1).
- Ce sont des objets HOT de **type 10** (notification ; le type 9 est traité comme une
  commande par luaworks : « Invalid command no handler »).
- **Cause du blocage : la charge d'une notification est du JSON BRUT, sans zlib.** Le hal
  de la télécommande (aiguillage par type, 0x1a9bc ; type 10 → 0x1a9f0 → libhal_hbus_notify)
  la transmet telle quelle à l'interface, sans `hbus_decompress` (réservé au type 9).
  Compressée, l'interface reçoit des octets illisibles, `json.decode` échoue dans
  `hbus.lua` et son tampon reste bloqué : plus aucune réponse traitée.
- Clés lues par l'interface (`network/hbus.lua`, notifyAll) : `n` (nom) et `d`
  (`errorCode`, `errorString`, `result`). Le hub envoie aussi `id`, `cmd`, `source`, `data`.
- Les appareils de l'activité sont lus dans l'ActivityList servie (Roles[].DeviceId-).
- Vérifié : noms affichés, écran de l'activité, retour à l'accueil après « Off ».

Pistes écartées en route : format `{"i","n","d"}` en type 9, type 10 compressé
(même blocage), config « Salon » (même blocage avec la config d'origine).
`sys.logread` par USB ne rend que les ~7,7 premiers Ko (démarrage du noyau) et les lectures
répétées ont fait redémarrer la télécommande : inutile pour ce diagnostic.

### Activités créées dans HA : rôles, touches, ordre (2026-12-04, 13h30)

- **Pas de limite à 64 Ko** : MapList de 73 764 o synchronisée par radio (config_success). L'échec
  de 01:33 venait d'autre chose (carte du faux appareil). Garde-fou relevé à 256 Ko (lot.py).
- Une activité copiée gardait les rôles du modèle (TV, récepteur, Apple TV) : noms affichés au
  démarrage et liste « Appareils ». Rôles maintenant tirés des étapes du panneau.
- Écran d'une activité = carte « Activity<id> » de la MapList (luadraws hops/activitycommands.lua).
  Créée pour chaque activité HA : touches d'écran (commandes + couleurs d'une lumière), touches
  physiques Volume +/-/Sourdine → luminosité / basculer.
- Ordre : `ActivityOrder` (harmony.lua reorderActivities : index = ActivityOrder+1, doit être unique).
- **Appuis de touches** : requête HOT « optimisée » (hal 0x25a50). Octet 0 = 0 press, 1 hold,
  2 release, 3 fire ; octet 1 = champs présents ; puis varints LEB128 dans l'ordre
  buttonKey (index dans la table du hal : … 25 VolumeDown, 26 VolumeMute, 27 VolumeUp),
  indexInMenu, deviceId, functionGroupType, sequenceId, keyLatency, timestamp, ulem.
  Une touche d'écran d'activité n'envoie PAS de deviceId (indexInMenu seul) ; une touche
  physique envoie buttonKey seul. Exemples reçus : `00E203000011` (écran, index 3),
  `00E11BC801AF7F09` (VolumeUp). Décodé dans activites.decoder_brut, vérifié.

## 2026-12-04 — Écran d'installation au retrait du socle

**Symptôme :** posée sur son socle puis retirée, la télécommande affiche l'écran d'installation (« myharmony.com ») au lieu de l'accueil ; seul un redémarrage forcé la remet d'aplomb. Hub débranché : comportement normal.

**Cause (firmware 4.15.330 décompilé) :** sur le socle, `hops/init.lua` lance `autoProvisionFromHub` toutes les 30 s. Luaworks (`tasks/setup/apihandler/account.lua`) envoie alors `hot.1.setup.account?getProvisionInfo` au hub. Il compare ensuite :
- `accountId` ;
- `mode` (forcé à 4) ;
- `discoveryServer` au `discoveryServerUri` enregistré ;
- `activeRemoteId` à `remoteId`.

Si tout est égal, il répond 304, sinon il appelle `handleProvision`. Or le `discoveryServerUri` enregistré est normalisé (`fixUriIfNeeded` ajoute `/Discovery/Discovery.svc`), alors que le hub envoyait la forme courte. La comparaison échouait donc toujours. La télécommande se reprovisionnait (`provisionCallback` : `remoteContext = nil`, événement `provision`), ne se croyait plus configurée et affichait l'écran d'installation au retrait.

**Correction :** `provision_core.h` envoie `HARMONIE_DISCOVERY_URI`, la forme normalisée. La normalisation étant idempotente, l'appairage n'est pas changé. La synchro et l'envoi de configuration ne sont pas touchés.

**Outil :** `luadis.py`, désassembleur de bytecode Lua 5.1, écrit pour lire account.lua.

## 2026-12-04 — Réglage modifié sur la télécommande : « Enregistrement des modifications… » bloqué

Quand on change un réglage sur la télécommande (ex. délai de mise en veille), elle envoie toute sa ressource Settings au hub par `proxy.resource?put` (harmony.lua putResource) et affiche `SAVE_PUT_RESOURCE` jusqu'à la réponse. Le hub abandonnait en silence tout objet entrant de plus de 1,5 Ko compressés (HOT_MAX) ou 2 Ko décompressés (hotJson), sans répondre. Tampons portés à 16 Ko / 32 Ko (RAM statique du banc : 107 Ko sur 327). Les lignes HOT_ERREUR (niveau WARN), HUB_CMD et HUB_PROVISION (niveau INFO, tronquées) apparaissent maintenant dans le journal ESPHome sans passer en DEBUG. Hypothèse non encore vérifiée sur la télécommande.

Piste suivante : l'écran ne se met plus en veille sur le socle. init.lua refuse la mise en veille tant que `autoProvisionTimerInterval`, `syncType` ou `firmwareCheckInProgress` est actif. Après le 304 de getProvisionInfo, la télécommande lance `setup.firmware?check` (luaworks softwareupdate, qui envoie `hot.1.proxy.resource?get` sus://… et `hot.1.setup.firmware?check` au hub) : à vérifier dans le journal.

**Mise à jour (même jour) :** les tampons ne suffisaient pas. Le journal montrait 207 « objet tronqué ». La télécommande découpe un gros objet en fenêtres de 8 trames et attend un accusé après chaque fenêtre. Le hub prenait la fin de la 1re fenêtre (bit 0x10) pour la fin de l'objet et ignorait les trames 0x40 de début de fenêtre, qu'il croyait être des accusés.

Correction (hot_core.h) :
- longueur totale lue dans l'en-tête de l'objet ;
- à un 0x10 avant la fin, accusé `0x50|n` + varint(numéro de fenêtre), sur le modèle des accusés de la télécommande (`00 D2 01 5x <seq>`) ;
- une trame 0x40 reçue pendant une réception incomplète (et hors attente d'accusé côté émission) est traitée comme un début de fenêtre : varint ack, varint position, puis données.

Les objets d'une seule fenêtre (toutes les requêtes de synchro) suivent le même chemin qu'avant. Journal `HOT_FENETRE_RECUE` au niveau INFO.

**Suite :** avec les accusés, les fenêtres 1 et 2 passent (`HOT_FENETRE_RECUE` seq s puis s+1), mais la télécommande recommence quand même tout l'envoi, sans doute parce qu'elle ne reconnaît pas la réponse du hub. Chaque fenêtre porte son propre numéro (0x20|s, 0x40|s+1, 0x40|s+2), et le champ ack de la réponse reprenait celui de l'en-tête (s). Il reprend désormais le numéro de la dernière fenêtre. `HUB_RES` des put est visible au niveau INFO.

**Résultat :** l'enregistrement d'un réglage sur la télécommande aboutit (validé par l'utilisateur).

**Réglages remontés dans Home Assistant (v0.7.3) :** pour un `put` de Settings, le hub copie la requête JSON (tâche radio) et loop() la transmet par l'événement `esphome.harmonie_reglages` (champ `json`). Il passe par `HomeassistantActionRequest` avec `is_event` et le define `USE_API_HOMEASSISTANT_SERVICES` ajouté par le composant ; un événement `esphome.*` n'exige pas l'option « actions Home Assistant ». L'intégration met à jour `settings` dans sa config (sans BackgroundImage/UserImages) et ne déclenche pas de synchro. Tampons ramenés à HOT_MAX 6 Ko / hotJson 12 Ko : RAM statique ESPHome à 60 %, contre 77 % avec 16 / 32 Ko.

**v0.7.4 :**
- **Valeur d'un réglage.** La télécommande lit et écrit `Values[1]` (harmony.lua getRemoteSettings / updateRemoteSettings) ; `DefaultValue` n'est que la valeur par défaut. L'intégration lisait et écrivait `DefaultValue` : un changement fait sur la télécommande ne pouvait pas remonter. Ceux faits dans HA étaient sans doute ignorés dès que `Values` était rempli. Corrigé dans `lot.vers_config`, `lot.appliquer` et `reglages_recus`, qui accepte maintenant tous les réglages envoyés (sauf BackgroundImage/UserImages).
- **Heure.** En mode hub, la télécommande n'a pas d'écran d'heure : elle choisit un fuseau (`harmony.engine?settimezone`), puis règle son horloge avec la réponse à `harmony.engine?getTime` (`data.utcTime` {year, month, day, hour, min, sec} → `date -u` ; `data.tz` → `/etc/TZ` par un `echo` non cité). Le hub répondait `{}`. Il répond maintenant avec l'heure système (composant `time: platform: homeassistant` ajouté au YAML) et le TZ POSIX, omis s'il contient des caractères risqués pour le shell.

**Fuseau horaire :** la télécommande affichait 10h50 pour 16h50 : la minute était juste, mais le fuseau américain par défaut était resté. ESPHome 2026.11 ne pose plus `TZ` dans l'environnement : il ne garde que la forme analysée (`esphome::time::get_global_tz()`). Le hub reconstruit le texte POSIX avec des noms neutres (`STD-1DST-2,M3.5.0,M10.5.0/3` pour Paris) et l'envoie dans `data.tz`.

**Synchro bloquée à 48 % après la v0.7.4 :** la télécommande reçoit Settings (`HUB_RES get`, 23 trames) puis ne demande plus rien : son traitement de la ressource meurt en silence. Hypothèse : depuis que tous les réglages venus de la télécommande sont acceptés, une valeur structurée (objet ou liste) peut être réécrite sous forme de texte Python. v0.7.5 : seuls les réglages à valeur simple (texte, nombre, booléen) sont lus, remontés et réécrits ; `Values` n'est modifié que s'il existait déjà.

**Synchro figée à 84 % depuis l'envoi du fuseau :** le hub répond bien `{"tz":"STD-1DST-2,M3.5.0,M10.5.0/3","utcTime":{…}}` (journal HUB_HEURE). Après le second `config_success`, le moteur redemande l'heure, puis plus rien : la barre reste à 84 % (attente du broadcast proxy.finished). Avec la v0.7.4 (utcTime seul, donc réponse ignorée par la télécommande), les synchros allaient au bout. Malgré l'`echo > /etc/TZ`, l'écran reste en UTC−5. Le fuseau est coupé par défaut (`HARMONIE_HEURE_FUSEAU 0`) pour confirmer.

**Confirmé :** sans tz, la synchro atteint 100 %. Le tz est donc envoyé seulement hors synchro (aucun setup.sync ni aucune ressource demandée depuis 60 s) : depuis l'écran Fuseau horaire de la télécommande et au démarrage.

**Vraie cause du blocage à 84 % (et à 48 %) :** le fuseau n'y était pour rien (blocage aussi sans tz). Dans la config HA, `settings.UserImages` valait `""`, lu autrefois dans DefaultValue (null). Depuis la v0.7.4, qui écrit Values[0], la ressource Settings partait avec `UserImages: [""]`. Pour chaque valeur, la télécommande demande une image (`UserImageBucketUri .. v`). Celle-là ne part jamais, la liste des images en attente ne se vide pas, et proxy.finished ne vient jamais (84 % = 60 + 2 images sur 3). v0.7.6 : UserImages et BackgroundImage ne sont plus traités comme des réglages simples (le fond passe par cfg.wallpaper) ; Values est de nouveau écrit, même vide (ScreenBrightness).

**Pourquoi le fuseau ne prenait jamais :** au démarrage du moteur, la télécommande (`harmonyengine/main.lua`) n'applique la réponse getTime que si `data.errorCode` vaut 200 (`tonumber`). Sinon elle journalise « unable to get time from hub » et ne touche à rien. Le hub n'envoyait pas errorCode : il l'envoie maintenant (`"200"`). L'écran Fuseau horaire (`setTimeZone.lua`) ne vérifie que le code de la réponse.

**Écran jamais en veille sur le socle :** avant de se suspendre, luadraws (`hops/init.lua`, rappel « suspend ») appelle getEventQueueCount et reste éveillée si `count ~= 0`. En mode hub, la requête part au hub en objet optimisé (octet 5) : le hub répondait `{"code":"0"}`, sans count, donc `nil ~= 0`. Il répond maintenant `{"count":0}`. Au passage, le filtre INFO de HUB_BRUT comparait un caractère de trop : ces lignes n'apparaissaient jamais.

**Icônes et DeviceList renvoyée à chaque synchro (v0.7.8) :**
- La télécommande note ses icônes « _GUID ». Le panneau les lit maintenant, et les renvoie au même format.
- Quand une activité a une image perso (ImageKey, faite avec l'app sur le Mac), celle-ci passe avant l'icône. Changer d'icône dans le panneau efface donc ImageKey. L'image elle-même n'est pas dans le lot, et le panneau se contente de la signaler (badge « perso »).
- L'etag de DeviceList changeait à chaque construction : DeviceAddedDate des appareils HA est daté de l'instant. 218 trames repartaient à chaque synchro, et l'une d'elles a fini en config_failure. DeviceAddedDate est maintenant ignoré dans l'empreinte.

**Images perso d'activité depuis HA (v0.7.9) :** le panneau réduit l'image en 70 × 70 et 40 × 40 PNG, rangés dans `activity.image`. `appliquer` pose `ImageKey = Activity/a<8 hex>.png` et `BaseImageUri`, et ajoute les deux PNG aux ressources (body-type image/png). La clé est courte parce que le hub nomme la ressource d'après le dernier segment de l'URI (23 caractères max, « _small » compris). Le hub passe de 12 à 24 ressources. Les étapes « Allumer » d'une lumière peuvent garder la luminosité précédente : sans brightness_pct, light.turn_on reprend la dernière luminosité.
- Validé le 2026-12-04 au soir : image perso envoyée depuis le panneau et affichée sur la télécommande.

**Fond d'écran choisi dans le panneau (v0.7.10) :** avant, l'image n'était jamais envoyée. Seul le changement de clé vers une image déjà présente sur la télécommande fonctionnait. Maintenant, `appliquer` donne au fond la clé `f<8 hex>.png` et met `UserImages = [clé]` et `BackgroundImage = clé`. Le hub sert les deux PNG sous UserImageBucketUri : 240 × 320, et `_small` en 60 × 80. UserImages ne garde que l'image servie, car une valeur sans image fige la synchro (voir le blocage à 84 %).

## Infrarouge : premier code accepté (2026-12-04 au soir)

- Banc (Tools/ESP32Controller) par USB, LED IR sur GPIO26 via une résistance de 220 Ω, sans transistor : la télé Sony s'allume.
  - Le premier montage, avec un transistor NPN et une LED visible en parallèle de la LED IR, n'émettait rien.
  - En parallèle, la LED IR (environ 1,2 V) prend tout le courant ; le montage est à refaire pour gagner de la portée.
- Code PowerOn de la Sony TV pris dans le lot : `KeyCode "G:Sony 12 Bit:()(0x750)():3"`, `ProtocolId` 1.
- ProtocolList Id 1 : porteuse 40 kHz, en-tête marque 2400 µs.
  - Chaque bit : espace 600 µs, puis marque de 600 µs (0) ou 1200 µs (1).
  - Les bits sont émis dans l'ordre du KeyCode, bit de poids fort d'abord.
  - Trame de 45 ms (TotalLength), répétée (le `:3` du KeyCode).
- Commande série du banc : `IR_SEND_RAW,40,<durées>`.
- Reste à faire : décoder les KeyCode et la ProtocolList dans le hub ESPHome (remote_transmitter, GPIO26), puis émettre l'IR au démarrage des activités.

**Activités IR jouées par Home Assistant (v0.8.0) :**
- En mode hub (prefMgr.mode 3), la télécommande n'émet pas l'IR d'une activité. Elle envoie `harmony.activityengine?runactivity` (rule start / end) au hub, qui doit tout faire, comme le hub Logitech. Vu le 2026-12-04 : la télé ne s'allumait pas.
- L'irsender de la télécommande (`/rf/hot/1/ir/ir_send`) ne sert qu'aux appareils pilotés directement. Il n'a jamais été vu dans nos captures.
- `ir.py` reconstruit chaque séquence à partir du lot appliqué :
  - extinction des appareils qui ne servent plus ;
  - PowerOn, ou PowerToggle pour l'ampli, dans l'ordre PowerOnOrder ;
  - attente du PowerOnDelay, puis entrées (SelectedInput → InputFeature.Inputs) ;
  - les IRDelayAction sont respectées.
- Les touches physiques suivent l'ActivityButtonMap ; les touches d'écran d'un appareil passent par `touche()`.
- Signal : `KeyCode` « G:<proto>:(début)(répété)(fin):n » + ProtocolList, envoyé au hub par l'action ESPHome `ir_brut` (khz, durees int[]).
- Les appareils allumés sont supposés connus par HA : au démarrage, rien n'est supposé allumé. Avec un appareil à bascule (ampli PowerToggle), un mauvais état inverse l'allumage.
- v0.8.1 : un appui sur OK de l'Apple TV ouvrait l'édition de l'écran d'accueil. Le code était envoyé avec ses 3 trames « Repeat » (NEC, touche maintenue), donc compris comme un appui long. Un groupe répété composé uniquement de « Repeat » n'est plus envoyé pour un appui. Le codage est confirmé : Cambridge 0x881EC57F inversé = 0x77E13A80, le OK Apple.
- v0.8.2 : quand l'intégration Apple TV de HA est installée (entité remote de la plateforme apple_tv), l'Apple TV passe par le réseau.
  - Touches : `remote.send_command` (up / select / menu…).
  - Allumage et extinction : `remote.turn_on` / `turn_off`.
  - L'IR reste pour la télé et l'ampli.
  - Les touches ne prennent plus le verrou des séquences d'activité : avant, elles attendaient jusqu'à 6 s pendant un lancement. Elles n'attendent plus la fin de l'émission non plus.
- v0.8.3 : dans l'intégration Apple TV de HA, `remote.turn_on` / `turn_off` connectent ou déconnectent l'intégration, ils n'allument pas l'Apple TV. Notre `turn_off` à la fin d'une activité la déconnectait (media_player et capteurs indisponibles). L'allumage et la veille passent maintenant par `media_player.turn_on` / `turn_off`, avec `remote.turn_on` avant l'allumage pour s'assurer de la connexion.
- v0.8.4 : appui long sur l'Apple TV (réseau). Dans nos captures, la télécommande n'envoie que l'appui (octet 0 = 00) et le relâché (02) des touches physiques, jamais « maintenu » (01).
  - Touches concernées : OK, Menu, Accueil, Lecture, Pause.
  - La commande part au relâché, ou en version longue si la touche est encore enfoncée au bout de 0,6 s.
  - Version longue : ButtonLongPressAction de l'ActivityButtonMap (Menu → Accueil), sinon `send_command` avec `hold_secs: 1`.
  - Contrepartie : ces touches attendent le relâché, soit la durée de l'appui.
- v0.8.5 : en v0.8.4, plus aucun appui bref ne fonctionnait. Le hub ne publiait jamais les relâchés (filtre de harmony_on_brut), donc chaque appui devenait un appui long.
  - Hub : le relâché d'une touche physique (sans indexInMenu, bit 0x02 de l'octet 1) est maintenant publié.
  - HA : l'appui long n'est appliqué qu'après avoir vu au moins un relâché. Avec un hub ancien, l'appui bref part dès l'appui.
- v0.8.6 : répétition des touches maintenues.
  - Constat (2026-12-06, 13:46) : sur un appui long de la flèche droite, le hub ne publie que l'appui (00…06) et le relâché (02610600…), à 2,8 s d'écart. Les trames « maintenu » (type 01) restent filtrées dans le hub.
  - HA : pour les flèches, le volume et les chaînes, la commande part à l'appui, puis se répète toutes les 0,15 s après 0,5 s, jusqu'au relâché. Arrêt forcé au bout de 15 s si le relâché se perd. Actif seulement après avoir reçu au moins un relâché.
  - Test : Tools/Lot/test_integration.py (test_touche_maintenue_repetee_jusqu_au_relache).
- v0.9.0 : gestes sur les touches physiques (custom_components/harmonie/gestes.py), décidés par HA à partir des instants d'appui et de relâché.
  - Gestes : appui bref, long (0,6 s), maintenu (répétition), double et triple clic (fenêtre de 0,3 s, à activer touche par touche).
  - Panneau : section « Touches physiques » de chaque activité. Par touche : action brève, longue, double et triple (commande d'un appareil, ou « événement seulement »).
  - Ces réglages ne touchent pas au lot : pas de synchro, l'indicateur « non envoyé » n'est pas levé.
  - Événement harmonie_geste {touche, clics, long, activite_id, activite} pour les automatisations.
  - Sans réglage, la touche garde le comportement par défaut de la v0.8.6 (appui long de l'Apple TV, répétition des flèches et du volume).
  - Tant qu'aucun relâché n'a été reçu (hub ancien), c'est l'ancien chemin qui s'applique : l'appui part dès l'appui.
- v0.9.1 : touches d'écran, séquence d'allumage modifiable, applis de l'Apple TV.
  - Touches d'écran des activités venues de Harmony :
    - Elles ne faisaient rien en mode hub. La télécommande envoie indexInMenu sans deviceId, et HA ne cherchait que dans les activités qu'il avait créées.
    - Elles sont maintenant retrouvées dans la carte ActivityButtonMap du lot (SoftRemoteButton, MenuItem.IndexInMenu) : ir.bouton_ecran.
  - Écran choisi dans le panneau : liste « screen » de l'activité (libellé, appareil, commande).
    - Écrit à la synchro dans la carte de l'activité : ses SoftRemoteButton sont remplacés, les touches physiques restent.
    - Si la commande n'existe pas sur l'appareil (« App : … »), la carte garde une vraie commande de l'appareil. HA joue celle du panneau, retrouvée par son indexInMenu.
    - Sans « screen », la carte du lot n'est pas modifiée (test d'aller-retour).
  - Séquence personnalisée : dès qu'une étape de l'activité vise un appareil du lot, HA joue les étapes du panneau au lieu des rôles du lot (ir.sequence_perso).
    - D'abord les extinctions : appareils HA de l'activité quittée, et appareils du lot allumés qui ne figurent pas dans la séquence.
    - Commandes possibles : Allumer, Éteindre, « Entrée : X », « App : X » ou une commande IR, avec une attente (« delay », en ms) après chaque étape.
    - « Allumer » est sauté, sans attente, si l'appareil est déjà allumé.
    - Le lot n'est pas modifié : aucune synchro nécessaire pour la séquence.
  - Applis de l'Apple TV : la commande « App : <nom> » appelle media_player.select_source. La liste vient de source_list.
    - Utilisable dans une séquence, sur une touche d'écran ou sur une touche physique.
  - Nouveau websocket harmonie/infos_lot, en lecture seule : séquence et écran de chaque activité du lot, entrées des appareils, applis de l'Apple TV.
- v0.9.2 : mise en page du panneau.
  - Séquence, touches d'écran et touches physiques sont présentées en grilles : libellé, appareil, commande, boutons.
  - Corrigé : la classe .kc existait déjà (max-width 150 px), et la règle .favs li centrait le contenu. Les nouvelles sections utilisent .bloc / .lst / .grow / .kg.
  - Vérifié sur un aperçu Chrome sans interface, avec un faux `hass`.
- v0.9.3 : icône des touches d'écran.
  - La télécommande choisit l'icône d'après ButtonAction.FunctionId- : 195 = Home (maison), 208 = Netflix, 211 = Apps, 244 = Movie…
    - ButtonImageKey, ButtonImagePath et ImageId sont toujours null dans le lot réel (sauvegardes/lot-vrai-avant-test-20261204.json).
  - Les touches créées copiaient le FunctionId- 195 du modèle : toutes avaient la maison (photo du 2026-12-06).
  - Touches d'écran d'activité : FunctionId- = celui de la commande dans le lot, sinon null (texte seul), ou celui choisi dans le panneau (« icon », 0 = aucune).
  - Touches d'écran des appareils HA : FunctionId- = null.
  - infos_lot donne la liste des icônes possibles (FunctionId- → commande).
- v0.9.4 : synchro de la télécommande lancée depuis HA.
  - L'ancien bouton « Synchroniser » du panneau devient « Charger dans le hub ». Il ne fait que générer les ressources et les charger dans le hub (inchangé).
  - Nouveau bouton « Synchroniser » : websocket harmonie/synchro_telecommande → action ESPHome `synchroniser_telecommande` (reflash nécessaire).
  - Le hub envoie deux notifications `connect.stateDigest?notify` (type 10, JSON brut), comme le hub d'origine quand l'appli mobile lance une synchro :
    - d'abord syncStatus 1, puis syncStatus 0 deux secondes plus tard ;
    - d = {"result": "<JSON>"} avec syncStatus, isSetupComplete true, sleepTimerId -1, activityId, activityStatus.
  - Côté télécommande (luadraws/appscommon/harmony.lua) : resyncNotifyCallback → handleSyncStatus.
    - Avec l'état local 0 et 1 annoncé, elle passe à 1 et affiche « synchro en cours ».
    - Avec l'état local 1 et 0 annoncé, elle lance resync("manual"), la même synchro que depuis son menu. Le code 304 du statedigest est accepté en manuel (hops/resync.lua, checkStateVersion).
    - La notification est ignorée si la télécommande est sur USB (usbDisconnected faux) ou hors mode hub.
  - Le code de service des ressources et le statedigest ne changent pas. Seule nouveauté : un émetteur spontané, appelé dans hotNotifAvancer quand la sortie radio est libre.
  - **À vérifier sur le matériel** : écran de synchro, puis config_success.
- v0.9.4 vérifiée sur le matériel le 2026-12-06 : le bouton « Synchroniser » lance bien la synchro de la télécommande.
- v0.9.5 : choix complet des icônes des touches d'écran.
  - La télécommande dessine l'icône d'une touche d'écran avec `appscommon/asset/commands/<FunctionId->.png`. Sans fichier, la touche n'a que du texte (hops/style.lua, newCommandButton).
  - Il y a 107 pictogrammes intégrés : flèches, lecture, couleurs, PlayStation, Xbox, maison, réglages, musique, film, télé, etc.
  - ButtonImagePath ne sert à rien : le firmware teste `type(x) == string` contre la table `string`, ce qui est toujours faux. **Pas d'image personnalisée possible pour une touche d'écran.**
    - C'est différent des icônes d'activité, qui passent par ImageKey : PNG intégrés ou images téléchargées.
  - ir.ICONES_TELECOMMANDE : FunctionId- → nom français. Le panneau propose ces 107 pictogrammes, puis les FunctionId- du lot qui n'ont pas de pictogramme dans ce firmware (par exemple 208, 211, 244), marqués comme incertains.
- v0.9.5 vérifiée (icône choisie affichée sur la télécommande).
- v0.9.6 : choix de l'icône en images dans le panneau.
  - Les 107 PNG de luadraws/appscommon/asset/commands sont copiés dans custom_components/harmonie/frontend/commandes/ et servis par /harmonie_static/commandes/<id>.png.
  - Un clic sur l'icône d'une touche d'écran ouvre une grille sur fond sombre, comme la télécommande. On y trouve Auto, Aucune, les 107 pictogrammes (nom au survol), puis les FunctionId- du lot sans pictogramme connu.
- v0.9.7 : la grille ne montre plus les numéros du lot sans pictogramme (Netflix 208, YouTube 213, Apps 211…). La télécommande n'affiche que du texte pour ces numéros, comme « Aucune ».
  - Piste pour de vrais logos (non testée) : newCommandButton construit le chemin `"appscommon/asset/commands/" .. tostring(FunctionId-) .. ".png"`.
    - Un FunctionId- en chaîne (« ../../../../../data/resources/x ») viserait un PNG stocké par la télécommande.
    - Il faudrait aussi qu'elle télécharge ce PNG. Images d'activité : ImageKey + BaseImageUri, demandées au hub via addToResourceRequests.
    - Risque : le hal ou la synchro peuvent refuser un FunctionId- non entier. À tester sur un lot de secours.
- v0.9.8 (ESSAI) : logos perso sur les touches d'écran.
  - Transport : Settings.UserImages, comme un fond d'écran perso (validé en v0.7.10).
    - La télécommande demande UserImageBucketUri + `l<8 hex>.png`, puis `_small.png` (même PNG).
    - Elle range le fichier sous <données>/resources/l<hex>.png (getUserSelectedBackgroundImage).
  - Affichage : FunctionId- = `../../../../../../../../data/resources/l<hex>` (chaîne).
    - newCommandButton ajoute « .png » et ouvre `appscommon/asset/commands/<FunctionId->.png`, donc le fichier téléchargé.
    - FunctionId- n'est lu que par le Lua de l'interface, qui y met lui-même des chaînes (gesturepad.lua : "seq…").
  - Limites :
    - UserImages.MaxCount = 5 dans le lot réel, et le fond en occupe 1 : 4 logos au plus.
    - Au-delà de cette limite, la touche n'affiche que son texte.
    - Les logos apparaissent aussi dans la liste des fonds d'écran perso.
  - Hub : HARMONIE_RES_MAX 24 → 48 (RAM 63 %). HA : hubpush.MAX_RESSOURCES 12 → 48. **Reflash nécessaire.**
  - Panneau : « Image… » (PNG 30 × 30 aux coins arrondis) ou « Logo officiel (App Store) ».
    - Pour l'App Store, websocket harmonie/logo_app : recherche publique itunes.apple.com/search avec le seul nom de l'appli. Les images sont rapatriées par HA (CORS).
  - **À vérifier sur le matériel** : synchro complète (pas de blocage à 84 %), logo affiché sur la touche. Lot de secours : sauvegardes/lot-vrai-avant-test-20261204.json.
- v0.9.8 vérifiée sur le matériel le 2026-12-06 : un logo perso s'affiche sur une touche d'écran, et la synchro va jusqu'au bout.
- v0.9.9 (ESSAI) : page Favoris remplie d'applis de l'Apple TV.
  - Les favoris appartiennent à l'APPAREIL de chaînes (ContentProfileKey), pas à l'activité (favoritesmanager.lua). Il y a donc une seule liste, cfg.favoris, et chaque activité choisit de l'afficher (fav 1) ou d'ouvrir dessus (fav 2, StartScreen « Favorites »).
  - Le lot réel n'a aucune ressource de favoris : lot._poser_favoris les crée.
    - Activité : IsTuningDefault, et le rôle de l'Apple TV passe en ChannelChangingActivityRole. Le rôle d'origine était ControlsAppleTVActivityRole, que l'interface ne lit nulle part.
    - ContentUser : uri `content://1.0/user;<Context.HouseholdUserProfileUri>`, nom du hub « default ».
      - Contenu : preferences[<clé>][{GUID}].stations. Un serviceId {GUID} veut dire « antenne » : pas de catalogue CS_, pas d'image de station du fournisseur.
    - CD_<clé> : uri `content://1.0/device;<DeviceProfileUri>` (luaworks lit la clé dans « /<n>- »).
      - Contenu : dialPositions {station, number « 1… », name, image « f0.png », added true}.
    - Images : `content-image://1.0/image/f0.png;maxX=54;maxY=54` (submitCustomStationImageRequest). Le hub nomme la ressource « f0.png;maxX=54;maxY=54 » (22 caractères).
      - resource_core reconnaît maintenant aussi « .png; » comme image (PNG brut après le JSON).
      - Lecture côté télécommande : getResource("StationImage", {imageId = "f0.png"}), qui ouvre resources/f0.png.
    - Chaîne de synchro (harmony.lua) : submitContentUserRequest → handleContentUserResource → submitContentDeviceRequest → (CS_ sauté pour un {GUID}) → submitImageRequest → submitUserSelectedImageRequest.
  - Appui sur un favori : la télécommande envoie `harmony.engine?changeChannel {channel: "<n>"}` (changeChannel).
    - Le hub répond errorCode 200 et transmet à HA une forme courte, `{"cmd":…,"data":{"channel":"n"}}`.
    - HA (activites.touche) appelle favori_numero, puis joue la commande du favori (« App : X » → select_source).
  - Panneau, section « Page Favoris (applis) » : on ajoute une appli de l'Apple TV, et son logo est cherché sur l'App Store (54 × 54).
  - **Reflash nécessaire. À vérifier** : la synchro aboutit, la page Favoris apparaît avec ses logos, et un appui lance l'appli.
    - Si la synchro bloque : remettre « Page Favoris : Non » sur les activités, recharger puis resynchroniser.
- v0.9.10 : les favoris ont leur propre onglet « Favoris » dans le panneau.
  - On y trouve la liste (image, nom affiché, appareil, action), « Ajouter une appli de l'Apple TV… », « Ajouter un favori perso » et le choix des activités qui montrent la page.
  - La page d'une activité ne garde que le choix « Page Favoris » et un lien vers l'onglet.
  - Favori perso : un nom et une image libres, et n'importe quelle action. Pour une appli, l'action est « App : <nom> », qui doit être le nom exact dans la liste des sources de l'Apple TV.
- v0.9.11 : favoris absents de la télécommande (2026-12-06). La config contenait 2 favoris, mais aucune activité n'avait « fav ». Or sans activité choisie, lot._poser_favoris ne crée rien.
  - Le choix des activités était en bas de l'onglet et valait « Pas de page Favoris » par défaut. Il passe maintenant en tête (étape 1), avec un avertissement tant qu'aucune activité ne montre la page.
- v0.9.11 vérifiée sur le matériel le 2026-12-06 : les favoris d'applis s'affichent sur la télécommande, avec leurs logos.
- v0.9.12 : la page d'une activité n'a plus de section favoris (ni « Page Favoris », ni « Chaînes favorites ») : tout se règle dans l'onglet Favoris. Les données (a.favorites, a.fav) ne changent pas.
- v0.9.12 vérifiée le 2026-12-06 : un appui sur un favori lance bien l'appli sur l'Apple TV.
- v0.9.13 : l'onglet Boutons est retiré du panneau, mais ses données restent dans la config. L'ordre des onglets se change par glisser-déposer. Il est gardé dans le localStorage du navigateur (« harmonie-onglets »), donc il faut le refaire sur chaque appareil.
- v0.9.13 vérifiée le 2026-12-06 : le glisser-déposer des onglets marche.
- v0.9.14 : les logos des touches d'écran (YouTube, Canal +) apparaissaient dans le menu Fonds d'écran de la télécommande, parce qu'ils sont livrés par UserImages.
  - Le menu (juniper/settings/background.lua) liste les fichiers `X_small.png` de resources/ dont `X.png` figure dans UserImages.Values.
  - Le proxy (luaworks proxy/sync.lua, bytecode) nomme le fichier téléchargé par `.*/(.*).png`.
  - Correctif : la valeur devient `l<hex>.png?logo`. Fichier toujours l<hex>.png, nom de ressource du hub inchangé (coupé au « ? »), mais plus de correspondance dans le menu.
  - Écarté : ne pas servir _small, car un 404 arrête la synchro.
  - À vérifier sur le matériel : la synchro se termine, les logos restent sur les touches, et le menu Fonds d'écran ne les montre plus.
- v0.9.14 sans effet sur le matériel (2026-12-06). La photo du menu Fonds d'écran (télécommande juniper) montre le logo YouTube, mais pas Canal +.
  - Hypothèse : le Settings de la télécommande est figé. Si elle fait un `put` de Settings, le hub recopie son etag (resource_core.h, distantPlusRecent). Le `get` suivant répond alors 304, et la version de HA n'arrive plus.
  - À confirmer : la touche Canal + a-t-elle son logo ?
- v0.9.15 : compteur de logos de touches dans le panneau (« 2 / 4 utilisés »), calculé par lot.places_logos : MaxCount moins les valeurs UserImages qui ne sont pas des logos.
- v0.9.14 confirmée le 2026-12-06 : les logos ont disparu du menu Fonds d'écran, et la touche Canal + garde son logo. L'hypothèse d'un Settings figé est donc écartée : il fallait sans doute une synchro de plus.
- v0.9.16 : jauge « Hub : n / 48 » dans l'en-tête du panneau, calculée par lot.occupation via a_servir. Elle passe à l'orange à 70 % et au rouge à 90 %, et son infobulle donne la taille en Ko.
  - La télécommande ne publie pas sa mémoire libre : seul /proc/meminfo est lu, pour le menu debug et softwareupdate, et rien n'est envoyé au hub. La jauge montre donc la vraie limite, la table HARMONIE_RES_MAX du hub.
- v0.9.17 : partage des images.
  - Un même logo sur plusieurs touches d'écran était déjà dédoublonné (_logos, par contenu). Le panneau propose maintenant « Déjà utilisés (gratuits) » pour reprendre un logo existant à l'identique.
  - Favoris : une même image sur plusieurs favoris ne fait plus qu'un fichier fN.png. La télécommande dédoublonne déjà ses demandes par URI (addToResourceRequests).
  - Pas de partage entre favori (54 px, content-image) et touche (30 px, UserImages) : tailles et canaux différents.
  - Piste non faite : le hub pourrait servir l<hex>.png pour l<hex>_small.png. Un logo prendrait 1 ressource au lieu de 2, mais il faut reflasher et cela touche le service des ressources.
- v0.9.18 (reflash du hub nécessaire) : deux ajouts.
  - **Bouton Aide** (juniper/help.lua).
    - La télécommande envoie `harmony.engine?helpDiscretes`. Le hub répond 200 et transmet `{"cmd":"harmony.engine?helpDiscretes"}` à HA.
    - HA rejoue les étapes HA de l'activité, puis ir.sequence_aide : allumage discret seulement (pas de bascule), délai, entrées. Il appelle ensuite l'action ESPHome `aide_terminee`.
    - Le hub émet alors la notification `harmony.engine?helpDiscretes` (errorCode 200, result `activityId=…`), ou d'office après 20 s. Sans elle, l'écran d'Aide reste bloqué.
    - Questions appareil par appareil : `helpSync {deviceId, state Power|Input, value}` → ir.sequence_aide_appareil (bascule permise).
  - **Modifications faites sur la télécommande.**
    - harmony_on_put transmet Settings et ActivityList (tampon de 12 Ko), et les petites ressources de favoris (2 × 2 Ko), dans l'événement esphome.harmonie_reglages avec « nom ». DeviceList et MapList (65 à 80 Ko : délais, ports, gestes) ne tiennent pas et sont seulement signalées.
    - HA compare avec ce qu'il avait envoyé (appliquer), via lot.integrer_activites : l'ordre et la page Favoris vont dans la config ; l'entrée, l'écran de démarrage et l'image intégrée vont dans le lot de base, enregistré.
    - lot.integrer_favoris : ordre et retraits (ContentUser), noms (ContentDevice).
  - RAM du hub : 65,6 %. Rien de vérifié sur le matériel.
- v0.9.18 vérifiée le 2026-12-06 : le bouton Aide fonctionne (codes rejoués, questions affichées).
- v0.9.19 (reflash) : RAM statique du hub de 65,6 % à 50,5 % (−27 Ko).
  - Un seul décompresseur tinfl (hotDec, 11 Ko), partagé par hotTraiterObjet et hotAppareilsActivite : même tâche radio, usages successifs.
  - Les modifications venues de la télécommande (put) sont copiées dans le tas à la réception et libérées après l'envoi à HA (3 places), au lieu de 16 Ko statiques.
  - Capteurs ESPHome debug ajoutés : « Mémoire libre » et « Plus grand bloc libre ». C'est la mesure qui décidera du Bluetooth.
  - À vérifier : un changement de réglage sur la télécommande remonte toujours dans HA.

## 2026-12-06 — v0.9.20 : Bluetooth vers les consoles, sur le hub lui-même

- Demande : PS4, Wii, Switch (pas le PC), sur le même ESP32 que le hub.
- Option `bluetooth: true` sous `harmony_hub` : active le Bluetooth classique d'ESP-IDF 5.5.6
  (BR/EDR seul, HID device, SSP, coexistence Wi-Fi). Sans l'option, rien ne change dans le firmware.
- `bt_console.h` : le hub se présente comme un clavier HID « Harmonie » (rapport 1 clavier,
  rapport 2 touches média). Actions ESPHome `bt_appairer(secondes)`, `bt_touche(touche, duree_ms)`,
  `bt_oublier`. Capteur « Console Bluetooth connectée ». Démarrage du Bluetooth 8 s après le boot.
  Reconnexion automatique à la console déjà appairée (cable virtuel).
- `btInUse()` dans `bt_console.cpp` (sinon le cœur Arduino libère la mémoire du contrôleur ;
  dans le .h il était défini deux fois → erreur d'édition de liens).
- Compilation : Flash 67 % (1,23 Mo / 1,8 Mo, OTA possible) ; DRAM statique 89 % (le contrôleur
  BT réserve sa zone). À vérifier sur le matériel : capteurs Mémoire libre / Plus grand bloc libre.
- HA : services `harmonie.bt_touche`, `harmonie.bt_appairer`, `harmonie.bt_oublier` (relais vers
  les actions `*_bt_*`). Commandes d'appareil `bt:<touche>` → `harmonie.bt_touche`.
- Panneau : « Ajouter un appareil » → onglet « Console Bluetooth » (PS4 ; Switch et Wii plus tard).
- Risques à surveiller : le Bluetooth saute sur toute la bande 2,4 GHz comme le nRF24 — vérifier
  que la synchro radio et les touches de la télécommande restent fiables avec une console connectée.
- Suite : Switch (manette Pro émulée), Wii (Wiimote, L2CAP brut).

### v0.9.21 — premier essai sur le matériel (2026-12-06 soir)

- PS4 : le hub apparaît **sans nom**, puis « ce périphérique Bluetooth n'est pas pris en charge ».
- IR : plus aucun appareil ne réagit avec le Bluetooth actif. HA envoie bien (aucune erreur ;
  « Code IR introuvable … Power » existait déjà avant). Mémoire OK : 141 Ko libres, bloc 110 Ko.
- Hypothèse IR : `rmt_symbols` 64 par défaut → l'émetteur recharge la mémoire RMT par
  interruption pendant l'envoi ; les interruptions du contrôleur Bluetooth la retardent →
  signal déformé. Correctif : `rmt_symbols: 256` (le signal entier tient dans la RMT).
- PS4 : capteur « Bluetooth (journal) » (liaison, PIN/SSP, appairage, ouverture HID, protocole)
  pour voir où ça casse ; nom et classe (clavier) réécrits après l'enregistrement HID.

### v0.9.22 — vraies causes (2026-12-06, 21h30)

- Bluetooth jamais démarré : log `controleur : ESP_ERR_INVALID_STATE`. `btInUse()` dans
  bt_console.cpp n'était pas lié (objet d'archive jamais référencé) → la version faible
  d'Arduino restait, et initArduino libérait la mémoire du Bluetooth classique. Correctif :
  `btClassicInUse()` définie dans harmony_hub.cpp (vérifié dans le .map : c'est elle qui est gardée).
  Le « périphérique sans nom » vu par la PS4 n'était donc pas le hub.
- IR : sans lien avec le Bluetooth. Journal HA : dernier `harmony_hub_ir_brut` à 18h40 ; depuis,
  « Regarder Apple TV » a une séquence personnalisée de 3 étapes « Power » (Apple TV, ampli, TV) —
  commande absente de ces appareils → « Code IR introuvable », et la séquence de la télécommande
  n'est plus jouée. Origine probable : `migrate()` du panneau, qui crée des étapes « Power » pour
  une activité sans `steps`. Correctifs : migrate met « Allumer » pour un appareil du lot ;
  sequence_perso traite « Power » absent comme « Allumer ». `rmt_symbols: 256` reste (sans effet nuisible).

### v0.9.23 — entrées des appareils choisies dans HA (2026-12-06, 21h45)

- Après v0.9.22 : l'IR repart (21 `ir_brut` entre 21h33 et 21h39), mais l'activité « Regarder
  Apple TV » garde sa séquence perso de 3 « Power » → 3 allumages, aucune entrée : l'ampli ne
  passe pas sur SAT/CATV. La séquence du lot contient bien TV → HDMI 3/ARC, ampli → SAT/CATV.
- Nouveau : section « Entrées » sur la page d'une activité. Activité du lot (séquence de la
  télécommande) : `inputs` {appareil: nom} → SelectedInput du rôle (`{ChannelNumber, Id-, Name}`,
  Id- = « Id » de l'entrée dans InputFeature), donc télécommande, séquence HA et Aide.
  Séquence perso : l'étape « Entrée : … » de l'appareil est créée / changée / retirée.
- Entrée changée sur la télécommande (ActivityList) : `inputs` suit, pour ne pas l'écraser.

## 2026-12-06, 22h — v0.9.24 : retour à v0.9.19 (avant le Bluetooth)

- Demande : « ça ne va pas du tout, on revient à la version avant ». Code (intégration, panneau,
  composant ESPHome, tests) remis à l'identique de v0.9.19 ; seul ajout gardé : `refresh: 0s`
  dans le YAML (le cache d'un jour d'ESPHome avait fait flasher d'anciennes versions).
- Abandonné avec le retour : Bluetooth (v0.9.20-22), « Power » absent → allumer (v0.9.22),
  sélecteur d'entrées (v0.9.23). Reste dans l'historique git si on y revient.
- Données HA : l'activité « Regarder Apple TV » garde ses 3 étapes « Power » (séquence perso
  sans code) → à remettre sur « la séquence de la télécommande » dans le panneau.
- YAML du hub : retirer `bluetooth: true` et les actions bt_* (le composant v0.9.19 refuse la clé).

## 2026-12-06, 22h20 — v0.9.25 : retour à v0.9.17 (avant l'Aide)

- Après le retour à v0.9.19 : la télécommande affiche « Hub injoignable ». Hub sur le Wi-Fi,
  radio démarrée (état « lié », canal 65), mais rien reçu de la télécommande. Redémarrage de la
  télécommande (Off 15 s) sans effet. « Réappairer » pressé depuis HA à 22h17 : le hub a
  redémarré et « Télécommande connectée » est passé à on quelques secondes, puis toujours
  « Hub injoignable » sur la télécommande, même après redémarrage du hub par l'utilisateur.
- Avant ces essais, le hub était resté ~15 min en boucle de plantages puis en mode sans échec
  d'ESPHome (firmware Bluetooth v0.9.22-23 qui démarrait vraiment le Bluetooth).
- Demande : revenir avant l'Aide. Code remis à l'identique de v0.9.17 ; YAML : refresh 0s.
  Retirer l'action `aide_terminee` du YAML (la méthode n'existe plus).

## 2026-12-07 — v0.9.26 : réappairage et liaison qui ne se bloquent plus

- Constat : la télécommande ne trouve plus le hub depuis l'épisode Bluetooth, même hub et
  télécommande redémarrés. Trois manques dans la liaison, corrigés ici (non encore vérifiés sur
  le matériel) :
- **Demande d'appairage ignorée en silence.** Une fois lié, `hpRecevoir` sortait tout de suite
  et `hotRecevoir` rejetait le pipe 0 : un REQ1 de la télécommande (adresse commune
  BB0ADCA575) était accusé par la radio mais sans réponse ni trace. Il est maintenant signalé
  au niveau INFO (`HUBPAIR_DEMANDE`, une fois par 5 s).
- **Bouton « Mode appairage »** (ex-« Réappairer la télécommande », même clé `repair`) : ouvre
  l'appairage 60 s (prolongé de 15 s si un appairage est en cours) **sans effacer** la liaison
  mémorisée ; sans appairage, la liaison précédente est reprise. Avant, le bouton effaçait la
  mémoire et laissait le hub en appairage sans limite. Journal INFO : `HUBPAIR_FENETRE`,
  `HUBPAIR_APPAIRE`, `HUBPAIR_CANAL_FIXE`, `HUBLINK_*`. Session HOT remise à zéro (sortie longue,
  objet entrant, file d'ACK) à l'ouverture et à la fermeture.
- **Réponse longue jamais abandonnée.** `HotOutbox` renvoyait la même fenêtre sans limite ;
  l'émission restant active, toute autre ressource était refusée jusqu'au redémarrage. Abandon
  après 20 renvois consécutifs sans accusé valide (≥ 6 s), journal `HOT_ERREUR`. Test hôte :
  `esphome/tests/test_outbox.cpp` (en CI).
- **Canal 65 enregistré d'office.** Sans liaison mémorisée, `startHubLink(nullptr)` enregistrait
  le canal 65 avant d'avoir entendu la télécommande ; au redémarrage suivant, le hub y restait
  sans balayer. Le canal n'est plus enregistré qu'à la première trame reçue.
- Procédure : bouton « Mode appairage » dans HA, puis lancer l'appairage sur la télécommande
  dans les 60 s.

## 2026-12-07 — v0.9.27 : voyant de la télécommande, bouton d'appairage dans le panneau

- Capteur ESPHome « État de la télécommande » (`sensor.<hub>_etat_de_la_telecommande`) :
  `détectée` (trame reçue depuis moins de 5 min), `absente` (5 min à 1 h, ou rien reçu depuis le
  démarrage du hub), `perdue` (plus d'1 h). Publié seulement quand il change.
- Panneau : voyant vert / orange / rouge (gris si le hub est injoignable ou pas reflashé) dans
  l'en-tête, mis à jour sans redessiner la page ; bouton « Mode appairage » qui appuie sur
  `button.<hub>_mode_appairage`.
- À vérifier sur le matériel : si la télécommande se tait en veille, le voyant passera à l'orange
  après 5 min sans qu'il y ait de problème.
- Releases : workflow `release.yml`, une release GitHub (non pré-version) par tag `v*`, pour
  que HACS propose la mise à jour. Le tag doit égaler la version de `manifest.json`.

## 2026-12-07 — v0.9.28 : dernière touche rejouée à chaque reconnexion de l'API

- Constat (historique HA) : la connexion API entre HA et le hub tombe toutes les ~95 s depuis au
  moins le 2026-12-06 13h (710 coupures en 19 h), rétablie en 0,2 à 1,3 s : ce ne sont pas des
  redémarrages de l'ESP32. 95 s correspond au délai de garde de HA (pas de réponse aux pings
  pendant 90 s). Cause non trouvée ; à chercher dans le journal du hub. Avertissements HA la nuit :
  « Timeout waiting for DeviceCapabilitiesResponse after 10.0s ».
- Effet de bord corrigé : à chaque reconnexion, HA reçoit de nouveau la dernière valeur de
  « Commande reçue » (indisponible → même valeur) et l'intégration rejouait la dernière touche.
  Elle est maintenant ignorée (test `test_reconnexion_du_hub_ne_rejoue_pas_la_touche`).
- Workflow release.yml : crée lui-même le tag v<version> et la release (non pré-version) au
  push sur main quand la version de manifest.json n'a pas encore de release.

## 2026-12-07 — v0.9.29 : le projet s'appelle Harmonie

- Harmonie = ce projet ; Harmony = produits Logitech (télécommande, hub d'origine, Harmony
  Desktop, myharmony.com, protocole `harmony.*`), qui gardent leur nom.
- Noms visibles : « Hub Harmonie » (ESPHome, `friendly_name`), intégration et panneau HA
  « Harmonie » (l'entrée HA existante est renommée au démarrage), « Harmonie natif »
  (ex-Harmony Native), « Harmonie indé » (ex-Harmony Full), archives `Harmonie-natif.zip` et
  `Harmonie-inde.zip` de la release « dernier ».
- Identifiants gardés pour ne pas casser l'existant : composant `harmony_hub`, hôte
  `harmony-hub`, dossiers de données et journaux `HarmonyFull` / `HarmonyNative`, identifiants
  d'application, variables `HARMONY_*`.

## 2026-12-07 — v0.9.30 : identifiants techniques au nom d'Harmonie

- Composant ESPHome `harmonie_hub` (classe `HarmonieHub`, défines `HARMONIE_CE_PIN`…), hôte
  `harmonie-hub`, YAML `esphome/harmonie-hub.yaml`. Un composant `harmony_hub` réduit à un message
  explique la migration à qui compile encore l'ancien YAML. Premier flash : `use_address:` de
  l'ancien nom d'hôte.
- Applications Mac : `apps/shared/Harmonie.swift` déplace au premier lancement les données
  (HarmonyFull → HarmonieInde, HarmonyNative → HarmonieNatif), journaux, préférences et données
  WebKit ; identifiants `com.local.harmonieinde` / `com.local.harmonienatif`, exécutables
  `HarmonieInde` / `HarmonieNatif` ; variables `HARMONIE_*` (anciennes `HARMONY_*` acceptées).
- Plus d'avertissement de troncature dans resource_core.h (nom de fichier à la taille de la source).

## 2026-12-07 — branche bluetooth-pc : clavier BLE vers un PC media center

- Choix : PC seulement (Linux / Windows), en BLE avec NimBLE. Les consoles demandent le Bluetooth
  classique (Bluedroid + contrôleur BR/EDR), bien plus lourd ; c'est la pile elle-même qui coûte
  la mémoire, pas le nombre de connexions (quelques Ko par connexion).
- Cause probable des plantages en boucle de v0.9.22 : `btNoter()` s'appelait elle-même
  (`btNoter("%s", t)` dans son propre corps) → débordement de pile à la première ligne de journal.
- `bt_pc.h` : HID over GATT (service 0x1812, carte de rapports clavier + Consumer, rapport de
  voyants), batterie 0x180F, informations 0x180A (PnP). Appairage « juste ça marche » avec liaison
  gardée en NVS ; annonces toutes les 100-200 ms, visibles de tous seulement pendant la fenêtre
  d'appairage. Une connexion (`CONFIG_BT_NIMBLE_MAX_CONNECTIONS=1`), 3 liaisons.
- `bleInUse()` vrai : le cœur Arduino 3.3 garde la mémoire BLE et rend celle du Bluetooth classique.
- Démarrage différé de 8 s ; chaque échec est écrit dans « Bluetooth (journal) » sans bloquer le hub.
- CI : seconde compilation avec `bluetooth_pc: true` (taille RAM / Flash dans le journal).
- À vérifier sur le matériel : mémoire libre après activation, appairage Windows et Linux,
  stabilité de la radio de la télécommande et du Wi-Fi avec le BLE actif.

### Bluetooth classique (Bluedroid) en plus du BLE

- Option `bluetooth: aucun | ble | classique` (remplace `bluetooth_pc`). Actions `bt_touche`,
  `bt_appairer`, `bt_oublier` ; capteurs « Bluetooth connecté » et « Bluetooth (journal) ».
- `classique` (`bt_classique.h`) : code du 6 décembre repris, journal corrigé (plus de récursion).
  Clavier HID compris par la PS4 et les PC. Réductions mémoire : contrôleur BR/EDR seul
  (`btClassicInUse` vrai, `bleInUse` faux : Arduino rend la mémoire BLE), 1 connexion ACL (1,2 Ko
  chacune selon ESP-IDF), pas de SCO, Bluedroid sans BLE / A2DP / HFP / SPP / L2CAP API / journal,
  `CONFIG_BT_ACL_CONNECTIONS=1`, `CONFIG_BT_BLE_DYNAMIC_ENV_MEMORY` (blocs de contrôle dans le tas).
- Descripteur HID et table des touches communs : `bt_touches.h`.
- CI : compilation `ble` puis `classique` (tailles RAM / Flash de chacune).

### Essais sur le matériel et v0.10.0 (fusion dans main)

- Hub D1 mini avec `bluetooth: classique` : démarrage sans plantage, mémoire libre ~60 Ko, plus grand
  bloc libre ~35 Ko ; synchro de la télécommande réussie avec le Bluetooth actif.
- Appairage d'un MacBook Pro : touches reçues. macOS ouvre l'« Assistant réglages clavier » : à fermer.
- Bluetooth du Mac coupé puis rallumé : le Mac ne rappelle pas le clavier. Le hub le rappelle
  maintenant lui-même (toutes les 15 s pendant 3 min, puis à la touche suivante) et garde 10 s une
  touche envoyée hors connexion.
- Voyant de la télécommande qui passait à « perdue » une seconde juste après chaque trame :
  `g_last_rx` est pris avec `::millis()` d'Arduino (minuteur matériel) dans la tâche radio, et
  comparé dans `loop()` avec `esphome::millis()` (ticks FreeRTOS, en retard). Écart négatif →
  énorme en non signé. Corrigé : même horloge, écart borné à 0. Le capteur « liaison » en profitait
  aussi pour clignoter.
- Panneau : type « Mac » dans l'onglet Bluetooth.
- Branche bluetooth-pc fusionnée dans main puis supprimée.

### v0.10.1

- Activité avec le Mac : les touches physiques de la télécommande ne faisaient rien.
  `lot.touches_activite` ne connaissait que les lumières (volume → luminosité). Ajout de
  `TOUCHES_BT` : flèches, OK, Exit/Prec → retour, Menu, Home, Info → plein écran, lecture, stop,
  avance/recul, chaîne ± → suivant/précédent, volume, muet, vers les commandes « bt:… » de
  l'appareil. La carte de touches de l'activité est générée à la synchro : resynchroniser la
  télécommande.
- YAML : `non_blocking: true` explicite sur remote_transmitter (avertissement d'ESPHome 2025.11).

### v0.10.2

- Hub injoignable depuis Home Assistant quelques minutes après chaque connexion du Mac (22:00 et
  22:12 ; « Timeout waiting for DeviceInfoResponse »). Le YAML avait `power_save_mode: none` :
  la coexistence Wi-Fi + Bluetooth d'ESP-IDF exige la veille du modem Wi-Fi. La compilation
  refuse maintenant `bluetooth: ble|classique` avec `power_save_mode: none`.
- « appareil connu : non » après chaque redémarrage : Bluedroid ne rend pas le câble virtuel
  (`register_app.in_use` faux) alors que la liaison est en NVS. On reprend le dernier appareil
  de la liste des liaisons, puis rappel automatique.

### v0.10.3 (retirée) et v0.10.4

- v0.10.3 mettait Bluedroid en pause pendant une synchro (`esp_bt_hid_device_deinit`, puis
  `esp_bluedroid_disable/deinit`). Essai du 2026-12-07 : à retirer.
  - Le deinit du profil HID désenregistre l'application, ce qui débranche le « câble virtuel ».
    Le Mac et le hub oublient alors la liaison : « appareil connu : non » après la pause, et le
    Mac ne se reconnecte plus. Il faut le réappairer.
  - La mémoire n'est presque pas revenue (51 Ko libres pendant la synchro), et le hub a quand
    même redémarré environ 2 min 30 après chaque début de synchro (23:09:44, 23:12:15).
- v0.10.4 : retour au comportement de v0.10.2. Pour synchroniser la télécommande avec
  `bluetooth: classique`, passer le temps de la synchro à `bluetooth: aucun`. Cause des
  redémarrages à établir : capteur « Raison du redémarrage » (debug) ajouté au YAML.
- Lumière du salon éteinte à chaque redémarrage du hub : en revenant, il publie « aucune »
  (activité perdue), et l'intégration l'interprétait comme un « Off ». Désormais, « aucune »
  publié juste après « indisponible » est ignoré, et l'activité en cours est gardée.
- Limite connue : après un redémarrage du hub, un vrai « Off » ne change pas l'état du capteur,
  qui vaut déjà « aucune ». Home Assistant ne voit donc pas cet arrêt.

### v0.10.5 — mémoire avec le Bluetooth

Bilan du 2026-12-07 (D1 mini ESP32, sans PSRAM) :

| Poste | Mémoire | Remarque |
|---|---|---|
| Contrôleur BT (BR/EDR) | ~56 Ko de DRAM statique | fixe ; DRAM 180,7 → 124,6 Ko |
| Bluedroid + HID | ~45 Ko de tas | 110 Ko libres avant le démarrage du BT, 65 Ko après |
| Ressources poussées par HA | ~34 Ko de tas | gardées en RAM après une synchro (65 → 31 Ko libres) |
| Wi-Fi (réglages ESPHome) | 16 tampons RX × 1,6 Ko permanents | plus jusqu'à 64 dynamiques |
| lwIP (réglages ESPHome) | fenêtre TCP de 64 Ko | HA peut remplir 64 Ko de tas pendant une poussée |
| Réglages de la télécommande | 12 Ko fixes + copie std::string | |
| hotJson / hotBuf | 12 Ko + 6 Ko | |

Changements, avec le Bluetooth seulement :
- Réseau ramené vers les valeurs par défaut d'ESP-IDF :
  - Wi-Fi : 8 tampons RX statiques, 16 dynamiques en RX comme en TX, fenêtres AMPDU de 6 ;
  - lwIP : fenêtre TCP et tampon d'envoi de 5744 octets, boîte de réception de 16.
  - Gain : ~13 Ko permanents, et surtout plus de pic de 64 Ko pendant une synchro.
  - Les `sdkconfig_options` mises par l'utilisateur l'emportent.
- Réglages de la télécommande : copie allouée à la réception puis libérée après l'envoi à HA,
  au lieu de 12 Ko fixes et d'une std::string. Gain : ~12 Ko et plus, selon la taille des
  réglages.
- Piste suivante, la plus grosse : les ressources (~34 Ko) gardées en flash (NVS, partition de
  436 Ko par défaut) au lieu de la RAM. Autre piste : `bluetooth: ble` pour le Mac et les PC.

### v0.10.6

- Mac enfin connecté (00:11:16, après « Oublier » sur le Mac et un nouvel appairage). Pourtant,
  les touches physiques donnaient « Code IR introuvable : 84028675 / Volume + ». Cause : depuis la
  synchro, la carte de l'activité contient ces touches (v0.10.1). `_plan_touche` prend d'abord la
  carte du lot (`ir.touche_activite`), puis traitait sa cible comme un appareil IR. Désormais, si
  l'Id- du lot désigne un appareil HA du panneau, c'est son service qui est appelé
  (`harmonie.bt_touche` pour le Mac). Même chose dans l'ancien chemin de `_commande`.
- Lancement des activités : « Code IR introuvable : Sony TV / Power » à chaque fois. Les étapes
  anciennes du panneau gardent « Power », ancienne valeur par défaut. Or les appareils Harmony
  n'ont que PowerOn / PowerToggle. Dans `ir.sequence_perso`, « Power » vaut maintenant
  « Allumer » quand l'appareil n'a pas de commande de ce nom.

### v0.10.7 — souris (publiée d'abord sous 0.11.0), gestes, BLE allégé (2026-12-08)

- Firmware de la télécommande (stock) : pas de trackpad libre. L'écran de gestes (poignée sous
  les touches d'écran) reconnaît balayage haut/bas/gauche/droite et toucher ; chaque geste est un
  `GestureRemoteButton` de la carte de l'activité (ButtonKey `SwipeUp`…`Tap`, même ButtonAction
  qu'une touche ; maintien `ButtonLongPressAction`, double toucher `ButtonDoublePressAction`,
  `ButtonState` 4 = geste effacé). Source : outil de migration de harmony-ng
  (tools/migrate_hub_configs.py) et sa doc ; firmware 4.15.330 non relu cette fois
  (téléchargement Logitech bloqué ici, Mac hors ligne).
- Encodage radio d'un geste vers le hub : INCONNU. `TOUCHES_HAL` (29 noms, alphabétique) n'a pas
  les gestes. Un numéro de touche hors table est maintenant journalisé (« Touche n° … inconnue »).
- Hub : rapport HID 3 souris (3 boutons, X, Y, molette), commun BLE / classique (bt_touches.h).
  Déplacement de 250 ms au moins, accélération 4 → 24 px tous les 15 ms ; prolongé si redemandé.
- BLE : `esp_bt_controller_mem_release(CLASSIC_BT)` avant NimBLE ; NimBLE sans client GATT, sans
  BLE 5 ni services d'exemple, tampons réduits (MSYS_2 8, ACL 8, EVT 12).
- Intégration : commandes souris ajoutées aux appareils Bluetooth existants (`completer_bt`),
  gestes écrits dans la carte des activités créées dans HA, répétition des touches Bluetooth
  maintenues (flèches, volume, souris).

### v0.10.8 — trackpad (publiée d'abord sous 0.11.1 / 0.12.0) de la télécommande (firmware 4.15.330, dépôt Firmware_harmony)

- `luadraws/hops/wii.lua` : écran trackpad. Rapports envoyés par `Hbus:command({command =
  "hot.1.bthid.report", binaryData = …})` (JSON hbus puis octets bruts), un à la fois (attend la
  réponse ; le déplacement se cumule entre-temps) :
  - `22 dxdx dydy` : relatif, doigt × 1,5, négatif codé `0xFFFF + a` ;
  - `21 xxxx yyyy` : absolu (recentrage, 0x200/0x180) ;
  - `20 0B 01/00` : bouton A (toucher) ;
  - `20 0F 01/00` : Home (bouton du pied d'écran).
- Affiché si `Harmony:showTrackPad()` : l'activité a un appareil `ParentDeviceModel` « Wii » ou
  « Wii U » (rôles de l'activité), `provisionInfo.mode ~= 0`, et `BtTutorial.isBtDevicePaired` :
  - `Settings.PairStatus` vrai (rf.info) ;
  - l'appareil dans `btDevices`, que `updateBtDeviceList()` (au démarrage de la télécommande et
    après chaque synchro) remplit pour les appareils dont `Transport & 0x08` et dont l'Id- est
    une clé de `data.btAddresses` de la réponse à `hot.1.setup.content?getbtsettings`.
  - `checkForUnpairedBtDevices` ne s'applique qu'aux appareils inscrits avec un `activityId`
    (événements de perte de liaison du hub) : pas d'assistant d'appairage.
- Écran de gestes (`hops/gesturepad.lua`) : un geste envoie la commande associée comme une touche
  de l'appareil (`buttonControl` avec deviceId + IndexInMenu ou ButtonKey de la carte de
  l'appareil), pas un code de geste.
- Réalisation :
  - lot : appareil Bluetooth du hub avec `ParentDeviceModel` « Wii » et `Transport | 0x08` ;
  - intégration : action `bt_trackpad` (Id- du lot) avant la poussée des ressources ;
  - hub : réponse `getbtsettings` (gardée en flash), rapports → souris HID (gain × 2, Home = clic
    droit).

### v0.10.9 — ressources de la télécommande en flash

- Une synchro pousse ~42 Ko de ressources compressées. Mesure du 2026-12-07 : ActivityList 0,9 Ko,
  DeviceList 6,2 Ko, MapList 3,7 Ko, images d'activités 16 Ko, logos et fond 11 Ko, le reste
  < 2 Ko. Jusqu'ici, tout restait en RAM.
- `res_flash.h` : elles vont dans la partition `spiffs` (60 Ko, inutilisée) de la table
  d'ESPHome, projetée en lecture (`esp_partition_mmap`). `ResEntry::def` pointe dedans : la
  sortie HOT et la lecture de l'ActivityList ne changent pas.
  - Place allouée à la suite ; secteurs effacés au fur et à mesure.
  - Tout repart du début à `ressources_effacer` (début de chaque poussée).
  - Ressource qui ne tient plus, ou partition absente : RAM, comme avant.
- Écartée : la partition de l'autre application OTA (1,75 Mo). ESPHome s'en sert pour revenir
  à l'ancien firmware (rollback, mode sans échec) ; l'écraser rendrait ce retour impossible.
- Test hôte : `esphome/tests/test_res_flash.cpp`, partition simulée qui refuse d'écrire sans
  effacement.

### v0.10.10 — diagnostic du trackpad

- Essai du 2026-12-08 (BLE) :
  - le trackpad s'affiche, ce qui valide l'annonce `getbtsettings` ;
  - le curseur du Mac ne bouge pas ;
  - le trackpad du Mac ne clique plus, sans doute un bouton resté enfoncé côté hub.
- Journal « Bluetooth (journal) » : nombre de rapports du trackpad par type et derniers octets,
  toutes les 2 s et à chaque bouton. Une requête sans octets après le JSON est notée avec son
  JSON : c'est le cas si l'encodage différait de l'hypothèse.
- Sécurité : un bouton du trackpad est relâché au bout de 400 ms ; tout est relâché à la connexion.

### v0.10.11 — journal des requêtes de la télécommande

- Essai du 2026-12-08 : écran trackpad Wii affiché, mais aucun rapport `bthid.report` reçu par le
  hub, ni rien dans les logs ESPHome pendant le glissement. Les touches d'écran (requêtes
  optimisées) passent.
- Rappel (`network/hbus.lua`) : la file Hbus de la télécommande n'envoie qu'une requête à la
  fois et attend sa réponse, sans délai d'expiration côté Lua. Une requête sans réponse bloque
  toutes les suivantes, dont le trackpad. Les touches passent par le chemin optimisé.
- Diagnostic dans « Bluetooth (journal) », visible dans l'historique de Home Assistant :
  - chaque requête JSON reçue (sauf `proxy.resource`), avec son début ;
  - chaque objet illisible (zlib) ;
  - chaque requête brute inconnue (1er octet > 5).

### v0.10.12 — version du composant dans les logs du hub

- Logs du 2026-12-08 à 22:06 : le hub redémarre après un OTA, mais avec un firmware « compiled on
  2026-12-08 21:11:55 », donc antérieur à v0.10.10 (21:19) et à v0.10.11 (21:52). Les essais du
  trackpad de 21:42 et 22:06 tournaient donc sans le journal des rapports : leur silence ne
  prouve rien.
- Pendant cet essai, seules des requêtes optimisées sont arrivées : `indexInMenu` 25 (touche d'écran
  de l'activité), appui puis relâche, et le relâchement de Home. Aucune requête JSON.
- `dump_config` affiche désormais « Hub Harmonie vX.Y.Z », lu dans le manifest au moment de la
  compilation. La ligne est rejouée à chaque ouverture des logs : on voit tout de suite quel code
  tourne.

### v0.10.13 — trackpad : clics seulement (rapports tronqués par la télécommande)

- Essai du 2026-12-08 à 22:18 avec v0.10.12 : 47 rapports `bthid.report` reçus en ~20 s, à
  ~10/s. 4 seulement complets (5 octets), les autres coupés à 1 ou 3 octets (`22`, `22 ff f0`).
  Le recentrage `21 0200 0180` arrive en `21 02`.
- Cause : `network/hbus.lua` assemble la requête avec `string.format("%s%s", json, binaire)`.
  En Lua 5.1, `%s` passe par `sprintf` pour une chaîne de moins de 100 octets, donc s'arrête au
  premier octet nul. Un déplacement positif (droite, bas, ou 0) a un octet fort nul : tout ce qui
  suit disparaît. Seuls les déplacements vers la gauche et le haut (`ff xx`) passent en entier.
- Pas de reconstruction possible : `22` seul vaut « dx ≥ 0, dy inconnu ». Le hub d'origine
  recevait les mêmes rapports. La correction serait dans la télécommande (mise à jour signée).
- Le hub ignore donc les déplacements. Il complète les rapports par des zéros pour les boutons :
  `20 0b 01` → clic gauche appuyé, `20 0b` (relâche tronquée) → relâché ; `20 0f` → clic droit.
- L'accéléromètre de la télécommande (i2c 1-0019, événements Lua `motion`) ne sert qu'au réveil
  et à l'écran de test d'usine : aucun écran n'envoie ses valeurs au hub.
- Les requêtes `bthid.report` ne sont plus notées une à une dans le journal Bluetooth.
