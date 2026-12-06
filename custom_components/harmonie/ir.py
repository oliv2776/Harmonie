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


def sequence_aide(lot: dict, activite: str | int | None) -> list[tuple]:
    """Bouton Aide de la télécommande (harmony.engine?helpDiscretes) : comme le hub Harmony,
    on renvoie les codes DISCRETS de l'activité, sans tenir compte de l'état supposé : allumage
    (PowerOnActions seulement ; un appareil à bascule pourrait s'éteindre), délai, entrées."""
    apps = appareils_ir(lot)
    roles = sorted(_roles(lot, activite), key=lambda r: r.get("PowerOnOrder") or 0)
    etapes: list[tuple] = []
    delai = 0
    for r in roles:
        app = apps.get(r["DeviceId-"])
        if app is None:
            continue
        on = app["power"].get("PowerOnActions")
        if on or est_apple_tv(app):
            etapes.append(("alim", r["DeviceId-"], True, _actions(on, r["DeviceId-"])))
            delai = max(delai, int(app["power"].get("PowerOnDelay") or 0))
    entrees = []
    for r in roles:
        entrees += _entree(apps.get(r["DeviceId-"]), r["DeviceId-"], (r.get("SelectedInput") or {}).get("Name"))
    if entrees and delai:
        etapes.append(("pause", min(delai, 10000)))
    return etapes + entrees


def sequence_aide_appareil(lot: dict, dev_id: int, etat: str, valeur: str) -> list[tuple]:
    """Aide, appareil par appareil (harmony.engine?helpSync) : la personne a répondu « non »
    (« la télé n'est pas allumée », « pas sur la bonne entrée »). Ici la bascule est permise,
    puisque l'appareil n'est justement pas dans l'état voulu."""
    app = appareils_ir(lot).get(dev_id)
    if app is None:
        return []
    if etat == "Power":
        return _allumer(app, dev_id) if valeur != "Off" else _eteindre(app, dev_id)
    if etat == "Input":
        return _entree(app, dev_id, valeur)
    return []


def _entree(app: dict | None, dev_id: int, nom: str | None) -> list[tuple]:
    if not app or not nom:
        return []
    entree = next((i for i in app["input"].get("Inputs") or [] if i.get("InputName") == nom), None)
    return _actions(entree.get("Actions"), dev_id) if entree else []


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


# ------------------------------------------------------------------ touches d'écran

def boutons_ecran(lot: dict, activite: str | int | None) -> list[dict]:
    """Touches d'écran d'une activité du lot (SoftRemoteButton de son ActivityButtonMap),
    dans l'ordre de IndexInMenu : [{"index", "device" (Id-), "command", "label"}]."""
    out = []
    if activite is None:
        return out
    for m in (_ressource(lot, "/MapList") or {}).get("ButtonMaps", []):
        if m.get("__type") != "ActivityButtonMap" or str(m.get("ActivityId-")) != str(activite):
            continue
        for b in m.get("Buttons") or []:
            mi = b.get("MenuItem") or {}
            act = b.get("ButtonAction") or {}
            if "SoftRemoteButton" in str(b.get("__type")) and isinstance(mi.get("IndexInMenu"), int):
                out.append({"index": mi["IndexInMenu"], "device": act.get("DeviceId-"),
                            "command": act.get("CommandName"), "label": b.get("TextOnRemote") or act.get("CommandName")})
    return sorted(out, key=lambda x: x["index"])


def bouton_ecran(lot: dict, activite: str | int | None, index: int) -> tuple | None:
    """Touche d'écran n° `index` d'une activité du lot → (Id- de l'appareil, commande)."""
    b = next((x for x in boutons_ecran(lot, activite) if x["index"] == index), None)
    return (b["device"], b["command"]) if b and b["device"] is not None and b["command"] else None


# ------------------------------------------------------------------ séquence personnalisée
#
# Étapes du panneau pour un appareil du lot : commande « Allumer », « Éteindre »,
# « Entrée : <nom> », « App : <nom> » (Apple TV), ou nom d'une commande IR ; « delay » (ms) après.

ALLUMER, ETEINDRE, ENTREE, APP = "Allumer", "Éteindre", "Entrée : ", "App : "


def sequence_lot(lot: dict, activite: str | int | None) -> list[dict]:
    """Séquence de la télécommande (rôles du lot) traduite en étapes du panneau."""
    apps = appareils_ir(lot)
    roles = sorted(_roles(lot, activite), key=lambda r: r.get("PowerOnOrder") or 0)
    etapes, delai = [], 0
    for r in roles:
        d = r["DeviceId-"]
        if d in apps:
            etapes.append({"device": f"d{d}", "command": ALLUMER})
            delai = max(delai, int(apps[d]["power"].get("PowerOnDelay") or 0))
    if etapes and delai:
        etapes[-1]["delay"] = min(delai, 10000)
    for r in roles:
        nom = (r.get("SelectedInput") or {}).get("Name")
        if nom and r["DeviceId-"] in apps:
            etapes.append({"device": f"d{r['DeviceId-']}", "command": ENTREE + nom})
    return etapes


def sequence_perso(lot: dict, etapes: list[tuple], allumes: set) -> list[tuple]:
    """Étapes à jouer pour une séquence personnalisée. `etapes` : (Id- du lot ou None, commande,
    délai ms, appel HA ou None). Les appareils du lot allumés qui ne figurent pas dans la
    séquence sont éteints d'abord ; « Allumer » est sauté pour un appareil déjà allumé."""
    apps = appareils_ir(lot)
    voulus = {e[0] for e in etapes if e[0] is not None}
    out: list[tuple] = []
    for dev_id in sorted(allumes - voulus, key=str):
        if dev_id in apps:
            out += _eteindre(apps[dev_id], dev_id)
        allumes.discard(dev_id)
    for dev_id, cmd, delai, appel in etapes:
        if dev_id is None:
            if appel:
                out.append(("ha", appel))
        elif dev_id not in apps:
            continue
        elif cmd == ALLUMER or (cmd == "Power" and "Power" not in apps[dev_id].get("commandes", {})):
            # « Power » sans commande de ce nom : étape par défaut d'anciens panneaux → allumer
            if dev_id in allumes:
                continue
            out += _allumer(apps[dev_id], dev_id)
            allumes.add(dev_id)
        elif cmd == ETEINDRE:
            out += _eteindre(apps[dev_id], dev_id)
            allumes.discard(dev_id)
        elif cmd.startswith(ENTREE):
            nom = cmd[len(ENTREE):]
            entree = next((i for i in apps[dev_id]["input"].get("Inputs") or [] if i.get("InputName") == nom), None)
            out += _actions((entree or {}).get("Actions"), dev_id) if entree else [("ir", dev_id, nom)]
        elif cmd.startswith(APP):
            out.append(("app", dev_id, cmd[len(APP):]))
        else:
            out.append(("ir", dev_id, cmd))
        if delai:
            out.append(("pause", min(int(delai), 30000)))
    return out


# Pictogrammes intégrés à la télécommande (luadraws/appscommon/asset/commands/<FunctionId>.png).
# Une touche d'écran n'affiche que ceux-là : son ButtonImagePath est ignoré par le firmware
# (hops/style.lua, newCommandButton : type(...) == string, comparé à la table string, toujours faux).
ICONES_TELECOMMANDE = {
    2: 'Avance rapide',
    4: 'Lecture (contour)',
    5: 'Retour rapide',
    6: 'Stop (contour)',
    7: 'A vert',
    8: 'B rouge',
    9: 'X bleu',
    10: 'Y jaune',
    14: 'Lecture',
    32: 'A (carré)',
    33: 'Plus',
    36: "Format d'image",
    37: 'Casque',
    38: 'B (carré)',
    39: 'Retour (flèche ronde)',
    40: 'Stop',
    41: 'Guide (livre)',
    42: 'Luminosité +',
    43: 'Luminosité −',
    44: 'Recherche de fichier',
    49: 'C (carré)',
    53: 'Rond (PlayStation)',
    57: 'Croix (PlayStation)',
    58: 'D (carré)',
    62: 'Bas',
    63: 'Gauche',
    64: 'Droite',
    65: 'Haut',
    66: 'Disque',
    67: 'Disque 1',
    68: 'Disque 2',
    69: 'Disque 3',
    70: 'Disque 4',
    71: 'Disque 5',
    72: 'Disque 6',
    74: 'Éjecter',
    75: 'Entrée / source',
    76: 'Suivant (double flèche)',
    77: 'Favori (étoile)',
    80: 'Pas à pas',
    83: 'Carré vert',
    85: 'Info',
    88: 'Télé',
    89: 'Windows',
    90: 'Liste',
    91: 'Sourdine',
    92: 'Musique (note)',
    93: 'Photos',
    94: 'Radio',
    96: 'Film (pellicule)',
    101: 'Lecture (cercle)',
    104: 'Chaîne − (chevron bas)',
    105: 'Chaîne + (chevron haut)',
    106: 'Pause',
    112: "Image dans l'image",
    113: 'Lecture / pause',
    114: 'Éteindre (rouge)',
    115: 'Allumer (vert)',
    116: 'Marche / arrêt',
    125: 'Enregistrer (point rouge)',
    127: 'Carré rouge',
    128: 'Répéter',
    130: 'Retour',
    131: 'Retour rapide (chevrons)',
    135: 'Rechercher (cercle)',
    141: 'Aléatoire',
    142: 'Plein écran',
    143: 'Précédent',
    144: 'Suivant',
    145: 'Veille (lune)',
    147: 'Carré (PlayStation)',
    149: 'Message',
    150: 'Télétexte',
    158: "Je n'aime pas",
    159: "J'aime",
    160: 'Minuteur',
    161: 'TiVo',
    162: 'Enregistrements',
    163: 'Triangle (PlayStation)',
    166: 'Volume −',
    171: 'Volume +',
    172: 'Carré jaune',
    173: 'Loupe',
    193: '3D',
    195: 'Accueil (maison)',
    196: 'Sous-titres (CC)',
    197: 'Liste de lecture',
    200: 'Programme',
    201: 'Réglages (clé)',
    203: 'Xbox',
    204: 'PlayStation',
    207: 'Internet',
    209: 'Options (engrenages)',
    212: 'Vidéo (clap)',
    215: 'Musique (notes)',
    223: 'Décrocher',
    225: 'Raccrocher',
    226: 'Zoom +',
    227: 'Zoom −',
    259: '1 (rond)',
    260: '2 (rond)',
    261: 'Plus (rond)',
    262: 'Moins (rond)',
    267: 'X (rond)',
    268: 'Y (rond)',
    269: 'A (rond)',
    270: 'B (rond)',
}


def infos(lot: dict) -> dict:
    """Ce que le panneau montre du lot : par activité (Id-) sa séquence et ses touches d'écran ;
    par appareil (Id-) ses entrées et si c'est une Apple TV."""
    acts = {}
    for a in (_ressource(lot, "/ActivityList") or {}).get("Activities", []):
        i = a.get("Id-")
        acts[str(i)] = {"sequence": sequence_lot(lot, i),
                        "ecran": [{"label": b["label"], "device": f"d{b['device']}", "command": b["command"]}
                                  for b in boutons_ecran(lot, i)]}
    devs = {str(i): {"inputs": [x.get("InputName") for x in app["input"].get("Inputs") or [] if x.get("InputName")],
                     "apple_tv": est_apple_tv(app)}
            for i, app in appareils_ir(lot).items()}
    fonctions = {}
    for m in (_ressource(lot, "/MapList") or {}).get("ButtonMaps", []):
        for bt in m.get("Buttons") or []:
            x = bt.get("ButtonAction") or {}
            if isinstance(x.get("FunctionId-"), int) and x.get("CommandName"):
                fonctions.setdefault(x["FunctionId-"], x["CommandName"])
    return {"activities": acts, "devices": devs,
            # icônes possibles des touches d'écran : FunctionId- → nom de commande
            # (intégrés d'abord ; ceux du lot sans pictogramme connu ensuite, affichage incertain)
            "icones": [{"id": k, "nom": v} for k, v in sorted(ICONES_TELECOMMANDE.items(), key=lambda kv: kv[1].lower())]
            + [{"id": k, "nom": f"{v} (lot, n° {k})", "lot": True}
               for k, v in sorted(fonctions.items(), key=lambda kv: kv[1].lower()) if k not in ICONES_TELECOMMANDE]}
