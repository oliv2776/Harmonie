#!/usr/bin/env python3
"""
Sonde du compteur de séquence de la télécommande.

Réalise, pour chaque numéro candidat, un cycle complet sur un état neuf :
  réénumération → poignée de main → lecture /sys/hlapi → ouverture en écriture
  (taille 0 : le fichier est vide, donc aucune donnée n'est modifiée)
  → accusé d'écriture avec la séquence candidate.

But : déterminer quelle valeur la télécommande attend pour accepter l'écriture
(`ff 03 81` = accepté, `ff 03 ff` = refusé). Aucune écriture de données.
"""
import subprocess
import sys
import time

import hid

VID, PID = 0x046D, 0xC12B
TOOL = "<utilisateur>/Documents/Deepseek/harmony-native/tools/usbreset"


def reset():
    subprocess.run([TOOL, hex(VID), hex(PID)], capture_output=True)
    time.sleep(2.2)


def open_device():
    entries = hid.enumerate(VID, PID)
    if not entries:
        return None
    dev = hid.device()
    dev.open_path(entries[0]["path"])
    dev.set_nonblocking(0)
    return dev


def write(dev, payload):
    return dev.write(bytes(payload) + bytes(64 - len(payload)))


def read(dev, timeout_ms=900):
    return bytes(dev.read(64, timeout_ms=timeout_ms) or b"")


def handshake(dev):
    for _ in range(5):
        write(dev, [0xFF, 0x00, 0x00, 0x01, 0x01])
    write(dev, [0xFF, 0xFF, 0x01, 0x01, 0x01, 0x66])
    read(dev, 600)
    write(dev, [0xFF, 0x00, 0x02])
    read(dev, 600)


def read_empty_file(dev, path=b"/sys/hlapi"):
    """Lecture du fichier (vide) : ouverture, crédit, fermeture."""
    write(dev, [0xFF, 0x01, 0x00, 0x02, 0x80] + list(path) + [0x00, 0x80, ord("R"), 0x00])
    ack = read(dev)
    handle = ack[5] if len(ack) > 5 else 0
    write(dev, [0xFF, 0x04, 0x00, 0x02, 0x01, handle, 0x01, 0x01])
    read(dev, 600)
    write(dev, [0xFF, 0x07, 0x05, 0x01, handle])
    read(dev, 600)
    return handle


def try_write_ack(seq):
    reset()
    dev = open_device()
    if not dev:
        return None
    try:
        handshake(dev)
        handle = read_empty_file(dev)
        # ouverture en écriture, taille 0
        write(dev, [0xFF, 0x01, 0x00, 0x02, 0x80] + list(b"/sys/hlapi")
              + [0x00, 0x80, ord("W"), 0x00, 0x04, 0, 0, 0, 0])
        ack = read(dev)
        if len(ack) < 6 or ack[2] == 0xFF:
            return f"ouverture refusée ({ack[:8].hex()})"
        handle_r = ack[5]
        write(dev, [0xFF, 0x03, seq, 0x02, 0x01, handle_r, 0x01, 0x01])
        r = read(dev, 1000)
        if not r:
            return "aucune réponse"
        return ("accepté" if r[2] != 0xFF else "refusé") + f"  ({r[:8].hex()})"
    finally:
        dev.close()


if __name__ == "__main__":
    candidates = [int(a, 0) for a in sys.argv[1:]] or [0, 1, 2, 3, 4, 5]
    for seq in candidates:
        print(f"seq={seq:02d} → {try_write_ack(seq)}", flush=True)
