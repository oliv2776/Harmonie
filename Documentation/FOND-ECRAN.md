# Fond d'écran et images personnalisées

Procédure complète, établie et **vérifiée sur le matériel** (le fond Plasma puis
la montagne se sont affichés sur la télécommande).

## 1. Ce que suppose la télécommande

Une image personnalisée n'est pas un simple réglage : la télécommande
**réclame les fichiers à l'hôte** pendant la synchronisation. Relevé dans le
journal, 242 occurrences au total :

```
https://rcbu-prod-ssl-amr.myharmony.com/UserImages/100/<fichier>.png
https://rcbu-prod-ssl-amr.myharmony.com/UserImages/100/<fichier>_small.png
```

L'image et sa vignette sont donc **deux ressources** distinctes à fournir.

## 2. Déposer l'image sur le service Logitech

Se fait depuis la page authentifiée (application `Harmony Native`), par l'API
de la page :

```js
window.app.session.backend.hp.uploadFileToS3Bucket({
  data: { contentType: "image/png",
          imageDataAsBase64String: "<base64>",
          key: "UserImages/100/<fichier>.png" } }, {},
  function(err, res) { /* res.UploadFileToS3BucketResult = URL */ });
```

L'appel prend **trois arguments** : `(paramètres, options, rappel)`.

## 3. Déclarer le fond dans les réglages

```js
getRemoteSettings({data:{accountId:{IsPersisted:true,Value:…},
                         remoteId:{IsPersisted:true,Value:…}}}, {},
  function(err, res) {
    var r = res.GetRemoteSettingsResult.Settings;   // 13 réglages
    // BackgroundImage.Values = ["<fichier>"]
    // UserImages.Values     = ["<fichier>"]
    saveRemoteSettings({data:{accountId:…, remoteId:…, remoteSettings: r}}, {},
      function(e, res) { /* res.SaveRemoteSettingsResult == 1 */ });
  });
```

**Toujours relire après écriture** : un premier essai a renvoyé `1` sans que la
valeur soit réellement enregistrée.

## 4. Format de l'image

| Élément | Valeur |
|---|---|
| Dimensions de l'image | **240 × 320** (écran de la télécommande) |
| Vignette | **60 × 80**, nommée `<fichier>_small.png` |
| Poids utile | **< 20 Ko** — un PNG de 63 Ko provoquait des dizaines d'écritures USB et saturait la télécommande |
| Astuce | quantification à 128 couleurs : 63 Ko → 14 Ko, visuellement identique |

## 5. Pièges rencontrés

- La **page se plante** (E1400, « C'est regrettable ») si les réglages sont
  écrits par l'API de façon répétée. Une écriture, une relecture, pas plus.
- Sans l'entrée dans `UserImages`, la télécommande ignore le fond même si
  `BackgroundImage` est correct.
- Écrire sur une télécommande muette la bloque davantage : interrompre dès le
  premier refus.
- Le champ fichier de l'interface officielle est **caché dans un `div`** ;
  seul un clic sur l'`<img>` de la case ouvre le sélecteur de fichiers.

## 6. En mode full natif

L'hôte peut servir l'image lui-même : c'est ce que fait
`Repondeur.ressourceBinaire()`. L'application propose « Choisir un fond
d'écran… », redimensionne à 240 × 320, crée la vignette et dépose les deux
fichiers dans `images/`. Aucun appel à Logitech n'est alors nécessaire — la
seule inconnue restante est le format de réponse binaire attendu par la
télécommande (`base64` + `body-type: image/png` est une hypothèse).
