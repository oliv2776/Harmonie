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

## Limites
- Les étapes infrarouges ne sont pas jouées par Home Assistant : c'est le rôle du hub (à faire).
- Au redémarrage de Home Assistant, l'activité en cours est mémorisée sans être rejouée.
- Le menu domotique de la télécommande (`AutomationConfig`, `harmony.automation?*`) n'est pas
  encore géré.
