"""Panneau Harmony : configuration de la télécommande (activités, appareils) dans Home Assistant.

Stockage, interface et génération des ressources à partir d'un lot capturé (`lot.py`),
puis envoi au hub ESPHome (`hubpush.py`) : la télécommande les récupère par radio.
"""
from __future__ import annotations

import json
import logging
import re
from pathlib import Path

import voluptuous as vol

from homeassistant.components import frontend, panel_custom, websocket_api
from homeassistant.components.http import StaticPathConfig
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers.storage import Store

_LOGGER = logging.getLogger(__name__)

from . import hubpush, ir
from .activites import Activites
from . import lot as lotmod
from .lot import REGLAGES_IGNORES
from .const import (DOMAIN, MAX_ACTIVITIES, MAX_DEVICES, MAX_TEXT, STORAGE_KEY,
                    STORAGE_VERSION, URL_BASE)

LOT_KEY = "harmonie.lot"
IDS_KEY = "harmonie.ids"     # Id- des activités sur la télécommande → id du panneau
MAX_WALLPAPERS = 6
EMPTY = {"devices": [], "activities": [], "settings": {}, "wallpaper": None, "wallpapers": [], "favoris": [], "pending": False}

ACTIVITY_TYPES = {1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 14, 15, 16}
BOOL_SETTINGS = {"TwelveHourClock", "IsWiFiEnabled", "ScreenLockFlag", "EditLock",
                 "HapticFlag", "AccelFlag", "TimeZoneFlag"}
NUM_SETTINGS = {"ScreenBrightness", "KeyBrightness", "ScreenTimeout", "HapticEffect",
                "ActivityPressDuration"}
SETTING_NAME = re.compile(r"^[A-Za-z][A-Za-z0-9_]{1,40}$")
FILE_KEY = re.compile(r"^[A-Za-z0-9_.-]{1,80}$")
GUID = re.compile(r"^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$")
B64 = re.compile(r"^[A-Za-z0-9+/=]*$")
MAX_COMMANDS = 400
MAX_KEYCODE = 4000   # les codes appris peuvent être longs : ne jamais tronquer
MAX_ICONE_B64 = 16_000   # image perso d'activité : 70 × 70, quelques Ko
MAX_LOGO_B64 = 8_000     # logo d'une touche d'écran : 30 × 30
MAX_FAVORI_B64 = 16_000  # image d'un favori : 54 × 54
MAX_IMAGE_B64 = 90_000   # ~66 Ko : la télécommande sature bien avant, l'interface vise 20 Ko


def _origin(d) -> int | None:
    v = d.get("origin_id") if isinstance(d, dict) else None
    return v if isinstance(v, int) and not isinstance(v, bool) and v >= 0 else None


def _txt(v) -> str:
    return v.strip()[:MAX_TEXT] if isinstance(v, str) else ""


def _light_data(d):
    """Réglage de lumière d'une étape : luminosité 1-100 %, couleur RVB."""
    out = {}
    if isinstance(d, dict):
        b = d.get("brightness")
        if isinstance(b, int) and not isinstance(b, bool) and 1 <= b <= 100:
            out["brightness"] = b
        k = d.get("kelvin")
        if isinstance(k, int) and not isinstance(k, bool) and 1500 <= k <= 9000 and not d.get("rgb"):
            out["kelvin"] = k
        c = d.get("rgb")
        if isinstance(c, list) and len(c) == 3 and all(isinstance(x, int) and not isinstance(x, bool) and 0 <= x <= 255 for x in c):
            out["rgb"] = c
    return out


MAX_FAVORITES = 50
MAX_ECRAN = 30          # touches d'écran par activité


def _touches(v, ids: set) -> dict:
    """Réglages des touches physiques d'une activité : {touche: {"multi", "short", "long",
    "double", "triple"}}. Action : {"event": true} ou {"device", "command"}."""
    out = {}
    if not isinstance(v, dict):
        return out
    for k, c in list(v.items())[:40]:
        if not (isinstance(k, str) and re.fullmatch(r"[A-Za-z]{2,24}", k) and isinstance(c, dict)):
            continue
        e = {"multi": c.get("multi") is True}
        for g in ("short", "long", "double", "triple"):
            a = c.get(g)
            if isinstance(a, dict) and a.get("event") is True:
                e[g] = {"event": True}
            elif isinstance(a, dict) and _txt(a.get("device")) in ids and _txt(a.get("command")):
                e[g] = {"device": _txt(a["device"]), "command": _txt(a["command"])}
        out[k] = e           # sans action : touche ajoutée au panneau, comportement par défaut
    return out


def _clean(cfg: dict) -> dict:
    """Ne garde que les champs connus, bornés : la configuration vient du navigateur."""
    devices = []
    for d in (cfg.get("devices") or [])[:MAX_DEVICES]:
        if isinstance(d, dict) and _txt(d.get("id")) and (_txt(d.get("name")) or _origin(d)):
            dev = {k: _txt(d.get(k)) for k in ("id", "name", "maker", "type", "model", "ha_entity")}
            dev["origin_id"] = _origin(d)
            ic = d.get("icon")
            dev["icon"] = ic if isinstance(ic, str) and re.fullmatch(r"[a-z]{2,12}", ic) else ""
            dev["commands"] = [{"name": _txt(c.get("name")), "keycode": c.get("keycode", "")[:MAX_KEYCODE] if isinstance(c.get("keycode"), str) else ""}
                               for c in (d.get("commands") or [])[:MAX_COMMANDS] if isinstance(c, dict) and _txt(c.get("name"))]
            dev["inputs"] = []
            for i in (d.get("inputs") or [])[:40]:
                if isinstance(i, dict) and _txt(i.get("name")):
                    steps = [x if isinstance(x, int) and 0 <= x <= 60000 else _txt(x) for x in (i.get("commands") or [])[:12]
                             if isinstance(x, (int, str)) and not isinstance(x, bool)]
                    dev["inputs"].append({"name": _txt(i["name"]), "commands": steps})
            p = d.get("power") if isinstance(d.get("power"), dict) else {}
            dev["power"] = {"type": _txt(p.get("type"))[:12]}
            for k in ("on", "off", "toggle"):
                dev["power"][k] = [_txt(x) for x in (p.get(k) or [])[:4] if isinstance(x, str)]
            devices.append(dev)
    ids = {d["id"] for d in devices}
    acts = []
    for a in (cfg.get("activities") or [])[:MAX_ACTIVITIES]:
        if isinstance(a, dict) and _txt(a.get("id")) and (_txt(a.get("name")) or _origin(a)):
            steps = []
            for s in (a.get("steps") or [])[:20]:
                if isinstance(s, dict) and _txt(s.get("device")) in ids:
                    step = {"device": _txt(s["device"]), "command": _txt(s.get("command")) or "Power"}
                    delai = s.get("delay")
                    if isinstance(delai, int) and not isinstance(delai, bool) and 0 < delai <= 30000:
                        step["delay"] = delai          # ms d'attente après l'étape
                    data = _light_data(s.get("data"))
                    if data:
                        step["data"] = data
                    steps.append(step)
            typ = a.get("type")
            roles = a.get("roles") if isinstance(a.get("roles"), dict) else {}
            roles = {k: (_txt(roles.get(k)) if _txt(roles.get(k)) in ids else "") for k in ("channel", "volume")}
            favs = []
            for f in (a.get("favorites") or [])[:MAX_FAVORITES]:
                if isinstance(f, dict) and _txt(f.get("name")) and re.fullmatch(r"[0-9A-Za-z.\-]{1,8}", str(f.get("channel") or "")):
                    favs.append({"id": _txt(f.get("id")) or f"f{len(favs)}", "name": _txt(f["name"])[:40], "channel": str(f["channel"])})
            acts.append({"id": _txt(a["id"]), "name": _txt(a.get("name")), "origin_id": _origin(a), "favorites": favs,
                         "type": typ if typ in ACTIVITY_TYPES else 5, "steps": steps, "roles": roles,
                         "icon": a["icon"] if isinstance(a.get("icon"), str) and GUID.match(a["icon"]) else "",
                         # appareils HA laissés allumés quand on passe à une autre activité
                         "keep_on": a.get("keep_on") is True,
                         "keys": _touches(a.get("keys"), ids)})
            if isinstance(a.get("inputs"), dict):
                # entrée choisie par appareil (activité du lot) ; « » = aucune
                acts[-1]["inputs"] = {_txt(k): _txt(v)[:40] for k, v in list(a["inputs"].items())[:20]
                                      if _txt(k) in ids and isinstance(v, str)}
            ecran = a.get("screen")
            if isinstance(ecran, list):
                # touches d'écran choisies dans le panneau (écrites dans la carte à la synchro)
                acts[-1]["screen"] = []
                for b in ecran[:MAX_ECRAN]:
                    if not (isinstance(b, dict) and _txt(b.get("device")) in ids and _txt(b.get("command"))):
                        continue
                    e = {"label": _txt(b.get("label"))[:24] or _txt(b.get("command"))[:24],
                         "device": _txt(b["device"]), "command": _txt(b.get("command"))}
                    ic = b.get("icon")
                    if isinstance(ic, int) and not isinstance(ic, bool) and 0 <= ic <= 100000:
                        e["icon"] = ic          # FunctionId- de l'icône (0 = aucune)
                    lg = b.get("logo")
                    if isinstance(lg, str) and B64.match(lg) and 0 < len(lg) <= MAX_LOGO_B64:
                        e["logo"] = lg          # image perso (PNG 30 × 30), prioritaire sur l'icône
                        e.pop("icon", None)
                    acts[-1]["screen"].append(e)
            if a.get("fav") in (1, 2):
                acts[-1]["fav"] = a["fav"]      # page Favoris : 1 montrée, 2 écran de démarrage
            img = a.get("image")
            if (isinstance(img, dict) and all(isinstance(img.get(k), str) and B64.match(img[k])
                                              and 0 < len(img[k]) <= MAX_ICONE_B64 for k in ("png", "small"))):
                acts[-1]["image"] = {"png": img["png"], "small": img["small"]}   # image perso (70 et 40 px)
    settings = {}
    for k, v in (cfg.get("settings") or {}).items():
        if k in REGLAGES_IGNORES:
            continue
        if k in BOOL_SETTINGS and v in ("true", "false"):
            settings[k] = v
        elif k in NUM_SETTINGS and isinstance(v, str) and v.isdigit() and len(v) <= 6:
            settings[k] = v
        elif (k not in BOOL_SETTINGS and k not in NUM_SETTINGS and isinstance(k, str) and SETTING_NAME.match(k)
              and isinstance(v, str) and len(v) <= 120 and v.isprintable()):
            settings[k] = v      # réglage présent dans le lot, valeur libre (ignoré s'il n'existe pas)
    wp = cfg.get("wallpaper")
    wallpaper = None
    if isinstance(wp, dict) and isinstance(wp.get("key"), str) and FILE_KEY.match(wp["key"]) and not wp.get("image"):
        wallpaper = {"key": wp["key"]}
    elif isinstance(wp, dict):
        img, thumb = wp.get("image"), wp.get("thumb")
        if (isinstance(img, str) and isinstance(thumb, str) and B64.match(img) and B64.match(thumb)
                and 0 < len(img) <= MAX_IMAGE_B64 and 0 < len(thumb) <= MAX_IMAGE_B64):
            wallpaper = {"image": img, "thumb": thumb, "bytes": len(img) * 3 // 4}
            if isinstance(wp.get("key"), str) and FILE_KEY.match(wp["key"]):
                wallpaper["key"] = wp["key"]
    galerie = []
    for w in (cfg.get("wallpapers") or [])[:MAX_WALLPAPERS]:
        if (isinstance(w, dict) and isinstance(w.get("image"), str) and isinstance(w.get("thumb"), str)
                and B64.match(w["image"]) and B64.match(w["thumb"])
                and 0 < len(w["image"]) <= MAX_IMAGE_B64 and 0 < len(w["thumb"]) <= MAX_IMAGE_B64):
            g = {"image": w["image"], "thumb": w["thumb"], "bytes": len(w["image"]) * 3 // 4}
            if isinstance(w.get("name"), str):
                g["name"] = w["name"][:60]
            galerie.append(g)
    favoris = []
    for f in (cfg.get("favoris") or [])[:lotmod.MAX_FAVORIS]:
        if not (isinstance(f, dict) and _txt(f.get("label")) and _txt(f.get("device")) in ids and _txt(f.get("command"))):
            continue
        e = {"label": _txt(f["label"])[:24], "device": _txt(f["device"]), "command": _txt(f["command"])}
        lg = f.get("logo")
        if isinstance(lg, str) and B64.match(lg) and 0 < len(lg) <= MAX_FAVORI_B64:
            e["logo"] = lg              # PNG 54 × 54
        favoris.append(e)
    return {"devices": devices, "activities": acts, "settings": settings,
            "wallpaper": wallpaper, "wallpapers": galerie, "favoris": favoris, "pending": True}


def _version_panneau() -> str:
    """Change à chaque mise à jour du fichier : force le navigateur à recharger le panneau."""
    try:
        return str(int((Path(__file__).parent / "frontend" / "harmonie-panel.js").stat().st_mtime))
    except OSError:
        return "0"


# Réglages que la télécommande gère elle-même ; le fond d'écran passe par « wallpaper ».


def _settings_du_put(texte: str) -> list | None:
    """Liste « Settings » contenue dans la requête proxy.resource?put de la télécommande
    (JSON complet, transmis par le hub dans l'événement esphome.harmonie_reglages)."""
    try:
        racine = json.loads(texte)
    except (TypeError, ValueError):
        return None
    pile = [racine]
    while pile:
        o = pile.pop()
        if isinstance(o, str) and o[:1] in "{[":
            try:
                pile.append(json.loads(o))
            except ValueError:
                pass
        elif isinstance(o, dict):
            if isinstance(o.get("Settings"), list):
                return o["Settings"]
            pile.extend(o.values())
        elif isinstance(o, list):
            pile.extend(o)
    return None


def reglages_recus(actuels: dict, liste: list) -> dict:
    """Réglages après un changement fait sur la télécommande, qui les envoie tous (valeurs au format
    du panneau : chaînes, « true »/« false » pour les booléens)."""
    nouveaux = dict(actuels)
    for st in liste:
        if not isinstance(st, dict) or not isinstance(st.get("Name"), str):
            continue
        nom, v = st["Name"], st.get("DefaultValue")
        if nom in REGLAGES_IGNORES or not SETTING_NAME.match(nom):
            continue
        # Valeur courante : Values[0] (la télécommande ne change que celle-là, harmony.lua
        # updateRemoteSettings) ; DefaultValue n'est que la valeur par défaut.
        vals = st.get("Values")
        if isinstance(vals, list) and vals and vals[0] is not None:
            v = vals[0]
        if isinstance(v, (dict, list)):
            continue                 # valeur structurée : jamais affichée ni réécrite
        if isinstance(v, bool):
            v = "true" if v else "false"
        elif v is None:
            v = ""
        else:
            v = str(v)
        if nom in BOOL_SETTINGS:
            v = v.lower()
            if v not in ("true", "false"):
                continue
        if len(v) > 120 or not v.isprintable():
            continue
        nouveaux[nom] = v
    return nouveaux


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    store = Store(hass, STORAGE_VERSION, STORAGE_KEY)
    state = {"store": store, "data": await store.async_load() or dict(EMPTY)}
    hass.data[DOMAIN] = state

    await hass.http.async_register_static_paths(
        [StaticPathConfig(URL_BASE, str(Path(__file__).parent / "frontend"), False)])
    await panel_custom.async_register_panel(
        hass, webcomponent_name="harmonie-panel", frontend_url_path="harmonie",
        module_url=f"{URL_BASE}/harmonie-panel.js?v={_version_panneau()}", sidebar_title="Harmony",
        sidebar_icon="mdi:remote", require_admin=True)

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/get_config"})
    @callback
    def ws_get(hass, connection, msg):
        st = hass.data[DOMAIN]
        connection.send_result(msg["id"], {**st["data"], "images_perso": lotmod.images_perso(st["data"], st.get("lot")),
                                                 **lotmod.occupation(st["data"], st.get("lot"))})

    @websocket_api.websocket_command({vol.Required("type"): "harmonie/infos_lot"})
    @callback
    def ws_infos_lot(hass, connection, msg):
        """Séquences et touches d'écran du lot (lecture seule), applis de l'Apple TV."""
        from homeassistant.helpers import entity_registry as er
        st = hass.data[DOMAIN]
        res = ir.infos(st["lot"]) if st.get("lot") else {"activities": {}, "devices": {}}
        reg = er.async_get(hass)
        lecteur = next((e.entity_id for e in reg.entities.values()
                        if e.platform == "apple_tv" and e.domain == "media_player" and not e.disabled_by), None)
        etat = hass.states.get(lecteur) if lecteur else None
        res["apple_tv_apps"] = list((etat.attributes.get("source_list") if etat else None) or [])
        connection.send_result(msg["id"], res)

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/save_config",
                                      vol.Required("config"): dict})
    @websocket_api.async_response
    async def ws_save(hass, connection, msg):
        data = _clean(msg["config"])
        ancien = hass.data[DOMAIN].get("data") or {}

        def sans_touches(c):
            return {**c, "pending": None, "activities": [{**x, "keys": None} for x in c.get("activities") or []]}
        if sans_touches(data) == sans_touches(ancien):
            # touches physiques : jouées par Home Assistant, rien à envoyer à la télécommande
            data["pending"] = ancien.get("pending", False)
        hass.data[DOMAIN]["data"] = data
        await hass.data[DOMAIN]["store"].async_save(data)
        connection.send_result(msg["id"], {**data, "images_perso": lotmod.images_perso(data, hass.data[DOMAIN].get("lot")),
                                                 **lotmod.occupation(data, hass.data[DOMAIN].get("lot"))})

    lot_store = Store(hass, STORAGE_VERSION, LOT_KEY)
    state["lot_store"] = lot_store
    state["lot"] = await lot_store.async_load()      # lot capturé (None tant qu'aucun import)
    if lotmod.completer_icones(state["data"], state["lot"]):
        await store.async_save(state["data"])
    state["a_servir"] = None
    ids_store = Store(hass, STORAGE_VERSION, IDS_KEY)
    state["ids"] = await ids_store.async_load() or {}

    def _ids() -> dict:
        """Correspondance envoyée à la télécommande à la dernière synchro ; à défaut, celle
        que donnerait la configuration actuelle."""
        if state["ids"] or not state.get("lot"):
            return state["ids"]
        ids: dict = {}
        lotmod.appliquer(state["lot"], state["data"], ids)
        return ids

    async def _reglages_telecommande(event) -> None:
        """Modification faite sur la télécommande : le hub transmet la ressource envoyée
        (« nom » : Settings, ActivityList, ou une ressource de favoris)."""
        nom = event.data.get("nom") or "Settings"
        if nom != "Settings":
            await _modif_telecommande(nom, event.data.get("json"))
            return
        liste = _settings_du_put(event.data.get("json"))
        if liste is None:
            _LOGGER.warning("Réglages de la télécommande illisibles")
            return
        data = state["data"]
        avant = data.get("settings") or {}
        apres = reglages_recus(avant, liste)
        changes = {k: v for k, v in apres.items() if avant.get(k) != v}
        if not changes:
            return
        _LOGGER.info("Réglages changés sur la télécommande : %s", changes)
        data = dict(data)
        data["settings"] = apres
        state["data"] = data
        await store.async_save(data)

    async def _modif_telecommande(nom: str, texte) -> None:
        try:
            recu = json.loads(texte) if isinstance(texte, str) else None
        except ValueError:
            recu = None
        if recu is None:
            _LOGGER.warning("Modification %s de la télécommande illisible", nom)
            return
        data, lot = state["data"], state.get("lot")
        if nom == "ActivityList":
            acts = lotmod.chercher(recu, "Activities")
            if not lot or not isinstance(acts, list):
                return
            data2, lot2, changes = lotmod.integrer_activites(lot, data, acts, _ids())
            if not changes:
                return
            state["lot"] = lot2
            await state["lot_store"].async_save(lot2)
        else:
            data2, changes = lotmod.integrer_favoris(data, recu)
            if not changes:
                return
        _LOGGER.info("Modifié sur la télécommande, repris dans Home Assistant : %s", ", ".join(changes))
        state["data"] = data2
        await store.async_save(data2)

    state["annuler_reglages"] = hass.bus.async_listen("esphome.harmonie_reglages", _reglages_telecommande)

    def _lot_applique() -> dict | None:
        """Lot tel qu'envoyé à la télécommande (rôles, codes IR), recalculé si la config change."""
        if not state.get("lot"):
            return None
        cle = (id(state["lot"]), id(state["data"]))
        if state.get("lot_applique_cle") != cle:
            state["lot_applique"] = lotmod.appliquer(state["lot"], state["data"], {})
            state["lot_applique_cle"] = cle
        return state["lot_applique"]

    async def _emettre_ir(khz: int, durees: list[int]) -> None:
        noms = [n for n in hass.services.async_services().get("esphome", {}) if n.endswith("_ir_brut")]
        if not noms:
            raise ValueError("action ir_brut absente : mettre à jour le hub ESPHome (harmony-hub.yaml)")
        await hass.services.async_call("esphome", noms[0], {"khz": khz, "durees": durees}, blocking=True)

    activites = Activites(hass, lambda: state["data"], _ids, _lot_applique, _emettre_ir)
    state["activites"] = activites
    activites.demarrer()

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/import_lot",
                                      vol.Required("lot"): dict})
    @websocket_api.async_response
    async def ws_import_lot(hass, connection, msg):
        """Importe un lot capturé (Native `HARMONY_CAPTURE=1` + Tools/USB/extraire-ressources.py).

        Remplace la configuration affichée par la vue du lot ; le lot lui-même est gardé
        tel quel, c'est lui qui sert de base à toute régénération."""
        try:
            lot = lotmod.lire(msg["lot"])
        except lotmod.LotInvalide as err:
            connection.send_error(msg["id"], "invalid_lot", str(err))
            return
        inventaire = lotmod.inventaire(lot)
        if not inventaire["appareils"] and not inventaire["activites"]:
            connection.send_error(msg["id"], "empty_lot", "aucun appareil ni activité dans ce lot")
            return
        state["lot"] = lot
        state["ids"] = {}               # nouveau lot : les Id- de ses activités font foi
        await ids_store.async_save({})
        await lot_store.async_save(lot)
        state["a_servir"] = None
        data = _clean(lotmod.vers_config(lot))
        data["pending"] = False
        state["data"] = data
        await store.async_save(data)
        connection.send_result(msg["id"], {"inventaire": inventaire, "config": data})

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/export_lot"})
    @websocket_api.async_response
    async def ws_export_lot(hass, connection, msg):
        """Applique la configuration au lot et prépare les ressources à servir."""
        if not state.get("lot"):
            connection.send_error(msg["id"], "no_lot", "importez d'abord un lot")
            return
        nouveau = lotmod.appliquer(state["lot"], state["data"])
        # base = lot importé : une ressource inchangée garde l'etag que la télécommande détient
        state["a_servir"] = lotmod.a_servir(nouveau, state["lot"])
        resume = [{"uri": r["uri"], "etag": r["etag"], "octets": len(json.dumps(r["resource"]))}
                  for r in state["a_servir"]]
        connection.send_result(msg["id"], {"ressources": resume, "inventaire": lotmod.inventaire(nouveau),
                                           "envoye_au_hub": False})

    def _trouver_node() -> str:
        """Nom du hub ESPHome : celui qui expose l'action <node>_ressource_debut."""
        noms = [n[:-len("_ressource_debut")] for n in hass.services.async_services().get("esphome", {})
                if n.endswith("_ressource_debut")]
        if not noms:
            raise ValueError("hub introuvable : ajoutez le hub ESPHome (harmony-hub.yaml) à Home Assistant")
        if len(noms) > 1:
            raise ValueError("plusieurs hubs trouvés (" + ", ".join(sorted(noms)) + ") : précisez node")
        return noms[0]

    async def _synchroniser(node: str | None) -> dict:
        """Génère les ressources depuis la configuration et les envoie au hub."""
        if not state.get("lot"):
            raise ValueError("importez d'abord un lot (onglet Lot)")
        node = node or _trouver_node()
        ids: dict = {}
        nouveau = lotmod.appliquer(state["lot"], state["data"], ids)
        state["a_servir"] = lotmod.a_servir(nouveau, state["lot"])
        appels = await _pousser(node)
        state["ids"] = ids
        await ids_store.async_save(ids)
        data = dict(state["data"])
        data["pending"] = False
        state["data"] = data
        await store.async_save(data)
        return {"node": node, "appels": appels, "ressources": len(state["a_servir"]), "config": data}

    async def _pousser(node: str):
        if not state.get("a_servir"):
            raise ValueError("rien a envoyer : exportez d'abord le lot")

        async def appeler(action, donnees):
            await hass.services.async_call("esphome", f"{node}_{action}", donnees, blocking=True)
        return await hubpush.pousser(state["a_servir"], appeler)

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/pousser_hub",
                                      vol.Required("node"): vol.All(str, vol.Match(r"^[a-z0-9_]{1,40}$"))})
    @websocket_api.async_response
    async def ws_pousser(hass, connection, msg):
        """Envoie au hub les ressources exportees (services esphome.<node>_ressource_*)."""
        try:
            n = await _pousser(msg["node"])
        except Exception as err:  # noqa: BLE001 - renvoye tel quel a l'interface
            connection.send_error(msg["id"], "push_failed", str(err))
            return
        connection.send_result(msg["id"], {"appels": n})

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/synchroniser",
                                      vol.Optional("node"): vol.All(str, vol.Match(r"^[a-z0-9_]{1,40}$"))})
    @websocket_api.async_response
    async def ws_synchroniser(hass, connection, msg):
        """Bouton « Synchroniser » du panneau : génère les ressources et les envoie au hub."""
        try:
            r = await _synchroniser(msg.get("node"))
        except Exception as err:  # noqa: BLE001 - renvoye tel quel a l'interface
            connection.send_error(msg["id"], "sync_failed", str(err))
            return
        connection.send_result(msg["id"], r)

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/synchro_telecommande"})
    @websocket_api.async_response
    async def ws_synchro_telecommande(hass, connection, msg):
        """Bouton « Synchroniser » : la télécommande lance sa synchro (comme depuis son menu)
        et enregistre ce que le hub sert. Ne change rien au chargement des ressources."""
        noms = [n for n in hass.services.async_services().get("esphome", {})
                if n.endswith("_synchroniser_telecommande")]
        if not noms:
            connection.send_error(msg["id"], "sync_failed",
                                  "action synchroniser_telecommande absente : reflasher le hub (harmony-hub.yaml)")
            return
        try:
            await hass.services.async_call("esphome", noms[0], {}, blocking=True)
        except Exception as err:  # noqa: BLE001 - renvoye tel quel a l'interface
            connection.send_error(msg["id"], "sync_failed", str(err))
            return
        connection.send_result(msg["id"], {"service": noms[0]})

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/logo_app",
                                      vol.Required("nom"): vol.All(str, vol.Length(min=1, max=60))})
    @websocket_api.async_response
    async def ws_logo_app(hass, connection, msg):
        """Logos officiels d'une appli : recherche publique de l'App Store (seul le nom de l'appli
        est envoyé). Les images sont rapatriées ici, le navigateur ne peut pas les lire (CORS)."""
        import base64
        from homeassistant.helpers.aiohttp_client import async_get_clientsession
        session = async_get_clientsession(hass)
        try:
            async with session.get("https://itunes.apple.com/search",
                                   params={"term": msg["nom"], "entity": "software", "country": "fr", "limit": 6},
                                   timeout=10) as r:
                res = json.loads(await r.text())
            out = []
            for x in (res.get("results") or [])[:6]:
                url = x.get("artworkUrl100") or x.get("artworkUrl60")
                if not (isinstance(url, str) and url.startswith("https://")):
                    continue
                async with session.get(url, timeout=10) as ri:
                    data = await ri.read()
                if 0 < len(data) <= 200_000:
                    out.append({"nom": str(x.get("trackName") or "")[:60],
                                "type": ri.headers.get("Content-Type", "image/jpeg").split(";")[0],
                                "data": base64.b64encode(data).decode()})
        except Exception as err:  # noqa: BLE001 - renvoye tel quel a l'interface
            connection.send_error(msg["id"], "logo_failed", str(err))
            return
        connection.send_result(msg["id"], {"logos": out})

    async def _service_synchroniser(call):
        await _synchroniser(call.data.get("node"))
    hass.services.async_register(DOMAIN, "synchroniser", _service_synchroniser,
                                 schema=vol.Schema({vol.Optional("node"): vol.Match(r"^[a-z0-9_]{1,40}$")}))

    # Bluetooth du hub (option bluetooth: true) : relais vers les actions ESPHome *_bt_*
    async def _bt(action: str, donnees: dict) -> None:
        noms = [n for n in hass.services.async_services().get("esphome", {}) if n.endswith("_" + action)]
        if not noms:
            raise HomeAssistantError("Bluetooth absent du hub : ajouter « bluetooth: true » et les actions bt_* au YAML")
        await hass.services.async_call("esphome", noms[0], donnees, blocking=True)

    async def _service_bt_touche(call):
        await _bt("bt_touche", {"touche": call.data["touche"], "duree_ms": call.data.get("duree_ms", 60)})

    async def _service_bt_appairer(call):
        await _bt("bt_appairer", {"secondes": call.data.get("secondes", 120)})

    async def _service_bt_oublier(call):
        await _bt("bt_oublier", {})
    hass.services.async_register(DOMAIN, "bt_touche", _service_bt_touche, schema=vol.Schema({
        vol.Required("touche"): vol.Match(r"^[a-z0-9_]{1,20}$"),
        vol.Optional("duree_ms"): vol.All(int, vol.Range(min=20, max=5000))}))
    hass.services.async_register(DOMAIN, "bt_appairer", _service_bt_appairer, schema=vol.Schema({
        vol.Optional("secondes"): vol.All(int, vol.Range(min=10, max=600))}))
    hass.services.async_register(DOMAIN, "bt_oublier", _service_bt_oublier, schema=vol.Schema({}))

    websocket_api.async_register_command(hass, ws_pousser)
    websocket_api.async_register_command(hass, ws_synchroniser)
    websocket_api.async_register_command(hass, ws_synchro_telecommande)
    websocket_api.async_register_command(hass, ws_logo_app)
    websocket_api.async_register_command(hass, ws_get)
    websocket_api.async_register_command(hass, ws_infos_lot)
    websocket_api.async_register_command(hass, ws_save)
    websocket_api.async_register_command(hass, ws_import_lot)
    websocket_api.async_register_command(hass, ws_export_lot)
    return True


async def async_unload_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    if DOMAIN in hass.data and hass.data[DOMAIN].get("activites"):
        hass.data[DOMAIN]["activites"].arreter()
    if DOMAIN in hass.data and hass.data[DOMAIN].get("annuler_reglages"):
        hass.data[DOMAIN]["annuler_reglages"]()
    frontend.async_remove_panel(hass, "harmonie")
    hass.services.async_remove(DOMAIN, "synchroniser")
    hass.data.pop(DOMAIN, None)
    return True
