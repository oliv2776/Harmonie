"""Poussee des ressources du lot vers le hub (ESP32), sans dependance a Home Assistant.

Chaque ressource est compressee ici (deflate brut, Z_SYNC_FLUSH : l'ESP32 n'a pas la place de
le faire) puis decoupee en morceaux base64 envoyes par les actions ESPHome
ressource_debut / ressource_morceau / ressource_fin (voir esphome/harmony-hub.yaml).
Le nom de la ressource est calcule comme le fait le hub (resNomDepuisUri, resource_core.h)."""
from __future__ import annotations

import base64
import json
import zlib
from typing import Awaitable, Callable

MORCEAU = 480          # octets bruts par appel (-> 640 caracteres base64 ; le hub accepte 768 octets)
MAX_DEFLATE = 262144   # limite du hub
MAX_RESSOURCES = 12




def _sans_null(v):
    """Retire les membres à null, comme le fait la télécommande quand elle décode puis réécrit
    une ressource reçue en USB (une table Lua ne garde pas les valeurs nil). Par radio, elle
    enregistre les octets du hub tels quels : DeviceList et MapList, avec leurs centaines de
    null, faisaient échouer le redémarrage de son moteur (« unable to restart harmony engine »)."""
    if isinstance(v, dict):
        return {k: _sans_null(x) for k, x in v.items() if x is not None}
    if isinstance(v, list):
        return [_sans_null(x) for x in v]
    return v

def _int32(v: int) -> int:
    """Les actions ESPHome n'acceptent que des entiers signés 32 bits ; le hub
    reconvertit en non signé (static_cast<uint32_t>)."""
    return v - (1 << 32) if v >= (1 << 31) else v

def nom_ressource(uri: str) -> str:
    """Meme regle que resNomDepuisUri : dernier segment du chemin, sans requete."""
    if "HomeAutomationService/Config" in uri:
        return "AutomationConfig"
    chemin = uri.split("?", 1)[0].rstrip("/")
    nom = chemin.rsplit("/", 1)[-1]
    if not nom or len(nom) >= 24:
        raise ValueError(f"nom de ressource inutilisable : {uri!r}")
    return nom


def preparer(ressource: dict, max_age: int = 60) -> dict:
    """uri/etag/resource -> description poussable (compression + empreintes)."""
    brut = json.dumps(_sans_null(ressource["resource"]), separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    d = c.compress(brut) + c.flush(zlib.Z_SYNC_FLUSH)
    if len(d) > MAX_DEFLATE:
        raise ValueError(f"{ressource['uri']} : {len(d)} octets compresses (max {MAX_DEFLATE})")
    etag = ressource["etag"]
    if len(etag) >= 48:
        raise ValueError("etag trop long pour le hub")
    return {"nom": nom_ressource(ressource["uri"]), "etag": etag, "hetag": etag, "max_age": max_age,
            "def_len": len(d), "raw_len": len(brut), "adler": _int32(zlib.adler32(brut)), "deflate": d}


def morceaux(p: dict, taille: int = MORCEAU) -> list[tuple[int, str]]:
    d = p["deflate"]
    return [(o, base64.b64encode(d[o:o + taille]).decode()) for o in range(0, len(d), taille)]


def plan(a_servir: list[dict]) -> list[tuple[str, dict]]:
    """Suite ordonnee d'appels (action, donnees) ; commence par effacer l'ancien jeu."""
    prep = [preparer(r) for r in a_servir]
    noms = [p["nom"] for p in prep]
    if len(set(noms)) != len(noms):
        raise ValueError("deux ressources portent le meme nom : " + ", ".join(sorted(noms)))
    if len(prep) > MAX_RESSOURCES:
        raise ValueError(f"{len(prep)} ressources (max {MAX_RESSOURCES})")
    appels: list[tuple[str, dict]] = [("ressources_effacer", {})]
    for p in prep:
        appels.append(("ressource_debut", {k: p[k] for k in
                       ("nom", "etag", "hetag", "max_age", "def_len", "raw_len", "adler")}))
        for off, b64 in morceaux(p):
            appels.append(("ressource_morceau", {"nom": p["nom"], "offset": off, "donnees": b64}))
        appels.append(("ressource_fin", {"nom": p["nom"]}))
    return appels


async def pousser(a_servir: list[dict], appeler: Callable[[str, dict], Awaitable[None]]) -> int:
    """Execute le plan ; `appeler(action, donnees)` fait l'appel de service. Retourne le nombre d'appels."""
    appels = plan(a_servir)
    for action, donnees in appels:
        await appeler(action, donnees)
    return len(appels)
