"""Activités lancées depuis la télécommande → étapes Home Assistant.

Le hub ESPHome publie le capteur « Activité en cours » (sensor.<hub>_activite_en_cours) :
l'Id- de l'activité demandée par la télécommande, ou « aucune » à l'arrêt. À chaque
changement :

- les appareils Home Assistant de l'activité précédente qui ne servent pas dans la nouvelle
  sont éteints (comme le fait Harmony pour ses appareils IR), sauf si l'activité précédente a
  l'option « laisser allumé » (keep_on) : ils restent allumés jusqu'au prochain « Off » ;
- les étapes Home Assistant de la nouvelle activité sont jouées dans l'ordre (luminosité et
  couleur comprises pour une lumière) ;
- l'événement `harmonie_activite` est émis (activite_id, nom, action « demarrage » / « arret »)
  pour les automatisations de l'utilisateur.

Les étapes IR ne sont pas jouées ici : c'est le rôle du hub (émetteur infrarouge).
Au démarrage de Home Assistant, l'activité en cours est seulement mémorisée, rien n'est rejoué.
"""
from __future__ import annotations

import asyncio
import json
import logging
import re
from typing import Any, Callable

from homeassistant.const import EVENT_STATE_CHANGED, STATE_UNAVAILABLE, STATE_UNKNOWN
from homeassistant.core import Event, HomeAssistant, callback
from homeassistant.helpers import entity_registry as er

from . import gestes, ir

_LOGGER = logging.getLogger(__name__)

SUFFIXE_CAPTEUR = "_activite_en_cours"
SUFFIXE_COMMANDE = "_commande_recue"      # « n|<json control.button> » ou « n|brut:<hex> »
EVENEMENT_TOUCHE = "harmonie_touche"
AUCUNE = "aucune"
EVENEMENT = "harmonie_activite"
EVENEMENT_GESTE = "harmonie_geste"      # touche physique : clics (1 à 3) et appui long
PAS_LUMINOSITE = 10      # « Luminosité + / - » : pas en %
# Touches physiques à appui long sur l'Apple TV (réseau) ; délai avant d'envoyer la version longue
TOUCHES_LONGUES = frozenset({"Select", "Menu", "Home", "Play", "Pause"})
# Touches répétées tant qu'elles restent enfoncées (voir gestes.py)
TOUCHES_REPETEES = frozenset({"DirectionUp", "DirectionDown", "DirectionLeft", "DirectionRight",
                              "VolumeUp", "VolumeDown", "ChannelUp", "ChannelDown",
                              "SwipeUp", "SwipeDown", "SwipeLeft", "SwipeRight"})
# Touches du clavier / de la souris Bluetooth du hub répétées quand la touche reste enfoncée
BT_REPETEES = frozenset({"haut", "bas", "gauche", "droite", "volume_plus", "volume_moins",
                         "souris_haut", "souris_bas", "souris_gauche", "souris_droite",
                         "molette_haut", "molette_bas", "page_haut", "page_bas"})
RIEN = ("rien",)        # action « événement seulement » choisie dans le panneau


def _touche_bt(appareil: dict, commande: str) -> str | None:
    """Touche du clavier Bluetooth du hub derrière une commande d'appareil, sinon None."""
    a = appel_service(appareil, commande)
    return a[2].get("touche") if a and a[:2] == ("harmonie", "bt_touche") else None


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
    from .lot import COULEURS
    if entite.startswith("light.") and commande in COULEURS:     # touche couleur de l'activité
        commande, donnees = "Allumer", COULEURS[commande]
        code = "ha:light.turn_on"
    else:
        code = next((c.get("keycode", "") for c in appareil.get("commands", []) if c.get("name") == commande), "")
    if code.startswith("bt:") and code[3:]:     # appareil Bluetooth : touche envoyée par le clavier Bluetooth du hub
        return "harmonie", "bt_touche", {"touche": code[3:]}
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


# Requête « optimisée » control.button (hal de la télécommande, 0x25a50) : octet 0 = 0 press,
# 1 hold, 2 release, 3 fire ; octet 1 = champs présents ; puis un varint LEB128 par champ,
# dans cet ordre. buttonKey est un index dans TOUCHES_HAL.
CHAMPS_BRUTS = ("buttonKey", "indexInMenu", "deviceId", "functionGroupType", "sequenceId",
                "keyLatency", "timestamp", "ulem")
TYPES_BRUTS = ("press", "hold", "release", "fire")
TOUCHES_HAL = ("Blue", "ChannelDown", "ChannelUp", "DVR", "DirectionDown", "DirectionLeft",
               "DirectionRight", "DirectionUp", "Exit", "FastForward", "Favorites", "Green", "Guide",
               "Home", "Info", "Menu", "Pause", "Play", "PowerOffActivity", "PrevChannel", "Record",
               "Red", "Rewind", "Select", "Stop", "VolumeDown", "VolumeMute", "VolumeUp", "Yellow")


def decoder_brut(hexa: str) -> dict | None:
    """« brut:<hex> » du hub → {"cmd": "control.button?…", "data": {…}} ; None si illisible."""
    try:
        b = bytes.fromhex(hexa)
    except ValueError:
        return None
    if len(b) < 2 or b[0] > 3:
        return None
    data: dict[str, Any] = {}
    i = 2
    for bit, nom in enumerate(CHAMPS_BRUTS):
        if not b[1] & (1 << bit):
            continue
        v = dec = 0
        while True:
            if i >= len(b):
                return None
            o = b[i]
            i += 1
            v |= (o & 0x7F) << dec
            dec += 7
            if not o & 0x80:
                break
        data[nom] = v
    if "buttonKey" in data:
        k = data["buttonKey"]
        data["buttonKey"] = TOUCHES_HAL[k] if k < len(TOUCHES_HAL) else k
    return {"cmd": "control.button?" + TYPES_BRUTS[b[0]], "data": data}


def touche(cfg: dict, ids: dict, valeur: str, activite: str | None = None,
           lot: dict | None = None) -> tuple[dict | None, str | None, dict]:
    """Valeur du capteur « Commande reçue » → (appareil du panneau, nom de commande, détails).

    `activite` : id du panneau de l'activité en cours. La télécommande envoie
    control.button?press avec :
      - deviceId + indexInMenu : touche d'écran d'un appareil (ordre de ses commandes,
        lot._cartes_appareils) ;
      - indexInMenu seul : touche d'écran de l'activité (lot.boutons_activite) ;
      - buttonKey seul : touche physique de l'activité (lot.touches_activite)."""
    from .lot import boutons_activite, touches_activite
    _, _, charge = valeur.partition("|")
    infos: dict[str, Any] = {"brut": charge}
    if charge.startswith("brut:"):
        j = decoder_brut(charge[5:])
    elif charge.startswith("{"):
        try:
            j = json.loads(charge)
        except ValueError:
            j = None
    else:
        j = None
    if not isinstance(j, dict):
        return None, None, infos
    cmd = str(j.get("cmd", ""))
    data = j.get("data") if isinstance(j.get("data"), dict) else {}
    infos.update({"cmd": cmd, "data": data})
    index = data.get("indexInMenu")
    # Touche d'écran : l'appui et le relâché arrivent à quelques ms d'écart et ESPHome ne
    # transmet que le dernier état du capteur : l'appui est presque toujours perdu. Le
    # relâché d'une touche d'écran (indexInMenu) vaut donc appui ; `Activites` évite le doublon.
    if cmd.endswith("engine?changeChannel"):
        # favori de la page Favoris (lot._poser_favoris) : numéro → action du panneau
        from .lot import favori_numero
        f = favori_numero(cfg, data.get("channel"))
        if f is None:
            return None, None, infos
        d = next((x for x in cfg.get("devices", []) if x.get("id") == f.get("device")), None)
        infos["favori"] = f.get("label")
        return (d, f.get("command") if d else None, infos)
    relache_ecran = cmd.endswith("?release") and isinstance(index, int)
    if not (re.search(r"control\.button\?(press|fire)$", cmd) or relache_ecran):
        return None, None, infos
    if data.get("deviceId") is None:
        act = next((a for a in cfg.get("activities", []) if a.get("id") == activite), None)
        if act is None:
            return None, None, infos
        if isinstance(index, int):
            return (*bouton_ecran_panneau(cfg, act, index, lot), infos)
        d, c = touches_activite(cfg, act).get(str(data.get("buttonKey")), (None, None))
        return d, c, infos
    id_panneau = ids.get("d" + str(data.get("deviceId")))
    appareil = next((d for d in cfg.get("devices", []) if d.get("id") == id_panneau), None)
    if appareil is None or not isinstance(index, int):
        return appareil, None, infos
    commandes = [c["name"] for c in appareil.get("commands", []) if c.get("name")]
    return appareil, commandes[index] if 0 <= index < len(commandes) else None, infos


def bouton_ecran_panneau(cfg: dict, act: dict, index: int, lot: dict | None = None) -> tuple[dict | None, str | None]:
    """Touche d'écran n° `index` d'une activité → (appareil du panneau, commande).

    Ordre : écran choisi dans le panneau (« screen », écrit dans la carte au moment de la
    synchro), sinon touches générées pour une activité créée dans HA, sinon la carte du lot
    (activité venue de Harmony)."""
    from .lot import boutons_activite
    ecran = act.get("screen")
    if isinstance(ecran, list):
        if 0 <= index < len(ecran):
            b = ecran[index]
            d = next((x for x in cfg.get("devices", []) if x.get("id") == b.get("device")), None)
            return (d, b.get("command")) if d else (None, None)
        return None, None
    if act.get("origin_id") is None or lot is None:
        boutons = boutons_activite(cfg, act)
        return boutons[index] if 0 <= index < len(boutons) else (None, None)
    cible = ir.bouton_ecran(lot, act["origin_id"], index)
    if not cible:
        return None, None
    d = next((x for x in cfg.get("devices", []) if x.get("origin_id") == cible[0]), None)
    return (d, cible[1]) if d else (None, None)


def plan_arret(cfg: dict, ancienne: str | None, nouvelle: str | None, laisses: set | None = None) -> list:
    """Extinctions seules de plan() (appareils HA de l'activité quittée)."""
    return plan(cfg, ancienne, nouvelle, laisses, marche=False)


def plan(cfg: dict, ancienne: str | None, nouvelle: str | None,
         laisses: set | None = None, marche: bool = True) -> list[tuple[str, str, dict]]:
    """Appels de services pour passer de l'activité `ancienne` à `nouvelle` (ids du panneau,
    None = aucune) : extinctions d'abord, puis étapes de la nouvelle activité.

    `laisses` : appareils laissés allumés par une activité « keep_on » quittée plus tôt ; mis à
    jour sur place, et éteints à « Off »."""
    appareils = {d["id"]: d for d in cfg.get("devices", []) if d.get("type") == "ha"}
    activites = {a["id"]: a for a in cfg.get("activities", [])}
    av = activites.get(ancienne) if ancienne else None
    ap = activites.get(nouvelle) if nouvelle else None
    garder = {s["device"] for s in (ap or {}).get("steps", [])}
    # option « laisser allumé » de l'activité quittée : rien n'est éteint en passant à une autre
    # activité ; seul « Off » (aucune activité) éteint encore ses appareils
    laisses = laisses if laisses is not None else set()
    if av and av.get("keep_on") and ap is not None:
        gardes = {s["device"] for s in av.get("steps", [])} - garder
        laisses |= gardes
        garder |= gardes
    etapes_off = list((av or {}).get("steps", []))
    if ap is None:       # « Off » : on éteint aussi ce qui avait été laissé allumé
        etapes_off += [{"device": d} for d in sorted(laisses)]
        laisses.clear()
    else:
        laisses -= {s["device"] for s in ap.get("steps", [])}
    appels = []
    deja = set()
    for s in etapes_off:
        d = appareils.get(s["device"])
        if d is None or d["id"] in garder or d["id"] in deja:
            continue
        deja.add(d["id"])
        p = d.get("power") or {}
        off = (p.get("off") or [None])[0]
        a = appel_service(d, off) if off else None
        if a:
            appels.append(a)
    for s in (ap or {}).get("steps", []) if marche else []:
        d = appareils.get(s["device"])
        a = appel_service(d, s.get("command", ""), s.get("data")) if d else None
        if a:
            appels.append(a)
    return appels


class Activites:
    """Suit le capteur du hub et joue les étapes Home Assistant des activités."""

    def __init__(self, hass: HomeAssistant, config: Callable[[], dict], ids: Callable[[], dict],
                 lot: Callable[[], dict | None] | None = None, emettre_ir: Callable | None = None) -> None:
        self.hass = hass
        self._lot = lot              # lot tel qu'envoyé à la télécommande (codes IR, rôles)
        self._emettre_ir = emettre_ir    # coroutine (khz, durées) → action ESPHome du hub
        self._allumes_ir: set = set()    # appareils IR supposés allumés (Id- du lot)
        self._verrou_ir = asyncio.Lock()
        self._config = config        # configuration du panneau (appareils, activités)
        self._ids = ids              # Id- télécommande (chaîne) → id d'activité du panneau
        self._courante: str | None = None    # Id- de l'activité en cours (None = aucune / inconnue)
        self._annuler: Callable[[], None] | None = None
        self._relaches_vus = False   # le hub transmet les relâchés des touches physiques
        self._gestes = gestes.Gestes(hass.async_create_task, self._lancer, self._geste)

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
        ancien = event.data.get("old_state")
        deja_vue = etat.state == getattr(self, "_derniere_commande", None)
        self._derniere_commande = etat.state
        if ancien is None:      # (re)chargement de l'entité, pas un appui
            return
        # Reconnexion du hub à Home Assistant : il republie la dernière valeur du capteur
        # (indisponible → même valeur). Ce n'est pas un appui : sans ce filtre, la dernière
        # touche était rejouée à chaque reconnexion de l'API (toutes les ~95 s le 2026-12-07).
        if ancien.state == STATE_UNAVAILABLE and deja_vue:
            return
        ids = self._ids()
        appareil, commande, infos = touche(self._config(), ids, etat.state,
                                           ids.get(self._courante) if self._courante else None,
                                           self._lot() if self._lot else None)
        # doublon appui + relâché d'une même touche d'écran (voir touche()) : une seule action
        index = (infos.get("data") or {}).get("indexInMenu")
        if isinstance(index, int) and commande is not None:
            cle = ((infos.get("data") or {}).get("deviceId"), index)
            if str(infos.get("cmd", "")).endswith("?release"):
                if getattr(self, "_dernier_appui", None) == cle:
                    self._dernier_appui = None
                    return
            else:
                self._dernier_appui = cle
        self.hass.bus.async_fire(EVENEMENT_TOUCHE, {"appareil": (appareil or {}).get("name"),
                                                    "commande": commande, **infos})
        data = infos.get("data") or {}
        cmd = str(infos.get("cmd", ""))
        physique = (data.get("buttonKey") is not None and data.get("deviceId") is None
                    and data.get("indexInMenu") is None)
        if physique and cmd.endswith("?release") and not self._relaches_vus:
            self._relaches_vus = True        # son appui est déjà parti par l'ancien chemin
            return
        m = re.search(r"control\.button\?(press|release|fire)$", cmd)
        if physique and self._relaches_vus and m:
            # hub à jour : appui bref / long / multi-clic décidés ici (gestes.py)
            touche_nom = str(data["buttonKey"])
            if isinstance(data["buttonKey"], int):
                # numéro hors de TOUCHES_HAL (geste de l'écran tactile ?) : à identifier
                _LOGGER.warning("Touche n° %s inconnue (%s, brut %s)", data["buttonKey"], cmd,
                                infos.get("brut"))
            self._gestes.touche(touche_nom, m.group(1), self._plan_touche(touche_nom))
            return
        if appareil is None or commande is None:
            # touche physique d'une activité du lot : carte ActivityButtonMap → code IR
            data = infos.get("data") or {}
            lot = self._lot() if self._lot else None
            cmd = str(infos.get("cmd", ""))
            if lot and data.get("deviceId") is None and data.get("buttonKey") is not None:
                touche_nom = str(data["buttonKey"])
                cible = ir.touche_activite(lot, self._courante, touche_nom)
                d_ha = self._appareil_ha(cible[0]) if cible else None
                if d_ha is not None and re.search(r"control\.button\?(press|fire)$", cmd):
                    a = appel_service(d_ha, cible[1])
                    if a:
                        self.hass.async_create_task(self._appeler([a]))
                    return
                if cible and re.search(r"control\.button\?(press|hold|fire)$", cmd):
                    self.hass.async_create_task(self._jouer_ir([("ir", cible[0], cible[1])], sequence=False))
                    return
            _LOGGER.info("Commande de la télécommande non reconnue : %s", etat.state)
            return
        a = appel_service(appareil, commande)
        if a:
            self.hass.async_create_task(self._appeler([a]))
        elif appareil.get("origin_id") is not None:
            # appareil infrarouge du lot : le hub émet le code Harmony de la commande
            self.hass.async_create_task(self._jouer_ir([("ir", appareil["origin_id"], commande)], sequence=False))

    @callback
    def _changement(self, event: Event) -> None:
        entity_id = event.data.get("entity_id", "")
        if not entity_id.startswith("sensor.") or not _est_capteur(self.hass, entity_id):
            return
        v = _valeur(event.data.get("new_state"))
        if v is None:        # hub hors ligne : on ne touche à rien
            return
        # Redémarrage du hub : il a perdu l'activité et publie « aucune » en revenant, alors que
        # la télécommande la poursuit. Ce n'est pas un « Off » : sans ce filtre, chaque
        # redémarrage éteignait les appareils HA de l'activité (lumière du salon, 2026-12-07).
        if v == AUCUNE and _valeur(event.data.get("old_state")) is None and self._courante is not None:
            _LOGGER.info("Hub reconnecté sans activité : %s gardée", self._courante)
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
        if not hasattr(self, "_laisses"):
            self._laisses: set = set()
        lot = self._lot() if self._lot else None
        cfg = self._config()
        act = next((a for a in cfg.get("activities", []) if a.get("id") == ap), None) if ap else None
        etapes_lot = self._etapes_perso(cfg, act)
        if lot and etapes_lot is not None:
            # séquence choisie dans le panneau : extinctions HA, puis les étapes dans l'ordre
            await self._appeler(plan_arret(cfg, av, ap, self._laisses))
            await self._jouer_ir(ir.sequence_perso(lot, etapes_lot, self._allumes_ir))
            return
        await self._appeler(plan(cfg, av, ap, self._laisses))
        if lot:
            await self._jouer_ir(ir.sequence_activite(lot, nouvelle, self._allumes_ir))

    @staticmethod
    def _etapes_perso(cfg: dict, act: dict | None) -> list[tuple] | None:
        """Étapes de l'activité si elle a une séquence personnalisée (au moins une étape sur un
        appareil du lot) : (Id- du lot ou None, commande, délai, appel HA). Sinon None : la
        séquence de la télécommande (rôles du lot) s'applique."""
        if not act:
            return None
        devs = {d["id"]: d for d in cfg.get("devices", [])}
        etapes = act.get("steps") or []
        if not any((devs.get(s.get("device")) or {}).get("type") != "ha"
                   and (devs.get(s.get("device")) or {}).get("origin_id") is not None for s in etapes):
            return None
        out = []
        for s in etapes:
            d = devs.get(s.get("device"))
            if d is None:
                continue
            if d.get("type") == "ha":
                out.append((None, s.get("command", ""), s.get("delay") or 0, appel_service(d, s.get("command", ""), s.get("data"))))
            elif d.get("origin_id") is not None:
                out.append((d["origin_id"], s.get("command", ""), s.get("delay") or 0, None))
        return out

    def _activite_panneau(self) -> dict | None:
        id_panneau = self._ids().get(self._courante) if self._courante else None
        return next((a for a in self._config().get("activities", []) if a.get("id") == id_panneau), None)

    def _appareil_ha(self, dev_id) -> dict | None:
        """Appareil Home Assistant du panneau derrière un Id- du lot, sinon None (appareil IR)."""
        pid = self._ids().get("d" + str(dev_id))
        d = next((x for x in self._config().get("devices", []) if x.get("id") == pid), None) if pid else None
        return d if d is not None and d.get("type") == "ha" else None

    def _action_panneau(self, a) -> Any:
        """Action choisie dans le panneau → action exécutable (None : par défaut)."""
        if not isinstance(a, dict):
            return None
        if a.get("event"):
            return RIEN
        d = next((x for x in self._config().get("devices", []) if x.get("id") == a.get("device")), None)
        if d is None or not a.get("command"):
            return None
        if d.get("type") == "ha":
            return ("panneau", d, a["command"])
        if d.get("origin_id") is not None:
            return ("lot", d["origin_id"], a["command"], {})
        return None

    def _plan_touche(self, touche_nom: str) -> dict:
        """Actions d'une touche physique pour l'activité en cours : réglages du panneau
        (« keys » de l'activité), sinon comportement par défaut (carte de la télécommande)."""
        from .lot import touches_activite
        lot = self._lot() if self._lot else None
        act = self._activite_panneau()
        conf = ((act or {}).get("keys") or {}).get(touche_nom) or {}
        court = long_ = None
        cible = ir.touche_activite(lot, self._courante, touche_nom) if lot else None
        d_ha = self._appareil_ha(cible[0]) if cible else None
        if d_ha is not None:
            # touche de la carte envoyée à la télécommande, vers un appareil Home Assistant
            # (clavier Bluetooth du hub, lumière…) : ce n'est pas de l'IR
            court = ("panneau", d_ha, cible[1])
        elif cible:
            court = ("lot", cible[0], cible[1], {})
            longue = ir.touche_activite(lot, self._courante, touche_nom, longue=True)
            if longue and longue != cible:
                long_ = ("lot", longue[0], longue[1], {})
            elif (touche_nom in TOUCHES_LONGUES and self._apple_tv()
                  and ir.est_apple_tv(ir.appareils_ir(lot).get(cible[0]))):
                long_ = ("lot", cible[0], cible[1], {"hold_secs": 1})
        elif act is not None:
            d, c = touches_activite(self._config(), act).get(touche_nom, (None, None))
            if d is not None:
                court = ("panneau", d, c)
        repeter = touche_nom in TOUCHES_REPETEES and long_ is None and court is not None and (
            court[0] == "lot" or (court[0] == "panneau" and _touche_bt(court[1], court[2]) in BT_REPETEES))
        if conf.get("short"):
            court = self._action_panneau(conf["short"]) or court
        if conf.get("long"):
            long_ = self._action_panneau(conf["long"]) or long_
            repeter = False
        multi = bool(conf.get("multi"))
        return {"court": court, "long": long_, "repeter": repeter, "multi": multi,
                "double": self._action_panneau(conf.get("double")) if multi else None,
                "triple": self._action_panneau(conf.get("triple")) if multi else None,
                "infos": {"activite_id": (act or {}).get("id"), "activite": (act or {}).get("name")}}

    async def _lancer(self, action) -> None:
        if action is None or action is RIEN:
            return
        if action[0] == "panneau":
            a = appel_service(action[1], action[2])
            if a:
                await self._appeler([a])
        elif action[0] == "lot":
            etape = ("ir", action[1], action[2], action[3]) if action[3] else ("ir", action[1], action[2])
            await self._jouer_ir([etape], sequence=False)

    def _geste(self, donnees: dict) -> None:
        self.hass.bus.async_fire(EVENEMENT_GESTE, donnees)

    def _apple_tv(self, domaine: str = "remote") -> str | None:
        """Entité de l'intégration Apple TV de Home Assistant, si elle existe. Attention :
        remote.turn_on / turn_off CONNECTENT / DÉCONNECTENT l'intégration, ils n'allument pas
        l'Apple TV ; l'allumage et la veille passent par media_player."""
        reg = er.async_get(self.hass)
        return next((e.entity_id for e in reg.entities.values()
                     if e.platform == "apple_tv" and e.domain == domaine and not e.disabled_by), None)

    async def _jouer_ir(self, etapes: list[tuple], sequence: bool = True) -> None:
        """Joue des étapes (codes du lot). Une séquence d'activité à la fois (`sequence`) ;
        une touche part tout de suite, sans attendre la fin d'une séquence en cours.
        L'Apple TV passe par le réseau quand l'intégration Apple TV est installée."""
        lot = self._lot() if self._lot else None
        if not etapes or not lot:
            return
        if sequence:
            async with self._verrou_ir:
                await self._jouer(lot, etapes, True)
        else:
            await self._jouer(lot, etapes, False)

    async def _jouer(self, lot: dict, etapes: list[tuple], attendre: bool) -> None:
        protos, apps = ir.protocoles(lot), ir.appareils_ir(lot)
        atv = self._apple_tv()
        for e in etapes:
            if e[0] == "pause":
                await asyncio.sleep(e[1] / 1000)
                continue
            if e[0] == "ha":
                await self._appeler([e[1]])
                continue
            if e[0] == "app" or (e[0] == "ir" and str(e[2]).startswith(ir.APP)):
                appli = e[2][len(ir.APP):] if e[0] == "ir" else e[2]
                lecteur = self._apple_tv("media_player")
                if lecteur:
                    await self._appeler([("media_player", "select_source", {"entity_id": lecteur, "source": appli})])
                else:
                    _LOGGER.warning("Appli %s : intégration Apple TV absente", appli)
                continue
            if e[0] == "alim":
                _, dev, allumer, actions = e
                lecteur = self._apple_tv("media_player")
                if atv and lecteur and ir.est_apple_tv(apps.get(dev)):
                    appels = [("remote", "turn_on", {"entity_id": atv})] if allumer else []   # connexion
                    appels.append(("media_player", "turn_on" if allumer else "turn_off", {"entity_id": lecteur}))
                    await self._appeler(appels)
                else:
                    await self._jouer(lot, actions, attendre)
                continue
            dev, nom = e[1], e[2]
            extra = e[3] if len(e) > 3 else {}
            if atv and ir.est_apple_tv(apps.get(dev)) and nom in ir.COMMANDES_APPLE_TV:
                await self._appeler([("remote", "send_command",
                                      {"entity_id": atv, "command": ir.COMMANDES_APPLE_TV[nom], **extra})])
                continue
            kc = (apps.get(dev) or {}).get("commandes", {}).get(nom)
            sig = ir.encoder(kc, protos) if kc else None
            if sig is None or not self._emettre_ir:
                _LOGGER.warning("Code IR introuvable : %s / %s", (apps.get(dev) or {}).get("nom", dev), nom)
                continue
            try:
                await self._emettre_ir(*sig)
            except Exception as err:  # noqa: BLE001 - hub absent : on continue
                _LOGGER.warning("Émission IR %s impossible : %s", nom, err)
                return
            if attendre:
                # l'action ESPHome rend la main avant la fin de l'émission
                await asyncio.sleep(sum(sig[1]) / 1e6 + 0.12)

    async def _appeler(self, appels: list[tuple[str, str, dict]]) -> None:
        for domaine, service, data in appels:
            try:
                await self.hass.services.async_call(domaine, service, data, blocking=True)
            except Exception as err:  # noqa: BLE001 - une étape en échec ne bloque pas les suivantes
                _LOGGER.warning("Étape %s.%s sur %s : %s", domaine, service, data.get("entity_id"), err)
