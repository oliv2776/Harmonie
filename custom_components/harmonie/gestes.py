"""Gestes sur les touches physiques : appui bref, long (ou maintenu), double et triple clic.

La télécommande envoie au hub l'appui puis le relâché de chaque touche ; les trames « maintenu »
intermédiaires restent dans le hub. Tout se déduit donc des instants d'appui et de relâché :

  - appui long : touche encore enfoncée après DUREE_APPUI_LONG → action longue, ou répétition
    de l'action brève toutes les PERIODE_REPETITION (flèches, volume) jusqu'au relâché ;
  - multi-clic (activé touche par touche) : après un relâché, on attend DELAI_MULTI ; un nouvel
    appui de la même touche compte un clic de plus. L'appui bref part donc avec ce retard :
    à n'activer que sur les touches qui en ont besoin.

Sans multi-clic ni action longue, l'appui bref part dès l'appui (aucun retard). Avec une action
longue, il part au relâché. Ce module ne dépend pas de Home Assistant (testable seul) : les
actions sont des objets opaques passés à `lancer`.
"""
from __future__ import annotations

import asyncio
import time
from typing import Any, Awaitable, Callable

DUREE_APPUI_LONG = 0.6
DELAI_REPETITION = 0.5
PERIODE_REPETITION = 0.15
DUREE_MAX_REPETITION = 15.0      # si le relâché se perd
DELAI_MULTI = 0.3


class Gestes:
    def __init__(self, creer_tache: Callable[[Awaitable], asyncio.Task],
                 lancer: Callable[[Any], Awaitable[None]],
                 evenement: Callable[[dict], None]) -> None:
        self._tache = creer_tache
        self._lancer = lancer
        self._evenement = evenement
        self._g: dict | None = None

    # plan : {"court", "long", "double", "triple" : action ou None,
    #         "repeter" : bool (répéter « court » tant que maintenu), "multi" : bool, "infos" : dict}
    def touche(self, touche: str, type_: str, plan: dict) -> None:
        if type_ == "press":
            self._appui(touche, plan)
        elif type_ == "release":
            self._relache(touche, plan)
        elif type_ == "fire":
            self._appui(touche, plan)
            self._relache(touche, plan)

    def _envoyer(self, action) -> None:
        if action is not None:
            self._tache(self._lancer(action))

    def _appui(self, touche: str, plan: dict) -> None:
        g = self._g
        if g and g["touche"] == touche and g["attente"]:
            g["fin"].cancel()
            g["clics"] += 1
            g["attente"] = False
        else:
            if g:
                self._clore(g)
            g = self._g = {"touche": touche, "plan": plan, "clics": 1, "attente": False,
                           "long_fait": False, "court_fait": False, "fin": None, "long": None}
        g["appuye"] = True
        p = g["plan"]
        if g["clics"] == 1 and not p.get("multi") and p.get("long") is None:
            self._envoyer(p.get("court"))           # appui bref sans attente
            g["court_fait"] = True
        if g["clics"] == 1 and (p.get("long") is not None or (p.get("repeter") and p.get("court") is not None)):
            g["long"] = self._tache(self._maintenu(g))

    async def _maintenu(self, g: dict) -> None:
        p = g["plan"]
        if p.get("long") is not None:
            await asyncio.sleep(DUREE_APPUI_LONG)
            g["long_fait"] = True
            await self._lancer(p["long"])
            return
        await asyncio.sleep(DELAI_REPETITION)
        g["long_fait"] = True
        fin = time.monotonic() + DUREE_MAX_REPETITION
        while time.monotonic() < fin:
            debut = time.monotonic()
            await self._lancer(p["court"])
            await asyncio.sleep(max(0.0, PERIODE_REPETITION - (time.monotonic() - debut)))

    def _relache(self, touche: str, plan: dict) -> None:
        g = self._g
        if not g or g["touche"] != touche or not g.get("appuye"):
            # appui perdu (ESPHome ne transmet que le dernier état) : appui bref
            self._envoyer(plan.get("court"))
            self._evenement({"touche": touche, "clics": 1, "long": False, **plan.get("infos", {})})
            return
        g["appuye"] = False
        if g["long"]:
            g["long"].cancel()
        if g["long_fait"]:
            self._evenement({"touche": touche, "clics": g["clics"], "long": True, **g["plan"].get("infos", {})})
            self._g = None
            return
        if g["plan"].get("multi"):
            g["attente"] = True

            async def _fin() -> None:
                await asyncio.sleep(DELAI_MULTI)
                g["fin"] = None
                self._clore(g)
            g["fin"] = self._tache(_fin())
        else:
            self._clore(g)

    def _clore(self, g: dict) -> None:
        """Décide l'action d'un geste terminé (ou interrompu par une autre touche)."""
        if g.get("fin"):
            g["fin"].cancel()
        if g.get("long") and g.get("appuye"):
            g["long"].cancel()
        if self._g is g:
            self._g = None
        if g["long_fait"]:
            return
        p, n = g["plan"], g["clics"]
        if not g["court_fait"]:
            action = (p.get("triple") if n >= 3 else None) or (p.get("double") if n >= 2 else None)
            if action is not None:
                self._envoyer(action)
            else:
                for _ in range(min(n, 3)):
                    self._envoyer(p.get("court"))
        self._evenement({"touche": g["touche"], "clics": n, "long": False, **p.get("infos", {})})
