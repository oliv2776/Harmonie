"""Activités lancées depuis la télécommande → étapes Home Assistant.

Le hub ESPHome publie le capteur « Activité en cours » (sensor.<hub>_activite_en_cours) :
l'Id- de l'activité demandée par la télécommande, ou « aucune » à l'arrêt. À chaque
changement :

- les appareils Home Assistant de l'activité précédente qui ne servent pas dans la nouvelle
  sont éteints (comme le fait Harmony pour ses appareils IR) ;
- les étapes Home Assistant de la nouvelle activité sont jouées dans l'ordre (luminosité et
  couleur comprises pour une lumière) ;
- l'événement `harmonie_activite` est émis (activite_id, nom, action « demarrage » / « arret »)
  pour les automatisations de l'utilisateur.

Les étapes IR ne sont pas jouées ici : c'est le rôle du hub (émetteur infrarouge).
Au démarrage de Home Assistant, l'activité en cours est seulement mémorisée, rien n'est rejoué.
"""
from __future__ import annotations

import json
import logging
import re
from typing import Any, Callable

from homeassistant.const import EVENT_STATE_CHANGED, STATE_UNAVAILABLE, STATE_UNKNOWN
from homeassistant.core import Event, HomeAssistant, callback
from homeassistant.helpers import entity_registry as er

_LOGGER = logging.getLogger(__name__)

SUFFIXE_CAPTEUR = "_activite_en_cours"
SUFFIXE_COMMANDE = "_commande_recue"      # « n|<json control.button> » ou « n|brut:<hex> »
EVENEMENT_TOUCHE = "harmonie_touche"
AUCUNE = "aucune"
EVENEMENT = "harmonie_activite"
PAS_LUMINOSITE = 10      # « Luminosité + / - » : pas en %


def _est_capteur(hass: HomeAssistant, entity_id: str, suffixe: str = SUFFIXE_CAPTEUR) -> bool:
    if not (entity_id.startswith("sensor.") and entity_id.endswith(suffixe)):
        return False
    entree = er.async_get(hass).async_get(entity_id)
    return entree is None or entree.platform == "esphome"


def _valeur(etat) -> str | None:
    """Id- annoncé par le hub, AUCUNE, ou None si le hub est injoignable."""
    if etat is None or etat.state in (STATE_UNKNOWN, STATE_UNAVAILABLE, ""):
        return None
    return etat.state


def appel_service(appareil: dict, commande: str, donnees: dict | None = None) -> tuple[str, str, dict] | None:
    """Commande d'un appareil Home Assistant → (domaine, service, données) ; None si inconnue.

    Le panneau donne à chaque commande un code « ha:<domaine>.<service> » ; les réglages
    de lumière d'une étape (luminosité %, kelvin, RVB) deviennent les données du service."""
    entite = appareil.get("ha_entity") or ""
    if appareil.get("type") != "ha" or "." not in entite:
        return None
    code = next((c.get("keycode", "") for c in appareil.get("commands", []) if c.get("name") == commande), "")
    if not code.startswith("ha:") or "." not in code[3:]:
        return None
    domaine, service = code[3:].split(".", 1)
    data: dict[str, Any] = {"entity_id": entite}
    if domaine == "light" and service in ("brightness_up", "brightness_down"):
        service = "turn_on"
        data["brightness_step_pct"] = PAS_LUMINOSITE if code.endswith("_up") else -PAS_LUMINOSITE
    if domaine == "light" and service == "turn_on" and donnees:
        if "brightness" in donnees:
            data["brightness_pct"] = donnees["brightness"]
        if "rgb" in donnees:
            data["rgb_color"] = list(donnees["rgb"])
        elif "kelvin" in donnees:
            data["color_temp_kelvin"] = donnees["kelvin"]
    return domaine, service, data


def touche(cfg: dict, ids: dict, valeur: str) -> tuple[dict | None, str | None, dict]:
    """Valeur du capteur « Commande reçue » → (appareil du panneau, nom de commande, détails).

    La télécommande envoie control.button?press {deviceId, indexInMenu} : indexInMenu est la
    place de la touche dans la carte générée par lot._cartes_appareils (ordre des commandes)."""
    _, _, charge = valeur.partition("|")
    infos: dict[str, Any] = {"brut": charge}
    if not charge.startswith("{"):
        return None, None, infos
    try:
        j = json.loads(charge)
    except ValueError:
        return None, None, infos
    cmd = str(j.get("cmd", ""))
    data = j.get("data") if isinstance(j.get("data"), dict) else {}
    infos.update({"cmd": cmd, "data": data})
    if not re.search(r"control\.button\?(press|fire)$", cmd):
        return None, None, infos
    id_panneau = ids.get("d" + str(data.get("deviceId")))
    appareil = next((d for d in cfg.get("devices", []) if d.get("id") == id_panneau), None)
    index = data.get("indexInMenu")
    if appareil is None or not isinstance(index, int):
        return appareil, None, infos
    commandes = [c["name"] for c in appareil.get("commands", []) if c.get("name")]
    return appareil, commandes[index] if 0 <= index < len(commandes) else None, infos


def plan(cfg: dict, ancienne: str | None, nouvelle: str | None) -> list[tuple[str, str, dict]]:
    """Appels de services pour passer de l'activité `ancienne` à `nouvelle` (ids du panneau,
    None = aucune) : extinctions d'abord, puis étapes de la nouvelle activité."""
    appareils = {d["id"]: d for d in cfg.get("devices", []) if d.get("type") == "ha"}
    activites = {a["id"]: a for a in cfg.get("activities", [])}
    av = activites.get(ancienne) if ancienne else None
    ap = activites.get(nouvelle) if nouvelle else None
    garder = {s["device"] for s in (ap or {}).get("steps", [])}
    appels = []
    deja = set()
    for s in (av or {}).get("steps", []):
        d = appareils.get(s["device"])
        if d is None or d["id"] in garder or d["id"] in deja:
            continue
        deja.add(d["id"])
        p = d.get("power") or {}
        off = (p.get("off") or [None])[0]
        a = appel_service(d, off) if off else None
        if a:
            appels.append(a)
    for s in (ap or {}).get("steps", []):
        d = appareils.get(s["device"])
        a = appel_service(d, s.get("command", ""), s.get("data")) if d else None
        if a:
            appels.append(a)
    return appels


class Activites:
    """Suit le capteur du hub et joue les étapes Home Assistant des activités."""

    def __init__(self, hass: HomeAssistant, config: Callable[[], dict], ids: Callable[[], dict]) -> None:
        self.hass = hass
        self._config = config        # configuration du panneau (appareils, activités)
        self._ids = ids              # Id- télécommande (chaîne) → id d'activité du panneau
        self._courante: str | None = None    # Id- de l'activité en cours (None = aucune / inconnue)
        self._annuler: Callable[[], None] | None = None

    @callback
    def demarrer(self) -> None:
        for etat in self.hass.states.async_all("sensor"):
            if _est_capteur(self.hass, etat.entity_id):
                v = _valeur(etat)
                self._courante = None if v in (None, AUCUNE) else v
        self._annuler = self.hass.bus.async_listen(EVENT_STATE_CHANGED, self._changement)
        self._annuler_cmd = self.hass.bus.async_listen(EVENT_STATE_CHANGED, self._commande)

    @callback
    def arreter(self) -> None:
        if self._annuler:
            self._annuler()
            self._annuler = None
        if getattr(self, "_annuler_cmd", None):
            self._annuler_cmd()
            self._annuler_cmd = None

    @callback
    def _commande(self, event: Event) -> None:
        entity_id = event.data.get("entity_id", "")
        if not entity_id.endswith(SUFFIXE_COMMANDE) or not _est_capteur(self.hass, entity_id, SUFFIXE_COMMANDE):
            return
        etat = event.data.get("new_state")
        if etat is None or etat.state in (STATE_UNKNOWN, STATE_UNAVAILABLE, "") or "|" not in etat.state:
            return
        if event.data.get("old_state") is None:      # (re)chargement de l'entité, pas un appui
            return
        appareil, commande, infos = touche(self._config(), self._ids(), etat.state)
        self.hass.bus.async_fire(EVENEMENT_TOUCHE, {"appareil": (appareil or {}).get("name"),
                                                    "commande": commande, **infos})
        if appareil is None or commande is None:
            _LOGGER.info("Commande de la télécommande non reconnue : %s", etat.state)
            return
        a = appel_service(appareil, commande)
        if a:
            self.hass.async_create_task(self._appeler([a]))

    @callback
    def _changement(self, event: Event) -> None:
        entity_id = event.data.get("entity_id", "")
        if not entity_id.startswith("sensor.") or not _est_capteur(self.hass, entity_id):
            return
        v = _valeur(event.data.get("new_state"))
        if v is None:        # hub hors ligne : on ne touche à rien
            return
        nouvelle = None if v == AUCUNE else v
        if nouvelle == self._courante:
            return
        ancienne, self._courante = self._courante, nouvelle
        self.hass.async_create_task(self._appliquer(ancienne, nouvelle))

    def _nom(self, id_panneau: str | None) -> str:
        return next((a.get("name", "") for a in self._config().get("activities", []) if a.get("id") == id_panneau), "")

    async def _appliquer(self, ancienne: str | None, nouvelle: str | None) -> None:
        ids = self._ids()
        av, ap = ids.get(ancienne) if ancienne else None, ids.get(nouvelle) if nouvelle else None
        if nouvelle and ap is None:
            _LOGGER.warning("Activité %s inconnue du panneau (synchroniser la télécommande ?)", nouvelle)
        if ancienne:
            self.hass.bus.async_fire(EVENEMENT, {"activite_id": ancienne, "nom": self._nom(av), "action": "arret"})
        if nouvelle:
            self.hass.bus.async_fire(EVENEMENT, {"activite_id": nouvelle, "nom": self._nom(ap), "action": "demarrage"})
        await self._appeler(plan(self._config(), av, ap))

    async def _appeler(self, appels: list[tuple[str, str, dict]]) -> None:
        for domaine, service, data in appels:
            try:
                await self.hass.services.async_call(domaine, service, data, blocking=True)
            except Exception as err:  # noqa: BLE001 - une étape en échec ne bloque pas les suivantes
                _LOGGER.warning("Étape %s.%s sur %s : %s", domaine, service, data.get("entity_id"), err)
