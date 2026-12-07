# Garder l'interface de Logitech hors ligne

Objectif : si les serveurs de Logitech ferment, pouvoir encore ouvrir l'éditeur officiel
(celui que charge Harmonie natif).

## Ce qui est vérifié, et ce qui ne l'est pas

- Le 3 décembre 2026, depuis l'infrastructure d'Anthropic (pas depuis ton réseau), la page
  d'entrée `sl.dhg.myharmony.com/desktop/…` répondait (« App Loading ») et le service de
  découverte `svcs.myharmony.com/Discovery/Discovery.svc` répondait lui aussi. C'est tout :
  **je n'ai pas pu tester la connexion à un compte, ni la base d'appareils.**
- Une archive de fichiers statiques ne suffit pas. L'éditeur appelle aussi des services
  (compte, base d'appareils, stockage de la configuration). Sans eux il s'ouvre mais ne peut
  rien charger. Le cache ne remplace donc **pas** le lot de configuration
  (`Documentation/HA/LOT.md`) : il garde l'accès à l'éditeur tant qu'on a un lot à modifier.

## Ce qui existe déjà

La branche `experimental` (et `fusion`, identique) contient `OfflineAssets.swift` : un
schéma `harmonyasset://` qui sert la page depuis le disque et la récupère en ligne une
fois. Son auteur note dans le code que l'interface mise en cache « n'est pas encore
fiable » et ouvre l'éditeur natif à la place. Je ne l'ai donc **pas** reprise dans
`apps/native` : je ne peux pas compiler du Swift ici, et un fichier non testé qui casse le
build de Native serait pire que pas de cache. Les branches sont conservées.

## Ce qui est fourni ici : `Tools/Archive/archiver.py`

Un archiveur Python (bibliothèque standard), testé contre un faux site local
(`python3 -I Tools/Archive/test_archiver.py`). **Non testé contre les vrais serveurs.**

```bash
# 1. Lister ce que Native charge réellement (modules chargés dynamiquement inclus)
HARMONIE_TRACE=1 apps/native/build/"Harmonie natif.app"/Contents/MacOS/HarmonieNatif
#    se connecter, ouvrir l'éditeur, ouvrir quelques écrans, quitter, puis :
grep -o 'https://[^" ]*myharmony[^" ]*' ~/Library/Logs/HarmonieNatif.log | sort -u > urls.txt

# 2. Archiver
python3 Tools/Archive/archiver.py fetch --out archive-logitech --urls urls.txt

# 3. Vérifier ce qui a manqué
python3 -I -c "import json;[print(e['url']) for e in json.load(open('archive-logitech/manifest.json')) if 'sha256' not in e]"

# 4. Resservir en local
python3 Tools/Archive/archiver.py serve archive-logitech
```

Le résultat est un dossier par hôte avec un `manifest.json` (URL, taille, SHA-256).
Les fichiers de Logitech ne doivent **pas** être versionnés dans ce dépôt : les garder à part
(le `.gitignore` exclut `archive-logitech/`).

## Pour que l'archive serve à quelque chose

Il reste à faire, et rien de cela n'est écrit :

1. Dans Native, charger la page depuis `http://127.0.0.1:8080/…` au lieu de Logitech
   (réécriture des URL absolues, comme le fait `OfflineAssets.reecrire`).
2. Simuler les services appelés par l'éditeur (au minimum : ouverture de session, lecture et
   écriture du lot). C'est le gros morceau ; le journal de `HARMONIE_TRACE=1` indique quelles
   requêtes l'éditeur envoie.

Tant que ce n'est pas fait, l'archive est une assurance, pas une solution.
