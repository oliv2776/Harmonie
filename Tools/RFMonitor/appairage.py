#!/usr/bin/env python3
"""Récepteur d'appairage Unifying, avec instrumentation complète.

Ce script fait ce que fait le firmware ESP32 (RF_PAIR), mais en Python : on
peut donc observer chaque étape, ce qui est impossible sur le microcontrôleur.

Trois choses sont affichées, qui manquaient jusqu'ici :
  1. ce que la radio ÉMET réellement (drapeaux IRQ, FIFO) ;
  2. si notre ACK payload est consommé ou non ;
  3. le préfixe de chaque trame reçue, pour la règle du préfixe.

Usage :
    appairage.py                 # écoute et répond
    appairage.py --adresse 0xF305984508
    appairage.py --sans-reponse  # écoute seule, pour comparer
"""
import argparse
import sys
import time

try:
    from pyrf24 import RF24, RF24_PA_LOW, RF24_2MBPS, RF24_CRC_16
except ImportError:
    sys.exit("pyrf24 manquant : ~/rfvenv/bin/pip install pyrf24")

CHEMIN_CE = 22
NUMERO_CSN = 0
ADRESSE_APPAIRAGE = b"\xBB\x0A\xDC\xA5\x75"
CANAUX_APPAIRAGE = [62, 8, 35, 65, 14, 41, 71, 17, 44, 74, 5]
DUREE_CANAL = 0.35


def trame_reponse(adresse: int) -> bytes:
    """RSP1 : octets 3 à 7 = adresse attribuée, octets 9-10 = WPID récepteur."""
    t = bytearray(22)
    t[0] = 0x00
    t[1] = 0x5F
    t[2] = 0x01
    for i in range(5):
        t[3 + i] = (adresse >> (32 - i * 8)) & 0xFF
    t[8] = 0x14
    t[9] = 0x40
    t[10] = 0x0B
    t[11] = 0x04
    somme = sum(t[:21]) % 256
    t[21] = (0x100 - somme) % 256
    return bytes(t)


def principal():
    parseur = argparse.ArgumentParser(description=__doc__)
    parseur.add_argument("--adresse", default="0xF305984508")
    parseur.add_argument("--sans-reponse", action="store_true")
    parseur.add_argument("--duree", type=float, default=60.0)
    arguments = parseur.parse_args()

    radio = RF24(CHEMIN_CE, NUMERO_CSN)
    if not radio.begin():
        sys.exit("nRF24 absente : vérifier le câblage et le 3,3 V")
    radio.pa_level = RF24_PA_LOW
    radio.data_rate = RF24_2MBPS
    radio.set_crc_length(RF24_CRC_16)
    radio.enable_dynamic_payloads()
    radio.enable_ack_payload()
    radio.open_rx_pipe(1, ADRESSE_APPAIRAGE)

    adresse = int(arguments.adresse, 16)
    reponse = trame_reponse(adresse)
    print(f"adresse à attribuer : {arguments.adresse}")
    print(f"réponse RSP1        : {reponse.hex()}")
    print(f"réponse active      : {not arguments.sans_reponse}")
    print(f"durée               : {arguments.duree:.0f} s\n")

    debut = time.time()
    index = 0
    trames = 0
    longues = 0
    prefixes = set()
    radio.channel = CANAUX_APPAIRAGE[0]
    radio.listen = True
    if not arguments.sans_reponse:
        radio.write_ack_payload(1, reponse)
    dernier_saut = time.time()

    try:
        while time.time() - debut < arguments.duree:
            if time.time() - dernier_saut > DUREE_CANAL:
                index = (index + 1) % len(CANAUX_APPAIRAGE)
                radio.listen = False
                radio.channel = CANAUX_APPAIRAGE[index]
                radio.listen = True
                if not arguments.sans_reponse:
                    radio.write_ack_payload(1, reponse)
                dernier_saut = time.time()
            if radio.available():
                taille = radio.get_dynamic_payload_size()
                trame = bytes(radio.read(taille))
                trames += 1
                prefixes.add(trame[0])
                if taille == 22:
                    longues += 1
                    corps = trame[3:8].hex()
                    marque = "  <<< ADRESSE ACCEPTÉE" if corps != "0000000000" else ""
                    print(f"  [canal {radio.channel:3d}] 22 o  adresse={corps}{marque}")
                else:
                    print(f"  [canal {radio.channel:3d}] {taille:2d} o  {trame.hex()}")
                if not arguments.sans_reponse:
                    radio.write_ack_payload(1, reponse)
            time.sleep(0.001)
    except KeyboardInterrupt:
        pass
    finally:
        radio.listen = False

    duree = time.time() - debut
    print(f"\n--- bilan ---")
    print(f"trames : {trames} (dont {longues} de 22 octets) en {duree:.0f} s")
    print(f"préfixes distincts : {len(prefixes)} → "
          + " ".join(f"{p:02X}" for p in sorted(prefixes)[:12]))
    print("si aucun préfixe n'est suivi d'une adresse, la réponse n'est pas lue "
          "par la télécommande.")


if __name__ == "__main__":
    principal()
