#!/usr/bin/env python3
"""Vérifie que la validation de l'intégration HA (`_clean`) ne casse pas l'aller-retour du lot.

Home Assistant n'est pas installé : ses modules sont remplacés par des maquettes.
Lancer : python3 -I Tools/Lot/test_integration.py
"""
import importlib.util
import os
import sys
import types
import unittest
from unittest.mock import MagicMock

ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ICI)
for nom in ("voluptuous", "homeassistant", "homeassistant.components", "homeassistant.components.http",
            "homeassistant.config_entries", "homeassistant.core", "homeassistant.helpers",
            "homeassistant.helpers.storage", "homeassistant.const",
            "homeassistant.helpers.entity_registry"):
    sys.modules[nom] = MagicMock()
sys.modules["homeassistant.components"].frontend = MagicMock()

dossier = os.path.join(ICI, "..", "..", "custom_components", "harmonie")
spec = importlib.util.spec_from_file_location("harmonie", os.path.join(dossier, "__init__.py"),
                                              submodule_search_locations=[dossier])
harmonie = importlib.util.module_from_spec(spec)
sys.modules["harmonie"] = harmonie
spec.loader.exec_module(harmonie)
lot = sys.modules["harmonie.lot"]

from test_lot import exemple, trouver  # noqa: E402


class Tests(unittest.TestCase):
    def _gestes(self, scenario, plan):
        """Joue `scenario` [(délai avant, type)] sur la touche « K » ; rend (actions, événements)."""
        import asyncio
        g = sys.modules["harmonie.gestes"]
        actions, evts = [], []

        async def run():
            async def lancer(a):
                actions.append(a)
            m = g.Gestes(asyncio.ensure_future, lancer, evts.append)
            for attente, t in scenario:
                await asyncio.sleep(attente)
                m.touche("K", t, plan)
            await asyncio.sleep(0.5)
        asyncio.run(run())
        return actions, [(e["clics"], e["long"]) for e in evts]

    def test_geste_bref_sans_attente(self):
        a, e = self._gestes([(0, "press"), (0.1, "release")], {"court": "c"})
        self.assertEqual((a, e), (["c"], [(1, False)]))

    def test_geste_maintenu_repete(self):
        a, e = self._gestes([(0, "press"), (1.25, "release")], {"court": "c", "repeter": True})
        self.assertTrue(5 <= len(a) <= 7, a)                  # tout de suite, puis 0,5 s + 0,15 s
        self.assertEqual(e, [(1, True)])

    def test_geste_long(self):
        a, e = self._gestes([(0, "press"), (0.8, "release")], {"court": "c", "long": "L"})
        self.assertEqual((a, e), (["L"], [(1, True)]))
        a, e = self._gestes([(0, "press"), (0.2, "release")], {"court": "c", "long": "L"})
        self.assertEqual((a, e), (["c"], [(1, False)]))       # bref : parti au relâché

    def test_geste_double_et_triple(self):
        plan = {"court": "c", "multi": True, "double": "D", "triple": "T"}
        clic = [(0, "press"), (0.08, "release")]
        a, e = self._gestes(clic + [(0.15, "press"), (0.08, "release")], plan)
        self.assertEqual((a, e), (["D"], [(2, False)]))
        a, e = self._gestes(clic + [(0.15, "press"), (0.08, "release")] * 2, plan)
        self.assertEqual((a, e), (["T"], [(3, False)]))
        a, e = self._gestes(clic, plan)
        self.assertEqual((a, e), (["c"], [(1, False)]))       # simple clic après 0,3 s
        a, e = self._gestes(clic + [(0.15, "press"), (0.08, "release")], {"court": "c", "multi": True})
        self.assertEqual(a, ["c", "c"])                       # pas d'action double : deux appuis

    def test_plan_touche_defaut_et_panneau(self):
        act = sys.modules["harmonie.activites"]
        lot_ = {"responses": [
            {"uri": "x/DeviceList", "resource": {"DevicesWithFeatures": [
                {"Device": {"Id-": 7, "Name": "Apple TV", "Manufacturer": "Apple", "ModelNumber": "Apple TV"},
                 "Commands": [{"Name": n, "KeyCode": "G:x:(0x1)():1"} for n in ("Select", "Menu", "DirectionUp")]}]}},
            {"uri": "x/MapList", "resource": {"ButtonMaps": [{"__type": "ActivityButtonMap", "ActivityId-": 10, "Buttons": [
                {"ButtonKey": k, "ButtonAction": {"CommandName": k, "DeviceId-": 7}} for k in ("Select", "Menu", "DirectionUp")]}]}}]}
        a = act.Activites.__new__(act.Activites)
        a._lot, a._courante, a._ids = (lambda: lot_), "10", (lambda: {"10": "a10"})
        a._apple_tv = lambda domaine="remote": "remote.atv"
        cfg = {"devices": [{"id": "d7", "origin_id": 7, "name": "Apple TV"}], "activities": [{"id": "a10", "name": "TV", "keys": {
            "Menu": {"multi": True, "double": {"device": "d7", "command": "Home"}, "triple": {"event": True}}}}]}
        a._config = lambda: cfg
        p = a._plan_touche("Select")
        self.assertEqual((p["court"], p["long"], p["repeter"], p["multi"]),
                         (("lot", 7, "Select", {}), ("lot", 7, "Select", {"hold_secs": 1}), False, False))
        p = a._plan_touche("DirectionUp")
        self.assertEqual((p["long"], p["repeter"]), (None, True))
        p = a._plan_touche("Menu")
        self.assertEqual((p["multi"], p["double"], p["triple"]), (True, ("lot", 7, "Home", {}), act.RIEN))
        self.assertEqual(p["court"], ("lot", 7, "Menu", {}))

    def test_touches_physiques_validees(self):
        cfg = harmonie._clean({"devices": [{"id": "d1", "name": "Apple TV"}], "activities": [{
            "id": "a1", "name": "TV", "keys": {
                "Menu": {"multi": True, "short": {"device": "d1", "command": "Menu"},
                         "double": {"device": "d1", "command": "Home"}, "triple": {"event": True},
                         "long": {"device": "inconnu", "command": "x"}},
                "Select": {}, "mauvais nom!": {"multi": True}}}]})
        self.assertEqual(cfg["activities"][0]["keys"], {
            "Menu": {"multi": True, "short": {"device": "d1", "command": "Menu"},
                     "double": {"device": "d1", "command": "Home"}, "triple": {"event": True}},
            "Select": {"multi": False}})

    def test_aller_retour_a_travers_la_validation(self):
        l = exemple()
        cfg = harmonie._clean(lot.vers_config(l))
        self.assertEqual(lot.appliquer(l, cfg), l)

    def test_appareil_sans_nom_conserve(self):
        cfg = harmonie._clean(lot.vers_config(exemple()))
        self.assertEqual([d["origin_id"] for d in cfg["devices"]], [84028673, 84028680])

    def test_code_long_non_tronque(self):
        l = exemple()
        long = "L:" + "1234," * 400                       # 2002 caractères
        trouver(l, "DeviceList")["DevicesWithFeatures"][0]["Commands"][1]["KeyCode"] = long
        cfg = harmonie._clean(lot.vers_config(l))
        self.assertEqual(lot.appliquer(l, cfg), l)

    def test_reglage_libre_et_borne(self):
        cfg = harmonie._clean({"devices": [], "activities": [], "settings": {
            "ActivityPressDuration": "500", "AutreReglage": "x", "mauvais nom!": "x", "Long": "y" * 500}})
        self.assertEqual(cfg["settings"], {"ActivityPressDuration": "500", "AutreReglage": "x"})

    def test_fond_par_cle(self):
        cfg = harmonie._clean({"devices": [], "activities": [], "wallpaper": {"key": "fond-1.png"}})
        self.assertEqual(cfg["wallpaper"], {"key": "fond-1.png"})
        cfg = harmonie._clean({"devices": [], "activities": [], "wallpaper": {"key": "../x"}})
        self.assertIsNone(cfg["wallpaper"])

    def test_galerie_de_fonds_limitee_a_six(self):
        w = {"image": "QUJD", "thumb": "QUJD", "name": "x" * 90}
        cfg = harmonie._clean({"devices": [], "activities": [], "wallpapers": [dict(w) for _ in range(9)] + [{"image": "!!", "thumb": "QUJD"}]})
        self.assertEqual(len(cfg["wallpapers"]), 6)
        self.assertEqual(len(cfg["wallpapers"][0]["name"]), 60)
        cfg = harmonie._clean({"devices": [], "activities": [], "wallpapers": [{"image": "!!", "thumb": "QUJD"}, "x", None]})
        self.assertEqual(cfg["wallpapers"], [])

    def test_favoris_d_activite_valides_et_bornes(self):
        favs = [{"id": "a", "name": "TF1", "channel": "1"}, {"name": "", "channel": "2"}, {"name": "X", "channel": "12 34"},
                {"name": "Arte", "channel": "7"}] + [{"name": "n", "channel": "9"}] * 80
        cfg = harmonie._clean({"devices": [], "activities": [{"id": "x", "name": "TV", "favorites": favs}]})
        f = cfg["activities"][0]["favorites"]
        self.assertLessEqual(len(f), 50)
        self.assertEqual([x["name"] for x in f[:2]], ["TF1", "Arte"])
        cfg = harmonie._clean({"devices": [], "activities": [{"id": "x", "name": "TV", "favorites": "n'importe quoi"}]})
        self.assertEqual(cfg["activities"][0]["favorites"], [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
