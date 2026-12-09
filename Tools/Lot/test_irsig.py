#!/usr/bin/env python3
"""Tests de irsig.py (signaux hors codes Harmony), apercu.py et de leur passage dans le lot.

python3 -I Tools/Lot/test_irsig.py
"""
import copy
import importlib.util
import os
import random
import sys
import unittest

ICI = os.path.dirname(os.path.abspath(__file__))
PAQUET = os.path.join(ICI, "..", "..", "custom_components", "harmonie")
sys.path.insert(0, PAQUET)
sys.path.insert(0, ICI)


def charger(nom):
    spec = importlib.util.spec_from_file_location(nom, os.path.join(PAQUET, nom + ".py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


irsig = charger("irsig")
apercu = charger("apercu")
lot = charger("lot")
ir = charger("ir")
from test_lot import exemple, trouver  # noqa: E402

LIMITES = {"Sony12": (32, 128, 0), "Sony15": (256, 128, 0), "Sony20": (32, 128, 256), "RC5": (32, 128, 0),
           "RC6": (256, 256, 0), "Sharp": (32, 256, 0), "Denon": (32, 256, 0), "RCA": (16, 256, 0)}


class Protocoles(unittest.TestCase):
    def test_rendu_puis_lecture_avec_erreur_de_mesure(self):
        """Chaque protocole relu depuis son rendu, marques allongées de 60 µs comme par un
        récepteur IR (silences raccourcis d'autant)."""
        hasard = random.Random(7)
        for p in irsig.PROTOCOLES:
            for _ in range(25):
                dm, fm, sm = LIMITES.get(p, (256, 256, 256))
                d, f = hasard.randrange(dm), hasard.randrange(fm)
                s = hasard.randrange(sm) if sm and p in ("Sony20", "NECx1", "NECx2", "Panasonic") else -1
                _, imp = irsig.impulsions(irsig.irp(p, d, s, f))
                r = irsig.reconnaitre([v + 60 for v in imp])
                self.assertIsNotNone(r, (p, d, s, f))
                self.assertEqual((r["D"], r["F"]), (d, f), (p, r))

    def test_nec_lg(self):
        khz, d = irsig.vers_durees("irp:NEC1:4:-1:8")
        self.assertEqual(khz, 38)
        self.assertEqual(d[:4], [9024, 4512, 564, 564])
        self.assertEqual(len(d) % 2, 1)                   # finit par une marque

    def test_sony_trois_trames(self):
        _, imp = irsig.impulsions("irp:Sony12:1:-1:21")
        self.assertEqual(len(irsig.trames(imp)), 3)
        self.assertAlmostEqual(sum(abs(x) for x in irsig.trames(imp)[0]), 45000, delta=1)

    def test_rc5_quatorze_bits(self):
        _, imp = irsig.impulsions("irp:RC5:0:-1:13")      # dernier bit à 1 : finit par une marque
        demi = sum(abs(x) for x in irsig.trames(imp)[0][:-1])
        self.assertEqual(round(demi / 889) + 1, 28)       # 14 bits, silence de tête non émis

    def test_protocole_inconnu(self):
        with self.assertRaises(irsig.SignalInconnu):
            irsig.irp("XMP", 1, 2, 3)
        self.assertFalse(irsig.valide("irp:XMP:1:2:3"))
        self.assertFalse(irsig.valide("n'importe quoi"))


class Pronto(unittest.TestCase):
    ARCHIVE = ("0000 0068 000D 0000 0060 0018 0030 0018 0018 0018 0018 0018 0018 0018 0030 0018 0030 "
               "0018 0018 0018 0030 0018 0018 0018 0018 0018 0018 0018 0030 03EC")

    def test_aller_retour(self):
        hz, une, _ = irsig.pronto_lire(self.ARCHIVE)
        self.assertEqual(round(hz, -3), 40000)
        p = irsig.pronto_ecrire(hz, une)
        self.assertEqual(irsig.pronto_lire(p)[1], une)

    def test_archive_reconnue(self):
        """Un Pronto de l'archive Harmony (Sony 12 bits) est relu comme protocole."""
        _, une, _ = irsig.pronto_lire(self.ARCHIVE)
        r = irsig.reconnaitre(une)
        self.assertEqual((r["protocole"], r["D"], r["F"]), ("Sony12", 17, 49))


class Empreinte(unittest.TestCase):
    """Clés de l'index des codes d'Afterglow (vérifiées en ligne le 2026-12-09)."""

    def test_nec(self):
        self.assertEqual(irsig.empreinte_signal("irp:NEC1:4:-1:8"), "36-32-20df10ef")

    def test_pronto_et_rendu_meme_cle(self):
        _, une, _ = irsig.pronto_lire(Pronto.ARCHIVE)
        self.assertEqual(irsig.empreinte(une), "10-11-468")
        self.assertEqual(irsig.empreinte_signal("irp:Sony12:17:-1:49"), "10-11-468")

    def test_biphase_par_paires(self):
        self.assertTrue(irsig.empreinte_signal("irp:RC6:4:-1:12").startswith("g"))


class Fichiers(unittest.TestCase):
    def test_flipper(self):
        texte = ("Filetype: IR signals file\nVersion: 1\n#\nname: Power\ntype: parsed\nprotocol: NEC\n"
                 "address: 04 00 00 00\ncommand: 08 00 00 00\n#\nname: Vol_up\ntype: raw\nfrequency: 38000\n"
                 "duty_cycle: 0.33\ndata: 9000 4500 560 560 560 1690\n#\nname: X\ntype: parsed\n"
                 "protocol: Kaseikyo\naddress: 01 02 03 04\ncommand: 01 00 00 00\n#\nname: Mute\ntype: parsed\n"
                 "protocol: Samsung32\naddress: 07 00 00 00\ncommand: 0F 00 00 00\n")
        out = irsig.flipper_lire(texte)
        self.assertEqual(out[0], {"name": "Power", "ir": "irp:NEC1:4:-1:8"})
        self.assertTrue(out[1]["ir"].startswith("0000 006D"))
        self.assertIn("erreur", out[2])
        self.assertEqual(out[3]["ir"], "irp:NECx2:7:7:15")

    def test_irdb(self):
        out = irsig.irdb_lire("functionname,protocol,device,subdevice,function\nPOWER,NEC1,4,-1,8\n"
                              "MENU,Sony12,1,-1,96\nX,Foo,1,2,3\n")
        self.assertEqual([c.get("ir") for c in out], ["irp:NEC1:4:-1:8", "irp:Sony12:1:-1:96", None])


class DansLeLot(unittest.TestCase):
    def test_commande_signal_cle_courte_et_emission(self):
        l = exemple()
        cfg = lot.vers_config(l)
        cfg["devices"].append({"id": "n1", "name": "Ampli appris", "maker": "", "model": "", "commands": [
            {"name": "Power", "keycode": "", "ir": "irp:NEC1:4:-1:8"}], "inputs": [], "power": {}})
        out = lot.appliquer(l, cfg)
        cmds = [c for d in trouver(out, "DeviceList")["DevicesWithFeatures"] for c in d.get("Commands", [])
                if c.get("KeyCode", "").startswith("S:")]
        self.assertEqual(len(cmds), 1)
        self.assertLess(len(cmds[0]["KeyCode"]), 20)       # la télécommande ne reçoit qu'une clé
        protos = ir.protocoles(out)
        self.assertEqual(ir.encoder(cmds[0]["KeyCode"], protos), irsig.vers_durees("irp:NEC1:4:-1:8"))
        # jamais servi à la télécommande
        self.assertNotIn("_signaux", [r.get("uri") for r in lot.a_servir(out)])

    def test_protocole_de_l_archive(self):
        l = exemple()
        kc = "G:Sony 12 Bit:()(0x95)():3"
        self.assertIsNone(ir.encoder(kc, ir.protocoles(l)))
        sony = {"Name": "Sony 12 Bit", "CarrierFrequency": 40000, "CodeSegments": [], "IRSegments": [{
            "Name": "Sony 12 Bit", "Header": [{"Type": 1, "Value": 2400}], "Trailer": [], "TotalLength": 45000,
            "Payload": {"NumberOfBits": 12, "Encodings": [
                {"BitType": 0, "Atoms": [{"Type": 0, "Value": 600}, {"Type": 1, "Value": 600}]},
                {"BitType": 1, "Atoms": [{"Type": 0, "Value": 600}, {"Type": 1, "Value": 1200}]}]}}]}
        l2 = copy.deepcopy(l)
        l2[ir.PROTOCOLES_EXT] = {"Sony 12 Bit": sony}
        self.assertIsNotNone(ir.encoder(kc, ir.protocoles(l2)))


class Apercu(unittest.TestCase):
    def test_changements(self):
        av = lot.vers_config(exemple())
        ap = copy.deepcopy(av)
        ap["devices"][0]["name"] = "Télé du salon"
        ap["devices"][0]["commands"].append({"name": "Mute", "keycode": "", "ir": "irp:NEC1:4:-1:9"})
        ap["activities"] = ap["activities"][1:]
        ap["settings"] = {**ap["settings"], "ScreenBrightness": "42"}
        lignes = apercu.differences(apercu.resume(av), apercu.resume(ap))
        texte = "\n".join(lignes)
        self.assertIn("Appareil renommé", texte)
        self.assertIn("commande ajouté(s) : Mute", texte)
        self.assertIn("Activité retirée", texte)
        self.assertIn("Réglage ScreenBrightness", texte)
        self.assertEqual(apercu.differences(apercu.resume(av), apercu.resume(av)), [])

    def test_ressources(self):
        r = apercu.ressources({"a/DeviceList": "1", "a/X": "2"}, {"a/DeviceList": "3", "a/Y": "4"})
        self.assertEqual(sorted((x["nom"], x["etat"]) for x in r),
                         [("DeviceList", "modifiée"), ("X", "retirée"), ("Y", "nouvelle")])


if __name__ == "__main__":
    unittest.main(verbosity=1)
