#!/usr/bin/env python3
"""Tests du module `custom_components/harmonie/lot.py` (sans Home Assistant).

Le lot d'exemple est SYNTHÉTIQUE : il reprend les champs que lit et écrit Harmony Full
(`Modele.swift`), pas une vraie capture. Lancer : python3 -I Tools/Lot/test_lot.py
"""
import copy
import importlib.util
import json
import os
import sys
import unittest

ICI = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    "lot", os.path.join(ICI, "..", "..", "custom_components", "harmonie", "lot.py"))
lot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lot)


def exemple():
    return {"responses": [
        {"uri": "harmony://Account/42/ActivityList", "etag": "e1", "resource": {
            "Activities": [
                {"Id-": 54050008, "Name": "Regarder la TV", "ActivityDisplayName": None, "Type": 5,
                 "SuggestedDisplay": "Custom", "Icon": "_AAA", "ActivityOrder": 1, "IsDefault": False,
                 "DateCreated": "/Date(1+0000)/", "Roles": [{"Role": "VolumeRole", "DeviceId-": 84028673}],
                 "ChampInconnu": {"x": [1, 2, 3]}},
                {"Id-": 54050009, "Name": None, "ActivityDisplayName": "Film", "Type": 9,
                 "Icon": None, "ActivityOrder": 2, "ImageKey": "Activity/a.png", "BaseImageUri": "https://x/"},
            ]}},
        {"uri": "harmony://Account/42/DeviceList", "etag": "e2", "resource": {
            "DevicesWithFeatures": [
                {"Device": {"Id-": 84028673, "Name": "Salon", "Manufacturer": "Samsung", "ModelNumber": "UE55",
                            "ControlPort": 2},
                 "Commands": [{"Name": "Power", "KeyCode": "G:Sony 12 Bit:()(0x95)():3", "IsLearned": False,
                               "ProtocolId": 7},
                              {"Name": "Appris", "KeyCode": "L:1", "IsLearned": True}],
                 "DeviceFeatures": [{"f": 1}]},
                {"Device": {"Id-": 84028680, "Name": None, "Manufacturer": "Denon", "ModelNumber": "X1"},
                 "Commands": [], "DeviceFeatures": []},
            ]}},
        {"uri": "harmony://Account/42/MapList?excludeFunctionMaps=true", "etag": "e3",
         "resource": {"ButtonMaps": [{"DeviceId-": 84028673, "Buttons": [{"ButtonId": 1}]}]}},
        {"uri": "harmony://Account/42/ProtocolList", "etag": "e4",
         "resource": {"Protocols": [{"Id-": 7, "Name": "Sony 12 Bit"}]}},
        {"uri": "harmony://Account/42/Remote/7/Settings", "etag": "e5", "resource": {"Settings": [
            {"Name": "HapticFlag", "DefaultValue": "true", "Values": ["true", "false"]},
            {"Name": "ScreenBrightness", "DefaultValue": 80},
            {"Name": "ActivityPressDuration", "DefaultValue": None},
            {"Name": "BackgroundImage", "DefaultValue": "defaut.png", "Values": ["defaut.png"]},
            {"Name": "UserImages", "Values": ["u1.png"]},
        ]}},
        {"uri": "harmony://Remote/7/Context", "etag": "e6", "resource": {"RemoteId": 7}},
    ]}


def trouver(l, nom):
    return next(r["resource"] for r in l["responses"] if nom in r["uri"])


class Tests(unittest.TestCase):
    def test_aller_retour_identique(self):
        l = exemple()
        self.assertEqual(lot.appliquer(l, lot.vers_config(l)), l)

    def test_entree_non_modifiee(self):
        l = exemple(); avant = copy.deepcopy(l)
        cfg = lot.vers_config(l); cfg["devices"].pop(); cfg["settings"]["HapticFlag"] = "false"
        lot.appliquer(l, cfg)
        self.assertEqual(l, avant)

    def test_renommer(self):
        l = exemple(); cfg = lot.vers_config(l)
        cfg["devices"][0]["name"] = "TV chambre"
        cfg["activities"][1]["name"] = "Cinéma"
        n = lot.appliquer(l, cfg)
        self.assertEqual(trouver(n, "DeviceList")["DevicesWithFeatures"][0]["Device"]["Name"], "TV chambre")
        # champs non montrés conservés
        self.assertEqual(trouver(n, "DeviceList")["DevicesWithFeatures"][0]["Device"]["ControlPort"], 2)
        self.assertEqual(trouver(n, "ActivityList")["Activities"][1]["Name"], "Cinéma")
        self.assertEqual(trouver(n, "ActivityList")["Activities"][0]["ChampInconnu"], {"x": [1, 2, 3]})

    def test_supprimer(self):
        l = exemple(); cfg = lot.vers_config(l)
        cfg["devices"] = cfg["devices"][:1]; cfg["activities"] = cfg["activities"][1:]
        n = lot.appliquer(l, cfg)
        self.assertEqual(len(trouver(n, "DeviceList")["DevicesWithFeatures"]), 1)
        self.assertEqual([a["Id-"] for a in trouver(n, "ActivityList")["Activities"]], [54050009])

    def test_ajouter_appareil_et_activite(self):
        l = exemple(); cfg = lot.vers_config(l)
        cfg["devices"].append({"id": "nouveau", "origin_id": None, "name": "Barre", "maker": "Sonos",
                               "model": "Arc", "commands": [{"name": "Power", "keycode": "K1"}]})
        cfg["activities"].append({"id": "n", "origin_id": None, "name": "Musique", "type": 5, "icon": ""})
        n = lot.appliquer(l, cfg)
        d = trouver(n, "DeviceList")["DevicesWithFeatures"][-1]
        self.assertEqual(d["Device"]["Id-"], 84028681)       # max + 1
        self.assertEqual(d["Commands"], [{"Name": "Power", "KeyCode": "K1", "IsLearned": False}])
        a = trouver(n, "ActivityList")["Activities"][-1]
        self.assertEqual((a["Id-"], a["Name"], a["Icon"], a["ActivityOrder"]),
                         (54050010, "Musique", lot.ICONE_PAR_DEFAUT, 3))
        self.assertIn("Roles", a)                              # cloné d'une activité valide

    def test_id_neuf_apres_suppression(self):
        """Un identifiant supprimé ne doit pas être réattribué dans la même passe."""
        l = exemple(); cfg = lot.vers_config(l)
        cfg["devices"] = cfg["devices"][:1]                   # retire 84028680
        cfg["devices"].append({"origin_id": None, "name": "N", "maker": "", "model": "", "commands": []})
        ids = [x["Device"]["Id-"] for x in trouver(lot.appliquer(l, cfg), "DeviceList")["DevicesWithFeatures"]]
        self.assertEqual(ids, [84028673, 84028681])

    def test_commandes(self):
        l = exemple(); cfg = lot.vers_config(l)
        cfg["devices"][0]["commands"] = [{"name": "Power", "keycode": "NOUVEAU"}, {"name": "Mute", "keycode": "M"}]
        c = trouver(lot.appliquer(l, cfg), "DeviceList")["DevicesWithFeatures"][0]["Commands"]
        self.assertEqual([x["Name"] for x in c], ["Power", "Mute"])        # « Appris » retiré
        self.assertEqual(c[0]["KeyCode"], "NOUVEAU")
        self.assertEqual(c[0]["ProtocolId"], 7)                           # conservé

    def test_reglages(self):
        l = exemple(); cfg = lot.vers_config(l)
        cfg["settings"]["HapticFlag"] = "false"
        cfg["settings"]["ActivityPressDuration"] = "500"
        cfg["settings"]["Inexistant"] = "x"
        n = lot.appliquer(l, cfg)
        s = {x["Name"]: x for x in trouver(n, "/Settings")["Settings"]}
        self.assertEqual(s["HapticFlag"]["DefaultValue"], "false")
        self.assertEqual(s["ActivityPressDuration"]["DefaultValue"], "500")
        self.assertNotIn("Inexistant", s)
        self.assertEqual(s["ScreenBrightness"]["DefaultValue"], 80)       # type d'origine conservé

    def test_fond_ecran(self):
        l = exemple(); cfg = lot.vers_config(l)
        cfg["wallpaper"] = {"key": "fond-1.png"}
        s = {x["Name"]: x for x in trouver(lot.appliquer(l, cfg), "/Settings")["Settings"]}
        self.assertEqual(s["BackgroundImage"]["DefaultValue"], "fond-1.png")
        self.assertEqual(s["BackgroundImage"]["Values"], ["fond-1.png"])
        self.assertEqual(s["UserImages"]["Values"], ["u1.png", "fond-1.png"])

    def test_a_servir_et_inventaire(self):
        l = exemple()
        r = lot.a_servir(l)
        self.assertEqual(len(r), 6)
        self.assertEqual(len({x["etag"] for x in r}), 6)
        self.assertEqual(r[1]["resource"], l["responses"][1]["resource"])
        inv = lot.inventaire(l)
        self.assertEqual((inv["appareils"], inv["activites"], inv["reglages"]), (2, 2, 5))
        self.assertTrue(all(inv[n] == 1 for n in lot.RESSOURCES))

    def test_lecture_invalide(self):
        with self.assertRaises(lot.LotInvalide):
            lot.lire('{"x": 1}')
        self.assertEqual(lot.lire(json.dumps(exemple())), exemple())


if __name__ == "__main__":
    unittest.main(verbosity=2)
