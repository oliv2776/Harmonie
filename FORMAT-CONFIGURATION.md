# Format de configuration de la télécommande Harmony

Document établi par capture du trafic réel entre Harmony Desktop et une
Harmony Ultimate One (modèle 102, firmware 4.15.330), le 30 novembre 2026.
Aucune donnée personnelle n'est reproduite ici (identifiants de compte,
adresse e-mail et URI signées sont remplacés par des jetons).

**Conclusion principale : la configuration n'est pas un format binaire
propriétaire. C'est du JSON, transféré par un mécanisme de proxy HTTP.**

---

## 1. Le mécanisme d'échange

La télécommande expose une API de type HTTP sur le pseudo-fichier `/sys/hlapi` :
on y écrit une URI, la réponse se lit ensuite par crédits de flux.

```
écriture : FF 01 <seq> 02 80 "/sys/hlapi" 00 80 57 00 04 <taille BE32>
lecture  : FF 01 <seq> 02 80 "/sys/hlapi" 00 80 52 00
```

La télécommande **demande** une ressource au moyen des URI du service Logitech :

```
vnd.logitech.proxy/vnd.logitech.request?read&sessionId=<guid>
```

La page (via l'application de bureau) va la chercher chez Logitech, puis la
**réécrit** dans la télécommande, précédée de sa longueur :

```
vnd.logitech.proxy/vnd.logitech.response?write&sessionId=<guid>&responses=<json>
Content-Length: 192995
```

Le corps est **encodé en URL** (`%22` = `"`, `%3A` = `:`, `%7D` = `}`) et
transmis par morceaux de **31 000 octets**, une écriture = un accusé
`FF 03 <seq> 02 01 <handle> 02 <nb paquets BE16>` suivi des paquets de données.

Ordre observé d'une synchronisation complète :

```
1. account?getprovisioninfo         (identification du compte)
2. setup/sync                       (ouverture de session de synchronisation)
3. proxy/request?read  ↔ proxy/response?write     (6 ressources, cf. §2)
4. setup/syncRemoteChanges          (application des changements)
```

Volume mesuré : **216 Ko écrits** vers la télécommande, jusqu'à 32 Ko par
écriture ; **2,1 Mo lus** (crédit de 33 825 paquets).

---

## 2. Les six ressources de la configuration

Chaque réponse est un objet `{"statusCode":"200","uri":"…","etag":"…","resource":{…}}`.

| URI | Contenu | Taille observée |
|---|---|---|
| `harmony://Account/<compte>/ActivityList` | activités (une par entrée) | 1 activité |
| `harmony://Account/<compte>/DeviceList` | appareils, commandes et fonctions | 4 appareils |
| `harmony://Account/<compte>/MapList?excludeFunctionMaps=true` | affectation des touches | 5 `ButtonMaps` |
| `harmony://Remote/<télécommande>/Context` | contexte de session | — |
| `harmony://Account/<compte>/Remote/<télécommande>/Settings` | réglages de la télécommande | 13 réglages |
| `harmony://Account/<compte>/ProtocolList` | **définition des protocoles infrarouges** | 5 protocoles |

---

## 3. La définition infrarouge — `ProtocolList`

C'est la partie qui rend une base de codes externe inutile pour les appareils
déjà présents dans le compte. Un protocole complet :

```jsonc
{
  "Name": "Toshiba 32 Bit",
  "CarrierFrequency": 38000,          // Hz
  "Flags": 4,
  "HoldDelay": 10,
  "IRSegments": [{
    "Name": "Toshiba 32 Bit",
    "Header":  [ {"Type":1,"Value":8990}, {"Type":0,"Value":4490} ],
    "Payload": {
      "EncodingType": 0,
      "Encodings": [ { "Atoms": [ {"Type":1,"Value":568}, {"Type":0,"Value":…} ] } ]
    },
    "TotalLength": 107870,
    "Trailer": [ {"Type":1,"Value":568} ]
  }]
}
```

- **`Atom` = `{Type, Value}`** avec `Type: 1` = marque (émission), `Type: 0` = espace,
  `Value` en **microsecondes**.
- `Header` + `Payload` (encodages des 0 et 1) + `Trailer` suffisent à
  **reconstruire n'importe quel code** du protocole.
- `TotalLength` est la durée totale en nanosecondes de la trame complète.

Protocoles présents sur cette télécommande :

| Protocole | Porteuse | Remarque |
|---|---|---|
| `Sony 12 Bit` | 40 000 Hz | segments décrits par paramètres |
| `Sony 15 Bit` | 40 000 Hz | idem |
| `Sony 20 Bit` | 40 000 Hz | idem |
| `Toshiba 32 Bit` | 38 000 Hz | `Atoms` en clair |
| `Cambridge 32 Bit Dual` | 38 000 Hz | `Atoms` en clair |

---

## 4. Les appareils et leurs commandes — `DeviceList`

```
DevicesWithFeatures[] : { Device, Commands[], DeviceFeatures }
```

Chaque commande porte de quoi produire le signal :

```jsonc
{
  "Name": "PowerToggle",
  "ProtocolId": <id du protocole>,
  "KeyCode": <code>,
  "Parameters": <paramètres du protocole>,
  "IsLearned": false,          // true = code APPRIS depuis une télécommande d'origine
  "DateTaught": null,          // date de l'apprentissage, le cas échéant
  "CommandTypeId": "Back",
  "FunctionGroupId": 10
}
```

`IsLearned` est important : **la télécommande sait apprendre des codes**, ce qui
permet de s'affranchir entièrement d'une base de codes externe pour un appareil
non référencé.

---

## 5. L'affectation des touches — `MapList`

```
ButtonMaps[] : { ButtonMapId, ButtonMapIdentifier, Buttons[], Sequences[]
                 RemoteId-, DeviceId-, SurfaceId- }
```

Chaque `Button` associe une touche à une action :

```jsonc
{ "__type": "ChannelButtonAssignment", "Channel": …, "DeviceId": {…} }
{ "__type": "CommandButtonAssignment", "CommandId": {…},
  "ButtonDoublePressAction": null, "ActionId": 0, "Order": 0 }
```

Le type de l'affectation (`ChannelButtonAssignment`, `CommandButtonAssignment`,
chaîne de séquences) détermine le comportement de la touche.

---

## 6. Ce qu'il faudrait pour fonctionner sans serveur Logitech

| Brique | État après cette analyse |
|---|---|
| Protocole USB (lecture, écriture, séquences, handles) | ✅ maîtrisé et implémenté |
| Mécanisme de transfert (`/sys/hlapi`, proxy, `Content-Length`) | ✅ compris |
| Format des ressources | ✅ **JSON documenté ci-dessus** |
| Définition infrarouge | ✅ **`Atoms` en microsecondes, directement exploitable** |
| Codes des appareils | ✅ lisibles dans le compte, ou **appris** depuis la télécommande d'origine |
| Base de codes externe si besoin | [`irdb`](https://github.com/probonopd/irdb) (3 206 appareils) ou [`Flipper-IRDB`](https://github.com/Lucaslhm/Flipper-IRDB) (CC0) |
| **Remplacement du service** | ❌ reste à faire : répondre aux URI `harmony://` avec un JSON équivalent |

Le travail restant n'est donc plus « décoder un format inconnu » mais
« produire un JSON conforme et le servir localement » — ce qui est une tout
autre difficulté, et une difficulté finie.
