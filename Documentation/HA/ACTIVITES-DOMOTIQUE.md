# Activités de la télécommande → domotique Home Assistant

## Chaîne
1. La télécommande envoie `harmony.activityengine?runactivity` au hub (début ou fin).
2. Le hub (`hot_core.h`) met à jour l'état d'activité annoncé à la télécommande et publie le
   capteur **« Activité en cours »** (`sensor.<hub>_activite_en_cours`) : l'Id- de l'activité,
   ou `aucune` à l'arrêt.
3. L'intégration `harmonie` (`activites.py`) suit ce capteur. À chaque changement :
   - elle éteint les appareils Home Assistant de l'activité précédente qui ne servent pas dans
     la nouvelle (commande « Éteindre » de l'appareil) ;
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
À la fin d'un démarrage ou d'une extinction, le hub envoie de lui-même la notification
`harmony.engine?startActivityFinished` (objet HOT type 9 sans bit 0x80, JSON hbus
`{"i":n,"n":"…","d":{"errorCode":"200","errorString":"OK","result":"activityId=X:errorCode=200:errorString=OK"}}`).
Sans elle la télécommande n'affiche pas l'écran de l'activité et ne revient pas à l'accueil
après « Off » (luadraws/hops/launcher.lua, activityFinishedUiCallback ; network/hbus.lua, notifyAll).

## Appareils Home Assistant sur la télécommande
Un appareil HA est envoyé comme une copie complète d'un appareil du lot, avec une carte de
touches (MapList, DeviceButtonMap) : une touche d'écran par commande, `IndexInMenu` = ordre des
commandes. Un appui envoie `control.button?press {deviceId, indexInMenu}` au hub, qui le publie
dans le capteur « Commande reçue » (`n|<json>` ou `n|brut:<hex>` pour la forme compacte) ;
l'intégration appelle le service HA et émet l'événement `harmonie_touche`.
La MapList doit rester sous ~64 Ko : les touches sont ajoutées tant qu'elle reste < 65 300 octets.

## Limites
- Les étapes infrarouges ne sont pas jouées par Home Assistant : c'est le rôle du hub (à faire).
- Au redémarrage de Home Assistant, l'activité en cours est mémorisée sans être rejouée.
- Le menu domotique de la télécommande (`AutomationConfig`, `harmony.automation?*`) n'est pas
  encore géré.

## Acquittement sur la télécommande (2026-12-04)

Le hub envoie à la télécommande les notifications de progression (un nom d'appareil par
appareil de l'activité) puis la notification de fin, au démarrage comme à l'arrêt.
Elle affiche alors l'écran de l'activité, puis revient à l'accueil après « Off ».
Détails du format : Documentation/RF/SYNCHRO-RADIO-PISTES.md.
