"""Aperçu d'une synchronisation : ce qui a changé depuis la dernière envoyée à la télécommande.

Idée reprise de RE-HARMONY (montrer chaque changement avant d'écrire). On compare des
résumés lisibles de la configuration du panneau (`resume`), gardés à chaque synchro réussie,
et les empreintes des ressources que le hub servira.
"""
from __future__ import annotations

import hashlib
import json


def _h(v) -> str:
    return hashlib.sha1(json.dumps(v, sort_keys=True, ensure_ascii=False).encode()).hexdigest()[:10]


def resume(cfg: dict) -> dict:
    """Vue comparable de la configuration : noms plutôt qu'identifiants, images réduites à
    une empreinte."""
    devs = {d.get("id"): d for d in cfg.get("devices") or []}

    def nom_app(i):
        return (devs.get(i) or {}).get("name") or "?"
    appareils = {}
    for d in cfg.get("devices") or []:
        appareils[d.get("id")] = {
            "nom": d.get("name") or " ".join(x for x in (d.get("maker"), d.get("model")) if x) or "(sans nom)",
            "commandes": {c.get("name"): _h([c.get("keycode"), c.get("ir")]) for c in d.get("commands") or []},
            "entrees": [i.get("name") for i in d.get("inputs") or []],
            "alim": _h(d.get("power") or {}),
        }
    activites = {}
    for a in cfg.get("activities") or []:
        activites[a.get("id")] = {
            "nom": a.get("name") or "(sans nom)",
            "etapes": [f"{nom_app(s.get('device'))} : {s.get('command')}" for s in a.get("steps") or []],
            "ecran": [b.get("label") for b in a.get("screen") or []] if isinstance(a.get("screen"), list) else None,
            "favoris": [f.get("name") for f in a.get("favorites") or []],
            "image": _h([a.get("icon"), a.get("image")]),
            "fav": a.get("fav"),
            "roles": _h(a.get("roles") or {}),
        }
    wp = cfg.get("wallpaper") or {}
    return {
        "appareils": appareils,
        "ordre": [a.get("id") for a in cfg.get("activities") or []],
        "activites": activites,
        "reglages": dict(cfg.get("settings") or {}),
        "fond": _h([wp.get("key"), wp.get("image")]) if wp else None,
        "favoris": [f.get("label") for f in cfg.get("favoris") or []],
    }


def _liste(avant: list, apres: list, quoi: str) -> list[str]:
    out = []
    plus = [x for x in apres if x not in avant]
    moins = [x for x in avant if x not in apres]
    if plus:
        out.append(f"{quoi} ajouté(s) : " + ", ".join(map(str, plus[:8])) + (" …" if len(plus) > 8 else ""))
    if moins:
        out.append(f"{quoi} retiré(s) : " + ", ".join(map(str, moins[:8])) + (" …" if len(moins) > 8 else ""))
    if not plus and not moins and avant != apres:
        out.append(f"{quoi} : ordre changé")
    return out


def differences(avant: dict | None, apres: dict) -> list[str]:
    """Changements lisibles, du plus visible au plus fin."""
    if not avant:
        return ["Première synchronisation depuis Home Assistant : toute la configuration est envoyée."]
    out: list[str] = []
    a_av, a_ap = avant.get("appareils", {}), apres.get("appareils", {})
    for i in a_ap.keys() - a_av.keys():
        out.append(f"Appareil ajouté : {a_ap[i]['nom']} ({len(a_ap[i]['commandes'])} commandes)")
    for i in a_av.keys() - a_ap.keys():
        out.append(f"Appareil retiré : {a_av[i]['nom']}")
    for i in a_ap.keys() & a_av.keys():
        x, y = a_av[i], a_ap[i]
        nom = y["nom"]
        if x["nom"] != y["nom"]:
            out.append(f"Appareil renommé : {x['nom']} → {y['nom']}")
        cx, cy = x["commandes"], y["commandes"]
        out += [f"{nom} — {l}" for l in _liste(list(cx), list(cy), "commande")]
        modif = [c for c in cy if c in cx and cx[c] != cy[c]]
        if modif:
            out.append(f"{nom} — code changé : " + ", ".join(modif[:8]))
        out += [f"{nom} — {l}" for l in _liste(x["entrees"], y["entrees"], "entrée")]
        if x["alim"] != y["alim"]:
            out.append(f"{nom} — commandes d'alimentation changées")
    v_av, v_ap = avant.get("activites", {}), apres.get("activites", {})
    for i in v_ap.keys() - v_av.keys():
        out.append(f"Activité ajoutée : {v_ap[i]['nom']}")
    for i in v_av.keys() - v_ap.keys():
        out.append(f"Activité retirée : {v_av[i]['nom']}")
    for i in v_ap.keys() & v_av.keys():
        x, y = v_av[i], v_ap[i]
        nom = y["nom"]
        if x["nom"] != y["nom"]:
            out.append(f"Activité renommée : {x['nom']} → {y['nom']}")
        if x["etapes"] != y["etapes"]:
            out.append(f"{nom} — séquence de démarrage changée")
        if x["ecran"] != y["ecran"]:
            out.append(f"{nom} — touches d'écran changées")
        out += [f"{nom} — {l}" for l in _liste(x["favoris"], y["favoris"], "chaîne favorite")]
        if x["image"] != y["image"]:
            out.append(f"{nom} — icône changée")
        if x["fav"] != y["fav"] or x["roles"] != y["roles"]:
            out.append(f"{nom} — réglages de l'activité changés")
    ordre_av = [i for i in avant.get("ordre", []) if i in v_ap]
    ordre_ap = [i for i in apres.get("ordre", []) if i in v_av]
    if ordre_av != ordre_ap:
        out.append("Ordre des activités changé")
    r_av, r_ap = avant.get("reglages", {}), apres.get("reglages", {})
    for k in sorted(r_ap.keys() | r_av.keys()):
        if r_av.get(k) != r_ap.get(k):
            out.append(f"Réglage {k} : {r_av.get(k, 'inchangé')} → {r_ap.get(k, 'inchangé')}")
    if avant.get("fond") != apres.get("fond"):
        out.append("Fond d'écran changé")
    out += _liste(avant.get("favoris", []), apres.get("favoris", []), "Favori")
    return out


def ressources(avant: dict | None, apres: dict) -> list[dict]:
    """Ressources que la télécommande téléchargera : {uri: etag} de la dernière synchro et de
    celle-ci → [{"nom", "etat"}]."""
    avant = avant or {}
    out = []
    for uri, etag in apres.items():
        if uri not in avant:
            out.append({"nom": nom_ressource(uri), "etat": "nouvelle"})
        elif avant[uri] != etag:
            out.append({"nom": nom_ressource(uri), "etat": "modifiée"})
    for uri in sorted(avant.keys() - apres.keys()):
        out.append({"nom": nom_ressource(uri), "etat": "retirée"})
    return out


def nom_ressource(uri: str) -> str:
    """« harmony://Account/42/MapList?excludeFunctionMaps=true » → « MapList »."""
    return uri.split("?", 1)[0].rstrip("/").rsplit("/", 1)[-1] or uri
