"""Archives IR en ligne, lues par Home Assistant.

- Protocoles Logitech (archive de pickysysadmin, CC0) : définition d'un protocole absent de la
  ProtocolList du lot, pour émettre les codes « G:… » d'un appareil ajouté depuis l'archive.
- Index des codes (archive d'Afterglow, harmonic-afterglow/harmony-ir-archive, CC0) : quels
  jeux de codes envoient un code donné, et quels modèles utilisent ces jeux. Sert à reconnaître
  un appareil à partir de codes appris. Clé d'un code : `irsig.empreinte`.

Lecture paresseuse et mise en cache en mémoire : quelques petits fichiers par recherche.
"""
from __future__ import annotations

import gzip
import hashlib
import json
from collections import Counter
from urllib.parse import quote

ARCHIVE = "https://raw.githubusercontent.com/pickysysadmin/logitech-harmony-ir-archive/main/"
INDEX = "https://raw.githubusercontent.com/harmonic-afterglow/harmony-ir-archive/main/docs/api/v1/"
CODE_KEY = 1                     # version des règles de clé que irsig.empreinte suit
MAX_CACHE = 300

_cache: dict[str, object] = {}


async def _lire(session, url: str, gz: bool = False):
    if url in _cache:
        return _cache[url]
    async with session.get(url, timeout=30) as r:
        if r.status == 404:
            data = None
        else:
            r.raise_for_status()
            brut = await r.read()
            data = json.loads(gzip.decompress(brut) if gz else brut)
    if len(_cache) > MAX_CACHE:
        _cache.clear()
    _cache[url] = data
    return data


async def protocole(session, nom: str) -> dict | None:
    """Définition Logitech d'un protocole (forme d'une entrée de ProtocolList), par son nom."""
    index = await _lire(session, ARCHIVE + "protocols/index.json") or []
    f = next((p.get("f") for p in index if p.get("n") == nom), None)
    if not f:
        return None
    p = await _lire(session, ARCHIVE + "protocols/" + quote(f))
    d = (p or {}).get("definition")
    return d if isinstance(d, dict) and (d.get("IRSegments") or d.get("CodeSegments")) else None


async def _index_valide(session) -> bool:
    m = await _lire(session, INDEX + "manifest.json") or {}
    return m.get("code_key") == CODE_KEY


async def jeux_envoyant(session, cle: str) -> list[tuple[str, str]]:
    """(jeu de codes, nom de commande) de chaque commande de l'archive dont la 1re trame a
    cette clé."""
    shard = hashlib.sha1(cle.encode()).hexdigest()[:2]
    data = await _lire(session, INDEX + f"codes/{shard}.json.gz", gz=True) or {}
    return [tuple(x) for x in data.get(cle, [])]


async def modeles(session, jeu: str) -> list[dict]:
    data = await _lire(session, INDEX + f"codeset_devices/{jeu[:3]}.json.gz", gz=True) or {}
    return [{"id": x[0], "maker": x[1], "model": x[2], "type": x[3]}
            for x in data.get(jeu, []) if isinstance(x, list) and len(x) >= 4]


async def suggestions(session, cles: list[str], nom: str = "", max_modeles: int = 12) -> dict:
    """Clés de codes appris → modèles probables, rangés par nombre de codes reconnus, puis
    par accord du nom donné à l'appareil avec le fabricant et le modèle. Retourne aussi, pour
    chaque clé, le nom de commande le plus fréquent dans l'archive."""
    if not cles or not await _index_valide(session):
        return {"modeles": [], "noms": {}}
    par_jeu: dict[str, set] = {}
    noms: dict[str, str] = {}
    for cle in dict.fromkeys(cles):
        envois = await jeux_envoyant(session, cle)
        if envois:
            noms[cle] = Counter(n for _, n in envois).most_common(1)[0][0]
        for jeu, _ in envois:
            par_jeu.setdefault(jeu, set()).add(cle)
    if not par_jeu:
        return {"modeles": [], "noms": noms}
    # les jeux qui envoient le plus de codes appris ; un seul code (alimentation LG) en
    # désigne des milliers : on n'en lit que les premiers
    meilleurs = sorted(par_jeu.items(), key=lambda kv: -len(kv[1]))[:20]
    mots = {m for m in nom.lower().replace("-", " ").split() if len(m) > 1}
    out = []
    for jeu, trouves in meilleurs:
        for m in await modeles(session, jeu):
            texte = f"{m['maker']} {m['model']} {m['type']}".lower()
            accord = sum(1 for x in mots if x in texte)
            out.append({**m, "codeset": jeu, "trouves": len(trouves), "accord": accord})
    out.sort(key=lambda m: (-m["trouves"], -m["accord"], m["maker"].lower(), m["model"].lower()))
    vus, uniques = set(), []
    for m in out:
        if m["id"] in vus:
            continue
        vus.add(m["id"])
        uniques.append(m)
    return {"modeles": uniques[:max_modeles], "noms": noms, "codes": len(dict.fromkeys(cles))}
