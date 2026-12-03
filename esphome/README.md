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
1. Copier `secrets.example.yaml` en `secrets.yaml` (ignoré par git) et le remplir.
2. Dans le module ESPHome de Home Assistant : *Nouvel appareil* → coller `harmony-hub.yaml`
   (ou le déposer dans `/config/esphome/`), puis *Installer*.
   Premier flash : « Branchement à cet ordinateur » (navigateur) ; ensuite en OTA.
3. L'appareil est découvert par Home Assistant ; accepter l'intégration ESPHome.
4. Mettre la télécommande en mode appairage et vérifier que *État de la liaison* passe à « lié ».
   La liaison est mémorisée en flash et reprise au démarrage.

## Associer une touche à une action
1. Appuyer sur la touche : lire *Dernier code reçu* (ex. `3A9F01C2`).
2. Importer le blueprint `homeassistant/blueprints/automation/harmonie/touche_vers_action.yaml`,
   créer une automatisation : entité *Touche*, capteur *Dernier code reçu*, code, actions.
   Une automatisation par touche.

Pour que la télécommande émette un code, la touche doit commander un appareil IR dans la
configuration de la télécommande (un « appareil fantôme » : par exemple un téléviseur
inutilisé dont chaque touche sert de déclencheur). Voir la section limites.

## État et limites (honnêtes)
- **Non compilé ni flashé** : le composant est validé côté configuration ESPHome
  (`esphome config`) uniquement. La compilation et le test radio restent à faire sur le matériel.
- La logique radio (appairage Unifying, protocole HOT) est écrite **une seule fois**, dans
  `components/harmony_hub/` (`unifying_core.h`, `hot_core.h`, `provision_core.h`). Le
  contrôleur PlatformIO `Tools/ESP32Controller` l'inclut depuis ici (`-I` dans son
  `platformio.ini`) et fournit ses propres crochets `harmony_on_ir` / `harmony_on_cmd`.
  Elle tourne dans une tâche FreeRTOS dédiée côté ESPHome.
- Émission IR : toujours non validée côté matériel (voir `Documentation/RF/PROTOCOLE-HOT.md`).
  Les touches sont détectées par la commande radio, indépendamment de la LED.
- La configuration de la télécommande (activités, appareils) se synchronise encore par USB
  avec Harmony Full ; la servir par radio n'est pas implémenté.
- Sens Home Assistant → écran de la télécommande : non étudié.

## Mode hub : réponse à `getProvisionInfo`

Après l'appairage, la télécommande demande `setup.account?getProvisionInfo` et passe en mode hub
si le hub répond `mode 3` (voir `Documentation/RF/PROTOCOLE-HOT.md`). Le composant y répond avec des
valeurs par défaut fictives (`provision_core.h`). Pour les changer, dans `harmony-hub.yaml` :

```yaml
esphome:
  platformio_options:
    build_flags:
      - '-DHARMONIE_EMAIL="moi@exemple.fr"'
      - '-DHARMONIE_ACCOUNT_ID="1000"'
```

Valeurs réglables : `HARMONIE_ACCOUNT_ID`, `HARMONIE_REMOTE_ID`, `HARMONIE_EMAIL`,
`HARMONIE_DISCOVERY_SERVER`, `HARMONIE_SUS_CHANNEL`, `HARMONIE_LANGUAGE` (sans guillemet ni antislash).

Test hôte (sans ESP32) : `cd esphome/tests && g++ -std=c++11 -o /tmp/tp test_provision.cpp && /tmp/tp`.
**Non testé sur le matériel** : compilation ESPHome et comportement de la télécommande.
