#!/usr/bin/env python3
"""Reconstitue les ressources envoyées à la télécommande à partir d'une capture
d'Harmonie natif (HARMONIE_CAPTURE=1).

Entrée  : un fichier .jsonl produit par apps/native/Sources/Capture.swift
          (une ligne par appel `execute` : {"t","dev","req","rep"} en hexadécimal).
Sortie  : un dossier contenant
            ecritures/NNN-<chemin>.bin     chaque fichier écrit sur la télécommande
            ecritures/NNN-<chemin>.txt     idem en texte, si c'est de l'UTF-8
            ressources/<Nom>.json          chaque ressource trouvée dans une réponse
                                           `vnd.logitech.response?write`
            ressources/index.json          URI -> {fichier, etag}
            responses.json                 le LOT : {"responses":[{uri, etag, resource}]}, à contrôler avec
                                           Tools/Lot/verifier.py puis à importer dans le panneau HA
            RAPPORT.txt                    ce qui a été trouvé

Format relevé sur l'application officielle (voir apps/shared/HarmonyIdentify.swift) :
  ouverture écriture : FF 01 <seq> 02 80 <chemin> 00 80 57 00 04 <taille BE32>
  accusé + données   : FF 03 <seq> 02 01 <handle> 01 <nb>, complété à 64 octets,
                       puis des paquets de 64 octets : <seq> <len> <données>
  fermeture          : FF 07 <seq> 01 01 <handle>

Usage : extraire-ressources.py <capture.jsonl> <dossier-de-sortie>
"""
import json
import os
import re
import sys
import urllib.parse

MARQUEUR_TAILLE = bytes([0x00, 0x80, 0x57, 0x00, 0x04])


def lire_capture(chemin):
    with open(chemin, encoding="utf-8") as f:
        for ligne in f:
            ligne = ligne.strip()
            if not ligne:
                continue
            try:
                e = json.loads(ligne)
                yield bytes.fromhex(e.get("req", "")), bytes.fromhex(e.get("rep", ""))
            except (ValueError, json.JSONDecodeError):
                continue


def ouverture_ecriture(req):
    """Retourne (chemin, taille) si `req` ouvre un fichier en écriture."""
    if len(req) < 16 or req[0] != 0xFF or req[1] != 0x01:
        return None
    i = req.find(MARQUEUR_TAILLE, 5)
    if i < 0 or i + 5 + 4 > len(req):
        return None
    chemin = req[5:i].decode("utf-8", "replace")
    taille = int.from_bytes(req[i + 5:i + 9], "big")
    return chemin, taille


def blocs_donnees(octets):
    """Découpe en paquets de 64 octets <seq><len><données> et renvoie les données."""
    sortie = bytearray()
    for i in range(0, len(octets) - 1, 64):
        bloc = octets[i:i + 64]
        n = bloc[1]
        if n > 62:
            break
        sortie += bloc[2:2 + n]
    return bytes(sortie)


def reconstituer_ecritures(capture):
    ecritures = []
    courant = None
    for req, _rep in capture:
        if not req:
            continue
        ouv = ouverture_ecriture(req)
        if ouv:
            courant = {"chemin": ouv[0], "taille": ouv[1], "donnees": bytearray()}
            continue
        if courant is None:
            continue
        if req[0] == 0xFF and req[1] == 0x07:
            ecritures.append(courant)
            courant = None
        elif req[0] == 0xFF and req[1] == 0x03:
            courant["donnees"] += blocs_donnees(req[64:])
        elif req[0] != 0xFF:
            courant["donnees"] += blocs_donnees(req)
    if courant is not None:
        ecritures.append(courant)  # session coupée avant la fermeture
    for e in ecritures:
        e["donnees"] = bytes(e["donnees"][:e["taille"]]) if e["taille"] else bytes(e["donnees"])
    return ecritures


def nom_sur(chaine):
    return re.sub(r"[^A-Za-z0-9._-]+", "_", chaine).strip("_")[:80] or "sans-nom"


def extraire_reponses(texte):
    """Dans `...response?write&sessionId=..&responses=<JSON encodé>` -> liste JSON."""
    m = re.search(r"[?&]responses=([^&\s]+)", texte)
    if not m:
        return None
    try:
        return json.loads(urllib.parse.unquote(m.group(1)))
    except json.JSONDecodeError:
        return None


def nom_ressource(uri):
    """harmony://Account/<id>/Remote/<id>/Settings -> Settings (query ignorée)."""
    return nom_sur(uri.split("?")[0].rstrip("/").split("/")[-1])


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    capture, sortie = sys.argv[1], sys.argv[2]
    d_ecr = os.path.join(sortie, "ecritures")
    d_res = os.path.join(sortie, "ressources")
    os.makedirs(d_ecr, exist_ok=True)
    os.makedirs(d_res, exist_ok=True)

    ecritures = reconstituer_ecritures(lire_capture(capture))
    rapport = [f"{len(ecritures)} écriture(s) reconstituée(s)"]
    index = {}
    lot = {}      # URI -> entrée ; la dernière écriture d'une URI l'emporte
    for n, e in enumerate(ecritures, 1):
        base = f"{n:03d}-{nom_sur(e['chemin'])}"
        with open(os.path.join(d_ecr, base + ".bin"), "wb") as f:
            f.write(e["donnees"])
        incomplet = e["taille"] and len(e["donnees"]) < e["taille"]
        try:
            texte = e["donnees"].decode("utf-8")
        except UnicodeDecodeError:
            rapport.append(f"  #{n} {e['chemin']}: {len(e['donnees'])} o (binaire)")
            continue
        with open(os.path.join(d_ecr, base + ".txt"), "w", encoding="utf-8") as f:
            f.write(texte)
        rapport.append(f"  #{n} {e['chemin']}: {len(e['donnees'])}/{e['taille']} o"
                       + (" INCOMPLET" if incomplet else ""))
        reponses = extraire_reponses(texte)
        if not isinstance(reponses, list):
            continue
        for r in reponses:
            if not isinstance(r, dict) or "uri" not in r or "resource" not in r:
                continue
            nom = nom_ressource(r["uri"])
            fichier = f"{nom}.json"
            with open(os.path.join(d_res, fichier), "w", encoding="utf-8") as f:
                json.dump(r["resource"], f, ensure_ascii=False, indent=1)
            index[r["uri"]] = {"fichier": fichier, "etag": r.get("etag")}
            lot[r["uri"]] = {"uri": r["uri"], "etag": r.get("etag"), "resource": r["resource"]}
            rapport.append(f"     ressource {nom} ← {r['uri']}")

    with open(os.path.join(d_res, "index.json"), "w", encoding="utf-8") as f:
        json.dump(index, f, ensure_ascii=False, indent=1)
    with open(os.path.join(sortie, "responses.json"), "w", encoding="utf-8") as f:
        json.dump({"responses": list(lot.values())}, f, ensure_ascii=False)
    if not index:
        rapport.append("Aucune ressource trouvée : la synchro ne passe peut-être pas par "
                       "`response?write` dans cette capture (voir RAPPORT).")
    with open(os.path.join(sortie, "RAPPORT.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(rapport) + "\n")
    print("\n".join(rapport))
    return 0


if __name__ == "__main__":
    sys.exit(main())
