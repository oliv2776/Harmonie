#!/usr/bin/env python3
"""Decodeur de traces serie du hub (une ligne JSON par evenement, 115200 bauds).

Usage : python3 -I Tools/Hub/decoder_trace.py trace.log        (ou : ... < trace.log)
Resume en francais la chronologie de la liaison (appairage, mode, requetes de la telecommande,
ressources servies, erreurs) et signale ce qui sort de l'ordinaire. Les lignes non JSON
(logs ESPHome, bruit) sont ignorees et comptees."""
from __future__ import annotations

import json
import sys
from collections import Counter


def lire(flux):
    ignorees = 0
    for brut in flux:
        brut = brut.strip()
        i = brut.find('{"event"')
        if i < 0:
            ignorees += bool(brut)
            continue
        try:
            yield json.loads(brut[i:])
        except ValueError:
            ignorees += 1
    lire.ignorees = ignorees


def decrire(e: dict) -> str | None:
    ev = e.get("event", "")
    if ev == "HUBPAIR_APPAIRE":
        return f"appairage termine, adresse {e.get('adresse')}"
    if ev == "HUBPAIR_CANAL_FIXE":
        return f"canal radio fixe : {e.get('canal')}"
    if ev in ("HUBLINK_PRET", "HUBPAIR_PRET"):
        return "hub pret : " + ", ".join(f"{k}={v}" for k, v in e.items() if k != "event")
    if ev == "HUBLINK_RECHERCHE" or ev == "HUBPAIR_SILENCE":
        return "recherche de la telecommande (balayage des canaux)"
    if ev == "HUB_PROVISION":
        return f"getProvisionInfo servi : le hub annonce le mode {e.get('mode')}"
    if ev == "HUB_RES":
        return f"ressource : {e.get('action')} ({e.get('trames')} trames)"
    if ev == "HUB_CMD":
        try:
            j = e["json"]
            cmd = j.get("uri") or j.get("cmd") or next(iter(j), "?")
        except (KeyError, TypeError, AttributeError, StopIteration):
            cmd = "?"
        return f"requete de la telecommande type={e.get('type')} compteur={e.get('compteur')} : {cmd}"
    if ev in ("IR_EMIS", "IR_TX_OK"):
        return "emission IR : " + ", ".join(f"{k}={v}" for k, v in e.items() if k != "event")
    if ev == "HOT_ERREUR":
        return f"ERREUR HOT : {e.get('raison')}"
    if ev == "ERROR":
        return f"ERREUR : {e.get('message')}"
    return None


def analyser(evenements) -> tuple[list[str], list[str]]:
    lignes, alertes = [], []
    cpt = Counter()
    mode_servi = res_demandees = erreurs = 0
    for e in evenements:
        cpt[e.get("event", "?")] += 1
        d = decrire(e)
        if d:
            lignes.append(d)
        ev = e.get("event")
        mode_servi += ev == "HUB_PROVISION"
        res_demandees += ev == "HUB_RES"
        erreurs += ev in ("HOT_ERREUR", "ERROR")
        if ev == "HUB_RES" and e.get("action") in ("get404", "get500"):
            alertes.append(f"ressource non servie ({e.get('action')}) : pousser le lot avec harmonie.synchroniser")
        if ev == "HUB_RES" and e.get("action") == "put":
            alertes.append("la telecommande a envoye une ressource (put) que le hub n'a pas conservee")
    if cpt["HUBPAIR_APPAIRE"] == 0 and cpt["HUBLINK_PRET"] == 0:
        alertes.append("aucun appairage ni liaison reprise dans cette trace")
    if cpt["HUB_CMD"] and not mode_servi:
        alertes.append("requetes recues mais getProvisionInfo jamais servi : la telecommande n'est peut-etre pas passee en mode hub")
    if mode_servi and not res_demandees:
        alertes.append("mode hub annonce mais aucune ressource demandee : verifier que la telecommande fait sa synchronisation")
    if erreurs:
        alertes.append(f"{erreurs} erreur(s) dans la trace")
    return lignes, alertes


def main(argv):
    flux = open(argv[1], encoding="utf-8", errors="replace") if len(argv) > 1 else sys.stdin
    evs = list(lire(flux))
    lignes, alertes = analyser(evs)
    for n, l in enumerate(lignes, 1):
        print(f"{n:4d}  {l}")
    print(f"\n{len(evs)} evenements, {lire.ignorees} lignes ignorees")
    for a in alertes:
        print("! " + a)
    return 1 if any("erreur" in a.lower() for a in alertes) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
