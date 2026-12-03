#!/usr/bin/env python3
"""Écrit un fichier dans la télécommande Harmony par le protocole USB direct.

Séquence validée sur le matériel :
  poignée de main (5 pings, reset) puis
  ouverture en écriture, accusé (nb paquets = accusé + données), données, fermeture.

Usage : envoi-hlapi.py <fichier> [--texte "..."]
"""
import sys, math, time, subprocess, os

try:
    import hid
except ImportError:
    print("ERREUR: module hid absent"); sys.exit(2)

TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "usbreset")

def reinitialiser():
    if os.path.exists(TOOL):
        subprocess.run([TOOL, "0x046D", "0xC12B"], capture_output=True)
        time.sleep(2.5)

def ecrire(texte):
    reinitialiser()
    peripheriques = hid.enumerate(0x046D, 0xC12B)
    if not peripheriques:
        return False, "télécommande absente"
    d = hid.device(); d.open_path(peripheriques[0]["path"]); d.set_nonblocking(0)
    def wr(p): return d.write(bytes(p) + bytes(64 - len(p)))
    def rd(t=900): return bytes(d.read(64, timeout_ms=t) or b"")

    for _ in range(5):
        wr([0xFF, 0, 0, 1, 1])
    wr([0xFF, 0xFF, 1, 1, 1, 0x66]); rd(600)
    wr([0xFF, 0, 2]); rd(600)

    octets = texte.encode()
    nb = math.ceil(len(octets) / 62)
    wr([0xFF, 0x01, 0x00, 0x02, 0x80] + list(b"/sys/hlapi")
       + [0x00, 0x80, ord("W"), 0x00, 0x04] + list(len(octets).to_bytes(4, "big")))
    a = rd()
    if len(a) < 6 or a[2] == 0xFF:
        d.close(); return False, "ouverture refusée"
    h = a[5]

    trame = [0xFF, 0x03, 0x02, 0x02, 0x01, h, 0x01, nb + 1]   # nb + 1 = l'accusé
    trame += [0] * (64 - len(trame))
    reste, seq = octets, 3
    while reste:
        m, reste = reste[:62], reste[62:]
        p = [seq, len(m)] + list(m); p += [0] * (64 - len(p))
        trame += p; seq = (seq + 1) & 0x3F
    for i in range(0, len(trame), 64):
        d.write(bytes(trame[i:i+64]))
    rd(1000)

    wr([0xFF, 0x07, 0x04, 0x01, 0x01, h]); r = rd()
    d.close()
    if r and r[2] != 0xFF:
        return True, f"{len(octets)} octets écrits ({nb} paquet(s))"
    return False, "fermeture refusée"

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: envoi-hlapi.py <fichier>"); sys.exit(2)
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        contenu = f.read()
    ok, message = ecrire(contenu)
    print(("OK " if ok else "ECHEC ") + message)
    sys.exit(0 if ok else 1)
