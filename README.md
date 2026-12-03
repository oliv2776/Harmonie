# Harmonie

Piloter une **Harmony Ultimate One** (firmware 4.15.330) sans les serveurs de Logitech :
par USB depuis un Mac aujourd'hui, par un **hub DIY** (ESP32 + nRF24L01+, avec Home
Assistant en option) demain.

Feuille de route : [`Documentation/FEUILLE-DE-ROUTE-HUB-SEUL.md`](Documentation/FEUILLE-DE-ROUTE-HUB-SEUL.md).

## Les trois ensembles

| Ensemble | Dossier | Rôle | Build |
|---|---|---|---|
| **Harmony Native** | `apps/native/` | Charge l'éditeur web officiel de Logitech et remplace `Harmony Desktop` pour le transport USB. Édite avec toutes les options de l'original, mais dépend du cloud. `HARMONY_CAPTURE=1` enregistre ce qui est envoyé à la télécommande. | `cd apps/native && ./build.sh` |
| **Harmony Full** | `apps/full/` | Application SwiftUI autonome : appareils, activités, recherche de codes IR, réglages, fond d'écran, icônes. Sert aussi de répondeur USB hors ligne. Édite les commandes d'un appareil (renommer, supprimer, copier depuis un autre appareil), les rôles chaînes/volume des activités et la réaffectation des boutons — transmis à la synchronisation mais **non vérifiés sur matériel**. Les touches apprises restent locales. Pas de test d'envoi IR réel, de favoris, ni de fonctions liées au compte Logitech. | `cd apps/full && ./build.sh` |
| **Hub DIY** | `esphome/`, `custom_components/`, `homeassistant/`, `Tools/ESP32Controller` | Fait le travail du hub Logitech par radio : appairage, mode hub (`getProvisionInfo`), IR, intégration Home Assistant. **Non testé sur la télécommande réelle.** | ESPHome ou PlatformIO |

Le code USB commun aux deux applications (`HarmonyHID`, `HarmonyIdentify`, `usbreset`) est dans
`apps/shared/`. Le hub reste à la racine (`esphome/`, `custom_components/`, `hacs.json`) parce que
HACS et ESPHome y cherchent leurs fichiers.

Le protocole radio (appairage Unifying, couche HOT) est écrit **une fois**, dans
`esphome/components/harmony_hub/`. Le contrôleur PlatformIO l'inclut depuis là.

## Documentation

- [`PROTOCOL.md`](PROTOCOL.md) : protocole USB.
- [`PROTOCOLE-SYNCHRONISATION.md`](PROTOCOLE-SYNCHRONISATION.md) : synchronisation et ressources.
- [`Documentation/RF/`](Documentation/RF/) : radio, appairage, HOT, plan du hub, câblage.
- [`Documentation/HA/ARCHITECTURE-CONFIG.md`](Documentation/HA/ARCHITECTURE-CONFIG.md) : configuration par Home Assistant.

## Outils de laboratoire

Voir [`Tools/README.md`](Tools/README.md) : contrôleur ESP32, diagnostic, moniteur Raspberry Pi, outils USB.

**Attention matériel.** Un nRF24L01+ PA/LNA ne doit jamais recevoir 5 V sur VCC
(voir [`Tools/ESP32Diagnostic/banc-arduino`](Tools/ESP32Diagnostic/banc-arduino/README.md)).
Que deux nRF24 se parlent ne prouve pas la compatibilité avec la liaison propriétaire de Logitech.

## Divers

- `correctifs/` : archive de correctifs historique (`correctifs.patch.gz`).
