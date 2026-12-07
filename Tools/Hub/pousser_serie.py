#!/usr/bin/env python3
"""Charge un lot de ressources dans le contrôleur ESP32 (PlatformIO) par le port série,
puis reste à l'écoute : journal des événements radio et envoi de commandes.

Équivalent, sans Home Assistant, de la poussée ESPHome (custom_components/harmonie/hubpush.py) :
même compression, mêmes noms, mêmes morceaux. Les ressources vivent en mémoire vive de
l'ESP32 et l'ouverture du port le redémarre : il faut donc charger ET surveiller dans la même
session, d'où ce programme unique.

    python3 tools/Hub/pousser_serie.py --port /dev/cu.usbserial-110 --lot lot.json \\
        [--etags etags-servis.json] --journal hub.log --commandes commandes.txt

--etags : table {« Account/…/ActivityList »: etag} (celle qu'Harmonie indé enregistre dans
  etags-servis.json). Elle remplace l'etag du lot, pour que le hub annonce la version que la
  télécommande détient déjà (réponse 304 tant que rien ne change).
--commandes : fichier surveillé ; chaque nouvelle ligne est envoyée telle quelle à l'ESP32
  (ex. « RF_HUB_PAIR », « RES_LIST »).
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time

import serial

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "custom_components", "harmonie"))
import hubpush  # noqa: E402

MORCEAU = 1050   # octets bruts -> 1400 caractères base64 (ligne série max 2200, tampon ESP32 1600)


def horodater() -> str:
    return time.strftime("%H:%M:%S")


class Hub:
    def __init__(self, port: str, journal: str):
        self.s = serial.Serial(port, 115200, timeout=0.05)
        self.j = open(journal, "a", buffering=1)
        self.tampon = b""

    def noter(self, texte: str) -> None:
        ligne = f"[{horodater()}] {texte}"
        print(ligne, flush=True)
        self.j.write(ligne + "\n")

    def lignes(self):
        self.tampon += self.s.read(4096)
        while b"\n" in self.tampon:
            l, self.tampon = self.tampon.split(b"\n", 1)
            l = l.decode(errors="replace").strip()
            if l:
                yield l

    def envoyer(self, cmd: str) -> None:
        self.s.write(cmd.encode() + b"\n")

    def attendre(self, predicat, delai: float = 5.0):
        fin = time.time() + delai
        while time.time() < fin:
            for l in self.lignes():
                if predicat(l):
                    return l
                self.noter("ESP32 " + l)
        return None

    def commande_res(self, cmd: str, delai: float = 5.0) -> bool:
        self.envoyer(cmd)
        r = self.attendre(lambda l: '"event":"RES_OK"' in l or '"event":"RES_ERR"' in l
                          or '"event":"ERROR"' in l, delai)
        return r is not None and '"RES_OK"' in r


def charger(hub: Hub, lot: dict, etags: dict) -> bool:
    ressources = []
    for r in lot["responses"]:
        cle = r["uri"].replace("harmony://", "")
        r = dict(r)
        if cle in etags:
            r["etag"] = etags[cle]
        ressources.append(r)
    if not hub.commande_res("RES_CLEAR"):
        hub.noter("RES_CLEAR refusé")
        return False
    for r in ressources:
        p = hubpush.preparer(r)
        debut = time.time()
        ok = hub.commande_res("RES_BEGIN," + ",".join(str(p[k]) for k in
                              ("nom", "etag", "hetag", "max_age", "def_len", "raw_len", "adler")))
        for off, b64 in hubpush.morceaux(p, MORCEAU):
            if not ok:
                break
            ok = hub.commande_res(f"RES_CHUNK,{p['nom']},{off},{b64}")
        ok = ok and hub.commande_res(f"RES_END,{p['nom']}")
        hub.noter(f"ressource {p['nom']} : {'prête' if ok else 'ÉCHEC'} — {p['raw_len']} o bruts, "
                  f"{p['def_len']} o compressés, etag {p['etag']}, {time.time() - debut:.1f} s")
        if not ok:
            return False
    hub.envoyer("RES_LIST")
    r = hub.attendre(lambda l: '"event":"RES_LIST"' in l)
    hub.noter("ESP32 " + (r or "RES_LIST sans réponse"))
    return True


def main() -> int:
    a = argparse.ArgumentParser()
    a.add_argument("--port", required=True)
    a.add_argument("--lot", required=True)
    a.add_argument("--etags")
    a.add_argument("--journal", required=True)
    a.add_argument("--commandes")
    o = a.parse_args()

    hub = Hub(o.port, o.journal)
    hub.noter(f"port {o.port} ouvert, attente du démarrage de l'ESP32")
    hub.attendre(lambda l: '"event":"READY"' in l, 4.0)
    hub.envoyer("PING")
    if not hub.attendre(lambda l: '"PONG"' in l, 3.0):
        hub.noter("pas de PONG : firmware absent ou port occupé")
        return 1
    lot = json.load(open(o.lot))
    etags = json.load(open(o.etags)) if o.etags else {}
    if not charger(hub, lot, etags):
        hub.noter("chargement interrompu")
        return 1
    hub.noter("ressources chargées ; écoute (Ctrl-C pour quitter)")

    deja = 0
    if o.commandes:
        open(o.commandes, "a").close()
        deja = os.path.getsize(o.commandes)
    while True:
        for l in hub.lignes():
            hub.noter("ESP32 " + l)
        if o.commandes and os.path.getsize(o.commandes) > deja:
            with open(o.commandes) as f:
                f.seek(deja)
                nouveau = f.read()
            deja += len(nouveau.encode())
            for c in nouveau.splitlines():
                if c.strip():
                    hub.noter("→ " + c.strip())
                    hub.envoyer(c.strip())
        time.sleep(0.02)


if __name__ == "__main__":
    sys.exit(main())
