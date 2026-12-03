#!/usr/bin/env python3
"""
Écoute passive de la télécommande Harmony pendant qu'une autre application
(ici Harmony Desktop sous Rosetta) dialogue avec elle.

L'interface HID est partagée : on ouvre le périphérique sans l'exclure et on
lit tout ce qu'il émet. On ne fait que OBSERVER — aucune trame n'est envoyée.

Sortie : /tmp/harmony-capture.log (une ligne par rapport reçu, horodatée).
"""
import time
import datetime

import hid

VID, PID = 0x046D, 0xC12B
OUT = "/tmp/harmony-capture.log"


def log(line):
    with open(OUT, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def main():
    log(f"=== capture démarrée {datetime.datetime.now():%H:%M:%S} ===")
    current = None
    dev = None
    while True:
        try:
            entries = hid.enumerate(VID, PID)
            if not entries:
                if dev is not None:
                    log(f"[{datetime.datetime.now():%H:%M:%S}] (télécommande absente)")
                    dev = None
                    current = None
                time.sleep(0.5)
                continue

            path = entries[0]["path"]
            if path != current:
                if dev is not None:
                    try:
                        dev.close()
                    except Exception:
                        pass
                dev = hid.device()
                dev.open_path(path)          # accès partagé, pas d'exclusion
                dev.set_nonblocking(1)
                current = path
                log(f"[{datetime.datetime.now():%H:%M:%S}] (re)connexion, écoute en cours")

            data = dev.read(64, timeout_ms=200)
            if data:
                hexstr = bytes(data).hex()
                log(f"[{datetime.datetime.now():%H:%M:%S}] RX {len(data):2d} {hexstr}")
        except (OSError, IOError):
            dev = None
            current = None
            time.sleep(0.5)
        except KeyboardInterrupt:
            break


if __name__ == "__main__":
    main()
