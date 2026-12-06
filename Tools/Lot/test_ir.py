"""Tests de custom_components/harmonie/ir.py (codes Harmony → signal IR brut).

python3 tools/Lot/test_ir.py
"""
import importlib.util
import os
import unittest

ICI = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    "ir", os.path.join(ICI, "..", "..", "custom_components", "harmonie", "ir.py"))
ir = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ir)


def at(t, v):
    return {"Type": t, "Value": v}


SONY12 = {"Id-": 1, "CarrierFrequency": 40000, "CodeSegments": [], "IRSegments": [{
    "Name": "Sony 12 Bit", "Header": [at(1, 2400)], "Trailer": [], "TotalLength": 45000,
    "Payload": {"NumberOfBits": 12, "Encodings": [
        {"BitType": 0, "Atoms": [at(0, 600), at(1, 600)]},
        {"BitType": 1, "Atoms": [at(0, 600), at(1, 1200)]}]}}]}
NEC = {"Id-": 2, "CarrierFrequency": 38000, "IsPadded": True, "IRSegments": [{
    "Name": "Toshiba 32 Bit", "Header": [at(1, 8990), at(0, 4490)], "Trailer": [at(1, 568)],
    "TotalLength": 107870, "Payload": {"NumberOfBits": 32, "Encodings": [
        {"BitType": 0, "Atoms": [at(1, 568), at(0, 552)]},
        {"BitType": 1, "Atoms": [at(1, 568), at(0, 1662)]}]}}],
    "CodeSegments": [{"Name": "Toshiba 32 Bit KeyCodeRepeat",
                      "Atoms": [at(1, 8990), at(0, 2230), at(1, 568), at(0, 96077)]}]}


def lot(*protos, devices=(), activities=(), maps=()):
    return {"responses": [
        {"uri": "x/ProtocolList", "resource": {"Protocols": list(protos)}},
        {"uri": "x/DeviceList", "resource": {"DevicesWithFeatures": list(devices)}},
        {"uri": "x/ActivityList", "resource": {"Activities": list(activities)}},
        {"uri": "x/MapList", "resource": {"ButtonMaps": list(maps)}}]}


class Tests(unittest.TestCase):
    def test_sony_valide_sur_une_tele(self):
        # signal qui a allumé une télé Sony le 2026-12-04 (PowerOn 0x750, 3 trames de 45 ms)
        trame = [2400]
        for i in range(11, -1, -1):
            trame += [600, 1200 if (0x750 >> i) & 1 else 600]
        trame.append(45000 - sum(trame))
        attendu = (trame * 3)[:-1]
        P = ir.protocoles(lot(SONY12))
        self.assertEqual(ir.encoder("G:Sony 12 Bit:()(0x750)():3", P), (40, attendu))

    def test_nec_appui_bref(self):
        P = ir.protocoles(lot(NEC))
        khz, d = ir.encoder("G:Toshiba 32 Bit:(0x77E1C080)(Repeat)():3", P)
        self.assertEqual(khz, 38)
        self.assertEqual(d[:2], [8990, 4490])
        self.assertEqual(len(d) % 2, 1)                       # finit sur une marque
        self.assertEqual(len(d), 67)                          # une trame, finie sur sa marque
        # (code)(Repeat):3 : pas de trame « maintenue » pour un appui bref (OK de l'Apple TV
        # pris pour un appui long sinon) ; les Repeat explicites du début restent
        self.assertEqual(d.count(2230), 0)
        _, d2 = ir.encoder("G:Toshiba 32 Bit:(0x77E1C080_Repeat_Repeat)()():3", P)
        self.assertEqual(d2.count(2230), 2)

    def test_codes_inconnus(self):
        P = ir.protocoles(lot(SONY12))
        self.assertIsNone(ir.encoder("ha:light.turn_on", P))
        self.assertIsNone(ir.encoder("G:Inconnu:()(0x1)():3", P))

    def test_sequence_activite(self):
        def dev(i, on, inputs=()):
            return {"Device": {"Id-": i, "Name": f"d{i}"},
                    "Commands": [{"Name": n, "KeyCode": "G:Sony 12 Bit:()(0x1)():3"} for n in ("On", "Off", "Hdmi")],
                    "DeviceFeatures": [
                        {"__type": "PowerFeature", "PowerOnDelay": 2000,
                         "PowerOnActions": [{"__type": "IRPressAction", "IRCommandName": "On", "Order": 0}],
                         "PowerOffActions": [{"__type": "IRPressAction", "IRCommandName": "Off", "Order": 0}]},
                        {"__type": "InputFeature", "Inputs": [
                            {"InputName": "HDMI", "Actions": [{"__type": "IRPressAction", "IRCommandName": "Hdmi", "Order": 0}]}]}]}
        L = lot(SONY12, devices=[dev(1, True), dev(2, True)], activities=[
            {"Id-": 10, "Roles": [{"DeviceId-": 1, "PowerOnOrder": 1, "SelectedInput": {"Name": "HDMI"}}]},
            {"Id-": 11, "Roles": [{"DeviceId-": 2, "PowerOnOrder": 1, "SelectedInput": None}]}])
        allumes = set()
        on = lambda d: ("alim", d, True, [("ir", d, "On")])
        off = lambda d: ("alim", d, False, [("ir", d, "Off")])
        self.assertEqual(ir.sequence_activite(L, "10", allumes), [on(1), ("pause", 2000), ("ir", 1, "Hdmi")])
        self.assertEqual(ir.sequence_activite(L, "11", allumes), [off(1), on(2)])
        self.assertEqual(ir.sequence_activite(L, None, allumes), [off(2)])
        self.assertEqual(allumes, set())

    def test_touche_activite(self):
        L = lot(maps=[{"__type": "ActivityButtonMap", "ActivityId-": 10, "Buttons": [
            {"ButtonKey": "VolumeUp", "ButtonAction": {"CommandName": "VolumeUp", "DeviceId-": 2}}]}])
        self.assertEqual(ir.touche_activite(L, "10", "VolumeUp"), (2, "VolumeUp"))
        self.assertIsNone(ir.touche_activite(L, "10", "Menu"))


    def test_aide(self):
        def dev(i, on=True):
            p = {"__type": "PowerFeature", "PowerOnDelay": 1000,
                 "PowerOffActions": [{"__type": "IRPressAction", "IRCommandName": "Off", "Order": 0}]}
            if on:
                p["PowerOnActions"] = [{"__type": "IRPressAction", "IRCommandName": "On", "Order": 0}]
            else:
                p["PowerToggleActions"] = [{"__type": "IRPressAction", "IRCommandName": "Power", "Order": 0}]
            return {"Device": {"Id-": i, "Name": f"d{i}"},
                    "Commands": [{"Name": n, "KeyCode": "G:Sony 12 Bit:()(0x1)():3"} for n in ("On", "Off", "Power", "Hdmi")],
                    "DeviceFeatures": [p, {"__type": "InputFeature", "Inputs": [
                        {"InputName": "HDMI", "Actions": [{"__type": "IRPressAction", "IRCommandName": "Hdmi", "Order": 0}]}]}]}
        L = lot(SONY12, devices=[dev(1), dev(2, on=False)], activities=[
            {"Id-": 10, "Roles": [{"DeviceId-": 1, "PowerOnOrder": 1, "SelectedInput": {"Name": "HDMI"}},
                                  {"DeviceId-": 2, "PowerOnOrder": 2, "SelectedInput": None}]}])
        # discrets seulement : l'appareil à bascule (2) n'est pas rallumé, il pourrait s'éteindre
        self.assertEqual(ir.sequence_aide(L, "10"),
                         [("alim", 1, True, [("ir", 1, "On")]), ("pause", 1000), ("ir", 1, "Hdmi")])
        # « non, pas allumé » : bascule permise
        self.assertEqual(ir.sequence_aide_appareil(L, 2, "Power", "On"), [("alim", 2, True, [("ir", 2, "Power")])])
        self.assertEqual(ir.sequence_aide_appareil(L, 1, "Input", "HDMI"), [("ir", 1, "Hdmi")])
        self.assertEqual(ir.sequence_aide_appareil(L, 9, "Power", "On"), [])

    def test_perso_power_absent(self):
        dev = {"Device": {"Id-": 1, "Name": "d1"},
               "Commands": [{"Name": n, "KeyCode": "G:Sony 12 Bit:()(0x1)():3"} for n in ("On", "Off")],
               "DeviceFeatures": [{"__type": "PowerFeature", "PowerOnDelay": 0,
                                   "PowerOnActions": [{"__type": "IRPressAction", "IRCommandName": "On", "Order": 0}],
                                   "PowerOffActions": [{"__type": "IRPressAction", "IRCommandName": "Off", "Order": 0}]}]}
        L = lot(SONY12, devices=[dev])
        # « Power » n'existe pas sur l'appareil : on l'allume (au lieu d'un code introuvable)
        self.assertEqual(ir.sequence_perso(L, [(1, "Power", 0, None)], set()), [("alim", 1, True, [("ir", 1, "On")])])

    def test_apple_tv(self):
        self.assertTrue(ir.est_apple_tv({"marque": "Apple", "modele": "Apple TV", "nom": "Apple TV"}))
        self.assertFalse(ir.est_apple_tv({"marque": "Sony", "modele": "TV", "nom": "Sony TV"}))
        self.assertEqual(ir.COMMANDES_APPLE_TV["Select"], "select")


if __name__ == "__main__":
    unittest.main()
