#!/usr/bin/env python3
"""Index « fabricant → type de matériel → modèles » pour le sélecteur d'appareils.

L'archive Logitech (pickysysadmin/logitech-harmony-ir-archive) ne donne le type d'un
appareil (`deviceType`) que dans la fiche de chaque modèle : 278 000 fiches, impossible
à lire depuis un navigateur. Ce script les lit une fois et écrit des fichiers compacts
que le panneau charge à la demande :

  types_index.py ARCHIVE_LOCALE SORTIE

ARCHIVE_LOCALE : copie (git clone --depth 1) de l'archive.
SORTIE         : custom_components/harmonie/frontend/types

Un fichier par initiale du dossier du fabricant (`s.json`) :
  { "<dossier>": { "n": <nombre de modèles>, "t": { "<type>": [écarts…] } } }
Les modèles sont repérés par leur POSITION dans devices/<dossier>/index.json ; la liste
de chaque type est triée et codée en écarts successifs (1er = position, suivants = écart
avec le précédent). `n` permet au panneau de détecter une archive modifiée depuis.
"""
import json
import os
import re
import sys


def initiale(dossier):
    c = re.sub(r"[^a-z0-9]", "", dossier.lower())[:1]
    return c or "_"


def ecarts(positions):
    out, prec = [], 0
    for p in sorted(positions):
        out.append(p - prec)
        prec = p
    return out


def decoder(ec):
    out, cur = [], 0
    for e in ec:
        cur += e
        out.append(cur)
    return out


def fabricant(src, dossier):
    d = os.path.join(src, "devices", dossier)
    try:
        with open(os.path.join(d, "index.json"), encoding="utf-8") as f:
            modeles = json.load(f)
    except (OSError, ValueError):
        return None
    par_type = {}
    for pos, m in enumerate(modeles):
        try:
            with open(os.path.join(d, m["f"]), encoding="utf-8") as f:
                t = json.load(f).get("deviceType")
        except (OSError, ValueError, KeyError, TypeError):
            t = None
        par_type.setdefault(str(t if isinstance(t, int) else 0), []).append(pos)
    return {"n": len(modeles), "t": {t: ecarts(p) for t, p in par_type.items()}}


def construire(src, sortie):
    with open(os.path.join(src, "index.json"), encoding="utf-8") as f:
        fabricants = json.load(f)
    os.makedirs(sortie, exist_ok=True)
    for ancien in os.listdir(sortie):
        if ancien.endswith(".json"):
            os.remove(os.path.join(sortie, ancien))
    fichiers = {}
    for mk in fabricants:
        r = fabricant(src, mk["s"])
        if r:
            fichiers.setdefault(initiale(mk["s"]), {})[mk["s"]] = r
    for cle, contenu in fichiers.items():
        with open(os.path.join(sortie, cle + ".json"), "w", encoding="utf-8") as f:
            json.dump(contenu, f, separators=(",", ":"), ensure_ascii=False)
    return {c: len(v) for c, v in fichiers.items()}


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    res = construire(sys.argv[1], sys.argv[2])
    print(sum(res.values()), "fabricants,", len(res), "fichiers")
