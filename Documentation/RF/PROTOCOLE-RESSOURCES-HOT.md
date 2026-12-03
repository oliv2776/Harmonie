# Ressources par radio : ce que le firmware dit

Source : Lua décompilé du firmware 4.15.330 (`harmonywebservices/proxy/sync.lua`,
`hal/core/hbus.lua`) et désassemblage de `hal`. **Aucune capture radio réelle** : tout ce
qui suit vient du code, et les points ouverts sont marqués ❓.

## 1. Mode : la télécommande n'est pas dans le même mode que ce que le hub annonce

- Le hub répond à `getProvisionInfo` avec `"mode": 3` (« ce hub est en mode hub »).
  C'est correct : `mode == 3` désigne le hub (« Pimento ») dans tout le code.
- La télécommande se met ensuite elle-même en **mode 4** (« surface »).
- `doSync` : mode 3 → `syncPimento` (c'est le hub qui se synchronise avec Logitech) ;
  **mode 4 → `syncJuniperWithHub`**, la synchronisation de la télécommande avec le hub.
  C'est celle que le hub DIY doit servir.

## 2. Déroulement d'une synchronisation (mode 4)

`syncJuniperWithHub` interroge **neuf** ressources, dans cet ordre, avec la même commande :

| # | Nom | URI |
|---|---|---|
| 1 | ActivityList | `harmony://Account/<compte>/ActivityList` |
| 2 | DeviceList | `harmony://Account/<compte>/DeviceList` |
| 3 | MapList | `harmony://Account/<compte>/MapList?excludeFunctionMaps=true` |
| 4 | Context | `harmony://Remote/<télécommande>/Context` |
| 5 | Settings | `harmony://Account/<compte>/Remote/<télécommande>/Settings` |
| 6 | AutomationConfig | `dynamite://HomeAutomationService/Config/` |
| 7 | ProtocolList | `harmony://Account/<compte>/ProtocolList` |
| 8 | InstallerInfo | `harmony://Account/<compte>/InstallerInfo` |
| 9 | CapabilityList | `harmony://Account/<compte>/CapabilityList` (modes 3 et 4) |

Une réponse manquante ou invalide arrête la synchronisation. Si au moins une ressource a
changé, la télécommande redémarre son moteur (`config_new`).

## 3. Requête `hot.1.proxy.resource?get`

Commande hbus : `{"id":N,"cmd":"hot.1.proxy.resource?get","data":{…},"timeout":180000}`.

`data` contient (✅ lu dans `getResourceListForHub`) :

```json
{"uri":"harmony://…","etag":"<etag local>","hetag":"<etag du hub mémorisé>","name":"ActivityList"}
```

Jusqu'à **4 essais** si la couche transport répond `code 500`, 180 s de délai chacun.

## 4. Réponse attendue

Niveau transport : `{"id":N,"code":200,"msg":"OK","data":{…}}` (déjà produit par `hotRepondre`).
Dans `data` (✅ lu dans `getResourceFromHub`) :

| Champ | Rôle |
|---|---|
| `code` | **chaîne** : `"200"` ressource fournie, `"304"` inchangée, autre = erreur |
| `etag` | version de la ressource ; mémorisée par la télécommande |
| `hetag` | version côté hub, mémorisée aussi |
| `maxAge` | secondes ; la télécommande l'ajoute à l'heure courante |
| `errorCode` | `"202"` = « une autre synchronisation est en cours » (abandon) |
| `resource` | la ressource elle-même (objet JSON) |

- **`"304"`** : la télécommande réutilise sa copie locale et met à jour l'`etag`. C'est la
  réponse la moins chère : après une première synchronisation, tout est en 304 tant que rien
  ne change. Le hub doit donc **comparer l'`etag` reçu au sien**.
- **`InstallerInfo`** : toute réponse dont `code` ≠ `"200"` est acceptée (ressource ignorée).
- Si `code == "200"` mais qu'aucune ressource n'est exploitable, la synchronisation échoue
  (« Resource value not found »).

## 5. Requête `hot.1.proxy.resource?put`

Quand la télécommande modifie une ressource (ordre des activités, icônes, délais, port IR) :
`data` = `{uri, etag, resource, hetag, …}`, 4 essais, 45 s. Réponse (`data.code`) :

| `code` | Effet côté télécommande |
|---|---|
| `"204"` | acceptée : elle garde sa ressource et son propre `etag` |
| `"200"` | le hub renvoie `etag`, `hetag`, `resource` : elle les enregistre |
| `"412"` | conflit (le hub a une version plus récente) : traité comme un conflit de synchro |
| autre | erreur |

## 6. Ce qui reste ouvert ❓

1. **Taille.** Un objet HOT a un index de fragment sur 4 bits et 27 octets par trame, soit
   432 octets sans rebouclage. Les listes (jusqu'à ~100 Ko) ne peuvent pas tenir dans un objet
   si l'index ne reboucle pas. Le firmware a aussi une commande `hot.1.data.resource {file:…}`
   appelée pour `MapList`, `ActivityList`, `DeviceList` et `CapabilityList`
   (`resourceList` dans `sync.lua`) : dans `hal`, elle **lit un fichier local** et l'attache
   à la commande. Je n'ai pas pu établir si c'est un envoi (télécommande → hub) ou si les
   données de ces quatre listes arrivent par un autre chemin. **La capture d'une vraie
   synchronisation tranche ; le hub DIY essaie d'abord la réponse en ligne.**
2. Format exact de la charge utile si `resource` est une chaîne JSON ou un objet.
3. `connect.stateDigest?notify` : la télécommande envoie `{"i":N,"s":digest,"n":nom,"d":param}`
   sans `cmd` ; une réponse n'est probablement pas attendue (non vérifié).
4. Qui fournit `accountId` / `remoteId` : ils viennent de `getProvisionInfo`, donc du hub.

## 7. Conséquences pour le hub

- Servir par `etag` : 304 quand c'est identique (économise presque tout le trafic).
- Prévoir des réponses de plusieurs milliers d'octets, donc une sortie **progressive**
  (le FIFO d'ACK du nRF24 ne tient que 3 trames).
- Conserver le lot en mémoire du hub (86 Ko pour `DeviceList`) ; l'envoi par Home Assistant
  doit être refait après un redémarrage tant qu'il n'est pas persisté.
