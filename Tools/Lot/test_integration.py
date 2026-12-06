#!/usr/bin/env python3
"""Vérifie que la validation de l'intégration HA (`_clean`) ne casse pas l'aller-retour du lot.

Home Assistant n'est pas installé : ses modules sont remplacés par des maquettes.
Lancer : python3 -I Tools/Lot/test_integration.py
"""
import importlib.util
import json
import os
import sys
import types
import unittest
from unittest.mock import MagicMock

ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ICI)
for nom in ("voluptuous", "homeassistant", "homeassistant.components", "homeassistant.components.http",
            "homeassistant.config_entries", "homeassistant.core", "homeassistant.helpers",
            "homeassistant.helpers.storage", "homeassistant.const", "homeassistant.exceptions",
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

    def _lot_ecran(self):
        l = exemple()
        soft = lambda i, cmd: {"__type": "SoftRemoteButton", "ButtonAction": {"CommandName": cmd, "DeviceId-": 84028673},
                               "MenuItem": {"IndexInMenu": i, "MenuName": "Activity.54050008"}, "TextOnRemote": cmd,
                               "ButtonDoublePressAction": None, "ButtonLongPressAction": None}
        trouver(l, "MapList")["ButtonMaps"].append({"__type": "ActivityButtonMap", "ActivityId-": 54050008, "Buttons": [
            {"__type": "HardRemoteButton", "ButtonKey": "VolumeUp", "ButtonAction": {"CommandName": "Power", "DeviceId-": 84028673, "FunctionId-": 5}},
            soft(1, "Appris"), soft(0, "Power")]})
        return l

    def test_touches_ecran_activite_harmony(self):
        act = sys.modules["harmonie.activites"]
        l = self._lot_ecran()
        cfg = harmonie._clean(lot.vers_config(l))
        a = next(x for x in cfg["activities"] if x["origin_id"] == 54050008)
        d, c = act.bouton_ecran_panneau(cfg, a, 1, l)            # carte du lot, par IndexInMenu
        self.assertEqual((d["origin_id"], c), (84028673, "Appris"))
        self.assertEqual(lot.appliquer(l, cfg), l)               # sans « screen » : lot inchangé
        # écran choisi dans le panneau : touches d'écran remplacées, touche physique gardée
        a["screen"] = [{"label": "Netflix", "device": "d84028673", "command": "App : Netflix"},
                       {"label": "Marche", "device": "d84028673", "command": "Power"}]
        cfg = harmonie._clean(cfg)
        a = next(x for x in cfg["activities"] if x["origin_id"] == 54050008)
        self.assertEqual(act.bouton_ecran_panneau(cfg, a, 0, l)[1], "App : Netflix")
        carte = next(m for m in trouver(lot.appliquer(l, cfg), "MapList")["ButtonMaps"] if m.get("ActivityId-") == 54050008)
        douces = [b for b in carte["Buttons"] if b["__type"] == "SoftRemoteButton"]
        self.assertEqual([(b["MenuItem"]["IndexInMenu"], b["TextOnRemote"], b["ButtonAction"]["CommandName"]) for b in douces],
                         [(0, "Netflix", "Power"), (1, "Marche", "Power")])
        self.assertEqual(sum(b["__type"] == "HardRemoteButton" for b in carte["Buttons"]), 1)
        # icône : celle de la commande (FunctionId- vu dans le lot), aucune pour une appli,
        # ou celle choisie dans le panneau
        self.assertEqual([b["ButtonAction"].get("FunctionId-") for b in douces], [None, 5])
        a["screen"][0]["icon"] = 208
        carte = next(m for m in trouver(lot.appliquer(l, harmonie._clean(cfg)), "MapList")["ButtonMaps"]
                     if m.get("ActivityId-") == 54050008)
        self.assertEqual([b["ButtonAction"].get("FunctionId-") for b in carte["Buttons"] if b["__type"] == "SoftRemoteButton"], [208, 5])

    def test_logo_touche_ecran(self):
        l = self._lot_ecran()
        cfg = harmonie._clean(lot.vers_config(l))
        a = next(x for x in cfg["activities"] if x["origin_id"] == 54050008)
        png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        a["screen"] = [{"label": "Netflix", "device": "d84028673", "command": "App : Netflix", "icon": 195, "logo": png},
                       {"label": "Marche", "device": "d84028673", "command": "Power"}]
        cfg = harmonie._clean(cfg)
        b0 = next(x for x in cfg["activities"] if x["origin_id"] == 54050008)["screen"][0]
        self.assertEqual((b0["logo"], "icon" in b0), (png, False))       # le logo remplace l'icône
        out = lot.appliquer(l, cfg)
        carte = next(m for m in trouver(out, "MapList")["ButtonMaps"] if m.get("ActivityId-") == 54050008)
        douces = [b for b in carte["Buttons"] if b["__type"] == "SoftRemoteButton"]
        cle = lot.cle_logo(png)
        self.assertEqual(douces[0]["ButtonAction"]["FunctionId-"], lot.REMONTEE_LOGO + cle[:-4])
        self.assertTrue(douces[0]["ButtonAction"]["FunctionId-"].endswith("/data/resources/" + cle[:-4]))
        self.assertEqual(douces[1]["ButtonAction"]["FunctionId-"], 5)
        st = trouver(out, "Settings")
        us = next(x for x in st["Settings"] if x["Name"] == "UserImages")
        self.assertIn(cle + lot.SUFFIXE_LOGO, us["Values"])      # caché du menu Fonds d'écran
        self.assertNotIn(cle, us["Values"])
        pl = lot.places_logos(cfg, l)
        self.assertEqual(pl["utilises"], 1)
        self.assertGreaterEqual(pl["max"], 1)
        self.assertEqual(lot.places_logos(cfg, None), {"utilises": 1, "max": 0})
        self.assertNotIn("", us["Values"])
        uris = [r["uri"] for r in out["responses"] if r.get("body-type") == "image/png"]
        self.assertIn(st["UserImageBucketUri"] + cle, uris)
        self.assertIn(st["UserImageBucketUri"] + cle.replace(".png", "_small.png"), uris)
        self.assertLessEqual(len(cle.replace(".png", "_small.png")), 23)   # nom de ressource du hub
        # logo invalide ignoré
        a = next(x for x in cfg["activities"] if x["origin_id"] == 54050008)
        a["screen"][0]["logo"] = "pas du base64 !"
        self.assertNotIn("logo", harmonie._clean(cfg)["activities"][[x.get("origin_id") for x in cfg["activities"]].index(54050008)]["screen"][0])

    def test_console_bluetooth(self):
        act = sys.modules["harmonie.activites"]
        d = {"type": "ha", "ha_entity": "binary_sensor.hub_console_bluetooth_connectee",
             "commands": [{"name": "Haut", "keycode": "bt:haut"}, {"name": "Vide", "keycode": "bt:"}]}
        self.assertEqual(act.appel_service(d, "Haut"), ("harmonie", "bt_touche", {"touche": "haut"}))
        self.assertIsNone(act.appel_service(d, "Vide"))

    def test_modifs_telecommande_activites(self):
        import copy as cp
        l = exemple()
        a0 = trouver(l, "ActivityList")["Activities"][0]
        a0["Roles"] = [{"__type": "ControlsDeviceActivityRole", "DeviceId-": 84028673, "Id-": 9,
                        "SelectedInput": {"Name": "HDMI 1"}}]
        cfg = harmonie._clean(lot.vers_config(l))
        ids = {"54050008": "a54050008", "54050009": "a54050009"}
        envoye = lot.appliquer(l, cfg)
        avant = cp.deepcopy(l)
        # rien de changé : rien de repris
        recu = cp.deepcopy(trouver(envoye, "ActivityList")["Activities"])
        self.assertEqual(lot.integrer_activites(l, cfg, recu, ids)[2], [])
        # ordre inversé, page Favoris au démarrage, autre entrée, image intégrée
        for x in recu:
            x["ActivityOrder"] = 3 - x["ActivityOrder"]
        r0 = next(x for x in recu if x["Id-"] == 54050008)
        r0["StartScreen"] = "Favorites"
        r0["Roles"][0]["SelectedInput"]["Name"] = "HDMI 2"
        r0["ImageKey"] = "Activity/watchtv.png"
        cfg2, l2, ch = lot.integrer_activites(l, cfg, recu, ids)
        self.assertEqual([a["id"] for a in cfg2["activities"]], ["a54050009", "a54050008"])
        a = next(x for x in cfg2["activities"] if x["id"] == "a54050008")
        self.assertEqual(a["fav"], 2)
        b = next(x for x in trouver(l2, "ActivityList")["Activities"] if x["Id-"] == 54050008)
        self.assertEqual(b["Roles"][0]["SelectedInput"]["Name"], "HDMI 2")
        self.assertEqual(b["ImageKey"], "Activity/watchtv.png")
        self.assertEqual(len(ch), 4, ch)
        # ce que HA renverra ensuite est ce que la télécommande a déjà
        apres = {x["Id-"]: x for x in trouver(lot.appliquer(l2, cfg2), "ActivityList")["Activities"]}
        self.assertEqual(apres[54050008]["Roles"][0]["SelectedInput"]["Name"], "HDMI 2")
        self.assertEqual(apres[54050008]["ImageKey"], "Activity/watchtv.png")
        self.assertLess(apres[54050009]["ActivityOrder"], apres[54050008]["ActivityOrder"])
        self.assertEqual(lot.integrer_activites(l2, cfg2, recu, ids)[2], [])     # stable
        self.assertEqual(l, avant)                                          # entrée non modifiée

    def test_modifs_telecommande_favoris(self):
        cfg = {"favoris": [{"label": "A"}, {"label": "B"}, {"label": "C"}]}
        st = lambda n: str(lot.uuid.uuid5(lot._NS_FAVORIS, f"84028673:{n}")).upper()
        cu = {"uri": "content://1.0/user", "resource": json.dumps({"id": "default", "preferences": {"84028673": {
            "{X}": {"stations": [{"id": st(2)}, {"id": st(0)}]}}}})}
        cfg2, ch = lot.integrer_favoris(cfg, cu)
        self.assertEqual([f["label"] for f in cfg2["favoris"]], ["C", "A"])
        cd = {"resource": {"id": "84028673", "services": {"{X}": {"dialPositions": [{"station": st(1), "name": "Bis"}]}}}}
        cfg3, ch = lot.integrer_favoris(cfg, cd)
        self.assertEqual(cfg3["favoris"][1]["label"], "Bis")
        self.assertEqual(lot.integrer_favoris(cfg, {"x": 1})[1], [])

    def test_favoris_apps(self):
        act = sys.modules["harmonie.activites"]
        l = exemple()
        trouver(l, "Context")["HouseholdUserProfileUri"] = "svcs.myharmony.com/res//household/5-abc=/user/default"
        for d in trouver(l, "DeviceList")["DevicesWithFeatures"]:
            if d["Device"]["Id-"] == 84028673:
                d["Device"]["ContentProfileKey"] = 84028673
                d["Device"]["DeviceProfileUri"] = "svcs.myharmony.com/res/device/84028673-tq/wTd4c="
        a0 = trouver(l, "ActivityList")["Activities"][0]
        a0["Roles"] = [{"__type": "ControlsAppleTVActivityRole", "DeviceId-": 84028673, "Id-": 9}]
        cfg = harmonie._clean(lot.vers_config(l))
        self.assertEqual(lot.appliquer(l, cfg), l)               # sans favoris : lot inchangé
        png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        cfg["favoris"] = [{"label": "Netflix", "device": "d84028673", "command": "App : Netflix", "logo": png},
                          {"label": "YouTube", "device": "d84028673", "command": "App : YouTube"}]
        a = next(x for x in cfg["activities"] if x["origin_id"] == a0["Id-"])
        a["fav"] = 2
        cfg = harmonie._clean(cfg)
        out = lot.appliquer(l, cfg)
        ao = next(x for x in trouver(out, "ActivityList")["Activities"] if x["Id-"] == a0["Id-"])
        self.assertTrue(ao["IsTuningDefault"])
        self.assertEqual(ao["StartScreen"], "Favorites")
        self.assertEqual(ao["Roles"][0]["__type"], "ChannelChangingActivityRole")
        cu = next(r for r in out["responses"] if r["uri"].startswith("content://1.0/user;"))
        cd = next(r for r in out["responses"] if r["uri"].startswith("content://1.0/device;"))
        sid, prefs = next(iter(cu["resource"]["preferences"]["84028673"].items()))
        self.assertTrue(sid.startswith("{"))
        dps = cd["resource"]["services"][sid]["dialPositions"]
        self.assertEqual([(p["number"], p["name"], p.get("image")) for p in dps], [("1", "Netflix", "f0.png"), ("2", "YouTube", None)])
        self.assertEqual([x["id"] for x in prefs["stations"]], [p["station"] for p in dps])
        img = next(r for r in out["responses"] if r["uri"] == lot.uri_image_favori(0))
        self.assertEqual(img["body-type"], "image/png")
        hubpush = sys.modules["harmonie.hubpush"]
        noms = [hubpush.nom_ressource(r["uri"]) for r in (cu, cd, img)]
        self.assertEqual(noms, ["default", "wTd4c=", "f0.png;maxX=54;maxY=54"])
        servies = lot.a_servir(out, l)
        self.assertTrue(any(r["uri"] == cu["uri"] for r in servies))
        self.assertTrue(any(r["uri"] == img["uri"] and r.get("body-type") == "image/png" for r in servies))
        # appui sur le favori n° 1 → action du panneau
        d, c, infos = act.touche(cfg, {}, "1|" + '{"cmd":"harmony.engine?changeChannel","data":{"channel":"1"}}')
        self.assertEqual((d["id"], c, infos["favori"]), ("d84028673", "App : Netflix", "Netflix"))
        self.assertEqual(act.touche(cfg, {}, "2|" + '{"cmd":"harmony.engine?changeChannel","data":{"channel":"9"}}')[:2], (None, None))
        # même image sur deux favoris : un seul fichier
        cfg["favoris"][1]["logo"] = png
        out = lot.appliquer(l, harmonie._clean(cfg))
        cd = next(r for r in out["responses"] if r["uri"].startswith("content://1.0/device;"))
        dps = next(iter(cd["resource"]["services"].values()))["dialPositions"]
        self.assertEqual([p.get("image") for p in dps], ["f0.png", "f0.png"])
        self.assertEqual(sum(r["uri"].startswith("content-image://") for r in out["responses"]), 1)

    def test_sequence_personnalisee(self):
        ir = sys.modules["harmonie.ir"]
        dev = lambda i: {"Device": {"Id-": i, "Name": f"d{i}"}, "Commands": [
            {"Name": n, "KeyCode": "G:x:(0x1)():1"} for n in ("On", "Off", "Hdmi")], "DeviceFeatures": [
            {"__type": "PowerFeature", "PowerOnActions": [{"__type": "IRPressAction", "IRCommandName": "On"}],
             "PowerOffActions": [{"__type": "IRPressAction", "IRCommandName": "Off"}]},
            {"__type": "InputFeature", "Inputs": [{"InputName": "HDMI 1", "Actions": [
                {"__type": "IRPressAction", "IRCommandName": "Hdmi"}]}]}]}
        L = {"responses": [{"uri": "x/DeviceList", "resource": {"DevicesWithFeatures": [dev(1), dev(2)]}}]}
        allumes = {2}
        etapes = [(1, "Allumer", 1500, None), (None, "Allumer", 0, ("light", "turn_on", {"entity_id": "light.x"})),
                  (1, "Entrée : HDMI 1", 0, None), (1, "App : Netflix", 0, None)]
        self.assertEqual(ir.sequence_perso(L, etapes, allumes), [
            ("alim", 2, False, [("ir", 2, "Off")]), ("alim", 1, True, [("ir", 1, "On")]), ("pause", 1500),
            ("ha", ("light", "turn_on", {"entity_id": "light.x"})), ("ir", 1, "Hdmi"), ("app", 1, "Netflix")])
        self.assertEqual(allumes, {1})
        self.assertEqual(ir.sequence_perso(L, etapes[:1], allumes), [])   # déjà allumé : ni code ni attente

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
