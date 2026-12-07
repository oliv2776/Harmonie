# Harmonie

Piloter une **Harmony Ultimate One** (firmware 4.15.330) sans les serveurs de Logitech :
par USB depuis un Mac, ou sans fil par un **hub DIY** (ESP32 + nRF24L01+) piloté par Home Assistant.

**Noms** : *Harmonie* est ce projet ; *Harmony* désigne seulement les produits de Logitech
(télécommande, hub d'origine, Harmony Desktop, serveurs myharmony.com). Le projet comprend le
**Hub Harmonie**, **Harmonie natif** (application Mac arm64, sans Rosetta) et **Harmonie indé**
(application Mac indépendante, sans serveur Logitech). Certains identifiants techniques gardent
l'ancien nom pour ne pas casser les installations existantes : le composant ESPHome
`harmony_hub` et le nom d'hôte `harmony-hub`, les dossiers de données `HarmonyFull` /
`HarmonyNative` et les journaux `~/Library/Logs/HarmonyNative.log`, les identifiants
d'application (`com.local.harmonyfull`…) et les variables `HARMONY_*`.

Feuille de route : [`Documentation/FEUILLE-DE-ROUTE-HUB-SEUL.md`](Documentation/FEUILLE-DE-ROUTE-HUB-SEUL.md).

## Les trois ensembles

| Ensemble | Dossier | Rôle | Build |
|---|---|---|---|
| **Harmonie natif** | `apps/native/` | Charge l'éditeur web officiel de Logitech et remplace `Harmony Desktop` pour le transport USB. Édite avec toutes les options de l'original, mais dépend du cloud. `HARMONY_CAPTURE=1` enregistre ce qui est envoyé à la télécommande. | `cd apps/native && ./build.sh` |
| **Harmonie indé** | `apps/full/` | Application SwiftUI autonome : appareils, activités, recherche de codes IR, réglages, fond d'écran, icônes. Sert aussi de répondeur USB hors ligne. Édite les commandes d'un appareil (renommer, supprimer, copier depuis un autre appareil), les rôles chaînes/volume des activités et la réaffectation des boutons — transmis à la synchronisation mais **non vérifiés sur matériel**. Les touches apprises restent locales. Pas de test d'envoi IR réel, de favoris, ni de fonctions liées au compte Logitech. | `cd apps/full && ./build.sh` |
| **Hub Harmonie** | `esphome/`, `custom_components/`, `homeassistant/`, `Tools/ESP32Controller` | Fait le travail du hub Logitech par radio : appairage, mode hub, synchro de la configuration depuis un panneau Home Assistant, activités et touches qui pilotent Home Assistant. **Vérifié sur la télécommande réelle** ; l'émission IR vers les appareils IR reste à faire. | ESPHome (+ HACS) |

Le code USB commun aux deux applications (`HarmonyHID`, `HarmonyIdentify`, `usbreset`) est dans
`apps/shared/`. Le hub reste à la racine (`esphome/`, `custom_components/`, `hacs.json`) parce que
HACS et ESPHome y cherchent leurs fichiers.

Le protocole radio (appairage Unifying, couche HOT) est écrit **une fois**, dans
`esphome/components/harmony_hub/`. Le contrôleur PlatformIO l'inclut depuis là.

## Hub Harmonie en bref

![Schéma de câblage du hub](Documentation/images/hub-cablage.svg)

1. **Matériel** : ESP32 DevKit + nRF24L01+ PA/LNA (+ LED IR) — câblage :
   [`Documentation/RF/CABLAGE.md`](Documentation/RF/CABLAGE.md).
2. **Firmware** : `esphome/harmony-hub.yaml` dans le Device Builder d'ESPHome — voir
   [`esphome/README.md`](esphome/README.md).
3. **Intégration** : dépôt personnalisé HACS `oliv2776/Harmonie` (catégorie intégration), puis
   panneau latéral « Harmonie » : importer le lot, éditer appareils et activités, « Synchroniser ».
4. **Télécommande** : appairer, puis *Paramètres → Synchroniser*.

Fonctions du panneau : activités (colonne à réordonner par glisser-déposer, séquence d'étapes, icône,
luminosité/couleur d'une lumière, option « laisser allumé »), appareils (IR et Home
Assistant), réglages, fond d'écran. Détails :
[`Documentation/HA/ACTIVITES-DOMOTIQUE.md`](Documentation/HA/ACTIVITES-DOMOTIQUE.md).

Une version de l'intégration = un tag `vX.Y.Z` (version du `manifest.json`) et une release
GitHub, pour que HACS propose la mise à jour.

## Documentation

- [`PROTOCOL.md`](PROTOCOL.md) : protocole USB.
- [`PROTOCOLE-SYNCHRONISATION.md`](PROTOCOLE-SYNCHRONISATION.md) : synchronisation et ressources.
- [`Documentation/RF/`](Documentation/RF/) : radio, appairage, HOT, plan du hub, câblage.
- [`Documentation/HA/ARCHITECTURE-CONFIG.md`](Documentation/HA/ARCHITECTURE-CONFIG.md) : configuration par Home Assistant.
- [`Documentation/HA/ACTIVITES-DOMOTIQUE.md`](Documentation/HA/ACTIVITES-DOMOTIQUE.md) : activités, touches et Home Assistant.
- [`Documentation/RF/SYNCHRO-RADIO-PISTES.md`](Documentation/RF/SYNCHRO-RADIO-PISTES.md) : journal des pistes de la synchro radio.

## Outils de laboratoire

Voir [`Tools/README.md`](Tools/README.md) : contrôleur ESP32, diagnostic, moniteur Raspberry Pi, outils USB.

**Attention matériel.** Un nRF24L01+ PA/LNA ne doit jamais recevoir 5 V sur VCC
(voir [`Tools/ESP32Diagnostic/banc-arduino`](Tools/ESP32Diagnostic/banc-arduino/README.md)).
Que deux nRF24 se parlent ne prouve pas la compatibilité avec la liaison propriétaire de Logitech.

## Divers

- `correctifs/` : archive de correctifs historique (`correctifs.patch.gz`).
