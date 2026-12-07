# Feuille de route : tout faire depuis le hub, sans Logitech

Objectif : configurer et faire vivre la télécommande **uniquement** par le hub DIY
(ESP32 + Home Assistant), sans l'application Logitech, ni Harmonie natif, ni
Harmonie indé, et sans les serveurs de Logitech.

État du service Logitech : un avis de mai 2025 (cité par un blog et dans
`Documentation/PROJETS-HARMONY.md`) annonce l'arrêt du service et du support du
logiciel Harmony. Je n'ai pas pu vérifier si les serveurs répondent encore aujourd'hui.
**Premier test à faire : lancer Native et voir s'il arrive à se connecter à ton compte.**
- S'il se connecte : la phase 0 (capture) est possible et urgente.
- S'il ne se connecte plus : la source de vérité est ce que **Harmonie indé** a déjà
  produit (son `configuration.json` et les ressources qu'il sert en USB). La phase 0
  consiste alors à sauvegarder ces fichiers et à vérifier leur contenu, sans capture.

Légende : ✅ fait et vérifié · 🟡 écrit, non testé sur le matériel · ⬜ à faire · ❓ inconnu.

## 1. Ce que Logitech fournit aujourd'hui, et son remplaçant

| Fonction fournie par le cloud ou l'app | Remplaçant prévu | État |
|---|---|---|
| Compte, identifiant de compte | `accountId` local donné par le hub (`getProvisionInfo`) | 🟡 |
| Éditeur (activités, appareils, boutons, réglages) | Lot de ressources capturé (phase 0), puis panneau HA (phase 3) | ⬜ |
| Base de codes IR | Codes déjà capturés dans `DeviceList`, bases publiques, apprentissage | 🟡 (Full a `RechercheIR`) |
| Service des ressources (`proxy.resource?get`) | Hub (ESP32) | ⬜ |
| Images d'activités/appareils (`rcbu-prod-ssl-amr.myharmony.com`) | Images locales dans le lot | ⬜ |
| Transport USB | Radio (hub). L'USB reste un secours | ✅ USB / ⬜ radio |
| Mises à jour du firmware | **Non remplaçable** (paquet signé). On fige le firmware 4.15.330 | ✅ constat |

Le dernier point est important : sans serveur Logitech, plus de nouveau firmware.
Le paquet actuel doit être sauvegardé (phase 0).

## 2. Phase 0 — Sauvegarde (urgent)

Si Native se connecte encore (voir plus haut), à faire sur le Mac, **avant** toute autre chose.

1. Lancer Native avec la capture activée :
   `HARMONIE_CAPTURE=1 "build/Harmonie natif.app/Contents/MacOS/HarmonieNatif"`
2. Se connecter, puis **forcer une synchronisation complète** de la télécommande
   (modifier un réglage anodin puis le remettre suffit en général).
3. Extraire les ressources :
   `python3 Tools/USB/extraire-ressources.py ~/Library/Application\ Support/HarmonieNatif/captures/session-*.jsonl sauvegarde/`
4. Contrôler `sauvegarde/RAPPORT.txt` : on attend les six ressources
   (`ActivityList`, `DeviceList`, `MapList`, `ProtocolList`, `Settings`, `Context`).
   Si le rapport dit « aucune ressource trouvée », m'envoyer la ligne `EXEC`/`TRAME`
   du journal `~/Library/Logs/HarmonieNatif.log` : le chemin de synchro est alors
   différent de ce que le dépôt documente et l'outil doit être adapté.
5. Sauvegarder aussi, à la main :
   - le **paquet de firmware** (.hfw2) de la version installée ;
   - les **images** d'activités/appareils utilisées (les ressources pointent vers
     le serveur d'images de Logitech) ;
   - la liste des **appareils avec leurs codes IR** (déjà dans `DeviceList`) ;
   - la sortie de `Tools/USB/harmony-fs.py` sur la télécommande (copie des fichiers locaux) ;
   - une capture complète **d'un appairage et d'une synchro avec la vraie Hub
     Logitech**, si tu la possèdes encore : c'est la seule référence pour la radio.
6. Mettre le tout dans un dépôt privé (les ressources contiennent le compte et
   l'adresse e-mail : ne pas les publier).

Critère de sortie : un dossier `sauvegarde/` qui contient les six ressources et
leur `index.json`, relu à la main.

## 3. Phase 1 — Lot de configuration neutre, rejouable en USB

But : ne plus dépendre du cloud **même avant** que la radio marche.

1. Définir le « lot » : un dossier avec les ressources JSON, leurs `etag`, les images
   et un `manifest.json` (identifiants de compte et de télécommande).
2. Faire charger ce lot par `Repondeur.swift` (Harmonie indé) à la place de la
   configuration qu'il fabrique. Full sert alors de répondeur USB hors ligne.
3. Test d'acceptation : télécommande débranchée du réseau, synchro USB depuis le
   lot, activités et appareils inchangés sur la télécommande.

Pourquoi passer par Full ici : son répondeur sait déjà servir les six ressources
(vérifié d'après `PROTOCOLE-SYNCHRONISATION.md`). C'est le chemin le plus court pour
prouver que le lot est complet. On ne s'en sert pas comme éditeur.

## 4. Phase 2 — Le hub sert le lot par radio

Prérequis : l'appairage et `getProvisionInfo` marchent sur le matériel (🟡).

| Étape | Contenu | Critère de réussite |
|---|---|---|
| 2.1 | Appairage (Menu + Volume muet), traces `HUB_PROVISION` | La télécommande accepte le hub et ne revient pas en mode standalone |
| 2.2 | Capturer la vraie demande `proxy.resource?get` (nom exact, forme) | Trace brute enregistrée |
| 2.3 | Servir **Settings** (petite ressource) | Un réglage changé dans le lot apparaît sur l'écran |
| 2.4 | Mesurer le débit (DeviceList ≈ 86 Ko, ~4000 trames) | Durée et taux d'erreur notés ; décider du découpage/reprise |
| 2.5 | Servir `ActivityList`, `DeviceList`, `MapList`, `ProtocolList`, `Context` | Synchro complète sans erreur |
| 2.6 | Traiter `proxy.resource?put`, `rf.info`, `connect.stateDigest?notify` | Un changement fait **sur** la télécommande (ordre d'activités, délai, port IR) est conservé après resynchro |
| 2.7 | Images et fond d'écran par radio | Fond d'écran reçu sans USB |

Risque connu : `cleanDataFolder` peut effacer les données locales lors du passage en
mode hub (voir `analyse/propositions/` dans le dépôt du firmware). Faire la
sauvegarde de phase 0 **avant** l'étape 2.1.

## 5. Phase 3 — Éditer depuis Home Assistant

Le panneau existe déjà (onglets Activités, Appareils, Boutons, Réglages, Fond
d'écran). Ce qui manque est de le brancher sur le lot.

1. Importer le lot de la phase 0 dans HA (✅ écrit : onglet **Lot**, `Documentation/HA/LOT.md`).
2. Vérifier l'aller-retour : lot → panneau → lot doit donner un fichier **identique**
   tant qu'on ne change rien. ✅ testé sur un lot synthétique (`Tools/Lot/`) ; ⬜ à refaire
   sur ta vraie capture avec `Tools/Lot/verifier.py`.
3. Rendre éditable, dans cet ordre : réglages (les 13 clés, plus `ActivityPressDuration`),
   ordre et noms des activités, boutons, appareils, délais, port IR, icônes.
4. Régénérer les `etag` à chaque modification, puis pousser au hub.
5. Ajout de nouveaux appareils : par apprentissage IR depuis le hub et par import
   depuis une base publique (reprendre la conversion de `RechercheIR.swift`).

Critère de sortie : créer une activité complète depuis HA, la voir sur la
télécommande après synchro radio.

Limite à garder en tête : l'éditeur de Logitech reste la seule référence de toutes
les options. Tout champ du lot que le panneau ne connaît pas doit être **conservé tel
quel**, pas supprimé.

## 6. Phase 4 — Émission IR et moteur d'activités

Aujourd'hui l'émission IR n'est pas validée sur le matériel (`Documentation/RF/PROTOCOLE-HOT.md`).

1. Valider `/ir/ir_send` : une commande par appareil réel.
2. Conversion des codes du format Harmony vers la bibliothèque d'émission (voir
   `DIY_HUB_PLAN.md`).
3. Séquences d'activité : délais, ordre d'allumage, entrées.
4. État : les appareils allumés suivent l'activité courante, exposés dans HA.

## 7. Phase 5 — Retrait des anciens outils

- Native et Full ne servent plus qu'à la récupération (USB). Les garder compilables.
- Documenter la procédure de reprise : réinitialisation, ré-appairage, restauration
  du lot.
- Tests de non-régression : appairage, synchro complète, modification, coupure de
  courant pendant une synchro.

## 8. Ce qui reste incertain

- ❓ Si les ressources passent bien en clair dans les paquets `execute` de la page
  officielle (phase 0, étape 4 le tranche).
- ❓ Le nom exact et la forme de la réponse attendue pour `getProvisionInfo`.
- ❓ Le débit réel de la radio pour 86 Ko.
- ❓ Si le firmware vérifie encore un serveur au démarrage (non observé).
- ❓ La date de fermeture des serveurs : la phase 0 ne doit pas attendre.
- Non remplaçable : toute évolution du firmware (signé).

## 9. Ordre conseillé

Phase 0 maintenant (une soirée) → phase 1 (valide le lot) → phase 2.1 à 2.3 (premier
vrai test radio) → le reste en parallèle : 2.4–2.7, 3 et 4.
