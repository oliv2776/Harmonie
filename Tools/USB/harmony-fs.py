#!/usr/bin/env python3
"""
harmony-fs.py — lecture de fichiers sur une télécommande Harmony (protocole HID).

Outil d'exploration, strictement en LECTURE : il ne modifie rien sur la
télécommande. Il sert à comprendre le format de configuration local, préalable
indispensable à une configuration sans serveur Logitech.

Protocole reconstitué (voir PROTOCOL.md) :
  liaison      : FF 00 00 01 01  ×5, puis FF FF 01 01 01 66, puis FF 00 02
  ouverture L  : FF 01 <seq> 02 80 "<chemin>" 00 80 'R' 00
                 ← accusé : handle = octet 5, taille = octets 7..10 (BE)
  crédit       : FF 04 <seq> 02 01 <handle> 01 <nb paquets>
                 ← 1 accusé (FF 04 …) + données (<seq> <taille> …) + fin (FE)
  fermeture    : FF 07 <seq> 01 <handle>

Usage :
    ./harmony-fs.py                      # liste les fichiers connus
    ./harmony-fs.py /cfg/usercfg         # lit un fichier (hexdump + texte)
    ./harmony-fs.py /cfg/usercfg --raw   # écrit le contenu brut sur stdout
"""
import sys
import time

try:
    import hid
except ImportError:
    sys.exit("Module python 'hid' requis : pip install hidapi")

VID, PID = 0x046D, 0xC12B
PACKET = 64
DATA = PACKET - 2          # charge utile par paquet de données
MAX_CREDIT = 0x33          # plafond du crédit de flux


def find_device():
    for entry in hid.enumerate(VID, PID):
        return entry
    return None


class Remote:
    def __init__(self):
        entry = find_device()
        if not entry:
            raise SystemExit("Télécommande Harmony introuvable sur le bus USB.")
        self.dev = hid.device()
        self.dev.open_path(entry["path"])
        self.dev.set_nonblocking(0)

    def close(self):
        self.dev.close()

    def _write(self, payload):
        buf = bytes(payload) + bytes(PACKET - len(payload))
        return self.dev.write(buf)

    def _read(self, timeout_ms=1500):
        return bytes(self.dev.read(PACKET, timeout_ms=timeout_ms) or b"")

    def resync(self):
        """Réénumère la télécommande si elle ne répond plus (sans la débrancher)."""
        import subprocess, os
        tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), "usbreset")
        if os.path.exists(tool):
            subprocess.run([tool, "0x046D", "0xC12B"], capture_output=True)
            time.sleep(2.0)

    def handshake(self):
        """Séquence de liaison, telle que la page Logitech l'envoie."""
        for _ in range(5):
            self._write([0xFF, 0x00, 0x00, 0x01, 0x01])
        self._write([0xFF, 0xFF, 0x01, 0x01, 0x01, 0x66])
        self._read(600)
        self._write([0xFF, 0x00, 0x02])
        self._read(600)

    def read_file(self, path, timeout_ms=1500):
        """Lit un fichier et renvoie son contenu binaire."""
        self.handshake()

        # Séquences fixes : 0x03 pour l'ouverture, 0x00 pour le crédit,
        # 0x05 pour la fermeture (valeurs observées comme acceptées).
        packet = [0xFF, 0x01, 0x03, 0x02, 0x80] + list(path.encode()) + [0x00, 0x80, ord("R"), 0x00]
        self._write(packet)
        ack = self._read(timeout_ms)
        if len(ack) < 11 or ack[0] != 0xFF or ack[1] != 0x01:
            raise RuntimeError(f"ouverture refusée : {ack[:12].hex()}")
        if ack[2] == 0xFF:
            raise RuntimeError("ouverture refusée (séquence)")
        handle = ack[5]
        size = int.from_bytes(ack[7:11], "big")

        packets = size // DATA + (1 if size % DATA else 0) + 2
        credit = min(packets, MAX_CREDIT)
        self._write([0xFF, 0x04, 0x00, 0x02, 0x01, handle, 0x01, credit])

        data = b""
        remaining = credit
        while remaining > 0:
            r = self._read(timeout_ms)
            if not r:
                break
            remaining -= 1
            if r[0] == 0xFE:                      # paquet de fin
                break
            if r[0] == 0xFF:                      # accusé
                continue
            data += r[2:2 + r[1]]                 # <seq> <taille> <charge utile>

        self._write([0xFF, 0x07, 0x05, 0x01, handle])
        self._read(800)                           # accusé de fermeture
        return data[:size] if size else data


KNOWN = ["/sys/sysinfo", "/sys/time", "/cfg/usercfg"]


def dump(data):
    for i in range(0, len(data), 16):
        chunk = data[i:i + 16]
        hexa = " ".join(f"{b:02x}" for b in chunk)
        text = "".join(chr(b) if 32 <= b < 127 else "." for b in chunk)
        print(f"{i:08x}  {hexa:<47}  {text}")


def main(argv):
    raw = "--raw" in argv
    paths = [a for a in argv[1:] if not a.startswith("--")]

    remote = Remote()
    try:
        if not paths:
            print("Chemins connus :", ", ".join(KNOWN))
            print("\nLecture de chacun :\n")
            paths = KNOWN
        for path in paths:
            try:
                data = remote.read_file(path)
            except Exception as exc:
                print(f"--- {path} : échec ({exc})")
                remote.resync()
                remote.close()
                remote = Remote()
                continue
            if raw:
                sys.stdout.buffer.write(data)
                continue
            print(f"--- {path} : {len(data)} octets")
            dump(data[:2048])
            print()
    finally:
        remote.close()


if __name__ == "__main__":
    main(sys.argv)
