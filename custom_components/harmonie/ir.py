"""Infrarouge : codes Harmony (KeyCode + ProtocolList du lot) → signal brut pour le hub.

En mode hub, la télécommande n'émet pas l'IR des activités : elle envoie au hub
`harmony.activityengine?runactivity` et le hub doit allumer les appareils, régler leurs
entrées et les éteindre. Les touches arrivent en `control.button`. Ce module calcule les
séquences ; l'émission passe par l'action ESPHome `<node>_ir_brut`.

KeyCode : « G:<protocole>:(<début>)(<répété>)(<fin>):<n> ». Chaque groupe est une suite de
jetons séparés par « _ » : « 0x… » = trame IRSegments avec cette valeur (bits de poids fort
d'abord, vérifié sur une télé Sony), « Repeat » = CodeSegments « <protocole> KeyCodeRepeat ».
Le groupe du milieu est envoyé n fois (Sony : 3 trames), sauf s'il ne contient que des
« Repeat » : ce sont les trames d'une touche MAINTENUE (NEC). Les envoyer pour un simple appui
fait croire à un appui long : sur l'Apple TV, OK ouvrait l'édition de l'écran d'accueil au lieu
de l'app (vu le 2026-12-04).
"""
from __future__ import annotations

import re
from typing import Any

MAX_DUREES = 320          # au-delà, le hub refuse
_KEYCODE = re.compile(r"^G:(?P<proto>[^:]+):(?P<groupes>(?:\([^()]*\))+):(?P<n>\d+)$")


def _ressource(lot: dict, nom: str) -> dict | None:
    for r in (lot or {}).get("responses", []):
        if nom in r.get("uri", "") and isinstance(r.get("resource"), dict):
            return r["resource"]
    return None


def protocoles(lot: dict) -> dict[str, dict]:
    """Nom de segment (« Sony 12 Bit », « Toshiba 32 Bit KeyCodeRepeat »…) → (protocole, segment, type)."""
    out: dict[str, Any] = {}
    for p in (_ressource(lot, "/ProtocolList") or {}).get("Protocols", []):
        for s in p.get("IRSegments") or []:
            out[s.get("Name")] = (p, s, "ir")
        for s in p.get("CodeSegments") or []:
            out[s.get("Name")] = (p, s, "code")
    return out


def _atomes(liste) -> list[tuple[bool, int]]:
    return [(a.get("Type") == 1, int(a.get("Value") or 0)) for a in (liste or []) if a.get("Value")]


def _trame(segment: dict, valeur: int | None, padded: bool) -> list[tuple[bool, int]]:
    if valeur is None:                      # CodeSegment : suite fixe
        return _atomes(segment.get("Atoms"))
    t = _atomes(segment.get("Header"))
    pl = segment.get("Payload") or {}
    enc = {e.get("BitType"): _atomes(e.get("Atoms")) for e in pl.get("Encodings") or []}
    nb = int(pl.get("NumberOfBits") or 0)
    if nb <= 0 or 0 not in enc or 1 not in enc:
        raise ValueError("segment sans codage de bits")
    for i in range(nb - 1, -1, -1):
        t += enc[(valeur >> i) & 1]
    t += _atomes(segment.get("Trailer"))
    total = int(segment.get("TotalLength") or 0)
    if total:
        reste = total - sum(d for _, d in t)
        if reste > 0:
            t.append((False, reste))         # trame de durée fixe (Sony 45 ms, NEC 108 ms)
    return t


def encoder(keycode: str, protos: dict) -> tuple[int, list[int]] | None:
    """KeyCode → (kHz, durées marque/silence en µs, en commençant par une marque). None si inconnu."""
    m = _KEYCODE.match(keycode or "")
    if not m:
        return None
    nom = m["proto"]
    if nom not in protos:
        return None
    p, seg, _ = protos[nom]
    padded = bool(p.get("IsPadded"))
    groupes = re.findall(r"\(([^()]*)\)", m["groupes"])
    while len(groupes) < 3:
        groupes.append("")
    n = max(1, int(m["n"]))
    milieu = [x for x in groupes[1].split("_") if x]
    if milieu and all(x == "Repeat" for x in milieu):
        n = 0                                  # appui bref : pas de trames « touche maintenue »

    def jetons(g: str) -> list[tuple[bool, int]]:
        out: list[tuple[bool, int]] = []
        for j in [x for x in g.split("_") if x]:
            if j == "Repeat":
                r = protos.get(nom + " KeyCodeRepeat")
                if r is None:
                    raise ValueError("pas de trame de répétition pour " + nom)
                out += _trame(r[1], None, padded)
            elif j.lower().startswith("0x"):
                out += _trame(seg, int(j, 16), padded)
            else:
                raise ValueError("jeton inconnu " + j)
        return out

    try:
        atomes = jetons(groupes[0]) + jetons(groupes[1]) * n + jetons(groupes[2])
    except ValueError:
        return None
    durees: list[int] = []
    marque = True
    for est_marque, d in atomes:
        if not durees and not est_marque:
            continue                          # silence initial (Sony : codage espace puis marque)
        if durees and est_marque == marque:
            durees[-1] += d                   # deux atomes du même type à la suite : fusion
        else:
            durees.append(d)
            marque = est_marque
    if len(durees) % 2 == 0:
        durees.pop()                          # finir sur une marque
    if not durees or len(durees) > MAX_DUREES:
        return None
    khz = int(round(int(p.get("CarrierFrequency") or 38000) / 1000))
    return khz, durees


# ------------------------------------------------------------------ appareils et activités

def appareils_ir(lot: dict) -> dict[int, dict]:
    """Id- → {"nom", "commandes" {nom: KeyCode}, "power", "input"} pour les appareils IR du lot."""
    out = {}
    for d in (_ressource(lot, "/DeviceList") or {}).get("DevicesWithFeatures", []):
        dev = d.get("Device") or {}
        cmds = {c.get("Name"): c.get("KeyCode") for c in d.get("Commands") or []
                if isinstance(c.get("KeyCode"), str) and c["KeyCode"].startswith("G:")}
        if not cmds:
            continue                          # appareil Home Assistant (KeyCode « ha: »)
        feats = d.get("DeviceFeatures") or []
        out[dev.get("Id-")] = {
            "nom": dev.get("Name"), "commandes": cmds,
            "marque": dev.get("Manufacturer") or "", "modele": dev.get("ModelNumber") or dev.get("Model") or "",
            "power": next((f for f in feats if f.get("__type") == "PowerFeature"), {}),
            "input": next((f for f in feats if f.get("__type") == "InputFeature"), {}),
        }
    return out


def _actions(liste, dev_id: int) -> list[tuple]:
    out = []
    for a in sorted(liste or [], key=lambda x: x.get("Order") or 0):
        if a.get("__type") == "IRPressAction" and a.get("IRCommandName"):
            out.append(("ir", dev_id, a["IRCommandName"]))
        elif a.get("__type") == "IRDelayAction" and a.get("Delay"):
            out.append(("pause", int(a["Delay"])))
    return out


def _allumer(app: dict, dev_id: int) -> list[tuple]:
    """(« alim », appareil, True, actions IR) : un appareil piloté par le réseau (Apple TV)
    s'allume autrement ; les actions IR ne servent qu'à défaut."""
    p = app["power"]
    return [("alim", dev_id, True, _actions(p.get("PowerOnActions") or p.get("PowerToggleActions"), dev_id))]


def _eteindre(app: dict, dev_id: int) -> list[tuple]:
    p = app["power"]
    return [("alim", dev_id, False, _actions(p.get("PowerOffActions") or p.get("PowerToggleActions"), dev_id))]


# Apple TV pilotée par le réseau (intégration Apple TV de Home Assistant, remote.send_command) :
# plus rapide que l'IR. Noms de commandes Harmony → commandes de l'intégration.
COMMANDES_APPLE_TV = {
    "DirectionUp": "up", "DirectionDown": "down", "DirectionLeft": "left", "DirectionRight": "right",
    "Select": "select", "Menu": "menu", "Back": "menu", "Home": "home", "Play": "play",
    "Pause": "pause", "PlayPause": "play_pause", "Stop": "stop", "SkipForward": "skip_forward",
    "SkipBack": "skip_backward", "FastForward": "skip_forward", "Rewind": "skip_backward",
}


def est_apple_tv(app: dict | None) -> bool:
    return bool(app) and app.get("marque", "").lower() == "apple" and "apple tv" in (
        app.get("modele", "") + " " + (app.get("nom") or "")).lower()


def _roles(lot: dict, activite: str | int | None) -> list[dict]:
    if activite is None:
        return []
    for a in (_ressource(lot, "/ActivityList") or {}).get("Activities", []):
        if str(a.get("Id-")) == str(activite):
            return [r for r in a.get("Roles") or [] if r.get("DeviceId-") is not None]
    return []


def sequence_activite(lot: dict, nouvelle: str | None, allumes: set) -> list[tuple]:
    """Étapes IR pour passer à l'activité `nouvelle` (Id- télécommande ; None = tout éteindre).

    Comme le hub Harmony : on éteint les appareils allumés qui ne servent plus, on allume
    ceux qui manquent (ordre PowerOnOrder), on attend leur délai d'allumage, puis on règle
    les entrées. `allumes` (Id- des appareils supposés allumés) est mis à jour sur place."""
    apps = appareils_ir(lot)
    roles = sorted(_roles(lot, nouvelle), key=lambda r: r.get("PowerOnOrder") or 0)
    voulus = [r["DeviceId-"] for r in roles if r["DeviceId-"] in apps]
    etapes: list[tuple] = []
    for dev_id in sorted(allumes - set(voulus), key=str):
        if dev_id in apps:
            etapes += _eteindre(apps[dev_id], dev_id)
        allumes.discard(dev_id)
    delai = 0
    for dev_id in voulus:
        if dev_id not in allumes:
            etapes += _allumer(apps[dev_id], dev_id)
            allumes.add(dev_id)
            delai = max(delai, int(apps[dev_id]["power"].get("PowerOnDelay") or 0))
    entrees = []
    for r in roles:
        nom = (r.get("SelectedInput") or {}).get("Name")
        app = apps.get(r["DeviceId-"])
        if not nom or app is None:
            continue
        entree = next((i for i in app["input"].get("Inputs") or [] if i.get("InputName") == nom), None)
        if entree:
            entrees += _actions(entree.get("Actions"), r["DeviceId-"])
    if entrees:
        if delai:
            etapes.append(("pause", min(delai, 10000)))
        etapes += entrees
    return etapes


def touche_activite(lot: dict, activite: str | int | None, touche: str, longue: bool = False) -> tuple | None:
    """Touche physique pendant une activité → (Id- de l'appareil, commande), d'après
    l'ActivityButtonMap du lot (ex. VolumeUp → ampli, Menu → Apple TV)."""
    if activite is None or not touche:
        return None
    for m in (_ressource(lot, "/MapList") or {}).get("ButtonMaps", []):
        if m.get("__type") != "ActivityButtonMap" or str(m.get("ActivityId-")) != str(activite):
            continue
        for b in m.get("Buttons") or []:
            if b.get("ButtonKey") != touche:
                continue
            act = (b.get("ButtonLongPressAction") if longue else None) or b.get("ButtonAction") or {}
            if act.get("CommandName") and act.get("DeviceId-") is not None:
                return act["DeviceId-"], act["CommandName"]
    return None
