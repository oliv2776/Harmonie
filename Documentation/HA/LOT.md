# Le lot de configuration

Le **lot** est la configuration de la télécommande dans la forme exacte où elle la
réclame et où Logitech la lui répondait :

```json
{"responses": [{"uri": "harmony://Account/<id>/DeviceList", "etag": "…", "resource": {…}}, …]}
```

Six ressources : `ActivityList`, `DeviceList`, `MapList`, `ProtocolList`, `Settings`, `Context`.
C'est aussi le format qu'Harmonie indé importe (`Modele.importer`).

## Principe

On ne fabrique **rien de zéro**. On part d'un lot capturé et on applique les changements
par identifiant (`Id-`) : renommer, supprimer, ajouter un appareil ou une activité, changer
un réglage ou le fond d'écran. Tout champ que le code ne connaît pas est conservé tel quel.
Un appareil ou une activité ajoutés reçoivent un identifiant neuf ; une activité est clonée
d'une activité valide, seule forme que la télécommande accepte (comportement repris de Full).

Code : `custom_components/harmonie/lot.py` (bibliothèque standard seulement).

## Chaîne complète

1. Capturer : Native avec `HARMONIE_CAPTURE=1` (voir la feuille de route, phase 0).
2. `python3 Tools/USB/extraire-ressources.py <capture.jsonl> sauvegarde/` produit `sauvegarde/responses.json`.
3. `python3 Tools/Lot/verifier.py sauvegarde/responses.json` : présence des six ressources et
   aller-retour identique. **À faire avant toute modification.**
4. Home Assistant, panneau Harmony, onglet **Lot** : importer `responses.json`.
5. Modifier dans le panneau, puis « Générer les ressources ».
6. Envoi au hub puis service radio : **non implémentés**.

## Ce qui est testé, et ce qui ne l'est pas

Testé (`python3 -I Tools/Lot/test_lot.py` et `test_integration.py`) : aller-retour identique
sur un lot **synthétique**, y compris à travers la validation de l'intégration ; renommage,
suppression, ajout, commandes, réglages, fond d'écran ; l'entrée n'est jamais modifiée.

Non testé : un vrai lot (aucune capture réelle n'a été faite), le panneau dans un vrai
Home Assistant, et le comportement de la télécommande avec un lot régénéré. Le champ
`etag` est renouvelé à chaque génération, comme le fait Harmonie indé.

## Limites connues

- Les images d'activités personnalisées (`ImageKey`) ne sont pas gérées par le panneau.
- Les boutons (`MapList`) sont conservés mais pas encore modifiables.
- Les « appareils » Home Assistant (lumières, prises) du panneau n'ont pas d'équivalent
  dans un lot capturé : ils ne sont pas écrits dans les ressources.
- Un réglage qui n'existe pas dans le lot est ignoré (on ne peut pas en créer).
