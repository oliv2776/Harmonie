# Chaînes favorites de la télécommande

Source : firmware 4.15.330 décompilé (`appscommon/favoritesmanager.lua`, `hops/favoritechannel.lua`,
`appscommon/harmony.lua`, `tasks/setup/apihandler/content.lua`, `tasks/harmonywebservices/proxy/sync.lua`).

## Où vivent les favoris

Pas dans `ActivityList` : trois ressources de contenu, plus deux repères dans la configuration.

| Ressource | URI de synchronisation | Contenu |
|---|---|---|
| `ContentUser` | `content://1.0/user/<id>` | `preferences["<ContentProfileKey>"]["<serviceId>"].stations = [{id: <station>}]` : **la liste ordonnée des favoris** |
| `CD_<ContentProfileKey>` | `content://1.0/device;<DeviceProfileUri>` | `services["<serviceId>"].dialPositions = [{station, number, name?, image?, added?}]` : numéro de chaîne (et nom) de chaque station sur CET appareil |
| `CS_<serviceId>` | `content://1.0/service/<serviceId>` | `channels = [{number, station: {id, shortName}}]` : catalogue du fournisseur (lecture seule côté télécommande) |

Repères : l'activité porte `IsTuningDefault = true` et un rôle `ChannelChangingActivityRole` dont
`DeviceId-` désigne l'appareil qui change les chaînes ; cet appareil porte `ContentProfileKey` et
`DeviceProfileUri` dans `DeviceList`. `serviceId` vaut `{GUID}` quand il n'y a pas de fournisseur (antenne).

## Comment la télécommande les affiche et les modifie

- Nom, numéro et image d'une station : `dialPositions` d'abord (entrée modifiée par l'utilisateur ou
  `added = true` pour une chaîne saisie à la main), puis le catalogue `CS_` pour ce qui manque.
- Ajout manuel (`addUserFavoriteChannel`) : un GUID neuf `station`, une entrée
  `{station, number, added = true}` dans `dialPositions`, `{id = station}` en fin de `stations`.
- Retrait : suppression de l'entrée dans `stations` (et de la `dialPosition` si elle a été ajoutée à la main).
- Enregistrement : `putFavoritesConfig` renvoie `ContentUser` (et `CD_…` si les numéros ont changé).

## Ce que fait le projet (`custom_components/harmonie/lot.py`)

- `vers_config` expose `favorites = [{id: station, name, channel}]` pour chaque activité de changement de chaîne.
- `appliquer` réécrit `stations` et `dialPositions` **seulement si la liste a changé** et **seulement si le lot
  contient déjà** `ContentUser` et `CD_<clé>` : on n'invente pas ces ressources (id d'utilisateur, URI de profil).
- Aller-retour testé (`Tools/Lot/test_lot.py`, classe `Favoris`) sur un lot **synthétique** ; rien n'est vérifié
  sur une vraie télécommande.

## Reste à vérifier

1. Une capture de synchronisation (Native `HARMONIE_CAPTURE=1`) d'un compte qui a des favoris : confirmer les URI exactes,
   le champ `id` des ressources et si le lot capturé contient bien `ContentUser` / `CD_` / `CS_`.
2. Créer `ContentUser` / `CD_` quand le compte n'en a pas (activité sans favoris au départ).
3. Le numéro envoyé à l'appareil : la télécommande le tape chiffre par chiffre sur l'appareil du rôle de chaînes.
