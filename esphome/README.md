# Hub Harmonie — intégration ESPHome / Home Assistant

![Schéma de câblage](../Documentation/images/hub-cablage.svg)

Câblage détaillé : [`Documentation/RF/CABLAGE.md`](../Documentation/RF/CABLAGE.md).

Le hub (ESP32 + nRF24L01+ + LED IR) devient un appareil ESPHome : il apparaît
tout seul dans Home Assistant (module ESPHome), sans logiciel sur le Mac ni broker MQTT.

## Entités créées
| Entité | Type | Rôle |
|---|---|---|
| Télécommande connectée | capteur binaire | liaison radio active (silence > 15 s = non) |
| État de la télécommande | texte | voyant : `détectée` (entendue depuis moins de 5 min), `absente` (5 min à 1 h, ou pas encore entendue depuis le démarrage du hub), `perdue` (plus d'1 h) |
| Canal radio | capteur | canal nRF24 courant |
| État de la liaison | texte | recherche / appairage / lié |
| Dernier code reçu | texte | signature (8 hex) de la dernière commande IR émise par la télécommande |
| Touche | événement | se déclenche à chaque touche (type `touche`) |
| Mode appairage | bouton | ouvre l'appairage 60 s (lancer ensuite l'appairage sur la télécommande) ; sans appairage, la liaison précédente est reprise |
| Tester l'émetteur IR | bouton | émet une trame NEC de test |
| Activité en cours | texte | Id- de l'activité lancée depuis la télécommande, ou « aucune » |
| Commande reçue | texte | dernier appui transmis par la télécommande (`n|brut:<hex>`), décodé par l'intégration |
| Redémarrer le hub | bouton | redémarre l'ESP32 (les ressources, gardées en RAM, sont à resynchroniser) |
| Bluetooth connecté | capteur binaire | avec `bluetooth: ble` ou `classique` : un appareil est connecté au clavier Bluetooth du hub |
| Bluetooth (journal) | texte | avec le Bluetooth activé : dernière étape Bluetooth (démarrage, appairage, connexion) |
| Mémoire libre / Plus grand bloc libre | capteurs | mémoire de l'ESP32, à surveiller avec le Bluetooth |

## Installation
1. Copier `secrets.example.yaml` en `secrets.yaml` (ignoré par git) et le remplir : le Wi-Fi
   et l'**identité du compte** (ci-dessous), 5 valeurs en tout. La clé de chiffrement de l'API est
   générée par le hub et récupérée par Home Assistant ; les mises à jour sans fil ne sont pas
   protégées par mot de passe (ajouter `password:` sous `ota:` pour le faire).
2. Dans le module ESPHome de Home Assistant : *Nouvel appareil* → coller `harmonie-hub.yaml`
   (ou le déposer dans `/config/esphome/`), puis *Installer*.
   Premier flash : « Branchement à cet ordinateur » (navigateur) ; ensuite en OTA.
3. L'appareil est découvert par Home Assistant ; accepter l'intégration ESPHome (aucune clé à saisir).
4. Mettre la télécommande en mode appairage et vérifier que *État de la liaison* passe à « lié ».
   La liaison est mémorisée en flash et reprise au démarrage.
5. Installer l'intégration `harmonie` (HACS, dépôt personnalisé) : panneau de configuration et
   service `harmonie.synchroniser` (`node: harmonie_hub`), qui charge les ressources dans le hub.
   La télécommande se synchronise alors d'elle-même (ou *Paramètres → Synchroniser*).

### Identité du compte
`account_id`, `remote_id` et `email` (options du composant, à mettre dans `secrets.yaml`) sont
annoncés à la télécommande (`getProvisionInfo`, `connect.statedigest`). Ils doivent être ceux
qu'elle a déjà enregistrés : sinon elle efface ses données ou refuse la synchronisation radio.
Sans guillemet ni antislash.

## Associer une touche à une action
1. Appuyer sur la touche : lire *Dernier code reçu* (ex. `3A9F01C2`).
2. Importer le blueprint `homeassistant/blueprints/automation/harmonie/touche_vers_action.yaml`,
   créer une automatisation : entité *Touche*, capteur *Dernier code reçu*, code, actions.
   Une automatisation par touche.

Pour que la télécommande émette un code, la touche doit commander un appareil IR dans la
configuration de la télécommande (un « appareil fantôme » : par exemple un téléviseur
inutilisé dont chaque touche sert de déclencheur). Voir la section limites.

## État et limites (honnêtes)
Vérifié sur la télécommande réelle (Harmony Ultimate One, firmware 4.15.330), décembre 2026 :
- **Firmware ESPHome flashé et en service** ; mises à jour sans fil (OTA) depuis le Device Builder.
- **Synchro radio complète** depuis le panneau Home Assistant : activités, appareils, touches
  (MapList de 73,8 Ko : pas de limite à 64 Ko), fond d'écran, icônes.
- **Activités** : lancement et arrêt depuis la télécommande, noms des appareils pendant le
  démarrage, écran de l'activité, retour à l'accueil après « Off ».
- **Appareils Home Assistant** pilotés depuis la télécommande : touches d'écran (dont les
  couleurs d'une lumière) et touches physiques (volume → luminosité).

Limites :
- **Ressources en RAM** : après un redémarrage du hub (ou une ouverture du port USB, qui le
  réinitialise), cliquer « Synchroniser » dans le panneau Harmonie.
- **Émission IR des appareils IR** (TV, ampli…) par le hub : pas encore faite.
- Le statedigest répond « 304 » (évite le « conflit de comptes ») : la télécommande ne se
  synchronise plus d'elle-même, seulement par *Paramètres → Synchroniser*.
- Le menu domotique natif de la télécommande (`AutomationConfig`) n'est pas géré.

## Mode hub : réponse à `getProvisionInfo`

Après l'appairage, la télécommande demande `setup.account?getProvisionInfo` et passe en mode hub
si le hub répond `mode 3` (voir `Documentation/RF/PROTOCOLE-HOT.md`). L'identité vient des options
`account_id`, `remote_id` et `email` (voir plus haut) ; les autres valeurs ont des défauts
(`provision_core.h`). Pour le contrôleur PlatformIO, ce sont des `build_flags`
(`-DHARMONIE_ACCOUNT_ID='"1000"'`…).

Valeurs réglables : `HARMONIE_ACCOUNT_ID`, `HARMONIE_REMOTE_ID`, `HARMONIE_EMAIL`,
`HARMONIE_DISCOVERY_SERVER`, `HARMONIE_SUS_CHANNEL`, `HARMONIE_LANGUAGE` (sans guillemet ni antislash).

Test hôte (sans ESP32) : `cd esphome/tests && g++ -std=c++11 -o /tmp/tp test_provision.cpp && /tmp/tp`.
Mode hub vérifié sur la télécommande, avec le firmware ESPHome comme avec le contrôleur PlatformIO.

## Apprentissage IR (facultatif)

Avec un récepteur IR 38 kHz sur GPIO27 (TSOP38238, VS1838B : VCC 3,3 V, GND, sortie), le hub
capte les codes d'une ancienne télécommande. Pour l'activer :

1. décommenter le bloc entre `apprentissage-ir-debut` et `apprentissage-ir-fin` de
   `harmonie-hub.yaml` ;
2. reprendre dans votre copie l'action `ir_apprendre`, `globals:` et `script:`.

Dans le panneau : Appareils → Ajouter → « Apprendre un code », ou le bouton « Apprendre » de
l'éditeur d'un appareil. Home Assistant reconnaît le protocole et cherche le modèle dans
l'archive des codes Harmony. Détails : [`Documentation/HA/CODES-IR.md`](../Documentation/HA/CODES-IR.md).

## Clavier et souris Bluetooth (`bluetooth: ble` ou `classique`)

Le hub se présente aussi comme un clavier Bluetooth (« Harmonie ») avec touches multimédia et une
souris. Un seul
appareil connecté à la fois ; plusieurs peuvent rester appairés, le premier qui se reconnecte est servi.

| Mode | Pile | Appareils | Mémoire |
|---|---|---|---|
| `aucun` (défaut) | — | — | rien n'est compilé |
| `ble` (conseillé) | NimBLE, BLE seul | PC Linux / Windows, Mac | la plus légère |
| `classique` | Bluedroid réduit au clavier, Bluetooth classique seul | PC, Mac et PS4 | lourde : sur un ESP32 sans PSRAM, le hub a planté (« exception/panic ») avec le Mac connecté |

Dans les deux modes, la mémoire de l'autre type de Bluetooth est rendue au démarrage et les grands
tampons radio du hub passent dans le tas. Le Bluetooth démarre 8 s après le boot ; un échec est écrit
dans « Bluetooth (journal) » sans bloquer le hub.

1. `bluetooth: ble` ou `classique` sous `harmonie_hub:`, `power_save_mode: light` sous `wifi:`
   (ESP-IDF exige la veille du modem quand Wi-Fi et Bluetooth partagent la radio ; avec `none`, le
   hub disparaît de Home Assistant dès qu'un appareil est connecté, et la compilation le refuse)
   et les actions `bt_touche`, `bt_appairer`, `bt_oublier` (voir `harmonie-hub.yaml`), puis
   reflasher. Surveiller « Mémoire libre ».
2. Panneau Harmonie → Appareils → Ajouter → **Bluetooth (PC, Mac, PS4)** → « Rendre le hub visible
   (2 min) », puis appairer « Harmonie » depuis le PC ou la PS4 (Paramètres → Périphériques →
   Périphériques Bluetooth).
3. Ajouter l'appareil à une activité ; ses touches passent par le service `harmonie.bt_touche`
   (`touche` : haut, bas, gauche, droite, ok, retour, menu, accueil, lecture_pause, stop, suivant,
   precedent, avance, recul, volume_plus, volume_moins, muet, plein_ecran, espace, page_haut,
   page_bas, f1…f4 ; souris : souris_haut, souris_bas, souris_gauche, souris_droite, clic,
   clic_droit, clic_milieu, molette_haut, molette_bas).

Trackpad : le firmware de la télécommande a un vrai trackpad, prévu pour la Wii
(`luadraws/hops/wii.lua`). Home Assistant présente donc chaque appareil Bluetooth du hub comme une
Wii en Bluetooth, et le hub le déclare appairé quand la télécommande le demande
(`setup.content?getbtsettings`). Dans les activités de cet appareil, la poignée sous les touches
d'écran ouvre ce trackpad au lieu de l'écran de gestes : un toucher clique, le bouton Home du bas
de l'écran fait un clic droit. Le glissement du doigt ne déplace pas le pointeur : la télécommande
coupe ses rapports au premier octet nul (`string.format("%s%s")` de Lua 5.1 dans
`network/hbus.lua`), ce qui efface les déplacements vers la droite et vers le bas. Le pointeur se
déplace avec les gestes de balayage et les touches d'écran souris. On peut aussi en faire l'écran de
démarrage de l'activité (Réglages de la télécommande → écran de démarrage → Trackpad). Le hub
reçoit les rapports du trackpad (`hot.1.bthid.report`) et les envoie en souris Bluetooth.
Il faut l'action `bt_trackpad` dans le YAML (Home Assistant y envoie les appareils à chaque
synchro), puis une synchro de la télécommande. Les commandes souris (déplacements, clics, molette)
existent aussi en touches d'écran.

Sur un Mac, macOS ouvre l'« Assistant réglages clavier » après l'appairage : fermez-le, il est inutile.

Reconnexion (mode `classique`) : comme un vrai clavier, c'est le hub qui rappelle l'appareil appairé
(toutes les 15 s pendant 3 min après une coupure, puis à la touche suivante). Une touche envoyée
pendant la reconnexion est gardée 10 s et envoyée dès que la liaison revient.

Hors de la fenêtre d'appairage, le hub n'est visible que des appareils déjà appairés. Switch et Wii :
pas encore (émulation de manette à écrire, en Bluetooth classique).
