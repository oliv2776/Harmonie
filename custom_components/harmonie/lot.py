"""Lot de configuration de la télécommande : lecture, édition, régénération.

Le « lot » est ce que la télécommande réclame à chaque synchronisation : les
ressources `ActivityList`, `DeviceList`, `MapList`, `ProtocolList`, `Settings`,
`Context`. On le garde dans la forme exacte de la réponse proxy de Logitech :

    {"responses": [{"uri": "harmony://Account/<id>/DeviceList",
                    "etag": "…", "resource": {…}}, …]}

C'est aussi le format de la capture que lit Harmony Full (`Modele.importer`), et
celui que `Tools/USB/extraire-ressources.py` produit.

Principe : **on ne fabrique rien de zéro**. On part d'un lot capturé et on y
applique les changements de l'utilisateur, par identifiant (`Id-`), comme le fait
`Modele.construireConfiguration` dans Harmony Full. Tout champ que ce module ne
connaît pas est conservé tel quel. Garantie testée : appliquer à un lot sa propre
vue (`vers_config`) redonne exactement le même lot.

Module sans dépendance (bibliothèque standard seulement).
"""
from __future__ import annotations

import copy
import hashlib
import json
import re
import time
import uuid
from typing import Any

# Icône par défaut d'une activité (identique à Harmony Full).
ICONE_PAR_DEFAUT = "_53469038-7E1C-4241-B9BD-BAE95CC0509C"
PREMIER_ID_APPAREIL = 84028673
PREMIER_ID_ACTIVITE = 54050008

RESSOURCES = ("ActivityList", "DeviceList", "MapList", "ProtocolList", "Settings", "Context")


class LotInvalide(ValueError):
    """Le contenu n'a pas la forme d'un lot."""


# --------------------------------------------------------------------- lecture

def lire(source: str | bytes | dict) -> dict:
    """Accepte du JSON (texte ou octets) ou un dict déjà décodé ; valide la forme."""
    obj = json.loads(source) if isinstance(source, (str, bytes, bytearray)) else source
    if not isinstance(obj, dict) or not isinstance(obj.get("responses"), list):
        raise LotInvalide("clé « responses » absente")
    for r in obj["responses"]:
        if not isinstance(r, dict) or not isinstance(r.get("uri"), str):
            raise LotInvalide("entrée sans « uri »")
    return obj


def _ressource(lot: dict, nom: str) -> tuple[int, dict] | tuple[None, None]:
    """Première ressource dont l'URI contient `nom` (le `Context` ne vient pas de /Account/)."""
    for i, r in enumerate(lot["responses"]):
        res = r.get("resource")
        if nom in r["uri"] and isinstance(res, dict):
            return i, res
    return None, None


def inventaire(lot: dict) -> dict[str, int]:
    """Ce que contient le lot : utile pour vérifier une capture avant de s'y fier."""
    trouve = {}
    for nom in RESSOURCES:
        i, res = _ressource(lot, nom)
        trouve[nom] = 0 if i is None else 1
    _, dl = _ressource(lot, "DeviceList")
    _, al = _ressource(lot, "ActivityList")
    _, st = _ressource(lot, "/Settings")
    trouve["appareils"] = len((dl or {}).get("DevicesWithFeatures", []))
    trouve["activites"] = len((al or {}).get("Activities", []))
    trouve["reglages"] = len((st or {}).get("Settings", []))
    return trouve


# ------------------------------------------------------------ vue éditable (HA)

def _nom_activite(a: dict) -> str:
    return a.get("Name") or a.get("ActivityDisplayName") or ""


def _ordre(a: dict) -> int:
    o = a.get("ActivityOrder")
    return o if isinstance(o, int) else 1 << 30


def vers_config(lot: dict) -> dict:
    """Vue éditable du lot, dans le modèle du panneau Home Assistant.

    Chaque appareil/activité garde son `origin_id` (le `Id-` d'origine) : c'est ce
    qui permet de retrouver le bon élément à l'écriture, quelle que soit sa position.
    """
    devices: list[dict] = []
    _, dl = _ressource(lot, "DeviceList")
    protocoles: dict[int, str] = {}
    _, pl = _ressource(lot, "ProtocolList")
    for p in (pl or {}).get("Protocols", []):
        if isinstance(p.get("Id-"), int) and isinstance(p.get("Name"), str):
            protocoles[p["Id-"]] = p["Name"]
    for dwf in (dl or {}).get("DevicesWithFeatures", []):
        d = dwf.get("Device", {})
        devices.append({
            "id": f"d{d.get('Id-')}",
            "origin_id": d.get("Id-"),
            "name": d.get("Name") or "",
            "maker": d.get("Manufacturer") or "",
            "model": d.get("ModelNumber") or "",
            "commands": [{"name": c.get("Name", ""), "keycode": c.get("KeyCode", ""),
                          "protocol": protocoles.get(c.get("ProtocolId"), "")}
                         for c in dwf.get("Commands", []) if isinstance(c, dict)],
        })
    activities: list[dict] = []
    _, al = _ressource(lot, "ActivityList")
    # dans l'ordre affiché par la télécommande (ActivityOrder), que le panneau permet de changer
    for a in sorted((al or {}).get("Activities", []), key=_ordre):
        activities.append({
            "id": f"a{a.get('Id-')}",
            "origin_id": a.get("Id-"),
            "name": _nom_activite(a),
            "type": a.get("Type"),
            "icon": guid_icone(a.get("Icon")),
            "favorites": _favoris_du_lot(lot, a),
        })
    settings: dict[str, str] = {}
    _, st = _ressource(lot, "/Settings")
    for s in (st or {}).get("Settings", []):
        if isinstance(s.get("Name"), str) and _reglage_simple(s):
            settings[s["Name"]] = _valeur_reglage(s)
    fond = next((_valeur_reglage(s) for s in (st or {}).get("Settings", []) if s.get("Name") == "BackgroundImage"), "")
    return {"devices": devices, "activities": activities, "settings": settings,
            "wallpaper": {"key": fond} if fond else None}



# Réglages jamais lus ni réécrits comme des valeurs simples : UserImages est une LISTE d'images
# (une par fond d'écran) et BackgroundImage passe par cfg["wallpaper"]. Réécrire UserImages avec
# une seule valeur (ici "", lue autrefois dans DefaultValue, qui vaut null) fait demander à la
# télécommande une image sans nom, qui ne revient jamais : synchro figée à 84 %.
REGLAGES_IGNORES = frozenset({"BackgroundImage", "UserImages"})


_GUID = re.compile(r"^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$")


def guid_icone(v) -> str:
    """Icône d'activité au format du panneau (GUID nu). La télécommande écrit « _GUID »."""
    v = v.lstrip("_") if isinstance(v, str) else ""
    return v if _GUID.match(v) else ""


def icone_telecommande(guid: str) -> str:
    return "_" + guid.upper()


BASE_IMAGES = "https://rcbu-prod-ssl-amr.myharmony.com/"


def _cle_image(png_b64: str) -> str:
    """ImageKey d'une image perso envoyée depuis HA. Court exprès : le hub nomme la ressource
    d'après le dernier segment de l'URI (23 caractères max, « a1b2c3d4_small.png » compris)."""
    return "Activity/a" + hashlib.sha256(png_b64.encode()).hexdigest()[:8] + ".png"


def _image_valide(img) -> bool:
    return (isinstance(img, dict) and isinstance(img.get("png"), str) and isinstance(img.get("small"), str)
            and img["png"] != "" and img["small"] != "")


def _poser_image(out: dict, act_lot: dict, img: dict) -> None:
    """Image perso d'une activité : ImageKey + BaseImageUri dans ActivityList, et les deux PNG
    (70 × 70 et _small 40 × 40) ajoutés aux ressources servies par le hub."""
    cle = _cle_image(img["png"])
    act_lot["ImageKey"] = cle
    act_lot["BaseImageUri"] = BASE_IMAGES
    for b64, k in ((img["png"], cle), (img["small"], cle.replace(".png", "_small.png"))):
        uri = BASE_IMAGES + k
        if not any(r.get("uri") == uri for r in out["responses"]):
            out["responses"].append({"uri": uri, "body-type": "image/png", "resource": b64,
                                     "etag": etag_contenu(b64)})


def images_perso(cfg: dict, lot: dict | None) -> list[int]:
    """Activités (origin_id) qui affichent sur la télécommande une image perso (ImageKey),
    tant que leur icône n'a pas été changée dans le panneau. L'image elle-même n'est pas dans
    le lot (elle est sur la télécommande) : le panneau ne peut que le signaler."""
    if not lot:
        return []
    _, al = _ressource(lot, "/ActivityList")
    base = {a.get("Id-"): a for a in (al or {}).get("Activities", [])}
    out = []
    for a in cfg.get("activities", []):
        b = base.get(a.get("origin_id"))
        if (b and b.get("ImageKey") and not _image_valide(a.get("image"))
                and (not a.get("icon") or a["icon"].upper() == guid_icone(b.get("Icon")).upper())):
            out.append(a["origin_id"])
    return out


def completer_icones(cfg: dict, lot: dict | None) -> bool:
    """Remplit l'icône des activités venues du lot restées vides (lues autrefois sans
    comprendre le « _ » de la télécommande). Vrai si cfg a changé."""
    if not lot:
        return False
    _, al = _ressource(lot, "/ActivityList")
    par_id = {a.get("Id-"): guid_icone(a.get("Icon")) for a in (al or {}).get("Activities", [])}
    change = False
    for a in cfg.get("activities", []):
        if isinstance(a.get("origin_id"), int) and not a.get("icon") and par_id.get(a["origin_id"]):
            a["icon"] = par_id[a["origin_id"]]
            change = True
    return change


def _reglage_simple(s: dict) -> bool:
    """Vrai si la valeur du réglage est un texte, un nombre ou un booléen. Les autres
    (objets, listes) ne sont ni affichés ni réécrits : les transformer en texte casserait
    le traitement de la ressource Settings par la télécommande (synchro bloquée à 48 %)."""
    if s.get("Name") in REGLAGES_IGNORES:
        return False
    vals = s.get("Values")
    v = vals[0] if isinstance(vals, list) and vals else s.get("DefaultValue")
    return v is None or isinstance(v, (str, int, float, bool))


def _valeur_reglage(s: dict) -> str:
    """Valeur courante d'un réglage de la ressource Settings : Values[0], à défaut
    DefaultValue (luadraws harmony.lua, getRemoteSettings)."""
    vals = s.get("Values")
    v = vals[0] if isinstance(vals, list) and vals and vals[0] is not None else s.get("DefaultValue")
    if isinstance(v, bool):
        return "true" if v else "false"
    return "" if v is None else str(v)

# ------------------------------------------------------------------ application

def _maintenant_ms() -> int:
    return int(time.time() * 1000)


def _set(d: dict, cle: str, valeur: Any) -> None:
    """Écrit seulement si la valeur diffère de ce que `vers_config` en a montré
    (absent ou nul = chaîne vide) : sans changement, on ne touche à rien."""
    if (d.get(cle) or "") != (valeur or ""):
        d[cle] = valeur


def appliquer(lot: dict, cfg: dict, ids: dict | None = None) -> dict:
    """Retourne un NOUVEAU lot avec les changements de `cfg` ; `lot` n'est pas modifié.

    - appareil/activité présent dans le lot mais absent de `cfg` : retiré ;
    - présent des deux côtés (même `origin_id`) : seuls les champs modifiés changent ;
    - sans `origin_id` : ajouté, avec un identifiant neuf (une activité est clonée
      d'une activité valide, seule forme que la télécommande accepte) ;
    - réglage : seule la valeur par défaut change, et seulement si le réglage existe.

    `ids`, s'il est donné, reçoit la correspondance « Id- de l'activité sur la télécommande »
    (chaîne) → `id` de l'activité dans `cfg` : la télécommande annonce ses activités par Id-.
    """
    out = copy.deepcopy(lot)

    # -- appareils
    nouveaux_ha: list[tuple[int, dict]] = []
    id_appareil: dict[str, int] = {}      # id du panneau → Id- sur la télécommande
    i, dl = _ressource(out, "DeviceList")
    if dl is not None and isinstance(dl.get("DevicesWithFeatures"), list):
        voulus = {d["origin_id"]: d for d in cfg.get("devices", []) if isinstance(d.get("origin_id"), int)}
        restants = []
        for dwf in dl["DevicesWithFeatures"]:
            dev = dwf.get("Device", {})
            nouveau = voulus.get(dev.get("Id-"))
            if nouveau is None:
                continue
            _set(dev, "Name", nouveau.get("name", dev.get("Name")))
            _set(dev, "Manufacturer", nouveau.get("maker", dev.get("Manufacturer")))
            _set(dev, "ModelNumber", nouveau.get("model", dev.get("ModelNumber")))
            dwf["Device"] = dev
            _appliquer_commandes(dwf, nouveau.get("commands"))
            restants.append(dwf)
        # le prochain identifiant doit dépasser TOUS ceux du lot d'origine
        tous = [x.get("Device", {}).get("Id-") for x in lot_liste(lot, "DeviceList", "DevicesWithFeatures")]
        suivant = max([x for x in tous if isinstance(x, int)] or [PREMIER_ID_APPAREIL - 1]) + 1
        # Nouvel appareil : COPIE COMPLÈTE d'un appareil du lot, comme pour les activités. Un appareil
        # réduit à quelques champs fait abandonner en silence le traitement de la DeviceList par la
        # télécommande (synchro figée à 48 %, vu le 2026-12-04). Un appareil Home Assistant
        # (type « ha ») est copié de même ; ses touches sont des commandes « ha:… » que le hub
        # transmet à Home Assistant (activites.py), et il reçoit sa carte de touches (MapList).
        modele = next((x for x in dl["DevicesWithFeatures"] if x.get("Commands")), None)
        for d in cfg.get("devices", []):
            if isinstance(d.get("origin_id"), int):
                id_appareil[d.get("id")] = d["origin_id"]
            if isinstance(d.get("origin_id"), int) or modele is None:
                continue
            id_appareil[d.get("id")] = suivant
            if ids is not None and d.get("id"):
                ids["d" + str(suivant)] = d["id"]
            if d.get("type") == "ha":
                nouveaux_ha.append((suivant, d))
            clone = copy.deepcopy(modele)
            dev = clone["Device"]
            dev["Name"] = d.get("name") or f"{d.get('maker', '')} {d.get('model', '')}".strip()
            dev["Manufacturer"] = d.get("maker", "")
            dev["ModelNumber"] = d.get("model", "")
            dev["Id-"] = suivant
            if "ContentProfileKey" in dev:
                dev["ContentProfileKey"] = suivant
            ms = _maintenant_ms()
            if "DeviceAddedDate" in dev:
                dev["DeviceAddedDate"] = f"/Date({ms}+0000)/"
            gabarit = modele["Commands"][0]
            cmds = []
            for c in d.get("commands", []):
                if c.get("name"):
                    cmd = copy.deepcopy(gabarit)
                    cmd.update({"Name": c["name"], "KeyCode": c.get("keycode", ""), "IsLearned": False,
                                "CommandTypeId": c["name"]})
                    cmds.append(cmd)
            clone["Commands"] = cmds
            for f in clone.get("DeviceFeatures") or []:
                if isinstance(f, dict) and "DeviceId-" in f:
                    f["DeviceId-"] = suivant
            restants.append(clone)
            suivant += 1
        dl["DevicesWithFeatures"] = restants


    # -- activités
    i, al = _ressource(out, "ActivityList")
    nouvelles: list[tuple[dict, dict]] = []      # (activité créée, activité du panneau)
    if al is not None and isinstance(al.get("Activities"), list):
        voulues = {a["origin_id"]: a for a in cfg.get("activities", []) if isinstance(a.get("origin_id"), int)}
        restantes = []
        for a in al["Activities"]:
            nouvelle = voulues.get(a.get("Id-"))
            if nouvelle is None:
                continue
            if nouvelle.get("name", _nom_activite(a)) != _nom_activite(a):
                a["Name"] = nouvelle["name"]
            if nouvelle.get("type") is not None and nouvelle["type"] != a.get("Type"):
                a["Type"] = nouvelle["type"]
            icone = guid_icone(nouvelle.get("icon"))
            if icone and icone.upper() != guid_icone(a.get("Icon")).upper():
                a["Icon"] = icone_telecommande(icone)
                # une image perso (ImageKey, faite avec l'app sur le Mac) passe avant l'icône :
                # sans l'effacer, la télécommande garde l'ancienne image
                a["ImageKey"] = None
            if _image_valide(nouvelle.get("image")):
                _poser_image(out, a, nouvelle["image"])
            if isinstance(nouvelle.get("favorites"), list):
                _ecrire_favoris(out, a, nouvelle["favorites"])
            if isinstance(nouvelle.get("inputs"), dict):
                _poser_entrees(out, a, nouvelle["inputs"], cfg)
            if ids is not None and nouvelle.get("id"):
                ids[str(a.get("Id-"))] = nouvelle["id"]
            restantes.append(a)
        modele = restantes[0] if restantes else None
        ids_roles = [r.get("Id-") for x in lot_liste(lot, "ActivityList", "Activities") for r in x.get("Roles") or []]
        prochain_role = [max([r for r in ids_roles if isinstance(r, int)] or [0]) + 1]
        tous = [x.get("Id-") for x in lot_liste(lot, "ActivityList", "Activities")]
        suivant = max([x for x in tous if isinstance(x, int)] or [PREMIER_ID_ACTIVITE - 1]) + 1
        for a in cfg.get("activities", []):
            if isinstance(a.get("origin_id"), int) or modele is None:
                continue
            clone = copy.deepcopy(modele)
            clone["Id-"] = suivant
            if ids is not None and a.get("id"):
                ids[str(suivant)] = a["id"]
            suivant += 1
            clone["Name"] = a.get("name", "")
            clone["ActivityDisplayName"] = None
            if a.get("type") is not None:
                clone["Type"] = a["type"]
            clone["Icon"] = icone_telecommande(guid_icone(a.get("icon"))) if guid_icone(a.get("icon")) else ICONE_PAR_DEFAUT
            clone["ImageKey"] = None
            clone["BaseImageUri"] = None
            if _image_valide(a.get("image")):
                _poser_image(out, clone, a["image"])
            clone["ActivityOrder"] = max([x.get("ActivityOrder", 0) for x in restantes] or [0]) + 1
            ms = _maintenant_ms()
            clone["DateCreated"] = clone["DateModified"] = f"/Date({ms}+0000)/"
            clone["IsDefault"] = False
            _roles_depuis_etapes(clone, a, id_appareil, prochain_role)
            nouvelles.append((clone, a))
            restantes.append(clone)
        al["Activities"] = restantes
        # ordre : celui du panneau. Les valeurs d'ActivityOrder déjà présentes sont réutilisées
        # (triées) pour qu'un panneau dans l'ordre du lot ne change rien ; les nouvelles suivent.
        par_cfg = {a["origin_id"]: i for i, a in enumerate(cfg.get("activities", [])) if isinstance(a.get("origin_id"), int)}
        rang_nouv = {id(c): i for i, a in enumerate(cfg.get("activities", [])) for c, x in nouvelles if x is a}
        rang = lambda x: par_cfg.get(x.get("Id-"), rang_nouv.get(id(x), 1 << 30))
        valeurs = sorted(x["ActivityOrder"] for x in restantes if isinstance(x.get("ActivityOrder"), int) and id(x) not in rang_nouv)
        valeurs += list(range((valeurs[-1] + 1) if valeurs else 0, ((valeurs[-1] + 1) if valeurs else 0) + len(nouvelles)))
        for x, v in zip(sorted(restantes, key=rang), valeurs):
            x["ActivityOrder"] = v
    # -- favoris d'applis (page Favoris des activités choisies)
    if al is not None and isinstance(al.get("Activities"), list):
        par_origine = {x.get("Id-"): x for x in al["Activities"]}
        actives = []
        for a in cfg.get("activities", []):
            if a.get("fav") not in (1, 2):
                continue
            x = par_origine.get(a.get("origin_id")) if isinstance(a.get("origin_id"), int) else \
                next((c for c, y in nouvelles if y is a), None)
            if x is not None:
                actives.append((x, a))
        _poser_favoris(out, cfg, actives)
    # -- cartes de touches (MapList), bornée par LIMITE_RESSOURCE : on
    # retire celles des appareils/activités disparus, puis les activités créées dans HA passent
    # avant les cartes des appareils HA (place restante)
    presents = ({x.get("Device", {}).get("Id-") for x in dl["DevicesWithFeatures"]}
                if dl is not None and isinstance(dl.get("DevicesWithFeatures"), list) else None)
    if presents is not None:
        _cartes_appareils(out, presents, [])
    if al is not None and isinstance(al.get("Activities"), list):
        _cartes_activites(out, cfg, {x.get("Id-") for x in al["Activities"]}, nouvelles, id_appareil)
    if presents is not None and nouveaux_ha:
        _cartes_appareils(out, presents, nouveaux_ha)

    # -- réglages
    i, st = _ressource(out, "/Settings")
    if st is not None and isinstance(st.get("Settings"), list):
        voulus = {k: v for k, v in (cfg.get("settings") or {}).items() if isinstance(k, str)}
        for s in st["Settings"]:
            nom = s.get("Name")
            if nom in voulus and _reglage_simple(s) and str(voulus[nom]) != _valeur_reglage(s):
                # la télécommande lit Values[1] (Lua) et ne retombe sur DefaultValue que s'il manque
                # (ScreenBrightness arrive avec Values vide)
                if isinstance(s.get("Values"), list):
                    s["Values"] = [str(voulus[nom])] + s["Values"][1:]
                s["DefaultValue"] = str(voulus[nom])
        wp = cfg.get("wallpaper") if isinstance(cfg.get("wallpaper"), dict) else {}
        cle = wp.get("key")
        if isinstance(wp.get("image"), str) and isinstance(wp.get("thumb"), str) and wp["image"] and wp["thumb"]:
            # fond choisi dans le panneau : la télécommande télécharge chaque valeur de UserImages
            # (UserImageBucketUri + clé, puis _small) ; le hub doit donc servir les deux PNG.
            # Clé courte : le hub nomme la ressource d'après le dernier segment (23 car. max).
            cle = "f" + hashlib.sha256(wp["image"].encode()).hexdigest()[:8] + ".png"
            seau = st.get("UserImageBucketUri") or BASE_IMAGES + "UserImages/100/"
            st["UserImageBucketUri"] = seau
            for b64, k in ((wp["image"], cle), (wp["thumb"], cle.replace(".png", "_small.png"))):
                uri = seau + k
                if not any(r.get("uri") == uri for r in out["responses"]):
                    out["responses"].append({"uri": uri, "body-type": "image/png", "resource": b64,
                                             "etag": etag_contenu(b64)})
            for s in st["Settings"]:
                if s.get("Name") == "UserImages":
                    # seule l'image servie par le hub : une valeur sans image fige la synchro
                    s["Values"] = [cle]
        actuel = next((s.get("DefaultValue") for s in st["Settings"] if s.get("Name") == "BackgroundImage"), None)
        if cle and cle != actuel:
            for s in st["Settings"]:
                if s.get("Name") == "BackgroundImage":
                    s["Values"] = [cle]
                    s["DefaultValue"] = cle
                elif s.get("Name") == "UserImages":
                    valeurs = list(s.get("Values") or [])
                    if cle not in valeurs:
                        s["Values"] = valeurs + [cle]
        _servir_logos(out, st, _logos(cfg))
    return out


# ------------------------------------------------------ activités créées dans HA
#
# Une activité créée dans le panneau est copiée d'une activité existante (seule forme que la
# télécommande accepte) ; deux choses ne doivent pas être héritées du modèle :
#  - ses rôles (Roles) : la télécommande y lit les appareils de l'activité (noms affichés au
#    démarrage, liste « Appareils ») ; ils viennent des étapes du panneau ;
#  - sa carte de touches « Activity<id> » : les touches d'écran de l'activité. Un appui envoie
#    control.button?press {indexInMenu} SANS deviceId : Home Assistant retrouve la commande par
#    `boutons_activite`, qui doit donc donner exactement le même ordre que la carte.

# Couleurs proposées pour une lumière Home Assistant (touches d'écran de l'activité).
COULEURS = {
    "Blanc chaud": {"kelvin": 2700}, "Blanc neutre": {"kelvin": 4000}, "Blanc froid": {"kelvin": 6500},
    "Rouge": {"rgb": [255, 0, 0]}, "Orange": {"rgb": [255, 128, 0]}, "Jaune": {"rgb": [255, 220, 0]},
    "Vert": {"rgb": [0, 200, 0]}, "Cyan": {"rgb": [0, 200, 255]}, "Bleu": {"rgb": [0, 64, 255]},
    "Violet": {"rgb": [150, 0, 255]}, "Rose": {"rgb": [255, 64, 160]},
}
# Touches physiques de l'activité pour une lumière : volume → luminosité.
TOUCHES_LUMIERE = {"VolumeUp": "Luminosité +", "VolumeDown": "Luminosité -", "VolumeMute": "Basculer"}


def _appareils_etapes(cfg: dict, act: dict) -> list[dict]:
    """Appareils des étapes de l'activité du panneau, sans doublon, dans l'ordre."""
    par_id = {d.get("id"): d for d in cfg.get("devices", [])}
    vus, out = set(), []
    for s in act.get("steps") or []:
        d = par_id.get(s.get("device"))
        if d is not None and d.get("id") not in vus:
            vus.add(d.get("id"))
            out.append(d)
    return out


def _est_lumiere(d: dict) -> bool:
    return d.get("type") == "ha" and str(d.get("ha_entity") or "").startswith("light.")


def boutons_activite(cfg: dict, act: dict) -> list[tuple[dict, str]]:
    """Touches d'écran d'une activité créée dans HA : (appareil, commande), dans l'ordre de la
    carte « Activity<id> » (indexInMenu = position). Commandes des appareils HA des étapes,
    puis, pour une lumière, les couleurs de COULEURS."""
    out: list[tuple[dict, str]] = []
    for d in _appareils_etapes(cfg, act):
        if d.get("type") != "ha":
            continue
        out += [(d, c["name"]) for c in d.get("commands", []) if c.get("name")]
        if _est_lumiere(d):
            out += [(d, n) for n in COULEURS]
    return out


def touches_activite(cfg: dict, act: dict) -> dict[str, tuple[dict, str]]:
    """Touches physiques d'une activité créée dans HA : nom de touche → (appareil, commande)."""
    out: dict[str, tuple[dict, str]] = {}
    noms = None
    for d in _appareils_etapes(cfg, act):
        if _est_lumiere(d):
            noms = {c.get("name") for c in d.get("commands", [])}
            for touche, cmd in TOUCHES_LUMIERE.items():
                if cmd in noms and touche not in out:
                    out[touche] = (d, cmd)
    return out


def _poser_entrees(lot: dict, act: dict, entrees: dict, cfg: dict) -> None:
    """Entrée choisie dans le panneau pour un appareil d'une activité du lot (« » : aucune) →
    SelectedInput de son rôle, au format de la télécommande. Rien ne change si c'est déjà elle."""
    origine = {d.get("id"): d["origin_id"] for d in cfg.get("devices", []) if isinstance(d.get("origin_id"), int)}
    _, dl = _ressource(lot, "DeviceList")
    for dev, nom in entrees.items():
        did = origine.get(dev)
        role = next((r for r in act.get("Roles") or [] if r.get("DeviceId-") == did), None) if did else None
        if role is None:
            continue
        actuelle = role.get("SelectedInput") if isinstance(role.get("SelectedInput"), dict) else None
        if not nom:
            role["SelectedInput"] = None
            continue
        if actuelle and actuelle.get("Name") == nom:
            continue
        app = next((x for x in (dl or {}).get("DevicesWithFeatures") or []
                    if (x.get("Device") or {}).get("Id-") == did), None)
        feat = next((f for f in (app or {}).get("DeviceFeatures") or [] if f.get("__type") == "InputFeature"), None)
        entree = next((i for i in (feat or {}).get("Inputs") or [] if i.get("InputName") == nom), None)
        if entree is not None:
            role["SelectedInput"] = {"ChannelNumber": None, "Id-": entree.get("Id"), "Name": nom}


def _roles_depuis_etapes(act: dict, a: dict, id_appareil: dict, prochain: list[int]) -> None:
    """Remplace les rôles hérités du modèle par un rôle par appareil des étapes. Sans étape
    connue, les rôles du modèle restent : une activité sans rôle est masquée par la télécommande."""
    ids = [id_appareil[s.get("device")] for s in a.get("steps") or [] if s.get("device") in id_appareil]
    ids = list(dict.fromkeys(ids))
    gabarit = next(iter(act.get("Roles") or []), None)
    if not ids or gabarit is None:
        return
    roles_panneau = a.get("roles") or {}
    roles = []
    for n, dev in enumerate(ids):
        r = copy.deepcopy(gabarit)
        r["DeviceId-"] = dev
        r["Id-"] = prochain[0]
        prochain[0] += 1
        r["__type"] = ("VolumeActivityRole" if id_appareil.get(roles_panneau.get("volume")) == dev
                       else "ChannelChangingActivityRole" if id_appareil.get(roles_panneau.get("channel")) == dev
                       else "DisplayActivityRole" if n == 0 else "PlayMediaActivityRole")
        r["PowerOnOrder"] = r["PowerOffOrder"] = n + 1
        r["SelectedInput"] = None
        r["NextDevicePowerOnDelay"] = None
        roles.append(r)
    act["Roles"] = roles


def _cartes_activites(lot: dict, cfg: dict, presentes: set, nouvelles: list[tuple[dict, dict]],
                      id_appareil: dict) -> None:
    """Retire les ActivityButtonMap d'activités absentes ; crée celle de chaque activité créée
    dans HA (touches d'écran = boutons_activite, touches physiques = touches_activite)."""
    _, ml = _ressource(lot, "MapList")
    if ml is None or not isinstance(ml.get("ButtonMaps"), list):
        return
    cartes = [m for m in ml["ButtonMaps"]
              if not ("ActivityButtonMap" in str(m.get("__type")) and m.get("ActivityId-") not in presentes)]
    modele = next((m for m in cartes if "ActivityButtonMap" in str(m.get("__type"))), None)
    if modele is None:
        modele = next((m for m in cartes if "DeviceButtonMap" in str(m.get("__type"))), None)
    tous = [b for m in cartes for b in m.get("Buttons") or []]
    douce = next((b for b in tous if "SoftRemoteButton" in str(b.get("__type"))), None)
    dure = next((b for b in tous if "HardRemoteButton" in str(b.get("__type"))), None)
    if modele is None or douce is None:
        ml["ButtonMaps"] = cartes
        return
    prefixe = re.match(r"^(.*?)(Activity|Device)", str(modele.get("ButtonMapIdentifier") or ""))
    prefixe = prefixe.group(1) if prefixe else ""
    for act, a in nouvelles:
        aid = act.get("Id-")
        carte = copy.deepcopy({k: v for k, v in modele.items() if k not in ("Buttons", "DeviceId-")})
        carte["__type"] = "ActivityButtonMap"
        carte["ActivityId-"] = aid
        carte["ButtonMapIdentifier"] = f"{prefixe}Activity{aid}"
        carte["Sequences"] = None
        carte["Buttons"] = []
        ml["ButtonMaps"] = cartes + [carte]
        # touches physiques d'abord (luminosité au volume), puis touches d'écran
        if dure is not None:
            for touche, (d, cmd) in touches_activite(cfg, a).items():
                b = copy.deepcopy(dure)
                b["ButtonKey"] = touche
                b["ButtonAction"]["CommandName"] = cmd
                b["ButtonAction"]["DeviceId-"] = id_appareil.get(d.get("id"))
                for k in ("ButtonDoublePressAction", "ButtonLongPressAction"):
                    if k in b:
                        b[k] = None
                carte["Buttons"].append(b)
                if _taille(ml) > LIMITE_RESSOURCE:
                    carte["Buttons"].pop()
                    break
        _poser_boutons_ecran(ml, carte, douce, aid, _ecran_activite(cfg, a), id_appareil)
        if carte["Buttons"]:
            cartes.append(carte)
    ml["ButtonMaps"] = cartes
    # activités venues de Harmony dont l'écran a été choisi dans le panneau : leurs touches
    # d'écran sont remplacées ; sans « screen », leur carte reste telle quelle
    for a in cfg.get("activities", []):
        if not isinstance(a.get("screen"), list) or not isinstance(a.get("origin_id"), int):
            continue
        carte = next((m for m in cartes if "ActivityButtonMap" in str(m.get("__type"))
                      and m.get("ActivityId-") == a["origin_id"]), None)
        if carte is None or a["origin_id"] not in presentes:
            continue
        carte["Buttons"] = [b for b in carte.get("Buttons") or [] if "SoftRemoteButton" not in str(b.get("__type"))]
        _poser_boutons_ecran(ml, carte, douce, a["origin_id"], _ecran_activite(cfg, a), id_appareil)


def _ecran_activite(cfg: dict, a: dict) -> list[tuple[dict, str, str]]:
    """Touches d'écran d'une activité : (appareil, commande, libellé). Celles choisies dans le
    panneau (« screen ») ; sinon, pour une activité créée dans HA, boutons_activite. L'ordre
    est celui que Home Assistant suit (activites.bouton_ecran_panneau)."""
    if isinstance(a.get("screen"), list):
        devs = {d.get("id"): d for d in cfg.get("devices", [])}
        return [(devs[b["device"]], b["command"], b.get("label") or b["command"], b.get("icon"), b.get("logo"))
                for b in a["screen"] if b.get("device") in devs]
    return [(d, cmd, cmd) for d, cmd in boutons_activite(cfg, a)]


# ---------------------------------------------------------------- logos des touches d'écran
#
# La télécommande dessine l'icône d'une touche d'écran avec
#   "appscommon/asset/commands/" .. tostring(FunctionId-) .. ".png"   (hops/style.lua, newCommandButton)
# et n'affiche rien si le fichier n'existe pas (io.open). FunctionId- n'est lu que par le Lua de
# l'interface, qui y met lui-même des chaînes (gesturepad.lua : "seq…"). Un FunctionId- en chaîne qui
# remonte jusqu'à /data/resources vise donc un PNG téléchargé par la télécommande.
# Ce PNG passe par Settings.UserImages, comme un fond d'écran perso : chaque valeur est demandée
# au hub (UserImageBucketUri + clé, puis _small) et rangée sous <données>/resources/<clé>
# (harmony.lua submitBackgroundImageRequest / getUserSelectedBackgroundImage).
# Effet de bord : les logos apparaissent aussi dans la liste des fonds d'écran perso.
# Chemin vu depuis le dossier de l'interface (/opt/luadraws) : 3 niveaux pour sortir de
# appscommon/asset/commands, puis les mêmes « ../../data » que utils.getDataPath ; des « .. » en
# trop à la racine sont sans effet.
REMONTEE_LOGO = "../../../../../../../../data/resources/"
MAX_LOGOS = 12      # 2 ressources par logo dans le hub (HARMONIE_RES_MAX)


SUFFIXE_LOGO = "?logo"


def cle_logo(png_b64: str) -> str:
    return "l" + hashlib.sha256(png_b64.encode()).hexdigest()[:8] + ".png"


def chemin_logo(png_b64: str) -> str:
    return REMONTEE_LOGO + cle_logo(png_b64)[:-4]


def _logos(cfg: dict) -> list[str]:
    vus: list[str] = []
    for a in cfg.get("activities") or []:
        for b in a.get("screen") or [] if isinstance(a.get("screen"), list) else []:
            lg = b.get("logo") if isinstance(b, dict) else None
            if isinstance(lg, str) and lg and lg not in vus:
                vus.append(lg)
    return vus[:MAX_LOGOS]


def _servir_logos(out: dict, st: dict, logos: list[str]) -> None:
    """Logos des touches d'écran : servis par le hub comme des images perso (UserImages)."""
    if not logos:
        return
    us = next((s for s in st["Settings"] if s.get("Name") == "UserImages"), None)
    if us is None:
        return              # sans UserImages, la télécommande ne les télécharge pas : texte seul
    seau = st.get("UserImageBucketUri") or BASE_IMAGES + "UserImages/100/"
    st["UserImageBucketUri"] = seau
    valeurs = [v for v in (us.get("Values") or []) if isinstance(v, str) and v]
    # MaxCount (5 dans le lot réel) : au-delà, comportement de la télécommande inconnu
    place = us["MaxCount"] if isinstance(us.get("MaxCount"), int) and us["MaxCount"] > 0 else 5
    for lg in logos:
        cle = cle_logo(lg)
        # Valeur « l<hex>.png?logo » : la télécommande nomme le fichier par « .*/(.*).png » (donc
        # toujours l<hex>.png, chemin de la touche inchangé) et le hub ignore ce qui suit « ? ».
        # Mais le menu Fonds d'écran ne liste que les valeurs égales à « <vignette sans _small> » :
        # le logo n'y apparaît plus.
        valeurs = [v for v in valeurs if v != cle]
        val = cle + SUFFIXE_LOGO
        if val not in valeurs and len(valeurs) >= place:
            break
        for k in (cle, cle.replace(".png", "_small.png")):
            uri = seau + k
            if not any(r.get("uri") == uri for r in out["responses"]):
                out["responses"].append({"uri": uri, "body-type": "image/png", "resource": lg,
                                         "etag": etag_contenu(lg)})
        if val not in valeurs:
            valeurs.append(val)
    us["Values"] = valeurs


MAX_RESSOURCES_HUB = 48     # HARMONIE_RES_MAX du hub (resource_core.h), hubpush.MAX_RESSOURCES


def occupation(cfg: dict, lot: dict | None) -> dict:
    """Ce que la configuration occupe : places de logos et table de ressources du hub (la
    vraie limite ; la télécommande ne publie pas sa mémoire libre)."""
    if not lot:
        return {"logos": {"utilises": len(_logos(cfg)), "max": 0}, "hub": None}
    out = appliquer(lot, cfg)
    res = a_servir(out, lot)
    return {"logos": places_logos(cfg, lot, out),
            "hub": {"ressources": len(res), "max": MAX_RESSOURCES_HUB,
                    "octets": sum(len(json.dumps(r["resource"])) for r in res)}}


def places_logos(cfg: dict, lot: dict | None, out: dict | None = None) -> dict:
    """Logos de touches d'écran : combien la config en demande et combien la télécommande en
    reçoit (places UserImages = MaxCount moins le fond d'écran et les images du lot)."""
    logos = _logos(cfg)
    if not lot:
        return {"utilises": len(logos), "max": 0}
    out = out or appliquer(lot, cfg)
    _, st = _ressource(out, "/Settings")
    us = next((s for s in (st or {}).get("Settings") or [] if s.get("Name") == "UserImages"), None)
    if us is None:
        return {"utilises": len(logos), "max": 0}
    place = us["MaxCount"] if isinstance(us.get("MaxCount"), int) and us["MaxCount"] > 0 else 5
    autres = [v for v in us.get("Values") or [] if isinstance(v, str) and not v.endswith(SUFFIXE_LOGO)]
    return {"utilises": len(logos), "max": max(0, min(MAX_LOGOS, place - len(autres)))}


def fonctions_lot(ml: dict | None) -> dict[str, int]:
    """Nom de commande → FunctionId- vu dans les cartes du lot. La télécommande choisit
    l'icône d'une touche d'écran d'après ce numéro (195 = Home → maison, 208 = Netflix…) ;
    sans numéro, la touche n'a que son texte."""
    out: dict[str, int] = {}
    for m in (ml or {}).get("ButtonMaps") or []:
        for b in m.get("Buttons") or []:
            a = b.get("ButtonAction") or {}
            if isinstance(a.get("FunctionId-"), int) and a.get("CommandName"):
                out.setdefault(a["CommandName"], a["FunctionId-"])
    return out


def _poser_boutons_ecran(ml: dict, carte: dict, douce: dict, aid: int,
                         ecran: list[tuple], id_appareil: dict) -> None:
    fonctions = fonctions_lot(ml)
    for n, (d, cmd, libelle, *reste) in enumerate(ecran):
        icone = reste[0] if reste else None
        logo = reste[1] if len(reste) > 1 else None
        noms = [c.get("name") for c in d.get("commands", []) if c.get("name")]
        b = copy.deepcopy(douce)
        # « App : … », « Allumer »… ne sont pas des commandes de l'appareil : la carte garde
        # une vraie commande, Home Assistant joue celle du panneau (repérée par IndexInMenu)
        b["ButtonAction"]["CommandName"] = cmd if cmd in noms or not noms else noms[0]
        b["ButtonAction"]["DeviceId-"] = id_appareil.get(d.get("id"))
        b["MenuItem"] = {"IndexInMenu": n, "MenuName": f"Activity.{aid}"}
        b["TextOnRemote"] = libelle
        # icône : choisie dans le panneau (0 = aucune), sinon celle de la commande ; jamais
        # celle du modèle copié (toutes les touches avaient la maison de « Home »)
        b["ButtonAction"]["FunctionId-"] = (icone or None) if isinstance(icone, int) else fonctions.get(cmd)
        if isinstance(logo, str) and logo:
            b["ButtonAction"]["FunctionId-"] = chemin_logo(logo)
        for k in ("ButtonDoublePressAction", "ButtonLongPressAction"):
            if k in b:
                b[k] = None
        carte["Buttons"].append(b)
        if _taille(ml) > LIMITE_RESSOURCE:      # même limite que pour les appareils
            carte["Buttons"].pop()
            break


# -------------------------------------------------------------------- favoris
#
# Les chaînes favorites d'une activité « changer de chaîne » (Regarder la télé) vivent dans
# trois ressources, pas dans ActivityList (firmware : appscommon/favoritesmanager.lua,
# hops/favoritechannel.lua, apihandler/content.lua — voir Documentation/FAVORIS.md) :
#
#   ContentUser   {"id", "preferences": {"<ContentProfileKey>": {"<serviceId>": {"stations": [{"id": <station>}]}}}}
#   CD_<clé>      {"id", "services": {"<serviceId>": {"dialPositions": [{"station", "number", "name"?, "image"?, "added"?}]}}}
#   CS_<service>  {"channels": [{"number", "station": {"id", "shortName"}}]}   (catalogue du fournisseur, en lecture seule ici)
#
# L'activité porte IsTuningDefault et un rôle ChannelChangingActivityRole (DeviceId-) ; l'appareil
# porte ContentProfileKey. On ne modifie que les ressources déjà présentes dans le lot.

def _role_chaines(act: dict) -> int | None:
    if not act.get("IsTuningDefault"):
        return None
    for r in act.get("Roles") or []:
        if "ChannelChangingActivityRole" in str(r.get("__type", "")) and isinstance(r.get("DeviceId-"), int):
            return r["DeviceId-"]
    return None


def _cle_contenu(lot: dict, appareil_id: int) -> tuple[Any, Any]:
    for dwf in lot_liste(lot, "DeviceList", "DevicesWithFeatures"):
        d = dwf.get("Device", {})
        if d.get("Id-") == appareil_id and d.get("ContentProfileKey") is not None:
            return d["ContentProfileKey"], d.get("DeviceProfileUri")
    return None, None


def _res_contenu(lot: dict, genre: str, cle: Any = None, profil: Any = None) -> dict | None:
    for r in lot["responses"]:
        res, uri = r.get("resource"), r.get("uri", "")
        if not isinstance(res, dict):
            continue
        if genre == "user" and (uri.startswith("content://1.0/user") or uri.endswith("/ContentUser")) and "preferences" in res:
            return res
        if genre == "device" and (uri.startswith("content://1.0/device") or "/CD_" in uri) and "services" in res:
            if str(res.get("id")) == str(cle) or uri.endswith(str(cle)) or (profil and str(profil) in uri):
                return res
        if genre == "service" and (uri.startswith("content://1.0/service") or "/CS_" in uri) and "channels" in res:
            if str(res.get("id")) == str(cle) or uri.endswith(str(cle)):
                return res
    return None


def _favoris_du_lot(lot: dict, act: dict) -> list[dict]:
    """[{id, name, channel}] dans l'ordre d'affichage ; vide si le lot n'a pas ces ressources."""
    dev = _role_chaines(act)
    cle, profil = _cle_contenu(lot, dev) if dev is not None else (None, None)
    cu = _res_contenu(lot, "user")
    if cle is None or cu is None:
        return []
    services = (cu.get("preferences") or {}).get(str(cle)) or {}
    if not services:
        return []
    sid = next(iter(services))
    stations = [x.get("id") for x in (services[sid].get("stations") or []) if isinstance(x, dict)]
    cd = _res_contenu(lot, "device", cle, profil)
    pos = {}
    if cd:
        for p in ((cd.get("services") or {}).get(sid) or {}).get("dialPositions") or []:
            if isinstance(p, dict) and p.get("station"):
                pos[p["station"]] = p
    cs = _res_contenu(lot, "service", sid) or {}
    cat = {}
    for c in cs.get("channels") or []:
        st = (c.get("station") or {}) if isinstance(c, dict) else {}
        if st.get("id"):
            cat[st["id"]] = (st.get("shortName") or "", str(c.get("number") or ""))
    out = []
    for st in stations:
        p, (nom, num) = pos.get(st, {}), cat.get(st, ("", ""))
        out.append({"id": str(st), "name": str(p.get("name") or nom or ""), "channel": str(p.get("number") or num or "")})
    return out


def _ecrire_favoris(lot: dict, act: dict, voulus: list[dict]) -> None:
    """Réécrit les favoris d'une activité si, et seulement si, ils diffèrent de ceux du lot."""
    actuels = _favoris_du_lot(lot, act)
    if [(f["name"], f["channel"]) for f in actuels] == [(f.get("name", ""), f.get("channel", "")) for f in voulus]:
        return
    dev = _role_chaines(act)
    cle, profil = _cle_contenu(lot, dev) if dev is not None else (None, None)
    cu = _res_contenu(lot, "user")
    cd = _res_contenu(lot, "device", cle, profil) if cle is not None else None
    if cle is None or cu is None or cd is None:
        return                                    # ressources absentes du lot : rien à modifier
    prefs = cu.setdefault("preferences", {}).setdefault(str(cle), {})
    sid = next(iter(prefs), None) or "{" + str(uuid.uuid4()).upper() + "}"   # « antenne » : pas de fournisseur
    prefs.setdefault(sid, {})
    dps = cd.setdefault("services", {}).setdefault(sid, {}).setdefault("dialPositions", [])
    connus = {f["id"] for f in actuels}
    gardes = set()
    stations = []
    for f in voulus:
        st = f.get("id") if f.get("id") in connus else str(uuid.uuid4())
        gardes.add(st)
        entree = next((p for p in dps if p.get("station") == st), None)
        if entree is None:
            entree = {"station": st, "added": True}
            dps.append(entree)
        entree["number"], entree["name"] = f.get("channel", ""), f.get("name", "")
        stations.append({"id": st})
    # les entrées ajoutées à la main puis retirées disparaissent ; celles du catalogue restent
    dps[:] = [p for p in dps if p.get("station") in gardes or not p.get("added")]
    prefs[sid]["stations"] = stations


# ------------------------------------------------- favoris d'applis (Apple TV…)
#
# Page « Favoris » de la télécommande remplie depuis le panneau (cfg["favoris"]) : chaque favori
# est une « chaîne ajoutée à la main » (dialPosition added = true) avec son image ; un appui
# envoie harmony.engine?changeChannel {channel: "<numéro>"} au hub, que Home Assistant traduit
# en l'action du favori (activites.touche). Les favoris appartiennent à l'APPAREIL de chaînes
# (ContentProfileKey), pas à l'activité : une seule liste, montrée par les activités choisies.
# Le lot réel n'a ni ContentUser ni CD_ : on les crée.
#   - activité : IsTuningDefault + rôle de l'appareil passé en ChannelChangingActivityRole
#     (favoritesmanager.lua, updateInfoFromActivity) ;
#   - ContentUser : content://1.0/user;<Context.HouseholdUserProfileUri> ;
#   - CD_<clé> : content://1.0/device;<DeviceProfileUri> (luaworks lit la clé dans « /<n>- ») ;
#   - images : content-image://1.0/image/<img>;maxX=54;maxY=54 (submitCustomStationImageRequest),
#     rangées sous resources/<img sans .png> et relues par getResource("StationImage").
#     Le hub nomme la ressource d'après le dernier segment (23 car.) : « f1.png;maxX=54;maxY=54 ».
MAX_FAVORIS = 16
_NS_FAVORIS = uuid.UUID("6f1c2a8e-5b7d-4c3e-9a10-2d4e6f8a0b1c")


def _image_favori(n: int) -> str:
    return "f" + "0123456789abcdefghijklmnopqrstuvwxyz"[n % 36] + ".png"


def uri_image_favori(n: int) -> str:
    return "content-image://1.0/image/" + _image_favori(n) + ";maxX=54;maxY=54"


def _appareil_favoris(out: dict, act: dict) -> dict | None:
    """Rôle de l'activité dont l'appareil peut porter des favoris (ContentProfileKey) :
    l'Apple TV d'abord."""
    roles = [r for r in act.get("Roles") or [] if isinstance(r.get("DeviceId-"), int)]
    roles.sort(key=lambda r: 0 if "AppleTV" in str(r.get("__type", "")) else 1)
    for r in roles:
        cle, profil = _cle_contenu(out, r["DeviceId-"])
        if cle is not None and profil:
            return r
    return None


def _poser_favoris(out: dict, cfg: dict, actives: list[tuple[dict, dict]]) -> None:
    items = [f for f in (cfg.get("favoris") or []) if isinstance(f, dict) and f.get("label")][:MAX_FAVORIS]
    if not items or not actives:
        return
    _, ctx = _ressource(out, "/Context")
    profil_user = (ctx or {}).get("HouseholdUserProfileUri")
    if not profil_user:
        return
    cle = profil = None
    for act_lot, a in actives:
        if _role_chaines(act_lot) is not None:
            continue                     # vraies chaînes favorites (télé) : on n'y touche pas
        r = _appareil_favoris(out, act_lot)
        if r is None:
            continue
        c, p = _cle_contenu(out, r["DeviceId-"])
        if cle is None:
            cle, profil = c, p
        elif c != cle:
            continue                     # une seule liste : celle du premier appareil
        r["__type"] = "ChannelChangingActivityRole"
        act_lot["IsTuningDefault"] = True
        if a.get("fav") == 2:
            act_lot["StartScreen"] = "Favorites"
    if cle is None:
        return
    sid = "{" + str(uuid.uuid5(_NS_FAVORIS, f"service:{cle}")).upper() + "}"     # « antenne »
    stations, positions = [], []
    images: dict[str, int] = {}          # même image sur plusieurs favoris : un seul fichier
    for n, f in enumerate(items):
        st = str(uuid.uuid5(_NS_FAVORIS, f"{cle}:{n}")).upper()
        stations.append({"id": st})
        pos = {"station": st, "number": str(n + 1), "name": str(f["label"])[:24], "added": True}
        logo = f.get("logo")
        if isinstance(logo, str) and logo:
            k = images.setdefault(logo, n)
            pos["image"] = _image_favori(k)
            if k == n:
                out["responses"].append({"uri": uri_image_favori(n), "body-type": "image/png", "resource": logo,
                                         "etag": etag_contenu(logo)})
        positions.append(pos)
    out["responses"].append({"uri": "content://1.0/user;" + profil_user,
                             "resource": {"id": "default", "preferences": {str(cle): {sid: {"stations": stations}}}}})
    out["responses"].append({"uri": "content://1.0/device;" + profil,
                             "resource": {"id": cle, "services": {sid: {"dialPositions": positions}}}})


def favori_numero(cfg: dict, numero: Any) -> dict | None:
    """Favori n° `numero` (texte envoyé par la télécommande, 1 = premier)."""
    try:
        n = int(str(numero).strip())
    except ValueError:
        return None
    items = [f for f in (cfg.get("favoris") or []) if isinstance(f, dict) and f.get("label")][:MAX_FAVORIS]
    return items[n - 1] if 1 <= n <= len(items) else None


def lot_liste(lot: dict, ressource: str, cle: str) -> list:
    _, res = _ressource(lot, ressource)
    return list((res or {}).get(cle, []))


def _appliquer_commandes(dwf: dict, voulues: list | None) -> None:
    """Commandes d'un appareil existant : retire, ajoute, met à jour le code ; le reste
    (ProtocolId, IsLearned, …) des commandes conservées n'est pas touché."""
    if voulues is None:
        return
    par_nom = {c["name"]: c for c in voulues if isinstance(c, dict) and c.get("name")}
    gardees = []
    for c in dwf.get("Commands", []):
        v = par_nom.pop(c.get("Name"), None)
        if v is None:
            continue
        if v.get("keycode") and v["keycode"] != c.get("KeyCode") \
                and not str(c.get("KeyCode") or "").startswith(v["keycode"]):   # garde-fou : code tronqué
            c["KeyCode"] = v["keycode"]
        gardees.append(c)
    for nom, v in par_nom.items():     # nouvelles commandes
        gardees.append({"Name": nom, "KeyCode": v.get("keycode", ""), "IsLearned": False})
    dwf["Commands"] = gardees


# --------------------------------------------------------------------- service

def _cartes_appareils(lot: dict, presents: set, nouveaux_ha: list[tuple[int, dict]]) -> None:
    """Retire les DeviceButtonMap d'appareils absents ; ajoute celle de chaque appareil HA :
    une touche d'écran par commande, dans l'ordre du panneau (« IndexInMenu »), copiée d'une
    touche d'écran existante. Appui → control.button?press {deviceId, indexInMenu} vers le hub."""
    _, ml = _ressource(lot, "MapList")
    if ml is None or not isinstance(ml.get("ButtonMaps"), list):
        return
    cartes = []
    for m in ml["ButtonMaps"]:
        if "DeviceButtonMap" in str(m.get("__type")) and m.get("DeviceId-") not in presents:
            continue
        cartes.append(m)
    modele = next((m for m in cartes if "DeviceButtonMap" in str(m.get("__type"))
                   and any("SoftRemoteButton" in str(b.get("__type")) for b in m.get("Buttons") or [])), None)
    if modele is not None:
        prefixe = re.match(r"^(.*?)Device", str(modele.get("ButtonMapIdentifier") or ""))
        prefixe = prefixe.group(1) if prefixe else ""
        touche = next(b for b in modele["Buttons"] if "SoftRemoteButton" in str(b.get("__type")))
        for ident, d in nouveaux_ha:
            carte = copy.deepcopy({k: v for k, v in modele.items() if k != "Buttons"})
            carte["ButtonMapIdentifier"] = f"{prefixe}Device{ident}"
            carte["DeviceId-"] = ident
            carte["Sequences"] = None
            carte["Buttons"] = []
            ml["ButtonMaps"] = cartes + [carte]
            # touches ajoutées une à une tant que la MapList reste sous LIMITE_RESSOURCE
            for n, c in enumerate(c for c in d.get("commands", []) if c.get("name")):
                b = copy.deepcopy(touche)
                b["ButtonAction"]["CommandName"] = c["name"]
                b["ButtonAction"]["DeviceId-"] = ident
                b["MenuItem"] = {"IndexInMenu": n, "MenuName": f"Device.{ident}"}
                b["TextOnRemote"] = c["name"]
                b["ButtonAction"]["FunctionId-"] = None     # pas l'icône du modèle copié
                carte["Buttons"].append(b)
                if _taille(ml) > LIMITE_RESSOURCE:
                    carte["Buttons"].pop()
                    break
            if carte["Buttons"]:
                cartes.append(carte)
    ml["ButtonMaps"] = cartes


# Garde-fou de taille d'une ressource. L'ancienne limite (~64 Ko, d'après un échec avec une
# MapList de 72 Ko) était fausse : MapList de 73,8 Ko synchronisée par radio le 2026-12-04
# (config_success). L'échec venait d'autre chose (carte mal formée de l'époque).
LIMITE_RESSOURCE = 256 * 1024


def _taille(res: Any) -> int:
    return len(json.dumps(res, separators=(",", ":"), ensure_ascii=False).encode("utf-8"))


def nouvel_etag() -> str:
    """Un etag neuf à chaque synchronisation, comme Harmony Full : la télécommande
    mémorise celui de la version qu'elle a appliquée."""
    return str(uuid.uuid4())


# Etags fixes des deux ressources que seul le hub sert (mêmes valeurs qu'Harmony Full,
# Repondeur.swift) : la télécommande les garde et répond « inchangée ».
ETAG_CAPABILITY_LIST = "a0c0f1e0-0000-4000-8000-000000000002"
ETAG_AUTOMATION_CONFIG = "a0c0f1e0-0000-4000-8000-000000000001"


def etag_contenu(ressource: Any) -> str:
    """Etag stable tiré du contenu : SHA-256 du JSON trié, au format UUID. Les dates
    DateCreated / DateModified / DeviceAddedDate, régénérées à chaque construction (appareils
    et activités créés dans HA), sont ignorées : l'etag ne
    change que si la ressource change, et la télécommande ne retélécharge que ce qui a changé."""
    def sans_dates(v):
        if isinstance(v, dict):
            return {k: sans_dates(x) for k, x in v.items() if k not in ("DateCreated", "DateModified", "DeviceAddedDate")}
        if isinstance(v, list):
            return [sans_dates(x) for x in v]
        return v
    h = hashlib.sha256(json.dumps(sans_dates(ressource), sort_keys=True, separators=(",", ":"),
                                  ensure_ascii=False).encode("utf-8")).hexdigest()[:32]
    return f"{h[:8]}-{h[8:12]}-{h[12:16]}-{h[16:20]}-{h[20:32]}"


def a_servir(lot: dict, base: dict | None = None) -> list[dict]:
    """Les ressources à charger dans le hub, chacune avec un etag tiré de son contenu.

    `base` : le lot importé (exporté par Harmony Full, dont les etags sont ceux que la
    télécommande a reçus par USB). Une ressource inchangée par rapport à `base` garde son
    etag : la télécommande répond « inchangée » et ne la retélécharge pas. Indispensable pour
    DeviceList et MapList, dont un changement par radio n'aboutit pas encore. On compare des
    empreintes calculées ici, pas l'etag de Harmony Full (Swift n'écrit pas le JSON comme Python).

    En synchro radio, la télécommande exige aussi CapabilityList et AutomationConfig
    (autrefois servies par le cloud Logitech) : sans elles, la synchro s'arrête à 48 %.
    Des versions vides suffisent ; on les ajoute si le lot ne les contient pas."""
    connus = {}
    for r in (base or {}).get("responses", []):
        if isinstance(r.get("resource"), dict) and r.get("etag"):
            connus[r["uri"]] = (etag_contenu(r["resource"]), r["etag"])
    res = []
    for r in lot["responses"]:
        if r.get("body-type") == "image/png" and isinstance(r.get("resource"), str) and r.get("etag"):
            res.append({"uri": r["uri"], "etag": r["etag"], "body-type": "image/png", "resource": r["resource"]})
            continue
        if not isinstance(r.get("resource"), dict):
            continue
        empreinte = etag_contenu(r["resource"])
        ancien = connus.get(r["uri"])
        etag = ancien[1] if ancien and ancien[0] == empreinte and len(ancien[1]) < 48 else empreinte
        res.append({"uri": r["uri"], "etag": etag, "resource": r["resource"]})
    uris = [r["uri"] for r in res]
    compte = next((m.group(1) for u in uris for m in [re.search(r"Account/(\d+)/", u)] if m), None)
    if compte and not any(u.endswith("/CapabilityList") for u in uris):
        res.append({"uri": f"harmony://Account/{compte}/CapabilityList", "etag": ETAG_CAPABILITY_LIST,
                    "resource": {"Capabilities": []}})
    if not any("HomeAutomationService/Config" in u for u in uris):
        res.append({"uri": "dynamite://HomeAutomationService/Config/", "etag": ETAG_AUTOMATION_CONFIG,
                    "resource": {"devices": {}, "gateways": {}, "groups": {}, "scenes2": {}}})
    return res


# ------------------------------------------------- modifications faites sur la télécommande
#
# Elle renvoie au hub la ressource entière (proxy.resource?put), qui la transmet à Home
# Assistant. On compare à ce que HA lui avait envoyé (appliquer) : seuls les écarts sont des
# choix faits sur la télécommande, repris dans la config du panneau (ordre, page Favoris) ou
# dans le lot de base (entrées, écran de démarrage, image d'activité intégrée).

def chercher(o: Any, cle: str, type_=list, parent: bool = False) -> Any:
    """Première valeur `cle` du type voulu, dans un JSON dont des morceaux sont eux-mêmes du
    JSON en texte (forme des requêtes de la télécommande)."""
    pile = [o]
    while pile:
        x = pile.pop()
        if isinstance(x, str) and x[:1] in "{[":
            try:
                pile.append(json.loads(x))
            except ValueError:
                pass
        elif isinstance(x, dict):
            if isinstance(x.get(cle), type_):
                return x if parent else x[cle]
            pile.extend(x.values())
        elif isinstance(x, list):
            pile.extend(x)
    return None


def integrer_activites(lot: dict, cfg: dict, recues: list, ids: dict) -> tuple[dict, dict, list[str]]:
    """ActivityList modifiée sur la télécommande → (nouvelle config, nouveau lot, changements).
    `ids` : Id- de la télécommande (texte) → id d'activité du panneau."""
    cfg, lot = copy.deepcopy(cfg), copy.deepcopy(lot)
    envoye = {x.get("Id-"): x for x in lot_liste(appliquer(lot, cfg), "ActivityList", "Activities")}
    base = {x.get("Id-"): x for x in lot_liste(lot, "ActivityList", "Activities")}
    recu = {r.get("Id-"): r for r in recues if isinstance(r, dict)}
    par_panneau = {v: int(k) for k, v in ids.items() if str(k).lstrip("-").isdigit()}
    changes: list[str] = []

    def id_tel(a: dict) -> int | None:
        return a["origin_id"] if isinstance(a.get("origin_id"), int) else par_panneau.get(a.get("id"))

    # ordre des activités
    acts = cfg.get("activities", [])
    lies = [(i, a) for i, a in enumerate(acts) if id_tel(a) in recu and id_tel(a) in envoye]
    rang = lambda src, a: src[id_tel(a)].get("ActivityOrder") if isinstance(src[id_tel(a)].get("ActivityOrder"), int) else 1 << 30
    if [a["id"] for _, a in sorted(lies, key=lambda t: rang(recu, t[1]))] != [a["id"] for _, a in sorted(lies, key=lambda t: rang(envoye, t[1]))]:
        places = [i for i, _ in lies]
        for i, a in zip(places, sorted((a for _, a in lies), key=lambda a: rang(recu, a))):
            acts[i] = a
        changes.append("ordre des activités")
    for a in acts:
        t = id_tel(a)
        r, e = recu.get(t), envoye.get(t)
        if r is None or e is None:
            continue
        nom = a.get("name") or str(t)
        ecran = r.get("StartScreen")
        if ecran != e.get("StartScreen"):
            if ecran == "Favorites":
                a["fav"] = 2
            elif a.get("fav") == 2:
                a["fav"] = 1
            b = base.get(a.get("origin_id"))
            if b is not None:
                b["StartScreen"] = ecran
            changes.append(f"{nom} : écran de démarrage {ecran}")
        b = base.get(a.get("origin_id"))
        if b is None:
            continue            # activité créée dans HA : rôles et image viennent du panneau
        for rr in r.get("Roles") or []:
            nr = (rr.get("SelectedInput") or {}).get("Name") if isinstance(rr.get("SelectedInput"), dict) else None
            re_ = next((x for x in e.get("Roles") or [] if x.get("DeviceId-") == rr.get("DeviceId-")), None)
            rb = next((x for x in b.get("Roles") or [] if x.get("DeviceId-") == rr.get("DeviceId-")), None)
            ne = (re_.get("SelectedInput") or {}).get("Name") if re_ and isinstance(re_.get("SelectedInput"), dict) else None
            if nr and nr != ne and rb is not None and isinstance(rb.get("SelectedInput"), dict):
                rb["SelectedInput"]["Name"] = nr
                dev = next((d.get("id") for d in cfg.get("devices", []) if d.get("origin_id") == rr.get("DeviceId-")), None)
                if dev and isinstance(a.get("inputs"), dict) and dev in a["inputs"]:
                    a["inputs"][dev] = nr          # sinon le choix du panneau l'écraserait
                changes.append(f"{nom} : entrée {nr}")
        if r.get("ImageKey") != e.get("ImageKey") and isinstance(r.get("ImageKey"), str):
            # image intégrée choisie sur la télécommande : remplace icône et image perso du panneau
            b["ImageKey"], b["BaseImageUri"] = r["ImageKey"], r.get("BaseImageUri", b.get("BaseImageUri"))
            if r.get("Icon"):
                b["Icon"] = r["Icon"]
            a["icon"] = guid_icone(b.get("Icon")) or a.get("icon", "")
            a.pop("image", None)
            changes.append(f"{nom} : image {r['ImageKey']}")
    return cfg, lot, changes


def integrer_favoris(cfg: dict, recu: Any) -> tuple[dict, list[str]]:
    """Favoris modifiés sur la télécommande (ContentUser : ordre, retraits ; ContentDevice :
    noms) → (nouvelle config, changements). Les stations portent un uuid tiré du rang."""
    cfg = copy.deepcopy(cfg)
    favs = cfg.get("favoris") or []
    changes: list[str] = []
    prefs = chercher(recu, "preferences", dict)
    if prefs:
        for cle, services in prefs.items():
            if not isinstance(services, dict):
                continue
            rang = {str(uuid.uuid5(_NS_FAVORIS, f"{cle}:{n}")).upper(): n for n in range(len(favs))}
            for sid, svc in services.items():
                st = (svc or {}).get("stations") if isinstance(svc, dict) else None
                if not str(sid).startswith("{") or not isinstance(st, list):
                    continue
                ordre = [rang[str(x.get("id", "")).upper()] for x in st if isinstance(x, dict) and str(x.get("id", "")).upper() in rang]
                if ordre and ordre != list(range(len(favs))):
                    cfg["favoris"] = [favs[n] for n in ordre]
                    changes.append("favoris : ordre ou retrait")
                return cfg, changes
    cd = chercher(recu, "services", dict, parent=True) or {}
    services, cle = cd.get("services"), cd.get("id")
    if services:
        for svc in services.values():
            pos = (svc or {}).get("dialPositions") if isinstance(svc, dict) else None
            if not isinstance(pos, list):
                continue
            for p in pos:
                if not isinstance(p, dict):
                    continue
                n = next((k for k in range(len(favs)) if cle and str(uuid.uuid5(_NS_FAVORIS, f"{cle}:{k}")).upper()
                          == str(p.get("station", "")).upper()), None)
                nom = str(p.get("name") or "")[:24]
                if n is not None and nom and nom != favs[n].get("label"):
                    favs[n]["label"] = nom
                    changes.append(f"favori {n + 1} : {nom}")
    return cfg, changes
