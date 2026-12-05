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
