# Logos de marques — non intégrés

Ces sept logos (YouTube, Arte, PS2, PS one, Xbox, GameCube, Jellyfin) ont été
créés pour l'application, puis **retirés du catalogue**.

## Pourquoi

Une icône d'activité n'apparaît sur la télécommande que si son image y a été
transmise. Logitech prévoit ce cas — le réglage `UserImages` accepte cinq
images — mais l'envoi passe **exclusivement par son service** :

```js
POST https://svcs.myharmony.com/.../json2/Account/<id>/UploadFileToS3Bucket
{ "contentType": "image/png",
  "imageDataAsBase64String": "<base64>",
  "key": "UserImages/100/<guid>_small.png" }
```

Ce service a fermé en 2025. Sans lui, aucune image personnelle ne peut
atteindre le firmware, et une activité pointant vers une image inconnue
retombe sur l'icône par défaut.

Les 113 icônes d'origine, elles, sont dans le firmware : elles fonctionnent
hors ligne. C'est pourquoi seules celles-là sont proposées.

## Contenu

`logo-youtube.png`, `logo-arte.png`, `logo-ps2.png`, `logo-psone.png`,
`logo-xbox.png`, `logo-gamecube.png`, `logo-jellyfin.png` — 86×86, fond
transparent. Conservés ici à titre de référence : ils redeviendraient
utilisables si une voie d'envoi vers la télécommande était découverte.
