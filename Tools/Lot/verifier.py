#!/usr/bin/env python3
"""Contrôle un lot capturé avant de s'y fier.

Usage : python3 -I Tools/Lot/verifier.py <responses.json>

Vérifie : les six ressources sont présentes, le nombre d'appareils/activités/réglages,
puis l'aller-retour (vue éditable -> lot) qui doit redonner exactement le même lot.
Code de sortie 0 si tout est bon, 1 sinon.
"""
import importlib.util
import json
import os
import sys

ICI = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    "lot", os.path.join(ICI, "..", "..", "custom_components", "harmonie", "lot.py"))
lot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lot)


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    with open(sys.argv[1], "rb") as f:
        try:
            l = lot.lire(f.read())
        except (lot.LotInvalide, ValueError) as err:
            print(f"ERREUR : {err}")
            return 1
    inv = lot.inventaire(l)
    ok = True
    for nom in lot.RESSOURCES:
        present = inv[nom] == 1
        ok &= present
        print(f"  {'ok     ' if present else 'MANQUE '} {nom}")
    print(f"  {inv['appareils']} appareil(s), {inv['activites']} activité(s), {inv['reglages']} réglage(s)")
    if inv["activites"] < 2:
        print("  ATTENTION : moins de 2 activités. Relancer une synchronisation complète avant de capturer.")
    cfg = lot.vers_config(l)
    identique = lot.appliquer(l, cfg) == l
    ok &= identique
    print(f"  aller-retour : {'identique' if identique else 'DIFFÉRENT (un champ est perdu ou modifié)'}")
    if not identique:
        a, b = l, lot.appliquer(l, cfg)
        for ra, rb in zip(a["responses"], b["responses"]):
            if ra != rb:
                print(f"    ressource différente : {ra['uri']}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
