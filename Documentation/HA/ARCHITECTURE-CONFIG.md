# Configurer la télécommande depuis Home Assistant (architecture visée)

Objectif : remplacer l'application officielle (activités, appareils, ajout par
fabricant → type → modèle) par un panneau « Harmony » dans Home Assistant,
sans logiciel sur le Mac.

## Constats qui contraignent le plan
- La télécommande **ne renvoie jamais sa configuration** (README `full-natif`) : la
  configuration doit naître côté serveur, ici Home Assistant.
- Elle **réclame** ses ressources à chaque synchronisation : ActivityList, DeviceList,
  Context, Settings, ProtocolList (≈ 100 Ko JSON au total, dont DeviceList ≈ 86 Ko).
  Harmonie indé les produit déjà (`apps/full/Sources/Modele.swift`, `Repondeur.swift`).
- Côté radio, ces demandes passent par `hot.1.proxy.resource?get/put` (observé, non implémenté).
- Les codes IR viennent des bases publiques déjà converties par Harmonie indé (`RechercheIR.swift`, `ArchiveIR.swift`).

## Composants
1. **Intégration personnalisée `harmonie`** (Python, dépôt `custom_components/`) :
   modèle de configuration (appareils, activités, séquences), stockage dans `.storage`
   de Home Assistant, services (`harmonie.synchroniser`, `harmonie.envoyer_code`).
2. **Panneau latéral « Harmony »** (web component) : onglets Activités / Appareils /
   Touches, assistant d'ajout fabricant → type → modèle, sélecteur d'icônes, séquence
   d'allumage, actions Home Assistant comme « appareils » d'une activité.
3. **Catalogue IR** : fichier statique généré par un script depuis les bases publiques
   (même conversion qu'Harmonie indé), servi par l'intégration.
4. **Hub ESPHome** (`esphome/components/harmonie_hub`) : reçoit la configuration par l'API
   ESPHome (action `pousser_ressource`), la garde en flash et la sert à la télécommande
   quand elle la demande par radio.

## Flux de synchronisation
panneau → intégration (génère les 5 ressources JSON) → API ESPHome → flash du hub →
la télécommande se réveille, demande `hot.1.proxy.resource?get` → le hub répond en
morceaux de 27 octets dans les ACK payload.

## Inconnues à lever avant de construire (par ordre de risque)
1. **Débit** : ≈ 100 Ko en paquets de 27 octets ≈ 4 000 trames ; faisable seulement si la
   télécommande enchaîne les interrogations. À mesurer avec le hub réel.
2. **Format exact des réponses `resource get`** sur radio (identique à USB ?) : à capturer.
3. **Mémoire flash du hub** : 100 Ko à conserver (partition SPIFFS/NVS à prévoir).
4. **Appareils « fantômes »** (touches → déclencheurs Home Assistant) : à vérifier dans le modèle.
5. L'émission IR du hub n'est toujours pas validée matériellement.

## Étapes proposées
A. Déplacer le modèle de configuration (JSON) hors de Swift : spécification commune.
B. Panneau + intégration avec stockage seul (aucune radio) — utilisable pour concevoir.
C. Mesures radio : capturer une demande `resource get` réelle et son débit.
D. Service de ressources dans le hub ; synchronisation de bout en bout.
