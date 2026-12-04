# Activités de la télécommande → domotique Home Assistant

## Chaîne
1. La télécommande envoie `harmony.activityengine?runactivity` au hub (début ou fin).
2. Le hub (`hot_core.h`) met à jour l'état d'activité annoncé à la télécommande et publie le
   capteur **« Activité en cours »** (`sensor.<hub>_activite_en_cours`) : l'Id- de l'activité,
   ou `aucune` à l'arrêt.
3. L'intégration `harmonie` (`activites.py`) suit ce capteur. À chaque changement :
   - elle éteint les appareils Home Assistant de l'activité précédente qui ne servent pas dans
     la nouvelle (commande « Éteindre » de l'appareil), sauf option « laisser allumé » ;
   - elle joue les étapes Home Assistant de la nouvelle activité, dans l'ordre (luminosité,
     température de couleur ou couleur RVB pour une lumière) ;
   - elle émet l'événement `harmonie_activite` (`activite_id`, `nom`, `action` =
     `demarrage` / `arret`) pour vos propres automatisations.

## Correspondance des identifiants
La télécommande annonce ses activités par leur `Id-`. Le panneau garde ses propres ids ; la
correspondance est calculée à chaque synchronisation (`lot.appliquer(..., ids)`) et stockée
dans `.storage/harmonie.ids`. Une activité créée dans le panneau n'est reconnue qu'après une
synchronisation de la télécommande.

## Fin d'activité (hub → télécommande)
Pendant un démarrage, le hub envoie `harmony.engine?startActivity` (un par appareil de
l'activité, `result = deviceId=<id>:done=<n>:total=<t>` : la télécommande affiche le nom de
chaque appareil), puis `harmony.engine?startActivityFinished` au démarrage comme à l'arrêt.
Ce sont des objets HOT de **type 10** dont la charge est du **JSON brut, sans zlib** : le hal
de la télécommande les passe tels quels à l'interface. Compressées, elles la figent (sablier,
« Off » sans effet). Sans elles, l'écran de l'activité ne s'affiche pas et « Off » ne revient
pas à l'accueil. Détails : `Documentation/RF/SYNCHRO-RADIO-PISTES.md`.

## Activités créées dans le panneau
Une activité créée dans Home Assistant est copiée d'une activité existante (seule forme que la
télécommande accepte), puis :
- ses **rôles** (`Roles`) sont tirés de ses étapes : la télécommande y lit les appareils de
  l'activité (noms affichés au démarrage, liste « Appareils ») ;
- elle reçoit sa **carte de touches** « Activity<id> » (MapList) : une touche d'écran par
  commande de ses appareils Home Assistant, plus des couleurs pour une lumière (Blanc chaud,
  Rouge, Bleu…) ; pour une lumière, **Volume +/−** règle la luminosité et **Sourdine** bascule ;
- son **ordre** sur la télécommande (`ActivityOrder`) suit l'ordre du panneau : glisser-déposer
  les activités par leur poignée ⠿ dans la colonne « Activités » (ou boutons « ← Avancer / Reculer → » de l'éditeur, par exemple sur téléphone).

## Changement d'activité : « laisser allumé »
Par défaut, lancer une autre activité éteint les appareils Home Assistant de la précédente qui
ne servent pas dans la nouvelle. Case **« Laisser ses appareils Home Assistant allumés… »**
dans l'éditeur d'une activité (`keep_on`) : ses appareils restent allumés quand on passe à une
autre activité, et le prochain **« Off »** les éteint.

## Touches de la télécommande → Home Assistant
La télécommande envoie les appuis au hub sous forme binaire compacte (requête HOT
« optimisée », 0 = press, 2 = release, 3 = fire ; octet de champs présents ; varints) ; le hub
publie les appuis (pas les relâchés) dans le capteur « Commande reçue » (`n|brut:<hex>`),
l'intégration les décode (`activites.decoder_brut`), appelle le service HA et émet l'événement
`harmonie_touche`.
- touche d'écran d'un appareil : `deviceId` + `indexInMenu` (ordre des commandes de l'appareil) ;
- touche d'écran d'une activité : `indexInMenu` seul (ordre de `lot.boutons_activite`) ;
- touche physique : `buttonKey` seul (`lot.touches_activite`).

La taille des ressources n'est plus limitée à 64 Ko : une MapList de 73,8 Ko passe par radio
(garde-fou à 256 Ko dans `lot.py`).

## Limites
- Les étapes infrarouges ne sont pas jouées par Home Assistant : c'est le rôle du hub (à faire).
- Au redémarrage de Home Assistant, l'activité en cours est mémorisée sans être rejouée.
- Le menu domotique de la télécommande (`AutomationConfig`, `harmony.automation?*`) n'est pas
  encore géré.
