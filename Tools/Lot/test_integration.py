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
            "homeassistant.helpers.storage"):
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
