# Hub Harmony DIY — intégration ESPHome / Home Assistant

Le hub (ESP32 + nRF24L01+ + LED IR) devient un appareil ESPHome : il apparaît
tout seul dans Home Assistant (module ESPHome), sans logiciel sur le Mac ni broker MQTT.

## Entités créées
| Entité | Type | Rôle |
|---|---|---|
| Télécommande connectée | capteur binaire | liaison radio active (silence > 15 s = non) |
| Canal radio | capteur | canal nRF24 courant |
| État de la liaison | texte | recherche / appairage / lié |
| Dernier code reçu | texte | signature (8 hex) de la dernière commande IR émise par la télécommande |
| Touche | événement | se déclenche à chaque touche (type `touche`) |
| Réappairer la télécommande | bouton | efface la liaison et rouvre l'appairage |
| Tester l'émetteur IR | bouton | émet une trame NEC de test |

## Installation
1. Copier `secrets.example.yaml` en `secrets.yaml` (ignoré par git) et le remplir : le Wi-Fi
   et l'**identité du compte** (ci-dessous), 5 valeurs en tout. La clé de chiffrement de l'API est
   générée par le hub et récupérée par Home Assistant ; les mises à jour sans fil ne sont pas
   protégées par mot de passe (ajouter `password:` sous `ota:` pour le faire).
2. Dans le module ESPHome de Home Assistant : *Nouvel appareil* → coller `harmony-hub.yaml`
   (ou le déposer dans `/config/esphome/`), puis *Installer*.
   Premier flash : « Branchement à cet ordinateur » (navigateur) ; ensuite en OTA.
3. L'appareil est découvert par Home Assistant ; accepter l'intégration ESPHome (aucune clé à saisir).
4. Mettre la télécommande en mode appairage et vérifier que *État de la liaison* passe à « lié ».
   La liaison est mémorisée en flash et reprise au démarrage.
5. Installer l'intégration `harmonie` (HACS, dépôt personnalisé) : panneau de configuration et
   service `harmonie.synchroniser` (`node: harmony_hub`), qui charge les ressources dans le hub.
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
- **Compilé, pas encore flashé** : le firmware ESPHome se construit (ESPHome 2026.11, RAM 38 %,
  flash 48 %). Le même code radio tourne sur le contrôleur PlatformIO `Tools/ESP32Controller`,
  lui testé sur la télécommande (appairage, mode hub, synchro radio).
- La logique radio (appairage Unifying, protocole HOT, ressources) est écrite **une seule fois**,
  dans `components/harmony_hub/`. Le contrôleur PlatformIO l'inclut depuis ici.
- **Synchro radio** : ActivityList, Settings, Context… passent (renommage d'activité et format
  d'heure vérifiés). **Problème ouvert** : quand DeviceList ou MapList changent, la télécommande
  télécharge tout puis échoue à redémarrer son moteur (« unable to restart harmony engine ») et
  garde l'ancienne configuration. Ces changements passent encore par l'USB (Harmony Full).
- Émission IR : toujours non validée côté matériel (voir `Documentation/RF/PROTOCOLE-HOT.md`).
- Sens Home Assistant → écran de la télécommande : non étudié.

## Mode hub : réponse à `getProvisionInfo`

Après l'appairage, la télécommande demande `setup.account?getProvisionInfo` et passe en mode hub
si le hub répond `mode 3` (voir `Documentation/RF/PROTOCOLE-HOT.md`). L'identité vient des options
`account_id`, `remote_id` et `email` (voir plus haut) ; les autres valeurs ont des défauts
(`provision_core.h`). Pour le contrôleur PlatformIO, ce sont des `build_flags`
(`-DHARMONIE_ACCOUNT_ID='"1000"'`…).

Valeurs réglables : `HARMONIE_ACCOUNT_ID`, `HARMONIE_REMOTE_ID`, `HARMONIE_EMAIL`,
`HARMONIE_DISCOVERY_SERVER`, `HARMONIE_SUS_CHANNEL`, `HARMONIE_LANGUAGE` (sans guillemet ni antislash).

Test hôte (sans ESP32) : `cd esphome/tests && g++ -std=c++11 -o /tmp/tp test_provision.cpp && /tmp/tp`.
Mode hub vérifié sur la télécommande avec le contrôleur PlatformIO ; firmware ESPHome compilé, pas encore flashé.
